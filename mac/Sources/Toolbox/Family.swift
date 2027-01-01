import SwiftUI
import AppKit
import CryptoKit

/// Familien-Netz wie unter Windows: /lagfam/{uid des Besitzers}/dev/{gerät}. Andere Geräte treten mit Code bei
/// und bekommen eine anonyme Anmeldung, die nur das Familien-Netz sieht.
final class Family: ObservableObject {
    static let shared = Family()
    static let apiKey = "AIzaSyCxl_GVKhhYPM83mdsQDd64vT8qjWM0DMM"
    static let db = "https://aufgaben-snyc-default-rtdb.europe-west1.firebasedatabase.app"

    struct Device: Identifiable { var id: String; var name = ""; var seen = Date.distantPast; var avg = -1, jitter = -1, loss = 0, signal = -1; var lag = false; var place = "", band = "", os = "", uid = ""
        var me: Bool { id == Family.deviceId }
        var online: Bool { Date().timeIntervalSince(seen) < 180 }
    }

    @AppStorage("famShare") var share = false { didSet { objectWillChange.send() } }
    @AppStorage("famDeviceName") var deviceName = Host.current().localizedName ?? "Mac"
    @AppStorage("famGuestUid") private var guestUid = ""
    @AppStorage("famGuestRefresh") private var guestRefresh = ""
    @AppStorage("famId") private var guestFam = ""
    @AppStorage("famBy") var familyOf = ""
    @Published var devices: [Device] = []
    @Published var lastError = ""
    @Published var lastUpload: Date?
    private var token = "", tokenUntil = Date.distantPast
    private var timer: Timer?
    private var lastMinute = Date().addingTimeInterval(-120)
    private var lastInc = Date()

    static var deviceId: String {
        if let d = UserDefaults.standard.string(forKey: "famDeviceId") { return d }
        let d = "mac-" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        UserDefaults.standard.set(d, forKey: "famDeviceId"); return d
    }

