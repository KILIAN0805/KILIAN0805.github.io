import SwiftUI
import AppKit
import Carbon.HIToolbox

struct SiteLink: Identifiable { let id = UUID(); let name: String; let url: String; let symbol: String }

enum Site {
    static let home = "https://kilian0805.github.io/"
    static let links: [SiteLink] = [
        SiteLink(name: "Startseite", url: home, symbol: "house"),
        SiteLink(name: "Webshooter", url: home + "webshooter/", symbol: "hand.raised"),
        SiteLink(name: "Aufgaben", url: home + "aufgaben/", symbol: "checklist"),
        SiteLink(name: "Physik-Quiz", url: home + "physik/", symbol: "atom"),
        SiteLink(name: "Apps", url: home + "apps/", symbol: "square.grid.2x2"),
        SiteLink(name: "Sallust Lern-Arena", url: home + "sallust/", symbol: "book"),
        SiteLink(name: "Chemie 8B", url: home + "Philipp-Chemie-schulaufgabe/", symbol: "flask"),
    ]
    static func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }

    static func results(_ q: String) -> [SiteLink] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return links }
        var r = links.filter { $0.name.localizedCaseInsensitiveContains(t) || $0.url.localizedCaseInsensitiveContains(t) }
        if !t.contains(" "), t.contains(".") {
            r.append(SiteLink(name: t, url: t.hasPrefix("http") ? t : "https://" + t, symbol: "globe"))
        }
        let enc = t.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? t
        r.append(SiteLink(name: "„\(t)“ im Web suchen", url: "https://www.google.com/search?q=" + enc, symbol: "magnifyingglass"))
        return r
    }
}

struct LinksView: View {
    @State private var q = ""
    var body: some View {
        VStack(spacing: 10) {
            SearchField(text: $q) { if let f = Site.results(q).first { Site.open(f.url) } }
            Section2 {
                let items = Site.results(q)
                ForEach(Array(items.enumerated()), id: \.element.id) { i, l in
                    Button { Site.open(l.url) } label: {
                        Row(last: i == items.count - 1) {
                            Image(systemName: l.symbol).frame(width: 20).foregroundStyle(Color.accentColor)
                            Text(l.name).lineLimit(1)
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Text("Suche überall: ⌃⌥S").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct SearchField: View {
    @Binding var text: String
    var prompt = "Seite suchen oder im Web suchen"
    var onSubmit: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).onSubmit(onSubmit)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

/// Globale Tastenkombination ⌃⌥S öffnet eine Suchleiste in der Bildschirmmitte.
final class Hotkey {
    static let shared = Hotkey()
    private var ref: EventHotKeyRef?
    private var micRef: EventHotKeyRef?
    private var panel: NSPanel?

    func register() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let which = hk.id
            DispatchQueue.main.async { if which == 2 { AudioModel.shared.toggleMicWithHUD() } else { Hotkey.shared.toggle() } }
            return noErr
        }, 1, &spec, nil, nil)
        if AppConfig.has(.links) {
            RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey), EventHotKeyID(signature: OSType(0x6B303835), id: 1), GetApplicationEventTarget(), 0, &ref)
        }
        if AppConfig.has(.audio) {
            RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey), EventHotKeyID(signature: OSType(0x6B303835), id: 2), GetApplicationEventTarget(), 0, &micRef)
        }
    }

    func toggle() {
        if let p = panel, p.isVisible { p.orderOut(nil); return }
        let p = panel ?? makePanel()
        panel = p
        p.contentView = NSHostingView(rootView: SpotlightView { p.orderOut(nil) })
        if let s = NSScreen.main?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: s.midX - p.frame.width / 2, y: s.maxY - s.height * 0.28 - p.frame.height))
        }
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    private func makePanel() -> NSPanel {
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.level = .floating; p.hasShadow = true
        p.hidesOnDeactivate = true
        return p
    }
}

final class KeyPanel: NSPanel { override var canBecomeKey: Bool { true } }

struct SpotlightView: View {
    var close: () -> Void
    @State private var q = ""
    @State private var sel = 0
    @FocusState private var focus: Bool
    var body: some View {
        let items = Site.results(q)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary)
                TextField("Suchen", text: $q).textFieldStyle(.plain).font(.title2).focused($focus)
                    .onSubmit { if items.indices.contains(sel) { Site.open(items[sel].url); close() } }
                    .onChange(of: q) { _, _ in sel = 0 }
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, l in
                        HStack(spacing: 10) {
                            Image(systemName: l.symbol).frame(width: 22).foregroundStyle(i == sel ? .white : .accentColor)
                            Text(l.name).lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .foregroundStyle(i == sel ? .white : .primary)
                        .background(i == sel ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture { Site.open(l.url); close() }
                    }
                }.padding(8)
            }
        }
        .frame(width: 560, height: 380)
        .modifier(PanelBackground(radius: 22))
        .onAppear { focus = true }
        .onExitCommand { close() }
        .onKeyPress(.downArrow) { sel = min(sel + 1, items.count - 1); return .handled }
        .onKeyPress(.upArrow) { sel = max(sel - 1, 0); return .handled }
    }
}

struct PanelBackground: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            content.background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}
