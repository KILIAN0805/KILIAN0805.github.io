import SwiftUI
import AppKit
import CryptoKit

/// Einstellungen über das Aufgaben-Konto sichern (/aufgaben/{uid}/backup/mac-…) und zurückholen.
/// Ohne Anmeldungen, Passwörter und Messverläufe.
final class MacBackup: ObservableObject {
    static let shared = MacBackup()
    @Published var status = ""
    private var timer: Timer?

    // Anmeldungen und Geräte-Kennungen bleiben auf jedem Gerät seine eigenen
    static let localKeys: Set<String> = ["fbRefresh", "fbUid", "fbEmail", "famGuestUid", "famGuestRefresh", "famId", "famBy", "famDeviceId", "famCodes",
                                         "fritzCert", "didFirstRun", "lastBackup", "backupHash", "calHashes", "deskImgUploaded", "audioConnectedAt", "pendingRestore"]
    static let ownPrefixes = ["lag", "audio", "prio", "sync", "clean", "desk", "tasks", "show", "own_", "win", "tab", "fam", "timetable", "site", "link", "rem", "cal", "widget", "palette", "search"]

    static var pcId: String { "mac-" + Family.deviceId.replacingOccurrences(of: "mac-", with: "") }

    init() { refreshStatus() }

    func refreshStatus() {
        let t = UserDefaults.standard.double(forKey: "lastBackup")
        status = t > 0 ? "Zuletzt gesichert " + Date(timeIntervalSince1970: t).formatted(date: .abbreviated, time: .shortened) + " · automatisch, sobald sich etwas ändert" : "Noch nicht gesichert"
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in Task { await self?.backup(force: false) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { Task { await self.backup(force: false) } }
    }

    /// Nur einfache Werte mitnehmen; Data als Base64.
    static func collect() -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in UserDefaults.standard.dictionaryRepresentation() where !localKeys.contains(k) && ownPrefixes.contains(where: { k.hasPrefix($0) }) {
            if let d = v as? Data { out[k] = ["data": d.base64EncodedString()] }
            else if JSONSerialization.isValidJSONObject([v]) { out[k] = ["v": v] }
        }
        return out
    }

    @MainActor func backup(force: Bool) async {
        let tm = TasksModel.shared
        guard tm.signedIn else { status = "Geht mit dem Aufgaben-Konto: im Aufgaben-Tab anmelden."; return }
        let prefs = Self.collect()
        let data = (try? JSONSerialization.data(withJSONObject: prefs, options: [.sortedKeys])) ?? Data()
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if !force, hash == UserDefaults.standard.string(forKey: "backupHash") { return }
        status = "Sichere …"
        let now = ISO8601DateFormatter().string(from: Date())
        let name = Host.current().localizedName ?? "Mac"
        await tm.put("backup/\(Self.pcId)", ["name": name, "t": now, "os": "mac", "prefs": prefs])
        await tm.put("backupinfo/\(Self.pcId)", ["name": name, "t": now, "os": "mac"])
        UserDefaults.standard.set(hash, forKey: "backupHash")
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastBackup")
        refreshStatus()
    }

    @MainActor func pickAndRestore() async {
        let tm = TasksModel.shared
        guard tm.signedIn else { status = "Geht mit dem Aufgaben-Konto."; return }
        guard let all = await tm.getJSON("backupinfo") as? [String: Any] else { status = "Keine Sicherung gefunden"; return }
        // nur Mac-Sicherungen: Windows-Einstellungen passen hier nicht
        let list = all.compactMap { k, v -> (String, String, String)? in
            guard let d = v as? [String: Any], d["os"] as? String == "mac" else { return nil }
            return (k, d["name"] as? String ?? k, d["t"] as? String ?? "")
        }.sorted { $0.2 > $1.2 }
        guard !list.isEmpty else { status = "Keine Mac-Sicherung gefunden"; return }
        let menu = NSMenu()
        var chosen: String?
        for e in list {
            let t = ISO8601DateFormatter().date(from: e.2)?.formatted(date: .abbreviated, time: .shortened) ?? e.2
            let item = NSMenuItem(title: e.1 + (e.0 == Self.pcId ? " (dieser Mac)" : "") + " · " + t, action: #selector(MenuTarget.pick(_:)), keyEquivalent: "")
            item.representedObject = e.0; item.target = MenuTarget.shared
            menu.addItem(item)
        }
        MenuTarget.shared.onPick = { chosen = $0 }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        guard let id = chosen else { return }
        let a = NSAlert(); a.messageText = "Einstellungen übernehmen?"; a.informativeText = "Die App startet dafür neu. Deine Anmeldungen bleiben, wie sie sind."
        a.addButton(withTitle: "Übernehmen"); a.addButton(withTitle: "Abbrechen")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        status = "Lade …"
        guard let d = await tm.getJSON("backup/\(id)") as? [String: Any], let prefs = d["prefs"] as? [String: Any] else { status = "Die Sicherung ließ sich nicht laden."; return }
        UserDefaults.standard.set(prefs, forKey: "pendingRestore")
        Self.relaunch()
    }

    /// Beim Start: bereitgelegte Sicherung einspielen, bevor ein Teil seine Einstellungen liest.
    static func applyPending() {
        guard let prefs = UserDefaults.standard.dictionary(forKey: "pendingRestore") else { return }
        UserDefaults.standard.removeObject(forKey: "pendingRestore")
        for (k, v) in prefs where !localKeys.contains(k) && ownPrefixes.contains(where: { k.hasPrefix($0) }) {
            guard let w = v as? [String: Any] else { continue }
            if let b = w["data"] as? String, let d = Data(base64Encoded: b) { UserDefaults.standard.set(d, forKey: k) }
            else if let x = w["v"] { UserDefaults.standard.set(x, forKey: k) }
        }
    }

    static func relaunch() {
        let url = Bundle.main.bundleURL
        let cfg = NSWorkspace.OpenConfiguration(); cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in DispatchQueue.main.async { NSApp.terminate(nil) } }
    }
}

final class MenuTarget: NSObject {
    static let shared = MenuTarget()
    var onPick: ((String) -> Void)?
    @objc func pick(_ sender: NSMenuItem) { if let id = sender.representedObject as? String { onPick?(id) } }
}
