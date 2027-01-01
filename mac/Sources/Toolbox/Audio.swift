import SwiftUI
import AppKit
import CoreAudio
import AudioToolbox

struct AudioDev: Identifiable, Hashable {
    var id: String { uid }
    let objectID: AudioDeviceID
    let uid: String
    let name: String
    let hasOutput: Bool
    let hasInput: Bool
    let bluetooth: Bool
}

struct KnownDev: Codable, Hashable { var uid: String; var name: String }

enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func addr(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String {
        var a = addr(sel)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr, let v = value else { return "" }
        return v.takeRetainedValue() as String
    }

    static func hasStreams(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Bool {
        var a = addr(kAudioDevicePropertyStreams, scope)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr && size > 0
    }

    static func uint32(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var a = addr(sel, scope)
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func devices() -> [AudioDev] {
        var a = addr(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            let uid = string(id, kAudioDevicePropertyDeviceUID)
            guard !uid.isEmpty else { return nil }
            let t = uint32(id, kAudioDevicePropertyTransportType) ?? 0
            return AudioDev(objectID: id, uid: uid, name: string(id, kAudioObjectPropertyName),
                            hasOutput: hasStreams(id, kAudioObjectPropertyScopeOutput), hasInput: hasStreams(id, kAudioObjectPropertyScopeInput),
                            bluetooth: t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE)
        }
    }

    static func defaultDevice(output: Bool) -> AudioDeviceID? {
        uint32(system, output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice)
    }

    static func setDefault(_ id: AudioDeviceID, output: Bool) {
        var dev = id
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = addr(output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice)
        AudioObjectSetPropertyData(system, &a, 0, nil, size, &dev)
        if output {
            var s = addr(kAudioHardwarePropertyDefaultSystemOutputDevice)
            AudioObjectSetPropertyData(system, &s, 0, nil, size, &dev)
        }
    }

    static func volume(_ id: AudioDeviceID) -> Float? {
        var a = addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        var v: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func setVolume(_ id: AudioDeviceID, _ value: Float) {
        var a = addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        var v = Float32(max(0, min(1, value)))
        AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
    }

    static func muted(_ id: AudioDeviceID) -> Bool { (uint32(id, kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput) ?? 0) != 0 }

    static func setMuted(_ id: AudioDeviceID, _ on: Bool) {
        var a = addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput)
        var v: UInt32 = on ? 1 : 0
        AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v)
    }
}

/// Akku von Bluetooth-Geräten (AirPods usw.) aus system_profiler.
enum BTBattery {
    static func read() -> [String: String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = root["SPBluetoothDataType"] as? [[String: Any]] else { return [:] }
        var out: [String: String] = [:]
        for block in arr {
            for list in (block["device_connected"] as? [[String: Any]]) ?? [] {
                for (name, v) in list {
                    guard let d = v as? [String: Any] else { continue }
                    func pct(_ k: String) -> String? { (d[k] as? String).map { $0.replacingOccurrences(of: " ", with: "") } }
                    var parts: [String] = []
                    if let m = pct("device_batteryLevelMain") { parts.append(m) }
                    if let l = pct("device_batteryLevelLeft") { parts.append("L " + l) }
                    if let r = pct("device_batteryLevelRight") { parts.append("R " + r) }
                    if let c = pct("device_batteryLevelCase") { parts.append("Case " + c) }
                    if !parts.isEmpty { out[name] = parts.joined(separator: " · ") }
                }
            }
        }
        return out
    }
}

final class AudioModel: ObservableObject {
    static let shared = AudioModel()
    @Published var devices: [AudioDev] = []
    @Published var prioOut: [KnownDev] = [] { didSet { save() } }
    @Published var prioIn: [KnownDev] = [] { didSet { save() } }
    @Published var alias: [String: String] = [:] { didSet { save() } }
    @Published var defaultOut: String?
    @Published var defaultIn: String?
    @Published var volume: Float = 0.5
    @Published var micMuted = false
    @Published var battery: [String: String] = [:]
    @AppStorage("audioAsk") var ask = true
    @AppStorage("audioFallback") var fallback = true
    // Zuletzt verbundenes Gerät hat Vorrang; newestOnly: nur Geräte aus newestSet, sonst alle außer diesen
    @AppStorage("audioNewest") var newest = false
    @AppStorage("audioNewestOnly") var newestOnly = false
    @Published var newestSet: Set<String> = [] { didSet { UserDefaults.standard.set(Array(newestSet), forKey: "audioNewestSet") } }
    private var connectedAt: [String: Double] = [:]
    func allowed(_ uid: String) -> Bool { newestOnly ? newestSet.contains(uid) : !newestSet.contains(uid) }
    /// Standard für neue Geräte wechseln, ohne das ⚡ der bekannten zu ändern
    func setNewestOnly(_ only: Bool) {
        guard only != newestOnly else { return }
        let known = Set(prioOut.map(\.uid) + prioIn.map(\.uid))
        let boosted = known.filter(allowed)
        newestOnly = only
        newestSet = only ? boosted : known.subtracting(boosted)
    }
    private var known = Set<String>()
    private var timer: Timer?

    func start() {
        let d = UserDefaults.standard
        if let x = d.data(forKey: "prioOut"), let v = try? JSONDecoder().decode([KnownDev].self, from: x) { prioOut = v }
        if let x = d.data(forKey: "prioIn"), let v = try? JSONDecoder().decode([KnownDev].self, from: x) { prioIn = v }
        if let x = d.dictionary(forKey: "audioAlias") as? [String: String] { alias = x }
        newestSet = Set(d.stringArray(forKey: "audioNewestSet") ?? [])
        connectedAt = (d.dictionary(forKey: "audioConnectedAt") as? [String: Double]) ?? [:]
        refresh(initial: true)
        for sel in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice] {
            var a = CA.addr(sel)
            AudioObjectAddPropertyListenerBlock(CA.system, &a, DispatchQueue.main) { [weak self] _, _ in self?.refresh(initial: false) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 90, repeats: true) { [weak self] _ in self?.readBattery() }
        readBattery()
    }

    private func save() {
        let d = UserDefaults.standard
        if let x = try? JSONEncoder().encode(prioOut) { d.set(x, forKey: "prioOut") }
        if let x = try? JSONEncoder().encode(prioIn) { d.set(x, forKey: "prioIn") }
        d.set(alias, forKey: "audioAlias")
    }

    func readBattery() {
        DispatchQueue.global(qos: .utility).async {
            let b = BTBattery.read()
            DispatchQueue.main.async { self.battery = b }
        }
    }

    func name(_ uid: String, _ fallback: String) -> String { alias[uid] ?? fallback }
    func dev(_ uid: String) -> AudioDev? { devices.first { $0.uid == uid } }
    func batteryText(_ uid: String) -> String? {
        guard let d = dev(uid), d.bluetooth else { return nil }
        return battery[d.name] ?? battery.first { d.name.localizedCaseInsensitiveContains($0.key) || $0.key.localizedCaseInsensitiveContains(d.name) }?.value
    }

    func refresh(initial: Bool) {
        let before = Set(devices.map(\.uid))
        devices = CA.devices()
        let now = Set(devices.map(\.uid))
        for d in devices {
            if d.hasOutput, !prioOut.contains(where: { $0.uid == d.uid }) { prioOut.append(KnownDev(uid: d.uid, name: d.name)) }
            if d.hasInput, !prioIn.contains(where: { $0.uid == d.uid }) { prioIn.append(KnownDev(uid: d.uid, name: d.name)) }
        }
        let oldOut = defaultOut, oldIn = defaultIn
        defaultOut = CA.defaultDevice(output: true).flatMap { id in devices.first { $0.objectID == id }?.uid }
        defaultIn = CA.defaultDevice(output: false).flatMap { id in devices.first { $0.objectID == id }?.uid }
        if let o = defaultOut, let id = dev(o)?.objectID { volume = CA.volume(id) ?? volume }
        if let i = defaultIn, let id = dev(i)?.objectID { micMuted = CA.muted(id) }
        if initial { known = now; return }

        let fresh = now.subtracting(before)
        for uid in fresh { connectedAt[uid] = Date().timeIntervalSince1970 }
        if !fresh.isEmpty { UserDefaults.standard.set(connectedAt, forKey: "audioConnectedAt") }
        // Modus „zuletzt verbunden“: jedes neue erlaubte Gerät anbieten
        if newest {
            for uid in fresh where allowed(uid) {
                guard let d = dev(uid) else { continue }
                if d.hasOutput, defaultOut != uid { offerSwitch(uid, output: true) }
                if d.hasInput, defaultIn != uid { offerSwitch(uid, output: false) }
            }
        }
        // Neu verbunden und weiter oben in der Liste → fragen oder wechseln
        for uid in fresh where !newest {
            for output in [true, false] {
                let list = output ? prioOut : prioIn
                let cur = output ? defaultOut : defaultIn
                guard let pNew = list.firstIndex(where: { $0.uid == uid }) else { continue }
                let pCur = cur.flatMap { c in list.firstIndex { $0.uid == c } } ?? Int.max
                if pNew < pCur { offerSwitch(uid, output: output) }
            }
        }
        // Standard weg → nächstbestes
        if fallback {
            if let o = oldOut, !now.contains(o) { best(output: true) }
            if let i = oldIn, !now.contains(i) { best(output: false) }
        }
        if now.subtracting(before).contains(where: { dev($0)?.bluetooth == true }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.readBattery() }
        }
        known = now
    }

    func best(output: Bool) {
        if newest, let n = devices.filter({ (output ? $0.hasOutput : $0.hasInput) && allowed($0.uid) })
            .max(by: { (connectedAt[$0.uid] ?? 0) < (connectedAt[$1.uid] ?? 0) }) {
            setDefault(n.uid, output: output); return
        }
        let list = output ? prioOut : prioIn
        if let b = list.first(where: { k in devices.contains { $0.uid == k.uid && (output ? $0.hasOutput : $0.hasInput) } }) { setDefault(b.uid, output: output) }
    }

    func offerSwitch(_ uid: String, output: Bool) {
        guard let d = dev(uid) else { return }
        // ein aktives Profil (z. B. Headset beim Zocken) gewinnt
        if AudioProfiles.shared.holds(output: output) { return }
        if !ask { setDefault(uid, output: output); return }
        let a = NSAlert()
        a.messageText = "Zu „\(name(uid, d.name))“ wechseln?"
        a.informativeText = output ? "Wiedergabe" : "Aufnahme"
        a.addButton(withTitle: "Wechseln"); a.addButton(withTitle: "Nein")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn { setDefault(uid, output: output) }
    }

    func setDefault(_ uid: String, output: Bool) {
        guard let d = dev(uid) else { return }
        CA.setDefault(d.objectID, output: output)
        refresh(initial: false)
    }

    func setVolume(_ v: Float) {
        volume = v
        if let o = defaultOut, let id = dev(o)?.objectID { CA.setVolume(id, v) }
    }

    func toggleMic() {
        guard let i = defaultIn, let id = dev(i)?.objectID else { return }
        CA.setMuted(id, !CA.muted(id)); micMuted = CA.muted(id)
    }

    /// ⌃⌥M: Mikro stumm/an mit kurzer Einblendung
    func toggleMicWithHUD() {
        toggleMic()
        HUD.show(symbol: micMuted ? "mic.slash.fill" : "mic.fill", text: micMuted ? "Mikro aus" : "Mikro an")
    }

    func move(_ uid: String, output: Bool, by delta: Int) {
        var list = output ? prioOut : prioIn
        guard let i = list.firstIndex(where: { $0.uid == uid }) else { return }
        let j = max(0, min(list.count - 1, i + delta))
        let x = list.remove(at: i); list.insert(x, at: j)
        if output { prioOut = list } else { prioIn = list }
    }

    func remove(_ uid: String, output: Bool) {
        if output { prioOut.removeAll { $0.uid == uid } } else { prioIn.removeAll { $0.uid == uid } }
    }

    func rename(_ uid: String, current: String) {
        let a = NSAlert()
        a.messageText = "Umbenennen"
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24)); f.stringValue = current
        a.accessoryView = f
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Abbrechen")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let v = f.stringValue.trimmingCharacters(in: .whitespaces)
        if v.isEmpty { alias.removeValue(forKey: uid) } else { alias[uid] = v }
    }
}

