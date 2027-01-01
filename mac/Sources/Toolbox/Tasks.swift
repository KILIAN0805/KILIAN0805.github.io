import SwiftUI
import AppKit

struct TaskItem: Identifiable, Equatable {
    var id: String
    var fach = "", text = "", due = "", note = ""
    var art = 0, rep = 0
    var remind: Double = 0, upd: Double = 0
    var done = false, del = false, star = false, cal = true
    var subs: [[String: Any]] = []
    var files: [[String: Any]] = []

    static func == (a: TaskItem, b: TaskItem) -> Bool { a.id == b.id && a.upd == b.upd && a.done == b.done && a.text == b.text && a.due == b.due }

    init(id: String = String(format: "%llx", UInt64(Date().timeIntervalSince1970 * 1000)) + String(UUID().uuidString.prefix(6)).lowercased()) { self.id = id }

    init(id: String, dict d: [String: Any]) {
        self.id = id
        fach = d["fach"] as? String ?? ""; text = d["text"] as? String ?? ""; due = d["due"] as? String ?? ""; note = d["note"] as? String ?? ""
        art = (d["art"] as? NSNumber)?.intValue ?? 0; rep = (d["rep"] as? NSNumber)?.intValue ?? 0
        remind = (d["remind"] as? NSNumber)?.doubleValue ?? 0; upd = (d["upd"] as? NSNumber)?.doubleValue ?? 0
        done = d["done"] as? Bool ?? false; del = d["del"] as? Bool ?? false; star = d["star"] as? Bool ?? false; cal = d["cal"] as? Bool ?? true
        subs = d["subs"] as? [[String: Any]] ?? []
        if let a = d["files"] as? [[String: Any]] { files = a }
        else if let o = d["files"] as? [String: Any] { files = o.values.compactMap { $0 as? [String: Any] } }
    }

    var dict: [String: Any] {
        ["fach": fach, "text": text, "due": due, "art": art, "remind": remind, "done": done, "subs": subs,
         "upd": upd, "del": del, "star": star, "cal": cal, "rep": rep, "note": note, "files": files]
    }

    var title: String { text.isEmpty ? fach : text }
    var dueDate: Date? {
        let p = due.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
    var days: Int? { dueDate.map { Calendar.current.dateComponents([.day], from: .today, to: $0).day ?? 0 } }
    var dueText: String {
        guard let d = dueDate, let n = days else { return "" }
        switch n {
        case ..<(-1): return "vor \(-n) Tagen"
        case -1: return "gestern"
        case 0: return "heute"
        case 1: return "morgen"
        case 2...6: return d.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "de_DE")))
        default: return d.formatted(.dateTime.weekday(.abbreviated).day().month(.twoDigits).locale(Locale(identifier: "de_DE")))
        }
    }
    var color: Color { AppleColor.palette[max(0, min(AppleColor.palette.count - 1, art))] }

    static func ymd(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }

    /// Wiederholen: nächstes Datum statt erledigt
    mutating func advance() {
        guard let base = dueDate else { done = true; return }
        var n = base
        repeat {
            switch rep {
            case 1: n = Calendar.current.date(byAdding: .day, value: 1, to: n)!
            case 2: n = Calendar.current.date(byAdding: .day, value: 7, to: n)!
            case 3: n = Calendar.current.date(byAdding: .month, value: 1, to: n)!
            default: n = Calendar.current.date(byAdding: .year, value: 1, to: n)!
            }
        } while n < .today
        if remind > 0 { remind += n.timeIntervalSince(base) * 1000 }
        due = TaskItem.ymd(n); done = false
    }
}

/// Schnelleingabe wie unter Windows: "Bio lernen Freitag 15 Uhr #Schule !"
enum QuickParse {
    struct Result { var text = "", cat = "", due: Date?, hour: Int?, minute = 0, star = false, rep = 0 }

