import SwiftUI
import AppKit
import Security
import CryptoKit

/// FRITZ!Box über TR-064 (https, Port 49443). Passwort nur im Schlüsselbund dieses Macs.
final class Fritz: NSObject, ObservableObject, URLSessionDelegate, URLSessionTaskDelegate {
    static let shared = Fritz()

    struct State { var t = Date(); var syncDown: Int64 = -1, syncUp: Int64 = -1, useDown: Int64 = -1, useUp: Int64 = -1, uptime: Int64 = -1
        var link = ""; var noiseDown = -1, noiseUp = -1, attenDown = -1; var crc: Int64 = -1, fec: Int64 = -1, errSecs: Int64 = -1
        var usePct: Double { syncDown <= 0 || useDown < 0 ? -1 : Double(useDown) * 100 / Double(syncDown) }
        var usePctUp: Double { syncUp <= 0 || useUp < 0 ? -1 : Double(useUp) * 100 / Double(syncUp) }
    }
    struct Host: Identifiable { var id: String { mac.isEmpty ? name + ip : mac }; var name = "", ip = "", mac = "", iface = ""; var active = false, blocked = false; var speed = -1 }
    struct Wlan: Identifiable { var id: Int { index }; var index = 0, channel = -1, clients = -1; var band = "", ssid = "", status = "", standard = "", channels = ""; var on = false, guest = false }
    struct MeshLink: Identifiable { var id: String { a + b + kind }; var a = "", b = "", kind = ""; var down = -1, up = -1, maxDown = -1, maxUp = -1
        var weak: Bool { down >= 0 && (down < 60 || (maxDown > 0 && Double(down) < Double(maxDown) * 0.35)) }
    }
    struct Event: Identifiable { let id = UUID(); var t: Date; var text: String }

    @Published var last: State?
    @Published var error = ""
    @Published var hosts: [Host] = []
    @Published var wlans: [Wlan] = []
    @Published var mesh: [MeshLink] = []
    @Published var events: [Event] = []
    @Published var model = ""
    @Published var firmware = ""
    @Published var boxUptime: Int64 = -1
    @Published var users: [String] = []
    @Published var lastUser = ""
    private var host = "fritz.box"
    private var timer: Timer?
    private var prev: State?
    private var lastExtra = Date.distantPast, lastPush = Date.distantPast, lastHostPush = Date.distantPast

