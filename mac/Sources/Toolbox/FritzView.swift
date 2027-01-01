import SwiftUI
import AppKit

struct FritzView: View {
    @ObservedObject private var f = Fritz.shared
    @ObservedObject private var fam = Family.shared
    @State private var tab = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !fam.visible {
                Text("Die FRITZ!Box gibt's erst, wenn dieses Gerät im Familien-Netz ist (mit Code beitreten) oder du in Aufgaben angemeldet bist.").foregroundStyle(.secondary)
            } else if !f.shared && !f.hasLogin {
                FritzLoginView()
            } else {
                Picker("", selection: $tab) {
                    Text("Leitung").tag(0); Text("WLAN").tag(1); Text("Geräte").tag(2); Text("Mesh").tag(3); Text("Ereignisse").tag(4); Text("Box").tag(5)
                }
                .pickerStyle(.segmented).labelsHidden()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch tab {
                        case 1: FritzWlanTab()
                        case 2: FritzHostsTab()
                        case 3: FritzMeshTab()
                        case 4: FritzEventsTab()
                        case 5: FritzBoxTab()
                        default: FritzLineTab()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(footer).font(.caption).foregroundStyle(f.error.isEmpty ? Color.secondary : AppleColor.red)
            }
        }
        .padding(18)
        .frame(minWidth: 600, minHeight: 520)
    }

    var footer: String {
        if !f.error.isEmpty { return f.error }
        let t = f.last.map { "Stand " + $0.t.formatted(date: .omitted, time: .standard) } ?? "Verbinde …"
        return f.shared ? "FRITZ!Box " + (fam.familyOf.isEmpty ? "aus dem Familien-Netz" : "von \(fam.familyOf)") + " · " + t : t + " · Benutzer „\(f.userName)“"
    }
}

struct KV: View {
    var k: String; var v: String; var color: Color? = nil; var last = false
    var body: some View { Row(last: last) { Text(k).foregroundStyle(.secondary); Spacer(); Text(v).foregroundStyle(color ?? .primary).multilineTextAlignment(.trailing) } }
}

func mbit(_ bps: Int64) -> String { bps < 0 ? "–" : String(format: bps < 10_000_000 ? "%.1f Mbit/s" : "%.0f Mbit/s", Double(bps) / 1e6) }
func db(_ t: Int) -> String { t < 0 ? "–" : String(format: "%.1f dB", Double(t) / 10) }

struct FritzLineTab: View {
    @ObservedObject private var f = Fritz.shared
    var body: some View {
        if let s = f.last {
            Section2(title: "Auslastung (ganzes Haus)") {
                KV(k: "Download gerade", v: mbit(s.useDown) + (s.usePct >= 0 ? " von \(mbit(s.syncDown)) (\(Int(s.usePct)) %)" : ""), color: s.usePct >= 85 ? AppleColor.red : s.usePct >= 60 ? AppleColor.orange : nil)
                KV(k: "Upload gerade", v: mbit(s.useUp) + (s.usePctUp >= 0 ? " von \(mbit(s.syncUp)) (\(Int(s.usePctUp)) %)" : ""), color: s.usePctUp >= 85 ? AppleColor.red : nil, last: true)
            }
            Section2(title: "Leitung") {
                KV(k: "Status", v: s.link == "Up" ? "verbunden" : s.link.isEmpty ? "–" : s.link)
                KV(k: "Geschwindigkeit", v: "↓ \(mbit(s.syncDown))   ↑ \(mbit(s.syncUp))")
                if s.uptime >= 0 { KV(k: "Verbunden seit", v: s.uptime >= 86400 ? "\(s.uptime / 86400) Tagen \(s.uptime % 86400 / 3600) Std." : "\(s.uptime / 3600) Std. \(s.uptime % 3600 / 60) Min.") }
                if s.noiseDown >= 0 { KV(k: "Störabstand ↓ / ↑", v: db(s.noiseDown) + " / " + db(s.noiseUp), color: s.noiseDown < 60 ? AppleColor.orange : nil) }
                KV(k: "Leitungsfehler seit Einwahl", v: s.crc >= 0 ? "\(s.crc) CRC · \(s.fec) korrigiert" : "–", last: true)
            }
        } else { Text(f.error.isEmpty ? "Warte auf die erste Antwort der FRITZ!Box …" : f.error).foregroundStyle(.secondary) }
    }
}

