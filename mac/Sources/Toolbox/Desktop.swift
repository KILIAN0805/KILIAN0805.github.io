import SwiftUI
import AppKit
import IOKit.ps

struct WidgetDef: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var type = "clock"
    var x: Double = 120, y: Double = 600
    var size = 1            // 0 klein, 1 mittel, 2 groß
    var style = 0           // 0 Glas dunkel, 1 Glas hell, 2 Hell, 3 Farbe, 4 Umriss, 5 Nur Text
    var text = ""
    var text2 = ""          // Countdown-Datum, Zeitzone, Foto-Pfad
    var w: Double = 0, h: Double = 0   // frei gezogene Größe
    var color = "#0A84FF"
    var font = 0            // 0 Standard, 1 Leicht, 2 Rund, 3 Mono
    var corner = 1          // 0 eckig, 1 normal, 2 rund
    var v = 2

    init() {}
    enum CodingKeys: String, CodingKey { case id, type, x, y, size, style, text, text2, w, h, color, font, corner, v }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "clock"
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 120; y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 600
        size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 1
        style = try c.decodeIfPresent(Int.self, forKey: .style) ?? 0
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        text2 = try c.decodeIfPresent(String.self, forKey: .text2) ?? ""
        w = try c.decodeIfPresent(Double.self, forKey: .w) ?? 0; h = try c.decodeIfPresent(Double.self, forKey: .h) ?? 0
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? "#0A84FF"
        font = try c.decodeIfPresent(Int.self, forKey: .font) ?? 0
        corner = try c.decodeIfPresent(Int.self, forKey: .corner) ?? 1
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 1
        if v < 2 { if style == 1 { style = 2 } else if style == 2 { style = 5 }; v = 2 }   // alte Stil-Nummern
    }
}

enum WidgetTypes {
    static let all: [(id: String, symbol: String, name: String)] = [
        ("clock", "clock", "Uhr"), ("analog", "clock.circle", "Analoguhr"), ("date", "calendar.day.timeline.left", "Datum"), ("weather", "cloud.sun", "Wetter"),
        ("month", "calendar", "Kalender"), ("countdown", "hourglass", "Countdown"), ("worldclock", "globe", "Weltzeit"), ("battery", "battery.75percent", "Akku"),
        ("system", "cpu", "System"), ("note", "note.text", "Notiz"), ("photo", "photo", "Foto"), ("toolbox", "square.grid.2x2", "Toolbox"),
        ("audio", "speaker.wave.2", "Audio"), ("headphones", "airpodspro", "Kopfhörer (smart)"), ("sync", "arrow.triangle.2.circlepath", "Sync"),
        ("tasks", "checklist", "Aufgaben"), ("lag", "waveform.path.ecg", "Lag"), ("links", "link", "Links"),
    ]
    /// Toolbox- und Sync-Widget nur in der Toolbox (Sync darf nicht doppelt laufen)
    static var available: [(id: String, symbol: String, name: String)] { all.filter { !["toolbox", "sync"].contains($0.id) || AppConfig.modules.count > 1 } }
    static func name(_ id: String) -> String { all.first { $0.id == id }?.name ?? id }
    static let styles = ["Glas dunkel", "Glas hell", "Hell", "Farbe", "Umriss", "Nur Text"]
    static let colors: [(String, String)] = [("Blau", "#0A84FF"), ("Lila", "#BF5AF2"), ("Pink", "#FF375F"), ("Rot", "#FF453A"), ("Orange", "#FF9F0A"), ("Gelb", "#FFD60A"), ("Grün", "#30D158"), ("Türkis", "#64D2FF"), ("Grau", "#8E8E93")]
    static let fonts = ["Standard", "Leicht", "Rund", "Mono"]
    static let corners = ["Eckig", "Normal", "Rund"]
    static let zones: [(String, String)] = [("New York", "America/New_York"), ("Los Angeles", "America/Los_Angeles"), ("London", "Europe/London"), ("Dubai", "Asia/Dubai"), ("Tokio", "Asia/Tokyo"), ("Sydney", "Australia/Sydney"), ("Peking", "Asia/Shanghai")]
    static func base(_ type: String) -> NSSize {
        switch type {
        case "month": return NSSize(width: 210, height: 200)
        case "analog", "date": return NSSize(width: 150, height: 150)
        case "photo": return NSSize(width: 240, height: 170)
        case "toolbox": return NSSize(width: 280, height: 210)
        case "sync", "tasks": return NSSize(width: 260, height: 170)
        case "links": return NSSize(width: 260, height: 140)
        case "note": return NSSize(width: 230, height: 156)
        default: return NSSize(width: 230, height: 126)
        }
    }
}
struct DockItem: Codable, Hashable { var name: String; var path: String }

struct DeskConfig: Codable, Equatable {
    var widgets: [WidgetDef] = [WidgetDef()]
    var wallMode = 0        // 0 nicht ändern, 1 Bild, 2 Verlauf, 3 Tageszeit
    var wallImage = ""
    var color1 = "#1D2B64", color2 = "#F8CDDA"
    var angle = 135
    var timeImages = ["", "", "", ""]
    var dockOn = false
    var dockPos = 0
    var dock: [DockItem] = []
    var city = "Maisach"
    var lat = 48.2167, lon = 11.2667
    var imageKeys: [String: String] = [:]   // Bildpfad → Ablage im Konto

    init() {}
    enum CodingKeys: String, CodingKey { case widgets, wallMode, wallImage, color1, color2, angle, timeImages, dockOn, dockPos, dock, city, lat, lon, imageKeys }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        widgets = try c.decodeIfPresent([WidgetDef].self, forKey: .widgets) ?? []
        wallMode = try c.decodeIfPresent(Int.self, forKey: .wallMode) ?? 0
        wallImage = try c.decodeIfPresent(String.self, forKey: .wallImage) ?? ""
        color1 = try c.decodeIfPresent(String.self, forKey: .color1) ?? "#1D2B64"; color2 = try c.decodeIfPresent(String.self, forKey: .color2) ?? "#F8CDDA"
        angle = try c.decodeIfPresent(Int.self, forKey: .angle) ?? 135
        timeImages = try c.decodeIfPresent([String].self, forKey: .timeImages) ?? ["", "", "", ""]
        dockOn = try c.decodeIfPresent(Bool.self, forKey: .dockOn) ?? false; dockPos = try c.decodeIfPresent(Int.self, forKey: .dockPos) ?? 0
        dock = try c.decodeIfPresent([DockItem].self, forKey: .dock) ?? []
        city = try c.decodeIfPresent(String.self, forKey: .city) ?? "Maisach"
        lat = try c.decodeIfPresent(Double.self, forKey: .lat) ?? 48.2167; lon = try c.decodeIfPresent(Double.self, forKey: .lon) ?? 11.2667
        imageKeys = try c.decodeIfPresent([String: String].self, forKey: .imageKeys) ?? [:]
    }
}

enum Hex {
    static func color(_ h: String) -> NSColor {
        let s = h.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count >= 6, let v = UInt32(s.prefix(6), radix: 16) else { return .systemBlue }
        return NSColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    static func string(_ c: NSColor) -> String {
        let x = c.usingColorSpace(.sRGB) ?? c
        return String(format: "#%02X%02X%02X", Int(x.redComponent * 255), Int(x.greenComponent * 255), Int(x.blueComponent * 255))
    }
}

final class DesktopModel: ObservableObject {
    static let shared = DesktopModel()
    @Published var cfg = DeskConfig() { didSet { save() } }
    @Published var looks: [String: String] = [:]
    @Published var temp: Double?
    @Published var tmax: Double?
    @Published var tmin: Double?
    @Published var code = -1
    @Published var now = Date()
    private var panels: [String: NSPanel] = [:]
    // Knopf "alles weg" (extra gespeichert, damit alte Einstellungen lesbar bleiben)
    @Published var allHidden = UserDefaults.standard.bool(forKey: "deskAllHidden")
    @Published var buttonOn = UserDefaults.standard.object(forKey: "deskButton") as? Bool ?? true { didSet { UserDefaults.standard.set(buttonOn, forKey: "deskButton"); HideButton.shared.apply() } }
    @Published var hideIcons = UserDefaults.standard.bool(forKey: "deskHideIcons") {
        didSet { UserDefaults.standard.set(hideIcons, forKey: "deskHideIcons"); if allHidden { Self.finderIcons(!hideIcons) } }
    }

