import SwiftUI
import AppKit
import Charts
import CoreWLAN
import CoreLocation

struct LagSample: Identifiable { let id = UUID(); let t: Date; let net: Int; let gw: Int; var ap = -2 } // ms, -1 = weg, -2 = unbekannt

struct LagIncident: Identifiable {
    let id = UUID()
    var start: Date; var end: Date
    var maxMs = 0; var lost = 0; var router = false; var place = ""
    // für die Ursachen-Suche (siehe LagDiagnosis)
    var samples = 0, apSamples = 0, apBad = 0, gwBad = 0, netBad = 0, signal = -1, crowd = -1
    var apKnown = false, direct = false, wired = false, roamed = false, onBattery = false
    var traffic = 0.0
    var band = ""
    var diag: String? = nil, tip: String? = nil
    var cause: String { diag ?? (router ? "Router/WLAN" : "Internet") }
    var seconds: Double { max(1, end.timeIntervalSince(start)) }
}

/// Eine Minute im Verlauf. Fehlt eine Minute, lief die Messung nicht.
struct LagMinute {
    var t: Date; var avg = -1, maxMs = 0, lost = 0, count = 0; var offline = false; var place = ""
    var band = ""
    /// nil = damals noch nicht erfasst
    var devices: Set<String>? = nil
}

enum LagFiles {
    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Toolbox/Lag", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var csv: URL { dir.appendingPathComponent("lags.csv") }
    static func history(_ d: Date) -> URL { dir.appendingPathComponent("verlauf-\(Self.month.string(from: d)).csv") }
    static let month: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    static let stamp: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    static let minute: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()

    static func append(_ url: URL, _ line: String) {
        let data = Data(line.utf8)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: url) }
    }
    static func clean(_ s: String?) -> String { (s ?? "").replacingOccurrences(of: ";", with: ",").replacingOccurrences(of: "\n", with: " ") }

    static func save(_ i: LagIncident) {
        if !FileManager.default.fileExists(atPath: csv.path) { append(csv, "Start;Ende;Sekunden;Max ms;Verloren;Ursache;WLAN %;Ort;Diagnose;Tipp;Band\n") }
        append(csv, "\(stamp.string(from: i.start));\(stamp.string(from: i.end));\(Int(i.seconds));\(i.maxMs);\(i.lost);\(i.router ? "Router / WLAN" : "Internet");\(i.signal >= 0 ? String(i.signal) : "");\(i.place);\(clean(i.diag));\(clean(i.tip));\(i.band)\n")
    }

    static func loadAll() -> [LagIncident] {
        guard let text = try? String(contentsOf: csv, encoding: .utf8) else { return [] }
        var res: [LagIncident] = []
        for line in text.split(separator: "\n").dropFirst() {
            let p = line.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            guard p.count >= 6, let st = stamp.date(from: p[0]) else { continue }
            var i = LagIncident(start: st, end: st.addingTimeInterval(Double(p[2]) ?? 1))
            i.maxMs = Int(p[3]) ?? 0; i.lost = Int(p[4]) ?? 0; i.router = p[5].hasPrefix("Router")
            if p.count > 6 { i.signal = Int(p[6]) ?? -1 }
            if p.count > 7 { i.place = p[7] }
            if p.count > 8, !p[8].isEmpty { i.diag = p[8] }
            if p.count > 9, !p[9].isEmpty { i.tip = p[9] }
            if p.count > 10 { i.band = p[10] }
            res.append(i)
        }
        return res
    }

    static func minutes(from: Date, to: Date) -> [LagMinute] {
        var res: [LagMinute] = []
        var m = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: from))!
        while m <= to {
            if let text = try? String(contentsOf: history(m), encoding: .utf8) {
                for line in text.split(separator: "\n") {
                    let p = line.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
                    guard p.count >= 6, let t = minute.date(from: p[0]), t >= from, t < to else { continue }
                    var r = LagMinute(t: t, avg: Int(p[1]) ?? -1, maxMs: Int(p[2]) ?? 0, lost: Int(p[3]) ?? 0, count: Int(p[4]) ?? 0, offline: p[5] == "1", place: p.count > 6 ? p[6] : "")
                    if p.count > 7 { r.band = p[7] }
                    if p.count > 8, p[8] != "?" { r.devices = Set(p[8].split(separator: "|").map(String.init)) }
                    res.append(r)
                }
            }
            m = Calendar.current.date(byAdding: .month, value: 1, to: m)!
        }
        return res
    }
}

