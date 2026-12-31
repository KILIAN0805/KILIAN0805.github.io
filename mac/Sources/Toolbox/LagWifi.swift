import SwiftUI
import AppKit
import CoreWLAN
import Security

// MARK: - Geräte (USB, Bluetooth)

/// Merkt sich jede Minute, welche USB- und Bluetooth-Geräte verbunden sind – für den Vergleich „mehr Lags mit Gerät X?“.
final class MacDevices {
    static let shared = MacDevices()
    struct Dev: Hashable { var key: String; var name: String; var kind: String   // "funk", "usb", "bt"
        var radio: Bool { kind == "funk" || kind == "bt" } }

    private let lock = NSLock()
    private var _current: [Dev] = []
    private var ready = false
    private var started = false
    var current: [Dev] { lock.lock(); defer { lock.unlock() }; return _current }
    /// "?" solange der erste Suchlauf noch läuft
    var currentKeys: String { lock.lock(); defer { lock.unlock() }; return ready ? _current.map(\.key).joined(separator: "|") : "?" }

    private var names: [String: [String]] {
        get { UserDefaults.standard.dictionary(forKey: "lagDeviceNames") as? [String: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "lagDeviceNames") }
    }

    func start() {
        guard !started else { return }
        started = true
        let t = Thread { [weak self] in
            while true { self?.scan(); Thread.sleep(forTimeInterval: 60) }
        }
        t.qualityOfService = .background
        t.start()
    }

    func info(_ key: String) -> Dev {
        if let n = names[key], n.count >= 2 { return Dev(key: key, name: n[1], kind: n[0]) }
        return Dev(key: key, name: key, kind: "usb")
    }

    private static let boring = try! NSRegularExpression(pattern: "hub|root|host controller|camera|kamera|facetime|t2|apple internal|keyboard backlight|touch bar|ambient|bluetooth usb|billboard|usb3\\.\\d bus|usb 3\\.\\d bus|usb31bus|usb bus", options: .caseInsensitive)
    private static let radioName = try! NSRegularExpression(pattern: "receiver|empfänger|unifying|lightspeed|bolt|dongle|wireless|nano|2\\.4\\s*g", options: .caseInsensitive)
    private static let radioPids: Set<String> = ["046D:C52B", "046D:C534", "046D:C539", "046D:C53A", "046D:C53D", "046D:C541", "046D:C545", "046D:C547", "046D:C548", "046D:C52F", "046D:C531", "046D:C537", "1532:0084", "1532:00B7", "1038:1852"]

