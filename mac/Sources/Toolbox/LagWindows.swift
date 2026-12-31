import SwiftUI
import CoreWLAN
import AppKit

/// Fenster des Lag-Monitors: Verlauf, Räume, Speedtest.
enum LagWindows {
    static var wins: [String: NSWindow] = [:]

    static func show<V: View>(_ key: String, _ title: String, resizable: Bool = false, _ view: V) {
        if let w = wins[key], w.isVisible { w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        var style: NSWindow.StyleMask = [.titled, .closable]
        if resizable { style.insert(.resizable); style.insert(.miniaturizable) }
        let w = NSWindow(contentRect: .zero, styleMask: style, backing: .buffered, defer: false)
        w.title = title; w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: view)
        w.setContentSize(w.contentView!.fittingSize)
        w.center(); wins[key] = w
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
    }

    static func history() { show("history", "Lag-Verlauf", resizable: true, LagHistoryView()) }
    static func rooms() { show("rooms", "Räume", LagRoomsView()) }
    static func speed() { show("speed", "Speedtest", SpeedView()) }
    static func wifi(_ tab: Int = 0) {
        LagWifiState.shared.tab = tab
        show("wifi", "WLAN-Details", resizable: true, LagWifiView())
    }

    static func ask(_ title: String, _ value: String) -> String? {
        let a = NSAlert(); a.messageText = title
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); f.stringValue = value
        a.accessoryView = f; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Abbrechen")
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn ? f.stringValue.trimmingCharacters(in: .whitespaces) : nil
    }

    static func confirm(_ title: String, _ text: String) -> Bool {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Abbrechen")
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn
    }
}

// MARK: - Räume

