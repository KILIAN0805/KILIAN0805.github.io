import SwiftUI
import AppKit
import CoreWLAN
import CoreLocation
import CryptoKit

struct SyncPair: Codable, Identifiable, Hashable {
    var id = UUID()
    var left: String
    var right: String
    var lastRun: Date?
}

struct FileMeta: Codable, Equatable {
    var size: Int64
    var mtime: Double
    func same(_ o: FileMeta) -> Bool { size == o.size && abs(mtime - o.mtime) < 2 }
}

struct PairState: Codable { var l: FileMeta; var r: FileMeta }

/// Zwei Ordner gegenseitig gleich halten (z. B. iCloud Drive ↔ OneDrive).
final class SyncModel: ObservableObject {
    static let shared = SyncModel()
    @Published var pairs: [SyncPair] = [] { didSet { save() } }
    @Published var status: [UUID: String] = [:]
    @Published var busy: Set<UUID> = []
    @Published var interval: Int = UserDefaults.standard.object(forKey: "syncInterval") as? Int ?? 10 {
        didSet { UserDefaults.standard.set(interval, forKey: "syncInterval"); schedule() }
    }
    private var timer: Timer?
    private let queue = DispatchQueue(label: "sync", qos: .utility)
    static let trash = "_Gelöscht"

