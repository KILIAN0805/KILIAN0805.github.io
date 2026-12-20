import Foundation
import SwiftUI
import AppKit

/// iCloud-Kalender über CalDAV – wie unter Windows: Termine holen (und ins Konto legen), Aufgaben als Termine eintragen.
final class AppleCal: ObservableObject {
    static let shared = AppleCal()
    @Published var user = ""
    @Published var status = ""
    var pass = ""
    var calName = "Aufgaben"
    private var home: String?
    private var ownCal: String?
    private var busy = false

    var ready: Bool { !user.isEmpty && !pass.isEmpty }

    private func request(_ method: String, _ url: String, body: String? = nil, depth: Int? = nil, type: String = "application/xml") async throws -> (Int, Data) {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.setValue("Basic " + Data("\(user):\(pass)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        if let depth { r.setValue("\(depth)", forHTTPHeaderField: "Depth") }
        if let body { r.httpBody = Data(body.utf8); r.setValue(type + "; charset=utf-8", forHTTPHeaderField: "Content-Type") }
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw NSError(domain: "cal", code: 401, userInfo: [NSLocalizedDescriptionKey: "Apple-ID oder App-Passwort falsch"]) }
        return (code, d)
    }

    private func xml(_ d: Data) -> XMLDocument? { try? XMLDocument(data: d, options: []) }
    private func values(_ doc: XMLDocument?, _ xpath: String) -> [String] { ((try? doc?.nodes(forXPath: xpath)) ?? []).compactMap { $0.stringValue } }
    private func abs(_ base: String, _ href: String) -> String { URL(string: href.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: URL(string: base))?.absoluteString ?? href }

    private func findHome() async throws -> String {
        if let home { return home }
        let root = "https://caldav.icloud.com/"
        let (_, d1) = try await request("PROPFIND", root, body: "<d:propfind xmlns:d=\"DAV:\"><d:prop><d:current-user-principal/></d:prop></d:propfind>", depth: 0)
        guard let p = values(xml(d1), "//*[local-name()='current-user-principal']/*[local-name()='href']").first else { throw URLError(.badServerResponse) }
        let principal = abs(root, p)
        let (_, d2) = try await request("PROPFIND", principal, body: "<d:propfind xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\"><d:prop><c:calendar-home-set/></d:prop></d:propfind>", depth: 0)
        guard let h = values(xml(d2), "//*[local-name()='calendar-home-set']/*[local-name()='href']").first else { throw URLError(.badServerResponse) }
        var hu = abs(principal, h); if !hu.hasSuffix("/") { hu += "/" }
        home = hu
        return hu
    }

    struct Cal { let name, url, color: String }

    private func calendars() async throws -> [Cal] {
        let h = try await findHome()
        let (_, d) = try await request("PROPFIND", h, body: "<d:propfind xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\" xmlns:a=\"http://apple.com/ns/ical/\"><d:prop><d:displayname/><d:resourcetype/><c:supported-calendar-component-set/><a:calendar-color/></d:prop></d:propfind>", depth: 1)
        guard let doc = xml(d), let resps = try? doc.nodes(forXPath: "//*[local-name()='response']") as? [XMLElement] else { return [] }
        var out: [Cal] = []
        for r in resps {
            let isCal = ((try? r.nodes(forXPath: ".//*[local-name()='resourcetype']/*[local-name()='calendar']")) ?? []).count > 0
            guard isCal else { continue }
            let comps = ((try? r.nodes(forXPath: ".//*[local-name()='comp']")) ?? []).compactMap { ($0 as? XMLElement)?.attribute(forName: "name")?.stringValue }
            let name = ((try? r.nodes(forXPath: ".//*[local-name()='displayname']")) ?? []).first?.stringValue ?? ""
            let href = ((try? r.nodes(forXPath: "./*[local-name()='href']")) ?? []).first?.stringValue ?? ""
            var color = ((try? r.nodes(forXPath: ".//*[local-name()='calendar-color']")) ?? []).first?.stringValue ?? "#007AFF"
            if color.count == 9 { color = String(color.prefix(7)) }
            if name == calName { ownCal = abs(h, href) }
            if name.isEmpty || name == calName || (!comps.isEmpty && !comps.contains("VEVENT")) { continue }
            out.append(Cal(name: name, url: abs(h, href), color: color))
        }
        return out
    }

    // ---------------- Termine holen
    func fetchEvents(days: Int = 14, only: [String]) async throws -> [[String: Any]] {
        let from = Date.today, to = Calendar.current.date(byAdding: .day, value: days, to: from)!
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"; f.timeZone = TimeZone(identifier: "UTC")
        let body = "<c:calendar-query xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\"><d:prop><c:calendar-data/></d:prop><c:filter><c:comp-filter name=\"VCALENDAR\"><c:comp-filter name=\"VEVENT\"><c:time-range start=\"\(f.string(from: from))\" end=\"\(f.string(from: to))\"/></c:comp-filter></c:comp-filter></c:filter></c:calendar-query>"
        var out: [String: [String: Any]] = [:]
        for cal in try await calendars() where only.isEmpty || only.contains(cal.name) {
            guard let (code, d) = try? await request("REPORT", cal.url, body: body, depth: 1), code == 207 else { continue }
            for ics in values(xml(d), "//*[local-name()='calendar-data']") {
                for e in ICS.events(ics, from: from, to: to) {
                    let o = ICS.out
                    let key = e.uid + "|" + ICS.keyFmt.string(from: e.start)
                    out[key] = ["uid": e.uid, "title": e.title, "cal": cal.name, "color": cal.color, "start": o.string(from: e.start), "end": o.string(from: e.end), "allday": e.allDay, "rec": e.rec]
                }
            }
        }
        return out.values.sorted { ($0["start"] as? String ?? "") < ($1["start"] as? String ?? "") }
    }

    // ---------------- Aufgaben → Kalender
    private func ensureOwn() async throws -> String {
        _ = try await calendars()
        if let ownCal { return ownCal }
        let h = try await findHome()
        let url = h + "k0805-aufgaben-mac/"
        let body = "<c:mkcalendar xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\" xmlns:a=\"http://apple.com/ns/ical/\"><d:set><d:prop><d:displayname>\(calName)</d:displayname><c:supported-calendar-component-set><c:comp name=\"VEVENT\"/></c:supported-calendar-component-set><a:calendar-color>#6246EAFF</a:calendar-color></d:prop></d:set></c:mkcalendar>"
        _ = try await request("MKCALENDAR", url, body: body)
        ownCal = url
        return url
    }

    func pushTasks(_ tasks: [TaskItem]) async throws {
        let cal = try await ensureOwn()
        let (_, d) = try await request("PROPFIND", cal, body: "<d:propfind xmlns:d=\"DAV:\"><d:prop><d:getetag/></d:prop></d:propfind>", depth: 1)
        let onServer = Set(values(xml(d), "//*[local-name()='response']/*[local-name()='href']").compactMap { $0.removingPercentEncoding?.split(separator: "/").last.map(String.init) }.filter { $0.hasSuffix(".ics") })
        var want: [String: String] = [:]
        for t in tasks where t.cal && !t.done && !t.del && t.dueDate != nil {
            let safe = t.id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            want["k0805-\(safe).ics"] = ICS.event(for: t, uid: "k0805-\(safe)@aufgaben")
        }
        let state = UserDefaults.standard.dictionary(forKey: "calHashes") as? [String: Int] ?? [:]
        var newState: [String: Int] = [:]
        for (file, body) in want {
            let h = body.replacingOccurrences(of: #"DTSTAMP:\S+"#, with: "", options: .regularExpression).hashValue
            newState[file] = h
            if onServer.contains(file), state[file] == h { continue }
            _ = try? await request("PUT", cal + file, body: body, type: "text/calendar")
        }
        for file in onServer where file.hasPrefix("k0805-") && want[file] == nil { _ = try? await request("DELETE", cal + file) }
        UserDefaults.standard.set(newState, forKey: "calHashes")
    }

    /// Alles abgleichen; wird von TasksModel regelmäßig aufgerufen.
    @MainActor func sync(tasks: [TaskItem], only: [String]) async -> [[String: Any]]? {
        guard ready, !busy else { return nil }
        busy = true; defer { busy = false }
        do {
            try await pushTasks(tasks)
            let ev = try await fetchEvents(only: only)
            status = "Verbunden · \(ev.count) Termine"
            return ev
        } catch {
            status = (error as NSError).code == 401 ? "Apple-ID oder App-Passwort falsch" : "Keine Verbindung zu iCloud"
            return nil
        }
    }
}

/// Mini-iCalendar: Termine lesen (mit einfachen Wiederholungen) und Aufgaben als Termin schreiben.
enum ICS {
    struct Ev { let uid, title: String; let start, end: Date; let allDay, rec: Bool }
    static let out: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd'T'HH:mm"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    static let keyFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyyMMddHHmm"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()

    static func date(_ head: String, _ v: String) -> (Date, Bool)? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        if head.contains("VALUE=DATE") && !head.contains("DATE-TIME") || v.count == 8 {
            f.dateFormat = "yyyyMMdd"; return f.date(from: String(v.prefix(8))).map { ($0, true) }
        }
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        if v.hasSuffix("Z") { f.timeZone = TimeZone(identifier: "UTC") }
        return f.date(from: String(v.prefix(15))).map { ($0, false) }
    }

    static func events(_ ics: String, from: Date, to: Date) -> [Ev] {
        let unfolded = ics.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\n\t", with: "")
        var res: [Ev] = []
        for block in unfolded.components(separatedBy: "BEGIN:VEVENT").dropFirst() {
            let body = block.components(separatedBy: "END:VEVENT").first ?? ""
            var d: [String: (String, String)] = [:]
            for line in body.split(separator: "\n") {
                guard let c = line.firstIndex(of: ":") else { continue }
                let head = String(line[..<c]), val = String(line[line.index(after: c)...]).trimmingCharacters(in: .whitespaces)
                let key = String(head.split(separator: ";").first ?? "")
                if d[key] == nil { d[key] = (head, val) }
            }
            guard let uid = d["UID"]?.1, let ds = d["DTSTART"], let (start, allDay) = date(ds.0, ds.1) else { continue }
            if d["STATUS"]?.1 == "CANCELLED" { continue }
            let end = d["DTEND"].flatMap { date($0.0, $0.1)?.0 } ?? start.addingTimeInterval(allDay ? 86400 : 3600)
            let len = end.timeIntervalSince(start)
            let title = (d["SUMMARY"]?.1 ?? "(ohne Titel)").replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";").replacingOccurrences(of: "\\n", with: " ")
            let rec = d["RRULE"] != nil || d["RECURRENCE-ID"] != nil
            var starts = [start]
            if let rr = d["RRULE"]?.1, d["RECURRENCE-ID"] == nil { starts = expand(rr, start, to) }
            var ex = Set<Date>()
            if let e = d["EXDATE"] { for x in e.1.split(separator: ",") { if let v = date(e.0, String(x))?.0 { ex.insert(v) } } }
            for s in starts where !ex.contains(s) && s.addingTimeInterval(len) > from && s < to {
                res.append(Ev(uid: uid, title: title, start: s, end: s.addingTimeInterval(len), allDay: allDay, rec: rec))
            }
        }
        return res
    }

