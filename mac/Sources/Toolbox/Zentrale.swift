import SwiftUI
import AppKit
import ServiceManagement

/// Großes Fenster mit allen Einstellungen und Funktionen, links eine Seitenleiste.
enum ZentraleWindow {
    static var win: NSWindow?
    static let state = ZentraleState()

    static func open(_ page: String? = nil) {
        if let page { state.page = page }
        if let w = win { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 700), styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = AppConfig.name; w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: ZentraleView(state: state))
        w.setContentSize(NSSize(width: 980, height: 700))
        w.minSize = NSSize(width: 760, height: 480)
        w.center(); win = w
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
    }
}

final class ZentraleState: ObservableObject {
    @Published var page = "toolbox"
}

struct ZentralePage: Identifiable, Hashable {
    let id: String, title: String, symbol: String, tint: Color
}

struct ZentraleView: View {
    @ObservedObject var state: ZentraleState

    var pages: [ZentralePage] {
        var p = [ZentralePage(id: "toolbox", title: AppConfig.name, symbol: "square.grid.2x2", tint: .gray)]
        for m in AppConfig.modules {
            switch m {
            case .links: p.append(ZentralePage(id: "links", title: "Links", symbol: "link", tint: .blue))
            case .sync: p.append(ZentralePage(id: "sync", title: "Sync", symbol: m.symbol, tint: .teal))
            case .audio: p.append(ZentralePage(id: "audio", title: "Audio", symbol: m.symbol, tint: .red))
            case .tasks: p.append(ZentralePage(id: "tasks", title: "Aufgaben", symbol: m.symbol, tint: .orange))
            case .lag: p.append(ZentralePage(id: "lag", title: "Lag", symbol: m.symbol, tint: .green))
            case .desktop: p.append(ZentralePage(id: "desktop", title: "Desktop", symbol: m.symbol, tint: .purple))
            }
        }
        return p
    }

    var body: some View {
        NavigationSplitView {
            List(pages, selection: Binding(get: { state.page }, set: { state.page = $0 ?? "toolbox" })) { p in
                Label {
                    Text(p.title)
                } icon: {
                    Image(systemName: p.symbol).foregroundStyle(.white).font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22).background(p.tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .tag(p.id)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            ScrollView {
                page.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder var page: some View {
        switch state.page {
        case "links": ZLinksPage()
        case "sync": ZSyncPage()
        case "audio": ZAudioPage()
        case "tasks": ZTasksPage()
        case "lag": ZLagPage()
        case "desktop": ZDesktopPage()
        default: ZToolboxPage()
        }
    }
}

/// Zwei Spalten, wenn Platz ist – wie im Windows-Fenster.
struct ZColumns<L: View, R: View>: View {
    @ViewBuilder var left: L
    @ViewBuilder var right: R
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 18) { left }.frame(minWidth: 320, maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 18) { right }.frame(minWidth: 320, maxWidth: .infinity, alignment: .topLeading)
            }
            VStack(alignment: .leading, spacing: 18) { left; right }
        }
    }
}

struct ZHeader: View {
    var title: String
    var status: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.largeTitle.weight(.bold))
            if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
        }
        .padding(.bottom, 8)
    }
}