struct FritzWlanTab: View {
    @ObservedObject private var f = Fritz.shared
    @State private var msg = ""
    var body: some View {
        if f.wlans.isEmpty { Text("Lädt … (die FRITZ!Box wird jede Minute gefragt)").foregroundStyle(.secondary) }
        ForEach(f.wlans) { w in
            Section2(title: (w.guest ? "Gäste-WLAN" : "WLAN \(w.band)") + (w.ssid.isEmpty ? "" : " · \(w.ssid)")) {
                Row {
                    Text("Status").foregroundStyle(.secondary); Spacer()
                    Text(w.on ? "an" : "aus").foregroundStyle(w.on ? Color.primary : AppleColor.orange)
                    if !f.shared {
                        Button(w.on ? "Ausschalten" : "Einschalten") { confirm(w.on ? "WLAN \(w.band) ausschalten? Alle Geräte darin verlieren die Verbindung – auch dieser Mac, wenn er darin hängt." : nil) { await f.setWlan(w, !w.on) } }.buttonStyle(.borderless)
                    }
                }
                Row {
                    Text("Kanal").foregroundStyle(.secondary); Spacer()
                    Text(w.channel > 0 ? String(w.channel) : "–")
                    let chans = w.channels.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Int($0) }
                    if !f.shared && !chans.isEmpty {
                        Menu("Ändern") {
                            ForEach(chans, id: \.self) { c in
                                Button("Kanal \(c)" + (c == w.channel ? " (jetzt)" : "")) { confirm("Kanal \(c) fest einstellen? Die automatische Kanalwahl ist dann aus – zurück geht's in der FRITZ!Box unter WLAN → Funkkanal.") { await f.setChannel(w, c) } }
                            }
                        }.fixedSize()
                    }
                }
                KV(k: "Verbundene Geräte", v: w.clients >= 0 ? String(w.clients) : "–", last: true)
            }
        }
        if !msg.isEmpty { Text(msg).foregroundStyle(AppleColor.red) }
    }
    func confirm(_ q: String?, _ run: @escaping () async -> String?) {
        if let q {
            let a = NSAlert(); a.messageText = q; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Abbrechen")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        Task { msg = await run() ?? "" }
    }
}

