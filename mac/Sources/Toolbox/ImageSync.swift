import Foundation
import AppKit
import CryptoKit

/// Bilder eines Looks (Fotos, Hintergründe) verkleinert im Konto ablegen und auf anderen Macs wiederherstellen.
/// Gleiches Format wie unter Windows: /deskimg/{key}/meta {name,n} und /deskimg/{key}/p/{i}.
enum ImageSync {
    static let chunk = 3 * 1024 * 1024
    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Toolbox/Bilder")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func paths(_ c: DeskConfig) -> [String] {
        var p = [c.wallImage] + c.timeImages + c.widgets.filter { $0.type == "photo" }.map(\.text2)
        p = p.filter { !$0.isEmpty }
        return Array(Set(p))
    }

    static func key(_ path: String) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let s = "\(path.lowercased())|\((a[.size] as? NSNumber)?.intValue ?? 0)|\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        return Insecure.SHA1.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16).description
    }

    @MainActor static func prepare(_ cfg: inout DeskConfig) async {
        let t = TasksModel.shared
        guard t.signedIn else { return }
        var done = Set(UserDefaults.standard.stringArray(forKey: "deskImgUploaded") ?? [])
        for p in paths(cfg) {
            guard FileManager.default.fileExists(atPath: p), let k = key(p) else { continue }
            cfg.imageKeys[p] = k
            if done.contains(k) { continue }
            let isPhoto = cfg.widgets.contains { $0.text2 == p }
            guard let jpg = shrink(p, isPhoto ? 1400 : 2560) else { continue }
            let n = max(1, (jpg.count + chunk - 1) / chunk)
            for i in 0..<n { await t.put("deskimg/\(k)/p/\(i)", jpg.subdata(in: (i * chunk)..<min(jpg.count, (i + 1) * chunk)).base64EncodedString()) }
            await t.put("deskimg/\(k)/meta", ["name": URL(fileURLWithPath: p).lastPathComponent, "n": n, "t": Date().timeIntervalSince1970 * 1000])
            done.insert(k); UserDefaults.standard.set(Array(done), forKey: "deskImgUploaded")
        }
    }

    @MainActor static func resolve(_ cfg: inout DeskConfig) async {
        guard !cfg.imageKeys.isEmpty else { return }
        var map: [String: String] = [:]
        for p in paths(cfg) where !FileManager.default.fileExists(atPath: p) {
            guard let k = cfg.imageKeys[p] else { continue }
            let local = dir.appendingPathComponent(k + ".jpg")
            if !FileManager.default.fileExists(atPath: local.path) {
                guard let o = await TasksModel.shared.getJSON("deskimg/\(k)") as? [String: Any] else { continue }
                var parts: [String] = []
                if let a = o["p"] as? [String] { parts = a } else if let d = o["p"] as? [String: Any] { parts = d.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }.compactMap { d[$0] as? String } }
                var data = Data(); for s in parts { if let b = Data(base64Encoded: s) { data.append(b) } }
                guard !data.isEmpty, (try? data.write(to: local)) != nil else { continue }
            }
            map[p] = local.path; cfg.imageKeys[local.path] = k
        }
        if let v = map[cfg.wallImage] { cfg.wallImage = v }
        cfg.timeImages = cfg.timeImages.map { map[$0] ?? $0 }
        for i in cfg.widgets.indices where cfg.widgets[i].type == "photo" { if let v = map[cfg.widgets[i].text2] { cfg.widgets[i].text2 = v } }
    }

    static var lastCleanup = Date.distantPast

    /// Bilder im Konto löschen, die in keinem Look (Mac oder Windows) mehr vorkommen; frische (< 1 Tag) bleiben.
    @MainActor static func cleanup(_ snapshots: [String]) async {
        guard Date().timeIntervalSince(lastCleanup) > 3600 else { return }
        lastCleanup = Date()
        let t = TasksModel.shared
        guard t.signedIn, let tok = await t.token(), let url = URL(string: "\(t.root)/deskimg.json?shallow=true&auth=\(tok)"),
              let (d, _) = try? await URLSession.shared.data(from: url),
              let remote = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        var used = Set<String>()
        let block = try! NSRegularExpression(pattern: "\"[Ii]mageKeys\"\\s*:\\s*\\{([^}]*)\\}")
        let key = try! NSRegularExpression(pattern: "\"([0-9a-f]{16})\"")
        for s in snapshots {
            for b in block.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                guard let r = Range(b.range(at: 1), in: s) else { continue }
                let inner = String(s[r])
                for k in key.matches(in: inner, range: NSRange(inner.startIndex..., in: inner)) { if let kr = Range(k.range(at: 1), in: inner) { used.insert(String(inner[kr])) } }
            }
        }
        let dayAgo = (Date().timeIntervalSince1970 - 86400) * 1000
        var uploaded = Set(UserDefaults.standard.stringArray(forKey: "deskImgUploaded") ?? [])
        for k in remote.keys where !used.contains(k) {
            let meta = await t.getJSON("deskimg/\(k)/meta") as? [String: Any]
            if let ts = (meta?["t"] as? NSNumber)?.doubleValue, ts > dayAgo { continue }
            await t.put("deskimg/\(k)", NSNull()); uploaded.remove(k)
        }
        UserDefaults.standard.set(Array(uploaded), forKey: "deskImgUploaded")
    }

    static func shrink(_ path: String, _ maxSide: CGFloat) -> Data? {
        guard let img = NSImage(contentsOfFile: path), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let f = min(1, maxSide / CGFloat(max(cg.width, cg.height)))
        let w = max(1, Int(CGFloat(cg.width) * f)), h = max(1, Int(CGFloat(cg.height) * f))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: out).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }
}