    static func parse(_ input: String, cats: [String]) -> Result {
        var r = Result()
        var s = " " + input.trimmingCharacters(in: .whitespaces) + " "
        let today = Date.today
        func take(_ pattern: String, _ use: ([String]) -> Bool) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return }
            let groups = (0..<m.numberOfRanges).map { i -> String in
                guard let rg = Range(m.range(at: i), in: s) else { return "" }
                return String(s[rg])
            }
            if use(groups), let rg = Range(m.range, in: s) { s.replaceSubrange(rg, with: " ") }
        }
        func add(_ d: Int) -> Date { Calendar.current.date(byAdding: .day, value: d, to: today)! }
        take(#"(?<=\s)!+(?=\s)|(?<=\S)!+(?=\s*$)"#) { _ in r.star = true; return true }
        take(#"\s(jeden\s+tag|täglich)(?=\s)"#) { _ in r.rep = 1; return true }
        take(#"\s(jede\s+woche|wöchentlich)(?=\s)"#) { _ in r.rep = 2; return true }
        take(#"\s(jeden\s+monat|monatlich)(?=\s)"#) { _ in r.rep = 3; return true }
        take(#"\s(um\s+)?([01]?\d|2[0-3])([:.]([0-5]\d))?\s*(uhr|h)(?=\s)"#) { g in r.hour = Int(g[2]); r.minute = Int(g[4]) ?? 0; return true }
        if r.hour == nil { take(#"\s(um\s+)?([01]?\d|2[0-3]):([0-5]\d)(?=\s)"#) { g in r.hour = Int(g[2]); r.minute = Int(g[3]) ?? 0; return true } }
        take(#"\s(am\s+)?(\d{1,2})\.(\d{1,2})\.((\d{4}|\d{2})(?=\s))?"#) { g in
            var y = Int(g[5]) ?? Calendar.current.component(.year, from: today); if y < 100 { y += 2000 }
            guard var d = Calendar.current.date(from: DateComponents(year: y, month: Int(g[3]), day: Int(g[2]))) else { return false }
            if g[5].isEmpty && d < today { d = Calendar.current.date(byAdding: .year, value: 1, to: d)! }
            r.due = d; return true
        }
        if r.due == nil { take(#"\sübermorgen(?=\s)"#) { _ in r.due = add(2); return true } }
        if r.due == nil { take(#"\smorgen(?=\s)"#) { _ in r.due = add(1); return true } }
        if r.due == nil { take(#"\sheute(?=\s)"#) { _ in r.due = add(0); return true } }
        if r.due == nil { take(#"\sin\s+(\d+)\s+(tag|tagen|woche|wochen)(?=\s)"#) { g in let n = Int(g[1]) ?? 1; r.due = add(g[2].lowercased().hasPrefix("tag") ? n : 7 * n); return true } }
        if r.due == nil { take(#"\snächste\s+woche(?=\s)"#) { _ in let wd = Calendar.current.component(.weekday, from: today); r.due = add(((9 - wd) % 7) == 0 ? 7 : (9 - wd) % 7); return true } }
        let days = ["sonntag", "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag"]
        if r.due == nil { take(#"\s(am\s+)?(sonntag|montag|dienstag|mittwoch|donnerstag|freitag|samstag)(?=\s)"#) { g in
            guard let i = days.firstIndex(of: g[2].lowercased()) else { return false }
            let wd = Calendar.current.component(.weekday, from: today) - 1
            var a = (i - wd + 7) % 7; if a == 0 { a = 7 }
            r.due = add(a); return true
        } }
        take(#"\s#(\S+)"#) { g in r.cat = cats.first { $0.lowercased() == g[1].lowercased() } ?? g[1]; return true }
        var rest = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Fächer aus dem Stundenplan zählen auch als Kategorie
        let known = cats + Timetable.shared.subjects.filter { s in !cats.contains { $0.lowercased() == s.lowercased() } }
        if r.cat.isEmpty, let first = rest.split(separator: " ").first, rest.contains(" "),
           let hit = known.first(where: { $0.lowercased() == first.lowercased() }) {
            r.cat = hit; rest = String(rest.dropFirst(first.count)).trimmingCharacters(in: .whitespaces)
        }
        // ohne Datum: bis zur nächsten Stunde dieses Fachs
        if r.due == nil, r.hour == nil, !r.cat.isEmpty, let next = Timetable.shared.nextLesson(r.cat) { r.due = next }
        if r.hour != nil && r.due == nil {
            let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
            r.due = (c.hour! * 60 + c.minute! < r.hour! * 60 + r.minute) ? add(0) : add(1)
        }
        r.text = rest.prefix(1).uppercased() + rest.dropFirst()
        return r
    }
}

/// Termin aus iCloud – die Windows-App legt sie im Konto ab.
struct CalEvent: Identifiable {
    var id: String { key }
    let uid, title, cal, color, start, end: String
    let allDay, rec: Bool
    var key: String { uid + "|" + String(start.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "T", with: "").replacingOccurrences(of: ":", with: "").prefix(12)) }
    var startDate: Date? { Self.fmt.date(from: start) }
    var endDate: Date? { Self.fmt.date(from: end) }
    var timeText: String {
        guard let d = startDate else { return "" }
        let day: String
        if Calendar.current.isDateInToday(d) { day = "heute" } else if Calendar.current.isDateInTomorrow(d) { day = "morgen" }
        else { day = d.formatted(.dateTime.weekday(.abbreviated).day().month(.twoDigits).locale(Locale(identifier: "de_DE"))) }
        return allDay ? day : day + " " + d.formatted(.dateTime.hour().minute().locale(Locale(identifier: "de_DE")))
    }
    var swiftColor: Color {
        let h = color.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard h.count >= 6, let v = UInt32(h.prefix(6), radix: 16) else { return .blue }
        return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd'T'HH:mm"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
}

/// Firebase-Konto (dasselbe wie auf Windows und der Handy-Seite).
final class TasksModel: ObservableObject {
    static let shared = TasksModel()
    @Published var tasks: [String: TaskItem] = [:]
    @Published var status = ""
    @Published var signedIn = false
    @Published var events: [CalEvent] = []
    @Published var hidden: [String] = []
    private var calUpd: Double = 0
    @AppStorage("showEvents") var showEvents = true
    @AppStorage("fbApiKey") var apiKey = "AIzaSyCxl_GVKhhYPM83mdsQDd64vT8qjWM0DMM"
    @AppStorage("fbDbUrl") var dbUrl = "https://aufgaben-snyc-default-rtdb.europe-west1.firebasedatabase.app"
    @AppStorage("fbEmail") var email = ""
    @AppStorage("fbUid") private var uid = ""
    @AppStorage("fbRefresh") private var refresh = ""
    @AppStorage("tasksWidget") var widget = false { didSet { DesktopWidget.shared.show(widget) } }
    private var idToken = "", tokenUntil = Date.distantPast
    private var timer: Timer?
    let cats = ["Privat", "Schule", "Einkaufen", "Ideen", "Termine", "Geburtstage", "Projekte"]

    func start() {
        signedIn = !refresh.isEmpty
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.pull() }
        pull()
        if widget { DesktopWidget.shared.show(true) }
    }

    var open: [TaskItem] {
        tasks.values.filter { !$0.del && !$0.done }.sorted {
            ($0.dueDate ?? .distantFuture, $0.star ? 0 : 1, $0.upd) < ($1.dueDate ?? .distantFuture, $1.star ? 0 : 1, $1.upd)
        }
    }

    private func post(_ url: String, json: [String: Any]? = nil, form: String? = nil) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        if let json { req.httpBody = try JSONSerialization.data(withJSONObject: json); req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let form { req.httpBody = form.data(using: .utf8); req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type") }
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    @MainActor func signIn(password: String) async -> String? {
        guard !apiKey.isEmpty, !dbUrl.isEmpty, !email.isEmpty, !password.isEmpty else { return "Alle Felder ausfüllen" }
        do {
            let d = try await post("https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=\(apiKey)",
                                   json: ["email": email, "password": password, "returnSecureToken": true])
            if let err = (d["error"] as? [String: Any])?["message"] as? String {
                return err.contains("INVALID") ? "E-Mail oder Passwort falsch" : err
            }
            idToken = d["idToken"] as? String ?? ""; refresh = d["refreshToken"] as? String ?? ""; uid = d["localId"] as? String ?? ""
            tokenUntil = Date().addingTimeInterval(3000)
            signedIn = true
            pull()
            return nil
        } catch { return "Keine Verbindung" }
    }

    func signOut() { refresh = ""; uid = ""; idToken = ""; signedIn = false; tasks = [:]; events = []; RemModel.shared.items = []; AppleCal.shared.user = ""; AppleCal.shared.pass = "" }

    func token() async -> String? {
        if !idToken.isEmpty && Date() < tokenUntil { return idToken }
        guard !refresh.isEmpty, !apiKey.isEmpty else { return nil }
        guard let d = try? await post("https://securetoken.googleapis.com/v1/token?key=\(apiKey)", form: "grant_type=refresh_token&refresh_token=\(refresh)"),
              let t = d["id_token"] as? String else { return nil }
        idToken = t; refresh = d["refresh_token"] as? String ?? refresh; uid = d["user_id"] as? String ?? uid
        tokenUntil = Date().addingTimeInterval(3000)
        return t
    }

    var uidPublic: String { uid }
    var root: String { dbUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/aufgaben/\(uid)" }
    private var base: String { root + "/tasks" }

    var visibleEvents: [CalEvent] {
        guard showEvents else { return [] }
        return events.filter { e in
            !hidden.contains(e.uid) && !hidden.contains(e.key) && (e.allDay || (e.endDate ?? .distantFuture) > Date())
        }.sorted { $0.start < $1.start }
    }

    func hide(_ key: String) {
        hidden.append(key); calUpd = Date().timeIntervalSince1970 * 1000
        let body: [String: Any] = ["upd": calUpd, "hidden": hidden, "cals": cals2]
        Task {
            guard let t = await token(), let url = URL(string: "\(root)/calsettings.json?auth=\(t)") else { return }
            var req = URLRequest(url: url); req.httpMethod = "PUT"; req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            _ = try? await URLSession.shared.data(for: req)
        }
    }
    private var cals2: [String] = []
    private var lastCalSync = Date.distantPast

    func getJSON(_ sub: String) async -> Any? {
        guard let t = await token(), let url = URL(string: "\(root)/\(sub).json?auth=\(t)"),
              let (d, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
    }

    func put(_ sub: String, _ value: Any) async {
        guard let t = await token(), let url = URL(string: "\(root)/\(sub).json?auth=\(t)") else { return }
        var req = URLRequest(url: url); req.httpMethod = "PUT"
        req.httpBody = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        _ = try? await URLSession.shared.data(for: req)
    }

    /// Apple-ID und App-Passwort gehören zum Konto (dieselben wie unter Windows).
    @MainActor private func pullApple(_ t: String) async {
        guard let url = URL(string: "\(root)/apple.json?auth=\(t)"), let (d, _) = try? await URLSession.shared.data(from: url),
              let o = (try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])) as? [String: Any],
              let u = o["user"] as? String, let p = o["pass"] as? String, !u.isEmpty, !p.isEmpty else { return }
        let a = AppleCal.shared
        if a.user != u { lastCalSync = .distantPast }
        a.user = u; a.pass = p; a.calName = o["name"] as? String ?? "Aufgaben"
    }

    @MainActor func connectApple(user: String, pass: String) async -> String? {
        let a = AppleCal.shared
        a.user = user; a.pass = pass
        lastCalSync = .distantPast
        if let ev = await a.sync(tasks: Array(tasks.values), only: cals2) {
            await put("apple", ["user": user, "pass": pass, "name": a.calName])
            await put("events", ["upd": Date().timeIntervalSince1970 * 1000, "list": ev])
            pull(); return nil
        }
        return a.status
    }

    private func pullEvents(_ t: String) async {
        if let url = URL(string: "\(root)/events.json?auth=\(t)"), let (data, _) = try? await URLSession.shared.data(from: url),
           let d = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any] {
            let raw: [Any] = (d["list"] as? [Any]) ?? ((d["list"] as? [String: Any]).map { Array($0.values) } ?? [])
            events = raw.compactMap { $0 as? [String: Any] }.map {
                CalEvent(uid: $0["uid"] as? String ?? "", title: $0["title"] as? String ?? "", cal: $0["cal"] as? String ?? "", color: $0["color"] as? String ?? "#007AFF",
                         start: $0["start"] as? String ?? "", end: $0["end"] as? String ?? "", allDay: $0["allday"] as? Bool ?? false, rec: $0["rec"] as? Bool ?? false)
            }
        }
        if let url = URL(string: "\(root)/calsettings.json?auth=\(t)"), let (data, _) = try? await URLSession.shared.data(from: url),
           let d = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? [String: Any] {
            hidden = (d["hidden"] as? [String]) ?? ((d["hidden"] as? [String: Any]).map { $0.values.compactMap { $0 as? String } } ?? [])
            cals2 = (d["cals"] as? [String]) ?? []
            calUpd = (d["upd"] as? NSNumber)?.doubleValue ?? 0
        }
    }

    func pull() {
        guard signedIn else { return }
        Task { @MainActor in
            guard let t = await token(), let url = URL(string: "\(base).json?auth=\(t)") else { status = "Nicht angemeldet"; return }
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                let obj = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
                var out: [String: TaskItem] = [:]
                if let d = obj as? [String: Any] { for (k, v) in d { if let vd = v as? [String: Any] { out[k] = TaskItem(id: k, dict: vd) } } }
                guard signedIn else { return }
                tasks = out; status = ""
                await pullApple(t)
                await pullEvents(t)
                await RemModel.shared.sync(self)
                if AppleCal.shared.ready, Date().timeIntervalSince(lastCalSync) > 300 {
                    lastCalSync = Date()
                    if let ev = await AppleCal.shared.sync(tasks: Array(tasks.values), only: cals2) {
                        events = ev.map { CalEvent(uid: $0["uid"] as? String ?? "", title: $0["title"] as? String ?? "", cal: $0["cal"] as? String ?? "", color: $0["color"] as? String ?? "#007AFF", start: $0["start"] as? String ?? "", end: $0["end"] as? String ?? "", allDay: $0["allday"] as? Bool ?? false, rec: $0["rec"] as? Bool ?? false) }
                        await put("events", ["upd": Date().timeIntervalSince1970 * 1000, "list": ev])
                    }
                }
            } catch { status = "Offline" }
        }
    }

    func write(_ item: TaskItem) {
        var t = item
        t.upd = Date().timeIntervalSince1970 * 1000
        tasks[t.id] = t
        Task {
            guard let tok = await token(), let url = URL(string: "\(base)/\(t.id).json?auth=\(tok)") else { return }
            var req = URLRequest(url: url); req.httpMethod = "PUT"
            req.httpBody = try? JSONSerialization.data(withJSONObject: t.dict)
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    func toggle(_ t: TaskItem) {
        var x = t
        if !x.done && x.rep > 0 { x.advance() } else { x.done.toggle() }
        write(x)
    }

    func quickAdd(_ text: String) {
        let r = QuickParse.parse(text, cats: cats)
        guard !r.text.isEmpty || !r.cat.isEmpty else { return }
        var t = TaskItem()
        t.text = r.text; t.fach = r.cat; t.star = r.star; t.rep = r.rep
        if let d = r.due {
            t.due = TaskItem.ymd(d)
            if let h = r.hour, let at = Calendar.current.date(bySettingHour: h, minute: r.minute, second: 0, of: d) { t.remind = at.timeIntervalSince1970 * 1000 }
        }
        var h = 0; for ch in t.fach.lowercased().unicodeScalars { h = (h &* 31 &+ Int(ch.value)) }
        t.art = t.fach.isEmpty ? 0 : abs(h) % 7
        write(t)
    }
}

/// Zeile wie in der Erinnerungen-App
struct ReminderRow: View {
    let t: TaskItem
    var compact = false
    var onToggle: () -> Void
    @State private var hover = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button(action: onToggle) {
                ZStack {
                    Circle().strokeBorder(t.done ? t.color : (hover ? t.color : Color.secondary.opacity(0.45)), lineWidth: 1.5)
                    if t.done { Circle().fill(t.color).padding(3.5) }
                }
                .frame(width: 20, height: 20)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if t.star { Image(systemName: "flag.fill").font(.caption).foregroundStyle(AppleColor.orange) }
                    Text(t.title).foregroundStyle(t.done ? .secondary : .primary).lineLimit(compact ? 1 : 2)
                }
                let sub = [t.dueText, t.text.isEmpty ? "" : t.fach, t.files.isEmpty ? "" : "📎 \(t.files.count)"].filter { !$0.isEmpty }
                if !sub.isEmpty {
                    Text(sub.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle((t.days ?? 1) <= 0 && !t.done ? AppleColor.red : .secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, compact ? 4 : 6)
    }
}

struct TasksView: View {
    @ObservedObject var m = TasksModel.shared
    @ObservedObject var rm = RemModel.shared
    @State private var quick = ""
    @State private var password = ""
    @State private var err: String?

    var body: some View {
        if !m.signedIn { login } else { list }
    }

    var login: some View {
        VStack(spacing: 10) {
            Text("Mit deinem Konto anmelden – dieselben Aufgaben wie auf Windows und dem Handy.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Section2 {
                Row { TextField("E-Mail", text: $m.email).textFieldStyle(.plain) }
                Row(last: true) { SecureField("Passwort", text: $password).textFieldStyle(.plain).onSubmit { Task { @MainActor in err = await m.signIn(password: password); if err == nil { password = "" } } } }
            }
            if let err { Text(err).font(.caption).foregroundStyle(AppleColor.red) }
            GlassButton(title: "Anmelden", prominent: true) {
                Task { @MainActor in err = await m.signIn(password: password); if err == nil { password = "" } }
            }
        }
    }

    func connectAppleDialog() {
        let a = NSAlert()
        a.messageText = "Apple Kalender verbinden"
        a.informativeText = "Apple-ID und ein App-spezifisches Passwort (account.apple.com → Anmelden und Sicherheit). Gilt dann für dein Konto auf allen Geräten."
        let v = NSStackView(frame: NSRect(x: 0, y: 0, width: 280, height: 56)); v.orientation = .vertical; v.spacing = 6
        let u = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24)); u.placeholderString = "Apple-ID"; u.stringValue = AppleCal.shared.user
        let p = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24)); p.placeholderString = "App-Passwort"
        v.addArrangedSubview(u); v.addArrangedSubview(p)
        a.accessoryView = v
        a.addButton(withTitle: "Verbinden"); a.addButton(withTitle: "Abbrechen")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let user = u.stringValue.trimmingCharacters(in: .whitespaces), pass = p.stringValue.trimmingCharacters(in: .whitespaces)
        Task { @MainActor in
            if let e = await m.connectApple(user: user, pass: pass) {
                let x = NSAlert(); x.messageText = "Hat nicht geklappt"; x.informativeText = e; x.runModal()
            }
        }
    }

    var list: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor).font(.title3)
                TextField("Neu: Bio lernen Freitag 15 Uhr", text: $quick).textFieldStyle(.plain)
                    .onSubmit { m.quickAdd(quick); quick = "" }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.primary.opacity(0.06), in: Capsule())

            let items = Array(m.open.prefix(10))
            Section2 {
                if items.isEmpty {
                    Text("Nichts zu tun").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 14)
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { i, t in
                    VStack(spacing: 0) {
                        ReminderRow(t: t) { m.toggle(t) }.padding(.horizontal, 12)
                            .onTapGesture(count: 2) { TaskEditWindow.open(t) }
                            .contextMenu {
                                Button("Bearbeiten…") { TaskEditWindow.open(t) }
                                Divider()
                                ForEach(Array(t.files.enumerated()), id: \.offset) { _, f in
                                    Button(((f["mode"] as? String ?? "cloud") == "cloud" ? "Öffnen: " : "Nur auf PC: ") + (f["name"] as? String ?? "Datei")) { Task { @MainActor in if let e = await m.openFile(f) { m.status = e } } }
                                }
                                if !t.files.isEmpty { Divider() }
                                Button("Datei anhängen…") { Task { @MainActor in await m.attachFiles(t) } }
                            }
                        if i < items.count - 1 { Divider().padding(.leading, 42) }
                    }
                }
            }
            let rems = Array(rm.visible.prefix(8))
            if !rems.isEmpty {
                Section2(title: "Erinnerungen") {
                    ForEach(Array(rems.enumerated()), id: \.element.id) { i, r in
                        VStack(spacing: 0) {
                            RemRow(r: r) { rm.toggle(r) }
                                .contextMenu { Button("Liste „\(r.list)“ ausblenden") { rm.hideList(r.list) } }
                                .padding(.horizontal, 12)
                            if i < rems.count - 1 { Divider().padding(.leading, 40) }
                        }
                    }
                }
            } else if rm.on && rm.access == false {
                Button("Zugriff auf Erinnerungen erlauben…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
                }.buttonStyle(.link).font(.caption)
            }
            let evs = Array(m.visibleEvents.prefix(6))
            if !evs.isEmpty {
                Section2(title: "Termine") {
                    ForEach(Array(evs.enumerated()), id: \.element.id) { i, e in
                        Row(last: i == evs.count - 1) {
                            RoundedRectangle(cornerRadius: 2).fill(e.swiftColor).frame(width: 4, height: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(e.title).lineLimit(1)
                                Text(e.cal + (e.rec ? " · ↻" : "")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(e.timeText).font(.caption).foregroundStyle(.secondary)
                            Menu {
                                Button(e.rec ? "Nur diesen Termin ausblenden" : "Ausblenden") { m.hide(e.key) }
                                if e.rec { Button("Alle Termine dieser Serie ausblenden") { m.hide(e.uid) } }
                            } label: { Image(systemName: "ellipsis.circle") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                    }
                }
            }
            HStack {
                Toggle("Termine", isOn: $m.showEvents).toggleStyle(.switch).controlSize(.small)
                Toggle("Erinnerungen", isOn: $rm.on).toggleStyle(.switch).controlSize(.small)
                Toggle("Auf dem Schreibtisch", isOn: $m.widget).toggleStyle(.switch).controlSize(.small)
                Spacer()
                Menu {
                    Button("Aktualisieren") { m.pull() }
                    Button(AppleCal.shared.ready ? "Apple Kalender: \(AppleCal.shared.user)" : "Apple Kalender verbinden…") { connectAppleDialog() }
                    if !rm.hiddenLists.isEmpty { Button("Ausgeblendete Erinnerungslisten zeigen") { rm.showAllLists() } }
                    Button("Im Browser öffnen") { Site.open(Site.home + "aufgaben/") }
                    Divider()
                    Button("Abmelden (\(m.email))") { m.signOut() }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            if !m.status.isEmpty { Text(m.status).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// Liste auf dem Schreibtisch, gestaltet wie das Erinnerungen-Widget.
final class DesktopWidget {
    static let shared = DesktopWidget()
    private var panel: NSPanel?

    func show(_ on: Bool) {
        if !on { panel?.orderOut(nil); return }
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 80, y: 400, width: 340, height: 360), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            p.isMovableByWindowBackground = true
            p.setFrameAutosaveName("TasksWidget")
            p.contentView = NSHostingView(rootView: WidgetView())
            panel = p
        }
        panel?.orderFront(nil)
    }
}

struct WidgetView: View {
    @ObservedObject var m = TasksModel.shared
    @ObservedObject var rm = RemModel.shared
    var body: some View {
        let items = Array(m.open.prefix(7))
        let rems = Array(rm.visible.prefix(max(0, 7 - items.count)))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Image(systemName: "list.bullet.circle.fill").font(.system(size: 26)).foregroundStyle(AppleColor.blue)
                    Text("Aufgaben").font(.headline).foregroundStyle(AppleColor.blue)
                }
                Spacer()
                Text("\(m.open.count + rm.visible.count)").font(.system(size: 30, weight: .bold, design: .rounded))
            }
            if items.isEmpty && rems.isEmpty {
                Spacer()
                Text("Alles erledigt").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                Spacer()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, t in
                        ReminderRow(t: t, compact: true) { m.toggle(t) }
                        if i < items.count - 1 || !rems.isEmpty { Divider().padding(.leading, 30) }
                    }
                    ForEach(Array(rems.enumerated()), id: \.element.id) { i, r in
                        RemRow(r: r, compact: true) { rm.toggle(r) }
                        if i < rems.count - 1 { Divider().padding(.leading, 30) }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(width: 340, height: 360)
        .modifier(PanelBackground(radius: 26))
    }
}
