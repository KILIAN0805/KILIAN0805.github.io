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

    func scan() {
        let roots = folders
        guard !roots.isEmpty else { status = "Erst einen Ordner hinzufügen"; return }
        busy = true; groups = []; status = "Suche…"
        DispatchQueue.global(qos: .userInitiated).async {
            var bySize: [Int64: [URL]] = [:]
            let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
            var seen = Set<String>()
            for folder in roots {
                guard let en = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let u as URL in en {
                    guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, let s = v.fileSize, s >= 1024 else { continue }
                    if u.pathExtension == "icloud" || !seen.insert(u.standardizedFileURL.path).inserted { continue }
                    bySize[Int64(s), default: []].append(u)
                }
            }
            var result: [Group] = []
            for (size, urls) in bySize where urls.count > 1 {
                var byHash: [String: [URL]] = [:]
                for u in urls { if let d = try? Data(contentsOf: u, options: .mappedIfSafe) { byHash[SHA256.hash(data: d).description, default: []].append(u) } }
                for (_, same) in byHash where same.count > 1 {
                    let items = same.map { u in Item(url: u, size: size, date: (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast, check: true) }
                        .sorted { $0.date < $1.date }
                    var g = Group(items: items); g.items[0].check = false   // älteste bleibt
                    result.append(g)
                }
            }
            result.sort { ($0.items[0].size * Int64($0.items.count - 1)) > ($1.items[0].size * Int64($1.items.count - 1)) }
            DispatchQueue.main.async {
                self.groups = result; self.busy = false
                let waste = result.reduce(Int64(0)) { $0 + $1.items[0].size * Int64($1.items.count - 1) }
                self.status = result.isEmpty ? "Keine Doppelten gefunden" : "\(result.count) Gruppen · \(ByteCountFormatter.string(fromByteCount: waste, countStyle: .file)) doppelt"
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