final class LagModel: ObservableObject {
    static let shared = LagModel()
    @Published var samples: [LagSample] = []
    @Published var incidents: [LagIncident] = []
    @Published var gateway: String?
    @AppStorage("lagThreshold") var threshold = 100
    @AppStorage("lagTarget") var target = "1.1.1.1"
    private var open: LagIncident?
    private var good = 0
    private let q = DispatchQueue(label: "ping", qos: .utility)

    // ---------- Orte: jeder WLAN-Sender (Router, Repeater, Powerline) hat eine eigene Kennung (BSSID).
    // macOS gibt sie nur mit Standortfreigabe heraus.
    @Published var bssid: String?
    @Published var ssid: String?
    @Published var signal = -1
    /// "2,4 GHz", "5 GHz", "6 GHz" oder leer
    @Published var band = ""
    @Published var placeNames: [String: String] = UserDefaults.standard.dictionary(forKey: "lagPlaces") as? [String: String] ?? [:] { didSet { UserDefaults.standard.set(placeNames, forKey: "lagPlaces") } }
    var placeSeconds: [String: Double] = UserDefaults.standard.dictionary(forKey: "lagPlaceTime") as? [String: Double] ?? [:]
    var placeReset: [String: Double] = UserDefaults.standard.dictionary(forKey: "lagPlaceReset") as? [String: Double] ?? [:]
    @Published var excluded: [String] = UserDefaults.standard.stringArray(forKey: "lagExcluded") ?? [] { didSet { UserDefaults.standard.set(excluded, forKey: "lagExcluded") } }
    private let loc = CLLocationManager()
    private var tickCount = 0
    var apIP: String?
    var apIsGateway = false
    private var traffic = 0.0
    private var lastBytes: UInt64 = 0
    private var lastBytesT = Date()
    private var crowd = -1
    private var crowdT = Date.distantPast
    private var onBattery = false

