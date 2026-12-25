import SwiftUI
import UniformTypeIdentifiers
import WebKit

// MARK: - Debug log (only shown on the attendance page when loading fails)

actor DebugLog {
    static let shared = DebugLog()
    private var lines: [String] = []
    func add(_ s: String) { lines.append(s) }
    func reset() { lines = [] }
    func text() -> String { lines.joined(separator: "\n") }
}

// MARK: - Attendance model

enum AttKind: String, CaseIterable, Identifiable {
    case present = "Present"
    case late = "Late"
    case excused = "Excused"
    case absent = "Absent"
    case pending = "Not taken"
    case other = "Other"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .present: return Tone.green
        case .late: return Tone.amber
        case .excused: return Tone.blue
        case .absent: return Tone.red
        case .pending, .other: return Theme.muted
        }
    }

    static func from(_ status: String) -> AttKind {
        let t = status.lowercased().trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t == "?" || t.contains("not taken") || t.contains("unknown") { return .pending }
        if t.contains("absent") || t == "a" { return .absent }
        if t.contains("excus") || t == "e" { return .excused }
        if t.contains("late") || t == "l" { return .late }
        if t.contains("present") || t == "p" { return .present }
        return .other
    }
}

struct AttRecord: Identifiable {
    let id = UUID()
    var date: String
    var time: String
    var desc: String
    var status: String
    var points: String
    var remarks: String
    var kind: AttKind
}

// MARK: - Own marks on sessions (cancelled / holiday / disputed / online)
//
// Synced via Google Drive (iTaleem-sync.json). They are shown under the session's status and do not
// change any of the numbers.

enum AttMark: String, CaseIterable, Identifiable {
    case cancelled = "Cancelled"
    case holiday = "Holiday"
    case disputed = "Disputed"
    case online = "Online"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .cancelled: return "xmark.circle"
        case .holiday: return "sun.max"
        case .disputed: return "exclamationmark.bubble"
        case .online: return "video"
        }
    }
    var color: Color {
        switch self {
        case .cancelled: return Theme.muted
        case .holiday: return Theme.accent
        case .disputed: return Tone.amber
        case .online: return Tone.blue
        }
    }
}

enum AttMarkStore {
    private static let key = "attendance.marks"
    private static let updatedKey = "attendance.marks.updated"

    /// One session is told apart by its course, date, time and description
    static func key(_ moduleId: Int, _ r: AttRecord) -> String { "\(moduleId)|\(r.date)|\(r.time)|\(r.desc)" }

    static func load() -> [String: String] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let m = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
        return m
    }
    static func save(_ m: [String: String]) {
        if let d = try? JSONEncoder().encode(m) {
            UserDefaults.standard.set(d, forKey: key)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: updatedKey)
            NotificationCenter.default.post(name: .syncLocalChanged, object: nil)
        }
    }

    static var syncSnapshot: SyncAttMarks? {
        let marks = load()
        let t = UserDefaults.standard.double(forKey: updatedKey)
        if t > 0 {
            return SyncAttMarks(updated: ms(Date(timeIntervalSince1970: t)), marks: marks)
        } else if !marks.isEmpty {
            return SyncAttMarks(updated: 1, marks: marks)
        }
        return nil
    }

    static func applySync(_ s: SyncAttMarks) {
        if let d = try? JSONEncoder().encode(s.marks) {
            UserDefaults.standard.set(d, forKey: key)
            UserDefaults.standard.set(fromMs(s.updated).timeIntervalSince1970, forKey: updatedKey)
        }
    }
}

struct AttSummary {
    var rows: [(String, String)] = []
    var points: String?
    var records: [AttRecord] = []

    // Maximum possible attendance (what you'd finish on if you attend every remaining session)
    var maxPercent: String?      // "96.7%"
    var maxPoints: String?       // "58 / 60"
    var total: Int?              // total number of sessions in the course
    var taken: Int?              // sessions already taken
    var earned: Double?          // points over taken sessions (numerator)
    var possible: Double?        // points over taken sessions (denominator)
    var sample = ""              // text around the summary on the page, shown under "Details" when something is missing

    func count(_ k: AttKind) -> Int { records.filter { $0.kind == k }.count }

    private func num(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

    // Takes the totals (not the session rows) from another copy of the page
    mutating func mergeMax(from o: AttSummary) {
        if maxPercent == nil { maxPercent = o.maxPercent; maxPoints = o.maxPoints }
        if sample.isEmpty { sample = o.sample }
        total = total ?? o.total
        taken = taken ?? o.taken
        earned = earned ?? o.earned
        possible = possible ?? o.possible
    }

    // If the page doesn't state the maximum, work it out:
    // max = points earned + remaining sessions x points per session
    mutating func fillMax() {
        if earned == nil || possible == nil {
            var e = 0.0, p = 0.0, n = 0
            for r in records where r.kind != .pending {
                let parts = r.points.split(separator: "/").map { Double($0.trimmingCharacters(in: .whitespaces)) }
                if parts.count == 2, let a = parts[0], let b = parts[1] { e += a; p += b; n += 1 }
            }
            if n > 0 { earned = e; possible = p; taken = taken ?? n }
        }
        guard maxPercent == nil, let total, let taken, taken > 0, total >= taken,
              let e = earned, let p = possible, p > 0 else { return }
        let per = p / Double(taken)
        let maxPts = e + Double(total - taken) * per
        let allPts = Double(total) * per
        maxPoints = "\(num(maxPts)) / \(num(allPts))"
        maxPercent = String(format: "%.1f%%", maxPts / allPts * 100)
    }

    // The attendance level the student must not fall below
    static let limitPercent = 80.0

    /// How many of the remaining sessions can still be missed while the final result stays at or above
    /// the limit, worked out from the maximum possible percentage (every session counts the same).
    /// Negative = even perfect attendance from now on can't reach the limit. nil = not enough data.
    func absencesLeft(limit: Double = AttSummary.limitPercent) -> Int? {
        guard let total, total > 0 else { return nil }
        var ratio: Double?
        if let mp = maxPoints {
            let parts = mp.split(separator: "/").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2, let a = parts[0], let b = parts[1], b > 0 { ratio = a / b }
        }
        if ratio == nil, let mpct = maxPercent,
           let v = Double(mpct.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) {
            ratio = v / 100
        }
        guard let r = ratio else { return nil }
        let slack = (r - limit / 100) * Double(total)      // sessions' worth of points above the limit
        if slack < -1e-6 { return -1 }
        var k = Int((slack + 1e-6).rounded(.down))
        if let taken, total >= taken { k = min(k, total - taken) }
        return k
    }
}

// MARK: - API helpers

extension MoodleAPI {

    // ---- Course actions (star / remove from view) ----

    func setFavourite(_ courseId: Int, _ favourite: Bool) async throws {
        _ = try await raw("core_course_set_favourite_courses",
                          ["courses": [["id": courseId, "favourite": favourite ? 1 : 0]]])
    }

    // "Removed from view" is stored by Moodle as a user preference, the same one the website uses.
    // core_user_update_user_preferences wants each preference as {type, value} (not {name, value}); sending
    // "name" is what produced "Invalid parameter value detected". If a site rejects that form,
    // core_user_set_user_preferences ({name, value, userid}) is tried as a fallback.
    func setHidden(_ courseId: Int, _ hidden: Bool, userid: Int) async throws {
        let key = "block_myoverview_hidden_course_\(courseId)"
        if hidden {
            do {
                _ = try await raw("core_user_update_user_preferences",
                                  ["userid": userid, "preferences": [["type": key, "value": "1"]]])
            } catch let e as APIError where e.code == "invalidparameter" {
                _ = try await raw("core_user_set_user_preferences",
                                  ["preferences": [["name": key, "value": "1", "userid": userid]]])
            }
            return
        }
        // Un-hiding = deleting the preference. Sites differ in how they accept that, so each form is tried in turn.
        let attempts: [(String, () async throws -> Void)] = [
            ("update/no-value", { _ = try await self.raw("core_user_update_user_preferences",
                ["userid": userid, "preferences": [["type": key]]]) }),
            ("update/empty", { _ = try await self.raw("core_user_update_user_preferences",
                ["userid": userid, "emptypreferences": [key]]) }),
            ("set/no-value", { _ = try await self.raw("core_user_set_user_preferences",
                ["preferences": [["name": key, "userid": userid]]]) }),
        ]
        var failures: [String] = []
        for (label, call) in attempts {
            do { try await call(); return }
            catch { failures.append("\(label): \(error.localizedDescription)") }
        }
        throw APIError(message: "Couldn't show this course again. " + failures.joined(separator: " | "))
    }

    // The official Moodle app builds its attendance screen from this web-service call, which already includes the
    // totals (total sessions, maximum possible points / percentage).
    func attendanceMobileContent(cmid: Int, courseId: Int, userid: Int) async -> String? {
        var args: [[String: Any]] = [["name": "cmid", "value": String(cmid)],
                                     ["name": "userid", "value": String(userid)]]
        if courseId > 0 { args.append(["name": "courseid", "value": String(courseId)]) }
        do {
            let data = try await raw("tool_mobile_get_content",
                                     ["component": "mod_attendance", "method": "mobile_course_view", "args": args])
            guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                await DebugLog.shared.add("mobile content: unreadable reply")
                return nil
            }
            var out = ""
            for t in (o["templates"] as? [[String: Any]]) ?? [] { out += (t["html"] as? String ?? "") + "\n" }
            out += (o["otherdata"] as? String ?? "")
            await DebugLog.shared.add("mobile content: \(out.count) chars")
            return out.isEmpty ? nil : out
        } catch {
            await DebugLog.shared.add("mobile content failed: \(error.localizedDescription)")
            return nil
        }
    }

    // ---- Attendance (read-only, parsed from the website page) ----
    // Sessions / percentage are not in the web-service API, so the attendance page is fetched and parsed.