    var guest: Bool { !guestUid.isEmpty && !guestFam.isEmpty }
    var owner: Bool { !guest && TasksModel.shared.signedIn }
    var signedIn: Bool { guest || owner }
    /// FRITZ!Box nur mit Konto oder Familien-Code
    var visible: Bool { signedIn }
    var fam: String { guest ? guestFam : TasksModel.shared.uidPublic }
    var summary: String { !signedIn ? "Mit Code beitreten oder in Aufgaben anmelden" : !share ? "Aus" : lastError.isEmpty ? "Teilt mit den anderen Geräten" : lastError }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { await self?.tick() } }
    }

    // MARK: Anmeldung

    func idToken() async -> String? {
        if !guest { return await TasksModel.shared.token() }
        if !token.isEmpty && Date() < tokenUntil { return token }
        guard let url = URL(string: "https://securetoken.googleapis.com/v1/token?key=\(Self.apiKey)") else { return nil }
        var req = URLRequest(url: url); req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = "grant_type=refresh_token&refresh_token=\(guestRefresh)".data(using: .utf8)
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let t = j["id_token"] as? String else { return nil }
        token = t; tokenUntil = Date().addingTimeInterval(3000)
        if let rt = j["refresh_token"] as? String { guestRefresh = rt }
        return t
    }

    func url(_ path: String, _ t: String, _ q: String = "") -> URL? { URL(string: "\(Self.db)/\(path).json?auth=\(t)\(q)") }

    @discardableResult
    func send(_ method: String, _ path: String, _ value: Any?) async -> Bool {
        guard let t = await idToken(), let u = url(path, t) else { return false }
        var req = URLRequest(url: u); req.httpMethod = method
        if let value { req.httpBody = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) }
        guard let (_, r) = try? await URLSession.shared.data(for: req) else { return false }
        return (r as? HTTPURLResponse)?.statusCode == 200
    }

    func get(_ path: String, _ q: String = "") async -> Any? {
        guard let t = await idToken(), let u = url(path, t, q), let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
    }

    static let codeChars = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    static func clean(_ s: String) -> String { String(s.uppercased().filter { codeChars.contains($0) }) }
    static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    @MainActor func createCode() async -> (String?, String?) {
        guard owner else { return (nil, "Codes gibt's nur mit dem Aufgaben-Konto.") }
        await dropCodes(all: true)
        let code = String((0..<8).map { _ in Self.codeChars.randomElement()! })
        let val: [String: Any] = ["fam": fam, "exp": Self.nowMs + 15 * 60 * 1000, "by": TasksModel.shared.email]
        guard await send("PUT", "lagcodes/\(code)", val) else { return (nil, "Firebase lässt das noch nicht zu: Die Regeln fürs Familien-Netz fehlen.") }
        var codes = UserDefaults.standard.stringArray(forKey: "famCodes") ?? []
        codes.append("\(code)|\(val["exp"]!)"); UserDefaults.standard.set(codes, forKey: "famCodes")
        return (String(code.prefix(4)) + "-" + String(code.suffix(4)), nil)
    }

    /// Benutzte oder abgelaufene Codes aus Firebase löschen.
    func dropCodes(all: Bool = false) async {
        var codes = UserDefaults.standard.stringArray(forKey: "famCodes") ?? []
        guard !codes.isEmpty, owner else { return }
        let members = (await get("lagfam/\(fam)/members") as? [String: Any])?.values.compactMap { $0 as? String } ?? []
        var keep: [String] = []
        for e in codes {
            let p = e.split(separator: "|").map(String.init)
            let exp = p.count > 1 ? Int64(p[1]) ?? 0 : 0
            if !all && exp > Self.nowMs && !members.contains(p[0]) { keep.append(e); continue }
            if !(await send("DELETE", "lagcodes/\(p[0])", nil)) { keep.append(e) }
        }
        codes = keep; UserDefaults.standard.set(codes, forKey: "famCodes")
    }

    @MainActor func join(_ text: String) async -> String? {
        let code = Self.clean(text)
        guard code.count == 8 else { return "Der Code hat 8 Zeichen, z. B. K7F3-9QX2." }
        guard let u = URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=\(Self.apiKey)") else { return "Fehler" }
        var req = URLRequest(url: u); req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = "{\"returnSecureToken\":true}".data(using: .utf8)
        guard let (d, r) = try? await URLSession.shared.data(for: req), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return "Keine Verbindung." }
        guard (r as? HTTPURLResponse)?.statusCode == 200, let id = j["idToken"] as? String, let me = j["localId"] as? String, let rt = j["refreshToken"] as? String else {
            let msg = ((j["error"] as? [String: Any])?["message"] as? String) ?? ""
            return msg.contains("OPERATION_NOT_ALLOWED") || msg.contains("ADMIN_ONLY") ? "In Firebase ist „Anonym“ als Anmeldung noch aus." : "Anmeldung fehlgeschlagen."
        }
        guard let cu = url("lagcodes/\(code)", id), let (cd, cr) = try? await URLSession.shared.data(from: cu) else { return "Keine Verbindung." }
        if let s = (cr as? HTTPURLResponse)?.statusCode, s == 401 || s == 403 { return "Firebase lässt das noch nicht zu: Die Regeln fürs Familien-Netz fehlen." }
        guard let c = try? JSONSerialization.jsonObject(with: cd, options: [.fragmentsAllowed]) as? [String: Any], let f = c["fam"] as? String else { return "Den Code gibt's nicht. Vertippt?" }
        if let exp = (c["exp"] as? NSNumber)?.int64Value, exp < Self.nowMs { return "Der Code ist abgelaufen. Lass dir einen neuen geben." }
        guard let mu = url("lagfam/\(f)/members/\(me)", id) else { return "Fehler" }
        var mreq = URLRequest(url: mu); mreq.httpMethod = "PUT"; mreq.httpBody = try? JSONSerialization.data(withJSONObject: code, options: [.fragmentsAllowed])
        guard let (_, mr) = try? await URLSession.shared.data(for: mreq), (mr as? HTTPURLResponse)?.statusCode == 200 else { return "Beitreten hat nicht geklappt (Code abgelaufen?)." }
        guestUid = me; guestRefresh = rt; guestFam = f; familyOf = c["by"] as? String ?? ""
        token = id; tokenUntil = Date().addingTimeInterval(3000)
        share = true
        objectWillChange.send()
        await tick()
        return nil
    }

    func leave() { guestUid = ""; guestRefresh = ""; guestFam = ""; familyOf = ""; token = ""; devices = []; objectWillChange.send() }

    func kick(_ d: Device) async {
        guard owner else { return }
        await send("DELETE", "lagfam/\(fam)/dev/\(d.id)", nil)
        if !d.uid.isEmpty { await send("DELETE", "lagfam/\(fam)/members/\(d.uid)", nil) }
        await refresh()
    }

    // MARK: Hochladen

    static func ticks(_ d: Date) -> String { String(Int64((d.timeIntervalSince1970 + 62_135_596_800) * 10_000_000)) }
    static let day: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyyMMdd"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    static let hm: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HHmm"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()

    func tick() async {
        guard signedIn else { return }
        if owner { await dropCodes() }
        if share { await upload() }
        await refresh()
        await Fritz.shared.familyTick()
    }

    func upload() async {
        let m = LagModel.shared
        let recent = await MainActor.run { Array(m.samples.suffix(60)) }
        let ok = recent.filter { $0.net >= 0 }
        let avg = ok.isEmpty ? -1 : ok.map(\.net).reduce(0, +) / ok.count
        var jitter = -1
        if ok.count > 1 { jitter = zip(ok.dropFirst(), ok).map { abs($0.net - $1.net) }.reduce(0, +) / (ok.count - 1) }
        let loss = recent.isEmpty ? 0 : (recent.count - ok.count) * 100 / recent.count
        let (place, band, signal, lag) = await MainActor.run { (m.bssid.map { m.placeName($0) } ?? "", m.band, m.signal, m.incidents.last.map { Date().timeIntervalSince($0.end) < 5 } ?? false) }
        let me = guest ? guestUid : TasksModel.shared.uidPublic
        let live: [String: Any] = ["name": deviceName, "t": ISO8601DateFormatter().string(from: Date()), "avg": avg, "jitter": jitter, "loss": loss, "lag": lag,
                                   "place": place, "band": band, "signal": signal, "os": "macOS", "uid": me]
        let dev = "lagfam/\(fam)/dev/\(Self.deviceId)"
        var good = await send("PUT", "\(dev)/live", live)
        if !good && guest { await MainActor.run { lastError = "Kein Zugriff mehr – wurde dieses Gerät entfernt?" }; return }
        // Minuten seit dem letzten Mal, Format wie unter Windows: avg,max,lost,count,offline
        let mins = LagFiles.minutes(from: lastMinute, to: Date())
        var byDay: [String: [String: Any]] = [:]
        for r in mins { byDay[Self.day.string(from: r.t), default: [:]][Self.hm.string(from: r.t)] = "\(r.avg),\(r.maxMs),\(r.lost),\(r.count),\(r.offline ? 1 : 0)" }
        for (d, rows) in byDay where !(await send("PATCH", "\(dev)/min/\(d)", rows)) { good = false }
        if good, let last = mins.last { lastMinute = last.t.addingTimeInterval(1) }
        let incs = LagFiles.loadAll().filter { $0.start > lastInc }
        if !incs.isEmpty {
            var patch: [String: Any] = [:]
            for i in incs { patch[Self.ticks(i.start)] = "\(Int(i.seconds)),\(i.maxMs),\(i.lost),\(i.cause.replacingOccurrences(of: ",", with: " "))" }
            if await send("PATCH", "\(dev)/inc", patch) { lastInc = incs.map(\.start).max() ?? lastInc } else { good = false }
        }
        await MainActor.run { if good { lastUpload = Date(); lastError = "" } else { lastError = "Hochladen hat nicht geklappt." } }
    }

    func refresh() async {
        guard signedIn, share, let ids = await get("lagfam/\(fam)/dev", "&shallow=true") as? [String: Any] else { return }
        var res: [Device] = []
        for id in ids.keys {
            var d = Device(id: id, name: id)
            if let l = await get("lagfam/\(fam)/dev/\(id)/live") as? [String: Any] {
                d.name = l["name"] as? String ?? id
                if let t = l["t"] as? String { d.seen = ISO8601DateFormatter().date(from: t) ?? Self.iso(t) ?? .distantPast }
                d.avg = (l["avg"] as? NSNumber)?.intValue ?? -1; d.jitter = (l["jitter"] as? NSNumber)?.intValue ?? -1
                d.loss = (l["loss"] as? NSNumber)?.intValue ?? 0; d.signal = (l["signal"] as? NSNumber)?.intValue ?? -1
                d.lag = l["lag"] as? Bool ?? false; d.place = l["place"] as? String ?? ""; d.band = l["band"] as? String ?? ""
                d.os = l["os"] as? String ?? ""; d.uid = l["uid"] as? String ?? ""
            }
            res.append(d)
        }
        let sorted = res.sorted { ($0.me ? 0 : 1, $0.name) < ($1.me ? 0 : 1, $1.name) }
        await MainActor.run { devices = sorted }
    }

    /// Windows schreibt Zeiten mit Bruchteilen von Sekunden
    static func iso(_ s: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        return f.date(from: String(s.prefix(23)) + "Z")
    }
}