    func toggleAll() { setAllHidden(!allHidden) }
    func setAllHidden(_ h: Bool) {
        allHidden = h; UserDefaults.standard.set(h, forKey: "deskAllHidden")
        for w in cfg.widgets where w.type != "headphones" { if let p = panels[w.id] { if h { p.orderOut(nil) } else { p.orderFront(nil) } } }
        smartTick()
        applyDock()
        if hideIcons { Self.finderIcons(!h) }
        // Aufgaben-Widget auf dem Schreibtisch mit aus-/einblenden
        if AppConfig.has(.tasks) { DesktopWidget.shared.show(!h && TasksModel.shared.widget) }
        HideButton.shared.apply()
    }

    /// Schreibtisch-Symbole des Finders ein/aus (Finder startet dafür kurz neu).
    static func finderIcons(_ show: Bool) {
        let cur = (UserDefaults(suiteName: "com.apple.finder")?.object(forKey: "CreateDesktop") as? Bool) ?? true
        if cur == show { return }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "defaults write com.apple.finder CreateDesktop -bool \(show ? "true" : "false"); killall Finder"]
        try? p.run()
    }
    private var dockPanel: NSPanel?
    private var timer: Timer?
    private var lastSlot = -1
    static let presets: [(String, String, String)] = [("Sonnenuntergang", "#FF7E5F", "#7B2FF7"), ("Ozean", "#2193B0", "#6DD5ED"), ("Nacht", "#0F2027", "#2C5364"), ("Pfirsich", "#FFDDE1", "#EE9CA7"), ("Wald", "#134E5E", "#71B280"), ("Tahoe", "#1D2B64", "#F8CDDA")]

    static let currentLook = "Aktuell (Mac)"
    private var fresh = false, applied = false, startSnap = "", pushedSnap: String?

    /// Nur Looks vom Mac (Windows-Looks haben ein anderes Format)
    var ownLooks: [String] { looks.filter { $0.value.contains("\"widgets\"") }.keys.sorted { ($0 == Self.currentLook ? 0 : 1, $0) < ($1 == Self.currentLook ? 0 : 1, $1) } }

