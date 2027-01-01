import SwiftUI
import AppKit
import Carbon.HIToolbox
import ApplicationServices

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

/// Icon der Seite im gewählten Stil (Original = das Web-App-Icon der Seite), sonst ein Symbol.
struct SiteIcon: View {
    let link: SiteLink
    var size: CGFloat = 18
    @ObservedObject private var ic = SiteIcons.shared
    var body: some View {
        let _ = ic.version
        if link.symbol == "globe", let img = ic.image(link.url) {
            Image(nsImage: img).resizable().scaledToFit()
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

/// Ein Eintrag in der Suchleiste: Seite oder Befehl (Audio wechseln, Aufgabe anlegen …).
struct PaletteItem: Identifiable {
    let id = UUID(); let name: String; let symbol: String; var hint = ""; var link: SiteLink? = nil
    /// fester Schlüssel für die Knöpfe oben (Name kann sich ändern)
    var key = ""
    /// statt sofort auszuführen: Suchfeld wird zur Eingabe (z. B. neue Aufgabe)
    var ask: String? = nil
    let run: () -> Void
    var pinKey: String { key.isEmpty ? name : key }
}

enum Palette {
    static func commands(_ q: String) -> [(item: PaletteItem, words: String, always: Bool)] {
        var c: [(PaletteItem, String, Bool)] = []
        if AppConfig.has(.audio) {
            let a = AudioModel.shared
            for d in a.devices {
                if d.hasOutput, a.defaultOut != d.uid { c.append((PaletteItem(name: a.name(d.uid, d.name), symbol: "speaker.wave.2", hint: "Ton hierauf") { a.setDefault(d.uid, output: true) }, "audio ton lautsprecher kopfhörer wechseln", false)) }
                if d.hasInput, a.defaultIn != d.uid { c.append((PaletteItem(name: a.name(d.uid, d.name), symbol: "mic", hint: "Mikro hierauf") { a.setDefault(d.uid, output: false) }, "audio mikro mikrofon wechseln", false)) }
            }
            c.append((PaletteItem(name: a.micMuted ? "Mikro einschalten" : "Mikro stumm", symbol: "mic.slash", key: "mic") { a.toggleMicWithHUD() }, "mute mikrofon stumm", false))
        }
        if AppConfig.has(.tasks) {
            c.append((PaletteItem(name: "Aufgabe hinzufügen", symbol: "plus.circle", key: "add-task", ask: "Aufgabe, z. B. Mathe S. 24 morgen") {}, "neu aufgabe todo hausaufgabe", false))
            let t = q.trimmingCharacters(in: .whitespaces)
            if t.count > 1 {
                let r = QuickParse.parse(t, cats: TasksModel.shared.cats)
                let when = r.due.map { " · " + $0.formatted(.dateTime.weekday(.abbreviated).day().month()) } ?? ""
                c.append((PaletteItem(name: "Aufgabe: " + (r.cat.isEmpty ? "" : r.cat + " · ") + r.text + when, symbol: "plus.circle", hint: "Anlegen") { TasksModel.shared.quickAdd(t) }, "*", true))
            }
        }
        if AppConfig.has(.sync) { c.append((PaletteItem(name: "Jetzt synchronisieren", symbol: "arrow.triangle.2.circlepath") { SyncModel.shared.runAll() }, "sync icloud onedrive", false)) }
        if AppConfig.has(.lag) {
            c.append((PaletteItem(name: "Lag-Verlauf", symbol: "waveform.path.ecg") { LagWindows.history() }, "lag ping internet protokoll verlauf", false))
            c.append((PaletteItem(name: "Vorher-Nachher", symbol: "arrow.left.arrow.right") { LagWindows.show("changes", "Vorher-Nachher", resizable: true, ChangesView()) }, "vorher nachher geändert änderung vergleich", false))
            c.append((PaletteItem(name: "Familien-Netz", symbol: "person.3") { FamilyWindow.open() }, "familie bruder andere geräte vergleich netz code", false))
            if Family.shared.visible { c.append((PaletteItem(name: "FRITZ!Box", symbol: "router") { FritzWindow.open() }, "fritzbox router dsl leitung wlan mesh", false)) }
            c.append((PaletteItem(name: "Räume verwalten", symbol: "house") { LagWindows.rooms() }, "lag räume orte wlan zimmer", false))
            c.append((PaletteItem(name: "Speedtest", symbol: "speedometer") { LagWindows.speed() }, "lag internet geschwindigkeit speed test", false))
            c.append((PaletteItem(name: "WLAN-Details", symbol: "wifi") { LagWindows.wifi() }, "wlan wifi band 2,4 5 ghz kanal", false))
            c.append((PaletteItem(name: "Geräte-Einfluss", symbol: "cable.connector") { LagWindows.wifi(2) }, "usb bluetooth dongle empfänger störung lag", false))
            c.append((PaletteItem(name: "Lag-Bericht teilen", symbol: "square.and.arrow.up") { LagReport.share(nil) }, "bericht teilen senden lag", false))
        }
        if AppConfig.has(.desktop) { c.append((PaletteItem(name: "Widgets aus/ein", symbol: "rectangle.on.rectangle") { DesktopModel.shared.toggleAll() }, "desktop widgets ausblenden", false)) }
        c.append((PaletteItem(name: "Putzmodus starten", symbol: "lock.fill") { CleanMode.shared.start() }, "putzen sperren tastatur trackpad reinigen", false))
        c.append((PaletteItem(name: "Einstellungen", symbol: "house") { ZentraleWindow.open() }, "einstellungen optionen großes fenster", false))
        return c
    }

    static let defaultPins = ["add-task", "Speedtest", "WLAN-Details", "Lag-Verlauf"]
    static var pins: [String] {
        get { let p = UserDefaults.standard.stringArray(forKey: "palettePins") ?? []; return p.count == 4 ? p : defaultPins }
        set { UserDefaults.standard.set(newValue, forKey: "palettePins") }
    }
    /// alle Befehle ohne die, die eine Eingabe brauchen (z. B. „Aufgabe: …“)
    static func all() -> [PaletteItem] { commands("").filter { !$0.always }.map { $0.item } }

    static func items(_ q: String) -> [PaletteItem] {
        let t = q.trimmingCharacters(in: .whitespaces).lowercased()
        let links = Site.results(q).map { l in PaletteItem(name: l.name, symbol: l.symbol, link: l) { Site.open(l.url) } }
        guard !t.isEmpty else { return links }
        let cmds = commands(q)
        let hits = cmds.filter { !$0.always && ($0.item.name.lowercased().contains(t) || $0.words.contains(t)) }.prefix(6).map { $0.item }
        let adds = cmds.filter { $0.always }.map { $0.item }
        // Seiten, dann „Aufgabe anlegen“, dann Websuche (die steht bei Site.results ganz hinten)
        let pages = links.filter { $0.link?.symbol != "magnifyingglass" }, web = links.filter { $0.link?.symbol == "magnifyingglass" }
        return Array(hits) + pages + adds + web
    }
}

/// Zweimal kurz ⌃ drücken öffnet die Suchleiste (braucht die Bedienungshilfen-Freigabe wie der Putzmodus).
final class DoubleControl {
    static let shared = DoubleControl()
    private var down = false, dirty = false
    private var lastUp = Date.distantPast
    private var monitors: [Any] = []
    func start() {
        guard monitors.isEmpty else { return }
        let h: (NSEvent) -> Void = { [weak self] e in self?.handle(e) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: h) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { h($0); return $0 }) { monitors.append(l) }
    }
    /// 0 aus, 1 ⌃, 2 ⌥, 3 ⇧
    static var key: Int {
        get { UserDefaults.standard.object(forKey: "searchTap") as? Int ?? 1 }
        set { UserDefaults.standard.set(newValue, forKey: "searchTap") }
    }
    private func handle(_ e: NSEvent) {
        if e.type == .keyDown { dirty = true; lastUp = .distantPast; return }
        let k = Self.key
        guard k != 0 else { return }
        let flag: NSEvent.ModifierFlags = k == 2 ? .option : k == 3 ? .shift : .control
        let ctrl = e.modifierFlags.intersection(.deviceIndependentFlagsMask) == flag
        let none = e.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty
        if ctrl && !down {
            down = true
            if !dirty && Date().timeIntervalSince(lastUp) < 0.4 { lastUp = .distantPast; DispatchQueue.main.async { Hotkey.shared.toggle() } }
            dirty = false
        } else if none && down {
            down = false; lastUp = dirty ? .distantPast : Date(); dirty = false
        } else if !ctrl && !none { dirty = true }
    }
}

struct LinksView: View {
    @State private var q = ""
    @State private var tap = DoubleControl.key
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
            Picker("Suche öffnen mit", selection: $tap) {
                Text("⌃ 2×").tag(1); Text("⌥ 2×").tag(2); Text("⇧ 2×").tag(3); Text("nur " + MacCombo.search.text).tag(0)
            }
            .pickerStyle(.segmented).controlSize(.small)
            .onChange(of: tap) { _, v in DoubleControl.key = v; if v != 0 { if CleanMode.shared.trusted { DoubleControl.shared.start() } } }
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

/// Globale Tastenkombination (Standard ⌃⌥S, änderbar) öffnet eine Suchleiste in der Bildschirmmitte.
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
        reregister()
        if AppConfig.has(.links), AXIsProcessTrusted() { DoubleControl.shared.start() }
    }

    /// Kürzel aus den Einstellungen (neu) anmelden, z. B. nach „Neu aufnehmen“.
    func reregister() {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
        if let r = micRef { UnregisterEventHotKey(r); micRef = nil }
        if AppConfig.has(.links), MacCombo.search.isSet {
            RegisterEventHotKey(MacCombo.search.keyCode, MacCombo.search.mods, EventHotKeyID(signature: OSType(0x6B303835), id: 1), GetApplicationEventTarget(), 0, &ref)
        }
        if AppConfig.has(.audio), MacCombo.mic.isSet {
            RegisterEventHotKey(MacCombo.mic.keyCode, MacCombo.mic.mods, EventHotKeyID(signature: OSType(0x6B303835), id: 2), GetApplicationEventTarget(), 0, &micRef)
        }
    }

    /// Kurz ausprobieren, ob das Kürzel frei ist.
    static func isFree(_ c: MacCombo) -> Bool {
        var r: EventHotKeyRef?
        let st = RegisterEventHotKey(c.keyCode, c.mods, EventHotKeyID(signature: OSType(0x6B303835), id: 99), GetApplicationEventTarget(), 0, &r)
        if let r { UnregisterEventHotKey(r) }
        return st == noErr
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
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 440), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
    @State private var mode = 0          // 0 normal, 1 alle Befehle, 2 Eingabe für einen Befehl
    @State private var askPrompt = ""
    @State private var pins = Palette.pins
    @FocusState private var focus: Bool

    var prompt: String { mode == 2 ? askPrompt : mode == 1 ? "Befehl suchen" : "Suchen, Befehl oder Aufgabe" }

    var items: [PaletteItem] {
        let t = q.trimmingCharacters(in: .whitespaces).lowercased()
        switch mode {
        case 2: return t.isEmpty ? [] : Palette.commands(q).filter { $0.always }.map { $0.item }
        case 1: return Palette.commands("").filter { !$0.always && (t.isEmpty || $0.item.name.lowercased().contains(t) || $0.words.contains(t)) }.map { $0.item }
        default:
            if t.isEmpty { return [PaletteItem(name: "Alle Befehle", symbol: "list.bullet", hint: "\(Palette.all().count)", key: "all") {}] + Palette.items(q) }
            return Palette.items(q)
        }
    }

    func perform(_ it: PaletteItem) {
        if it.key == "all" { mode = 1; q = ""; sel = 0; return }
        if let a = it.ask { askPrompt = a; mode = 2; q = ""; sel = 0; return }
        close(); it.run()
    }

    func back() { mode = 0; q = ""; sel = 0 }

    func setPin(_ slot: Int, _ key: String) { var p = pins; p[slot] = key; pins = p; Palette.pins = p }

    var body: some View {
        let list = items
        let all = Palette.all()
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if mode != 0 {
                    Button { back() } label: { Image(systemName: "chevron.left").font(.title3) }.buttonStyle(.plain).foregroundStyle(.secondary)
                } else {
                    Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary)
                }
                TextField(prompt, text: $q).textFieldStyle(.plain).font(.title2).focused($focus)
                    .onSubmit { if list.indices.contains(sel) { perform(list[sel]) } }
                    .onChange(of: q) { _, _ in sel = 0 }
            }
            .padding(16)
            Divider()
            if mode == 0 && q.isEmpty && !all.isEmpty {
                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { slot in
                        let it = all.first { $0.pinKey == pins[slot] }
                        Button { if let it = it { perform(it) } } label: {
                            VStack(spacing: 6) {
                                Image(systemName: it?.symbol ?? "plus").font(.title2).foregroundStyle(it == nil ? Color.secondary : Color.accentColor)
                                Text(it?.name ?? "Belegen").font(.caption).lineLimit(2).multilineTextAlignment(.center).foregroundStyle(it == nil ? .secondary : .primary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 66)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            ForEach(all) { c in Button(c.name) { setPin(slot, c.pinKey) } }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.top, 10)
            }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, l in
                        HStack(spacing: 10) {
                            if let link = l.link, link.symbol == "globe" { SiteIcon(link: link, size: 22) }
                            else { Image(systemName: l.symbol).frame(width: 22).foregroundStyle(i == sel ? .white : .accentColor) }
                            Text(l.name).lineLimit(1)
                            Spacer()
                            if !l.hint.isEmpty { Text(l.hint).font(.caption).foregroundStyle(i == sel ? .white.opacity(0.8) : .secondary) }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .foregroundStyle(i == sel ? .white : .primary)
                        .background(i == sel ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture { perform(l) }
                        .contextMenu {
                            if l.link == nil && l.key != "all" && !l.name.hasPrefix("Aufgabe: ") {
                                ForEach(0..<4, id: \.self) { slot in Button("Als Knopf \(slot + 1)") { setPin(slot, l.pinKey) } }
                            }
                        }
                    }
                }.padding(8)
            }
        }
        .frame(width: 560, height: 440)
        .modifier(PanelBackground(radius: 22))
        .onAppear { focus = true }
        .onExitCommand { if mode != 0 { back() } else { close() } }
        .onKeyPress(.downArrow) { sel = min(sel + 1, max(0, items.count - 1)); return .handled }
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