    static var dir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Toolbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func start() {
        if let d = UserDefaults.standard.data(forKey: "syncPairs"), let p = try? JSONDecoder().decode([SyncPair].self, from: d) { pairs = p }
        schedule()
        runAll()
    }
    private func save() { if let d = try? JSONEncoder().encode(pairs) { UserDefaults.standard.set(d, forKey: "syncPairs") } }
    private func schedule() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(max(1, interval) * 60), repeats: true) { [weak self] _ in self?.runAll() }
    }

    static var iCloudDrive: String { NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs" }
    static var oneDrive: String? {
        let base = NSHomeDirectory() + "/Library/CloudStorage"
        let items = (try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []
        return items.first { $0.hasPrefix("OneDrive") }.map { base + "/" + $0 }
    }

    // ---------- Nur im Heim-WLAN (macOS verrät den WLAN-Namen nur mit Standortfreigabe)
    @AppStorage("syncOnlyHome") var onlyHome = false
    @AppStorage("syncHomeWifis") var homeWifis = ""
    private let loc = CLLocationManager()
    var ssid: String? { CWWiFiClient.shared().interface()?.ssid() }
    var homeList: [String] { homeWifis.split(separator: "\n").map(String.init) }
    func rememberWifi() {
        loc.requestWhenInUseAuthorization()
        guard let s = ssid else { return }
        if !homeList.contains(s) { homeWifis = (homeList + [s]).joined(separator: "\n") }
        objectWillChange.send()
    }
    var atHome: Bool { !onlyHome || homeList.isEmpty || (ssid.map { homeList.contains($0) } ?? false) }

    func runAll() { for p in pairs { run(p) } }

    func run(_ p: SyncPair) {
        guard !busy.contains(p.id) else { return }
        if !atHome { status[p.id] = "Pausiert (nicht Zuhause)"; return }
        busy.insert(p.id); status[p.id] = "Prüfe…"
        queue.async {
            let msg = SyncEngine(pair: p) { s in DispatchQueue.main.async { self.status[p.id] = s } }.run()
            DispatchQueue.main.async {
                self.busy.remove(p.id)
                self.status[p.id] = msg
                if let i = self.pairs.firstIndex(where: { $0.id == p.id }) { self.pairs[i].lastRun = Date() }
            }
        }
    }

    func choose(_ title: String, start: String?) -> String? {
        let o = NSOpenPanel()
        o.canChooseDirectories = true; o.canChooseFiles = false; o.canCreateDirectories = true; o.message = title
        if let s = start { o.directoryURL = URL(fileURLWithPath: s) }
        NSApp.activate(ignoringOtherApps: true)
        return o.runModal() == .OK ? o.url?.path : nil
    }

    func addPair() {
        guard let l = choose("Ordner A (z. B. in iCloud Drive)", start: Self.iCloudDrive),
              let r = choose("Ordner B (z. B. in OneDrive)", start: Self.oneDrive ?? NSHomeDirectory()) else { return }
        guard l != r else { return }
        pairs.append(SyncPair(left: l, right: r))
        run(pairs.last!)
    }
}

struct SyncEngine {
    let pair: SyncPair
    let progress: (String) -> Void
    let fm = FileManager.default

    var stateURL: URL { SyncModel.dir.appendingPathComponent("sync-\(pair.id.uuidString).json") }

    func scan(_ root: String) -> [String: FileMeta]? {
        guard fm.fileExists(atPath: root) else { return nil }
        var out: [String: FileMeta] = [:]
        let rootURL = URL(fileURLWithPath: root)
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isHiddenKey]
        guard let en = fm.enumerator(at: rootURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return nil }
        for case let u as URL in en {
            let name = u.lastPathComponent
            if name == SyncModel.trash || name == "_Versionen" { en.skipDescendants(); continue }
            if name.hasSuffix(".icloud") || name == ".DS_Store" || name.hasPrefix("~$") { continue }
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isDirectory != true else { continue }
            let rel = String(u.path.dropFirst(rootURL.path.count + 1))
            out[rel] = FileMeta(size: Int64(v.fileSize ?? 0), mtime: (v.contentModificationDate ?? .distantPast).timeIntervalSince1970)
        }
        return out
    }

    @discardableResult
    func copy(_ rel: String, from: String, to: String) throws -> Int64 {
        let src = URL(fileURLWithPath: from).appendingPathComponent(rel)
        let dst = URL(fileURLWithPath: to).appendingPathComponent(rel)
        try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = dst.deletingLastPathComponent().appendingPathComponent(".~cs\(UUID().uuidString.prefix(8)).tmp")
        try fm.copyItem(at: src, to: tmp)
        if let d = (try? src.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
            try? fm.setAttributes([.modificationDate: d], ofItemAtPath: tmp.path)
        }
        if fm.fileExists(atPath: dst.path) { _ = try fm.replaceItemAt(dst, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: dst) }
        return Int64((try? src.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    func toTrash(_ rel: String, in root: String) {
        let src = URL(fileURLWithPath: root).appendingPathComponent(rel)
        let dst = URL(fileURLWithPath: root).appendingPathComponent(SyncModel.trash).appendingPathComponent(rel)
        try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: dst)
        try? fm.moveItem(at: src, to: dst)
    }

    func conflictName(_ rel: String) -> String {
        let u = URL(fileURLWithPath: rel)
        let ext = u.pathExtension
        let base = u.deletingPathExtension().path
        return base + " (Konflikt)" + (ext.isEmpty ? "" : "." + ext)
    }

    func run() -> String {
        guard let L = scan(pair.left) else { return "Ordner A fehlt" }
        guard let R = scan(pair.right) else { return "Ordner B fehlt" }
        var S: [String: PairState] = [:]
        if let d = try? Data(contentsOf: stateURL), let s = try? JSONDecoder().decode([String: PairState].self, from: d) { S = s }
        // Schutz: eine Seite plötzlich leer (z. B. nicht geladen) → nichts löschen
        if !S.isEmpty && (L.isEmpty || R.isEmpty) { return "Eine Seite ist leer – Sync angehalten" }
        var copied = 0, deleted = 0, conflicts = 0, failed = 0
        let keys = Set(L.keys).union(R.keys).union(S.keys).sorted()
        var n = 0
        var bytes: Int64 = 0
        let t0 = Date(); var lastReport = Date.distantPast
        for k in keys {
            n += 1
            if Date().timeIntervalSince(lastReport) > 0.5 {
                lastReport = Date()
                let secs = Date().timeIntervalSince(t0)
                let speed = secs > 1.5 && bytes > 0 ? String(format: " · %.1f MB/s", Double(bytes) / secs / 1_048_576) : ""
                progress("\(n)/\(keys.count)\(speed)")
            }
            let before = copied
            let l = L[k], r = R[k], s = S[k]
            do {
                switch (l, r) {
                case let (l?, r?):
                    if l.same(r) { continue }
                    let lc = s == nil || !l.same(s!.l), rc = s == nil || !r.same(s!.r)
                    if lc && !rc { try copy(k, from: pair.left, to: pair.right); copied += 1 }
                    else if rc && !lc { try copy(k, from: pair.right, to: pair.left); copied += 1 }
                    else {
                        // beide geändert: neuere gewinnt, ältere bleibt als Kopie
                        let leftNewer = l.mtime >= r.mtime
                        let older = leftNewer ? pair.right : pair.left
                        try? fm.copyItem(atPath: older + "/" + k, toPath: older + "/" + conflictName(k))
                        try copy(k, from: leftNewer ? pair.left : pair.right, to: older)
                        conflicts += 1; copied += 1
                    }
                case (_?, nil):
                    if s != nil { toTrash(k, in: pair.left); deleted += 1 } else { try copy(k, from: pair.left, to: pair.right); copied += 1 }
                case (nil, _?):
                    if s != nil { toTrash(k, in: pair.right); deleted += 1 } else { try copy(k, from: pair.right, to: pair.left); copied += 1 }
                default: break
                }
            } catch { failed += 1 }
            if copied > before, let sz = (L[k] ?? R[k])?.size { bytes += sz }
        }
        // neuen Stand merken
        if let L2 = scan(pair.left), let R2 = scan(pair.right) {
            var ns: [String: PairState] = [:]
            for (k, l) in L2 { if let r = R2[k], l.same(r) { ns[k] = PairState(l: l, r: r) } }
            if let d = try? JSONEncoder().encode(ns) { try? d.write(to: stateURL) }
        }
        var parts: [String] = []
        if copied > 0 { parts.append("\(copied) kopiert") }
        if deleted > 0 { parts.append("\(deleted) in \(SyncModel.trash)") }
        if conflicts > 0 { parts.append("\(conflicts) Konflikte") }
        if failed > 0 { parts.append("\(failed) Fehler") }
        return parts.isEmpty ? "Alles gleich" : parts.joined(separator: " · ")
    }
}

struct SyncView: View {
    @ObservedObject var m = SyncModel.shared
    var body: some View {
        VStack(spacing: 10) {
            if m.pairs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath.icloud").font(.system(size: 30)).foregroundStyle(.secondary)
                    Text("Noch kein Sync-Auftrag").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(.vertical, 16)
            } else {
                Section2 {
                    ForEach(Array(m.pairs.enumerated()), id: \.element.id) { i, p in
                        Row(last: i == m.pairs.count - 1) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(short(p.left) + "  ⇄  " + short(p.right)).lineLimit(1).truncationMode(.middle)
                                Text(m.status[p.id] ?? (p.lastRun.map { "Zuletzt " + $0.formatted(date: .omitted, time: .shortened) } ?? "")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if m.busy.contains(p.id) { ProgressView().controlSize(.small) }
                            Menu {
                                Button("Jetzt syncen") { m.run(p) }
                                Button("Ordner A im Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: p.left)) }
                                Button("Ordner B im Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: p.right)) }
                                Divider()
                                Button("Entfernen", role: .destructive) { m.pairs.removeAll { $0.id == p.id } }
                            } label: { Image(systemName: "ellipsis.circle") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                    }
                }
            }
            VStack(spacing: 4) {
                Toggle(m.homeList.isEmpty ? "Nur im Heim-WLAN" : "Nur im WLAN " + m.homeList.joined(separator: ", "), isOn: Binding(get: { m.onlyHome }, set: { m.onlyHome = $0; if $0 && m.homeList.isEmpty { m.rememberWifi() } }))
                    .toggleStyle(.switch)
                if m.onlyHome, let s = m.ssid, !m.homeList.contains(s) {
                    Button("„\(s)“ als Zuhause merken") { m.rememberWifi() }.buttonStyle(.link).font(.caption)
                }
            }.controlSize(.small)
            HStack(spacing: 8) {
                GlassButton(title: "Auftrag", symbol: "plus") { m.addPair() }
                GlassButton(title: "Doppelte", symbol: "doc.on.doc") { DupWindow.open() }
                GlassButton(title: "Alle syncen", symbol: "arrow.triangle.2.circlepath", prominent: true) { m.runAll() }.disabled(m.pairs.isEmpty)
            }
            Picker("Automatisch alle", selection: $m.interval) {
                Text("5 Min.").tag(5); Text("10 Min.").tag(10); Text("30 Min.").tag(30); Text("1 Std.").tag(60)
            }.pickerStyle(.segmented).controlSize(.small)
        }
    }
    func short(_ p: String) -> String {
        p.replacingOccurrences(of: SyncModel.iCloudDrive, with: "iCloud").replacingOccurrences(of: NSHomeDirectory() + "/Library/CloudStorage/", with: "").replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}
