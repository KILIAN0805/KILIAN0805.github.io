import SwiftUI
import AppKit
import CryptoKit

/// Doppelte Dateien (gleicher Inhalt) finden und in den Papierkorb legen.
final class DupModel: ObservableObject {
    struct Item: Identifiable { let id = UUID(); let url: URL; let size: Int64; let date: Date; var check: Bool }
    struct Group: Identifiable { let id = UUID(); var items: [Item] }
    @Published var groups: [Group] = []
    @Published var status = "Ordner wählen"
    @Published var busy = false
    @Published var folders: [URL] = []

    /// Finder-Auswahl, auch mehrere Ordner auf einmal (⌘-Klick).
    func choose() {
        let o = NSOpenPanel(); o.canChooseDirectories = true; o.canChooseFiles = false; o.allowsMultipleSelection = true
        o.prompt = "Hinzufügen"
        NSApp.activate(ignoringOtherApps: true)
        guard o.runModal() == .OK else { return }
        for u in o.urls where !folders.contains(u) { folders.append(u) }
        status = "\(folders.count) Ordner – „Suche starten“ drücken"
    }

    /// Dateien, die nur in iCloud liegen, kurz laden, prüfen und danach wieder nur in der Cloud halten.
    @Published var withCloud = false

    func scan() {
        let roots = folders, cloud = withCloud
        guard !roots.isEmpty else { status = "Erst einen Ordner hinzufügen"; return }
        busy = true; groups = []; status = "Suche…"
        DispatchQueue.global(qos: .userInitiated).async {
            var bySize: [Int64: [URL]] = [:]
            let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
            var seen = Set<String>(), online = Set<URL>(), skipped = 0
            for folder in roots {
                guard let en = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let u as URL in en {
                    guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, let s = v.fileSize, s >= 1024 else { continue }
                    if u.pathExtension == "icloud" || !seen.insert(u.standardizedFileURL.path).inserted { continue }
                    if v.isUbiquitousItem == true, v.ubiquitousItemDownloadingStatus != .current {
                        if !cloud { skipped += 1; continue }
                        online.insert(u)
                    }
                    bySize[Int64(s), default: []].append(u)
                }
            }
            let cands = bySize.filter { $0.value.count > 1 }
            online.formIntersection(cands.values.flatMap { $0 })
            var loaded: [URL] = []
            func hash(_ u: URL, max: Int) -> String? {
                if online.contains(u), !loaded.contains(u) {
                    loaded.append(u)
                    try? FileManager.default.startDownloadingUbiquitousItem(at: u)
                    // warten, bis iCloud die Datei da hat (höchstens 2 Minuten)
                    for _ in 0..<240 {
                        if (try? u.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus == .current { break }
                        Thread.sleep(forTimeInterval: 0.5)
                    }
                }
                guard let h = try? FileHandle(forReadingFrom: u) else { return nil }
                defer { try? h.close() }
                var sha = SHA256(), left = max
                while left > 0, let d = try? h.read(upToCount: min(1 << 16, left)), !d.isEmpty { sha.update(data: d); left -= d.count }
                return sha.finalize().description
            }
            var result: [Group] = []
            var done = 0
            for (size, urls) in cands {
                done += 1
                let n = done
                DispatchQueue.main.async { self.status = (loaded.isEmpty ? "Vergleiche… " : "Lade und vergleiche… ") + "\(n)/\(cands.count)" }
                // erst die ersten 64 KB, nur bei Gleichstand den ganzen Inhalt
                let quick = Dictionary(grouping: urls) { hash($0, max: 64 * 1024) ?? UUID().uuidString }.values.filter { $0.count > 1 }
                for q in quick {
                    let full = size <= 64 * 1024 ? [q] : Array(Dictionary(grouping: q) { hash($0, max: .max) ?? UUID().uuidString }.values)
                    for same in full where same.count > 1 {
                        let items = same.map { u in Item(url: u, size: size, date: (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast, check: true) }
                            .sorted { $0.date < $1.date }
                        var g = Group(items: items); g.items[0].check = false   // älteste bleibt
                        result.append(g)
                    }
                }
            }
            // was nur zum Vergleichen geladen wurde, wieder nur in iCloud halten
            for u in loaded { try? FileManager.default.evictUbiquitousItem(at: u) }
            result.sort { ($0.items[0].size * Int64($0.items.count - 1)) > ($1.items[0].size * Int64($1.items.count - 1)) }
            DispatchQueue.main.async {
                self.groups = result; self.busy = false
                let waste = result.reduce(Int64(0)) { $0 + $1.items[0].size * Int64($1.items.count - 1) }
                let extra = skipped > 0 ? " · \(skipped) nur in der Cloud übersprungen" : (loaded.isEmpty ? "" : " · \(loaded.count) aus iCloud geprüft")
                self.status = (result.isEmpty ? "Keine Doppelten gefunden" : "\(result.count) Gruppen · \(ByteCountFormatter.string(fromByteCount: waste, countStyle: .file)) doppelt") + extra
            }
        }
    }

    func trash() {
        var n = 0
        for g in groups where g.items.contains(where: { !$0.check }) {
            for it in g.items where it.check { if (try? FileManager.default.trashItem(at: it.url, resultingItemURL: nil)) != nil { n += 1 } }
        }
        let msg = "\(n) in den Papierkorb"
        scan()
        status = msg
    }
}

struct DupView: View {
    @StateObject var m = DupModel()
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                ForEach(m.folders, id: \.self) { f in
                    Button { m.folders.removeAll { $0 == f } } label: { Label(f.lastPathComponent, systemImage: "xmark.circle.fill") }.buttonStyle(.bordered).help(f.path)
                }
                GlassButton(title: "Ordner hinzufügen", symbol: "folder.badge.plus") { m.choose() }
                Spacer()
            }
            Toggle("Auch Dateien prüfen, die nur in iCloud liegen (werden kurz geladen und danach wieder nur in der Cloud gehalten)", isOn: $m.withCloud)
                .toggleStyle(.switch).disabled(m.busy).frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                GlassButton(title: m.busy ? "Sucht …" : "Suche starten", symbol: "magnifyingglass", prominent: true) { m.scan() }.disabled(m.busy || m.folders.isEmpty)
                if m.busy { ProgressView().controlSize(.small) }
                Text(m.status).foregroundStyle(.secondary).font(.callout)
                Spacer()
            }
            List {
                ForEach($m.groups) { $g in
                    Section(ByteCountFormatter.string(fromByteCount: g.items[0].size, countStyle: .file) + " · " + g.items[0].url.lastPathComponent) {
                        ForEach($g.items) { $it in
                            HStack {
                                Toggle("", isOn: $it.check).labelsHidden()
                                Text(it.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(it.date, style: .date).foregroundStyle(.secondary).font(.caption)
                                Button { NSWorkspace.shared.activateFileViewerSelecting([it.url]) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            HStack {
                Text("Pro Gruppe bleibt die älteste Datei.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                GlassButton(title: "Angehakte in den Papierkorb", symbol: "trash", prominent: true) { m.trash() }.disabled(m.groups.isEmpty)
            }
        }
        .padding(16)
        .frame(minWidth: 620, minHeight: 460)
    }
}

enum DupWindow {
    static var win: NSWindow?
    static func open() {
        if let w = win { w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 520), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Doppelte Dateien"; w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: DupView())
        w.center(); win = w
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
    }
}