struct LagRoomsView: View {
    @ObservedObject var m = LagModel.shared
    @State private var tick = 0
    var body: some View {
        let rooms = m.rooms(all: LagFiles.loadAll())
        let speeds = SpeedStore.all()
        VStack(spacing: 8) {
            if rooms.isEmpty { Text("Noch keine Räume.").foregroundStyle(.secondary).padding() }
            ForEach(rooms) { r in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack { Text(r.name).font(.headline); if r.here { Text("hier").font(.caption).foregroundStyle(Color.accentColor) } }
                        let sp = speeds.filter { r.keys.contains($0.place) }.max { $0.t < $1.t }
                        Text("\(r.keys.count) Sender · \(hours(r.seconds))" + (r.seconds >= 600 ? String(format: " · %.1f Lags/Std.", r.perHour) : "") + (sp.map { " · ↓\(Int($0.down)) ↑\(Int($0.up)) Mbit/s" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        Button("Umbenennen…") { if let v = LagWindows.ask("Raum umbenennen", r.name.hasPrefix("Sender ") ? "" : r.name) { m.rename(r, v); tick += 1 } }
                        Menu("Zusammenführen mit") {
                            ForEach(rooms.filter { $0.name != r.name }) { o in Button(o.name) { m.rename(r, o.name); tick += 1 } }
                        }
                        if r.keys.count > 1 {
                            Menu("Sender herauslösen") { ForEach(r.keys, id: \.self) { k in Button(k == "kabel" ? "Kabel" : "Sender " + k.uppercased()) { m.detach(k); tick += 1 } } }
                        }
                        Divider()
                        Button("Zahlen zurücksetzen") { if LagWindows.confirm("Zahlen von „\(r.name)“ zurücksetzen?", "Messzeit und Lags fangen bei null an. Name und Sender bleiben.") { m.delete(r, keepName: true); tick += 1 } }
                        Button("Löschen", role: .destructive) { if LagWindows.confirm("„\(r.name)“ löschen?", "Name, Messzeit und Lags sind weg. Bist du wieder dort, fragt der Lag-Monitor neu.") { m.delete(r); tick += 1 } }
                    } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
                }
                .padding(10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if !m.excluded.isEmpty {
                Divider()
                ForEach(m.excluded, id: \.self) { s in
                    HStack { Text("„\(s)“ zählt nicht als Ort").font(.caption); Spacer(); Button("Wieder zählen") { m.excluded.removeAll { $0 == s } }.controlSize(.small) }
                }
            }
        }
        .id(tick)
        .padding(16).frame(width: 420)
    }
    func hours(_ s: Double) -> String { s < 3600 ? "\(Int(s / 60)) Min." : String(format: "%.1f Std.", s / 3600) }
}

// MARK: - Verlauf

struct LagHistoryView: View {
    @ObservedObject var m = LagModel.shared
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var week = false
    @State private var marked: UUID?
    @State private var all: [LagIncident] = LagFiles.loadAll()

    var from: Date { week ? Calendar.current.date(byAdding: .day, value: -6, to: day)! : day }
    var to: Date { Calendar.current.date(byAdding: .day, value: 1, to: day)! }

    var body: some View {
        let mins = LagFiles.minutes(from: from, to: to)
        let incs = all.filter { $0.start >= from && $0.start < to }.sorted { $0.start > $1.start }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { day = Calendar.current.date(byAdding: .day, value: week ? -7 : -1, to: day)! } label: { Image(systemName: "chevron.left") }
                Button { day = min(Calendar.current.startOfDay(for: Date()), Calendar.current.date(byAdding: .day, value: week ? 7 : 1, to: day)!) } label: { Image(systemName: "chevron.right") }
                Button("Heute") { day = Calendar.current.startOfDay(for: Date()) }
                Text(title).font(.title2.weight(.bold)).padding(.leading, 8)
                Spacer()
                Picker("", selection: $week) { Text("Tag").tag(false); Text("Woche").tag(true) }.pickerStyle(.segmented).frame(width: 160)
            }
            facts(mins, incs)
            LagTimeline(from: from, days: week ? 7 : 1, minutes: mins, incidents: incs, threshold: m.threshold, marked: incs.first { $0.id == marked }) { d in day = d; week = false }
                .frame(height: week ? 7 * 34 + 30 : 150)
            if let top = Dictionary(grouping: incs.compactMap { $0.diag != nil ? $0 : nil }, by: { $0.diag! }).max(by: { $0.value.count < $1.value.count }) {
                Text("Meistens: \(top.key) (\(top.value.count)×). \(top.value.first?.tip ?? "")").font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            List(incs, selection: $marked) { i in
                HStack {
                    Text(i.start.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute().second())).monospacedDigit().frame(width: 170, alignment: .leading)
                    Text("\(Int(i.seconds)) s").frame(width: 50, alignment: .leading)
                    Text(i.maxMs > 0 ? "\(i.maxMs) ms" : "–").foregroundStyle(i.maxMs > 300 ? AppleColor.red : .primary).frame(width: 70, alignment: .leading)
                    Text(i.cause).lineLimit(1)
                    Spacer()
                    Text(m.placeName(i.place)).foregroundStyle(.secondary)
                }
                .help(i.tip ?? "")
            }
            .frame(minHeight: 160)
            HStack {
                Button("Rohdaten im Finder") { NSWorkspace.shared.activateFileViewerSelecting([LagFiles.csv]) }
                Spacer()
                Button("Als Text kopieren") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text(mins, incs), forType: .string) }
                Button("Bericht speichern") { saveReport(mins, incs) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(minWidth: 760, idealWidth: 1000, minHeight: 600, idealHeight: 720)
        .onAppear { all = LagFiles.loadAll() }
    }

    var title: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE")
        if week { f.dateFormat = "d. MMM"; let a = f.string(from: from); f.dateFormat = "d. MMM yyyy"; return a + " – " + f.string(from: day) }
        f.dateFormat = "EEEE, d. MMMM yyyy"
        return Calendar.current.isDateInToday(day) ? "Heute" : f.string(from: day)
    }

    func factList(_ mins: [LagMinute], _ incs: [LagIncident]) -> [(String, String)] {
        let rec = mins.filter { !$0.offline }.count, off = mins.filter { $0.offline }.count
        let oks = mins.filter { $0.avg > 0 }
        let room = Dictionary(grouping: incs, by: { m.placeName($0.place) }).filter { !$0.key.isEmpty }.max { $0.value.count < $1.value.count }?.key
        return [("\(incs.count)", "Lags"), (incs.map(\.maxMs).max().map { $0 > 0 ? "\($0) ms" : "–" } ?? "–", "schlimmster"),
                (oks.isEmpty ? "–" : "\(oks.map(\.avg).reduce(0, +) / oks.count) ms", "Ping im Schnitt"), (dur(rec), "gemessen"),
                (off > 0 ? dur(off) : "–", "ohne Internet"), (room ?? "–", "meiste Lags")]
    }

    func facts(_ mins: [LagMinute], _ incs: [LagIncident]) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(factList(mins, incs).enumerated()), id: \.offset) { _, f in
                VStack(alignment: .leading, spacing: 4) {
                    Text(f.0).font(.title3.weight(.bold)).lineLimit(1)
                    Text(f.1).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    func dur(_ m: Int) -> String { m < 60 ? "\(m) Min." : "\(m / 60):\(String(format: "%02d", m % 60)) Std." }

    func text(_ mins: [LagMinute], _ incs: [LagIncident]) -> String {
        var s = "Lag-Verlauf \(title)\n"
        for f in factList(mins, incs) { s += "\(f.1): \(f.0)\n" }
        s += "\n"
        for i in incs { s += "\(LagFiles.stamp.string(from: i.start))  \(Int(i.seconds)) s  max \(i.maxMs > 0 ? "\(i.maxMs) ms" : "–")  \(i.cause)  \(m.placeName(i.place))\n" }
        return s
    }

    func saveReport(_ mins: [LagMinute], _ incs: [LagIncident]) {
        func e(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        var h = "<!DOCTYPE html><html lang=\"de\"><meta charset=\"utf-8\"><title>Lag-Bericht</title><style>body{font:15px -apple-system,system-ui,sans-serif;max-width:900px;margin:30px auto;padding:0 16px}.f{display:flex;flex-wrap:wrap;gap:10px}.f div{background:#f2f2f5;border-radius:12px;padding:10px 14px}.f b{display:block;font-size:20px}table{border-collapse:collapse;width:100%}td,th{text-align:left;padding:6px 8px;border-bottom:1px solid #e4e4e8}.bar{display:flex;height:30px;border-radius:6px;overflow:hidden;background:#eee}.bar i{flex:1}</style>"
        h += "<h1>Lag-Bericht · \(e(title))</h1><div class=\"f\">"
        for f in factList(mins, incs) { h += "<div><b>\(e(f.0))</b>\(e(f.1))</div>" }
        h += "</div>"
        var d = from
        while d < to {
            h += "<p>\(d.formatted(.dateTime.weekday(.abbreviated).day().month()))</p><div class=\"bar\">"
            for q in 0..<96 {
                let a = d.addingTimeInterval(Double(q) * 900), b = a.addingTimeInterval(900)
                let ms = mins.filter { $0.t >= a && $0.t < b }
                let c = LagReport.slotColor(ms, incs, a, b, m.threshold)
                h += "<i style=\"background:\(c)\"></i>"
            }
            h += "</div>"
            d = Calendar.current.date(byAdding: .day, value: 1, to: d)!
        }
        h += "<h2>Lags</h2><table><tr><th>Zeit</th><th>Dauer</th><th>Max</th><th>Ursache</th><th>Ort</th></tr>"
        for i in incs { h += "<tr><td>\(LagFiles.stamp.string(from: i.start))</td><td>\(Int(i.seconds)) s</td><td>\(i.maxMs > 0 ? "\(i.maxMs) ms" : "–")</td><td>\(e(i.cause))</td><td>\(e(m.placeName(i.place)))</td></tr>" }
        h += "</table></html>"
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Lag-Bericht \(LagFiles.minute.string(from: from).prefix(10)).html")
        do { try h.write(to: url, atomically: true, encoding: .utf8); NSWorkspace.shared.open(url) } catch { }
    }
}

/// Zeitleiste: eine Zeile pro Tag, jede Minute ein Strich; schraffiert = nicht gemessen.
struct LagTimeline: View {
    let from: Date; let days: Int; let minutes: [LagMinute]; let incidents: [LagIncident]; let threshold: Int; let marked: LagIncident?
    var pick: (Date) -> Void
    var body: some View {
        let byMin = Dictionary(minutes.map { ($0.t, $0) }, uniquingKeysWith: { a, _ in a })
        var lagMin = Set<Date>()
        for i in incidents {
            var t = Date(timeIntervalSince1970: floor(i.start.timeIntervalSince1970 / 60) * 60)
            while t < i.end { lagMin.insert(t); t = t.addingTimeInterval(60) }
        }
        return GeometryReader { geo in
            let label: CGFloat = days > 1 ? 70 : 0
            let rowH: CGFloat = days > 1 ? 30 : 110
            let w = geo.size.width - label
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for d in 0..<days {
                        let date = Calendar.current.date(byAdding: .day, value: d, to: from)!
                        let y = CGFloat(d) * (rowH + 4)
                        let r = CGRect(x: label, y: y, width: w, height: rowH)
                        ctx.fill(Path(r), with: .color(.gray.opacity(0.18)))
                        let colW = w / 1440
                        for i in 0..<1440 {
                            let t = date.addingTimeInterval(Double(i) * 60)
                            guard let mm = byMin[t] else { continue }
                            let c: Color = mm.offline ? Color(red: 0.47, green: 0.24, blue: 0.63) : lagMin.contains(t) ? AppleColor.red : (mm.maxMs > threshold || mm.lost > 0) ? AppleColor.orange : AppleColor.green
                            let h: CGFloat = days > 1 || mm.offline || mm.avg < 0 ? rowH : max(rowH * 0.35, min(rowH, rowH * (0.35 + 0.65 * min(1, CGFloat(max(mm.maxMs, mm.avg)) / CGFloat(max(200, threshold * 2))))))
                            ctx.fill(Path(CGRect(x: label + CGFloat(i) * colW, y: y + rowH - h, width: lagMin.contains(t) ? max(3, colW) : max(1, colW + 0.5), height: h)), with: .color(c))
                        }
                        if let mk = marked, Calendar.current.isDate(mk.start, inSameDayAs: date) {
                            let x = label + CGFloat(mk.start.timeIntervalSince(date) / 60) * colW
                            ctx.stroke(Path(CGRect(x: x - 3, y: y - 2, width: max(6, CGFloat(mk.seconds / 60) * colW + 6), height: rowH + 4)), with: .color(.primary), lineWidth: 2)
                        }
                    }
                    let bottom = CGFloat(days) * (rowH + 4)
                    for hr in stride(from: 0, through: 24, by: days > 1 ? 3 : 2) {
                        let x = label + w * CGFloat(hr) / 24
                        ctx.stroke(Path { p in p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: bottom - 4)) }, with: .color(.gray.opacity(0.35)), lineWidth: 0.5)
                        ctx.draw(Text("\(hr):00").font(.caption2).foregroundColor(.secondary), at: CGPoint(x: min(max(x, label + 14), geo.size.width - 14), y: bottom + 8))
                    }
                }
                if days > 1 {
                    ForEach(0..<days, id: \.self) { d in
                        let date = Calendar.current.date(byAdding: .day, value: d, to: from)!
                        Text(date.formatted(.dateTime.weekday(.abbreviated).day().month(.defaultDigits))).font(.caption)
                            .foregroundStyle(Calendar.current.isDateInToday(date) ? Color.accentColor : .secondary)
                            .frame(width: label - 6, height: rowH, alignment: .trailing)
                            .offset(y: CGFloat(d) * (rowH + 4))
                            .onTapGesture { pick(date) }
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { loc in
                guard days > 1 else { return }
                let d = Int(loc.y / (rowH + 4))
                if d >= 0 && d < days { pick(Calendar.current.date(byAdding: .day, value: d, to: from)!) }
            }
        }
    }
}

// MARK: - Speedtest

struct SpeedRecord { var t: Date; var down: Double; var up: Double; var ping: Int; var place: String; var band = "" }

enum SpeedStore {
    static var file: URL { LagFiles.dir.appendingPathComponent("speed.txt") }
    static func all() -> [SpeedRecord] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { l in
            let p = l.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            guard p.count >= 5, let t = Double(p[0]) else { return nil }
            return SpeedRecord(t: Date(timeIntervalSince1970: t), down: Double(p[1]) ?? 0, up: Double(p[2]) ?? 0, ping: Int(p[3]) ?? -1, place: p[4], band: p.count > 5 ? p[5] : "")
        }
    }
    static func save(_ r: SpeedRecord) {
        LagFiles.append(file, "\(r.t.timeIntervalSince1970);\(String(format: "%.1f", r.down));\(String(format: "%.1f", r.up));\(r.ping);\(r.place);\(r.band)\n")
    }
}

/// Misst gegen Cloudflare: 4 Verbindungen parallel, die erste Sekunde zählt nicht.
final class SpeedRunner: ObservableObject {
    @Published var phase = ""
    @Published var value = 0.0
    @Published var running = false
    @Published var result: SpeedRecord?
    private var task: Task<Void, Never>?

