import Foundation
import AppKit
import CryptoKit

/// Updates für die Mac-Apps: liest apps/mac/mac-updates.json, lädt die neue Zip, prüft sie und tauscht die App aus.
final class MacUpdater: ObservableObject {
    static let shared = MacUpdater()
    @Published var status = ""
    @Published var available: String?
    private var busy = false
    private var timer: Timer?

    let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    /// interne Nummer (z. B. 3.0.0.1) – damit Korrekturen ohne neue sichtbare Version ankommen
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    var appName: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Toolbox" }
    var bundleURL: URL { Bundle.main.bundleURL }
    var translocated: Bool { bundleURL.path.contains("/AppTranslocation/") }

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { Task { await self.check(install: true) } }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in Task { await self.check(install: true) } }
    }

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }
        return false
    }

    @MainActor func check(install: Bool) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        status = "Suche nach Updates…"
        guard let url = URL(string: "https://kilian0805.github.io/apps/mac/mac-updates.json?t=\(Int(Date().timeIntervalSince1970))"),
              let (d, _) = try? await URLSession.shared.data(from: url),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let ver = o["version"] as? String,
              let apps = o["apps"] as? [String: Any], let me = apps[appName] as? [String: Any],
              let zip = me["url"] as? String, let sha = me["sha256"] as? String else { status = "Update-Check fehlgeschlagen"; return }
        guard Self.newer(ver, than: Self.newer(build, than: current) ? build : current) else { status = "Aktuell (\(current))"; available = nil; return }
        available = current
        if translocated { status = "Update \(ver) da – zieh die App erst in den Programme-Ordner"; return }
        guard install else { status = "Update \(ver) verfügbar"; return }
        status = "Lade \(ver)…"
        do { try await installUpdate(zip: zip, sha: sha) } catch { status = "Update fehlgeschlagen: \(error.localizedDescription)" }
    }

    private func installUpdate(zip: String, sha: String) async throws {
        guard let u = URL(string: zip) else { throw URLError(.badURL) }
        let (file, _) = try await URLSession.shared.download(from: u)
        let data = try Data(contentsOf: file)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash.lowercased() == sha.lowercased() else { throw NSError(domain: "upd", code: 1, userInfo: [NSLocalizedDescriptionKey: "Prüfsumme passt nicht"]) }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("k0805-upd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let z = tmp.appendingPathComponent("a.zip"); try data.write(to: z)
        let unzip = Process(); unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); unzip.arguments = ["-x", "-k", z.path, tmp.path]
        try unzip.run(); unzip.waitUntilExit()
        let newApp = tmp.appendingPathComponent(appName + ".app")
        guard FileManager.default.fileExists(atPath: newApp.path) else { throw NSError(domain: "upd", code: 2, userInfo: [NSLocalizedDescriptionKey: "Zip ist kaputt"]) }
        guard FileManager.default.isWritableFile(atPath: bundleURL.deletingLastPathComponent().path) else {
            throw NSError(domain: "upd", code: 3, userInfo: [NSLocalizedDescriptionKey: "Keine Schreibrechte im App-Ordner"])
        }
        // Nach dem Beenden austauschen und neu starten
        let pid = ProcessInfo.processInfo.processIdentifier
        let target = bundleURL.path
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.3; done
        rm -rf "\(target)"
        mv "\(newApp.path)" "\(target)"
        xattr -dr com.apple.quarantine "\(target)" 2>/dev/null
        open "\(target)"
        rm -rf "\(tmp.path)"
        """
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", script]
        try p.run()
        await MainActor.run { status = "Wird aktualisiert…"; NSApp.terminate(nil) }
    }
}