    static func expand(_ rule: String, _ start: Date, _ to: Date) -> [Date] {
        var p: [String: String] = [:]
        for part in rule.split(separator: ";") { let kv = part.split(separator: "="); if kv.count == 2 { p[String(kv[0])] = String(kv[1]) } }
        let freq = p["FREQ"] ?? "", interval = max(1, Int(p["INTERVAL"] ?? "1") ?? 1), count = Int(p["COUNT"] ?? "") ?? Int.max
        let until = p["UNTIL"].flatMap { date($0.count == 8 ? "VALUE=DATE" : "", $0)?.0 } ?? .distantFuture
        let cal = Calendar(identifier: .gregorian)
        let codes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
        let byDay = p["BYDAY"]?.split(separator: ",").map { String($0.suffix(2)) }
        var res: [Date] = [], n = 0, cur = start, guardN = 0
        while cur <= to && cur <= until && n < count && guardN < 3000 {
            guardN += 1
            if freq == "WEEKLY", let byDay {
                let wd = (cal.component(.weekday, from: cur) + 5) % 7
                let weekStart = cal.date(byAdding: .day, value: -wd, to: cur)!
                for i in 0..<7 where n < count {
                    let day = cal.date(byAdding: .day, value: i, to: weekStart)!
                    if day < start || !byDay.contains(codes[cal.component(.weekday, from: day) - 1]) { continue }
                    if day > to || day > until { break }
                    n += 1; res.append(day)
                }
                cur = cal.date(byAdding: .day, value: 7 * interval, to: weekStart)!
                continue
            }
            n += 1; res.append(cur)
            switch freq {
            case "DAILY": cur = cal.date(byAdding: .day, value: interval, to: cur)!
            case "WEEKLY": cur = cal.date(byAdding: .day, value: 7 * interval, to: cur)!
            case "MONTHLY": cur = cal.date(byAdding: .month, value: interval, to: cur)!
            case "YEARLY": cur = cal.date(byAdding: .year, value: interval, to: cur)!
            default: return res
            }
        }
        return res
    }