/// Zeile mit Symbol, Text, Untertitel und Pfeil – öffnet etwas.
struct ZAction: View {
    var symbol: String
    var title: String
    var sub: String? = nil
    var last = false
    var action: () -> Void
    var body: some View {
        Row(last: last) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: symbol).foregroundStyle(Color.accentColor).frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                        if let sub, !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

struct ZToggle: View {
    var title: String
    @Binding var on: Bool
    var last = false
    var body: some View { Row(last: last) { Toggle(title, isOn: $on).toggleStyle(.switch) } }
}

// MARK: - Toolbox

struct ZToolboxPage: View {
    @AppStorage("winDesign") private var win = false
    @State private var launch = SMAppService.mainApp.status == .enabled
    @ObservedObject private var upd = MacUpdater.shared
    @ObservedObject private var clean = CleanMode.shared
    @ObservedObject private var backup = MacBackup.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZHeader(title: AppConfig.name, status: "Version \(upd.current)")
            ZColumns {
                Section2(title: "Allgemein") {
                    ZToggle(title: "Beim Anmelden starten", on: $launch)
                        .onChange(of: launch) { _, on in do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { } }
                    ZAction(symbol: "arrow.down.circle", title: upd.available != nil ? "Update installieren" : "Nach Updates suchen", sub: upd.status, last: true) { Task { await upd.check(install: true) } }
                }
                Section2(title: "Aussehen") {
                    Row(last: true) {
                        Text("Design"); Spacer()
                        Picker("", selection: $win) { Text("Apple").tag(false); Text("Windows").tag(true) }.pickerStyle(.segmented).labelsHidden().frame(width: 200)
                    }
                }
                if AppConfig.modules.count > 1 { ZOwnIcons() }
            } right: {
                Section2(title: "Putzmodus") {
                    ZAction(symbol: "lock.fill", title: "Jetzt starten", sub: "Entsperren mit „\(clean.word)“") { CleanWindow.open() }
                    ZToggle(title: "Tastatur sperren", on: $clean.keys)
                    ZToggle(title: "Trackpad und Maus sperren", on: $clean.move)
                    ZToggle(title: "Klicks sperren", on: $clean.clicks)
                    ZToggle(title: "Bildschirm schwarz", on: $clean.black)
                    Row { Text("Wort zum Entsperren"); Spacer(); TextField("", text: $clean.word).frame(width: 140).textFieldStyle(.roundedBorder) }
                    Row(last: true) {
                        Text("Spätestens nach"); Spacer()
                        Picker("", selection: $clean.minutes) { ForEach([1, 3, 5, 10], id: \.self) { Text("\($0) Min.").tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                    }
                }
                Section2(title: "Einstellungen in der Cloud") {
                    Row { Text(backup.status).font(.callout).foregroundStyle(.secondary) }
                    ZAction(symbol: "icloud.and.arrow.up", title: "Jetzt sichern", sub: "Ohne Anmeldungen und Passwörter") { Task { await backup.backup(force: true) } }
                    ZAction(symbol: "clock.arrow.circlepath", title: "Von einer Sicherung wiederherstellen", last: true) { Task { await backup.pickAndRestore() } }
                }
            }
        }
    }
}

struct ZOwnIcons: View {
    @AppStorage("own_links") var ownLinks = false
    @AppStorage("own_sync") var ownSync = false
    @AppStorage("own_audio") var ownAudio = false
    @AppStorage("own_tasks") var ownTasks = false
    @AppStorage("own_lag") var ownLag = false
    @AppStorage("own_desktop") var ownDesktop = false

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
        Section2(title: "Eigenes Symbol in der Menüleiste") {
            ForEach(Array(AppConfig.modules.enumerated()), id: \.element) { i, m in
                Row(last: i == AppConfig.modules.count - 1) {
                    Image(systemName: m.symbol).frame(width: 20)
                    Toggle(m.title, isOn: binding(m)).toggleStyle(.switch)
                }
            }
        }
    }
}

// MARK: - Links

