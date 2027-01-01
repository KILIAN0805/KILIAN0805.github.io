import SwiftUI
import AppKit

/// Symbole der Seiten: Original (Web-App-Icon der Seite) und die Varianten icon-hell.png usw., wie unter Windows.
@MainActor
final class SiteIcons: ObservableObject {
    static let shared = SiteIcons()
    static let styles = ["standard", "hell", "dunkel", "transparent"]
    static let names = ["Original", "Hell", "Dunkel", "Transparent"]

    @AppStorage("iconStyle") var globalStyle = "standard" { willSet { objectWillChange.send() } }
    @Published private(set) var version = 0
    private var own: [String: String] = UserDefaults.standard.dictionary(forKey: "iconStyles") as? [String: String] ?? [:]
    private var cache: [String: NSImage] = [:]
    private var loading: Set<String> = []

    private let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Toolbox/Symbole", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private func key(_ url: String) -> String {
        url.lowercased().replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: #"[^a-z0-9]+"#, with: "_", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }
    private func file(_ url: String, _ style: String) -> URL { dir.appendingPathComponent(key(url) + (style == "standard" ? "" : "-" + style) + ".png") }

    func styleOf(_ url: String) -> String? { own[url] }

    func setStyle(_ url: String, _ style: String?) {
        own[url] = style
        if style != "eigen" { try? FileManager.default.removeItem(at: file(url, "eigen")) }
        UserDefaults.standard.set(own, forKey: "iconStyles")
        changed()
    }

    func setGlobal(_ s: String) { globalStyle = s; changed() }

    func pickCustom(_ url: String, name: String) {
        let p = NSOpenPanel()
        p.title = "Symbol für " + name
        p.allowedContentTypes = [.image]
        guard p.runModal() == .OK, let f = p.url, let img = NSImage(contentsOf: f), let png = Self.png(img) else { return }
        try? png.write(to: file(url, "eigen"))
        setStyle(url, "eigen")
    }

    func available(_ url: String) -> [String] { Self.styles.filter { FileManager.default.fileExists(atPath: file(url, $0).path) } }
    func hasCustom(_ url: String) -> Bool { FileManager.default.fileExists(atPath: file(url, "eigen").path) }

    func image(_ url: String, style: String? = nil) -> NSImage? {
        let st = style ?? own[url] ?? globalStyle
        let k = url + "|" + st
        if let i = cache[k] { return i }
        let img = NSImage(contentsOf: file(url, st)) ?? (st == "standard" ? nil : NSImage(contentsOf: file(url, "standard")))
        if let img { cache[k] = img }
        load(url)
        return img
    }

    private func changed() { cache.removeAll(); version += 1 }

    /// Höchstens einmal pro Woche neu laden, „force“ bei „Liste neu laden“.
    func load(_ url: String, force: Bool = false) {
        let f = file(url, "standard")
        let age = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { Date().timeIntervalSince($0) } ?? .infinity
        guard !loading.contains(url), force || age > 7 * 86400 else { return }
        loading.insert(url)
        Task {
            await fetch(url)
            loading.remove(url)
            changed()
        }
    }

    func reloadAll() { for l in SiteStore.shared.links { load(l.url, force: true) } }

    private func fetch(_ url: String) async {
        guard let page = URL(string: url.hasSuffix("/") ? url : url + "/") else { return }
        var cands: [URL] = []
        if let (d, _) = try? await URLSession.shared.data(from: page), let html = String(data: d, encoding: .utf8) {
            for tag in Self.matches(#"<link\b[^>]*>"#, html) {
                guard let href = Self.attr(tag, "href"), !href.hasPrefix("data:"), let u = URL(string: href, relativeTo: page) else { continue }
                let rel = Self.attr(tag, "rel") ?? ""
                if rel.localizedCaseInsensitiveContains("apple-touch-icon") { cands.insert(u, at: 0) }
                else if rel.lowercased() == "manifest" { cands += await manifestIcons(u) }
            }
        }
        for n in ["apple-touch-icon.png", "icon-192.png", "favicon.png"] { if let u = URL(string: n, relativeTo: page) { cands.append(u) } }
        var got: URL?
        for c in cands where await download(c, to: file(url, "standard")) { got = c; break }
        guard let got else { return }
        var dirs = [URL(string: "./", relativeTo: got)!.absoluteURL]
        if !dirs.contains(page) { dirs.append(page) }
        for st in Self.styles.dropFirst() {
            var ok = false
            for d in dirs { if let u = URL(string: "icon-\(st).png", relativeTo: d), await download(u, to: file(url, st)) { ok = true; break } }
            if !ok { try? FileManager.default.removeItem(at: file(url, st)) }
        }
    }

    private func download(_ u: URL, to f: URL) async -> Bool {
        guard let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200,
              let img = NSImage(data: d), let png = Self.png(img) else { return false }
        return (try? png.write(to: f)) != nil
    }

    private func manifestIcons(_ u: URL) async -> [URL] {
        guard let (d, _) = try? await URLSession.shared.data(from: u),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let icons = j["icons"] as? [[String: Any]] else { return [] }
        return icons.filter { !(($0["purpose"] as? String) ?? "").contains("maskable") }
            .sorted { Int(($0["sizes"] as? String ?? "").split(separator: "x").first ?? "") ?? 0 > Int(($1["sizes"] as? String ?? "").split(separator: "x").first ?? "") ?? 0 }
            .compactMap { ($0["src"] as? String).flatMap { URL(string: $0, relativeTo: u) } }
    }

    /// Auf 128 px bringen, nicht quadratische Bilder mittig einpassen
    static func png(_ img: NSImage) -> Data? {
        let s: CGFloat = 128
        let out = NSImage(size: NSSize(width: s, height: s))
        out.lockFocus()
        let sc = s / max(img.size.width, img.size.height, 1)
        let w = img.size.width * sc, h = img.size.height * sc
        img.draw(in: NSRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h))
        out.unlockFocus()
        guard let t = out.tiffRepresentation, let rep = NSBitmapImageRep(data: t) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    static func matches(_ p: String, _ s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: p, options: .caseInsensitive) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    static func attr(_ tag: String, _ name: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "\\b" + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)')"#, options: .caseInsensitive),
              let m = re.firstMatch(in: tag, range: NSRange(location: 0, length: (tag as NSString).length)) else { return nil }
        let r = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
        return (tag as NSString).substring(with: r).replacingOccurrences(of: "&amp;", with: "&")
    }
}

/// Menü für eine Seite: eigener Stil oder eigenes Bild.
struct SiteIconMenu: View {
    let link: SiteLink
    @ObservedObject private var ic = SiteIcons.shared
    var body: some View {
        let own = ic.styleOf(link.url)
        Button((own == nil ? "✓ " : "") + "Wie alle (" + (SiteIcons.names[SiteIcons.styles.firstIndex(of: ic.globalStyle) ?? 0]) + ")") { ic.setStyle(link.url, nil) }
        Divider()
        ForEach(Array(SiteIcons.styles.enumerated()), id: \.offset) { i, st in
            if ic.available(link.url).contains(st) {
                Button((own == st ? "✓ " : "") + SiteIcons.names[i]) { ic.setStyle(link.url, st) }
            }
        }
        if ic.hasCustom(link.url) { Button((own == "eigen" ? "✓ " : "") + "Eigenes Bild") { ic.setStyle(link.url, "eigen") } }
        Divider()
        Button("Eigenes Bild wählen …") { ic.pickCustom(link.url, name: link.name) }
    }
}