    /// Neuer Mac: sobald angemeldet, das zuletzt benutzte Design übernehmen; danach regelmäßig ins Konto legen.
    @MainActor func cloudDesign() async {
        for _ in 0..<60 where !TasksModel.shared.signedIn { try? await Task.sleep(nanoseconds: 30_000_000_000) }
        guard TasksModel.shared.signedIn else { return }
        await pullLooks()
        if fresh && !applied && snapshot() == startSnap, let s = looks[Self.currentLook] { applied = true; apply(look: s) }
        pushedSnap = looks[Self.currentLook]
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in Task { @MainActor in await DesktopModel.shared.pushCurrent() } }
    }

    @MainActor func pushCurrent() async {
        guard TasksModel.shared.signedIn else { return }
        var c = cfg; await ImageSync.prepare(&c); if c != cfg { cfg = c }
        let s = snapshot()
        guard s != pushedSnap else { return }
        await pullLooks()
        looks[Self.currentLook] = s; UserDefaults.standard.set(looks, forKey: "deskLooks")
        await pushLooks(); pushedSnap = s
        await ImageSync.cleanup(Array(looks.values) + [s])
    }

    func start() {
        fresh = UserDefaults.standard.data(forKey: "deskCfg") == nil
        if let d = UserDefaults.standard.data(forKey: "deskCfg"), let c = try? JSONDecoder().decode(DeskConfig.self, from: d) { cfg = c }
        looks = UserDefaults.standard.dictionary(forKey: "deskLooks") as? [String: String] ?? [:]
        showAll()
        HideButton.shared.apply()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        Task { await weather() }
        startSnap = snapshot()
        Task { @MainActor in await cloudDesign() }
    }

    private func save() { if let d = try? JSONEncoder().encode(cfg) { UserDefaults.standard.set(d, forKey: "deskCfg") } }

    private func tick() {
        now = Date()
        let sec = Calendar.current.component(.second, from: now)
        if Calendar.current.component(.minute, from: now) % 20 == 0 && sec == 0 { Task { await weather() } }
        if sec % 3 == 0 && cfg.widgets.contains(where: { $0.type == "system" }) { SysStats.shared.update() }
        if sec % 5 == 0 { smartTick() }
        if cfg.wallMode == 3 { let s = Self.slot(now); if s != lastSlot { lastSlot = s; applyWallpaper() } }
    }

    // ---------- Widgets
    func showAll() {
        for (_, p) in panels { p.orderOut(nil) }
        panels = [:]
        for w in cfg.widgets { show(w) }
        if allHidden { for (_, p) in panels { p.orderOut(nil) } }
        applyDock()
    }

    func size(_ w: WidgetDef) -> NSSize {
        if w.w > 0 && w.h > 0 { return NSSize(width: w.w, height: w.h) }
        let b = WidgetTypes.base(w.type), f = [0.75, 1.0, 1.3][max(0, min(2, w.size))]
        return NSSize(width: b.width * f, height: b.height * f)
    }

    /// Größe per Griff geändert (oben links bleibt stehen)
    func resized(_ id: String, _ p: NSPanel) {
        guard let i = cfg.widgets.firstIndex(where: { $0.id == id }) else { return }
        cfg.widgets[i].w = p.frame.width; cfg.widgets[i].h = p.frame.height
        cfg.widgets[i].x = p.frame.origin.x; cfg.widgets[i].y = p.frame.origin.y
    }
    func setSize(_ id: String, _ s: Int) {
        guard let i = cfg.widgets.firstIndex(where: { $0.id == id }), let p = panels[id] else { return }
        cfg.widgets[i].size = s; cfg.widgets[i].w = 0; cfg.widgets[i].h = 0
        let n = size(cfg.widgets[i]), top = p.frame.maxY
        p.setFrame(NSRect(x: p.frame.minX, y: top - n.height, width: n.width, height: n.height), display: true)
    }
    func copyLookToAll(_ src: WidgetDef) {
        for i in cfg.widgets.indices { cfg.widgets[i].style = src.style; cfg.widgets[i].color = src.color; cfg.widgets[i].font = src.font; cfg.widgets[i].corner = src.corner }
    }

    private var extraStarted: Set<String> = []
    /// App-Widgets brauchen ihre Daten, auch wenn diese App den Teil sonst nicht hat (einzelne Desktop-App)
    func ensureData(_ type: String) {
        switch type {
        case "audio", "headphones": if !AppConfig.has(.audio) && extraStarted.insert("audio").inserted { AudioModel.shared.start() }
        case "lag": if !AppConfig.has(.lag) && extraStarted.insert("lag").inserted { LagModel.shared.start() }
        case "tasks": if !AppConfig.has(.tasks) && extraStarted.insert("tasks").inserted { TasksModel.shared.start() }
        default: break
        }
    }

    /// Kopfhörer-Widget nur zeigen, wenn Kopfhörer das Ausgabegerät sind
    func smartTick() {
        for w in cfg.widgets where w.type == "headphones" {
            guard let p = panels[w.id] else { continue }
            let show = !allHidden && (w.text2 == "immer" || ToolboxRows.headset() != nil)
            if show && !p.isVisible { p.orderFront(nil) } else if !show && p.isVisible { p.orderOut(nil) }
        }
    }

    func show(_ w: WidgetDef) {
        ensureData(w.type)
        let sz = size(w)
        let p = NSPanel(contentRect: NSRect(x: w.x, y: w.y, width: sz.width, height: sz.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = w.style != 5
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        p.isMovableByWindowBackground = true
        p.contentView = NSHostingView(rootView: DeskWidgetView(id: w.id))
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: p, queue: .main) { [weak self] _ in
            guard let self, let i = self.cfg.widgets.firstIndex(where: { $0.id == w.id }) else { return }
            self.cfg.widgets[i].x = p.frame.origin.x; self.cfg.widgets[i].y = p.frame.origin.y
        }
        panels[w.id] = p
        if w.type == "headphones" { smartTick() } else if !allHidden { p.orderFront(nil) }
    }

    func add(_ type: String) {
        let f = NSScreen.main?.visibleFrame ?? .zero
        var w = WidgetDef(); w.type = type
        w.x = f.minX + 80 + Double(cfg.widgets.count * 24); w.y = f.maxY - 220 - Double(cfg.widgets.count * 24)
        if allHidden { setAllHidden(false) }
        cfg.widgets.append(w); show(w)
        if type == "weather" { Task { await weather() } }
    }

    func remove(_ id: String) { panels[id]?.orderOut(nil); panels[id] = nil; cfg.widgets.removeAll { $0.id == id } }
    func update(_ id: String, _ f: (inout WidgetDef) -> Void) {
        guard let i = cfg.widgets.firstIndex(where: { $0.id == id }) else { return }
        f(&cfg.widgets[i])
        panels[id]?.orderOut(nil); show(cfg.widgets[i])
    }

    // ---------- Wetter (Open-Meteo, ohne Schlüssel)
    @MainActor func weather() async {
        guard cfg.widgets.contains(where: { $0.type == "weather" }) else { return }
        let u = "https://api.open-meteo.com/v1/forecast?latitude=\(cfg.lat)&longitude=\(cfg.lon)&current=temperature_2m,weather_code&daily=temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=1"
        guard let url = URL(string: u), let (d, _) = try? await URLSession.shared.data(from: url),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        let cur = j["current"] as? [String: Any], daily = j["daily"] as? [String: Any]
        temp = (cur?["temperature_2m"] as? NSNumber)?.doubleValue
        code = (cur?["weather_code"] as? NSNumber)?.intValue ?? -1
        tmax = ((daily?["temperature_2m_max"] as? [NSNumber])?.first)?.doubleValue
        tmin = ((daily?["temperature_2m_min"] as? [NSNumber])?.first)?.doubleValue
    }

    @MainActor func find(_ city: String) async -> Bool {
        let q = city.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? city
        guard let url = URL(string: "https://geocoding-api.open-meteo.com/v1/search?count=1&language=de&name=\(q)"),
              let (d, _) = try? await URLSession.shared.data(from: url),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let r = (j["results"] as? [[String: Any]])?.first else { return false }
        cfg.city = r["name"] as? String ?? city
        cfg.lat = (r["latitude"] as? NSNumber)?.doubleValue ?? cfg.lat
        cfg.lon = (r["longitude"] as? NSNumber)?.doubleValue ?? cfg.lon
        await weather(); return true
    }

    static func weatherText(_ c: Int) -> String { c < 0 ? "–" : c == 0 ? "Klar" : c <= 2 ? "Leicht bewölkt" : c == 3 ? "Bewölkt" : c <= 48 ? "Nebel" : c <= 57 ? "Niesel" : c <= 67 ? "Regen" : c <= 77 ? "Schnee" : c <= 82 ? "Schauer" : c <= 86 ? "Schneeschauer" : "Gewitter" }
    static func weatherSymbol(_ c: Int) -> String { c == 0 ? "sun.max.fill" : c <= 2 ? "cloud.sun.fill" : c == 3 ? "cloud.fill" : c <= 48 ? "cloud.fog.fill" : c <= 67 || (80...82).contains(c) ? "cloud.rain.fill" : c <= 86 ? "cloud.snow.fill" : "cloud.bolt.rain.fill" }

    // ---------- Hintergrund
    static func slot(_ d: Date) -> Int { let h = Calendar.current.component(.hour, from: d); return (6..<11).contains(h) ? 0 : (11..<17).contains(h) ? 1 : (17..<21).contains(h) ? 2 : 3 }
    static let slotNames = ["Morgen (6–11)", "Tag (11–17)", "Abend (17–21)", "Nacht (21–6)"]

    func gradientImage() -> URL? {
        let f = NSScreen.main?.frame.size ?? NSSize(width: 2560, height: 1600)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let size = NSSize(width: f.width * scale, height: f.height * scale)
        let img = NSImage(size: size)
        img.lockFocus()
        NSGradient(starting: Hex.color(cfg.color1), ending: Hex.color(cfg.color2))?.draw(in: NSRect(origin: .zero, size: size), angle: CGFloat(-cfg.angle))
        img.unlockFocus()
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let dir = SyncModel.dir
        if let old = try? FileManager.default.contentsOfDirectory(atPath: dir.path) { for o in old where o.hasPrefix("verlauf-") { try? FileManager.default.removeItem(at: dir.appendingPathComponent(o)) } }
        let url = dir.appendingPathComponent("verlauf-\(Int(Date().timeIntervalSince1970)).png")
        try? png.write(to: url)
        return url
    }

    func applyWallpaper() {
        var url: URL?
        switch cfg.wallMode {
        case 1: url = cfg.wallImage.isEmpty ? nil : URL(fileURLWithPath: cfg.wallImage)
        case 2: url = gradientImage()
        case 3: let p = cfg.timeImages[Self.slot(Date())]; url = p.isEmpty ? nil : URL(fileURLWithPath: p)
        default: break
        }
        guard let u = url else { return }
        for s in NSScreen.screens { try? NSWorkspace.shared.setDesktopImageURL(u, for: s, options: [:]) }
    }

    func pickImage() -> String? {
        let o = NSOpenPanel(); o.allowedContentTypes = [.image]; o.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        return o.runModal() == .OK ? o.url?.path : nil
    }

    // ---------- Leiste
    func applyDock() {
        dockPanel?.orderOut(nil)
        guard cfg.dockOn, !allHidden, !cfg.dock.isEmpty, let f = NSScreen.main?.visibleFrame else { return }
        let w = Double(cfg.dock.count) * 56 + 20, h = 76.0
        let p = NSPanel(contentRect: NSRect(x: f.midX - w / 2, y: cfg.dockPos == 1 ? f.maxY - h - 8 : f.minY + 8, width: w, height: h), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.level = .floating; p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .stationary]
        p.contentView = NSHostingView(rootView: DockBar())
        p.orderFront(nil); dockPanel = p
    }

    func addDockApp() {
        let o = NSOpenPanel(); o.allowedContentTypes = [.application]; o.directoryURL = URL(fileURLWithPath: "/Applications"); o.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        guard o.runModal() == .OK else { return }
        for u in o.urls { cfg.dock.append(DockItem(name: u.deletingPathExtension().lastPathComponent, path: u.path)) }
        applyDock()
    }

    // ---------- Looks übers Konto
    func snapshot() -> String { (try? String(data: JSONEncoder().encode(cfg), encoding: .utf8) ?? "") ?? "" }
    func apply(look s: String) {
        guard let d = s.data(using: .utf8), var c = try? JSONDecoder().decode(DeskConfig.self, from: d) else { return }
        Task { @MainActor in
            await ImageSync.resolve(&c)      // Bilder von einem anderen Mac holen
            cfg = c; showAll(); applyWallpaper(); await weather()
        }
    }
    func saveLook(_ name: String) {
        let n = name.isEmpty ? "Look " + Date().formatted(date: .abbreviated, time: .shortened) : name
        Task { @MainActor in
            var c = cfg; await ImageSync.prepare(&c); if c != cfg { cfg = c }
            let snap = snapshot()
            await pullLooks(); looks[n] = snap; UserDefaults.standard.set(looks, forKey: "deskLooks"); await pushLooks() }
    }
    func deleteLook(_ n: String) { Task { @MainActor in await pullLooks(); looks[n] = nil; UserDefaults.standard.set(looks, forKey: "deskLooks"); await pushLooks() } }

    @MainActor func pullLooks() async {
        let t = TasksModel.shared
        guard t.signedIn, let tok = await t.token(), let url = URL(string: "\(t.root)/looks.json?auth=\(tok)"),
              let (d, _) = try? await URLSession.shared.data(from: url),
              let j = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) as? [String: Any] else { return }
        for (_, v) in j { if let o = v as? [String: Any], let n = o["name"] as? String, let data = o["data"] as? String { looks[n] = data } }
        UserDefaults.standard.set(looks, forKey: "deskLooks")
    }

    func pushLooks() async {
        let t = TasksModel.shared
        guard t.signedIn, let tok = await t.token(), let url = URL(string: "\(t.root)/looks.json?auth=\(tok)") else { return }
        var body: [String: Any] = [:]
        for (i, (k, v)) in looks.sorted(by: { $0.key < $1.key }).enumerated() { body["l\(i)"] = ["name": k, "data": v, "from": "mac"] }
        var req = URLRequest(url: url); req.httpMethod = "PUT"; req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await URLSession.shared.data(for: req)
    }

    var battery: (Int, Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            if let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
               let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 {
                return (cur * 100 / max, (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue)
            }
        }
        return nil
    }
}