struct ZLinksPage: View {
    @ObservedObject private var m = SiteStore.shared
    @ObservedObject private var ic = SiteIcons.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZHeader(title: "Links", status: "\(m.links.count) Seiten von kilian0805.github.io")
            Section2(title: "Seiten") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                    ForEach(m.links) { l in
                        HStack(spacing: 4) {
                            Button { if let u = URL(string: l.url) { NSWorkspace.shared.open(u) } } label: {
                                HStack(spacing: 10) { SiteIcon(link: l, size: 30); Text(l.name).lineLimit(2); Spacer(minLength: 0) }
                                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Menu { SiteIconMenu(link: l) } label: { Image(systemName: "chevron.down") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Symbol nur für diese Seite")
                        }
                        .padding(.horizontal, 10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                        .contextMenu { SiteIconMenu(link: l) }
                    }
                }
                .padding(12)
            }
            Section2(title: "Symbole") {
                Picker("Stil für alle Seiten", selection: Binding(get: { ic.globalStyle }, set: { ic.setGlobal($0) })) {
                    ForEach(Array(SiteIcons.styles.enumerated()), id: \.offset) { i, st in Text(SiteIcons.names[i]).tag(st) }
                }
                .pickerStyle(.segmented).padding(12)
                Text("Rechtsklick oder der Pfeil neben einer Seite: eigener Stil oder eigenes Bild nur für diese Seite. Hat eine Seite den Stil nicht, bleibt ihr Original.")
                    .font(.caption).foregroundStyle(.secondary).padding([.horizontal, .bottom], 12)
            }
            Section2(title: "Suche") {
                ZComboRow(title: "Kürzel (geht immer)", key: "hk.search") { MacCombo.search }
            }
            Section2(title: "Website") {
                ZAction(symbol: "safari", title: "kilian0805.github.io öffnen") { NSWorkspace.shared.open(URL(string: "https://kilian0805.github.io/")!) }
                ZAction(symbol: "arrow.clockwise", title: "Liste neu laden", last: true) { m.refresh(force: true); SiteIcons.shared.reloadAll() }
            }
        }
    }
}

// MARK: - Sync

struct ZSyncPage: View {
    @ObservedObject private var m = SyncModel.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZHeader(title: "Sync", status: "\(m.pairs.count) Aufträge")
            ZColumns {
                Section2(title: "Aufträge") {
                    ForEach(m.pairs) { p in
                        Row {
                            Image(systemName: "folder").foregroundStyle(Color.accentColor).frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text((p.left as NSString).lastPathComponent + " ↔ " + (p.right as NSString).lastPathComponent).lineLimit(1)
                                Text(m.status[p.id] ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { m.run(p) } label: { Image(systemName: "arrow.triangle.2.circlepath") }.buttonStyle(.borderless).help("Jetzt syncen")
                        }
                    }
                    ZAction(symbol: "arrow.triangle.2.circlepath", title: "Alles synchronisieren", last: true) { m.runAll() }
                }
            } right: {
                Section2(title: "Automatisch") {
                    Row(last: false) {
                        Text("Alle"); Spacer()
                        Picker("", selection: $m.interval) { ForEach([5, 10, 30, 60], id: \.self) { Text("\($0) Min.").tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(width: 240)
                    }
                    ZToggle(title: "Nur im Heim-WLAN", on: $m.onlyHome)
                    Row(last: true) { Text("Heim-WLANs"); Spacer(); TextField("Name, Name", text: $m.homeWifis).frame(width: 200).textFieldStyle(.roundedBorder) }
                }
                Section2(title: "Aufräumen") {
                    ZAction(symbol: "doc.on.doc", title: "Doppelte Dateien finden", last: true) { DupWindow.open() }
                }
            }
        }
    }
}

// MARK: - Audio

struct ZAudioPage: View {
    @ObservedObject private var m = AudioModel.shared
    @ObservedObject private var prof = AudioProfiles.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZHeader(title: "Audio", status: status)
            ZColumns {
                ZPrioList(title: "Wiedergabe", output: true)
                ZPrioList(title: "Aufnahme", output: false)
            } right: {
                Section2(title: "Vorrang") {
                    ZToggle(title: "Zuletzt verbundenes Gerät hat Vorrang ⚡", on: $m.newest)
                    if m.newest {
                        Row {
                            Text("Neue Geräte"); Spacer()
                            Picker("", selection: Binding(get: { m.newestOnly }, set: { m.setNewestOnly($0) })) { Text("mit ⚡").tag(false); Text("ohne ⚡").tag(true) }.pickerStyle(.segmented).labelsHidden().frame(width: 160)
                        }
                    }
                    ZToggle(title: "Vor dem Wechseln fragen", on: $m.ask)
                    ZToggle(title: "Beim Trennen automatisch wechseln", on: $m.fallback, last: true)
                }
                Section2(title: "Mikro") {
                    ZToggle(title: "Mikro stumm", on: Binding(get: { m.micMuted }, set: { v in if v != m.micMuted { m.toggleMic() } }))
                    ZComboRow(title: "Kürzel Mikro stumm/an", key: "hk.mic") { MacCombo.mic }
                }
                ZProfilesSection()
            }
        }
    }
    var status: String {
        let o = m.defaultOut.flatMap { m.dev($0) }.map { m.name($0.uid, $0.name) } ?? "–"
        let i = m.defaultIn.flatMap { m.dev($0) }.map { m.name($0.uid, $0.name) } ?? "–"
        return "Ton: \(o) · Mikro: \(i)" + (prof.active.map { " · Profil „\($0.name)“" } ?? "")
    }
}