    init() {
        incidents = Array(LagFiles.loadAll().suffix(50).reversed())
        // angefangene Minute beim Beenden (auch fürs Update) noch speichern
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in LagModel.shared.flushMinute() }
    }

    var placeKey: String {
        if let s = ssid, excluded.contains(s) { return "" }
        if let b = bssid { return b }
        return ssid == nil && gateway != nil ? "kabel" : ""
    }

    func placeName(_ key: String) -> String {
        if key.isEmpty { return "" }
        if let n = placeNames[key] { return n }
        if key == "kabel" { return "Kabel" }
        return "Sender " + key.split(separator: ":").suffix(2).joined().uppercased()
    }
    func readWifi() {
        let i = CWWiFiClient.shared().interface()
        let b = i?.bssid()?.lowercased(), s = i?.ssid()
        // RSSI (dBm) grob in Prozent wie bei Windows: -100 dBm = 0 %, -50 dBm = 100 %
        let sig = i.map { max(0, min(100, 2 * ($0.rssiValue() + 100))) } ?? -1
        let bd = s == nil ? "" : Self.bandName(i?.wlanChannel()?.channelBand)
        DispatchQueue.main.async { self.bssid = b; self.ssid = s; self.signal = s == nil ? -1 : sig; self.band = bd }
    }
    func askLocation() { loc.requestWhenInUseAuthorization() }
    static func bandName(_ b: CWChannelBand?) -> String {
        switch b {
        case .some(.band2GHz): return "2,4 GHz"
        case .some(.band5GHz): return "5 GHz"
        case .some(.band6GHz): return "6 GHz"
        default: return ""
        }
    }

    /// Lags pro Stunde je Raum (Räume mit mind. 10 Min. Messzeit)
    var placeStats: [(name: String, perHour: Double, count: Int)] {
        rooms().filter { $0.seconds >= 600 }.map { ($0.name, $0.perHour, $0.count) }.sorted { $0.perHour > $1.perHour }
    }

    func start() {
        MacDevices.shared.start()
        q.async { self.loop() }
    }

    private func loop() {
        var n = 0
        while true {
            let t0 = Date()
            if n % 30 == 0 {
                let g = Self.findGateway()
                DispatchQueue.main.async { self.gateway = g }
                findAp(gateway: g)
                onBattery = Self.batteryPowered()
            }
            if n % 10 == 0 { readWifi() }
            measureTraffic()
            n += 1
            let group = DispatchGroup()
            var net = -1, gw = -2, ap = -2
            group.enter(); DispatchQueue.global().async { net = Self.ping(self.target); group.leave() }
            if let g = gateway { group.enter(); DispatchQueue.global().async { gw = Self.ping(g); group.leave() } }
            if let a = apIP { group.enter(); DispatchQueue.global().async { ap = Self.ping(a); group.leave() } }
            group.wait()
            let s = LagSample(t: t0, net: net, gw: gw, ap: ap)
            DispatchQueue.main.async { self.add(s) }
            let wait = 1 - Date().timeIntervalSince(t0)
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        }
    }

    private func add(_ s: LagSample) {
        let key = placeKey
        if !key.isEmpty {
            placeSeconds[key, default: 0] += 1
            tickCount += 1
            if tickCount % 60 == 0 { UserDefaults.standard.set(placeSeconds, forKey: "lagPlaceTime") }
        }
        minute(s, key)
        samples.append(s)
        if samples.count > 180 { samples.removeFirst(samples.count - 180) }
        let offline = s.net == -1 && s.gw < 0 && gateway == nil
        if offline { return }
        let bad = s.net < 0 || s.net > threshold
        let lim = max(30, threshold / 2)
        if bad {
            good = 0
            if open == nil {
                open = LagIncident(start: s.t, end: s.t, place: key)
                open!.apKnown = apIP != nil; open!.direct = apIsGateway; open!.wired = ssid == nil && gateway != nil; open!.signal = signal; open!.band = band
            }
            open!.end = s.t.addingTimeInterval(1)
            open!.samples += 1
            if s.net < 0 { open!.lost += 1 } else { open!.maxMs = max(open!.maxMs, s.net) }
            if s.gw == -1 || s.gw > lim { open!.router = true; open!.gwBad += 1 }
            if s.ap != -2 { open!.apSamples += 1; if s.ap < 0 || s.ap > lim { open!.apBad += 1 } }
            open!.netBad += 1
            if key != open!.place { open!.roamed = true }
            open!.traffic = max(open!.traffic, traffic)
            if onBattery { open!.onBattery = true }
            if signal >= 0 { open!.signal = open!.signal < 0 ? signal : min(open!.signal, signal) }
        } else if var o = open {
            good += 1
            if good >= 3 {
                o.crowd = crowdedChannel()
                LagDiagnosis.apply(&o)
                incidents.insert(o, at: 0); if incidents.count > 50 { incidents.removeLast() }
                LagFiles.save(o)
                open = nil
            }
        }
    }

    var inLag: Bool { open != nil }

    // ---------- Verlauf: pro Minute eine Zeile
    private var minStart = Date.distantPast
    private var mCount = 0, mSum = 0, mOk = 0, mMax = 0, mLost = 0, mOff = 0
    private var mPlace = "", mBand = "", mDevices = ""
    private func minute(_ s: LagSample, _ key: String) {
        let m = Date(timeIntervalSince1970: floor(s.t.timeIntervalSince1970 / 60) * 60)
        if m != minStart {
            flushMinute()
            minStart = m; mCount = 0; mSum = 0; mOk = 0; mMax = 0; mLost = 0; mOff = 0
        }
        mCount += 1
        if s.net == -1 && gateway == nil { mOff += 1 } else if s.net < 0 { mLost += 1 } else { mSum += s.net; mOk += 1; mMax = max(mMax, s.net) }
        mPlace = key; mBand = band; mDevices = MacDevices.shared.currentKeys
    }
    func flushMinute() {
        guard mCount > 0 else { return }
        LagFiles.append(LagFiles.history(minStart), "\(LagFiles.minute.string(from: minStart));\(mOk > 0 ? mSum / mOk : -1);\(mMax);\(mLost);\(mCount);\(mOff * 2 > mCount ? 1 : 0);\(mPlace);\(mBand);\(mDevices)\n")
        mCount = 0
    }

    // ---------- Sender anpingen: Gerät in der ARP-Tabelle mit fast gleicher Kennung wie der WLAN-Sender
    private func findAp(gateway g: String?) {
        guard let b = bssid else { apIP = nil; apIsGateway = false; return }
        let out = Self.run("/usr/sbin/arp", ["-an"])
        let prefix = Self.macPrefix(b)
        var best: String?; var isGw = false
        guard let re = try? NSRegularExpression(pattern: #"\((\d+\.\d+\.\d+\.\d+)\) at ([0-9a-fA-F:]+)"#) else { return }
        for m in re.matches(in: out, range: NSRange(out.startIndex..., in: out)) {
            guard let ipR = Range(m.range(at: 1), in: out), let macR = Range(m.range(at: 2), in: out) else { continue }
            let mac = Self.normMac(String(out[macR]))
            guard Self.macPrefix(mac) == prefix else { continue }
            let ip = String(out[ipR])
            if ip == g { isGw = true } else if best == nil { best = ip }
        }
        apIsGateway = isGw && best == nil
        apIP = apIsGateway ? nil : best
    }
    // macOS kürzt führende Nullen (a:b:c…), deshalb erst auf zwei Stellen bringen
    static func normMac(_ m: String) -> String { m.lowercased().split(separator: ":").map { $0.count == 1 ? "0" + $0 : String($0) }.joined(separator: ":") }
    static func macPrefix(_ mac: String) -> String {
        let p = normMac(mac).split(separator: ":").map(String.init)
        guard p.count == 6 else { return mac }
        return p.prefix(4).joined(separator: ":") + ":" + String(p[4].prefix(1))
    }

    private func measureTraffic() {
        var total: UInt64 = 0
        var ifa: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifa) == 0, let first = ifa else { return }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            if let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK), let data = cur.pointee.ifa_data {
                let name = String(cString: cur.pointee.ifa_name)
                if name.hasPrefix("en") {
                    let d = data.assumingMemoryBound(to: if_data.self).pointee
                    total += UInt64(d.ifi_ibytes) + UInt64(d.ifi_obytes)
                }
            }
            p = cur.pointee.ifa_next
        }
        freeifaddrs(ifa)
        let now = Date()
        if lastBytes > 0, total >= lastBytes { traffic = Double(total - lastBytes) * 8 / 1e6 / max(0.2, now.timeIntervalSince(lastBytesT)) }
        lastBytes = total; lastBytesT = now
    }

    private func crowdedChannel() -> Int {
        guard ssid != nil else { return -1 }
        if Date().timeIntervalSince(crowdT) > 300 {
            crowdT = Date()
            DispatchQueue.global(qos: .utility).async {
                guard let i = CWWiFiClient.shared().interface(), let mine = i.wlanChannel()?.channelNumber,
                      let nets = try? i.scanForNetworks(withSSID: nil) else { return }
                let n = nets.filter { $0.wlanChannel?.channelNumber == mine && $0.rssiValue > -80 }.count
                DispatchQueue.main.async { self.crowd = max(0, n - 1) }
            }
        }
        return crowd
    }

    static func batteryPowered() -> Bool { run("/usr/bin/pmset", ["-g", "batt"]).contains("'Battery Power'") }

    // ---------- Räume
    struct Room: Identifiable { var id: String { name }; var name: String; var keys: [String]; var seconds: Double; var count: Int; var here: Bool
        var perHour: Double { seconds < 60 ? 0 : Double(count) / (seconds / 3600) } }

    func counts(_ i: LagIncident, _ key: String) -> Bool { i.place == key && i.start.timeIntervalSince1970 > (placeReset[key] ?? 0) }

    func rooms(all: [LagIncident]? = nil) -> [Room] {
        let incs = all ?? incidents
        var keys = Set(placeSeconds.keys); keys.formUnion(placeNames.keys)
        var res: [String: Room] = [:]
        for k in keys {
            let n = placeName(k)
            var r = res[n] ?? Room(name: n, keys: [], seconds: 0, count: 0, here: false)
            r.keys.append(k); r.seconds += placeSeconds[k] ?? 0
            r.count += incs.filter { counts($0, k) }.count
            if k == placeKey { r.here = true }
            res[n] = r
        }
        return res.values.sorted { ($0.here ? 1 : 0, $0.seconds) > ($1.here ? 1 : 0, $1.seconds) }
    }
    func rename(_ r: Room, _ name: String) {
        let v = name.trimmingCharacters(in: .whitespaces); guard !v.isEmpty else { return }
        for k in r.keys { placeNames[k] = v }
    }
    func detach(_ key: String) { placeNames[key] = nil }
    func delete(_ r: Room, keepName: Bool = false) {
        let now = Date().timeIntervalSince1970
        for k in r.keys { if !keepName { placeNames[k] = nil }; placeSeconds[k] = nil; placeReset[k] = now }
        UserDefaults.standard.set(placeSeconds, forKey: "lagPlaceTime"); UserDefaults.standard.set(placeReset, forKey: "lagPlaceReset")
        objectWillChange.send()
    }

    static func run(_ path: String, _ args: [String]) -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return "" }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        return out
    }

    static func ping(_ host: String) -> Int {
        let out = run("/sbin/ping", ["-c", "1", "-t", "1", host])
        guard let r = out.range(of: #"time=([\d.]+)"#, options: .regularExpression) else { return -1 }
        return max(1, Int((Double(out[r].dropFirst(5)) ?? 0).rounded()))
    }

    static func findGateway() -> String? {
        let out = run("/sbin/route", ["-n", "get", "default"])
        for line in out.split(separator: "\n") where line.contains("gateway:") {
            return line.split(separator: ":").last.map { $0.trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }
}

/// Woran lag der Lag? Gleiche Regeln wie unter Windows.
enum LagDiagnosis {
    static func apply(_ i: inout LagIncident) {
        var (d, t) = find(i)
        // Funk-Empfänger und Bluetooth funken auch auf 2,4 GHz
        let radios = MacDevices.shared.current.filter(\.radio).map(\.name)
        if i.band == "2,4 GHz", !radios.isEmpty, d.contains("WLAN") || d.contains("Kanal") || d.contains("Störung") {
            t += " Gerade verbunden und ebenfalls auf 2,4 GHz: " + radios.joined(separator: ", ") + "."
        }
        // Was die FRITZ!Box selbst gesehen hat, ist genauer als jede Vermutung von außen
        let fz = Fritz.shared
        let ev = fz.near(i.start, i.end)
        if ev.contains(where: { $0.text.hasPrefix("Internet neu verbunden") || $0.text.hasPrefix("DSL-Leitung weg") }) {
            d = "Internet neu verbunden (FRITZ!Box)"; t = "Die FRITZ!Box hat die Internetverbindung verloren und neu aufgebaut. Passiert das öfter, beim Anbieter eine Leitungsprüfung anfragen."
        } else if ev.contains(where: { $0.text.hasPrefix("Leitung neu synchronisiert") || $0.text.hasPrefix("Viele Leitungsfehler") }) {
            d = "Störung auf der DSL-Leitung"; t = "Die FRITZ!Box hat gleichzeitig Leitungsfehler gesehen. Das liegt an der Leitung, nicht an deinem WLAN."
        } else if let s = fz.last, Date().timeIntervalSince(s.t) < 40, s.usePct >= 85 || s.usePctUp >= 85, i.traffic <= 15, d.hasPrefix("Internet") {
            let pct = Int(s.usePct >= 85 ? s.usePct : s.usePctUp)
            d = "Leitung voll ausgelastet"; t = "Das ganze Haus hat gerade \(pct) % der Leitung genutzt, also lädt oder streamt jemand anderes viel."
        }
        if let w = fz.weakLink(), d.contains("Powerline") || d.contains("Sender") || d.contains("WLAN") || d.contains("Verbindung") {
            t += " Laut FRITZ!Box schafft die \(w.kind)-Strecke \(w.a) ↔ \(w.b) gerade nur \(w.down) Mbit/s" + (w.maxDown > 0 ? " (möglich wären \(w.maxDown))." : ".")
        }
        i.diag = d; i.tip = t
    }

    static func find(_ i: LagIncident) -> (String, String) {
        let n = Double(max(1, i.samples))
        let ap = i.apSamples == 0 ? -1 : Double(i.apBad) / Double(i.apSamples), gw = Double(i.gwBad) / n
        let weak = i.signal >= 0 && i.signal < 45, veryWeak = i.signal >= 0 && i.signal < 30
        if i.roamed { return ("Senderwechsel", "Der Mac ist während des Lags zwischen FRITZ!Box, Repeater oder Powerline-WLAN gesprungen. Steht er genau zwischen zwei Sendern, hilft es, einen etwas zu versetzen.") }
        if i.traffic > 15 { return ("Eigener Datenverkehr", "Gerade liefen etwa \(Int(i.traffic)) Mbit/s über diesen Mac (Updates, iCloud, Downloads, Streams). Das füllt die Leitung.") }
        if i.wired {
            if gw >= 0.5 { return ("Kabel oder FRITZ!Box", "Schon die FRITZ!Box antwortet langsam, obwohl du per Kabel dran bist. Kabel/Switch prüfen oder die FRITZ!Box neu starten.") }
            return internet(i)
        }
        if i.apKnown {
            if ap >= 0.5 {
                if veryWeak { return ("Sehr schwaches WLAN", "Nur \(i.signal) % Signal zum Sender im Raum. Näher ran, Tür auf oder den Sender höher stellen.") }
                if weak { return ("Schwaches WLAN zum Sender", "\(i.signal) % Signal zum Repeater/Powerline-WLAN. Schon wenige Meter oder eine Wand weniger helfen.") }
                if i.crowd >= 6 { return ("Überfüllter WLAN-Kanal", "\(i.crowd) andere WLANs auf demselben Kanal. In der FRITZ!Box automatische Kanalwahl einschalten oder 5 GHz nutzen.") }
                if i.onBattery { return ("WLAN-Energiesparen", "Im Akkubetrieb spart macOS am WLAN. Mac einstecken.") }
                return ("Störung im WLAN zum Sender", "Das Signal ist eigentlich gut, trotzdem hakt das WLAN zum Sender im Raum. Oft stören Mikrowelle, Bluetooth oder Nachbar-WLANs.")
            }
            if gw >= 0.5 { return ("Powerline / Verbindung zur FRITZ!Box", "Zum Sender im Raum ist alles schnell, erst auf dem Weg vom Sender zur FRITZ!Box hakt es. Bei Powerline: Adapter direkt in die Wandsteckdose (keine Mehrfachsteckdose), Ladegeräte daneben abziehen, Adapter neu koppeln.") }
            return internet(i)
        }
        if gw >= 0.5 {
            let wo = i.direct ? "zur FRITZ!Box" : "zum Sender"
            if veryWeak { return ("Sehr schwaches WLAN", "Nur \(i.signal) % Signal \(wo). Näher ran oder einen Repeater/Powerline-Adapter in den Raum.") }
            if weak { return ("Schwaches WLAN", "\(i.signal) % Signal \(wo). Etwas näher ran oder 5 GHz statt 2,4 GHz nutzen.") }
            if i.crowd >= 6 { return ("Überfüllter WLAN-Kanal", "\(i.crowd) andere WLANs auf demselben Kanal. Automatische Kanalwahl in der FRITZ!Box einschalten.") }
            if i.onBattery { return ("WLAN-Energiesparen", "Im Akkubetrieb spart macOS am WLAN. Mac einstecken.") }
            if i.direct { return ("WLAN oder FRITZ!Box", "Schon die FRITZ!Box antwortet langsam. Entweder stört etwas im WLAN, oder die Box ist gerade ausgelastet.") }
            return ("WLAN oder Powerline", "Schon die FRITZ!Box antwortet langsam. Ob es am WLAN im Raum oder an der Powerline-Strecke liegt, ließ sich nicht trennen, weil der Sender nicht antwortet.")
        }
        return internet(i)
    }

    static func internet(_ i: LagIncident) -> (String, String) {
        if i.lost * 2 > i.samples { return ("Internet bricht ab", "Im Heimnetz ist alles schnell, aber Pakete ins Internet gehen verloren. In der FRITZ!Box unter „DSL-Informationen“ auf Fehler schauen, bei Häufung Telekom-Störung melden.") }
        return ("Internet langsam", "Bis zur FRITZ!Box ist alles schnell, erst danach (DSL / Telekom) wird es langsam. Passiert das abends öfter, ist die Leitung im Viertel ausgelastet.")
    }
}

struct LagView: View {
    @ObservedObject var m = LagModel.shared

    func color(_ ms: Int) -> Color { ms < 0 ? AppleColor.red : ms > m.threshold ? AppleColor.red : ms > m.threshold / 2 ? AppleColor.orange : AppleColor.green }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                big("Internet", m.samples.last?.net ?? -2)
                big("Router", m.samples.last?.gw ?? -2)
            }
            chart
            lagList
            places
            placeRow
            HStack {
                Button("Verlauf") { LagWindows.history() }
                Button("Speedtest") { LagWindows.speed() }
                Button("Räume") { LagWindows.rooms() }
                Button("WLAN") { LagWindows.wifi() }
                Spacer()
            }.controlSize(.small)
            Picker("Lag ab", selection: $m.threshold) {
                Text("50 ms").tag(50); Text("100 ms").tag(100); Text("150 ms").tag(150); Text("200 ms").tag(200)
            }.pickerStyle(.segmented).controlSize(.small)
        }
    }

    // In Teile zerlegt, weil der Swift-Compiler den ganzen Block sonst nicht in vertretbarer Zeit prüft
    var chart: some View {
        let recent: [LagSample] = Array(m.samples.suffix(120))
        let gw = recent.filter { $0.gw >= 0 }, net = recent.filter { $0.net >= 0 }
        return Chart {
            RuleMark(y: .value("Grenze", m.threshold)).foregroundStyle(AppleColor.red.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            ForEach(gw) { s in
                LineMark(x: .value("Zeit", s.t), y: .value("ms", s.gw), series: .value("Linie", "Router")).foregroundStyle(.gray)
            }
            ForEach(net) { s in
                LineMark(x: .value("Zeit", s.t), y: .value("ms", s.net), series: .value("Linie", "Internet")).foregroundStyle(AppleColor.blue)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks(position: .leading) }
        .frame(height: 120)
        .padding(10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    func detail(_ x: LagIncident) -> String {
        var t = "\(Int(x.seconds)) s"
        if x.maxMs > 0 { t += " · max \(x.maxMs) ms" }
        if !x.place.isEmpty { t += " · " + m.placeName(x.place) }
        if !x.band.isEmpty { t += " · " + x.band }
        return t
    }

    var lagList: some View {
        let today = m.incidents.filter { Calendar.current.isDateInToday($0.start) }.count
        let shown: [LagIncident] = Array(m.incidents.prefix(5))
        return Section2(title: "Lags (\(today) heute)") {
            if m.incidents.isEmpty {
                Text("Noch keine").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, x in
                incidentRow(x, last: i == shown.count - 1)
            }
        }
    }

    func incidentRow(_ x: LagIncident, last: Bool) -> some View {
        let col: Color = x.router ? AppleColor.orange : AppleColor.blue
        return Row(last: last) {
            Circle().fill(col).frame(width: 8, height: 8)
            Text(x.start.formatted(date: .omitted, time: .standard)).monospacedDigit()
            Text(detail(x)).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Text(x.cause).font(.caption.weight(.semibold)).foregroundStyle(x.router ? AppleColor.orange : Color.primary).lineLimit(1)
        }
        .help(x.tip ?? "")
    }

    @ViewBuilder var places: some View {
        let stats = m.placeStats
        if stats.count > 1 || stats.first.map({ $0.count > 0 }) == true {
            Section2(title: "Nach Ort") {
                ForEach(Array(stats.prefix(3).enumerated()), id: \.offset) { i, p in
                    Row(last: i == min(2, stats.count - 1)) {
                        Text(p.name).lineLimit(1)
                        Spacer()
                        Text(String(format: "%.1f / Std.", p.perHour)).foregroundStyle(rateColor(p.perHour)).monospacedDigit()
                    }
                }
            }
        }
    }

    func rateColor(_ r: Double) -> Color { r >= 2 ? AppleColor.red : r >= 0.5 ? AppleColor.orange : AppleColor.green }

    var placeRow: some View {
        HStack {
            if let b = m.bssid {
                Image(systemName: "wifi").foregroundStyle(.secondary)
                Text(m.placeName(b) + (m.band.isEmpty ? "" : " · " + m.band)).lineLimit(1)
                Menu("Ort") {
                    Button("Benennen…") { namePlace(b) }
                    ForEach(m.rooms().filter { !$0.keys.contains(b) && !$0.name.hasPrefix("Sender ") && $0.name != "Kabel" }) { r in
                        Button("Gehört zu „\(r.name)“") { m.placeNames[b] = r.name }
                    }
                    if let s = m.ssid { Button("„\(s)“ ist kein Ort (z. B. Hotspot)") { m.excluded.append(s) } }
                }.menuStyle(.borderlessButton).fixedSize()
            } else {
                Button("Ort erkennen (braucht Standortfreigabe)") { m.askLocation() }.buttonStyle(.link)
            }
            Spacer()
        }.font(.callout)
    }

    func namePlace(_ key: String) {
        if let v = LagWindows.ask("Wo bist du gerade?", m.placeNames[key] ?? "") { m.placeNames[key] = v.isEmpty ? nil : v }
    }

    func big(_ label: String, _ v: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(v == -2 ? "–" : v < 0 ? "weg" : "\(v) ms").font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(v == -2 ? .secondary : color(v))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