struct DeskWidgetView: View {
    let id: String
    var preview = false
    @ObservedObject var m = DesktopModel.shared
    var body: some View {
        if let w = m.cfg.widgets.first(where: { $0.id == id }) {
            GeometryReader { geo in
                let b = WidgetTypes.base(w.type)
                let k = max(0.45, min(4, min(geo.size.width / b.width, geo.size.height / b.height)))
                let light = w.style == 1 || w.style == 2
                let st = WStyle(k: k, ink: light ? .black : .white, sub: light ? .black.opacity(0.55) : .white.opacity(0.75),
                                hi: w.style == 3 ? .white : Color(nsColor: Hex.color(w.color)), thin: w.font == 1, size: geo.size)
                ZStack(alignment: .bottomTrailing) {
                    WidgetContent(w: w, st: st)
                        .padding(w.type == "photo" ? 0 : max(8, min(20, 13 * k)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .shadow(color: w.style == 5 ? .black.opacity(0.5) : .clear, radius: 2, y: 1)
                        .fontDesign(w.font == 2 ? .rounded : w.font == 3 ? .monospaced : .default)
                    if !preview { ResizeGrip(id: id).frame(width: 16, height: 16).padding(4) }
                }
                .modifier(WidgetBackground(style: w.style, color: Color(nsColor: Hex.color(w.color)), radius: [6, 22, 38][max(0, min(2, w.corner))] * min(1.6, k)))
            }
            .onTapGesture(count: 2) { if !preview { AppearanceWindow.open(id) } }
            .contextMenu { if !preview { menu(w) } }
        }
    }

    @ViewBuilder func menu(_ w: WidgetDef) -> some View {
        Text(WidgetTypes.name(w.type))
        Button("Aussehen & Inhalt…") { AppearanceWindow.open(id) }
        Divider()
        Picker("Look", selection: Binding(get: { w.style }, set: { v in m.update(id) { $0.style = v } })) {
            ForEach(WidgetTypes.styles.indices, id: \.self) { Text(WidgetTypes.styles[$0]).tag($0) }
        }
        Picker("Farbe", selection: Binding(get: { w.color.uppercased() }, set: { v in m.update(id) { $0.color = v } })) {
            ForEach(WidgetTypes.colors, id: \.1) { Text($0.0).tag($0.1) }
        }
        Button("Look auf alle Widgets übertragen") { m.copyLookToAll(w) }
        Divider()
        Button("Entfernen", role: .destructive) { m.remove(id) }
    }
}

/// Größen und Farben für den Inhalt eines Widgets.
struct WStyle {
    let k: Double; let ink: Color; let sub: Color; let hi: Color; let thin: Bool; let size: CGSize
    var small: Bool { size.height < 100 || size.width < 150 }
    var wide: Bool { size.width > size.height * 2.2 }
    var tall: Bool { size.height > size.width * 1.1 }
    var line: Double { max(11, min(28, size.height * 0.13)) }
}

/// Text, der so groß wird, wie Platz da ist.
struct FitText: View {
    let text: String; var weight: Font.Weight = .semibold; var color: Color = .primary; var align: Alignment = .leading
    var body: some View {
        Text(text).font(.system(size: 400, weight: weight)).minimumScaleFactor(0.01).lineLimit(1).foregroundStyle(color)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: align).monospacedDigit()
    }
}

struct WidgetContent: View {
    let w: WidgetDef; let st: WStyle
    @ObservedObject var m = DesktopModel.shared
    @ObservedObject var audio = AudioModel.shared
    @ObservedObject var tasks = TasksModel.shared
    @ObservedObject var lag = LagModel.shared
    @ObservedObject var sync = SyncModel.shared
    let de = Locale(identifier: "de_DE")

    func small(_ t: String, _ c: Color? = nil, bold: Bool = false, align: TextAlignment = .leading) -> some View {
        Text(t).font(.system(size: st.line * 0.85, weight: bold ? .semibold : .regular)).foregroundStyle(c ?? st.sub).lineLimit(1).minimumScaleFactor(0.6).multilineTextAlignment(align)
    }
    var weight: Font.Weight { st.thin ? .light : .semibold }

