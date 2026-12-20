import Foundation
import AppKit

/// Dateien an Aufgaben – gleiches Format wie Windows und Handy-Seite:
/// /files/{id}/meta {name,type,size,n} und /files/{id}/p/{i} als Base64-Teile.
extension TasksModel {
    static let maxFile = 20 * 1024 * 1024
    static let chunk = 3 * 1024 * 1024

    func localURL(_ id: String, _ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Aufgaben-Dateien/\(id)").appendingPathComponent(name)
    }

    @MainActor func openFile(_ f: [String: Any]) async -> String? {
        guard let id = f["id"] as? String else { return "Datei fehlt" }
        let name = f["name"] as? String ?? "Datei"
        if let mode = f["mode"] as? String, mode != "cloud" { return "\(name) liegt nur auf dem PC „\(f["pc"] as? String ?? "?")“" }
        let url = localURL(id, name)
        if !FileManager.default.fileExists(atPath: url.path) {
            status = "Lade \(name)…"
            guard let o = await getJSON("files/\(id)") as? [String: Any] else { status = ""; return "Datei ist noch nicht im Konto" }
            var parts: [String] = []
            if let a = o["p"] as? [String] { parts = a }
            else if let d = o["p"] as? [String: Any] { parts = d.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }.compactMap { d[$0] as? String } }
            var data = Data()
            for p in parts { guard let b = Data(base64Encoded: p) else { status = ""; return "Datei ist kaputt" }; data.append(b) }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url)
            } catch { status = ""; return error.localizedDescription }
            status = ""
        }
        NSWorkspace.shared.open(url)
        return nil
    }

    @MainActor func attachFiles(_ t: TaskItem) async {
        let o = NSOpenPanel(); o.allowsMultipleSelection = true; o.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard o.runModal() == .OK else { return }
        var item = tasks[t.id] ?? t
        for u in o.urls {
            guard let data = try? Data(contentsOf: u) else { continue }
            if data.count > Self.maxFile { status = "\(u.lastPathComponent) ist zu groß (max. 20 MB)"; continue }
            let id = String(format: "%llx", UInt64(Date().timeIntervalSince1970 * 1000)) + String(UUID().uuidString.prefix(6)).lowercased()
            let type = (try? u.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.preferredMIMEType ?? "application/octet-stream"
            status = "Lade \(u.lastPathComponent) hoch…"
            let n = max(1, (data.count + Self.chunk - 1) / Self.chunk)
            for i in 0..<n {
                let part = data.subdata(in: (i * Self.chunk)..<min(data.count, (i + 1) * Self.chunk))
                await put("files/\(id)/p/\(i)", part.base64EncodedString())
            }
            await put("files/\(id)/meta", ["name": u.lastPathComponent, "type": type, "size": data.count, "n": n])
            try? FileManager.default.createDirectory(at: localURL(id, u.lastPathComponent).deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: localURL(id, u.lastPathComponent))
            item.files.append(["id": id, "name": u.lastPathComponent, "type": type, "size": data.count])
        }
        status = ""
        write(item)
    }
}