    func start() {
        if running { task?.cancel(); running = false; phase = "Abgebrochen"; return }
        running = true; result = nil
        let place = LagModel.shared.placeKey, band = LagModel.shared.band
        task = Task { @MainActor in
            let ping = await Self.ping()
            phase = "Download"
            let down = await measure { await Self.download() }
            if Task.isCancelled { return }
            phase = "Upload"
            let up = await measure { await Self.upload() }
            if Task.isCancelled { return }
            let r = SpeedRecord(t: Date(), down: down, up: up, ping: ping, place: place, band: band)
            SpeedStore.save(r)
            result = r; running = false; phase = "Fertig"
        }
    }

    @MainActor private func measure(_ worker: @escaping @Sendable () async -> Int) async -> Double {
        let counter = ByteCounter()
        let start = Date()
        let workers = (0..<4).map { _ in Task.detached { while !Task.isCancelled { let n = await worker(); await counter.add(n, warm: Date().timeIntervalSince(start) > 1.5) } } }
        while Date().timeIntervalSince(start) < 8 && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 200_000_000)
            let t = max(0.1, Date().timeIntervalSince(start) - 1.5)
            value = Double(await counter.counted) * 8 / 1e6 / t
        }
        workers.forEach { $0.cancel() }
        return Double(await counter.counted) * 8 / 1e6 / max(0.1, Date().timeIntervalSince(start) - 1.5)
    }

    static func ping() async -> Int {
        var best = Int.max
        for _ in 0..<5 {
            let s = Date()
            if let u = URL(string: "https://speed.cloudflare.com/__down?bytes=0"), (try? await URLSession.shared.data(from: u)) != nil { best = min(best, Int(Date().timeIntervalSince(s) * 1000)) }
        }
        return best == .max ? -1 : best
    }
    static func download() async -> Int {
        guard let u = URL(string: "https://speed.cloudflare.com/__down?bytes=10000000"), let (d, _) = try? await URLSession.shared.data(from: u) else { return 0 }
        return d.count
    }
    static func upload() async -> Int {
        guard let u = URL(string: "https://speed.cloudflare.com/__up") else { return 0 }
        var req = URLRequest(url: u); req.httpMethod = "POST"
        let body = Data(count: 2_000_000)
        guard (try? await URLSession.shared.upload(for: req, from: body)) != nil else { return 0 }
        return body.count
    }
}