    var body: some View {
        switch w.type {
        case "clock":
            let time = m.now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().locale(de))
            if st.small { FitText(text: time, weight: weight, color: st.ink, align: .center) }
            else if st.wide {
                HStack(spacing: 12) {
                    FitText(text: time, weight: weight, color: st.ink).frame(width: st.size.width * 0.52)
                    VStack(alignment: .leading, spacing: 2) {
                        small(m.now.formatted(.dateTime.weekday(.wide).locale(de)), st.hi, bold: true)
                        small(m.now.formatted(.dateTime.day().month(.wide).locale(de)))
                    }
                }
            } else {
                VStack(alignment: st.tall ? .center : .leading, spacing: 2) {
                    FitText(text: time, weight: weight, color: st.ink, align: st.tall ? .center : .leading)
                    small(m.now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(de)), align: st.tall ? .center : .leading)
                }
            }
        case "analog":
            AnalogClock(now: m.now, ink: st.ink, sub: st.sub, hi: st.hi).frame(maxWidth: .infinity, maxHeight: .infinity)
        case "date":
            let day = "\(Calendar.current.component(.day, from: m.now))"
            if st.wide {
                HStack(spacing: 12) {
                    FitText(text: day, weight: .bold, color: st.ink, align: .center).frame(width: st.size.height)
                    VStack(alignment: .leading) { small(m.now.formatted(.dateTime.weekday(.wide).locale(de)).uppercased(), st.hi, bold: true); small(m.now.formatted(.dateTime.month(.wide).year().locale(de))) }
                }
            } else {
                VStack(spacing: 0) {
                    if !st.small { small(m.now.formatted(.dateTime.weekday(.wide).locale(de)).uppercased(), st.hi, bold: true) }
                    FitText(text: day, weight: .bold, color: st.ink, align: .center)
                    if !st.small { small(m.now.formatted(.dateTime.month(.wide).year().locale(de))) }
                }
            }
        case "weather":
            let temp = m.temp.map { "\(Int($0.rounded()))°" } ?? "–°"
            let icon = Image(systemName: DesktopModel.weatherSymbol(m.code)).symbolRenderingMode(.multicolor).resizable().scaledToFit()
            let detail = DesktopModel.weatherText(m.code) + (m.tmax.map { "  H:\(Int($0.rounded()))° T:\(Int((m.tmin ?? 0).rounded()))°" } ?? "")
            if st.small { HStack { icon.frame(height: st.size.height * 0.5); FitText(text: temp, weight: .light, color: st.ink, align: .trailing) } }
            else if st.wide {
                HStack(spacing: 12) {
                    icon.frame(width: st.size.height * 0.55)
                    FitText(text: temp, weight: .light, color: st.ink).frame(width: st.size.width * 0.28)
                    VStack(alignment: .leading, spacing: 3) { small(m.cfg.city, st.ink, bold: true); small(detail) }
                }
            } else if st.tall {
                VStack(spacing: 4) { small(m.cfg.city, st.ink, bold: true); icon.frame(maxHeight: st.size.height * 0.3); FitText(text: temp, weight: .light, color: st.ink, align: .center); small(detail, align: .center) }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack { small(m.cfg.city, st.ink, bold: true); Spacer(); icon.frame(height: st.line * 1.6) }
                    FitText(text: temp, weight: .light, color: st.ink)
                    small(detail)
                }
            }
        case "battery":
            let b = m.battery
            let pct = b?.0 ?? 100
            let col: Color = pct <= 20 && !(b?.1 ?? true) ? .red : .green
            if st.tall || (!st.wide && !st.small && st.size.height > st.size.width * 0.8) { Ring(v: Double(pct) / 100, color: col, value: b.map { "\($0.0)%" } ?? "Netz", label: (b?.1 ?? false) ? "lädt" : "Akku", ink: st.ink, sub: st.sub) }
            else {
                VStack(alignment: .leading, spacing: 4) {
                    if !st.small { small("Akku" + ((b?.1 ?? false) ? " · lädt" : ""), st.ink, bold: true) }
                    FitText(text: b.map { "\($0.0) %" } ?? "Netz", weight: .bold, color: st.ink)
                    ProgressView(value: Double(pct), total: 100).tint(col)
                }
            }
        case "month":
            MonthGrid(k: st.k, ink: st.ink, sub: st.sub, hi: st.hi)
        case "countdown":
            let f = DateFormatter(); let _ = (f.dateFormat = "yyyy-MM-dd")
            if let d = f.date(from: w.text2) {
                let days = Calendar.current.dateComponents([.day], from: .today, to: d).day ?? 0
                BigValue(st: st, title: w.text.isEmpty ? "Countdown" : w.text, value: days == 0 ? "Heute!" : "\(abs(days))",
                         unit: days == 0 ? "" : (abs(days) == 1 ? "Tag" : "Tage") + (days < 0 ? " her" : ""), bottom: d.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(de)))
            } else { small("Doppelklick → Datum einstellen") }
        case "worldclock":
            let tz = TimeZone(identifier: w.text2.isEmpty ? "America/New_York" : w.text2) ?? .current
            let diff = (tz.secondsFromGMT(for: m.now) - TimeZone.current.secondsFromGMT(for: m.now)) / 3600
            BigValue(st: st, title: w.text.isEmpty ? "New York" : w.text, value: m.now.formatted(Date.FormatStyle(timeZone: tz).hour(.twoDigits(amPM: .omitted)).minute().locale(de)), unit: "", bottom: (diff >= 0 ? "+" : "") + "\(diff) Std.")
        case "system":
            let s = SysStats.shared
            let rows = [("CPU", s.cpu), ("RAM", s.ram), ("Speicher", s.disk)]
            if st.wide || st.small {
                HStack { ForEach(rows, id: \.0) { r in Ring(v: Double(max(0, r.1)) / 100, color: r.1 >= 90 ? .red : st.hi, value: r.1 < 0 ? "–" : "\(r.1)%", label: r.0, ink: st.ink, sub: st.sub) } }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    small("System", st.ink, bold: true)
                    ForEach(rows, id: \.0) { r in
                        HStack { small(r.0); Spacer(); small(r.1 < 0 ? "–" : "\(r.1) %", st.ink) }
                        ProgressView(value: Double(max(0, r.1)), total: 100).tint(r.1 >= 90 ? .red : st.hi)
                    }
                }
            }
        case "photo":
            if let img = NSImage(contentsOfFile: w.text2) {
                ZStack(alignment: .bottomLeading) {
                    GeometryReader { g in Image(nsImage: img).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped() }
                    if !w.text.isEmpty {
                        Text(w.text).font(.system(size: st.line, weight: .semibold)).foregroundStyle(.white).padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                    }
                }
            } else { small("Doppelklick → Foto wählen").frame(maxWidth: .infinity, maxHeight: .infinity) }
        case "toolbox":
            ListWidget(st: st, title: "Toolbox", rows: ToolboxRows.rows().map { ($0.symbol, $0.title, $0.value, $0.state, $0.tab) })
        case "audio", "headphones":
            audioView
        case "sync":
            let list = sync.pairs.map { p -> (String, String, String, Int, String) in
                let name = URL(fileURLWithPath: p.left).lastPathComponent + " ↔ " + URL(fileURLWithPath: p.right).lastPathComponent
                let busy = sync.busy.contains(p.id)
                return ("circle.fill", name, busy ? "Synchronisiert…" : (sync.status[p.id] ?? (p.lastRun.map { "Zuletzt " + $0.formatted(date: .omitted, time: .shortened) } ?? "Bereit")), busy ? 1 : 0, "sync")
            }
            ListWidget(st: st, title: "Sync", rows: list, empty: "Keine Aufträge")
        case "tasks":
            let open = tasks.open
            let due = open.filter { ($0.days ?? 1) <= 0 }.count
            if st.small || (st.wide && st.size.height < 110) {
                BigValue(st: st, title: "Aufgaben", value: "\(due > 0 ? due : open.count)", unit: due > 0 ? "fällig" : "offen", bottom: due > 0 ? "\(open.count) offen" : "")
            } else {
                ListWidget(st: st, title: "Aufgaben · \(due > 0 ? "\(due) fällig · " : "")\(open.count) offen",
                           rows: open.prefix(12).map { ("circle", $0.title, $0.dueText, ($0.days ?? 1) < 0 ? 2 : 0, "tasks") }, empty: "Alles erledigt 🎉")
            }
        case "lag":
            let last = lag.samples.last
            let ms = last.map { $0.net < 0 ? ($0.net == -1 ? "weg" : "…") : "\($0.net) ms" } ?? "…"
            let col: Color = (last?.net ?? 0) == -1 || (last?.net ?? 0) > 150 ? .red : (last?.net ?? 0) > 60 ? .orange : .green
            let vals = lag.samples.suffix(30).map { $0.net < 0 ? 200 : $0.net }
            if st.wide {
                HStack(spacing: 12) {
                    VStack(alignment: .leading) { small("Ping", bold: true); FitText(text: ms, weight: .bold, color: col) }.frame(width: st.size.width * 0.3)
                    Spark(values: vals, color: st.hi)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    FitText(text: ms, weight: .bold, color: col).frame(maxHeight: st.small ? .infinity : st.size.height * 0.4)
                    if !st.small { Spark(values: vals, color: st.hi) }
                }
            }
        case "links":
            let cols = max(1, min(Site.links.count, Int(st.size.width / max(64, st.line * 5.5))))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: cols), spacing: 6) {
                ForEach(Site.links) { l in
                    Button { Site.open(l.url) } label: {
                        VStack(spacing: 3) {
                            Image(systemName: l.symbol).font(.system(size: st.line * 1.2)).foregroundStyle(st.hi)
                            if st.size.height / CGFloat((Site.links.count + cols - 1) / cols) > st.line * 2.6 { Text(l.name).font(.system(size: st.line * 0.75)).lineLimit(1).foregroundStyle(st.ink) }
                        }.frame(maxWidth: .infinity, minHeight: st.line * 2.2).background(st.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
        default:
            VStack(alignment: .leading, spacing: 4) {
                if !st.small { small(w.text2.isEmpty ? "Notiz" : w.text2, w.style == 3 ? st.ink : .yellow, bold: true) }
                Text(w.text.isEmpty ? "Doppelklick → Text bearbeiten" : w.text).font(.system(size: 200)).minimumScaleFactor(0.05).foregroundStyle(st.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    @ViewBuilder var audioView: some View {
        let hp = w.type == "headphones"
        let cur = audio.defaultOut.flatMap { audio.dev($0) }
        let name = cur.map { audio.name($0.uid, $0.name) } ?? "Kein Gerät"
        let bat = cur.flatMap { audio.batteryText($0.uid) }.flatMap { Int($0.filter(\.isNumber).prefix(3)) }
        let vol = Int(audio.volume * 100)
        let big = hp ? (bat.map { "\($0) %" } ?? "–") : "\(vol) %"
        if hp && (st.tall || (!st.wide && !st.small && st.size.height > st.size.width * 0.8)) {
            VStack(spacing: 4) {
                Ring(v: Double(bat ?? 0) / 100, color: (bat ?? 100) <= 20 ? .red : .green, value: bat.map { "\($0)%" } ?? "–", label: "Akku", ink: st.ink, sub: st.sub)
                small(name, st.ink, bold: true, align: .center)
            }
        } else if st.small {
            HStack { Image(systemName: hp ? "airpodspro" : "speaker.wave.2.fill").resizable().scaledToFit().foregroundStyle(st.hi).frame(width: st.size.height * 0.45); FitText(text: big, weight: .bold, color: st.ink, align: .trailing) }
        } else {
            HStack(spacing: 10) {
                Image(systemName: hp ? "airpodspro" : "speaker.wave.2.fill").resizable().scaledToFit().foregroundStyle(st.hi).frame(width: min(st.size.height * 0.4, st.size.width * 0.22))
                VStack(alignment: .leading, spacing: 3) {
                    small(name, st.ink, bold: true)
                    FitText(text: big, weight: .bold, color: st.ink)
                    ProgressView(value: Double(hp ? (bat ?? 0) : vol), total: 100).tint(hp ? ((bat ?? 100) <= 20 ? .red : .green) : st.hi)
                    small(hp ? "Lautstärke \(vol) %" : (audio.micMuted ? "Mikro stumm" : (bat.map { "Akku \($0) %" } ?? "")), audio.micMuted && !hp ? .red : nil)
                }
            }
        }
    }
}

/// Große Zahl mit Titel und Zeile darunter – ordnet sich je nach Breite/Höhe an.
struct BigValue: View {
    let st: WStyle; let title: String; let value: String; let unit: String; let bottom: String
    var body: some View {
        if st.wide {
            HStack(spacing: 12) {
                FitText(text: value, weight: .bold, color: st.ink).frame(width: st.size.width * 0.45)
                VStack(alignment: .leading, spacing: 3) { line(title, st.hi, true); if !unit.isEmpty { line(unit, st.sub) }; if !bottom.isEmpty { line(bottom, st.sub) } }
            }
        } else {
            VStack(alignment: st.tall ? .center : .leading, spacing: 2) {
                if !st.small { line(title, st.hi, true) }
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    FitText(text: value, weight: .bold, color: st.ink, align: st.tall ? .center : .leading)
                    if !unit.isEmpty && !st.tall { line(unit, st.sub) }
                }
                if !unit.isEmpty && st.tall { line(unit, st.sub) }
                if !st.small && !bottom.isEmpty { line(bottom, st.sub) }
            }
        }
    }
    func line(_ t: String, _ c: Color, _ b: Bool = false) -> some View { Text(t).font(.system(size: st.line * 0.85, weight: b ? .semibold : .regular)).foregroundStyle(c).lineLimit(1).minimumScaleFactor(0.6) }
}

/// Liste mit Überschrift: so viele Zeilen wie Platz ist.
struct ListWidget: View {
    let st: WStyle; let title: String; let rows: [(String, String, String, Int, String)]; var empty = ""
    var body: some View {
        let rh = max(st.line * 1.6, 18)
        let n = max(1, Int((st.size.height - st.line * 2.4) / rh))
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: st.line * 0.9, weight: .semibold)).foregroundStyle(st.ink).lineLimit(1)
            if rows.isEmpty { Text(empty).font(.system(size: st.line * 0.85)).foregroundStyle(st.sub) }
            ForEach(Array(rows.prefix(n).enumerated()), id: \.offset) { _, r in
                Button { ToolboxRows.open(r.4) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: r.0).font(.system(size: st.line * 0.75)).foregroundStyle(r.3 == 2 ? .red : r.3 == 1 ? st.hi : .green).frame(width: st.line)
                        Text(r.1).foregroundStyle(st.ink).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(r.2).foregroundStyle(r.3 == 2 ? .red : st.sub).lineLimit(1)
                    }.font(.system(size: st.line * 0.8)).frame(height: rh).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}

struct Ring: View {
    let v: Double; let color: Color; let value: String; let label: String; let ink: Color; let sub: Color
    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height) * 0.92, lw = max(3, d * 0.1)
            ZStack {
                Circle().stroke(ink.opacity(0.2), lineWidth: lw)
                Circle().trim(from: 0, to: max(0.001, min(1, v))).stroke(color, style: StrokeStyle(lineWidth: lw, lineCap: .round)).rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(value).font(.system(size: d * 0.26, weight: .bold)).foregroundStyle(ink).minimumScaleFactor(0.3).lineLimit(1)
                    Text(label).font(.system(size: d * 0.12)).foregroundStyle(sub).lineLimit(1)
                }.padding(lw * 1.6)
            }.frame(width: d, height: d).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct Spark: View {
    let values: [Int]; let color: Color
    var body: some View {
        GeometryReader { g in
            let mx = Double(max(60, values.max() ?? 60))
            let pts = values.enumerated().map { CGPoint(x: g.size.width * CGFloat($0.offset) / CGFloat(max(1, values.count - 1)), y: g.size.height * (1 - CGFloat(min(1, Double($0.element) / mx)))) }
            ZStack {
                Path { p in guard let f = pts.first else { return }; p.move(to: CGPoint(x: f.x, y: g.size.height)); pts.forEach { p.addLine(to: $0) }; p.addLine(to: CGPoint(x: pts.last!.x, y: g.size.height)) }
                    .fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                Path { p in guard let f = pts.first else { return }; p.move(to: f); pts.dropFirst().forEach { p.addLine(to: $0) } }.stroke(color, lineWidth: 1.6)
            }
        }
    }
}

/// Kurzinfos aller Teile fürs Toolbox-Widget.
enum ToolboxRows {
    struct R { let symbol, title, value, tab: String; let state: Int }
    /// Name und Akku, wenn gerade Kopfhörer das Ausgabegerät sind
    static func headset() -> (String, Int?)? {
        let a = AudioModel.shared
        guard let uid = a.defaultOut, let d = a.dev(uid) else { return nil }
        let n = d.name.lowercased()
        let isHp = d.bluetooth || ["airpods", "kopfhörer", "headphone", "headset", "buds", "beats"].contains { n.contains($0) }
        guard isHp else { return nil }
        return (a.name(uid, d.name), a.batteryText(uid).flatMap { Int($0.filter(\.isNumber).prefix(3)) })
    }
    static func rows() -> [R] {
        var out: [R] = []
        if AppConfig.has(.audio) {
            let a = AudioModel.shared
            let name = a.devices.first { $0.uid == a.defaultOut }.map { a.name($0.uid, $0.name) } ?? "–"
            out.append(R(symbol: "speaker.wave.2.fill", title: "Audio", value: "\(name) · \(Int(a.volume * 100)) %" + (a.micMuted ? " · Mikro aus" : ""), tab: "audio", state: a.micMuted ? 1 : 0))
        }
        if AppConfig.has(.sync) {
            let s = SyncModel.shared
            let busy = !s.busy.isEmpty
            out.append(R(symbol: "arrow.triangle.2.circlepath", title: "Sync", value: busy ? "Synchronisiert…" : (s.pairs.isEmpty ? "Keine Aufträge" : "Bereit"), tab: "sync", state: busy ? 1 : 0))
        }
        if AppConfig.has(.tasks) {
            let t = TasksModel.shared.open
            let due = t.filter { ($0.days ?? 1) <= 0 }.count
            out.append(R(symbol: "checklist", title: "Aufgaben", value: (due > 0 ? "\(due) fällig · " : "") + "\(t.count) offen", tab: "tasks", state: due > 0 ? 1 : 0))
        }
        if AppConfig.has(.lag), let l = LagModel.shared.samples.last {
            out.append(R(symbol: "waveform.path.ecg", title: "Lag", value: l.net < 0 ? "Internet weg" : "Ping \(l.net) ms", tab: "lag", state: l.net < 0 ? 2 : 0))
        }
        return out
    }
    /// Beim nächsten Öffnen der Menüleiste ist dieser Tab offen (macOS lässt das Menüleisten-Fenster nicht von außen öffnen).
    static func open(_ tab: String) {
        UserDefaults.standard.set(tab, forKey: "tab")
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct AnalogClock: View {
    let now: Date; let ink: Color; let sub: Color; let hi: Color
    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2, c = CGPoint(x: size.width / 2, y: size.height / 2)
            for i in 0..<12 {
                let a = Double(i) * .pi / 6, r1 = r * (i % 3 == 0 ? 0.8 : 0.87)
                var p = Path(); p.move(to: CGPoint(x: c.x + sin(a) * r1, y: c.y - cos(a) * r1)); p.addLine(to: CGPoint(x: c.x + sin(a) * r * 0.95, y: c.y - cos(a) * r * 0.95))
                ctx.stroke(p, with: .color(i % 3 == 0 ? ink : sub), style: StrokeStyle(lineWidth: i % 3 == 0 ? r * 0.035 : r * 0.02, lineCap: .round))
            }
            let cal = Calendar.current
            let h = Double(cal.component(.hour, from: now) % 12), mi = Double(cal.component(.minute, from: now)), s = Double(cal.component(.second, from: now))
            func hand(_ a: Double, _ len: Double, _ w: Double, _ col: Color) {
                var p = Path(); p.move(to: c); p.addLine(to: CGPoint(x: c.x + sin(a) * len, y: c.y - cos(a) * len))
                ctx.stroke(p, with: .color(col), style: StrokeStyle(lineWidth: w, lineCap: .round))
            }
            hand((h + mi / 60) * .pi / 6, r * 0.5, r * 0.06, ink)
            hand((mi + s / 60) * .pi / 30, r * 0.75, r * 0.04, ink)
            hand(s * .pi / 30, r * 0.82, r * 0.018, hi)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.05, y: c.y - r * 0.05, width: r * 0.1, height: r * 0.1)), with: .color(hi))
        }
    }
}