    /// `allowAutologin: false` = only use the existing web session (cookies). Background work (the widget sync)
    /// must pass false so it never uses up Moodle's one-key-per-6-minutes auto-login allowance.
    func fetchHTML(_ url: URL, userid: Int, allowAutologin: Bool = true) async -> String? {
        func get(_ u: URL, _ tag: String) async -> String? {
            do {
                // MoodleAPI.session sends the MoodleMobile User-Agent and shares the cookie storage
                let (d, r) = try await MoodleAPI.session.data(from: u)
                let code = (r as? HTTPURLResponse)?.statusCode ?? -1
                await DebugLog.shared.add("\(tag): status \(code), final path \(r.url?.path ?? "nil"), \(d.count) bytes")
                if (r.url?.path ?? "").contains("/login/") {
                    await DebugLog.shared.add("\(tag): redirected to login")
                    return nil
                }
                return String(decoding: d, as: UTF8.self)
            } catch {
                await DebugLog.shared.add("\(tag): request error \(error)")
                return nil
            }
        }
        await DebugLog.shared.reset()
        await DebugLog.shared.add("fetching path \(url.path)")
        await syncCookies()   // pick up a session the web views already have
        if let h = await get(url, "direct") { return h }
        guard allowAutologin else {
            await DebugLog.shared.add("no web session, auto-login not allowed here")
            return nil
        }
        // Saved login: sign in again through a hidden browser (no 6-minute limit, keeps the CAS trusted device)
        if await WebCASLogin.shared.refresh(source: "Page load").result == .ok {
            await syncCookies()
            if let h = await get(url, "web-login") { return h }
        }
        // Not forced: respects the 6-minute cooldown so we don't burn a request Moodle will reject
        let al = await autologin(url, userid: userid)
        await DebugLog.shared.add("autologin returned path \(al.path), same as input: \(al == url)")
        if al != url, let h = await get(al, "autologin") {
            await syncCookies()   // share the new session with the web views
            return h
        }
        return nil
    }

    // Moodle only gives out one auto-login key per 6 minutes, so a single login has to serve both the web views
    // (WKWebView cookies) and plain URLSession requests. This copies the session cookies in both directions.
    // Moodle's session cookie is a session-only cookie (dies when the app is killed), so it is given a real
    // expiry here so the web session survives relaunches.
    @MainActor
    func syncCookies() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        func persistent(_ c: HTTPCookie) -> HTTPCookie {
            guard c.name.hasPrefix("MoodleSession"), c.expiresDate == nil else { return c }
            var p = c.properties ?? [:]
            p.removeValue(forKey: .discard)
            p[.expires] = Date().addingTimeInterval(7 * 24 * 3600)
            return HTTPCookie(properties: p) ?? c
        }
        for c in await store.allCookies() { HTTPCookieStorage.shared.setCookie(persistent(c)) }
        for c in HTTPCookieStorage.shared.cookies(for: Site.url) ?? [] { await store.setCookie(c) }
    }

    func parseAttendance(_ html: String) -> AttSummary {
        func groups(_ pattern: String, _ s: String,
                    _ opts: NSRegularExpression.Options = [.caseInsensitive]) -> [[String]] {
            guard let re = try? NSRegularExpression(pattern: pattern, options: opts) else { return [] }
            let ns = s as NSString
            return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
                (1..<m.numberOfRanges).map { i in
                    m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
                }
            }
        }
        func strip(_ s: String) -> String {
            s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .decodedEntities
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        func hasYear(_ s: String) -> Bool {
            s.range(of: "\\b(19|20)\\d{2}\\b", options: .regularExpression) != nil
        }
        // "Mon 5Oct 2026 9AM - 11AM" -> ("Mon 5Oct 2026", "9AM - 11AM")
        func splitDate(_ s: String) -> (String, String) {
            if let r = s.range(of: "\\d{1,2}(:\\d{2})?\\s*[AaPp][Mm]|\\d{1,2}:\\d{2}", options: .regularExpression) {
                let d = s[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                let t = s[r.lowerBound...].trimmingCharacters(in: .whitespaces)
                return d.isEmpty ? (s, "") : (d, t)
            }
            return (s, "")
        }

        let cleaned = html.replacingOccurrences(of: "<script[\\s\\S]*?</script>|<style[\\s\\S]*?</style>",
                                                with: " ", options: [.regularExpression, .caseInsensitive])
        let text = strip(cleaned)
        var sum = AttSummary()
        if let r = text.range(of: "sessions", options: .caseInsensitive) {
            let a = text.index(r.lowerBound, offsetBy: -80, limitedBy: text.startIndex) ?? text.startIndex
            let b = text.index(r.lowerBound, offsetBy: 420, limitedBy: text.endIndex) ?? text.endIndex
            sum.sample = String(text[a..<b])
        }

        for g in groups("(?<![Pp]ossible\\s)(Percentage[^%\\d]{0,60}?)([\\d.]+)\\s*%", text).prefix(3) {
            let label = g[0].trimmingCharacters(in: CharacterSet(charactersIn: ": ").union(.whitespaces))
            sum.rows.append((label, g[1] + "%"))
        }
        if let g = groups("Points[^\\d]{0,60}?([\\d.]+)\\s*/\\s*([\\d.]+)", text).first {
            sum.points = "\(g[0]) / \(g[1]) points"
        }
        if let g = groups("Taken sessions[\\s:]*(\\d+)", text).first { sum.taken = Int(g[0]) }
        if let g = groups("Total number of sessions[\\s:]*(\\d+)", text).first { sum.total = Int(g[0]) }
        if let g = groups("Points over taken sessions[\\s:]*([\\d.]+)\\s*/\\s*([\\d.]+)", text).first {
            sum.earned = Double(g[0]); sum.possible = Double(g[1])
        }
        if let g = groups("Maximum possible points[\\s:]*([\\d.]+)\\s*/\\s*([\\d.]+)", text).first {
            sum.maxPoints = "\(g[0]) / \(g[1])"
        }
        if let g = groups("Maximum possible percentage[\\s:]*([\\d.]+)\\s*%", text).first {
            sum.maxPercent = g[0] + "%"
        }

        // Session table: columns are found from the header row (Date / Description / Status / Points / Remarks);
        // if there is no usable header the cells are recognised by their content instead.
        for table in groups("<table[^>]*>([\\s\\S]*?)</table>", cleaned) {
            var map: [String: Int] = [:]
            for tr in groups("<tr[^>]*>([\\s\\S]*?)</tr>", table[0]) {
                let rawCells = groups("<t([dh])[^>]*>([\\s\\S]*?)</t[dh]>", tr[0])
                let cells = rawCells.map { strip($0[1]) }
                guard !cells.isEmpty else { continue }

                if rawCells.allSatisfy({ $0[0].lowercased() == "h" }) {
                    map = [:]
                    for (i, c) in cells.enumerated() {
                        let l = c.lowercased()
                        if map["date"] == nil && (l.contains("date") || l == "time") { map["date"] = i }
                        else if l.contains("description") { map["desc"] = i }
                        else if l.contains("status") { map["status"] = i }
                        else if l.contains("point") { map["points"] = i }
                        else if l.contains("remark") { map["remarks"] = i }
                    }
                    continue
                }

                let di = map["date"] ?? cells.firstIndex(where: { hasYear($0) })
                guard cells.count >= 3, let dIdx = di, dIdx < cells.count, hasYear(cells[dIdx]) else { continue }

                func cell(_ k: String) -> String {
                    guard let i = map[k], i < cells.count else { return "" }
                    return cells[i]
                }
                var status = cell("status")
                if map["status"] == nil {
                    status = cells.first(where: { !hasYear($0) && !$0.isEmpty && AttKind.from($0) != .pending
                                                    && AttKind.from($0) != .other }) ?? ""
                    if status.isEmpty && cells.contains("?") { status = "?" }
                }
                var points = cell("points")
                if map["points"] == nil {
                    points = cells.first(where: {
                        $0.range(of: "^[\\d.]+\\s*/\\s*[\\d.]+$", options: .regularExpression) != nil }) ?? ""
                }
                let (d, t) = splitDate(cells[dIdx])
                sum.records.append(AttRecord(date: d, time: t, desc: cell("desc"), status: status,
                                             points: points, remarks: cell("remarks"),
                                             kind: AttKind.from(status)))
            }
        }

        // No percentage on the page: work one out from the sessions
        if sum.rows.isEmpty && !sum.records.isEmpty {
            let attended = sum.count(.present) + sum.count(.late) + sum.count(.excused)
            let taken = attended + sum.count(.absent)
            if taken > 0 {
                sum.rows.append(("Attended (calculated)", String(format: "%.1f%%", Double(attended) * 100 / Double(taken))))
            }
        }
        return sum
    }

    // ---- Assignment submission ----
    // 1) upload to a draft area (returns the draft itemid), 2) save_submission, 3) optionally submit_for_grading

    func uploadDraft(_ file: URL, itemid: Int) async throws -> Int {
        let boundary = "Boundary-" + UUID().uuidString
        var req = URLRequest(url: Site.url.appendingPathComponent("webservice/upload.php"))
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func field(_ n: String, _ v: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(n)\"\r\n\r\n\(v)\r\n"
                .data(using: .utf8)!)
        }
        field("token", token)
        field("filearea", "draft")
        field("itemid", String(itemid))
        let name = file.lastPathComponent.replacingOccurrences(of: "\"", with: "_")
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file_1\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n"
            .data(using: .utf8)!)
        body.append(try Data(contentsOf: file))
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        let (data, _) = try await URLSession.shared.upload(for: req, from: body)
        let obj = try? JSONSerialization.jsonObject(with: data)
        if let arr = obj as? [[String: Any]], let id = arr.first?["itemid"] as? Int { return id }
        if let d = obj as? [String: Any], let e = d["error"] as? String { throw APIError(message: e) }
        throw APIError(message: "Upload failed for \(name)")
    }

    // Downloads a file that is already part of the submission so it can be re-uploaded into a new draft.
    func downloadToTemp(_ f: FileRef) async throws -> URL {
        guard let s = f.fileurl, let u = fileURL(s) else { throw APIError(message: "Bad file link") }
        let (d, _) = try await URLSession.shared.data(from: u)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("keep-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(f.filename ?? "file")
        try d.write(to: dest)
        return dest
    }

    // A draft item id that has no files in it: saving it clears the submitted files.
    func emptyDraftId() -> Int { Int.random(in: 900_000_000...999_999_999) }

    private func throwIfWarnings(_ data: Data) throws {
        if let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
           let m = arr.first?["message"] as? String {
            throw APIError(message: m.plainText)
        }
    }

    func saveSubmission(assignId: Int, text: String?, draftItemId: Int?) async throws {
        var pd: [String: Any] = [:]
        if let t = text {
            let editor: [String: Any] = ["text": t, "format": 1, "itemid": 0]
            pd["onlinetext_editor"] = editor
        }
        if let f = draftItemId { pd["files_filemanager"] = f }
        let data = try await raw("mod_assign_save_submission", ["assignmentid": assignId, "plugindata": pd])
        try throwIfWarnings(data)
    }

    func submitForGrading(assignId: Int) async throws {
        let data = try await raw("mod_assign_submit_for_grading",
                                 ["assignmentid": assignId, "acceptsubmissionstatement": 1])
        try throwIfWarnings(data)
    }

    // Removes the student's own submission. Uses Moodle's remove-submission function; if the site does not
    // expose it to the mobile service, falls back to saving an empty submission (blank text, empty file area).
    func removeSubmission(assignId: Int, userid: Int, hasText: Bool, hasFiles: Bool) async throws {
        do {
            let data: Data
            do {
                data = try await raw("mod_assign_remove_submission", ["userid": userid, "assignid": assignId])
            } catch let e as APIError where e.code == "invalidparameter" {
                data = try await raw("mod_assign_remove_submission", ["userid": userid, "assignmentid": assignId])
            }
            if let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               (o["status"] as? Bool) == false || (o["status"] as? Int) == 0 {
                let m = ((o["warnings"] as? [[String: Any]])?.first?["message"] as? String)
                    ?? "Couldn't remove the submission"
                throw APIError(message: m.plainText, code: "removefailed")
            }
        } catch let e as APIError where e.code != "removefailed" {
            try await saveSubmission(assignId: assignId,
                                     text: hasText ? "" : nil,
                                     draftItemId: hasFiles ? emptyDraftId() : nil)
        }
    }
}