    static func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\n", with: "\\n") }

    static func event(for t: TaskItem, uid: String) -> String {
        let d = t.dueDate!
        let day = DateFormatter(); day.dateFormat = "yyyyMMdd"; day.locale = Locale(identifier: "en_US_POSIX")
        let utc = DateFormatter(); utc.dateFormat = "yyyyMMdd'T'HHmmss'Z'"; utc.timeZone = TimeZone(identifier: "UTC")
        var title = t.text.isEmpty ? t.fach : (t.fach.isEmpty ? t.text : t.fach + ": " + t.text)
        if t.star { title = "★ " + title }
        let remind = t.remind > 0 ? Date(timeIntervalSince1970: t.remind / 1000) : nil
        let morning = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: d)
        let timed = remind.map { Calendar.current.isDate($0, inSameDayAs: d) && $0 != morning } ?? false
        var s = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//k0805//Aufgaben//DE\r\nBEGIN:VEVENT\r\nUID:\(uid)\r\nDTSTAMP:\(utc.string(from: Date()))\r\n"
        if timed, let r = remind {
            s += "DTSTART:\(utc.string(from: r))\r\nDTEND:\(utc.string(from: r.addingTimeInterval(3600)))\r\n"
        } else {
            s += "DTSTART;VALUE=DATE:\(day.string(from: d))\r\nDTEND;VALUE=DATE:\(day.string(from: d.addingTimeInterval(86400)))\r\n"
        }
        s += "SUMMARY:\(esc(title))\r\n"
        if !t.note.isEmpty { s += "DESCRIPTION:\(esc(t.note))\r\n" }
        s += "TRANSP:TRANSPARENT\r\n"
        if let r = remind {
            let mins = Int(r.timeIntervalSince(timed ? r : d) / 60)
            s += "BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:\(esc(title))\r\nTRIGGER:\(mins < 0 ? "-" : "")PT\(Swift.abs(mins))M\r\nEND:VALARM\r\n"
        }
        return s + "END:VEVENT\r\nEND:VCALENDAR\r\n"
    }
}
