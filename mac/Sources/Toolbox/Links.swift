import SwiftUI
import AppKit
import Carbon.HIToolbox

struct SiteLink: Identifiable { let id = UUID(); let name: String; let url: String; let symbol: String }

/// Links kommen von den Kacheln der Startseite – neue Kachel auf der Website = neuer Link, in derselben Reihenfolge.
final class SiteStore: ObservableObject {
    static let shared = SiteStore()
    @Published var links: [SiteLink] = []
    private var last = Date.distantPast

    init() {
        let saved = UserDefaults.standard.array(forKey: "siteLinks") as? [[String]] ?? []
        links = saved.filter { $0.count == 2 }.map { SiteLink(name: $0[0], url: $0[1], symbol: "globe") }
        if links.isEmpty { links = [SiteLink(name: "Aufgaben", url: Site.home + "aufgaben/", symbol: "checklist"), SiteLink(name: "Apps", url: Site.home + "apps/", symbol: "square.grid.2x2")] }
        refresh(force: true)
    }

    func refresh(force: Bool = false) {
        guard force || Date().timeIntervalSince(last) > 1200, let u = URL(string: Site.home + "?t=\(Int(Date().timeIntervalSince1970))") else { return }
        last = Date()
        URLSession.shared.dataTask(with: u) { data, _, _ in
            guard let data, let html = String(data: data, encoding: .utf8) else { return }
            let found = Self.parse(html)
            guard !found.isEmpty else { return }
            DispatchQueue.main.async {
                if found.map(\.url) != self.links.map(\.url) || found.map(\.name) != self.links.map(\.name) {
                    self.links = found
                    UserDefaults.standard.set(found.map { [$0.name, $0.url] }, forKey: "siteLinks")
                }
            }
        }.resume()
    }

    static func parse(_ html: String) -> [SiteLink] {
        let ns = html as NSString
        guard let tile = try? NSRegularExpression(pattern: #"<a\s+class="tile\b[^"]*"[^>]*\bhref="([^"]+)"[^>]*>(.*?)</a>"#, options: [.dotMatchesLineSeparators, .caseInsensitive]),
              let h2 = try? NSRegularExpression(pattern: #"<h2[^>]*>(.*?)</h2>"#, options: [.dotMatchesLineSeparators, .caseInsensitive]) else { return [] }
        var res: [SiteLink] = []
        for m in tile.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let url = ns.substring(with: m.range(at: 1)), body = ns.substring(with: m.range(at: 2)) as NSString
            guard url.hasPrefix("http"), let h = h2.firstMatch(in: body as String, range: NSRange(location: 0, length: body.length)) else { continue }
            var name = body.substring(with: h.range(at: 1))
            name = name.replacingOccurrences(of: #"<small[^>]*>.*?</small>"#, with: "", options: .regularExpression)
            name = name.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !res.contains(where: { $0.url == url }) { res.append(SiteLink(name: name, url: url, symbol: "globe")) }
        }
        return res
    }
}

/// Icon der Seite (dasselbe, das das iPad für die Web-App nimmt), sonst ein Symbol.
struct SiteIcon: View {
    let link: SiteLink
    var size: CGFloat = 18
    var body: some View {
        if link.symbol == "globe", let u = URL(string: (link.url.hasSuffix("/") ? link.url : link.url + "/") + "apple-touch-icon.png") {
            AsyncImage(url: u) { img in img.resizable().scaledToFit() } placeholder: { Image(systemName: "globe").foregroundStyle(Color.accentColor) }
                .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        } else {
            Image(systemName: link.symbol).frame(width: size).foregroundStyle(Color.accentColor)
        }
    }
}

enum Site {
    static let home = "https://kilian0805.github.io/"
    static var links: [SiteLink] { [SiteLink(name: "Startseite", url: home, symbol: "house")] + SiteStore.shared.links }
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
    @ObservedObject private var store = SiteStore.shared
    var body: some View {
        VStack(spacing: 10) {
            SearchField(text: $q) { if let f = Site.results(q).first { Site.open(f.url) } }
            Section2 {
                let items = Site.results(q)
                ForEach(Array(items.enumerated()), id: \.element.id) { i, l in
                    Button { Site.open(l.url) } label: {
                        Row(last: i == items.count - 1) {
                            SiteIcon(link: l, size: 20)
                            Text(l.name).lineLimit(1)
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Text("Suche überall: ⌃⌥S").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { store.refresh() }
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