// MARK: - Attendance preloader (updates attendance in the background before the screen opens)

@MainActor
final class AttendancePreloader {
    static let shared = AttendancePreloader()

    struct Result {
        let userid: Int
        let summary: AttSummary?
        let submitLinks: [AttSubmitLink]
        let debugText: String
        let note: String?
        let fetchedAt: Date
    }

    private var cache: [Int: Result] = [:]
    private var inflight: [Int: Task<Result?, Never>] = [:]
    private let maxAge: TimeInterval = 90

    func fresh(_ moduleId: Int, userid: Int) -> Result? {
        guard let r = cache[moduleId], r.userid == userid, r.summary != nil,
              Date().timeIntervalSince(r.fetchedAt) < maxAge else { return nil }
        return r
    }

    func warm(modules: [Module], courseId: Int, userid: Int) {
        guard OfflineNet.shared.online, userid > 0 else { return }
        for m in modules where m.modname == "attendance" && m.uservisible != false {
            guard fresh(m.id, userid: userid) == nil, inflight[m.id] == nil else { continue }
            Task { _ = await fetch(module: m, courseId: courseId, userid: userid, force: false) }
        }
    }

    func fetch(module: Module, courseId: Int, userid: Int, force: Bool) async -> Result? {
        if !force, let hit = fresh(module.id, userid: userid) {
            return hit
        }
        if !force, let existing = inflight[module.id] {
            return await existing.value
        }

        let task = Task<Result?, Never> { @MainActor in
            defer { self.inflight[module.id] = nil }
            guard var c = URLComponents(string: module.url ?? "") else { return nil }
            var q = c.queryItems ?? []
            q.removeAll { $0.name == "view" }
            q.append(URLQueryItem(name: "view", value: "4"))   // 4 = all sessions
            c.queryItems = q
            guard let u = c.url else { return nil }

            let started = Date()
            guard let html = await MoodleAPI.shared.fetchHTML(u, userid: userid) else {
                OfflineQuality.shared.record(failed: true)
                return nil
            }
            var s = MoodleAPI.shared.parseAttendance(html)
            let result: Result
            if s.rows.isEmpty && s.records.isEmpty {
                let debug = await DebugLog.shared.text()
                let links = AttendanceSubmitParse.links(in: html, base: u)
                result = Result(userid: userid, summary: nil, submitLinks: links, debugText: debug,
                                note: "No attendance data found on the page.", fetchedAt: Date())
            } else {
                if s.maxPercent == nil || s.total == nil {
                    if let h = await MoodleAPI.shared.attendanceMobileContent(cmid: module.id, courseId: courseId, userid: userid) {
                        s.mergeMax(from: MoodleAPI.shared.parseAttendance(h))
                    }
                }
                if s.maxPercent == nil || s.total == nil {
                    for v in ["5", ""] {   // 5 = all sessions (incl. future); "" = the page's default view
                        guard var c2 = URLComponents(string: module.url ?? "") else { break }
                        var q2 = c2.queryItems ?? []
                        q2.removeAll { $0.name == "view" }
                        if !v.isEmpty { q2.append(URLQueryItem(name: "view", value: v)) }
                        c2.queryItems = q2
                        if let u2 = c2.url, let h2 = await MoodleAPI.shared.fetchHTML(u2, userid: userid) {
                            s.mergeMax(from: MoodleAPI.shared.parseAttendance(h2))
                        }
                        if s.maxPercent != nil || s.total != nil { break }
                    }
                }
                s.fillMax()
                if OfflineSettings.enabled { OfflineCache.saveObject(AttSaved.key(module.id), AttSaved(s)) }
                let debug: String
                if s.maxPercent == nil {
                    debug = "Max possible not found. total=\(s.total.map(String.init) ?? "nil") taken=\(s.taken.map(String.init) ?? "nil") earned=\(s.earned.map { String($0) } ?? "nil") possible=\(s.possible.map { String($0) } ?? "nil")\n" + (await DebugLog.shared.text()) + "\nPage text: " + s.sample
                } else {
                    debug = ""
                }
                var links = AttendanceSubmitParse.links(in: html, base: u)
                if links.isEmpty, var c3 = URLComponents(string: module.url ?? "") {
                    c3.queryItems = (c3.queryItems ?? []).filter { $0.name != "view" }
                    if let u3 = c3.url, let h3 = await MoodleAPI.shared.fetchHTML(u3, userid: userid, allowAutologin: false) {
                        links = AttendanceSubmitParse.links(in: h3, base: u3)
                    }
                }
                result = Result(userid: userid, summary: s, submitLinks: links, debugText: debug, note: nil, fetchedAt: Date())
                self.cache[module.id] = result
            }
            OfflineQuality.shared.record(seconds: Date().timeIntervalSince(started), bytes: html.utf8.count)
            return result
        }
        inflight[module.id] = task
        return await task.value
    }
}

// MARK: - Attendance screen (read-only)

struct AttendanceView: View {
    let module: Module
    var courseId = 0
    @EnvironmentObject var app: AppState
    @State private var summary: AttSummary?
    @State private var note: String? = "Loading attendance..."
    @State private var loading = true
    @State private var debugText = ""
    @State private var kindFilter: AttKind? = nil
    @State private var reversed = false
    @State private var savedAt: Date?       // set while the saved copy is shown (website not reachable / signed out)
    @State private var appeared = false
    @State private var retryAfter: Double = 0     // seconds until the screen tries again by itself (sign-in limit)
    @State private var retries = 0
    @State private var submitLinks: [AttSubmitLink] = []     // sessions open for the student's own submission
    @State private var submitting: AttSubmitLink?
    @State private var sending = false                      // a background submission is running
    @State private var toast: (text: String, ok: Bool)?
    @State private var marks: [String: String] = AttMarkStore.load()
    @ObservedObject private var net = OfflineMonitor.shared

    private var uid: Int { app.site?.userid ?? 0 }