    private static func matches(_ r: NSRegularExpression, _ s: String) -> Bool { r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    /// "0x046d  (Logitech Inc.)" oder eine Zahl → ("046D", "Logitech Inc.")
    private static func hex(_ v: Any?) -> (String, String) {
        if let n = v as? NSNumber { return (String(format: "%04X", n.intValue), "") }
        guard let s = v as? String else { return ("", "") }
        var id = ""
        if let r = s.range(of: "0x[0-9a-fA-F]{1,4}", options: .regularExpression) {
            let h = String(s[r].dropFirst(2)).uppercased()
            id = String(repeating: "0", count: max(0, 4 - h.count)) + h
        }
        var vendor = ""
        if let a = s.firstIndex(of: "("), let b = s.lastIndex(of: ")"), a < b { vendor = String(s[s.index(after: a)..<b]) }
        return (id, vendor)
    }

    private func scan() {
        let out = LagModel.run("/usr/sbin/system_profiler", ["SPUSBDataType", "SPUSBHostDataType", "SPBluetoothDataType", "-json", "-detailLevel", "mini"])
        guard let data = out.data(using: .utf8), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        var found: [String: Dev] = [:]
        func walk(_ items: [[String: Any]]) {
            for it in items {
                let name = (it["_name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let (vid, vendor) = Self.hex(it["vendor_id"] ?? it["USBDeviceKeyVendorID"])
                let (pid, _) = Self.hex(it["product_id"] ?? it["USBDeviceKeyProductID"])
                if !vid.isEmpty, !pid.isEmpty, !Self.matches(Self.boring, name) {
                    let key = vid + ":" + pid
                    let vend = vendor.isEmpty ? (it["manufacturer"] as? String ?? it["USBDeviceKeyVendorName"] as? String ?? "") : vendor
                    let nice = name.isEmpty ? (vend.isEmpty ? "USB-Gerät " + key : vend + "-Gerät") : name
                    let radio = Self.radioPids.contains(key) || Self.matches(Self.radioName, name)
                    found["USB:" + key] = Dev(key: "USB:" + key, name: nice, kind: radio ? "funk" : "usb")
                }
                if let sub = it["_items"] as? [[String: Any]] { walk(sub) }
            }
        }
        for k in ["SPUSBDataType", "SPUSBHostDataType"] { if let a = root[k] as? [[String: Any]] { walk(a) } }
        if let bt = root["SPBluetoothDataType"] as? [[String: Any]] {
            for b in bt {
                guard let conn = b["device_connected"] as? [[String: Any]] else { continue }
                for d in conn { for n in d.keys { found["BT:" + n] = Dev(key: "BT:" + n, name: n, kind: "bt") } }
            }
        }
        let list = found.values.sorted { ($0.kind, $0.name) < ($1.kind, $1.name) }
        lock.lock(); _current = list; ready = true; lock.unlock()
        var n = names
        var changed = false
        for d in list where n[d.key] != [d.kind, d.name] { n[d.key] = [d.kind, d.name]; changed = true }
        if changed { names = n }
    }
}

// MARK: - Einfluss auf Lags

struct LagEffect: Identifiable {
    var id: String { label }
    var label: String, kind: String
    var minWith = 0, minWithout = 0
    var rateWith = 0.0, rateWithout = 0.0   // Lag-Minuten pro Stunde
    var enough: Bool { minWith >= 30 && minWithout >= 30 }
    var factor: Double { rateWithout <= 0.05 ? (rateWith > 0.5 ? 9.9 : 1) : rateWith / rateWithout }

    var verdict: String {
        if !enough { return "noch zu wenig Daten" }
        if factor >= 2 && rateWith >= 1 { return "deutlich mehr Lags (\(String(format: "%.1f", factor))×)" }
        if factor >= 1.4 && rateWith >= 0.5 { return "etwas mehr Lags (\(String(format: "%.1f", factor))×)" }
        if factor <= 0.6 && rateWithout >= 0.5 { return "eher weniger Lags" }
        return "kein Unterschied"
    }

    var tip: String? {
        guard enough, factor >= 1.4 else { return nil }
        switch kind {
        case "funk": return "Funk-Empfänger funken auf 2,4 GHz, und USB-3-Buchsen stören dieses Band. Empfänger an einen Adapter mit Kabel weg vom Mac, oder das WLAN auf 5 GHz."
        case "bt": return "Bluetooth teilt sich 2,4 GHz mit dem WLAN. Auf 5 GHz wechseln hilft meistens."
        case "band": return "Auf 2,4 GHz gibt es hier mehr Lags. 5 GHz nehmen, wo es reicht."
        default: return "Gerät testweise abstecken oder an einen anderen Anschluss."
        }
    }

    static func lagMinute(_ r: LagMinute, _ th: Int) -> Bool { !r.offline && (r.maxMs > th || r.lost >= 3) }

    static func make(_ label: String, _ kind: String, _ with: [LagMinute], _ without: [LagMinute], _ th: Int) -> LagEffect {
        var e = LagEffect(label: label, kind: kind)
        e.minWith = with.count; e.minWithout = without.count
        e.rateWith = with.isEmpty ? 0 : Double(with.filter { lagMinute($0, th) }.count) * 60 / Double(with.count)
        e.rateWithout = without.isEmpty ? 0 : Double(without.filter { lagMinute($0, th) }.count) * 60 / Double(without.count)
        return e
    }

    static func all(_ mins: [LagMinute], threshold th: Int) -> [LagEffect] {
        let rows = mins.filter { !$0.offline && $0.count > 20 }
        let known = rows.filter { $0.devices != nil }
        var res: [LagEffect] = []
        for k in Set(known.flatMap { $0.devices! }) {
            let d = MacDevices.shared.info(k)
            let with = known.filter { $0.devices!.contains(k) }, without = known.filter { !$0.devices!.contains(k) }
            res.append(make(d.name + (d.kind == "funk" ? " (Funk-Empfänger)" : d.kind == "bt" ? " (Bluetooth)" : ""), d.kind, with, without, th))
        }
        let b24 = rows.filter { $0.band == "2,4 GHz" }, b5 = rows.filter { $0.band == "5 GHz" || $0.band == "6 GHz" }
        if !b24.isEmpty && !b5.isEmpty { res.append(make("2,4 GHz statt 5 GHz", "band", b24, b5, th)) }
        return res.sorted { ($0.enough ? 1 : 0, $0.factor) > ($1.enough ? 1 : 0, $1.factor) }
    }
}

// MARK: - Band wechseln

enum MacBand {
    /// nil = geklappt
    static func switchTo(_ band: CWChannelBand) async -> String? {
        await Task.detached(priority: .userInitiated) { () -> String? in
            guard let i = CWWiFiClient.shared().interface(), let ssid = i.ssid() else { return "Nicht mit einem WLAN verbunden." }
            let want = LagModel.bandName(band)
            guard let nets = try? i.scanForNetworks(withName: ssid) else { return "WLAN-Suche fehlgeschlagen." }
            guard let best = nets.filter({ $0.wlanChannel?.channelBand == band }).max(by: { $0.rssiValue < $1.rssiValue }) else {
                return "Hier kommt kein \(want) von „\(ssid)“ an."
            }
            do { try i.associate(to: best, password: nil) }
            catch {
                // gespeichertes WLAN-Passwort aus dem Schlüsselbund (macOS fragt dabei selbst nach Erlaubnis)
                guard let pw = keychainPassword(ssid) else { return "macOS lässt den Wechsel ohne Freigabe nicht zu." }
                do { try i.associate(to: best, password: pw) } catch { return "Wechsel hat nicht geklappt." }
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            LagModel.shared.readWifi()
            return nil
        }.value
    }

    private static func keychainPassword(_ ssid: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "AirPort", kSecAttrAccount as String: ssid, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

// MARK: - WLAN-Daten

struct WifiNet: Identifiable { let id = UUID(); var ssid: String; var bssid: String; var band: String; var channel: Int; var rssi: Int }

struct WifiSnapshot {
    var rows: [(String, String)] = []
    var nearby: [WifiNet] = []
    var myBssid: String?
    var myChannel = -1
    var othersOnMyChannel: Int { myChannel < 0 ? 0 : nearby.filter { $0.channel == myChannel && $0.bssid != myBssid }.count }

    static func read(scan: Bool) -> WifiSnapshot {
        var s = WifiSnapshot()
        guard let i = CWWiFiClient.shared().interface() else { return s }
        func add(_ k: String, _ v: String?) { if let v = v, !v.isEmpty { s.rows.append((k, v)) } }
        add("WLAN", i.ssid())
        add("Sender (BSSID)", i.bssid())
        let ch = i.wlanChannel()
        add("Band", LagModel.bandName(ch?.channelBand))
        if let c = ch { s.myChannel = c.channelNumber; add("Kanal", String(c.channelNumber)) }
        switch ch?.channelWidth {
        case .some(.width20MHz): add("Kanalbreite", "20 MHz")
        case .some(.width40MHz): add("Kanalbreite", "40 MHz")
        case .some(.width80MHz): add("Kanalbreite", "80 MHz")
        case .some(.width160MHz): add("Kanalbreite", "160 MHz")
        default: break
        }
        switch i.activePHYMode() {
        case .mode11ax: add("Standard", "Wi-Fi 6 (802.11ax)")
        case .mode11ac: add("Standard", "Wi-Fi 5 (802.11ac)")
        case .mode11n: add("Standard", "Wi-Fi 4 (802.11n)")
        case .mode11g: add("Standard", "802.11g")
        case .mode11a: add("Standard", "802.11a")
        case .mode11b: add("Standard", "802.11b")
        default: break
        }
        if i.ssid() != nil {
            let rssi = i.rssiValue(), noise = i.noiseMeasurement()
            add("Signal", "\(rssi) dBm (\(max(0, min(100, 2 * (rssi + 100)))) %)")
            if noise != 0 { add("Rauschen", "\(noise) dBm · Abstand \(rssi - noise) dB") }
            add("Datenrate", String(format: "%.0f Mbit/s", i.transmitRate()))
            add("Sendeleistung", "\(i.transmitPower()) mW")
        }
        add("Land", i.countryCode())
        add("Schnittstelle", i.interfaceName)
        add("Hardware-Adresse", i.hardwareAddress())
        s.myBssid = i.bssid()?.lowercased()
        if scan, let nets = try? i.scanForNetworks(withSSID: nil) {
            s.nearby = nets.map { n in
                WifiNet(ssid: n.ssid ?? "(versteckt)", bssid: n.bssid?.lowercased() ?? "", band: LagModel.bandName(n.wlanChannel?.channelBand), channel: n.wlanChannel?.channelNumber ?? -1, rssi: n.rssiValue)
            }.sorted { $0.rssi > $1.rssi }
        }
        return s
    }
}

// MARK: - Fenster

final class LagWifiState: ObservableObject {
    static let shared = LagWifiState()
    @Published var tab = 0
}

struct LagWifiView: View {
    @ObservedObject var st = LagWifiState.shared
    @ObservedObject var m = LagModel.shared
    @State private var snap: WifiSnapshot?
    @State private var loading = false
    @State private var status = ""
    @State private var switching = false

    var body: some View {
        VStack(spacing: 12) {
            Picker("", selection: $st.tab) {
                Text("Verbindung").tag(0); Text("Umgebung").tag(1); Text("Geräte").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if let s = snap {
                        switch st.tab {
                        case 0: connection(s)
                        case 1: nearby(s)
                        default: devices()
                        }
                    } else { Text("Lädt …").foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Aktualisieren") { load() }.disabled(loading)
                Button("Bericht teilen") { if LagReport.share(snap) { status = "Bericht kopiert – einfach in eine Nachricht einfügen" } }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(minWidth: 540, idealWidth: 580, minHeight: 520, idealHeight: 600)
        .onAppear { load() }
    }

    func load() {
        loading = true; status = "Lese WLAN-Daten …"
        Task.detached {
            let s = WifiSnapshot.read(scan: true)
            await MainActor.run { snap = s; loading = false; status = "Stand " + Date().formatted(date: .omitted, time: .standard) }
        }
    }

    func head(_ t: String) -> some View { Text(t).font(.headline).padding(.top, 8) }

    func row(_ k: String, _ v: String, _ c: Color? = nil) -> some View {
        HStack(alignment: .top) {
            Text(k).foregroundStyle(.secondary).frame(width: 190, alignment: .leading)
            Text(v).foregroundStyle(c ?? .primary).textSelection(.enabled)
            Spacer(minLength: 0)
        }.font(.callout)
    }

    @ViewBuilder func connection(_ s: WifiSnapshot) -> some View {
        if m.ssid != nil {
            head("Band")
            HStack {
                Button("Auf 2,4 GHz wechseln") { switchBand(.band2GHz) }.disabled(switching || m.band == "2,4 GHz")
                Button("Auf 5 GHz wechseln") { switchBand(.band5GHz) }.disabled(switching || m.band == "5 GHz")
            }
            row("Gerade", m.band.isEmpty ? "–" : m.band + (s.myChannel > 0 ? ", Kanal \(s.myChannel)" : ""))
        }
        head("Verbindung")
        if m.placeKey.isEmpty == false { row("Raum", m.placeName(m.placeKey)) }
        ForEach(Array(s.rows.enumerated()), id: \.offset) { _, r in row(r.0, r.1) }
        if s.othersOnMyChannel > 0 { row("Andere Netze auf deinem Kanal", "\(s.othersOnMyChannel)", s.othersOnMyChannel >= 6 ? AppleColor.orange : nil) }
        if m.bssid == nil { Text("Ohne Standortfreigabe zeigt macOS Netznamen und Sender nicht an.").font(.caption).foregroundStyle(.secondary) }
    }

    func switchBand(_ b: CWChannelBand) {
        switching = true; status = "Wechsle …"
        Task {
            let err = await MacBand.switchTo(b)
            switching = false
            status = err ?? "Jetzt auf " + LagModel.bandName(b)
            load()
        }
    }

    @ViewBuilder func nearby(_ s: WifiSnapshot) -> some View {
        head("Kanäle")
        ForEach(["2,4 GHz", "5 GHz", "6 GHz"], id: \.self) { band in
            let inBand = s.nearby.filter { $0.band == band }
            if !inBand.isEmpty {
                let busiest = Dictionary(grouping: inBand, by: \.channel).sorted { $0.value.count > $1.value.count }.prefix(3).map { "Kanal \($0.key): \($0.value.count)" }
                row(band, "\(inBand.count) Sender · " + busiest.joined(separator: ", "))
            }
        }
        if s.myChannel > 0 { row("Dein Kanal", "\(s.myChannel) (\(s.othersOnMyChannel) andere)", s.othersOnMyChannel >= 6 ? AppleColor.orange : nil) }
        head("Netze in der Nähe (\(s.nearby.count))")
        if s.nearby.isEmpty { Text("Keine gefunden (braucht die Standortfreigabe).").font(.callout).foregroundStyle(.secondary) }
        ForEach(s.nearby) { n in
            let mine = n.bssid == s.myBssid
            row(n.ssid + (mine ? "  ← du" : ""), "\(n.rssi) dBm · \(n.band) · Kanal \(n.channel)", mine ? .accentColor : nil)
        }
    }

    @ViewBuilder func devices() -> some View {
        let cur = MacDevices.shared.current
        head("Gerade verbunden")
        if cur.isEmpty { Text("Keine USB- oder Bluetooth-Geräte (oder der erste Suchlauf läuft noch).").font(.callout).foregroundStyle(.secondary) }
        ForEach(cur, id: \.key) { d in
            row(d.name, d.kind == "funk" ? "Funk-Empfänger (2,4 GHz)" : d.kind == "bt" ? "Bluetooth (2,4 GHz)" : "USB", d.radio && m.band == "2,4 GHz" ? AppleColor.orange : nil)
        }
        head("Einfluss auf Lags (letzte 30 Tage)")
        let eff = LagEffect.all(LagFiles.minutes(from: Date().addingTimeInterval(-30 * 86400), to: Date().addingTimeInterval(60)), threshold: m.threshold)
        if eff.isEmpty { Text("Wird ab jetzt jede Minute mitgeschrieben. Nach ein paar Stunden mit und ohne ein Gerät steht hier der Vergleich.").font(.callout).foregroundStyle(.secondary) }
        ForEach(eff) { e in
            let v = e.verdict
            let detail = e.enough ? String(format: " · %.1f statt %.1f Lag-Min./Std.", e.rateWith, e.rateWithout) : String(format: " · %.1f Std. mit, %.1f Std. ohne", Double(e.minWith) / 60, Double(e.minWithout) / 60)
            row(e.label, v + detail, v.hasPrefix("deutlich") ? AppleColor.red : v.hasPrefix("etwas") ? AppleColor.orange : nil)
            if let t = e.tip { Text(t).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

// MARK: - Bericht

enum LagReport {
    static func e(_ s: String?) -> String {
        (s ?? "").replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    static func slotColor(_ ms: [LagMinute], _ incs: [LagIncident], _ a: Date, _ b: Date, _ th: Int) -> String {
        if ms.isEmpty { return "transparent" }
        if ms.filter({ $0.offline }).count * 2 > ms.count { return "#7b3ca0" }
        if incs.contains(where: { $0.start >= a && $0.start < b }) { return "#e8505b" }
        if ms.contains(where: { $0.maxMs > th }) { return "#f08a24" }
        return "#3fb37f"
    }
    static func dur(_ m: Int) -> String { m < 60 ? "\(m) Min." : String(format: "%d:%02d Std.", m / 60, m % 60) }

    static func build(_ snap: WifiSnapshot?) -> String {
        let m = LagModel.shared
        let to = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86400), from = to.addingTimeInterval(-7 * 86400)
        let mins = LagFiles.minutes(from: from, to: to)
        let incs = LagFiles.loadAll().filter { $0.start >= from && $0.start < to }.sorted { $0.start < $1.start }
        let host = Host.current().localizedName ?? "Mac"
        var h = "<!DOCTYPE html><html lang=\"de\"><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width\"><title>Lag-Bericht \(e(host))</title><style>body{font:15px -apple-system,system-ui,sans-serif;max-width:920px;margin:24px auto;padding:0 14px;color:#1c1c1e}h2{margin-top:28px}.sub{color:#777}.f{display:flex;flex-wrap:wrap;gap:10px;margin:16px 0}.f div{background:#f2f2f5;border-radius:12px;padding:10px 14px;min-width:110px}.f b{display:block;font-size:20px}table{border-collapse:collapse;width:100%;font-size:14px}td,th{text-align:left;padding:6px 8px;border-bottom:1px solid #e4e4e8;vertical-align:top}th{color:#666}.bad{color:#d33a45;font-weight:600}.warn{color:#d2761a;font-weight:600}.tip{color:#555;font-size:13px}.bar{display:flex;height:28px;border-radius:6px;overflow:hidden;background:#eee}.bar i{flex:1}</style>"
        h += "<h1>Lag-Bericht · \(e(host))</h1><div class=\"sub\">letzte 7 Tage · erstellt \(Date().formatted(date: .numeric, time: .shortened)) · macOS \(e(ProcessInfo.processInfo.operatingSystemVersionString)) · Lag ab \(m.threshold) ms</div>"
        let rec = mins.filter { !$0.offline }.count, off = mins.filter(\.offline).count
        let oks = mins.filter { $0.avg > 0 }
        h += "<div class=\"f\">"
        func fact(_ v: String, _ l: String) { h += "<div><b>\(e(v))</b>\(e(l))</div>" }
        fact("\(incs.count)", "Lags")
        fact(incs.isEmpty ? "–" : "\(incs.map(\.maxMs).max() ?? 0) ms", "schlimmster")
        fact(oks.isEmpty ? "–" : "\(oks.map(\.avg).reduce(0, +) / oks.count) ms", "Ping im Schnitt")
        fact(dur(rec), "gemessen"); fact(off > 0 ? dur(off) : "–", "ohne Internet")
        fact(rec > 0 ? String(format: "%.1f", Double(incs.count) * 60 / Double(rec)) : "–", "Lags pro Stunde")
        h += "</div>"
        var d = from
        while d < to {
            h += "<p style=\"margin:10px 0 4px\">\(d.formatted(.dateTime.weekday(.abbreviated).day().month()))</p><div class=\"bar\">"
            for q in 0..<96 {
                let t0 = d.addingTimeInterval(Double(q) * 900), t1 = t0.addingTimeInterval(900)
                let ms = mins.filter { $0.t >= t0 && $0.t < t1 }
                let c = slotColor(ms, incs, t0, t1, m.threshold)
                h += "<i style=\"background:\(c)\"></i>"
            }
            h += "</div>"
            d = d.addingTimeInterval(86400)
        }
        h += "<h2>Ursachen</h2><table><tr><th>Ursache</th><th>Anzahl</th><th>Was hilft</th></tr>"
        for (k, v) in Dictionary(grouping: incs, by: \.cause).sorted(by: { $0.value.count > $1.value.count }) {
            h += "<tr><td>\(e(k))</td><td>\(v.count)</td><td class=\"tip\">\(e(v.compactMap(\.tip).first))</td></tr>"
        }
        if incs.isEmpty { h += "<tr><td colspan=3>Keine Lags.</td></tr>" }
        h += "</table><h2>Andere Geräte</h2><p>Gerade verbunden: \(e(MacDevices.shared.current.map { $0.name + ($0.kind == "funk" ? " (Funk)" : $0.kind == "bt" ? " (Bluetooth)" : "") }.joined(separator: ", ")))</p>"
        let eff = LagEffect.all(LagFiles.minutes(from: Date().addingTimeInterval(-30 * 86400), to: Date().addingTimeInterval(60)), threshold: m.threshold)
        if !eff.isEmpty {
            h += "<table><tr><th>Gerät / Band</th><th>Ergebnis</th><th>mit</th><th>ohne</th></tr>"
            for x in eff {
                let cls = x.verdict.hasPrefix("deutlich") ? "bad" : x.verdict.hasPrefix("etwas") ? "warn" : ""
                h += "<tr><td>\(e(x.label))</td><td class=\"\(cls)\">\(e(x.verdict))</td><td>\(String(format: "%.1f", x.rateWith))/Std. (\(dur(x.minWith)))</td><td>\(String(format: "%.1f", x.rateWithout))/Std. (\(dur(x.minWithout)))</td></tr>"
                if let t = x.tip { h += "<tr><td></td><td colspan=3 class=\"tip\">\(e(t))</td></tr>" }
            }
            h += "</table>"
        }
        if let s = snap {
            h += "<h2>WLAN</h2><table>"
            for r in s.rows { h += "<tr><th>\(e(r.0))</th><td>\(e(r.1))</td></tr>" }
            if s.myChannel > 0 { h += "<tr><th>Andere Netze auf dem Kanal</th><td>\(s.othersOnMyChannel)</td></tr>" }
            h += "</table>"
        }
        h += "<h2>Alle Lags</h2><table><tr><th>Zeit</th><th>Dauer</th><th>Max</th><th>Ursache</th><th>Ort</th><th>Band</th></tr>"
        for i in incs {
            h += "<tr><td>\(i.start.formatted(date: .numeric, time: .standard))</td><td>\(Int(i.seconds)) s</td><td>\(i.maxMs > 0 ? "\(i.maxMs) ms" : "–")</td><td>\(e(i.cause))</td><td>\(e(m.placeName(i.place)))</td><td>\(e(i.band))</td></tr>"
        }
        return h + "</table></html>"
    }

    /// Speichert den Bericht in „Dokumente“, legt die Datei in die Zwischenablage und zeigt sie im Finder.
    @discardableResult
    static func share(_ snap: WifiSnapshot?) -> Bool {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH-mm"
        let name = (Host.current().localizedName ?? "Mac").filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == " " }
        let url = docs.appendingPathComponent("Lag-Bericht \(name) \(f.string(from: Date())).html")
        do { try build(snap ?? WifiSnapshot.read(scan: false)).write(to: url, atomically: true, encoding: .utf8) } catch { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
    }
}
