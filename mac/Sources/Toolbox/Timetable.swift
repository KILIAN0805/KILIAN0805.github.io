import SwiftUI
import AppKit

/// Stundenplan (Mo–Fr, 11 Stunden) – dasselbe Format wie unter Windows, im Konto unter „stundenplan“.
final class Timetable: ObservableObject {
    static let shared = Timetable()
    static let dayNames = ["Mo", "Di", "Mi", "Do", "Fr"]
    static let periods = 11
    static let standardTimes = ["08:00-08:45", "08:45-09:30", "09:45-10:30", "10:30-11:15", "11:30-12:15", "12:15-13:00", "13:15-14:00", "14:00-14:45", "14:45-15:30", "15:30-16:15", "16:15-17:00"]

    @Published var cells: [[String]] = Array(repeating: Array(repeating: "", count: 11), count: 5)
    @Published var times: [String] = Timetable.standardTimes

    var subjects: [String] {
        var s: [String] = []
        for d in cells { for c in d where !c.isEmpty && !s.contains(where: { $0.caseInsensitiveCompare(c) == .orderedSame }) { s.append(c) } }
        return s.sorted()
    }
    var empty: Bool { subjects.isEmpty }

    init() {
        if let d = UserDefaults.standard.dictionary(forKey: "timetable") { apply(d) }
    }

    var json: [String: Any] {
        var days: [String: Any] = [:]
        for (i, n) in Self.dayNames.enumerated() { days[n] = cells[i] }
        return ["zeiten": times, "tage": days]
    }

    func apply(_ d: [String: Any]) {
        if let z = d["zeiten"] as? [Any] { for i in 0..<min(z.count, Self.periods) { if let s = z[i] as? String { times[i] = s } } }
        if let t = d["tage"] as? [String: Any] {
            for (i, n) in Self.dayNames.enumerated() {
                guard let l = t[n] as? [Any] else { continue }
                for p in 0..<min(l.count, Self.periods) { cells[i][p] = ((l[p] as? String) ?? "").trimmingCharacters(in: .whitespaces) }
            }
        }
    }

    func save() {
        UserDefaults.standard.set(json, forKey: "timetable")
        Task { await TasksModel.shared.put("stundenplan", json) }
    }

    /// Vom Konto holen (z. B. am Windows-PC eingetragen).
    @MainActor func pull() async {
        guard let d = await TasksModel.shared.getJSON("stundenplan") as? [String: Any] else { return }
        apply(d)
        UserDefaults.standard.set(json, forKey: "timetable")
    }

    /// Nächste Stunde eines Fachs ab heute, für „bis zur nächsten Stunde“.
    func nextLesson(_ fach: String, after: Date = Date()) -> Date? {
        let cal = Calendar.current
        for add in 1...14 {
            guard let day = cal.date(byAdding: .day, value: add, to: cal.startOfDay(for: after)) else { continue }
            let wd = cal.component(.weekday, from: day) - 2 // Mo = 0
            guard wd >= 0, wd < 5 else { continue }
            if cells[wd].contains(where: { $0.caseInsensitiveCompare(fach) == .orderedSame }) { return day }
        }
        return nil
    }
}

enum TimetableWindow {
    static func open() {
        Task { @MainActor in await Timetable.shared.pull() }
        LagWindows.show("timetable", "Stundenplan", resizable: true, TimetableView())
    }
}

struct TimetableView: View {
    @ObservedObject private var t = Timetable.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    Text("").frame(width: 100)
                    ForEach(Timetable.dayNames, id: \.self) { Text($0).font(.headline).frame(maxWidth: .infinity) }
                }
                ForEach(0..<Timetable.periods, id: \.self) { p in
                    GridRow {
                        TextField("", text: $t.times[p]).textFieldStyle(.roundedBorder).font(.caption.monospacedDigit()).frame(width: 100)
                        ForEach(0..<5, id: \.self) { d in
                            TextField("", text: $t.cells[d][p]).textFieldStyle(.roundedBorder)
                        }
                    }
                }
            }
            HStack {
                Text("Fächer wie in den Aufgaben schreiben, dann weiß die App, wann die nächste Stunde ist.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                GlassButton(title: "Speichern", prominent: true) { t.save(); LagWindows.wins["timetable"]?.close() }
            }
        }
        .padding(18)
        .frame(minWidth: 760)
    }
}
