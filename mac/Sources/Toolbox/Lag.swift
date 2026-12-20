import SwiftUI
import AppKit
import Charts
import CoreWLAN
import CoreLocation

struct LagSample: Identifiable { let id = UUID(); let t: Date; let net: Int; let gw: Int } // ms, -1 = weg, -2 = unbekannt
struct LagIncident: Identifiable { let id = UUID(); var start: Date; var end: Date; var maxMs = 0; var lost = 0; var router = false; var place = "" }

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
    @Published var placeNames: [String: String] = UserDefaults.standard.dictionary(forKey: "lagPlaces") as? [String: String] ?? [:] { didSet { UserDefaults.standard.set(placeNames, forKey: "lagPlaces") } }
    var placeSeconds: [String: Double] = UserDefaults.standard.dictionary(forKey: "lagPlaceTime") as? [String: Double] ?? [:]
    private let loc = CLLocationManager()
    private var tickCount = 0

    func placeName(_ key: String) -> String {
        if key.isEmpty { return "" }
        if let n = placeNames[key] { return n }
        return "Sender " + key.split(separator: ":").suffix(2).joined().uppercased()
    }
    func readWifi() {
        let b = CWWiFiClient.shared().interface()?.bssid()?.lowercased()
        DispatchQueue.main.async { self.bssid = b }
    }
    func askLocation() { loc.requestWhenInUseAuthorization() }

    /// Lags pro Stunde je Ort (Orte mit mind. 10 Min. Messzeit)
    var placeStats: [(name: String, perHour: Double, count: Int)] {
        placeSeconds.filter { $0.value >= 600 }.map { kv in
            let n = incidents.filter { $0.place == kv.key }.count
            return (placeName(kv.key), Double(n) / (kv.value / 3600), n)
        }.sorted { $0.perHour > $1.perHour }
    }

    func start() {
        q.async { self.loop() }
    }

    private func loop() {
        var n = 0
        while true {
            let t0 = Date()
            if n % 30 == 0 { let g = Self.findGateway(); DispatchQueue.main.async { self.gateway = g } }
            if n % 10 == 0 { readWifi() }
            n += 1
            let group = DispatchGroup()
            var net = -1, gw = -2
            group.enter(); DispatchQueue.global().async { net = Self.ping(self.target); group.leave() }
            if let g = gateway { group.enter(); DispatchQueue.global().async { gw = Self.ping(g); group.leave() } }
            group.wait()
            let s = LagSample(t: t0, net: net, gw: gw)
            DispatchQueue.main.async { self.add(s) }
            let wait = 1 - Date().timeIntervalSince(t0)
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        }
    }

    private func add(_ s: LagSample) {
        if let b = bssid {
            placeSeconds[b, default: 0] += 1
            tickCount += 1
            if tickCount % 60 == 0 { UserDefaults.standard.set(placeSeconds, forKey: "lagPlaceTime") }
        }
        samples.append(s)
        if samples.count > 180 { samples.removeFirst(samples.count - 180) }
        let bad = s.net < 0 || s.net > threshold
        if bad {
            good = 0
            if open == nil { open = LagIncident(start: s.t, end: s.t, place: bssid ?? "") }
            open!.end = s.t.addingTimeInterval(1)
            if s.net < 0 { open!.lost += 1 } else { open!.maxMs = max(open!.maxMs, s.net) }
            if s.gw == -1 || s.gw > max(30, threshold / 2) { open!.router = true }
        } else if let o = open {
            good += 1
            if good >= 3 { incidents.insert(o, at: 0); if incidents.count > 50 { incidents.removeLast() }; open = nil }
        }
    }

    var inLag: Bool { open != nil }

    static func ping(_ host: String) -> Int {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/sbin/ping")
        p.arguments = ["-c", "1", "-t", "1", host]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return -1 }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        guard let r = out.range(of: #"time=([\d.]+)"#, options: .regularExpression) else { return -1 }
        return max(1, Int((Double(out[r].dropFirst(5)) ?? 0).rounded()))
    }

    static func findGateway() -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/sbin/route")
        p.arguments = ["-n", "get", "default"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        for line in out.split(separator: "\n") where line.contains("gateway:") {
            return line.split(separator: ":").last.map { $0.trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }
}

struct LagView: View {
    @ObservedObject var m = LagModel.shared

    func color(_ ms: Int) -> Color { ms < 0 ? AppleColor.red : ms > m.threshold ? AppleColor.red : ms > m.threshold / 2 ? AppleColor.orange : AppleColor.green }

    var body: some View {
        let last = m.samples.last
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                big("Internet", last?.net ?? -2)
                big("Router", last?.gw ?? -2)
            }
            Chart {
                RuleMark(y: .value("Grenze", m.threshold)).foregroundStyle(AppleColor.red.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                ForEach(m.samples.suffix(120).filter { $0.gw >= 0 }) { s in
                    LineMark(x: .value("Zeit", s.t), y: .value("ms", s.gw), series: .value("Linie", "Router")).foregroundStyle(.gray)
                }
                ForEach(m.samples.suffix(120).filter { $0.net >= 0 }) { s in
                    LineMark(x: .value("Zeit", s.t), y: .value("ms", s.net), series: .value("Linie", "Internet")).foregroundStyle(AppleColor.blue)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(height: 120)
            .padding(10)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Section2(title: "Lags (\(m.incidents.filter { Calendar.current.isDateInToday($0.start) }.count) heute)") {
                if m.incidents.isEmpty {
                    Text("Noch keine").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                ForEach(Array(m.incidents.prefix(5).enumerated()), id: \.element.id) { i, x in
                    Row(last: i == min(4, m.incidents.count - 1)) {
                        Circle().fill(x.router ? AppleColor.orange : AppleColor.blue).frame(width: 8, height: 8)
                        Text(x.start.formatted(date: .omitted, time: .standard)).monospacedDigit()
                        Text("\(Int(max(1, x.end.timeIntervalSince(x.start)))) s" + (x.maxMs > 0 ? " · max \(x.maxMs) ms" : "") + (x.place.isEmpty ? "" : " · " + m.placeName(x.place))).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text(x.router ? "Router/WLAN" : "Internet").font(.caption.weight(.semibold)).foregroundStyle(x.router ? AppleColor.orange : .primary)
                    }
                }
            }
            let stats = m.placeStats
            if stats.count > 1 || stats.first.map({ $0.count > 0 }) == true {
                Section2(title: "Nach Ort") {
                    ForEach(Array(stats.prefix(3).enumerated()), id: \.offset) { i, p in
                        Row(last: i == min(2, stats.count - 1)) {
                            Text(p.name).lineLimit(1)
                            Spacer()
                            Text(String(format: "%.1f / Std.", p.perHour)).foregroundStyle(p.perHour >= 2 ? AppleColor.red : p.perHour >= 0.5 ? AppleColor.orange : AppleColor.green).monospacedDigit()
                        }
                    }
                }
            }
            HStack {
                if let b = m.bssid {
                    Image(systemName: "wifi").foregroundStyle(.secondary)
                    Text(m.placeName(b)).lineLimit(1)
                    Button("Benennen…") { namePlace(b) }.buttonStyle(.link)
                } else {
                    Button("Ort erkennen (braucht Standortfreigabe)") { m.askLocation() }.buttonStyle(.link)
                }
                Spacer()
            }.font(.callout)
            Picker("Lag ab", selection: $m.threshold) {
                Text("50 ms").tag(50); Text("100 ms").tag(100); Text("150 ms").tag(150); Text("200 ms").tag(200)
            }.pickerStyle(.segmented).controlSize(.small)
        }
    }

    func namePlace(_ key: String) {
        let a = NSAlert(); a.messageText = "Wo bist du gerade?"; a.informativeText = "z. B. Zimmer oben, Wohnzimmer"
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); f.stringValue = m.placeNames[key] ?? ""
        a.accessoryView = f; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Abbrechen")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn { let v = f.stringValue.trimmingCharacters(in: .whitespaces); if v.isEmpty { m.placeNames[key] = nil } else { m.placeNames[key] = v } }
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