/// CPU, RAM, Speicher für das System-Widget.
final class SysStats {
    static let shared = SysStats()
    var cpu = -1, ram = -1, disk = -1
    private var last: (UInt64, UInt64)?
    func update() {
        var info = host_cpu_load_info(); var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &n) } }
        if r == KERN_SUCCESS {
            let busy = UInt64(info.cpu_ticks.0) + UInt64(info.cpu_ticks.1) + UInt64(info.cpu_ticks.3), idle = UInt64(info.cpu_ticks.2)
            if let l = last, busy + idle > l.0 + l.1 { cpu = Int(Double(busy - l.0) * 100 / Double((busy + idle) - (l.0 + l.1))) }
            last = (busy, idle)
        }
        var vm = vm_statistics64(); var vn = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let vr = withUnsafeMutablePointer(to: &vm) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(vn)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vn) } }
        if vr == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size), total = Double(ProcessInfo.processInfo.physicalMemory)
            let used = (Double(vm.active_count) + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page
            ram = Int(used / total * 100)
        }
        if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
           let t = v.volumeTotalCapacity, let a = v.volumeAvailableCapacityForImportantUsage, t > 0 { disk = Int((Double(t) - Double(a)) / Double(t) * 100) }
    }
}

/// Griff unten rechts: Widget größer/kleiner ziehen.
struct ResizeGrip: NSViewRepresentable {
    let id: String
    func makeNSView(context: Context) -> GripView { let v = GripView(); v.id = id; return v }
    func updateNSView(_ v: GripView, context: Context) { v.id = id }
    final class GripView: NSView {
        var id = ""
        private var start: NSPoint = .zero, startFrame: NSRect = .zero
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
        override func draw(_ r: NSRect) {
            let p = NSBezierPath(); p.lineWidth = 1.4; p.lineCapStyle = .round
            p.move(to: NSPoint(x: 3, y: 2)); p.line(to: NSPoint(x: bounds.width - 2, y: bounds.height - 3))
            p.move(to: NSPoint(x: bounds.width * 0.55, y: 2)); p.line(to: NSPoint(x: bounds.width - 2, y: bounds.height * 0.45))
            NSColor(white: 0.5, alpha: 0.7).setStroke(); p.stroke()
        }
        override func mouseDown(with e: NSEvent) { start = NSEvent.mouseLocation; startFrame = window?.frame ?? .zero }
        override func mouseDragged(with e: NSEvent) {
            guard let w = window else { return }
            let p = NSEvent.mouseLocation
            let nw = max(110, (startFrame.width + p.x - start.x).rounded()), nh = max(70, (startFrame.height - (p.y - start.y)).rounded())
            w.setFrame(NSRect(x: startFrame.minX, y: startFrame.maxY - nh, width: nw, height: nh), display: true)
        }
        override func mouseUp(with e: NSEvent) { if let p = window as? NSPanel { DesktopModel.shared.resized(id, p) } }
    }
}

