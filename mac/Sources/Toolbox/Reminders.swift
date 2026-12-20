import Foundation
import SwiftUI
import EventKit
import AppKit

/// iCloud-Erinnerungen. Nur macOS kommt da ran (EventKit) – der Mac legt sie ins Konto,
/// Windows und die Handy-Seite zeigen sie an und schicken Häkchen zurück (/remdone).
struct RemItem: Identifiable {
    let id, title, list, color, due, notes: String
    let hasTime: Bool
    let prio: Int
    var dueDate: Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = hasTime ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd"
        return f.date(from: due)
    }
    var dueText: String {
        guard let d = dueDate else { return "" }
        let day: String
        if Calendar.current.isDateInToday(d) { day = "heute" } else if Calendar.current.isDateInTomorrow(d) { day = "morgen" }
        else if d < Date.today { day = "überfällig" }
        else { day = d.formatted(.dateTime.weekday(.abbreviated).day().month(.twoDigits).locale(Locale(identifier: "de_DE"))) }
        return hasTime ? day + " " + d.formatted(.dateTime.hour().minute().locale(Locale(identifier: "de_DE"))) : day
    }
    var overdue: Bool { guard let d = dueDate else { return false }; return hasTime ? d < Date() : d < Date.today }
    var swiftColor: Color {
        let h = color.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard h.count >= 6, let v = UInt32(h.prefix(6), radix: 16) else { return .orange }
        return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    var json: [String: Any] { ["id": id, "title": title, "list": list, "color": color, "due": due, "time": hasTime, "notes": notes, "prio": prio] }
    static func key(_ id: String) -> String { String(id.map { ".#$[]/".contains($0) ? "_" : $0 }) }
}

final class RemModel: ObservableObject {
    static let shared = RemModel()
    @Published var items: [RemItem] = []
    @Published var hiddenLists: [String] = []
    @Published var access: Bool? = nil   // nil = noch nicht gefragt
    @AppStorage("remOn") var on = true { didSet { objectWillChange.send(); if on { TasksModel.shared.pull() } } }
    let store = EKEventStore()
    private var observing = false

    var visible: [RemItem] {
        guard on else { return [] }
        return items.filter { !hiddenLists.contains($0.list) }
            .sorted { ($0.dueDate ?? .distantFuture, $0.title) < ($1.dueDate ?? .distantFuture, $1.title) }
    }
    var lists: [String] { Array(Set(items.map { $0.list })).sorted() }

    private func requestAccess() async -> Bool {
        let st = EKEventStore.authorizationStatus(for: .reminder)
        if #available(macOS 14.0, *) {
            if st == .fullAccess { return true }
            if st == .notDetermined { return (try? await store.requestFullAccessToReminders()) ?? false }
            return false
        } else {
            if st == .authorized { return true }
            if st == .notDetermined { return (try? await store.requestAccess(to: .reminder)) ?? false }
            return false
        }
    }

    private func hex(_ c: CGColor?) -> String {
        guard let c, let n = NSColor(cgColor: c)?.usingColorSpace(.sRGB) else { return "#FF9500" }
        return String(format: "#%02X%02X%02X", Int(n.redComponent * 255), Int(n.greenComponent * 255), Int(n.blueComponent * 255))
    }

    private func fetch() async -> [RemItem] {
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let rems: [EKReminder] = await withCheckedContinuation { c in store.fetchReminders(matching: pred) { c.resume(returning: $0 ?? []) } }
        return rems.map { r in
            var due = "", time = false
            if let dc = r.dueDateComponents, let d = Calendar.current.date(from: dc) {
                time = dc.hour != nil
                let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = time ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd"
                due = f.string(from: d)
            }
            return RemItem(id: r.calendarItemIdentifier, title: r.title ?? "", list: r.calendar?.title ?? "", color: hex(r.calendar?.cgColor),
                           due: due, notes: r.notes ?? "", hasTime: time, prio: r.priority)
        }
    }

    private func complete(_ id: String) -> Bool {
        guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else { return false }
        r.isCompleted = true
        return (try? store.save(r, commit: true)) != nil
    }

    /// Wird bei jedem Abgleich von TasksModel aufgerufen.
    @MainActor func sync(_ m: TasksModel) async {
        // Einstellungen (ausgeblendete Listen) gelten für alle Geräte
        if let o = await m.getJSON("remsettings") as? [String: Any] { hiddenLists = o["hidden"] as? [String] ?? [] }
        guard on else { return }
        let ok = await requestAccess()
        access = ok
        guard ok else { return }
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
                Task { @MainActor in await RemModel.shared.sync(TasksModel.shared) }
            }
        }
        // Häkchen von Windows / Handy übernehmen
        if let done = await m.getJSON("remdone") as? [String: Any], !done.isEmpty {
            for (_, v) in done { if let id = v as? String { _ = complete(id) } }
            await m.put("remdone", NSNull())
        }
        let list = await fetch()
        items = list
        await m.put("reminders", ["upd": Date().timeIntervalSince1970 * 1000, "list": list.map { $0.json }])
    }

    @MainActor func toggle(_ r: RemItem) {
        if complete(r.id) { items.removeAll { $0.id == r.id }; Task { await sync(TasksModel.shared) } }
    }

    @MainActor func hideList(_ name: String) {
        hiddenLists.append(name)
        Task { await TasksModel.shared.put("remsettings", ["hidden": hiddenLists]) }
    }
    @MainActor func showAllLists() {
        hiddenLists = []
        Task { await TasksModel.shared.put("remsettings", ["hidden": [String]()]) }
    }
}

struct RemRow: View {
    let r: RemItem
    var compact = false
    let done: () -> Void
    @State private var checked = false
    var body: some View {
        HStack(spacing: 10) {
            Button { checked = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { done() } } label: {
                ZStack {
                    Circle().strokeBorder(r.swiftColor, lineWidth: 1.6).frame(width: 18, height: 18)
                    if checked { Circle().fill(r.swiftColor).frame(width: 12, height: 12) }
                }
            }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if r.prio > 0 && r.prio <= 4 { Text("!!!").foregroundStyle(r.swiftColor).font(.callout.bold()) }
                    Text(r.title).lineLimit(1)
                }
                if !compact { Text(r.list + (r.notes.isEmpty ? "" : " · " + r.notes)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            if !r.dueText.isEmpty { Text(r.dueText).font(.caption).foregroundStyle(r.overdue ? Color.red : .secondary) }
        }
        .padding(.vertical, compact ? 5 : 7)
    }
}