struct AudioView: View {
    @ObservedObject var m = AudioModel.shared
    @State private var output = true

    var body: some View {
        let list = output ? m.prioOut : m.prioIn
        VStack(spacing: 10) {
            Picker("", selection: $output) {
                Text("Wiedergabe").tag(true); Text("Aufnahme").tag(false)
            }.pickerStyle(.segmented).labelsHidden()

            if output {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { Double(m.volume) }, set: { m.setVolume(Float($0)) }), in: 0...1)
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
            } else {
                Toggle(isOn: Binding(get: { m.micMuted }, set: { _ in m.toggleMic() })) {
                    Label("Mikro stumm", systemImage: m.micMuted ? "mic.slash.fill" : "mic.fill")
                }.toggleStyle(.switch)
            }

            if m.newest {
                Text("⚡ an: gewinnt, sobald es verbunden wird (das neueste zuerst). Ohne ⚡ zählt die Reihenfolge.")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section2(title: "Reihenfolge") {
                ForEach(Array(list.enumerated()), id: \.element.uid) { i, k in
                    let connected = m.dev(k.uid) != nil
                    let active = (output ? m.defaultOut : m.defaultIn) == k.uid
                    Row(last: i == list.count - 1) {
                        Text("\(i + 1)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.name(k.uid, k.name)).lineLimit(1).foregroundStyle(connected ? .primary : .secondary)
                            if let b = m.batteryText(k.uid) {
                                Label(b, systemImage: "battery.75percent").font(.caption).foregroundStyle(.secondary)
                            } else if !connected {
                                Text("Nicht verbunden").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                        Spacer()
                        if active { Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold) }
                        if m.newest {
                            let on = m.allowed(k.uid)
                            Button {
                                // die Menge hält je nach Einstellung Ausnahmen oder Auswahl – umdrehen passt für beide
                                if m.newestSet.contains(k.uid) { m.newestSet.remove(k.uid) } else { m.newestSet.insert(k.uid) }
                            } label: { Image(systemName: on ? "bolt.fill" : "bolt").foregroundStyle(on ? Color.accentColor : .secondary) }
                            .buttonStyle(.plain).help(on ? "Wird beim Verbinden vorgezogen" : "Wird nicht vorgezogen")
                        }
                        Menu {
                            Button("Verwenden") { m.setDefault(k.uid, output: output) }.disabled(!connected)
                            Button("Nach oben") { m.move(k.uid, output: output, by: -1) }.disabled(i == 0)
                            Button("Nach unten") { m.move(k.uid, output: output, by: 1) }.disabled(i == list.count - 1)
                            Button("Umbenennen…") { m.rename(k.uid, current: m.name(k.uid, k.name)) }
                            Divider()
                            Button("Aus der Liste entfernen", role: .destructive) { m.remove(k.uid, output: output) }
                        } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if connected { m.setDefault(k.uid, output: output) } }
                }
            }
            VStack(spacing: 4) {
                Toggle("Beim Verbinden fragen", isOn: $m.ask).toggleStyle(.switch)
                Toggle("Bei Trennung zum nächsten wechseln", isOn: $m.fallback).toggleStyle(.switch)
                Toggle("Zuletzt verbundenes Gerät hat Vorrang", isOn: $m.newest).toggleStyle(.switch)
                if m.newest {
                    Picker("Neue Geräte", selection: Binding(get: { m.newestOnly }, set: { m.setNewestOnly($0) })) {
                        Text("mit ⚡").tag(false); Text("ohne ⚡").tag(true)
                    }.pickerStyle(.segmented)
                }
            }.controlSize(.small)
        }
        .onAppear { m.readBattery() }
    }
}