struct MonthGrid: View {
    let k: Double; let ink: Color; let sub: Color; let hi: Color
    var body: some View {
        let cal = Calendar(identifier: .gregorian)
        let today = Date()
        let first = cal.date(from: cal.dateComponents([.year, .month], from: today))!
        let days = cal.range(of: .day, in: .month, for: today)!.count
        let offset = (cal.component(.weekday, from: first) + 5) % 7
        let cur = cal.component(.day, from: today)
        VStack(alignment: .leading, spacing: 4 * k) {
            Text(today, format: .dateTime.month(.wide).locale(Locale(identifier: "de_DE"))).textCase(.uppercase).font(.system(size: 12 * k, weight: .bold)).foregroundStyle(hi)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 3 * k) {
                ForEach(["M", "D", "M", "D", "F", "S", "S"].indices, id: \.self) { i in Text(["M", "D", "M", "D", "F", "S", "S"][i]).font(.system(size: 9 * k, weight: .semibold)).foregroundStyle(sub) }
                ForEach(0..<offset, id: \.self) { _ in Text("") }
                ForEach(1...days, id: \.self) { d in
                    Text("\(d)").font(.system(size: 10 * k, weight: d == cur ? .bold : .regular))
                        .foregroundStyle(d == cur ? (hi == .white ? .black : .white) : ink)
                        .frame(width: 18 * k, height: 18 * k)
                        .background(d == cur ? Circle().fill(hi) : nil)
                }
            }
        }
    }
}

