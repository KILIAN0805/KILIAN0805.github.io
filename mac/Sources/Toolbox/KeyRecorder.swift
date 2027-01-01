import SwiftUI
import AppKit
import Carbon.HIToolbox

/// Tastenkürzel: Tastencode + Carbon-Modifier, gespeichert in UserDefaults.
struct MacCombo: Equatable {
    var keyCode: UInt32
    var mods: UInt32
    var name: String   // Taste, wie sie auf der Tastatur steht

    static let none = MacCombo(keyCode: 0, mods: 0, name: "")
    var isSet: Bool { !name.isEmpty }

    var text: String {
        guard isSet else { return "Keins" }
        var s = ""
        if mods & UInt32(controlKey) != 0 { s += "⌃" }
        if mods & UInt32(optionKey) != 0 { s += "⌥" }
        if mods & UInt32(shiftKey) != 0 { s += "⇧" }
        if mods & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + name
    }

    static func load(_ key: String, default d: MacCombo) -> MacCombo {
        guard let a = UserDefaults.standard.array(forKey: key), a.count == 3,
              let k = a[0] as? Int, let m = a[1] as? Int, let n = a[2] as? String else { return d }
        return MacCombo(keyCode: UInt32(k), mods: UInt32(m), name: n)
    }
    func save(_ key: String) { UserDefaults.standard.set([Int(keyCode), Int(mods), name], forKey: key) }

    static var search: MacCombo { load("hk.search", default: MacCombo(keyCode: UInt32(kVK_ANSI_S), mods: UInt32(controlKey | optionKey), name: "S")) }
    static var mic: MacCombo { load("hk.mic", default: MacCombo(keyCode: UInt32(kVK_ANSI_M), mods: UInt32(controlKey | optionKey), name: "M")) }

    static func from(_ e: NSEvent) -> MacCombo {
        let f = e.modifierFlags
        var m: UInt32 = 0
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.command) { m |= UInt32(cmdKey) }
        let special: [UInt16: String] = [UInt16(kVK_Space): "Leertaste", UInt16(kVK_Return): "↩", UInt16(kVK_UpArrow): "↑", UInt16(kVK_DownArrow): "↓",
                                         UInt16(kVK_LeftArrow): "←", UInt16(kVK_RightArrow): "→", UInt16(kVK_Delete): "⌫", UInt16(kVK_Tab): "⇥"]
        let fkeys: [UInt16: String] = [UInt16(kVK_F1): "F1", UInt16(kVK_F2): "F2", UInt16(kVK_F3): "F3", UInt16(kVK_F4): "F4", UInt16(kVK_F5): "F5", UInt16(kVK_F6): "F6",
                                       UInt16(kVK_F7): "F7", UInt16(kVK_F8): "F8", UInt16(kVK_F9): "F9", UInt16(kVK_F10): "F10", UInt16(kVK_F11): "F11", UInt16(kVK_F12): "F12"]
        let n = special[e.keyCode] ?? fkeys[e.keyCode] ?? (e.charactersIgnoringModifiers ?? "").uppercased()
        return MacCombo(keyCode: UInt32(e.keyCode), mods: m, name: n)
    }
    var isFKey: Bool { name.count <= 3 && name.hasPrefix("F") && Int(name.dropFirst()) != nil }
}

/// „Neu aufnehmen“: Fenster auf, Tasten drücken, Übernehmen.
struct KeyRecorderView: View {
    let title: String
    let current: MacCombo
    let done: (MacCombo?) -> Void
    @State private var combo: MacCombo = .none
    @State private var live = ""
    @State private var problem = ""
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.weight(.semibold))
            Text("Drück jetzt die Tasten zusammen, z. B. ⌃⌥M.").foregroundStyle(.secondary)
            Text(live.isEmpty ? current.text : live)
                .font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity, minHeight: 70).background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.06)))
            Text(problem.isEmpty ? (combo.isSet ? "Passt. „Übernehmen“ drücken oder neu tippen." : " ") : problem)
                .font(.callout).foregroundStyle(problem.isEmpty ? Color.secondary : Color.red)
            HStack {
                Button("Entfernen") { finish(.none) }
                Spacer()
                Button("Abbrechen") { finish(nil) }.keyboardShortcut(.cancelAction)
                Button("Übernehmen") { finish(combo) }.buttonStyle(.borderedProminent).disabled(!combo.isSet || !problem.isEmpty)
            }
        }
        .padding(20).frame(width: 400)
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
                take(e); return nil   // nichts an andere Knöpfe weitergeben
            }
        }
        .onDisappear { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }
    }

    private func take(_ e: NSEvent) {
        if e.type == .flagsChanged {
            let c = MacCombo.from(e)
            live = c.mods == 0 ? "…" : String(c.text.dropLast(c.name.count)) + "…"
            return
        }
        if e.keyCode == UInt16(kVK_Escape), e.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty { finish(nil); return }
        let c = MacCombo.from(e)
        live = c.text
        let noMods = c.mods & UInt32(controlKey | optionKey | cmdKey) == 0
        if noMods && !c.isFKey { problem = "Bitte mit ⌃, ⌥ oder ⌘ kombinieren (F-Tasten gehen auch allein)."; combo = .none; return }
        if c != current && !Hotkey.isFree(c) { problem = "Das Kürzel benutzt schon ein anderes Programm – lieber ein anderes nehmen."; combo = .none; return }
        problem = ""; combo = c
    }

    private func finish(_ c: MacCombo?) {
        if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil
        done(c)
    }
}

enum KeyRecorderWindow {
    static var win: NSWindow?
    static func open(_ title: String, current: MacCombo, set: @escaping (MacCombo) -> Void) {
        win?.close()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 240), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Tastenkürzel"; w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: KeyRecorderView(title: title, current: current) { c in
            if let c { set(c) }
            win?.close(); win = nil
        })
        w.center(); win = w
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
    }
}

/// Zeile mit dem aktuellen Kürzel, Klick = neu aufnehmen.
struct ZComboRow: View {
    let title: String
    let key: String
    let current: () -> MacCombo
    @State private var shown = ""
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button {
                KeyRecorderWindow.open(title, current: current()) { c in
                    c.save(key); shown = c.text; Hotkey.shared.reregister()
                }
            } label: { Label(shown.isEmpty ? current().text : shown, systemImage: "pencil") }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}
