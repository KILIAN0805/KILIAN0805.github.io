import SwiftUI
import AppKit

/// Aufgabe bearbeiten oder löschen – gleiche Felder wie unter Windows und auf der Handy-Seite.
struct TaskEditView: View {
    let original: TaskItem
    @ObservedObject var m = TasksModel.shared
    @State private var text = ""
    @State private var fach = ""
    @State private var note = ""
    @State private var hasDue = false
    @State private var due = Date()
    @State private var star = false
    @State private var cal = true
    @State private var rep = 0
    @State private var subs: [Sub] = []
    @State private var files: [[String: Any]] = []
    @State private var confirmDelete = false
    struct Sub: Identifiable { let id = UUID(); var t: String; var d: Bool }

    var categories: [String] { Array(Set(m.tasks.values.map(\.fach).filter { !$0.isEmpty })).sorted().prefix(6).map { $0 } }

    var body: some View {
        Form {
            TextField("Was", text: $text, prompt: Text("z. B. Mathe S. 24"))
            VStack(alignment: .leading, spacing: 4) {
                TextField("Kategorie", text: $fach, prompt: Text("Schule, Privat …"))
                HStack(spacing: 4) { ForEach(categories, id: \.self) { c in Button(c) { fach = c }.buttonStyle(.bordered).controlSize(.small) } }
            }
            Toggle("Fällig", isOn: $hasDue)
            if hasDue { DatePicker("Datum", selection: $due, displayedComponents: .date) }
            Picker("Wiederholen", selection: $rep) { ForEach(0..<5) { Text(["Nie", "Täglich", "Wöchentlich", "Monatlich", "Jährlich"][$0]).tag($0) } }
            Toggle("Wichtig", isOn: $star)
            Toggle("Im Kalender anzeigen", isOn: $cal)
            Section("Unteraufgaben") {
                ForEach($subs) { $s in
                    HStack {
                        Toggle("", isOn: $s.d).labelsHidden().toggleStyle(.checkbox)
                        TextField("", text: $s.t)
                        Button { subs.removeAll { $0.id == s.id } } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                    }
                }
                Button("+ Unteraufgabe") { subs.append(Sub(t: "", d: false)) }.buttonStyle(.link)
            }
            Section("Notiz") { TextEditor(text: $note).frame(height: 60) }
            if !files.isEmpty {
                Section("Dateien") {
                    ForEach(Array(files.enumerated()), id: \.offset) { i, f in
                        HStack {
                            let cloud = (f["mode"] as? String ?? "cloud") == "cloud"
                            Button(f["name"] as? String ?? "Datei") { Task { @MainActor in if let e = await m.openFile(f) { m.status = e } } }.buttonStyle(.link).disabled(!cloud)
                            if !cloud { Text("nur auf " + (f["pc"] as? String ?? "PC")).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Button { files.remove(at: i) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 560)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Löschen", role: .destructive) { confirmDelete = true }
                Spacer()
                Button("Abbrechen") { TaskEditWindow.win?.close() }.keyboardShortcut(.cancelAction)
                Button("Speichern") { save() }.keyboardShortcut(.defaultAction).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty && fach.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(12).background(.bar)
        }
        .confirmationDialog("Aufgabe löschen?", isPresented: $confirmDelete) {
            Button("Löschen", role: .destructive) { delete() }
        }
        .onAppear {
            let t = m.tasks[original.id] ?? original
            text = t.text; fach = t.fach; note = t.note; star = t.star; cal = t.cal; rep = t.rep
            if let d = t.dueDate { hasDue = true; due = d }
            subs = t.subs.map { Sub(t: $0["t"] as? String ?? "", d: $0["d"] as? Bool ?? false) }
            files = t.files
        }
    }

    func save() {
        var t = m.tasks[original.id] ?? original
        let removed = t.files.filter { f in !files.contains { ($0["id"] as? String) == (f["id"] as? String) } }
        t.text = text.trimmingCharacters(in: .whitespaces); t.fach = fach.trimmingCharacters(in: .whitespaces); t.note = note
        t.due = hasDue ? TaskItem.ymd(due) : ""
        t.star = star; t.cal = cal; t.rep = rep
        t.subs = subs.filter { !$0.t.trimmingCharacters(in: .whitespaces).isEmpty }.map { ["t": $0.t, "d": $0.d] }
        t.files = files
        m.write(t)
        removeCloudFiles(removed)
        TaskEditWindow.win?.close()
    }

    func delete() {
        var t = m.tasks[original.id] ?? original
        let gone = t.files
        t.del = true; t.files = []
        m.write(t)
        removeCloudFiles(gone)
        TaskEditWindow.win?.close()
    }

    /// Dateien im Konto mitlöschen (Verknüpfungen und Kopien auf einem PC bleiben, die gehören dem PC)
    func removeCloudFiles(_ list: [[String: Any]]) {
        let ids = list.filter { ($0["mode"] as? String ?? "cloud") == "cloud" }.compactMap { $0["id"] as? String }
        guard !ids.isEmpty else { return }
        Task { for id in ids { await m.put("files/\(id)", NSNull()) } }
    }
}

enum TaskEditWindow {
    static var win: NSWindow?
    static func open(_ t: TaskItem) {
        win?.close()
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = t.fach.isEmpty ? "Bearbeiten" : t.fach; w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: TaskEditView(original: t))
        w.setContentSize(w.contentView!.fittingSize)
        w.center(); win = w
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
    }
}
