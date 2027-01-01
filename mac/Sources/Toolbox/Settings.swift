import SwiftUI
import AppKit
import ServiceManagement

/// Einstellungen der Toolbox / App: Design, eigene Menüleisten-Symbole, Start, Updates.
struct SettingsView: View {
    @AppStorage("winDesign") private var win = false
    @AppStorage("own_links") var ownLinks = false
    @AppStorage("own_sync") var ownSync = false
    @AppStorage("own_audio") var ownAudio = false
    @AppStorage("own_tasks") var ownTasks = false
    @AppStorage("own_lag") var ownLag = false
    @AppStorage("own_desktop") var ownDesktop = false
    @State private var launch = SMAppService.mainApp.status == .enabled
    @ObservedObject private var upd = MacUpdater.shared

    func binding(_ m: Module) -> Binding<Bool> {
        switch m {
        case .links: return $ownLinks
        case .sync: return $ownSync
        case .audio: return $ownAudio
        case .tasks: return $ownTasks
        case .lag: return $ownLag
        case .desktop: return $ownDesktop
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Section2(title: "Design") {
                Picker("", selection: $win) { Text("Apple").tag(false); Text("Windows").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().padding(10)
            }
            if AppConfig.modules.count > 1 {
                Section2(title: "Eigenes Symbol in der Menüleiste") {
                    ForEach(Array(AppConfig.modules.enumerated()), id: \.element) { i, m in
                        Row(last: i == AppConfig.modules.count - 1) {
                            Image(systemName: m.symbol).frame(width: 20)
                            Toggle(m.title, isOn: binding(m)).toggleStyle(.switch)
                        }
                    }
                }
            }
            Section2(title: "Allgemein") {
                Row {
                    Toggle("Beim Anmelden starten", isOn: $launch).toggleStyle(.switch)
                        .onChange(of: launch) { _, on in do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { } }
                }
                Row(last: true) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Version \(upd.current)")
                        if !upd.status.isEmpty { Text(upd.status).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    GlassButton(title: upd.available != nil ? "Update installieren" : "Nach Updates suchen") { Task { await upd.check(install: true) } }
                }
            }
            HStack { Spacer(); GlassButton(title: "Fertig", prominent: true) { SettingsWindow.win?.close() } }
        }
        .padding(18)
        .frame(width: 380)
    }
}

enum SettingsWindow {
    static var win: NSWindow?
    static func open() {
        // die Einstellungen stehen jetzt im großen Fenster
        ZentraleWindow.open("toolbox")
    }

    /// Altes kleines Einstellungsfenster, falls es doch noch gebraucht wird
    static func openClassic() {
        if let w = win { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = AppConfig.name + " – Einstellungen"; w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: SettingsView())
        w.setContentSize(w.contentView!.fittingSize)
        w.center(); win = w
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
    }
}
