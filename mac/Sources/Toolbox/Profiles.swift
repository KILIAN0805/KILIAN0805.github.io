import SwiftUI
import AppKit

/// Audio-Profil: läuft eine der Apps, gelten diese Geräte (z. B. „Zocken“: Headset für Ton und Mikro).
struct AudioProfile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name = "Neues Profil"
    var apps: [String] = []     // Namen der Apps, wie sie im Dock heißen
    var outUid = ""
    var inUid = ""
}

final class AudioProfiles: ObservableObject {
    static let shared = AudioProfiles()
    @Published var list: [AudioProfile] = [] { didSet { save() } }
    @Published private(set) var active: AudioProfile?
    private var prevOut: String?, prevIn: String?
    private var timer: Timer?

    init() {
        if let d = UserDefaults.standard.data(forKey: "audioProfiles"), let v = try? JSONDecoder().decode([AudioProfile].self, from: d) { list = v }
    }

    private func save() { if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: "audioProfiles") } }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.tick() }
    }

    /// Legt ein aktives Profil dieses Gerät fest? Dann wechselt die Prio-Liste nicht dazwischen.
    func holds(output: Bool) -> Bool {
        guard let p = active else { return false }
        let uid = output ? p.outUid : p.inUid
        return !uid.isEmpty && AudioModel.shared.dev(uid) != nil
    }

    private func tick() {
        let profiles = list.filter { !$0.apps.isEmpty }
        guard !profiles.isEmpty || active != nil else { return }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.localizedName?.lowercased() })
        let want = profiles.first { p in p.apps.contains { running.contains($0.lowercased()) } }
        if want?.id == active?.id { return }
        if let want { apply(want) } else { restore() }
    }

    private func apply(_ p: AudioProfile) {
        let a = AudioModel.shared
        if active == nil { prevOut = a.defaultOut; prevIn = a.defaultIn }
        active = p
        if !p.outUid.isEmpty { a.setDefault(p.outUid, output: true) }
        if !p.inUid.isEmpty { a.setDefault(p.inUid, output: false) }
    }

    private func restore() {
        let a = AudioModel.shared
        active = nil
        if let o = prevOut, a.dev(o) != nil { a.setDefault(o, output: true) }
        if let i = prevIn, a.dev(i) != nil { a.setDefault(i, output: false) }
        prevOut = nil; prevIn = nil
    }
}

struct ZProfilesSection: View {
    @ObservedObject private var p = AudioProfiles.shared
    @ObservedObject private var a = AudioModel.shared

    var body: some View {
        Section2(title: "Profile") {
            ForEach($p.list) { $prof in
                ProfileRow(prof: $prof, remove: { p.list.removeAll { $0.id == prof.id } })
            }
            ZAction(symbol: "plus", title: "Profil anlegen", sub: p.list.isEmpty ? "z. B. „Zocken“: Headset an, sobald ein Spiel läuft" : nil, last: true) {
                p.list.append(AudioProfile())
            }
        }
    }
}

struct ProfileRow: View {
    @Binding var prof: AudioProfile
    var remove: () -> Void
    @ObservedObject private var a = AudioModel.shared

    var outs: [AudioDev] { a.devices.filter(\.hasOutput) }
    var ins: [AudioDev] { a.devices.filter(\.hasInput) }

    var body: some View {
        Row {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("Name", text: $prof.name).textFieldStyle(.roundedBorder).frame(width: 160)
                    Spacer()
                    Button(role: .destructive, action: remove) { Image(systemName: "trash") }.buttonStyle(.borderless)
                }
                Picker("Ton", selection: $prof.outUid) {
                    Text("nicht ändern").tag("")
                    ForEach(outs) { Text(a.name($0.uid, $0.name)).tag($0.uid) }
                }
                Picker("Mikro", selection: $prof.inUid) {
                    Text("nicht ändern").tag("")
                    ForEach(ins) { Text(a.name($0.uid, $0.name)).tag($0.uid) }
                }
                appsLine
            }
        }
    }

    var appsLine: some View {
        HStack {
            Text(prof.apps.isEmpty ? "Keine App" : prof.apps.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            Menu("App") {
                ForEach(runningApps, id: \.self) { n in Button(n) { if !prof.apps.contains(n) { prof.apps.append(n) } } }
                if !prof.apps.isEmpty { Divider(); ForEach(prof.apps, id: \.self) { n in Button("„\(n)“ entfernen") { prof.apps.removeAll { $0 == n } } } }
            }
            .fixedSize()
        }
    }

    var runningApps: [String] {
        Array(Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName))).sorted()
    }
}