enum FamilyWindow {
    static func open() { LagWindows.show("family", "Familien-Netz", resizable: true, FamilyView()) }
}

struct FamilyView: View {
    @ObservedObject private var f = Family.shared
    @State private var code = ""
    @State private var myCode = ""
    @State private var codeUntil = Date.distantPast
    @State private var msg = ""
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !f.signedIn { joinView } else { mainView }
            }
            .padding(20)
        }
        .frame(minWidth: 560, minHeight: 480)
        .task { await f.refresh() }
    }

    var joinView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Familien-Netz").font(.title2.weight(.bold))
            Text("Mehrere Geräte im Haus messen gemeinsam. Dann siehst du, ob ein Lag alle trifft (FRITZ!Box oder Internet) oder nur ein Gerät.").foregroundStyle(.secondary)
            Text("Mit Code beitreten").font(.headline).padding(.top, 6)
            Text("Den Code bekommst du am Gerät mit dem Konto: Familien-Netz → Code erstellen. Kein neues Konto nötig, und dieses Gerät sieht danach nur das Familien-Netz.").font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("XXXX-XXXX", text: $code).textFieldStyle(.roundedBorder).font(.title3.monospaced()).frame(width: 180)
                    .onChange(of: code) { old, new in code = Self.format(new, deleting: new.count < old.count) }
                GlassButton(title: busy ? "Trete bei …" : "Beitreten", prominent: true) {
                    busy = true
                    Task { let e = await f.join(code); busy = false; msg = e ?? "" }
                }.disabled(busy)
            }
            if !msg.isEmpty { Text(msg).foregroundStyle(AppleColor.red) }
            Text("Am eigenen Mac mit Konto: in Aufgaben anmelden, dann ist das Familien-Netz automatisch deins.").font(.caption).foregroundStyle(.secondary).padding(.top, 8)
        }
    }

    /// Strich nach vier Zeichen von selbst, beim Löschen nicht sofort wieder.
    static func format(_ s: String, deleting: Bool) -> String {
        let raw = String(Family.clean(s).prefix(8))
        if raw.count > 4 || (raw.count == 4 && !deleting) { return String(raw.prefix(4)) + "-" + String(raw.dropFirst(4)) }
        return raw
    }

    var mainView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Section2(title: "Dieses Gerät") {
                Row { Text("Name"); Spacer(); TextField("", text: $f.deviceName).textFieldStyle(.roundedBorder).frame(width: 220) }
                Row { Toggle("Messwerte teilen", isOn: $f.share).toggleStyle(.switch) }
                Row(last: true) {
                    Text(f.guest ? "Mit Code beigetreten" + (f.familyOf.isEmpty ? "" : " (Familien-Netz von \(f.familyOf))") + ". Sieht nur das Familien-Netz." : "Nutzt das Aufgaben-Konto.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if f.guest { Button("Verlassen") { f.leave() }.buttonStyle(.borderless) }
                }
            }
            if f.owner {
                Section2(title: "Anderes Gerät hinzufügen") {
                    Row {
                        GlassButton(title: myCode.isEmpty || Date() > codeUntil ? "Code erstellen" : "Neuer Code") {
                            Task { let r = await f.createCode(); myCode = r.0 ?? ""; msg = r.1 ?? ""; codeUntil = Date().addingTimeInterval(900) }
                        }
                        if !myCode.isEmpty && Date() < codeUntil { Text(myCode).font(.title.monospaced().weight(.bold)).textSelection(.enabled) }
                        Spacer()
                    }
                    Row(last: true) {
                        Text(!msg.isEmpty ? msg : "Gilt 15 Minuten. Das andere Gerät sieht damit nur das Familien-Netz, nicht dein Konto.")
                            .font(.caption).foregroundStyle(msg.isEmpty ? Color.secondary : AppleColor.red)
                    }
                }
            }
            Section2(title: "Geräte") {
                if f.devices.isEmpty { Row(last: true) { Text(f.share ? "Noch keine Geräte." : "Erst „Messwerte teilen“ einschalten.").foregroundStyle(.secondary) } }
                ForEach(Array(f.devices.enumerated()), id: \.element.id) { i, d in deviceRow(d, last: i == f.devices.count - 1) }
            }
        }
    }

    func deviceRow(_ d: Family.Device, last: Bool) -> some View {
        Row(last: last) {
            Circle().fill(!d.online ? Color.secondary : d.lag ? AppleColor.red : AppleColor.green).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.name + (d.me ? "  (dieses Gerät)" : "")).fontWeight(.semibold)
                Text(d.online ? "Ping \(d.avg >= 0 ? "\(d.avg) ms" : "–") · Jitter \(d.jitter >= 0 ? "\(d.jitter) ms" : "–") · Verlust \(d.loss) %" + (d.place.isEmpty ? "" : " · \(d.place)") + (d.band.isEmpty ? "" : " · \(d.band)") : "offline")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if f.owner && !d.me { Button(role: .destructive) { Task { await f.kick(d) } } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Aus dem Familien-Netz entfernen") }
        }
    }
}