    var shared: Bool { Family.shared.guest }
    var hasLogin: Bool { Keychain.read() != nil }
    var userName: String { Keychain.read()?.0 ?? "" }
    var summary: String { shared ? (last != nil ? "Aus dem Familien-Netz" : error) : hasLogin ? (error.isEmpty ? "Verbunden" : error) : "Nicht verbunden" }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in Task { await self?.tick() } }
        Task { await tick() }
    }

    func tick() async {
        guard !shared, hasLogin else { return }
        await poll()
        if Date().timeIntervalSince(lastExtra) > 60 { lastExtra = Date(); await pollExtra() }
    }

    // MARK: Verbindung

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 8
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    // Selbst ausgestelltes Zertifikat der Box: das erste merken, danach nur genau dieses annehmen
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, completionHandler)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, completionHandler)
    }

    private var pending: (String, String)?
    private func handle(_ ch: URLAuthenticationChallenge, _ done: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let m = ch.protectionSpace.authenticationMethod
        if m == NSURLAuthenticationMethodServerTrust, let trust = ch.protectionSpace.serverTrust {
            guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let cert = chain.first else { done(.cancelAuthenticationChallenge, nil); return }
            let hash = SHA256.hash(data: SecCertificateCopyData(cert) as Data).map { String(format: "%02x", $0) }.joined()
            let saved = UserDefaults.standard.string(forKey: "fritzCert")
            if saved == nil { UserDefaults.standard.set(hash, forKey: "fritzCert") }
            if saved == nil || saved == hash { done(.useCredential, URLCredential(trust: trust)) } else { done(.cancelAuthenticationChallenge, nil) }
            return
        }
        if m == NSURLAuthenticationMethodHTTPDigest, ch.previousFailureCount == 0, let c = pending ?? Keychain.read() {
            done(.useCredential, URLCredential(user: c.0, password: c.1, persistence: .none)); return
        }
        done(.cancelAuthenticationChallenge, nil)
    }

    enum FritzError: Error { case auth, rights, unreachable(String) }

    func soap(_ service: String, _ control: String, _ action: String, _ args: [String: String] = [:]) async throws -> [String: String]? {
        var body = "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:\(action) xmlns:u=\"\(service)\">"
        for (k, v) in args { body += "<\(k)>\(Self.esc(v))</\(k)>" }
        body += "</u:\(action)></s:Body></s:Envelope>"
        guard let u = URL(string: "https://\(host):49443\(control)") else { return nil }
        var req = URLRequest(url: u); req.httpMethod = "POST"; req.httpBody = body.data(using: .utf8)
        req.setValue("text/xml; charset=utf-8", forHTTPHeaderField: "Content-Type"); req.setValue("\(service)#\(action)", forHTTPHeaderField: "SOAPACTION")
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) } catch { throw FritzError.unreachable(error.localizedDescription) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(decoding: data, as: UTF8.self)
        if code == 401 { throw FritzError.auth }
        if code != 200 { if text.contains(">606<") || text.contains("Action Not Authorized") { throw FritzError.rights }; return nil }
        var res: [String: String] = [:]
        let re = try NSRegularExpression(pattern: "<(New[^>\\s]+)>([\\s\\S]*?)</\\1>")
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if let k = Range(m.range(at: 1), in: text), let v = Range(m.range(at: 2), in: text) { res[String(text[k])] = Self.unesc(String(text[v])) }
        }
        return res
    }

    static func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
    static func unesc(_ s: String) -> String { s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&") }
    static func i64(_ d: [String: String]?, _ k: String) -> Int64 { Int64(d?[k]?.split(separator: ",").first.map(String.init) ?? "") ?? -1 }

    /// „fritz.box“ geht nicht mit eigenem DNS – dann das Gateway.
    func findBox() async -> String? {
        var tries = ["fritz.box"]
        if let g = LagModel.findGateway() { tries.append(g) }
        for h in tries {
            guard let u = URL(string: "http://\(h)/login_sid.lua?version=2") else { continue }
            var req = URLRequest(url: u); req.timeoutInterval = 3
            if let (_, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 { return h }
        }
        return nil
    }

    /// Benutzerliste wie auf der Anmeldeseite der Box.
    @MainActor func loadUsers() async {
        guard let h = await findBox() else { return }
        host = h
        guard let u = URL(string: "http://\(h)/login_sid.lua?version=2"), let (d, _) = try? await URLSession.shared.data(from: u) else { return }
        let text = String(decoding: d, as: UTF8.self)
        guard let re = try? NSRegularExpression(pattern: "<User( last=\"1\")?>([^<]+)</User>") else { return }
        var list: [String] = []; var lastU = ""
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if let r = Range(m.range(at: 2), in: text) { let n = String(text[r]); list.append(n); if m.range(at: 1).location != NSNotFound { lastU = n } }
        }
        users = list; lastUser = lastU
    }

    @MainActor func login(user: String, password: String) async -> String? {
        UserDefaults.standard.removeObject(forKey: "fritzCert")   // nach FRITZ!OS-Update neues Zertifikat
        guard let h = await findBox() else { return "Keine FRITZ!Box gefunden. Bist du im Heimnetz?" }
        host = h
        var u = user
        if u.isEmpty { await loadUsers(); u = lastUser.isEmpty ? (users.first ?? "") : lastUser }
        pending = (u, password)
        defer { pending = nil }
        do {
            guard try await soap("urn:dslforum-org:service:DeviceInfo:1", "/upnp/control/deviceinfo", "GetInfo") != nil else {
                return "Die FRITZ!Box antwortet, lehnt die Abfrage aber ab. Ist unter Heimnetz → Netzwerk → Netzwerkeinstellungen „Zugriff für Anwendungen zulassen“ an?"
            }
        } catch FritzError.rights { return "Anmeldung stimmt, aber der Benutzer „\(u)“ braucht die Berechtigung „FRITZ!Box Einstellungen“." }
        catch FritzError.auth { return "Benutzername oder Passwort stimmt nicht (Benutzer „\(u)“). Nach mehreren Fehlversuchen sperrt die Box kurz." }
        catch FritzError.unreachable(let m) { return "Keine Verbindung zur FRITZ!Box: \(m)" }
        catch { return error.localizedDescription }
        Keychain.save(u, password)
        error = ""
        Task { await tick() }
        return nil
    }

    func forget() { Keychain.delete(); Task { @MainActor in last = nil; error = "" } }

    // MARK: Abfragen

    func poll() async {
        var s = State()
        do {
            let link = try await soap("urn:dslforum-org:service:WANCommonInterfaceConfig:1", "/upnp/control/wancommonifconfig1", "GetCommonLinkProperties")
            s.syncDown = Self.i64(link, "NewLayer1DownstreamMaxBitRate"); s.syncUp = Self.i64(link, "NewLayer1UpstreamMaxBitRate"); s.link = link?["NewPhysicalLinkStatus"] ?? ""
            if let mon = try await soap("urn:dslforum-org:service:WANCommonInterfaceConfig:1", "/upnp/control/wancommonifconfig1", "X_AVM-DE_GetOnlineMonitor", ["NewSyncGroupIndex": "0"]) {
                s.useDown = Self.i64(mon, "Newds_current_bps") * 8; s.useUp = Self.i64(mon, "Newus_current_bps") * 8
            }
            if let dsl = try await soap("urn:dslforum-org:service:WANDSLInterfaceConfig:1", "/upnp/control/wandslifconfig1", "GetInfo") {
                s.noiseDown = Int(Self.i64(dsl, "NewDownstreamNoiseMargin")); s.noiseUp = Int(Self.i64(dsl, "NewUpstreamNoiseMargin")); s.attenDown = Int(Self.i64(dsl, "NewDownstreamAttenuation"))
                if s.syncDown <= 0 { s.syncDown = Self.i64(dsl, "NewDownstreamCurrRate") * 1000; s.syncUp = Self.i64(dsl, "NewUpstreamCurrRate") * 1000 }
            }
            if let st = try await soap("urn:dslforum-org:service:WANDSLInterfaceConfig:1", "/upnp/control/wandslifconfig1", "GetStatisticsTotal") {
                s.crc = Self.i64(st, "NewCRCErrors"); s.fec = Self.i64(st, "NewFECErrors"); s.errSecs = Self.i64(st, "NewErroredSecs")
            }
            var ppp = try await soap("urn:dslforum-org:service:WANPPPConnection:1", "/upnp/control/wanpppconn1", "GetInfo")
            if ppp == nil { ppp = try await soap("urn:dslforum-org:service:WANIPConnection:1", "/upnp/control/wanipconnection1", "GetInfo") }
            s.uptime = Self.i64(ppp, "NewUptime")
        } catch FritzError.rights { await setError("Dem FRITZ!Box-Benutzer fehlt die Berechtigung „FRITZ!Box Einstellungen“."); return }
        catch FritzError.auth { await setError("Die FRITZ!Box lehnt die Anmeldung ab – einmal neu anmelden."); return }
        catch { if host == "fritz.box", let h = await findBox() { host = h }; await setError("FRITZ!Box nicht erreichbar (nicht im Heimnetz?)"); return }
        if let p = prev {
            if s.uptime >= 0, p.uptime >= 0, s.uptime < p.uptime { addEvent("Internet neu verbunden") }
            if p.link == "Up", !s.link.isEmpty, s.link != "Up" { addEvent("DSL-Leitung weg") }
            if s.syncDown > 0, p.syncDown > 0, abs(s.syncDown - p.syncDown) > p.syncDown / 20 { addEvent("Leitung neu synchronisiert: \(p.syncDown / 1_000_000) → \(s.syncDown / 1_000_000) Mbit/s") }
            if p.crc >= 0, s.crc - p.crc > 50 { addEvent("Viele Leitungsfehler: \(s.crc - p.crc) CRC in 15 s") }
        }
        prev = s
        let state = s
        await MainActor.run { last = state; error = "" }
    }

    @MainActor private func setError(_ e: String) { if error != e { error = e } }

    private func addEvent(_ text: String) {
        let e = Event(t: Date(), text: text)
        Task { @MainActor in events.append(e); if events.count > 300 { events.removeFirst() } }
    }

    func near(_ from: Date, _ to: Date) -> [Event] { events.filter { $0.t >= from.addingTimeInterval(-30) && $0.t <= to.addingTimeInterval(30) } }

    func pollExtra() async {
        do {
            let di = try await soap("urn:dslforum-org:service:DeviceInfo:1", "/upnp/control/deviceinfo", "GetInfo")
            var list: [Wlan] = []
            for i in 1...4 {
                let svc = "urn:dslforum-org:service:WLANConfiguration:\(i)", ctl = "/upnp/control/wlanconfig\(i)"
                guard let w = try await soap(svc, ctl, "GetInfo") else { break }
                var x = Wlan(index: i, channel: Int(w["NewChannel"] ?? "") ?? -1, band: "", ssid: w["NewSSID"] ?? "", status: w["NewStatus"] ?? "", standard: w["NewStandard"] ?? "", on: w["NewEnable"] == "1")
                let fb = (try await soap(svc, ctl, "X_AVM-DE_GetWLANExtInfo"))?["NewX_AVM-DE_FrequencyBand"] ?? ""
                x.band = fb.hasPrefix("5") ? "5 GHz" : fb.hasPrefix("6") ? "6 GHz" : fb.hasPrefix("2") ? "2,4 GHz" : ""
                x.clients = Int((try await soap(svc, ctl, "GetTotalAssociations"))?["NewTotalAssociations"] ?? "") ?? -1
                x.channels = (try await soap(svc, ctl, "GetChannelInfo"))?["NewPossibleChannels"] ?? ""
                list.append(x)
            }
            if list.count >= 3 { list[list.count - 1].guest = true }
            for i in list.indices where list[i].band.isEmpty { list[i].band = list[i].guest ? "Gäste" : i == 0 ? "2,4 GHz" : "5 GHz" }
            let m = try await readMesh()
            let wl = list
            await MainActor.run {
                model = di?["NewModelName"] ?? model; firmware = di?["NewSoftwareVersion"] ?? firmware; boxUptime = Self.i64(di, "NewUpTime")
                wlans = wl; mesh = m
            }
        } catch { }
    }

    private func getText(_ path: String) async -> String? {
        guard let u = URL(string: "https://\(host):49443\(path)"), let (d, _) = try? await session.data(from: u) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    func readMesh() async throws -> [MeshLink] {
        guard let p = try await soap("urn:dslforum-org:service:Hosts:1", "/upnp/control/hosts", "X_AVM-DE_GetMeshListPath")?["NewX_AVM-DE_MeshListPath"],
              let text = await getText(p), let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let nodes = root["nodes"] as? [[String: Any]] else { return [] }
        var names: [String: String] = [:]; var meshed = Set<String>()
        for n in nodes { if let uid = n["uid"] as? String { names[uid] = n["device_name"] as? String ?? uid; if n["is_meshed"] as? Bool == true { meshed.insert(uid) } } }
        var res: [MeshLink] = []; var seen = Set<String>()
        for n in nodes {
            for nif in (n["node_interfaces"] as? [[String: Any]]) ?? [] {
                for l in (nif["node_links"] as? [[String: Any]]) ?? [] {
                    guard let a = l["node_1_uid"] as? String, let b = l["node_2_uid"] as? String, meshed.contains(a), meshed.contains(b),
                          seen.insert(l["uid"] as? String ?? a + b).inserted, (l["state"] as? String) == "CONNECTED" else { continue }
                    func k(_ key: String) -> Int { ((l[key] as? NSNumber)?.intValue ?? -1000) / 1000 }
                    let t = l["type"] as? String ?? ""
                    res.append(MeshLink(a: names[a] ?? a, b: names[b] ?? b, kind: t == "PLC" ? "Powerline" : t == "WLAN" ? "WLAN" : "LAN", down: k("cur_data_rate_rx"), up: k("cur_data_rate_tx"), maxDown: k("max_data_rate_rx"), maxUp: k("max_data_rate_tx")))
                }
            }
        }
        return res
    }

    func weakLink() -> MeshLink? { mesh.filter { $0.kind != "LAN" && $0.weak }.min { $0.down < $1.down } }

    @MainActor func loadHosts() async {
        if shared { return }
        guard let p = try? await soap("urn:dslforum-org:service:Hosts:1", "/upnp/control/hosts", "X_AVM-DE_GetHostListPath")?["NewX_AVM-DE_HostListPath"], let text = await getText(p) else { return }
        var list: [Host] = []
        let items = text.components(separatedBy: "<Item>").dropFirst()
        for it in items {
            func v(_ n: String) -> String { guard let a = it.range(of: "<\(n)>"), let b = it.range(of: "</\(n)>"), a.upperBound <= b.lowerBound else { return "" }; return Self.unesc(String(it[a.upperBound..<b.lowerBound])) }
            let t = v("InterfaceType")
            list.append(Host(name: v("HostName"), ip: v("IPAddress"), mac: v("MACAddress"), iface: t == "802.11" ? "WLAN" : t == "Ethernet" ? "LAN" : t, active: v("Active") == "1", blocked: v("X_AVM-DE_Disallow") == "1", speed: Int(v("X_AVM-DE_Speed")) ?? -1))
        }
        hosts = list.sorted { ($0.active ? 0 : 1, $0.name) < ($1.active ? 0 : 1, $1.name) }
    }

    // MARK: Umstellen

    @MainActor func act(_ service: String, _ control: String, _ action: String, _ args: [String: String] = [:]) async -> String? {
        if shared { return "Umstellen geht nur am Gerät mit der FRITZ!Box-Anmeldung." }
        do {
            guard try await soap(service, control, action, args) != nil else { return "Die FRITZ!Box kann das nicht (oder diese Firmware kennt es nicht)." }
            lastExtra = .distantPast
            Task { await tick() }
            return nil
        } catch FritzError.rights { return "Dafür fehlt dem Benutzer die Berechtigung „FRITZ!Box Einstellungen“." }
        catch { return "Hat nicht geklappt: \(error.localizedDescription)" }
    }

    @MainActor func rename(_ mac: String, _ name: String) async -> String? { await act("urn:dslforum-org:service:Hosts:1", "/upnp/control/hosts", "X_AVM-DE_SetHostNameByMACAddress", ["NewMACAddress": mac, "NewHostName": name]) }
    @MainActor func wake(_ mac: String) async -> String? { await act("urn:dslforum-org:service:Hosts:1", "/upnp/control/hosts", "X_AVM-DE_WakeOnLANByMACAddress", ["NewMACAddress": mac]) }
    @MainActor func block(_ ip: String, _ b: Bool) async -> String? { await act("urn:dslforum-org:service:X_AVM-DE_HostFilter:1", "/upnp/control/x_hostfilter", "DisallowWANAccessByIP", ["NewIPv4Address": ip, "NewDisallow": b ? "1" : "0"]) }
    @MainActor func setWlan(_ w: Wlan, _ on: Bool) async -> String? {
        let r = await act("urn:dslforum-org:service:WLANConfiguration:\(w.index)", "/upnp/control/wlanconfig\(w.index)", "SetEnable", ["NewEnable": on ? "1" : "0"])
        if r == nil { LagChanges.add((w.guest ? "Gäste-WLAN " : "WLAN \(w.band) ") + (on ? "eingeschaltet" : "ausgeschaltet"), auto: true) }
        return r
    }
    @MainActor func setChannel(_ w: Wlan, _ ch: Int) async -> String? {
        let r = await act("urn:dslforum-org:service:WLANConfiguration:\(w.index)", "/upnp/control/wlanconfig\(w.index)", "SetChannel", ["NewChannel": String(ch)])
        if r == nil { LagChanges.add("WLAN \(w.band): Kanal \(ch)", auto: true) }
        return r
    }
    @MainActor func reconnect() async -> String? { await act("urn:dslforum-org:service:WANPPPConnection:1", "/upnp/control/wanpppconn1", "ForceTermination") }
    @MainActor func reboot() async -> String? { await act("urn:dslforum-org:service:DeviceConfig:1", "/upnp/control/deviceconfig", "Reboot") }

    // MARK: Familien-Netz

    static let iso = ISO8601DateFormatter()

    /// Besitzer: Werte hochladen. Beigetreten: Werte holen.
    func familyTick() async {
        let f = Family.shared
        if f.guest { await pull() }
        else if f.owner, f.share, hasLogin, let s = last, Date().timeIntervalSince(lastPush) > 30 { lastPush = Date(); await push(s) }
    }

    private func push(_ s: State) async {
        var d: [String: Any] = ["state": ["t": Self.iso.string(from: s.t), "sd": s.syncDown, "su": s.syncUp, "ud": s.useDown, "uu": s.useUp, "up": s.uptime, "link": s.link,
                                          "nd": s.noiseDown, "nu": s.noiseUp, "ad": s.attenDown, "crc": s.crc, "fec": s.fec, "es": s.errSecs]]
        let (ev, wl, me, mo, fw, upt) = await MainActor.run { (events.suffix(50), wlans, mesh, model, firmware, boxUptime) }
        d["events"] = ev.map { Self.iso.string(from: $0.t) + ";" + $0.text }
        d["wlan"] = wl.map { ["b": $0.band, "s": $0.ssid, "on": $0.on, "ch": $0.channel, "c": $0.clients, "g": $0.guest, "st": $0.standard] as [String: Any] }
        d["mesh"] = me.map { ["a": $0.a, "b": $0.b, "k": $0.kind, "d": $0.down, "u": $0.up, "md": $0.maxDown, "mu": $0.maxUp] as [String: Any] }
        d["info"] = ["m": mo, "f": fw, "up": upt] as [String: Any]
        if Date().timeIntervalSince(lastHostPush) > 300 {
            lastHostPush = Date()
            await loadHosts()
            let hs = await MainActor.run { hosts }
            d["hosts"] = hs.map { ["n": $0.name, "ip": $0.ip, "a": $0.active, "i": $0.iface, "s": $0.speed] as [String: Any] }
        }
        await Family.shared.send("PATCH", "lagfam/\(Family.shared.fam)/fritz", d)
    }

    private func pull() async {
        guard let d = await Family.shared.get("lagfam/\(Family.shared.fam)/fritz") as? [String: Any] else { await MainActor.run { last = nil; error = "Noch keine FRITZ!Box-Daten geteilt." }; return }
        func n(_ x: [String: Any], _ k: String) -> Int64 { (x[k] as? NSNumber)?.int64Value ?? -1 }
        var st: State?; var err = ""
        if let s = d["state"] as? [String: Any], let ts = s["t"] as? String, let t = Self.iso.date(from: ts) ?? Family.iso(ts) {
            var x = State(t: t, syncDown: n(s, "sd"), syncUp: n(s, "su"), useDown: n(s, "ud"), useUp: n(s, "uu"), uptime: n(s, "up"), link: s["link"] as? String ?? "",
                          noiseDown: Int(n(s, "nd")), noiseUp: Int(n(s, "nu")), attenDown: Int(n(s, "ad")), crc: n(s, "crc"), fec: n(s, "fec"), errSecs: n(s, "es"))
            x.t = t
            if Date().timeIntervalSince(t) < 180 { st = x } else { err = "Das Gerät mit der FRITZ!Box-Anmeldung ist gerade aus (zuletzt \(t.formatted(date: .abbreviated, time: .shortened)))." }
        }
        let ev: [Event] = ((d["events"] as? [String]) ?? []).compactMap { s in
            guard let i = s.firstIndex(of: ";"), let t = Self.iso.date(from: String(s[..<i])) ?? Family.iso(String(s[..<i])) else { return nil }
            return Event(t: t, text: String(s[s.index(after: i)...]))
        }
        let wl: [Wlan] = ((d["wlan"] as? [[String: Any]]) ?? []).map { Wlan(index: 0, channel: Int(n($0, "ch")), clients: Int(n($0, "c")), band: $0["b"] as? String ?? "", ssid: $0["s"] as? String ?? "", standard: $0["st"] as? String ?? "", on: $0["on"] as? Bool ?? false, guest: $0["g"] as? Bool ?? false) }
        let me: [MeshLink] = ((d["mesh"] as? [[String: Any]]) ?? []).map { MeshLink(a: $0["a"] as? String ?? "", b: $0["b"] as? String ?? "", kind: $0["k"] as? String ?? "", down: Int(n($0, "d")), up: Int(n($0, "u")), maxDown: Int(n($0, "md")), maxUp: Int(n($0, "mu"))) }
        let hs: [Host] = ((d["hosts"] as? [[String: Any]]) ?? []).map { Host(name: $0["n"] as? String ?? "", ip: $0["ip"] as? String ?? "", iface: $0["i"] as? String ?? "", active: $0["a"] as? Bool ?? false, speed: Int(n($0, "s"))) }
        let info = d["info"] as? [String: Any]
        await MainActor.run {
            last = st; error = err; events = ev.sorted { $0.t < $1.t }; wlans = wl; mesh = me
            if !hs.isEmpty { hosts = hs.sorted { ($0.active ? 0 : 1, $0.name) < ($1.active ? 0 : 1, $1.name) } }
            if let info { model = info["m"] as? String ?? ""; firmware = info["f"] as? String ?? ""; boxUptime = n(info, "up") }
        }
    }
}

/// Zugangsdaten im Schlüsselbund, nur auf diesem Mac.
enum Keychain {
    static let service = "k0805-fritzbox"
    static func save(_ user: String, _ pw: String) {
        delete()
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: user, kSecValueData as String: Data(pw.utf8)]
        SecItemAdd(q as CFDictionary, nil)
    }
    static func read() -> (String, String)? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecReturnAttributes as String: true, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? [String: Any], let user = d[kSecAttrAccount as String] as? String, let data = d[kSecValueData as String] as? Data else { return nil }
        return (user, String(decoding: data, as: UTF8.self))
    }
    static func delete() { SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary) }
}

enum FritzWindow {
    static func open() { LagWindows.show("fritz", "FRITZ!Box", resizable: true, FritzView()) }
}