struct FritzHostsTab: View {
    @ObservedObject private var f = Fritz.shared
    @State private var msg = ""
    var body: some View {
        let on = f.hosts.filter(\.active)
        Section2(title: "Gerade im Netz (\(on.count))") {
            ForEach(Array(on.enumerated()), id: \.element.id) { i, h in hostRow(h, last: i == on.count - 1) }
        }
        if !msg.isEmpty { Text(msg).foregroundStyle(AppleColor.red) }
        let off = f.hosts.filter { !$0.active && $0.iface == "LAN" && !$0.mac.isEmpty }
        if !f.shared && !off.isEmpty {
            Section2(title: "Aufwecken (ausgeschaltete LAN-Geräte)") {
                ForEach(Array(off.prefix(15).enumerated()), id: \.element.id) { i, h in
                    Row(last: i == min(off.count, 15) - 1) { Text(h.name.isEmpty ? h.mac : h.name); Spacer(); Button("Aufwecken") { Task { msg = await f.wake(h.mac) ?? "" } }.buttonStyle(.borderless) }
                }
            }
        }
        Color.clear.frame(height: 1).task { await f.loadHosts() }
    }
    func hostRow(_ h: Fritz.Host, last: Bool) -> some View {
        Row(last: last) {
            VStack(alignment: .leading, spacing: 1) {
                Text(h.name.isEmpty ? h.mac : h.name)
                Text((h.blocked ? "Internet gesperrt · " : "") + h.iface + (h.speed > 0 ? " · \(h.speed) Mbit/s" : "") + " · " + h.ip).font(.caption).foregroundStyle(h.blocked ? AppleColor.red : .secondary)
            }
            Spacer()
            if !f.shared && !h.mac.isEmpty {
                Menu("…") {
                    Button("Umbenennen …") { if let n = LagWindows.ask("Name für \(h.name)", h.name), !n.isEmpty { Task { msg = await f.rename(h.mac, n) ?? ""; await f.loadHosts() } } }
                    Button(h.blocked ? "Internet wieder freigeben" : "Internet sperren") { Task { msg = await f.block(h.ip, !h.blocked) ?? ""; await f.loadHosts() } }
                    if h.iface == "LAN" { Button("Aufwecken (Wake-on-LAN)") { Task { msg = await f.wake(h.mac) ?? "" } } }
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
        }
    }
}

struct FritzMeshTab: View {
    @ObservedObject private var f = Fritz.shared
    var body: some View {
        Section2(title: "Mesh: FRITZ!Box, Repeater, Powerline") {
            if f.mesh.isEmpty { Row(last: true) { Text("Keine Mesh-Verbindungen gefunden. Powerline-Adapter, die nicht von AVM sind, tauchen hier nicht auf.").foregroundStyle(.secondary) } }
            ForEach(Array(f.mesh.sorted { $0.down < $1.down }.enumerated()), id: \.element.id) { i, l in
                KV(k: "\(l.a) ↔ \(l.b)", v: "\(l.kind) · ↓ \(l.down) ↑ \(l.up) Mbit/s" + (l.maxDown > 0 ? " · möglich \(l.maxDown)" : ""), color: l.weak ? AppleColor.red : nil, last: i == f.mesh.count - 1)
            }
        }
        if let w = f.weakLink() { Text("Die \(w.kind)-Strecke \(w.a) ↔ \(w.b) ist gerade langsam. Bei Powerline: direkt in die Wand stecken, weg von Netzteilen.").foregroundStyle(AppleColor.red) }
    }
}

struct FritzEventsTab: View {
    @ObservedObject private var f = Fritz.shared
    var body: some View {
        Section2(title: "Ereignisse") {
            if f.events.isEmpty { Row(last: true) { Text("Noch nichts passiert. Hier landen Neueinwahlen, DSL-Abbrüche und Leitungsfehler.").foregroundStyle(.secondary) } }
            ForEach(Array(f.events.reversed().prefix(80).enumerated()), id: \.element.id) { i, e in
                KV(k: e.t.formatted(date: .abbreviated, time: .standard), v: e.text, last: i == min(f.events.count, 80) - 1)
            }
        }
    }
}

struct FritzBoxTab: View {
    @ObservedObject private var f = Fritz.shared
    @State private var msg = ""
    var body: some View {
        Section2(title: "FRITZ!Box") {
            KV(k: "Modell", v: f.model.isEmpty ? "–" : f.model)
            KV(k: "FRITZ!OS", v: f.firmware.isEmpty ? "–" : f.firmware)
            if !f.shared { KV(k: "Angemeldet als", v: f.userName) }
            KV(k: "Läuft seit", v: f.boxUptime < 0 ? "–" : f.boxUptime >= 86400 ? "\(f.boxUptime / 86400) Tagen" : "\(f.boxUptime / 3600) Std.", last: true)
        }
        if !f.shared {
            Section2(title: "Aktionen") {
                ZAction(symbol: "arrow.clockwise", title: "Internet neu verbinden", sub: "neue IP-Adresse, ca. 20 Sekunden offline") { run("Das Internet ist für alle im Haus ein paar Sekunden weg. Jetzt neu verbinden?") { await f.reconnect() } }
                ZAction(symbol: "power", title: "FRITZ!Box neu starten", sub: "2–3 Minuten kein Internet und kein WLAN") { run("Die FRITZ!Box startet neu. Für 2–3 Minuten gibt es im ganzen Haus kein Internet und kein WLAN. Wirklich?") { await f.reboot() } }
                ZAction(symbol: "rectangle.portrait.and.arrow.right", title: "Abmelden", sub: "Zugangsdaten von diesem Mac löschen", last: true) { f.forget() }
            }
            if !msg.isEmpty { Text(msg).foregroundStyle(AppleColor.red) }
        }
    }
    func run(_ q: String, _ act: @escaping () async -> String?) {
        let a = NSAlert(); a.messageText = q; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Abbrechen")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        Task { msg = await act() ?? "Erledigt" }
    }
}

struct FritzLoginView: View {
    @ObservedObject private var f = Fritz.shared
    @State private var user = ""
    @State private var pw = ""
    @State private var show = false
    @State private var msg = ""
    @State private var busy = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("FRITZ!Box verbinden").font(.title2.weight(.bold))
            Text("Damit sieht der Lag-Monitor, was die FRITZ!Box misst: Auslastung des ganzen Hauses, DSL-Abbrüche, Leitungsfehler, WLAN und Mesh.").foregroundStyle(.secondary)
            Text("Wichtig: In der FRITZ!Box unter Heimnetz → Netzwerk → Netzwerkeinstellungen muss „Zugriff für Anwendungen zulassen“ an sein. Der Benutzer braucht die Berechtigung „FRITZ!Box Einstellungen“.").font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("Benutzername (leer, wenn nur Passwort)", text: $user).textFieldStyle(.roundedBorder).frame(width: 280)
                if !f.users.isEmpty {
                    Menu { ForEach(f.users, id: \.self) { u in Button(u) { user = u } } } label: { Image(systemName: "chevron.down") }.menuStyle(.borderlessButton).fixedSize()
                }
            }
            HStack {
                Group { if show { TextField("Passwort", text: $pw) } else { SecureField("Passwort", text: $pw) } }.textFieldStyle(.roundedBorder).frame(width: 280)
                Button { show.toggle() } label: { Image(systemName: show ? "eye.slash" : "eye") }.buttonStyle(.borderless).help("Passwort anzeigen")
            }
            HStack {
                GlassButton(title: busy ? "Prüfe …" : "Verbinden", prominent: true) {
                    busy = true
                    Task { let e = await f.login(user: user.trimmingCharacters(in: .whitespaces), password: pw); busy = false; pw = ""; msg = e ?? "" }
                }.disabled(busy || pw.isEmpty)
                Text(msg).foregroundStyle(AppleColor.red)
            }
            Text("Gespeichert wird im Schlüsselbund dieses Macs, nirgendwo sonst.").font(.caption).foregroundStyle(.secondary)
        }
        .task { await f.loadUsers(); if user.isEmpty { user = f.lastUser } }
    }
}
