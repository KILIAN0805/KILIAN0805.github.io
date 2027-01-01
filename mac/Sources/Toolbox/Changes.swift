import SwiftUI
import AppKit

/// Vorher-Nachher: merken, wann man etwas am Netz geändert hat, und die Messwerte davor und danach vergleichen.
struct LagChange: Codable, Identifiable, Hashable {
    var id = UUID()
    var t: Date
    var text: String
    var auto = false
}

struct LagStats {
    var hours = 0.0, lagsPerHour = 0.0, avgPing = -1.0, avgPeak = -1.0, loss = 0.0
    var lags = 0
    var line: String {
        hours <= 0 ? "keine Messung" : String(format: "%.1f Lags/Std. · Ping %@ · Spitzen %@ · Verlust %.1f %% · %@", lagsPerHour,
            avgPing >= 0 ? "\(Int(avgPing)) ms" : "–", avgPeak >= 0 ? "\(Int(avgPeak)) ms" : "–", loss, LagChanges.hoursText(hours))
    }
}

struct LagCompare {
    var before = LagStats(), after = LagStats()
    var places: [(String, LagStats, LagStats)] = []
    var verdict = ""
    var better = false, worse = false
}

enum LagChanges {
    static var all: [LagChange] {
        get { (UserDefaults.standard.data(forKey: "lagChanges").flatMap { try? JSONDecoder().decode([LagChange].self, from: $0) } ?? []).sorted { $0.t < $1.t } }
        set { if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: "lagChanges") }; NotificationCenter.default.post(name: .lagChangesChanged, object: nil) }
    }

    static func add(_ text: String, auto: Bool = false) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var l = all
        if auto, let last = l.last, last.auto, Date().timeIntervalSince(last.t) < 600 { l[l.count - 1].text = t }
        else { l.append(LagChange(t: Date(), text: t, auto: auto)) }
        all = l
    }

    static func remove(_ c: LagChange) { all = all.filter { $0.id != c.id } }

    static func hoursText(_ h: Double) -> String { h < 1 ? "\(Int(h * 60)) Min." : h < 48 ? String(format: "%.1f Std.", h) : String(format: "%.1f Tage", h / 24) }

    static func stats(_ mins: [LagMinute], _ incs: [LagIncident]) -> LagStats {
        var s = LagStats()
        s.hours = Double(mins.count) / 60
        s.lags = incs.count
        if s.hours > 0 { s.lagsPerHour = Double(incs.count) / s.hours }
        let p = mins.filter { $0.avg >= 0 }
        if !p.isEmpty { s.avgPing = Double(p.map(\.avg).reduce(0, +)) / Double(p.count); s.avgPeak = Double(p.map(\.maxMs).reduce(0, +)) / Double(p.count) }
        let sent = mins.map(\.count).reduce(0, +)
        if sent > 0 { s.loss = Double(mins.map(\.lost).reduce(0, +)) * 100 / Double(sent) }
        return s
    }

    /// Bis zu 7 Tage davor (höchstens bis zur vorigen Änderung) gegen die Zeit danach (bis zur nächsten, höchstens 7 Tage).
    static func compare(_ c: LagChange) -> LagCompare {
        let list = all
        let i = list.firstIndex { $0.id == c.id }
        var from = c.t.addingTimeInterval(-7 * 86400), to = c.t.addingTimeInterval(7 * 86400)
        if let i, i > 0, list[i - 1].t > from { from = list[i - 1].t }
        if let i, i < list.count - 1, list[i + 1].t < to { to = list[i + 1].t }
        if to > Date() { to = Date() }
        let mins = LagFiles.minutes(from: from, to: to).filter { !$0.offline && $0.count > 0 }
        let incs = LagFiles.loadAll().filter { $0.start >= from && $0.start < to }
        var r = LagCompare()
        r.before = stats(mins.filter { $0.t < c.t }, incs.filter { $0.start < c.t })
        r.after = stats(mins.filter { $0.t >= c.t }, incs.filter { $0.start >= c.t })
        for place in Set(mins.map(\.place)).filter({ !$0.isEmpty }) {
            let b = stats(mins.filter { $0.t < c.t && $0.place == place }, incs.filter { $0.start < c.t && $0.place == place })
            let a = stats(mins.filter { $0.t >= c.t && $0.place == place }, incs.filter { $0.start >= c.t && $0.place == place })
            if b.hours >= 1 && a.hours >= 1 { r.places.append((LagModel.shared.placeName(place), b, a)) }
        }
        if r.before.hours < 2 { r.verdict = "Vorher zu wenig gemessen (\(hoursText(r.before.hours))), kein Vergleich möglich." }
        else if r.after.hours < 3 { r.verdict = "Danach erst \(hoursText(r.after.hours)) gemessen. Ein paar Stunden Laufzeit braucht es für eine Aussage." }
        else if r.before.lags == 0 && r.after.lags == 0 { r.verdict = "Vorher und nachher keine Lags." }
        else {
            let b = r.before.lagsPerHour, a = r.after.lagsPerHour
            if b <= 0 { r.verdict = String(format: "Vorher keine Lags, seitdem %.1f pro Stunde – schlechter.", a); r.worse = true }
            else {
                let ch = (a - b) / b
                if ch <= -0.25 { r.verdict = "\(Int(-ch * 100)) % weniger Lags pro Stunde – hat geholfen."; r.better = true }
                else if ch >= 0.25 { r.verdict = "\(Int(ch * 100)) % mehr Lags pro Stunde – eher schlechter."; r.worse = true }
                else { r.verdict = "Kaum Unterschied bei den Lags." }
            }
            if r.before.avgPing > 0, r.after.avgPing > 0, abs(r.after.avgPing - r.before.avgPing) >= 5 { r.verdict += " Ping im Schnitt \(Int(r.before.avgPing)) → \(Int(r.after.avgPing)) ms." }
        }
        return r
    }
}