actor ByteCounter {
    var counted = 0
    func add(_ n: Int, warm: Bool) { if warm { counted += n } }
}

struct SpeedView: View {
    @StateObject private var r = SpeedRunner()
    @ObservedObject var m = LagModel.shared
    @State private var switching = false
    @State private var bandMsg = ""
    func switchBand(_ b: CWChannelBand) {
        switching = true; bandMsg = "Wechsle …"
        Task {
            let err = await MacBand.switchTo(b)
            switching = false
            bandMsg = err ?? "Verbunden"
        }
    }
    var body: some View {
        let key = m.placeKey
        let name = key.isEmpty ? "unbekanntem Ort" : m.placeName(key)
        let mine = SpeedStore.all().filter { !key.isEmpty && m.placeName($0.place) == name }.sorted { $0.t > $1.t }.prefix(4)
        VStack(alignment: .leading, spacing: 12) {
            Text("Messung in: \(name)" + (m.band.isEmpty ? "" : " · gerade " + m.band)).foregroundStyle(.secondary)
            if m.ssid != nil {
                HStack {
                    Button("Auf 2,4 GHz") { switchBand(.band2GHz) }.disabled(switching || m.band == "2,4 GHz")
                    Button("Auf 5 GHz") { switchBand(.band5GHz) }.disabled(switching || m.band == "5 GHz")
                    if !bandMsg.isEmpty { Text(bandMsg).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }.controlSize(.small).disabled(r.running)
            }
            if let res = r.result {
                Text("↓ \(Int(res.down))  ↑ \(Int(res.up))").font(.system(size: 40, weight: .bold, design: .rounded))
                Text("Mbit/s · Ping \(res.ping) ms").foregroundStyle(.secondary)
            } else {
                Text(r.running ? String(format: "%.1f", r.value) : "–").font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                Text(r.running ? "\(r.phase) · Mbit/s" : "Mbit/s").foregroundStyle(.secondary)
            }
            Divider()
            if mine.isEmpty { Text("Hier wurde noch nicht gemessen.").font(.callout).foregroundStyle(.secondary) }
            ForEach(Array(mine.enumerated()), id: \.offset) { _, s in
                Text("\(s.t.formatted(date: .numeric, time: .shortened))   ↓ \(String(format: "%.1f", s.down))   ↑ \(String(format: "%.1f", s.up)) Mbit/s   Ping \(s.ping) ms" + (s.band.isEmpty ? "" : "   " + s.band)).font(.callout).monospacedDigit()
            }
            HStack { Spacer(); Button(r.running ? "Abbrechen" : (r.result == nil ? "Starten" : "Nochmal")) { r.start() }.buttonStyle(.borderedProminent) }
        }
        .padding(20).frame(width: 420)
    }
}
