import SwiftUI
import AppKit
import ServiceManagement

enum Module: String, CaseIterable, Identifiable {
    case links, sync, audio, tasks, lag, desktop
    var id: String { rawValue }
    var title: String {
        switch self {
        case .links: return "Links"
        case .sync: return "Sync"
        case .audio: return "Audio"
        case .tasks: return "Aufgaben"
        case .lag: return "Lag"
        case .desktop: return "Desktop"
        }
    }
    var symbol: String {
        switch self {
        case .links: return "house"
        case .sync: return "arrow.triangle.2.circlepath"
        case .audio: return "speaker.wave.2"
        case .tasks: return "checklist"
        case .lag: return "waveform.path.ecg"
        case .desktop: return "macwindow.on.rectangle"
        }
    }
}

enum AppConfig {
    /// Welche Teile diese App zeigt (Info.plist "K0805Modules"), so entstehen Toolbox und Einzel-Apps aus demselben Code.
    static let modules: [Module] = {
        let s = Bundle.main.object(forInfoDictionaryKey: "K0805Modules") as? String ?? "links,sync,audio,tasks,lag,desktop"
        let m = s.split(separator: ",").compactMap { Module(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
        return m.isEmpty ? Module.allCases : m
    }()
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Toolbox"
    static func has(_ m: Module) -> Bool { modules.contains(m) }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if AppConfig.has(.audio) { AudioModel.shared.start() }
        if AppConfig.has(.sync) { SyncModel.shared.start() }
        if AppConfig.has(.tasks) { TasksModel.shared.start() }
        if AppConfig.has(.lag) { LagModel.shared.start() }
        if AppConfig.has(.links) || AppConfig.has(.audio) { Hotkey.shared.register() }
        if AppConfig.has(.desktop) { DesktopModel.shared.start() }
        MacUpdater.shared.start()
        // Beim ersten Start automatisch mit dem Mac starten
        if !UserDefaults.standard.bool(forKey: "didFirstRun") {
            UserDefaults.standard.set(true, forKey: "didFirstRun")
            try? SMAppService.mainApp.register()
        }
    }
}

@main
struct ToolboxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    // Eigene Symbole in der Menüleiste für einzelne Teile (nur in der Toolbox)
    @AppStorage("own_links") var ownLinks = false
    @AppStorage("own_sync") var ownSync = false
    @AppStorage("own_audio") var ownAudio = false
    @AppStorage("own_tasks") var ownTasks = false
    @AppStorage("own_lag") var ownLag = false
    @AppStorage("own_desktop") var ownDesktop = false

    func own(_ m: Module, _ b: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { AppConfig.modules.count > 1 && AppConfig.has(m) && b.wrappedValue }, set: { b.wrappedValue = $0 })
    }

    var body: some Scene {
        MenuBarExtra {
            RootView()
        } label: {
            Image(systemName: AppConfig.modules.count > 1 ? "square.grid.2x2" : AppConfig.modules[0].symbol)
        }
        .menuBarExtraStyle(.window)
        MenuBarExtra(isInserted: own(.links, $ownLinks)) { RootView(fixed: .links) } label: { Image(systemName: Module.links.symbol) }.menuBarExtraStyle(.window)
        MenuBarExtra(isInserted: own(.sync, $ownSync)) { RootView(fixed: .sync) } label: { Image(systemName: Module.sync.symbol) }.menuBarExtraStyle(.window)
        MenuBarExtra(isInserted: own(.audio, $ownAudio)) { RootView(fixed: .audio) } label: { Image(systemName: Module.audio.symbol) }.menuBarExtraStyle(.window)
        MenuBarExtra(isInserted: own(.tasks, $ownTasks)) { RootView(fixed: .tasks) } label: { Image(systemName: Module.tasks.symbol) }.menuBarExtraStyle(.window)
        MenuBarExtra(isInserted: own(.lag, $ownLag)) { RootView(fixed: .lag) } label: { Image(systemName: Module.lag.symbol) }.menuBarExtraStyle(.window)
        MenuBarExtra(isInserted: own(.desktop, $ownDesktop)) { RootView(fixed: .desktop) } label: { Image(systemName: Module.desktop.symbol) }.menuBarExtraStyle(.window)
    }
}

struct RootView: View {
    var fixed: Module? = nil
    @AppStorage("tab") private var tab: String = AppConfig.modules[0].rawValue
    @AppStorage("winDesign") private var win = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @ObservedObject private var upd = MacUpdater.shared

    var current: Module { if let fixed { return fixed }; return Module(rawValue: tab).flatMap { AppConfig.has($0) ? $0 : nil } ?? AppConfig.modules[0] }

    var body: some View {
        VStack(spacing: 12) {
            if AppConfig.modules.count > 1 && fixed == nil {
                HStack(spacing: 6) {
                    TabBar(selection: $tab)
                    Button { CleanWindow.open() } label: { Image(systemName: "lock.fill").font(.system(size: 14)) }
                        .buttonStyle(.borderless).help("Putzmodus: Tastatur und Trackpad sperren")
                    Button { SettingsWindow.open() } label: { Image(systemName: "gearshape").font(.system(size: 15)) }
                        .buttonStyle(.borderless).help("Einstellungen")
                }
            } else {
                HStack {
                    Text(fixed?.title ?? AppConfig.name).font(.title3.weight(.semibold))
                    Spacer()
                    Button { CleanWindow.open() } label: { Image(systemName: "lock.fill") }.buttonStyle(.borderless).help("Putzmodus")
                    Button { SettingsWindow.open() } label: { Image(systemName: "gearshape") }.buttonStyle(.borderless).help("Einstellungen")
                }
            }
            Group {
                switch current {
                case .links: LinksView()
                case .sync: SyncView()
                case .audio: AudioView()
                case .tasks: TasksView()
                case .lag: LagView()
                case .desktop: DesktopView()
                }
            }
            .frame(maxWidth: .infinity)

            Divider().opacity(0.5)
            HStack {
                Toggle("Beim Anmelden starten", isOn: $launchAtLogin)
                    .toggleStyle(.switch).controlSize(.mini)
                    .onChange(of: launchAtLogin) { _, on in
                        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { }
                    }
                Spacer()
                Menu {
                    Text("Version \(upd.current)")
                    if !upd.status.isEmpty { Text(upd.status) }
                    Button(upd.available != nil ? "Update installieren" : "Nach Updates suchen") { Task { await upd.check(install: true) } }
                } label: { Text(upd.available != nil ? "Update" : "v\(upd.current)").foregroundStyle(upd.available != nil ? Color.accentColor : .secondary) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                Button("Beenden") { NSApp.terminate(nil) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .padding(14)
        .frame(width: 380)
    }
}

/// Tab-Leiste im Stil der macOS-Segmente, mit Liquid Glass ab macOS 26.
struct TabBar: View {
    @Binding var selection: String
    @Namespace private var ns

    var body: some View {
        GlassGroup {
            HStack(spacing: 4) {
                ForEach(AppConfig.modules) { m in
                    let on = selection == m.rawValue
                    Button {
                        withAnimation(.snappy(duration: 0.25)) { selection = m.rawValue }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: m.symbol).font(.system(size: 15, weight: .medium))
                            Text(m.title).font(.caption2.weight(on ? .semibold : .regular))
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(on ? Color.accentColor : Color.secondary)
                        .contentShape(Rectangle())
                        .background {
                            if on { SelectedPill().matchedGeometryEffect(id: "pill", in: ns) }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
        }
    }
}