extension Notification.Name { static let lagChangesChanged = Notification.Name("lagChangesChanged") }

struct ChangesView: View {
    @State private var list = LagChanges.all.reversed() as [LagChange]
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Was hast du geändert? z. B. Powerline in andere Steckdose", text: $note).textFieldStyle(.roundedBorder)
                GlassButton(title: "Jetzt merken", prominent: true) { LagChanges.add(note); note = "" }.disabled(note.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if list.isEmpty { Text("Noch nichts gemerkt. Trag ein, was du änderst – nach ein paar Stunden siehst du hier, ob es besser geworden ist.").foregroundStyle(.secondary) }
                    ForEach(list) { c in ChangeCard(change: c) }
                }
            }
        }
        .padding(18)
        .frame(minWidth: 620, minHeight: 480)
        .onReceive(NotificationCenter.default.publisher(for: .lagChangesChanged)) { _ in list = LagChanges.all.reversed() }
    }
}

struct ChangeCard: View {
    let change: LagChange
    var body: some View {
        let r = LagChanges.compare(change)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(change.text).font(.headline)
                Spacer()
                Button(role: .destructive) { LagChanges.remove(change) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
            }
            Text(change.t.formatted(date: .abbreviated, time: .shortened) + (change.auto ? " · automatisch eingetragen" : "")).font(.caption).foregroundStyle(.secondary)
            Text(r.verdict).fontWeight(.semibold).foregroundStyle(r.better ? AppleColor.green : r.worse ? AppleColor.red : .primary)
            Text("Vorher: " + r.before.line).font(.callout).foregroundStyle(.secondary)
            Text("Nachher: " + r.after.line).font(.callout).foregroundStyle(.secondary)
            ForEach(r.places.prefix(5), id: \.0) { p in
                Text(String(format: "%@: %.1f → %.1f Lags/Std.", p.0, p.1.lagsPerHour, p.2.lagsPerHour)).font(.callout)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