struct WidgetBackground: ViewModifier {
    let style: Int; let color: Color; let radius: Double
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch style {
        case 1:
            if #available(macOS 26.0, *) { content.glassEffect(.regular.tint(.white.opacity(0.35)), in: .rect(cornerRadius: radius)).clipShape(shape) }
            else { content.background(.thinMaterial, in: shape).environment(\.colorScheme, .light).clipShape(shape) }
        case 2: content.background(.white.opacity(0.95), in: shape).clipShape(shape)
        case 3: content.background(LinearGradient(colors: [color.opacity(0.95), color.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing), in: shape).clipShape(shape)
        case 4: content.background(.black.opacity(0.3), in: shape).overlay(shape.strokeBorder(color, lineWidth: 2)).clipShape(shape)
        case 5: content
        default:
            if #available(macOS 26.0, *) { content.glassEffect(.regular, in: .rect(cornerRadius: radius)).clipShape(shape) }
            else { content.background(.ultraThinMaterial, in: shape).clipShape(shape) }
        }
    }
}

struct DockBar: View {
    @ObservedObject var m = DesktopModel.shared
    @State private var hover: String?
    var body: some View {
        HStack(spacing: 6) {
            ForEach(m.cfg.dock, id: \.self) { it in
                Image(nsImage: NSWorkspace.shared.icon(forFile: it.path)).resizable().frame(width: 48, height: 48)
                    .scaleEffect(hover == it.path ? 1.2 : 1, anchor: .bottom)
                    .animation(.snappy(duration: 0.18), value: hover)
                    .onHover { hover = $0 ? it.path : nil }
                    .onTapGesture { NSWorkspace.shared.open(URL(fileURLWithPath: it.path)) }
                    .help(it.name)
            }
        }
        .padding(10)
        .modifier(PanelBackground(radius: 22))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for pr in providers {
                _ = pr.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { m.cfg.dock.append(DockItem(name: url.deletingPathExtension().lastPathComponent, path: url.path)); m.applyDock() }
                }
            }
            return true
        }
    }
}

struct DesktopView: View {
    @ObservedObject var m = DesktopModel.shared
    @State private var city = ""
    @State private var lookName = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Section2(title: "Widget hinzufügen") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
                        ForEach(WidgetTypes.available, id: \.id) { t in
                            Button { m.add(t.id) } label: {
                                VStack(spacing: 3) { Image(systemName: t.symbol).font(.title3); Text(t.name).font(.caption2).lineLimit(1).minimumScaleFactor(0.7) }.frame(maxWidth: .infinity, minHeight: 46)
                            }.buttonStyle(.plain)
                        }
                    }.padding(6)
                }
                HStack(spacing: 8) {
                    SearchField(text: $city, prompt: "Ort fürs Wetter: \(m.cfg.city)") { Task { _ = await m.find(city); city = "" } }
                }
                Section2 {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(m.allHidden ? "Alles ausgeblendet" : "Widgets und Leiste sichtbar").foregroundStyle(.secondary)
                            Spacer()
                            GlassButton(title: m.allHidden ? "Einblenden" : "Alles ausblenden", symbol: m.allHidden ? "eye" : "eye.slash") { m.toggleAll() }
                        }
                        Toggle("Knopf auf dem Schreibtisch", isOn: $m.buttonOn).toggleStyle(.switch)
                        Toggle("Schreibtisch-Symbole mit ausblenden", isOn: $m.hideIcons).toggleStyle(.switch)
                    }.padding(10)
                }
                Section2(title: "Hintergrund") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("", selection: $m.cfg.wallMode) { Text("Aus").tag(0); Text("Bild").tag(1); Text("Verlauf").tag(2); Text("Tageszeit").tag(3) }.pickerStyle(.segmented).labelsHidden()
                        if m.cfg.wallMode == 1 {
                            HStack { Text(m.cfg.wallImage.isEmpty ? "Kein Bild" : URL(fileURLWithPath: m.cfg.wallImage).lastPathComponent).lineLimit(1).foregroundStyle(.secondary); Spacer(); Button("Wählen…") { if let p = m.pickImage() { m.cfg.wallImage = p } } }
                        } else if m.cfg.wallMode == 2 {
                            HStack {
                                ColorPicker("", selection: Binding(get: { Color(nsColor: Hex.color(m.cfg.color1)) }, set: { m.cfg.color1 = Hex.string(NSColor($0)) })).labelsHidden()
                                ColorPicker("", selection: Binding(get: { Color(nsColor: Hex.color(m.cfg.color2)) }, set: { m.cfg.color2 = Hex.string(NSColor($0)) })).labelsHidden()
                                LinearGradient(colors: [Color(nsColor: Hex.color(m.cfg.color1)), Color(nsColor: Hex.color(m.cfg.color2))], startPoint: .topLeading, endPoint: .bottomTrailing)
                                    .frame(height: 26).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(DesktopModel.presets, id: \.0) { p in
                                        Button(p.0) { m.cfg.color1 = p.1; m.cfg.color2 = p.2 }.buttonStyle(.bordered).controlSize(.small)
                                    }
                                }
                            }
                        } else if m.cfg.wallMode == 3 {
                            ForEach(0..<4, id: \.self) { i in
                                HStack { Text(DesktopModel.slotNames[i]).font(.callout); Spacer()
                                    Text(m.cfg.timeImages[i].isEmpty ? "–" : URL(fileURLWithPath: m.cfg.timeImages[i]).lastPathComponent).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                                    Button("…") { if let p = m.pickImage() { m.cfg.timeImages[i] = p } }.controlSize(.small) }
                            }
                        }
                        if m.cfg.wallMode != 0 { GlassButton(title: "Hintergrund setzen", prominent: true) { m.applyWallpaper() } }
                    }.padding(10)
                }
                Section2(title: "Leiste") {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Eigene Leiste", isOn: Binding(get: { m.cfg.dockOn }, set: { m.cfg.dockOn = $0; m.applyDock() })).toggleStyle(.switch)
                        HStack { Button("+ App") { m.addDockApp() }; Text("\(m.cfg.dock.count) Apps").foregroundStyle(.secondary); Spacer()
                            if !m.cfg.dock.isEmpty { Button("Leeren") { m.cfg.dock = []; m.applyDock() } } }
                    }.padding(10)
                }
                Section2(title: "Looks") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { TextField("Name", text: $lookName).textFieldStyle(.roundedBorder); Button("Speichern") { m.saveLook(lookName); lookName = "" } }
                        ForEach(m.ownLooks, id: \.self) { n in
                            HStack { Text(n); Spacer(); Button("Anwenden") { if let v = m.looks[n] { m.apply(look: v) } }.controlSize(.small)
                                Button { m.deleteLook(n) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless) }
                        }
                        Text(TasksModel.shared.signedIn ? "Wird über dein Konto mit allen Geräten geteilt" : "Zum Teilen in Aufgaben anmelden").font(.caption).foregroundStyle(.secondary)
                    }.padding(10)
                }
            }
        }
        .frame(height: 470)
        .task { await m.pullLooks() }
    }
}