    private var shown: [AttRecord] {
        let r = (summary?.records ?? []).filter { kindFilter == nil || $0.kind == kindFilter }
        return reversed ? r.reversed() : r
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                offlineNote
                submitCard
                maxCard
                summaryCard
                if let s = summary, !s.records.isEmpty {
                    filterBar(s)
                    sessionsCard
                }
                if loading {
                    ProgressView().tint(Theme.accent).frame(maxWidth: .infinity)
                }
                if !debugText.isEmpty {
                    DisclosureGroup("Details") {
                        Text(debugText)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(Theme.muted)
                            .textSelection(.enabled)
                    }
                    .foregroundColor(Theme.muted)
                }
                NavigationLink {
                    WebActivityView(url: URL(string: module.url ?? "") ?? Site.url, title: module.name)
                } label: {
                    Text("Open full report on website").font(Theme.font(.subheadline)).foregroundColor(Theme.accent)
                }
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader(module.name)
        .notebookBack()
        .overlay(alignment: .top) {
            if let t = toast { AppToast(text: t.text, ok: t.ok).padding(.top, 8).transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .refreshable { await loadSummary(force: true) }
        .navigationDestination(isPresented: Binding(get: { submitting != nil }, set: { if !$0 { submitting = nil } })) {
            if let l = submitting { AttendanceSubmitView(link: l, courseName: module.name) }
        }
        .onChange(of: submitting) { v in
            // back from the submit page: read the attendance again
            if v == nil { Task { await loadSummary(force: true) } }
        }
        .task {
            await loadSummary(force: false)
        }
        .task(id: retryAfter) {
            // Moodle allows one auto sign-in per 6 minutes: wait it out and try again, no manual relogin needed
            guard retryAfter > 0, retries < 4 else { return }
            try? await Task.sleep(nanoseconds: UInt64(retryAfter * 1_000_000_000))
            guard !Task.isCancelled else { return }
            retries += 1
            await loadSummary(force: true)
        }
        .onAppear {
            // back from the sign-in page: try the real page again
            if appeared, savedAt != nil { Task { await loadSummary(force: true) } }
            appeared = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .offlineBackOnline)) { _ in Task { await loadSummary(force: true) } }
        .onReceive(NotificationCenter.default.publisher(for: .syncApplied)) { _ in marks = AttMarkStore.load() }
    }

    // Small strip above everything: running on the saved copy, with a way to sign in again
    @ViewBuilder private var offlineNote: some View {
        if let d = savedAt {
            HStack(spacing: 8) {
                Image(systemName: "wifi.slash").font(Theme.font(.caption2))
                Text("Offline copy · saved " + d.formatted(date: .abbreviated, time: .shortened))
                    .font(Theme.font(.caption)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                if net.isOnline {
                    NavigationLink {
                        WebActivityView(url: URL(string: module.url ?? "") ?? Site.url, title: module.name)
                    } label: {
                        Text("Sign in again").font(Theme.font(.caption).weight(.semibold)).foregroundColor(Theme.accent)
                    }
                }
            }
            .foregroundColor(Theme.muted)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
        }
    }

    // Sessions the student records themselves (the site shows a "Submit attendance" link on the row)
    @ViewBuilder private var submitCard: some View {
        if savedAt == nil && !submitLinks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("SELF-SUBMISSION").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                ForEach(submitLinks) { l in
                    Button { Task { await submitInBackground([l]) } } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark.circle.fill").font(Theme.font(.title3))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Submit attendance").fontWeight(.semibold)
                                if !l.title.isEmpty { Text(l.title).font(Theme.font(.caption)).opacity(0.8) }
                            }
                            Spacer(minLength: 0)
                            if sending { ProgressView().tint(Theme.onAccent) }
                            else { Image(systemName: "chevron.right").font(Theme.font(.caption)) }
                        }
                        .foregroundColor(Theme.onAccent)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(sending)
                }
                if submitLinks.count > 1 {
                    Button { Task { await submitInBackground(submitLinks) } } label: {
                        Text("Submit all (\(submitLinks.count))").fontWeight(.semibold)
                            .foregroundColor(Theme.accent)
                            .frame(maxWidth: .infinity).padding(12)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.accent))
                    }
                    .buttonStyle(.plain)
                    .disabled(sending)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .glowCard()
        }
    }

    /// Sends the sessions one after the other without leaving this screen. A session that needs the user (password,
    /// a choice) opens the site's page instead; the rest are still sent.
    private func submitInBackground(_ links: [AttSubmitLink]) async {
        guard !sending else { return }
        sending = true
        var done = 0, firstProblem: String?, manual: AttSubmitLink?
        for l in links {
            switch await AttendanceBackgroundSubmit.submit(l, userid: uid) {
            case .done: done += 1
            case .needsYou(let m): if manual == nil { manual = l }; firstProblem = firstProblem ?? m
            case .failed(let m): firstProblem = firstProblem ?? m
            }
        }
        sending = false
        if done > 0 {
            show(done == 1 ? "Attendance submitted" : "\(done) attendances submitted", ok: true)
            await loadSummary(force: true)
        } else if let m = firstProblem {
            show(m, ok: false)
        }
        if done == 0, let l = manual { submitting = l }     // finish it by hand on the site's page
    }

    private func show(_ text: String, ok: Bool) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { toast = (text, ok) }
        Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            withAnimation(.easeOut(duration: 0.25)) { toast = nil }
        }
    }

    // ---- maximum possible (top of the screen) ----

    @ViewBuilder private var maxCard: some View {
        if let s = summary, let pct = s.maxPercent {
            VStack(alignment: .leading, spacing: 12) {
                Text("MAXIMUM POSSIBLE ATTENDANCE").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(pct).font(Theme.font(.largeTitle).bold()).foregroundColor(Theme.accent)
                    Text("if you attend every remaining session").font(Theme.font(.subheadline)).foregroundColor(Theme.txt)
                }
                if let p = Double(pct.replacingOccurrences(of: "%", with: "")) {
                    ProgressView(value: min(max(p, 0), 100), total: 100).tint(Theme.accent)
                }
                HStack(spacing: 14) {
                    if let pts = s.maxPoints { Text("\(pts) points").font(Theme.font(.caption)).foregroundColor(Theme.muted) }
                    if let t = s.total, let k = s.taken {
                        Text("\(k) of \(t) sessions taken").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                    }
                }
                if let k = s.absencesLeft() { absenceRow(k, s) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .glowCard()
        }
    }

    // How many absences are left before the final attendance would fall below 80%
    private func absenceRow(_ k: Int, _ s: AttSummary) -> some View {
        let limit = Int(AttSummary.limitPercent)
        let color: Color = k < 0 ? Tone.red : (k == 0 ? Tone.amber : Tone.green)
        let remaining: Int? = (s.total != nil && s.taken != nil) ? max(0, s.total! - s.taken!) : nil
        let title: String
        let detail: String
        if k < 0 {
            title = "Below \(limit)% even with full attendance"
            detail = "The most you can reach is \(s.maxPercent ?? "-")."
        } else if k == 0 {
            title = "No absences to spare"
            detail = "Your next absence takes you below \(limit)%."
        } else {
            title = "\(k) absence\(k == 1 ? "" : "s") available"
            detail = "Miss more than that and you drop below \(limit)%"
                + (remaining.map { " (\($0) sessions left)." } ?? ".")
        }
        return HStack(spacing: 12) {
            Text(k < 0 ? "!" : "\(k)")
                .font(Theme.font(.title).bold()).foregroundColor(color).frame(minWidth: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.font(.subheadline).weight(.semibold)).foregroundColor(Theme.txt)
                Text(detail).font(Theme.font(.caption)).foregroundColor(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(color.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // ---- summary ----

    @ViewBuilder private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ATTENDANCE").font(Theme.font(.caption)).foregroundColor(Theme.muted)
            if let s = summary {
                ForEach(Array(s.rows.enumerated()), id: \.offset) { i, r in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(r.1).font(i == 0 ? Theme.font(.largeTitle).bold() : Theme.font(.title3).bold()).foregroundColor(Theme.accent)
                            Text(r.0).foregroundColor(Theme.txt)
                        }
                        if i == 0, let p = Double(r.1.replacingOccurrences(of: "%", with: "")) {
                            ProgressView(value: min(max(p, 0), 100), total: 100).tint(Theme.accent)
                        }
                    }
                }
                if let p = s.points { Text(p).font(Theme.font(.caption)).foregroundColor(Theme.muted) }
                if !s.records.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(AttKind.allCases) { k in
                            let n = s.count(k)
                            if n > 0 { StatusPill(text: "\(k.rawValue) \(n)", color: k.color) }
                        }
                    }
                }
            } else if let n = note {
                Text(n).font(Theme.read(.subheadline)).foregroundColor(Theme.muted)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .glowCard()
    }

    // ---- sessions ----

    private func filterBar(_ s: AttSummary) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) {
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) { kindFilter = nil }
                } label: {
                    Text("All \(s.records.count)")
                        .fontWeight(kindFilter == nil ? .semibold : .regular)
                        .foregroundColor(kindFilter == nil ? Theme.accent : Theme.txt)
                }
                ForEach(AttKind.allCases) { k in
                    let n = s.count(k)
                    if n > 0 {
                        Button {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) { kindFilter = k }
                        } label: {
                            Text("\(k.rawValue) \(n)")
                                .fontWeight(kindFilter == k ? .semibold : .regular)
                                .foregroundColor(kindFilter == k ? Theme.accent : Theme.txt)
                        }
                    }
                }
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) { reversed.toggle() }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .rotationEffect(.degrees(reversed ? 180 : 0))
                        .foregroundColor(reversed ? Theme.accent : Theme.muted)
                }
            }
        }
    }

    private var sessionsCard: some View {
        VStack(spacing: 0) {
            ForEach(shown) { r in recordRow(r, showLine: r.id != shown.last?.id) }
            if shown.isEmpty {
                Text("No sessions with this status.").foregroundColor(Theme.muted).padding(14)
            }
        }
        .glowCard()
    }

    private func setMark(_ m: AttMark?, for key: String) {
        if let m { marks[key] = m.rawValue } else { marks.removeValue(forKey: key) }
        AttMarkStore.save(marks)
    }

    /// Under the status: tap to mark the session yourself. Marked sessions get a dashed outline so they
    /// can't be mistaken for the site's own status.
    private func markMenu(_ r: AttRecord) -> some View {
        let k = AttMarkStore.key(module.id, r)
        let cur = marks[k].flatMap { AttMark(rawValue: $0) }
        return Menu {
            ForEach(AttMark.allCases) { m in
                Button { setMark(m, for: k) } label: {
                    Label(m.rawValue, systemImage: cur == m ? "checkmark" : m.icon)
                }
            }
            if cur != nil {
                Button(role: .destructive) { setMark(nil, for: k) } label: { Label("Clear mark", systemImage: "trash") }
            }
        } label: {
            if let c = cur {
                HStack(spacing: 4) {
                    Image(systemName: c.icon)
                    Text(c.rawValue)
                }
                .font(Theme.font(.caption).weight(.semibold))
                .foregroundColor(c.color)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .overlay(Capsule().strokeBorder(c.color.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            } else {
                HStack(spacing: 3) {
                    Image(systemName: "tag")
                    Text("Mark")
                }
                .font(Theme.font(.caption))
                .foregroundColor(Theme.muted)
            }
        }
    }

    private func recordRow(_ r: AttRecord, showLine: Bool = true) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(r.date).fontWeight(.medium).foregroundColor(Theme.txt)
                if !r.time.isEmpty { Text(r.time).font(Theme.font(.caption)).foregroundColor(Theme.accent) }
                if !r.desc.isEmpty { Text(r.desc).font(Theme.font(.caption)).foregroundColor(Theme.muted) }
                if !r.remarks.isEmpty {
                    Text(AppLinks.plain(r.remarks)).font(Theme.font(.caption)).italic().foregroundColor(Theme.muted)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                StatusPill(text: r.status.isEmpty || r.status == "?" ? AttKind.pending.rawValue : r.status,
                           color: r.kind.color)
                markMenu(r)
                if !r.points.isEmpty {
                    Text(r.points).font(Theme.font(.caption)).foregroundColor(Theme.muted)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(Rectangle().fill(Theme.line).frame(height: showLine ? 1 : 0), alignment: .bottom)
    }

    private func applySavedCopy() -> Bool {
        guard OfflineSettings.enabled,
              let c: AttSaved = OfflineCache.loadObject(AttSaved.key(module.id)) else { return false }
        summary = c.summary
        savedAt = c.saved
        note = nil
        debugText = ""
        submitLinks = []
        return true
    }

    private func loadSummary(force: Bool = false) async {
        defer { loading = false }

        if !force, let hit = AttendancePreloader.shared.fresh(module.id, userid: uid) {
            retryAfter = 0; retries = 0
            summary = hit.summary
            submitLinks = hit.submitLinks
            debugText = hit.debugText
            note = hit.note
            savedAt = nil
            return
        }

        if !OfflineNet.shared.online {
            if !applySavedCopy() {
                note = "You're offline and there's no saved copy of this attendance yet."
            }
            return
        }

        let waitLimit = OfflineQuality.shared.waitLimit
        let fallbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(waitLimit * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if summary == nil { _ = applySavedCopy() }
        }
        defer { fallbackTask.cancel() }

        if let res = await AttendancePreloader.shared.fetch(module: module, courseId: courseId, userid: uid, force: force) {
            retryAfter = 0; retries = 0
            summary = res.summary
            submitLinks = res.submitLinks
            debugText = res.debugText
            note = res.note
            savedAt = nil
            return
        }

        if applySavedCopy() { return }
        let wait = MoodleAPI.shared.autologinWait
        retryAfter = wait > 0 ? wait + 5 : 0
        note = "Couldn't load your attendance." + (wait > 0
            ? " Moodle allows one auto sign-in per 6 minutes. Trying again by itself in about \(Int(wait / 60) + 1) min (or pull down)."
            : " Open any page in the Website tab to sign in, then pull down here to refresh.")
        debugText = await DebugLog.shared.text()
    }
}

// MARK: - Assignment screen with built-in submission (submit, edit, remove)

struct AssignmentView: View {
    let courseId: Int
    let module: Module
    @EnvironmentObject var app: AppState
    @State private var assign: Assign?
    @State private var status: StatusResp?
    @State private var loading: Bool
    @State private var ready: Bool
    @State private var error: String?
    @State private var message: String?
    @State private var text: String
    @State private var textLoaded: Bool
    @State private var picked: [URL] = []
    @State private var removedFiles: Set<String> = []
    @State private var showPicker = false
    @State private var confirmRemove = false
    @ObservedObject private var queue = OfflineQueue.shared
    @State private var busy = false
    @State private var introFiles: [IntroFile]      // files the lecturer attached to the assignment
    @State private var showShare = false
    @State private var sharePick: SharePick?             // submitted / feedback files being shared (picker sheet)
    @State private var graderName: String?
    /// Offline and nothing saved about this assignment yet: a basic form (text + files) is shown so it can still be queued
    @State private var limited = false

    init(courseId: Int, module: Module) {
        self.courseId = courseId
        self.module = module
        let snap = ActivityCache.shared.assignSnapshot(cmid: module.id)
        _assign = State(initialValue: snap?.assign)
        _status = State(initialValue: snap?.status)
        _introFiles = State(initialValue: snap?.assign.introattachments ?? [])
        _graderName = State(initialValue: snap?.graderName)
        _loading = State(initialValue: snap == nil)
        _ready = State(initialValue: snap != nil)
        if let snap {
            if let q = OfflineQueue.shared.job(for: snap.assign.id), q.kind == .save, let qt = q.text {
                _text = State(initialValue: qt)
                _textLoaded = State(initialValue: true)
            } else if let t = Self.extractText(snap.status) {
                _text = State(initialValue: t.plainText)
                _textLoaded = State(initialValue: true)
            } else {
                _text = State(initialValue: "")
                _textLoaded = State(initialValue: false)
            }
        } else {
            _text = State(initialValue: "")
            _textLoaded = State(initialValue: false)
        }
    }

    private var uid: Int { app.site?.userid ?? 0 }

    /// Stand-in for an assignment whose details aren't on the phone: its id is the activity's instance number
    private func fallbackAssign() -> Assign? {
        guard let inst = module.instance else { return nil }
        func plugin(_ p: String) -> [String: String] {
            ["subtype": "assignsubmission", "plugin": p, "name": "enabled", "value": "1"]
        }
        let json: [String: Any] = ["id": inst, "cmid": module.id, "name": module.name,
                                   "submissiondrafts": 0, "configs": [plugin("onlinetext"), plugin("file")]]
        guard let d = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(Assign.self, from: d)
    }

    private var existingFiles: [FileRef] {
        var out: [FileRef] = []
        let plugins = status?.lastattempt?.shown?.plugins ?? []
        for p in plugins where p.type == "file" {
            for area in p.fileareas ?? [] {
                out.append(contentsOf: area.files ?? [])
            }
        }
        return out
    }

    /// Submitted files the share sheet can offer
    private var shareableFiles: [ShareItem] {
        existingFiles.filter { $0.fileurl != nil }
            .map { ShareItem(id: $0.id, name: $0.filename ?? "File", url: $0.fileurl) }
    }

    /// Opens the same picker as the lecturer's attachments, with the tapped file ticked (the others can be added)
    private func shareSubmitted(_ f: FileRef) {
        sharePick = SharePick(items: shareableFiles, selected: [f.id])
    }

    private var feedbackFiles: [FileRef] {
        var out: [FileRef] = []
        let plugins = status?.feedback?.plugins ?? []
        for p in plugins where p.type == "file" {
            for area in p.fileareas ?? [] {
                out.append(contentsOf: area.files ?? [])
            }
        }
        return out
    }

    private var feedbackComments: String {
        let plugins = status?.feedback?.plugins ?? []
        for p in plugins where p.type == "comments" {
            if let t = p.editorfields?.first?.text {
                let clean = t.plainText
                if !clean.isEmpty { return clean }
            }
        }
        return ""
    }

    private var gradeDisplay: String {
        (status?.feedback?.gradefordisplay ?? "").plainText
    }

    private var compactGradeDisplay: String {
        gradeDisplay.replacingOccurrences(of: #"\.00\b"#, with: "", options: .regularExpression)
    }

    private var gradedDate: Int? {
        if let d = status?.feedback?.gradeddate, d > 0 { return d }
        if let m = status?.feedback?.grade?.timemodified, m > 0 { return m }
        return nil
    }

    private var isGraded: Bool {
        status?.lastattempt?.gradingstatus == "graded" || !gradeDisplay.isEmpty
    }

    private var feedbackShareableFiles: [ShareItem] {
        feedbackFiles.filter { $0.fileurl != nil }
            .map { ShareItem(id: $0.id, name: $0.filename ?? "File", url: $0.fileurl) }
    }

    private func shareButton(_ f: FileRef, items: [ShareItem]? = nil) -> some View {
        Button {
            sharePick = SharePick(items: items ?? shareableFiles, selected: [f.id])
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 17, weight: .regular))
                .foregroundColor(Theme.accent)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Share file")
    }

    private var subStatus: String { status?.lastattempt?.shown?.status ?? "" }
    private var canEdit: Bool { status?.lastattempt?.canedit?.value ?? true }
    private var hasSubmission: Bool { ["draft", "submitted", "reopened"].contains(subStatus) }

    private static func extractText(_ s: StatusResp?) -> String? {
        let plugins = s?.lastattempt?.shown?.plugins ?? []
        for p in plugins where p.type == "onlinetext" {
            if let t = p.editorfields?.first?.text { return t }
        }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let error { Text(error).font(Theme.font(.footnote)).foregroundColor(Theme.muted) }
                if ready, let a = assign {
                    progressCard(a)
                    if let intro = a.intro?.linkedText, !intro.characters.isEmpty {
                        Text(intro).foregroundColor(Theme.txt).tint(Theme.accent)
                            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .modifier(AssignCardModifier())
                    }
                    if !introFiles.isEmpty { attachmentsCard }
                    if isGraded || !feedbackComments.isEmpty || !feedbackFiles.isEmpty {
                        feedbackCard
                    }
                    QueuedNote(assignId: a.id)
                    if limited { limitedNote }
                    submissionCard(a)
                } else if loading {
                    AssignSkeletonView()
                }
                NavigationLink {
                    WebActivityView(url: URL(string: module.url ?? "") ?? Site.url, title: module.name)
                } label: {
                    Text("Open on website").font(Theme.font(.subheadline)).foregroundColor(Theme.accent)
                }
                .padding(.top, 2)
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader(module.name)
        .notebookBack()
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .offlineQueueSent)) { _ in Task { await load() } }
        // the connection came back while this screen showed the basic form: load the real details
        .onReceive(NotificationCenter.default.publisher(for: .offlineNetworkReturned)) { _ in
            if limited || assign == nil { Task { await load() } }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.item],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { addFiles(urls) }
        }
        .sheet(isPresented: $showShare) { SharePickerSheet(files: introFiles) }
        .sheet(item: $sharePick) { SharePickerSheet(items: $0.items, preselected: $0.selected) }
    }

    private var limitedNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
            Text("This assignment's details aren't saved on your phone yet, so you can still add text or files and submit. It is sent automatically when you're back online (the site refuses it if this assignment doesn't take that kind of submission).")
                .font(Theme.font(.caption)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundColor(Theme.muted)
        .padding(12)
        .background(Theme.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
    }

    // ---- lecturer's attached files (same as the "attachments" shown on the Moodle website) ----

    private var attachmentsCard: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 14) {
                Text("ATTACHMENTS")
                    .font(Theme.font(.caption))
                    .tracking(0.5)
                    .foregroundColor(Theme.muted)
                ForEach(introFiles) { f in
                    if let s = f.fileurl, let u = MoodleAPI.shared.fileURL(s) {
                        NavigationLink { FileViewer(url: u, title: f.filename ?? "File") } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(f.filename ?? "File")
                                    .font(Theme.font(.body))
                                    .foregroundColor(Theme.accent)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(2)
                                if let t = f.timemodified {
                                    Text(fmt(t))
                                        .font(Theme.font(.caption))
                                        .foregroundColor(Theme.muted)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Button { showShare = true } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundColor(Theme.accent)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share files")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(AssignCardModifier())
    }

    // ---- feedback card ----

    private var feedbackCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("FEEDBACK")
                .font(Theme.font(.caption))
                .tracking(0.5)
                .foregroundColor(Theme.muted)
                .padding(.bottom, 10)

            let metaRows: [(String, String, Color)] = {
                var r: [(String, String, Color)] = []
                if !gradeDisplay.isEmpty { r.append(("Grade", gradeDisplay, Theme.accent)) }
                if let gd = gradedDate, gd > 0 { r.append(("Graded on", fmt(gd), Theme.txt)) }
                if let gb = graderName, !gb.isEmpty { r.append(("Graded by", gb, Theme.txt)) }
                return r
            }()

            ForEach(Array(metaRows.enumerated()), id: \.offset) { idx, row in
                HStack(alignment: .top, spacing: 12) {
                    Text(row.0)
                        .font(Theme.font(.subheadline))
                        .foregroundColor(Theme.muted)
                    Spacer(minLength: 12)
                    Text(row.1)
                        .font(Theme.font(.subheadline).weight(row.0 == "Grade" ? .bold : .semibold))
                        .foregroundColor(row.2)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.vertical, 10)
                .overlay(
                    Rectangle()
                        .fill(Theme.line)
                        .frame(height: idx < metaRows.count - 1 ? 1 : 0),
                    alignment: .bottom
                )
            }

            if !feedbackComments.isEmpty {
                Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 12)
                Text("FEEDBACK COMMENTS")
                    .font(Theme.font(.caption))
                    .tracking(0.5)
                    .foregroundColor(Theme.muted)
                    .padding(.bottom, 6)
                Text(feedbackComments)
                    .font(Theme.font(.subheadline).weight(.semibold))
                    .foregroundColor(Theme.txt)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !feedbackFiles.isEmpty {
                Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 12)
                Text("FEEDBACK FILES")
                    .font(Theme.font(.caption))
                    .tracking(0.5)
                    .foregroundColor(Theme.muted)
                    .padding(.bottom, 8)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(feedbackFiles) { f in
                        if let s = f.fileurl, let u = MoodleAPI.shared.fileURL(s) {
                            HStack(alignment: .center, spacing: 12) {
                                NavigationLink { FileViewer(url: u, title: f.filename ?? "File") } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(f.filename ?? "File")
                                            .font(Theme.font(.body))
                                            .foregroundColor(Theme.accent)
                                            .multilineTextAlignment(.leading)
                                            .lineLimit(2)
                                        if let t = f.timemodified ?? gradedDate, t > 0 {
                                            Text(fmt(t))
                                                .font(Theme.font(.caption))
                                                .foregroundColor(Theme.muted)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                shareButton(f, items: feedbackShareableFiles)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(AssignCardModifier())
    }

    // ---- progress card (3-node timeline stepper) ----

    private static let stepperDateFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM yyyy"
        return f
    }()
    private static let stepperTimeFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        return f
    }()

    private func progressCard(_ a: Assign) -> some View {
        let submittedTime = (["submitted", "draft"].contains(subStatus) ? status?.lastattempt?.shown?.timemodified : nil)
        let isSubmitted = subStatus == "submitted" || isGraded
        let isDraft = subStatus == "draft"
        let dueTs = a.duedate ?? 0
        let nowTs = Int(Date().timeIntervalSince1970)
        let isOverdue = !isSubmitted && dueTs > 0 && dueTs < nowTs
        let showMarkMenu = uid > 0 && !AssignItem(a: a, courseId: courseId, courseName: "", status: status).submitted

        let pill: (text: String, color: Color) = {
            if isGraded { return ("Graded", Tone.green) }
            if isSubmitted { return ("Submitted", Tone.green) }
            let key = AssignmentMark.key(uid: uid, id: a.id)
            if uid > 0, let m = UserDefaults.standard.string(forKey: key), !m.isEmpty {
                return (m, Tone.green)
            }
            if isDraft { return ("Draft", Tone.amber) }
            if isOverdue { return ("Overdue", Tone.red) }
            return ("Not Submitted", Theme.muted)
        }()

        let line1Color: Color = (isSubmitted || isDraft) ? Theme.accent : Theme.line
        let line2Color: Color = isGraded ? Theme.accent : Theme.line

        let node1Filled = isSubmitted || isDraft
        let node1Stroke: Color = isOverdue ? Tone.red : Theme.accent
        let node2Filled = isGraded
        let node2Stroke: Color = (isSubmitted || isDraft) ? Theme.accent : (isOverdue ? Tone.red : Theme.line)
        let node3Filled = isGraded
        let node3Stroke: Color = Theme.line

        let summaryText: AttributedString? = {
            if isSubmitted, let st = submittedTime, st > 0, dueTs > 0 {
                let diff = dueTs - st
                let dur = quizFormatDuration(abs(diff))
                var str = AttributedString(diff >= 0 ? "Handed in " : "Handed in ")
                str.foregroundColor = Theme.muted
                var dPart = AttributedString(dur)
                dPart.foregroundColor = diff >= 0 ? Theme.accent : Tone.red
                dPart.font = Theme.font(.caption).weight(.semibold)
                var end = AttributedString(diff >= 0 ? " before the deadline." : " late.")
                end.foregroundColor = Theme.muted
                return str + dPart + end
            } else if !isSubmitted, dueTs > 0 {
                let diff = dueTs - nowTs
                let dur = quizFormatDuration(abs(diff))
                var str = AttributedString(diff >= 0 ? "Due in " : "Overdue by ")
                str.foregroundColor = Theme.muted
                var dPart = AttributedString(dur)
                dPart.foregroundColor = diff >= 0 ? Theme.accent : Tone.red
                dPart.font = Theme.font(.caption).weight(.semibold)
                var end = AttributedString(".")
                end.foregroundColor = Theme.muted
                return str + dPart + end
            }
            return nil
        }()

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("PROGRESS")
                    .font(Theme.font(.caption))
                    .tracking(0.5)
                    .foregroundColor(Theme.muted)
                Spacer()
                StatusPill(text: pill.text, color: pill.color)
            }

            VStack(spacing: 10) {
                GeometryReader { geo in
                    let w = geo.size.width
                    let seg = w / 3
                    let c1 = seg * 0.5
                    let c2 = seg * 1.5
                    let c3 = seg * 2.5
                    let cy: CGFloat = 7
                    ZStack(alignment: .leading) {
                        Path { p in
                            p.move(to: CGPoint(x: c1, y: cy))
                            p.addLine(to: CGPoint(x: c2, y: cy))
                        }
                        .stroke(line1Color, lineWidth: 2)

                        Path { p in
                            p.move(to: CGPoint(x: c2, y: cy))
                            p.addLine(to: CGPoint(x: c3, y: cy))
                        }
                        .stroke(line2Color, lineWidth: 2)

                        stepperNode(filled: node1Filled, stroke: node1Stroke)
                            .position(x: c1, y: cy)
                        stepperNode(filled: node2Filled, stroke: node2Stroke)
                            .position(x: c2, y: cy)
                        stepperNode(filled: node3Filled, stroke: node3Stroke)
                            .position(x: c3, y: cy)
                    }
                }
                .frame(height: 14)

                HStack(alignment: .top, spacing: 0) {
                    // Column 1: Submitted / Draft / Not Submitted
                    VStack(spacing: 4) {
                        Text(isSubmitted ? "Submitted" : (isDraft ? "Draft" : "Not Submitted"))
                            .font(Theme.font(.subheadline).weight(.semibold))
                            .foregroundColor((isSubmitted || isDraft) ? Theme.txt : Theme.muted)
                            .multilineTextAlignment(.center)
                        if let st = submittedTime, st > 0 {
                            let d = Date(timeIntervalSince1970: TimeInterval(st))
                            Text(Self.stepperDateFmt.string(from: d))
                                .font(Theme.font(.caption))
                                .foregroundColor(Theme.muted)
                            Text(Self.stepperTimeFmt.string(from: d))
                                .font(Theme.font(.caption))
                                .foregroundColor(Theme.muted)
                        } else if showMarkMenu {
                            AssignmentMarkMenu(key: AssignmentMark.key(uid: uid, id: a.id))
                        }
                    }
                    .frame(maxWidth: .infinity)

                    // Column 2: Due
                    VStack(spacing: 4) {
                        Text("Due")
                            .font(Theme.font(.subheadline).weight(.semibold))
                            .foregroundColor(Theme.txt)
                        if dueTs > 0 {
                            let d = Date(timeIntervalSince1970: TimeInterval(dueTs))
                            Text(Self.stepperDateFmt.string(from: d))
                                .font(Theme.font(.caption))
                                .foregroundColor(Theme.muted)
                            Text(Self.stepperTimeFmt.string(from: d))
                                .font(Theme.font(.caption))
                                .foregroundColor(Theme.muted)
                        } else {
                            Text("No due date")
                                .font(Theme.font(.caption))
                                .foregroundColor(Theme.muted)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    // Column 3: Graded / Not graded
                    VStack(spacing: 4) {
                        Text(isGraded ? "Graded" : "Not graded")
                            .font(Theme.font(.subheadline).weight(.semibold))
                            .foregroundColor(isGraded ? Theme.txt : Theme.muted)
                        if isGraded {
                            if !compactGradeDisplay.isEmpty {
                                Text(compactGradeDisplay)
                                    .font(Theme.font(.caption).weight(.semibold))
                                    .foregroundColor(Theme.accent)
                                    .multilineTextAlignment(.center)
                            }
                        } else {
                            Text("Grading\nstatus")
                                .font(Theme.font(.caption))
                                .foregroundColor(Theme.muted)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 2)

            if let summaryText {
                Rectangle().fill(Theme.line).frame(height: 1)
                Text(summaryText)
                    .font(Theme.font(.caption))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(AssignCardModifier())
    }

    private func stepperNode(filled: Bool, stroke: Color) -> some View {
        Circle()
            .fill(filled ? Theme.accent : Theme.surface)
            .frame(width: 13, height: 13)
            .overlay(
                Circle().stroke(filled ? Theme.accent : stroke, lineWidth: filled ? 0 : 2)
            )
    }

    // ---- submission UI ----

    @ViewBuilder private func submissionCard(_ a: Assign) -> some View {
        let fileOn = a.enabled("file")
        let textOn = a.enabled("onlinetext")
        VStack(alignment: .leading, spacing: 14) {
            Text("YOUR SUBMISSION")
                .font(Theme.font(.caption))
                .tracking(0.5)
                .foregroundColor(Theme.muted)
            if !(fileOn || textOn) {
                Text("This assignment doesn't accept online submissions.").foregroundColor(Theme.muted)
            } else if !canEdit {
                Text("Submission is locked.").foregroundColor(Theme.muted)
                ForEach(existingFiles) { f in fileLink(f) }
            } else {
                if fileOn { fileSection }
                if textOn { textSection }
                if let message { Text(message).font(Theme.font(.footnote)).foregroundColor(Theme.accent) }
                actionButtons(a)
                if hasSubmission { removeButton }
                if busy { ProgressView().tint(Theme.accent).frame(maxWidth: .infinity) }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .modifier(AssignCardModifier())
        .confirmationDialog("Remove your submission?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove submission", role: .destructive) { Task { await removeSubmission(a) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your submitted files and text will be deleted. You can submit again while the assignment is still open.")
        }
    }

    @ViewBuilder private var fileSection: some View {
        ForEach(existingFiles) { f in editableFileRow(f) }
        ForEach(picked, id: \.self) { u in
            HStack(spacing: 10) {
                Text(u.lastPathComponent)
                    .font(Theme.font(.body))
                    .foregroundColor(Theme.txt)
                    .lineLimit(1)
                Spacer()
                Button { picked.removeAll { $0 == u } } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(Theme.muted)
                }
            }
            .padding(.vertical, 2)
        }
        Button { showPicker = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "paperclip")
                Text("Add file")
            }
            .font(Theme.font(.subheadline).weight(.semibold))
            .foregroundColor(Theme.accent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.accent.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if !removedFiles.isEmpty {
            Text("\(removedFiles.count) file(s) will be removed when you save.")
                .font(Theme.font(.caption)).foregroundColor(Theme.muted)
        }
    }

    private var textSection: some View {
        TextEditor(text: $text)
            .scrollContentBackground(.hidden)
            .foregroundColor(Theme.txt)
            .frame(minHeight: 140)
            .padding(8)
            .background(Theme.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func actionButtons(_ a: Assign) -> some View {
        let usesDrafts = a.submissiondrafts == 1 && !limited
        let canSubmitDraft = subStatus == "draft" || status?.lastattempt?.cansubmit?.value == true
        let saveLabel = limited ? "Submit"
                      : hasSubmission ? (usesDrafts ? "Save changes" : "Update submission")
                                      : (usesDrafts ? "Save draft" : "Submit")
        VStack(spacing: 10) {
            Button { Task { await save(a, submit: limited) } } label: {
                Text(saveLabel)
                    .fontWeight(.bold).foregroundColor(Theme.onAccent)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(Theme.accent)
                    .clipShape(Capsule())
            }
            if usesDrafts && canSubmitDraft {
                Button { Task { await save(a, submit: true) } } label: {
                    Text("Submit for grading")
                        .fontWeight(.semibold).foregroundColor(Theme.txt)
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Theme.surface2)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                }
            }
        }
        .disabled(busy)
    }

    private var removeButton: some View {
        Button(role: .destructive) { confirmRemove = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "trash")
                Text("Remove submission")
            }
            .font(Theme.font(.subheadline).weight(.medium))
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .foregroundColor(Tone.red)
        }
        .disabled(busy)
    }

    // Read-only file row (locked submissions)
    @ViewBuilder private func fileLink(_ f: FileRef) -> some View {
        if let s = f.fileurl, let u = MoodleAPI.shared.fileURL(s) {
            HStack(spacing: 12) {
                NavigationLink { FileViewer(url: u, title: f.filename ?? "File") } label: {
                    Text(f.filename ?? "File")
                        .font(Theme.font(.body))
                        .foregroundColor(Theme.txt)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                shareButton(f)
            }
            .padding(.vertical, 2)
        }
    }

    // File row with a remove / undo button (editable submissions)
    @ViewBuilder private func editableFileRow(_ f: FileRef) -> some View {
        let removed = removedFiles.contains(f.id)
        HStack(spacing: 12) {
            if let s = f.fileurl, let u = MoodleAPI.shared.fileURL(s), !removed {
                NavigationLink { FileViewer(url: u, title: f.filename ?? "File") } label: {
                    Text(f.filename ?? "File")
                        .font(Theme.font(.body))
                        .foregroundColor(Theme.txt)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Text(f.filename ?? "File")
                    .font(Theme.font(.body))
                    .strikethrough()
                    .foregroundColor(Theme.muted)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !removed && f.fileurl != nil { shareButton(f) }
            Button {
                if removed { removedFiles.remove(f.id) } else { removedFiles.insert(f.id) }
            } label: {
                Image(systemName: removed ? "arrow.uturn.backward.circle" : "trash")
                    .font(.system(size: 17))
                    .foregroundColor(removed ? Theme.accent : Tone.red)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 2)
    }

    // ---- actions ----

    private func addFiles(_ urls: [URL]) {
        let tmp = FileManager.default.temporaryDirectory
        for u in urls {
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            let dest = tmp.appendingPathComponent(u.lastPathComponent)
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.copyItem(at: u, to: dest)
                picked.append(dest)
            } catch {
                message = "Couldn't read \(u.lastPathComponent)"
            }
        }
    }

    private func save(_ a: Assign, submit: Bool) async {
        busy = true; message = nil
        let keep = existingFiles.filter { !removedFiles.contains($0.id) }
        let job = SubmissionJob(
            kind: .save, assignId: a.id, name: a.name, due: a.duedate,
            text: a.enabled("onlinetext") && !(limited && text.isEmpty) ? text : nil,
            submit: submit,
            rebuildFiles: a.enabled("file") && (!picked.isEmpty || !removedFiles.isEmpty),
            keep: keep.map { KeptFile(name: $0.filename ?? "file", url: $0.fileurl ?? "") })
        do {
            try await MoodleAPI.shared.run(job, newFiles: picked)
            picked = []
            removedFiles = []
            if submit {
                message = "Submitted for grading."
            } else if hasSubmission {
                message = "Changes saved."
            } else {
                message = a.submissiondrafts == 1 ? "Draft saved." : "Submitted."
            }
            await loadStatus(a)
        } catch {
            if queue.shouldQueue(error) {
                // No internet: kept on the phone, sent automatically when it's back
                queue.enqueue(job, files: picked)
                picked = []
                removedFiles = []
                message = "No internet. Saved on your phone, it will be sent automatically when you're back online."
            } else {
                message = error.localizedDescription
            }
        }
        busy = false
    }

    private func removeSubmission(_ a: Assign) async {
        busy = true; message = nil
        let job = SubmissionJob(kind: .remove, assignId: a.id, name: a.name, due: a.duedate, userid: uid,
                                hasText: a.enabled("onlinetext"), hasFiles: a.enabled("file"))
        do {
            try await MoodleAPI.shared.run(job, newFiles: [])
            picked = []
            removedFiles = []
            text = ""
            textLoaded = false
            message = "Submission removed."
            await loadStatus(a)
        } catch {
            if queue.shouldQueue(error) {
                queue.enqueue(job, files: [])
                message = "No internet. The removal will be sent automatically when you're back online."
            } else {
                message = error.localizedDescription
            }
        }
        busy = false
    }

    private func resolveGraderName(from s: StatusResp?) async -> String? {
        guard let gid = s?.feedback?.grade?.grader, gid > 0 else { return nil }
        if let cached = ActivityCache.shared.graderName(for: gid) { return cached }
        if let users: [Person] = try? await MoodleAPI.shared.call(
            "core_user_get_users_by_field", ["field": "id", "values": [gid]]),
           let person = users.first {
            ActivityCache.shared.storeGraderName(person.displayName, for: gid)
            return person.displayName
        }
        return nil
    }

    private func loadStatus(_ a: Assign) async {
        let s: StatusResp? = try? await MoodleAPI.shared.call(
            "mod_assign_get_submission_status",
            ["assignid": a.id, "userid": uid])
        let resolvedGrader = await resolveGraderName(from: s)
        status = s
        if let resolvedGrader { graderName = resolvedGrader }
        if !textLoaded {
            // text typed while offline and still waiting to be sent takes priority over the site's copy
            if let q = queue.job(for: a.id), q.kind == .save, let qt = q.text { text = qt }
            else if let t = Self.extractText(s) { text = t.plainText }
            textLoaded = true
        }
        ActivityCache.shared.storeAssign(cmid: module.id, assign: a, status: s, graderName: resolvedGrader ?? graderName)
    }

    private func load() async {
        let wasReady = ready
        do {
            let knownId = assign?.id ?? ActivityCache.shared.warmedAssign(cmid: module.id)?.id ?? module.instance
            let matched: Assign?
            var freshStatus: StatusResp?

            if let aid = knownId, uid > 0 {
                async let assignReq: AssignResp = MoodleAPI.shared.call(
                    "mod_assign_get_assignments", ["courseids": [courseId]])
                async let statusReq: StatusResp? = try? await MoodleAPI.shared.call(
                    "mod_assign_get_submission_status", ["assignid": aid, "userid": uid])
                let r = try await assignReq
                matched = r.courses.first?.assignments.first { $0.cmid == module.id }
                freshStatus = await statusReq
                if let m = matched, m.id != aid {
                    freshStatus = try? await MoodleAPI.shared.call(
                        "mod_assign_get_submission_status", ["assignid": m.id, "userid": uid])
                }
            } else {
                let r: AssignResp = try await MoodleAPI.shared.call(
                    "mod_assign_get_assignments", ["courseids": [courseId]])
                matched = r.courses.first?.assignments.first { $0.cmid == module.id }
                if let m = matched, uid > 0 {
                    freshStatus = try? await MoodleAPI.shared.call(
                        "mod_assign_get_submission_status", ["assignid": m.id, "userid": uid])
                }
            }

            let freshGrader = await resolveGraderName(from: freshStatus)
            let commit = {
                assign = matched
                if freshStatus != nil || !wasReady {
                    status = freshStatus
                }
                introFiles = matched?.introattachments ?? []
                if let freshGrader { graderName = freshGrader }
                if !textLoaded, let m = matched {
                    if let q = queue.job(for: m.id), q.kind == .save, let qt = q.text { text = qt }
                    else if let t = Self.extractText(freshStatus ?? status) { text = t.plainText }
                    textLoaded = true
                }
                limited = false
                error = nil
                loading = false
                ready = matched != nil
            }
            if wasReady {
                commit()
            } else {
                withAnimation(.easeOut(duration: 0.18)) { commit() }
            }
            if let m = matched {
                ActivityCache.shared.storeAssign(cmid: module.id, assign: m, status: freshStatus ?? status, graderName: freshGrader ?? graderName)
            }
        } catch {
            if !(error is CancellationError) {
                if !ready, assign == nil, isOfflineError(error), OfflineSettings.enabled, let f = fallbackAssign() {
                    // no internet and nothing saved: basic form, so the submission can still be queued
                    let commit = {
                        assign = f
                        limited = true
                        self.error = nil
                        if !textLoaded {
                            if let q = queue.job(for: f.id), q.kind == .save, let qt = q.text { text = qt }
                            textLoaded = true
                        }
                        loading = false
                        ready = true
                    }
                    withAnimation(.easeOut(duration: 0.18)) { commit() }
                } else {
                    if !ready || !isOfflineError(error) {
                        self.error = error.localizedDescription
                    }
                    loading = false
                }
            }
        }
    }
}


// MARK: - Share

// Share icon in a themed tile (48pt = easy to tap). `tile: false` draws just the icon (same tap area).
struct ShareButtonLabel: View {
    var size: CGFloat = 48
    var tile = true
    var body: some View {
        ZStack {
            if tile {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface2)
                RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line, lineWidth: 1)
            }
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundColor(Theme.accent)
                .offset(y: -size * 0.02)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
    }
}

enum Sharer {
    /// Opens the iOS share sheet with the given files (Gemini and other apps appear in it).
    @MainActor static func present(_ urls: [URL]) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              var top = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let vc = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top.view
        vc.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY,
                                                              width: 0, height: 0)
        top.present(vc, animated: true)
    }
}

/// One file the picker can share (the lecturer's attachments or the student's submitted files)
struct ShareItem: Identifiable, Hashable {
    let id: String
    let name: String
    let url: String?
}

/// Submitted files offered in the picker, and which of them start ticked
struct SharePick: Identifiable {
    let id = UUID()
    let items: [ShareItem]
    let selected: Set<String>
}

struct SharePickerSheet: View {
    let files: [ShareItem]
    @State private var selected: Set<String>
    @State private var busy = false
    @State private var error: String?

    init(items: [ShareItem], preselected: Set<String>? = nil) {
        self.files = items
        _selected = State(initialValue: preselected ?? Set(items.map { $0.id }))
    }

    /// The lecturer's attached files, all ticked
    init(files: [IntroFile]) {
        self.init(items: files.map { ShareItem(id: $0.id, name: $0.filename ?? "File", url: $0.fileurl) })
    }

    private var allSelected: Bool { selected.count == files.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ShareButtonLabel(size: 40)
                Text("Share").font(Theme.font(.title3).bold()).foregroundColor(Theme.txt)
                Spacer()
            }
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                    selected = allSelected ? [] : Set(files.map { $0.id })
                }
            } label: {
                HStack {
                    Image(systemName: allSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundColor(allSelected ? Theme.accent : Theme.muted)
                    Text("Select all").foregroundColor(Theme.txt)
                    Spacer()
                    Text("\(selected.count) of \(files.count)").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                }
                .padding(14).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .glowCard()

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(files) { f in
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                                if selected.contains(f.id) { selected.remove(f.id) } else { selected.insert(f.id) }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected.contains(f.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(selected.contains(f.id) ? Theme.accent : Theme.muted)
                                Text(f.name).foregroundColor(Theme.txt).lineLimit(2)
                                Spacer(minLength: 0)
                            }
                            .padding(14).contentShape(Rectangle())
                            .overlay(Rectangle().fill(Theme.line).frame(height: f.id == files.last?.id ? 0 : 1), alignment: .bottom)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .glowCard()
            }

            if let error { Text(error).font(Theme.font(.footnote)).foregroundColor(.red.opacity(0.85)) }

            Button { Task { await send() } } label: {
                HStack {
                    if busy { ProgressView().tint(Theme.onAccent) }
                    Text(busy ? "Preparing..." : (selected.count == 1 ? "Share file" : "Share files"))
                        .fontWeight(.semibold)
                }
                .foregroundColor(Theme.onAccent)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(Theme.accent.opacity(selected.isEmpty ? 0.35 : 1))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(selected.isEmpty || busy)
        }
        .padding(16)
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(ThemeStore.shared.theme.scheme)
        .presentationDetents([.medium, .large])
    }

    private func send() async {
        busy = true; error = nil
        defer { busy = false }
        do {
            var urls: [URL] = []
            for f in files where selected.contains(f.id) {
                guard let s = f.url, let u = MoodleAPI.shared.fileURL(s) else { continue }
                let (d, _) = try await URLSession.shared.data(from: u)
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let dest = dir.appendingPathComponent(f.name)
                try d.write(to: dest)
                urls.append(dest)
            }
            guard !urls.isEmpty else { error = "Couldn't download the selected files."; return }
            Sharer.present(urls)
        } catch {
            self.error = error.localizedDescription
        }
    }
}


// MARK: - Links in native text

enum AppLinks {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "(?:^|\\s)" + name + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = re.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for index in 1..<match.numberOfRanges {
            if let range = Range(match.range(at: index), in: tag) { return String(tag[range]) }
        }
        return nil
    }

    static func isSiteFile(_ url: URL) -> Bool {
        url.scheme?.lowercased() == Site.url.scheme?.lowercased()
            && url.host?.lowercased() == Site.url.host?.lowercased()
            && url.port == Site.url.port
            && url.path.split(separator: "/").contains("pluginfile.php")
    }

    static func resolve(_ raw: String) -> URL? {
        let target = raw.decodedEntities.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, !target.hasPrefix("#"),
              let url = URL(string: target, relativeTo: Site.url)?.absoluteURL,
              ["https", "http", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return isSiteFile(url) ? MoodleAPI.shared.fileURL(url.absoluteString) : url
    }

    static func detect(in text: inout AttributedString, color: Color) {
        let plain = String(text.characters)
        for match in detector?.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) ?? [] {
            guard let url = match.url.flatMap({ resolve($0.absoluteString) }),
                  let range = Range(match.range, in: plain),
                  let lower = AttributedString.Index(range.lowerBound, within: text),
                  let upper = AttributedString.Index(range.upperBound, within: text),
                  text[lower..<upper].runs.allSatisfy({ $0.link == nil }) else { continue }
            text[lower..<upper].link = url
        }
        let linkedRanges = text.runs.filter { $0.link != nil }.map(\.range)
        for range in linkedRanges {
            text[range].foregroundColor = color
            text[range].underlineStyle = .single
        }
    }

    static func plain(_ string: String) -> AttributedString {
        var text = AttributedString(string)
        detect(in: &text, color: Theme.accent)
        return text
    }
}

extension String {
    /// Turns Moodle HTML into display text where <a href> links and bare URLs are tappable.
    var linkedText: AttributedString { linkedText(linkColor: Theme.accent) }

    func linkedText(linkColor: Color) -> AttributedString {
        func clean(_ h: String) -> String {
            h.replacingOccurrences(of: "<br\\s*/?>|</p>|</div>|</li>|</h[1-6]>", with: "\n",
                                   options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .decodedEntities
        }
        var pieces: [(String, URL?)] = []
        let ns = self as NSString
        var last = 0
        if let re = try? NSRegularExpression(pattern: "<a\\b([^>]*)>([\\s\\S]*?)</a\\s*>",
                                             options: [.caseInsensitive]) {
            for m in re.matches(in: self, range: NSRange(location: 0, length: ns.length)) {
                pieces.append((clean(ns.substring(with: NSRange(location: last, length: m.range.location - last))), nil))
                let label = clean(ns.substring(with: m.range(at: 2))).trimmingCharacters(in: .whitespacesAndNewlines)
                let href = AppLinks.attribute("href", in: ns.substring(with: m.range(at: 1))) ?? ""
                pieces.append((label.isEmpty ? href.decodedEntities : label, AppLinks.resolve(href)))
                last = m.range.location + m.range.length
            }
        }
        pieces.append((clean(ns.substring(from: last)), nil))

        // trim the very start / end
        if let f = pieces.first, f.1 == nil {
            pieces[0].0 = String(f.0.drop(while: { $0.isWhitespace || $0.isNewline }))
        }
        if let l = pieces.last, l.1 == nil {
            var t = l.0
            while let c = t.last, c.isWhitespace || c.isNewline { t.removeLast() }
            pieces[pieces.count - 1].0 = t
        }

        var out = AttributedString()
        for (text, url) in pieces {
            var part = AttributedString(text)
            if let url { part.link = url }
            out += part
        }
        AppLinks.detect(in: &out, color: linkColor)
        return out
    }
}

private struct AssignmentMarkMenu: View {
    @AppStorage private var value: String
    @AppStorage private var markedAt: Int

    init(key: String) {
        _value = AppStorage(wrappedValue: "", key)
        _markedAt = AppStorage(wrappedValue: 0, AssignmentMark.dateKey(for: key))
    }

    var body: some View {
        Menu {
            ForEach(AssignmentMark.allCases, id: \.self) { mark in
                Button(mark.rawValue) { set(mark.rawValue) }
            }
            if !value.isEmpty { Button("Clear mark") { set("") } }
        } label: {
            Text(value.isEmpty ? "Mark as done" : value)
                .font(Theme.font(.subheadline).weight(.medium))
                .foregroundColor(value.isEmpty ? Theme.accent : Tone.green)
        }
    }

    private func set(_ label: String) {
        markedAt = label.isEmpty ? 0 : Int(Date().timeIntervalSince1970)
        value = label
        NotificationCenter.default.post(name: AssignmentMark.changed, object: nil)
    }
}

private struct AssignCardModifier: ViewModifier {
    var radius: CGFloat = 14
    var border: Color = Theme.line
    @ObservedObject private var themes = ThemeStore.shared

    func body(content: Content) -> some View {
        content
            .glowCard(radius: radius)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius(radius), style: .continuous)
                    .stroke(border, lineWidth: themes.theme.palette.card == .glow ? 1 : 0)
            )
    }
}