struct ZPrioList: View {
    var title: String
    var output: Bool
    @ObservedObject private var m = AudioModel.shared
    var body: some View {
        Section2(title: title) {
            let list = output ? m.prioOut : m.prioIn
            ForEach(Array(list.enumerated()), id: \.element.uid) { i, k in
                Row(last: i == list.count - 1) {
                    let on = m.dev(k.uid) != nil
                    let isDefault = (output ? m.defaultOut : m.defaultIn) == k.uid
                    Image(systemName: isDefault ? "checkmark.circle.fill" : "circle").foregroundStyle(isDefault ? Color.accentColor : .secondary)
                    Text(m.name(k.uid, k.name)).foregroundStyle(on ? .primary : .secondary)
                    Spacer()
                    if on && !isDefault { Button("Nutzen") { m.setDefault(k.uid, output: output) }.buttonStyle(.borderless) }
                    Button { move(i, -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless).disabled(i == 0)
                    Button { move(i, 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless).disabled(i == list.count - 1)
                }
            }
        }
    }
    func move(_ i: Int, _ d: Int) {
        var l = output ? m.prioOut : m.prioIn
        let j = i + d
        guard j >= 0, j < l.count else { return }
        l.swapAt(i, j)
        if output { m.prioOut = l } else { m.prioIn = l }
    }
}

// MARK: - Aufgaben

struct ZTasksPage: View {
    @ObservedObject private var m = TasksModel.shared
    @ObservedObject private var tt = Timetable.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZHeader(title: "Aufgaben", status: m.signedIn ? "\(m.tasks.values.filter { !$0.done && !$0.del }.count) offen" : "Nicht angemeldet")
            ZColumns {
                Section2(title: "Planen") {
                    ZAction(symbol: "calendar", title: "Stundenplan", sub: tt.empty ? "Noch leer – dann sind Hausaufgaben bis zur nächsten Stunde fällig" : "\(tt.subjects.count) Fächer") { TimetableWindow.open() }
                    ZAction(symbol: "plus", title: "Neue Aufgabe", last: true) { TaskEditWindow.open(TaskItem()) }
                }
                Section2(title: "Anzeige") {
                    ZToggle(title: "Termine aus iCloud in der Liste", on: $m.showEvents)
                    ZToggle(title: "Liste auf dem Desktop", on: $m.widget, last: true)
                }
            } right: {
                Section2(title: "Konto") {
                    Row { Text(m.signedIn ? "Angemeldet als \(m.email)" : "Nicht angemeldet").foregroundStyle(.secondary) }
                    if m.signedIn {
                        ZAction(symbol: "arrow.triangle.2.circlepath", title: "Jetzt synchronisieren") { m.pull() }
                        ZAction(symbol: "rectangle.portrait.and.arrow.right", title: "Abmelden", last: true) { m.signOut() }
                    } else {
                        Row(last: true) { Text("Anmelden geht im Aufgaben-Tab des Menüleisten-Fensters.").font(.callout).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }
}

// MARK: - Lag

struct ZLagPage: View {
    @ObservedObject private var m = LagModel.shared
    @ObservedObject private var fam = Family.shared
    @ObservedObject private var fritz = Fritz.shared
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZHeader(title: "Lag", status: status)
            ZColumns {
                Section2(title: "Ansehen") {
                    ZAction(symbol: "chart.xyaxis.line", title: "Verlauf", sub: "Jeder Tag, jede Minute, mit Ursachen") { LagWindows.history() }
                    ZAction(symbol: "house", title: "Räume", sub: m.bssid.map { m.placeName($0) } ?? "Ort unbekannt", last: true) { LagWindows.rooms() }
                }
                Section2(title: "Vorher-Nachher") {
                    Row {
                        TextField("Was hast du geändert?", text: $note).textFieldStyle(.roundedBorder)
                        Button("Merken") { LagChanges.add(note); note = "" }.disabled(note.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    ZAction(symbol: "arrow.left.arrow.right", title: "Vergleichen", sub: "Lags, Ping und Räume vor und nach jeder Änderung", last: true) { LagWindows.show("changes", "Vorher-Nachher", resizable: true, ChangesView()) }
                }
                Section2(title: "Messung") {
                    Row {
                        Text("Lag ab"); Spacer()
                        Picker("", selection: $m.threshold) { ForEach([50, 80, 100, 150, 200], id: \.self) { Text("\($0) ms").tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(width: 300)
                    }
                    Row(last: true) {
                        Text("Ziel"); Spacer()
                        Picker("", selection: $m.target) { Text("Cloudflare").tag("1.1.1.1"); Text("Google").tag("8.8.8.8"); Text("Telekom").tag("t-online.de") }.pickerStyle(.segmented).labelsHidden().frame(width: 260)
                    }
                }
            } right: {
                Section2(title: "Messen und testen") {
                    ZAction(symbol: "speedometer", title: "Speedtest") { LagWindows.speed() }
                    ZAction(symbol: "wifi", title: "WLAN-Details", sub: "Kanal, Nachbarnetze, Geräte") { LagWindows.wifi() }
                    if fam.visible { ZAction(symbol: "router", title: "FRITZ!Box", sub: fritz.summary) { FritzWindow.open() } }
                    ZAction(symbol: "person.3", title: "Familien-Netz", sub: fam.summary, last: true) { FamilyWindow.open() }
                }
            }
        }
    }
    var status: String {
        let r = m.samples.suffix(10).filter { $0.net >= 0 }
        let ping = r.isEmpty ? "kein Internet" : "\(r.map(\.net).reduce(0, +) / r.count) ms"
        let today = m.incidents.filter { Calendar.current.isDateInToday($0.start) }.count
        return "Ping \(ping) · \(today) Lags heute" + (m.band.isEmpty ? "" : " · \(m.band)")
    }
}

// MARK: - Desktop

struct ZDesktopPage: View {
    @ObservedObject private var m = DesktopModel.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZHeader(title: "Desktop", status: m.allHidden ? "Ausgeblendet" : "\(m.cfg.widgets.count) Widgets")
            ZColumns {
                Section2(title: "Anzeigen") {
                    ZToggle(title: "Widgets zeigen", on: Binding(get: { !m.allHidden }, set: { m.setAllHidden(!$0) }))
                    ZToggle(title: "Beim Ausblenden auch Schreibtisch-Symbole ausblenden", on: $m.hideIcons)
                    ZToggle(title: "Knopf zum Ein- und Ausblenden", on: $m.buttonOn, last: true)
                }
            } right: {
                Section2(title: "Widgets, Hintergrund und Looks") {
                    DesktopView().padding(12)
                }
            }
        }
    }
}
