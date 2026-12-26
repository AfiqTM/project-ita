import SwiftUI
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Noticeboard
//
// A page next to "My courses" (swipe right) listing changes to classes: cancelled, online, another venue,
// rescheduled (and other short notices). Entries come from two places:
//   1. The announcements of every subject. Each new announcement is read by AI (Workers AI, through the same
//      free Cloudflare server as Auto Attendance: Server/worker.js, POST /classify). When the server isn't set up,
//      or doesn't answer, a built-in keyword reader (DailyRules) is used instead.
//   2. The user, with the + button (also used to correct anything that was detected wrongly).
// Everything is saved on the phone. Announcements are only re-read when they are new or were edited.

// MARK: Model

enum DailyKind: String, Codable, CaseIterable, Identifiable {
    case cancelled, online, venue, rescheduled, assignment, quiz, note
    var id: String { rawValue }

    var title: String {
        switch self {
        case .cancelled: return "Cancelled"
        case .online: return "Online"
        case .venue: return "New venue"
        case .rescheduled: return "Rescheduled"
        case .assignment: return "Assignment"
        case .quiz: return "Quiz / Test"
        case .note: return "Notice"
        }
    }
    /// Assignments and quizzes no longer belong in Noticeboard (they have their own places: Tasks, the course page).
    /// The cases stay only so that old saved data still decodes; nothing creates or shows them any more.
    var isWork: Bool { self == .assignment || self == .quiz }
    /// The kinds Noticeboard offers (filter row, Add / Edit)
    static var shown: [DailyKind] { allCases.filter { !$0.isWork } }
    var icon: String {
        switch self {
        case .cancelled: return "xmark.circle"
        case .online: return "video"
        case .venue: return "mappin.and.ellipse"
        case .rescheduled: return "calendar.badge.clock"
        case .assignment: return "square.and.pencil"
        case .quiz: return "questionmark.circle"
        case .note: return "info.circle"
        }
    }
    var color: Color {
        switch self {
        case .cancelled: return Color(red: 0.92, green: 0.38, blue: 0.38)
        case .online: return Color(red: 0.36, green: 0.66, blue: 0.96)
        case .venue: return Color(red: 0.96, green: 0.66, blue: 0.30)
        case .rescheduled: return Color(red: 0.72, green: 0.58, blue: 0.96)
        case .assignment: return Color(red: 0.42, green: 0.80, blue: 0.62)
        case .quiz: return Color(red: 0.94, green: 0.80, blue: 0.36)
        case .note: return Theme.accent
        }
    }
}

struct DailyEntry: Codable, Identifiable, Hashable {
    enum Source: String, Codable { case announcement, manual, screenshot }

    var id: String
    var kind: DailyKind
    var courseId: Int?
    var courseName: String?          // clean subject name, saved so old entries still read well
    var summary: String
    var classDate: Date?             // the day of the class this is about (start of day)
    var startMin: Int?               // its time, minutes since midnight
    var newDate: Date?               // rescheduled: the new day
    var newStartMin: Int?
    var venue: String?               // the new room / the online platform
    var notes: String?
    var source: Source
    var byAI: Bool?
    var discussionId: Int?           // the announcement it came from
    var announcementTitle: String?
    var postedAt: Date
    var edited: Bool?                // the user changed it: never overwritten by a new scan
    var hidden: Bool?                // the user removed it: stays removed
    var updated: Date
    var fullText: String?            // the whole announcement / message it was read from (shown in the entry's sheet)

    /// Same announcement + same kind + same day always gives the same id, so a re-read never duplicates
    static func makeID(discussion: Int, kind: DailyKind, day: Date?) -> String {
        let d = day.map { String(Int($0.timeIntervalSince1970 / 86400)) } ?? "x"
        return "a\(discussion)-\(kind.rawValue)-\(d)"
    }

    /// The day that matters to the student: the new day when it was moved, otherwise the class day
    var relevantDate: Date? { newDate ?? classDate }

    func isPast(_ now: Date = Date()) -> Bool {
        if let d = relevantDate { return d < Calendar.current.startOfDay(for: now) }
        return now.timeIntervalSince(postedAt) > 7 * 86400
    }
}

struct DailyDraft {
    var kind: DailyKind
    var classDate: Date?
    var startMin: Int?
    var newDate: Date?
    var newStartMin: Int?
    var venue: String?
    var summary: String
}

// MARK: Store + announcement scanner

struct ForumInfo: Decodable {
    let id: Int
    let course: Int
    let type: String?
    let name: String?
}

@MainActor
final class DailyInfoStore: ObservableObject {
    static let shared = DailyInfoStore()
    private static let key = "dailyinfo.v1"
    private static let lookbackDays = 21          // announcements older than this are not read
    private static let keepDays = 60              // detected entries older than this are dropped
    private static let minGap: TimeInterval = 60 * 60            // between normal scans (a forced refresh ignores it)
    private static let fullScanGap: TimeInterval = 24 * 3600     // a scan of every subject at least this often (safety net)
    /// Automatic scans (opening the app / Noticeboard, coming back online) are switched off for now: only the refresh
    /// button and pull-to-refresh read the announcements. Set to true to bring them back (they then use the notification
    /// trigger described at scan(), so they stay cheap).
    private static let autoScan = false

    @Published private(set) var entries: [DailyEntry] = []
    @Published private(set) var seen: Set<String> = []
    @Published private(set) var scanning = false
    @Published private(set) var lastScan: Date?
    private var lastFullScan: Date?                 // the last time every subject was read
    @Published private(set) var scanNote: String?
    private var processed: [String: String] = [:]   // "d<discussion>" -> "<created>-<length>|ai" or "|rules"

    private struct Saved: Codable {
        var entries: [DailyEntry]
        var seen: [String]
        var processed: [String: String]
        var lastScan: Date?
        var version: Int?
        var lastFullScan: Date?
    }
    private static let version = 4          // 4: summaries are not cropped any more and carry the links: read the announcements again
                                                    // 3: assignments and quizzes are no longer part of Noticeboard

    /// Adds what was read from a screenshot (Back Tap / the photo picker): one entry per change found
    @discardableResult
    func addCaptured(_ drafts: [DailyDraft], course: Course?, text: String) -> [DailyEntry] {
        let now = Date()
        var added: [DailyEntry] = []
        for d in drafts where !d.kind.isWork {
            // the same thing sent twice (two screenshots of one announcement, or its reminder) is kept once
            if let same = entries.first(where: {
                $0.hidden != true && $0.kind == d.kind && $0.courseId == course?.id
                    && $0.classDate == d.classDate && $0.newDate == d.newDate
                    && ($0.kind != .venue || $0.venue == d.venue)
            }) {
                added.append(same)
                continue
            }
            let e = DailyEntry(
                id: "s" + UUID().uuidString, kind: d.kind, courseId: course?.id, courseName: course?.subjectName,
                summary: DailyText.withLinks(d.summary, DailyText.links(html: nil, text: text)),
                classDate: d.classDate, startMin: d.startMin, newDate: d.newDate,
                newStartMin: d.newStartMin, venue: d.venue, notes: nil, source: .screenshot, byAI: nil,
                discussionId: nil, announcementTitle: nil, postedAt: now, edited: nil, hidden: nil, updated: now,
                fullText: String(text.prefix(DailyText.fullLimit)))
            entries.append(e)
            added.append(e)
        }
        save()
        return added
    }

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.key),
           let s = try? JSONDecoder().decode(Saved.self, from: d) {
            entries = s.entries.filter { !$0.kind.isWork }      // assignments / quizzes saved by an older version
            seen = Set(s.seen)
            processed = (s.version ?? 1) < Self.version ? [:] : s.processed   // read the announcements again for the new kinds
            lastScan = (s.version ?? 1) < Self.version ? nil : s.lastScan
            lastFullScan = (s.version ?? 1) < Self.version ? nil : s.lastFullScan
            NotificationManager.shared.scheduleDailyReminders(entries)
        }
    }

    private func save() {
        let s = Saved(entries: entries, seen: Array(seen), processed: processed, lastScan: lastScan, version: Self.version,
                      lastFullScan: lastFullScan)
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.key) }
        NotificationManager.shared.scheduleDailyReminders(entries)    // a reminder 1 h before each class
    }

    /// Detected changes that are still ahead and not looked at yet (dot next to the greeting on My courses)
    var unseenCount: Int {
        entries.filter { $0.hidden != true && $0.source != .manual && !seen.contains($0.id) && !$0.isPast() }.count
    }
    var unseenIDs: Set<String> {
        Set(entries.filter { $0.hidden != true && !seen.contains($0.id) }.map { $0.id })
    }

    func markAllSeen() {
        let ids = entries.map { $0.id }
        guard !Set(ids).isSubset(of: seen) else { return }
        seen.formUnion(ids)
        save()
    }

    // MARK: edits

    func add(_ e: DailyEntry) {
        entries.append(e)
        seen.insert(e.id)
        save()
    }
    func update(_ e: DailyEntry) {
        guard let i = entries.firstIndex(where: { $0.id == e.id }) else { return }
        var n = e
        n.edited = true
        n.updated = Date()
        entries[i] = n
        seen.insert(n.id)
        save()
    }
    /// Your own entries are deleted; detected ones are only hidden (so the next scan doesn't bring them back)
    func remove(_ id: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        if entries[i].source != .announcement { entries.remove(at: i) }
        else { entries[i].hidden = true; entries[i].updated = Date() }
        save()
    }
    func unhide(_ id: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].hidden = false
        entries[i].updated = Date()
        save()
    }
    func clear() {
        entries = []; seen = []; processed = [:]; lastScan = nil; lastFullScan = nil; scanNote = nil
        UserDefaults.standard.removeObject(forKey: Self.key)
        NotificationManager.shared.scheduleDailyReminders([])
    }

    // MARK: scan

    private struct Candidate {
        let course: Course
        let disc: Discussion
        let text: String
        let html: String          // the message as Moodle sent it: the links are only in here
        let posted: Date
        let sig: String
    }

    private struct CourseModuleResp: Decodable {
        struct CM: Decodable { let course: Int }
        let cm: CM
    }

    /// What the notifications feed says: announcement posts newer than `since`, and the subjects they are in.
    /// `.unknown` = a post was found but its subject couldn't be worked out (read everything to be safe).
    private enum Trigger {
        case none
        case courses([Course])
        case unknown
    }

    /// Reads the notifications feed (shared with the alerts check, see NotificationManager.popupFeed) and picks out the
    /// announcements / news forum posts that arrived since `since`. nil = the feed couldn't be read.
    private func announcementTrigger(courses: [Course], since: Date) async -> Trigger? {
        let uid = NotificationManager.shared.knownUserID
        guard uid > 0 else { return .unknown }       // no alerts check has run yet, so no user to ask for
        guard let feed = await NotificationManager.shared.popupFeed(uid: uid, maxAge: 120) else { return nil }
        // a little margin for the difference between the server's clock and the phone's
        let from = since.addingTimeInterval(-120).timeIntervalSince1970
        let fresh = feed.notifications.filter { n in
            guard n.component == "mod_forum", let t = n.timecreated, TimeInterval(t) > from else { return false }
            let text = ((n.subject ?? "") + " " + (n.smallmessage ?? "")).lowercased()
            return text.contains("announcement") || text.contains("news") || text.contains("pengumuman")
        }
        if fresh.isEmpty { return Trigger.none }
        var found: [Int: Course] = [:]
        for n in fresh {
            guard let c = await course(of: n, in: courses) else { return .unknown }
            found[c.id] = c
        }
        return .courses(Array(found.values))
    }

    /// The subject a notification belongs to: its own course data, else its course module (one cheap request), else the
    /// course name written in it (only when exactly one subject matches)
    private func course(of n: Notif, in courses: [Course]) async -> Course? {
        if let id = n.customdata?.courseid, let c = courses.first(where: { $0.id == id }) { return c }
        if let cmid = n.customdata?.cmid,
           let r: CourseModuleResp = try? await MoodleAPI.shared.call("core_course_get_course_module", ["cmid": cmid]),
           let c = courses.first(where: { $0.id == r.cm.course }) { return c }
        let hay = ((n.subject ?? "") + " " + (n.smallmessage ?? "")).plainText.lowercased()
        var best: [Course] = []
        var bestLen = 0
        for c in courses {
            let longest = [c.shortname ?? "", c.fullname, c.subjectName]
                .filter { $0.count >= 4 && hay.contains($0.lowercased()) }
                .map { $0.count }.max() ?? 0
            if longest > bestLen { best = [c]; bestLen = longest } else if longest == bestLen && longest > 0 { best.append(c) }
        }
        return best.count == 1 ? best[0] : nil
    }

    /// Reads new announcements and adds what changed in class.
    ///
    /// Normal scan (at most once an hour): the notifications feed is read first, and only the subjects that got a new
    /// announcement post are read (their forum, their discussions). No new post = nothing else is asked for.
    /// Every subject is read when the last full scan is more than 24 hours old, when this is the first scan, when a post's
    /// subject can't be worked out, and always when `force` is true (pull to refresh, the refresh button).
    func scan(courses: [Course], force: Bool = false) async {
        guard !scanning, !courses.isEmpty else { return }
        if !force && !Self.autoScan { return }
        if !force, let l = lastScan, Date().timeIntervalSince(l) < Self.minGap { return }
        scanning = true
        defer { scanning = false }
        let api = MoodleAPI.shared
        let started = Date()

        var targets = courses
        var full = true
        if !force, let last = lastScan, let lastFull = lastFullScan, started.timeIntervalSince(lastFull) <= Self.fullScanGap {
            guard let trigger = await announcementTrigger(courses: courses, since: last) else { return }   // offline: try again later
            switch trigger {
            case .none:
                lastScan = started          // nothing new: no forum listing, no discussion fetches
                save()
                return
            case .courses(let cs):
                targets = cs
                full = false
            case .unknown:
                break                        // read everything
            }
        }

        // 1. the announcements forum of each subject to read (type "news"; otherwise a forum named announcements/news)
        var forum: [Int: Int] = [:]
        let found: [ForumInfo]? = try? await api.call("mod_forum_get_forums_by_courses",
                                                      ["courseids": targets.map { $0.id }])
        for f in found ?? [] where f.type == "news" {
            if forum[f.course] == nil { forum[f.course] = f.id }
        }
        for c in targets where forum[c.id] == nil {
            let secs = await OfflinePrefetch.contents(c.id)
            let mods = (secs ?? []).flatMap { $0.modules }.filter { $0.modname == "forum" && $0.instance != nil }
            let pick = mods.first { m in
                let n = m.name.lowercased()
                return n.contains("announce") || n.contains("news")
            }
            if let id = pick?.instance { forum[c.id] = id }
        }

        // 2. new or edited announcements
        let since = Date().addingTimeInterval(-Double(Self.lookbackDays) * 86400)
        let aiReady = DailyInfoAI.ready
        var cands: [Candidate] = []
        var reached = 0
        for c in targets {
            guard let fid = forum[c.id] else { continue }
            guard let r: DiscResp = try? await api.call("mod_forum_get_forum_discussions",
                                                        ["forumid": fid, "perpage": 20]) else { continue }
            reached += 1
            for d in r.discussions {
                guard let created = d.created, created > 0 else { continue }
                let posted = Date(timeIntervalSince1970: TimeInterval(created))
                guard posted >= since else { continue }
                let text = (d.message ?? "").plainText
                let sig = "\(created)-\(text.count)"
                let mark = processed["d\(d.discussion)"]
                let upToDate = mark.map { $0.hasPrefix(sig + "|") && !($0.hasSuffix("|rules") && aiReady) } ?? false
                if !upToDate { cands.append(Candidate(course: c, disc: d, text: text, html: d.message ?? "", posted: posted, sig: sig)) }
            }
        }

        // 3. Primary: Gemini 2.5 Flash (via server, with Workers AI fallback).
        //    Fallback 1: on-device Apple Foundation Models (iPhone 15 Pro / 16+ on iOS 26+).
        //    Fallback 2: built-in keyword reader (DailyRules).
        var ai: [String: [DailyDraft]] = [:]
        if !cands.isEmpty {
            DevLog.add(.ai, "Scan: \(cands.count) new or edited announcement(s), server AI "
                       + (aiReady ? "on" : "off")
                       + (DailyInfoAppleAI.isAvailable ? ", Apple Intelligence on-device ready" : ""), ok: aiReady || DailyInfoAppleAI.isAvailable)
        }
        if aiReady && !cands.isEmpty {
            ai = await DailyInfoAI.classify(cands.map {
                DailyInfoAI.Item(id: "d\($0.disc.discussion)", course: $0.course.subjectName, posted: $0.posted,
                                 title: $0.disc.name ?? $0.disc.subject ?? "", text: $0.text)
            })
        }
        for cand in cands {
            let key = "d\(cand.disc.discussion)"
            let title = cand.disc.name ?? cand.disc.subject ?? ""
            var byAI = ai[key] != nil
            var drafts = ai[key]
            if drafts == nil && DailyInfoAppleAI.isAvailable {
                let onDevice = await DailyInfoAppleAI.classify(
                    course: cand.course.subjectName, title: title, text: cand.text, posted: cand.posted)
                if let onDevice {
                    drafts = onDevice
                    byAI = true
                    DevLog.add(.ai, "\(key) [\(cand.course.subjectName)]: Apple on-device AI found \(onDevice.count) change(s)", ok: true)
                }
            }
            let finalDrafts = drafts ?? DailyRules.classify(title: title, text: cand.text, posted: cand.posted)
            apply(finalDrafts, course: cand.course, disc: cand.disc, posted: cand.posted, byAI: byAI,
                  text: cand.text, html: cand.html)
            processed[key] = cand.sig + (byAI ? "|ai" : "|rules")
        }

        // 4. tidy up and remember
        let cutoff = Date().addingTimeInterval(-Double(Self.keepDays) * 86400)
        entries.removeAll { e in
            e.source == .announcement && (e.relevantDate ?? e.postedAt) < cutoff
        }
        if reached > 0 {
            lastScan = started
            if full { lastFullScan = started }
        }
        if reached == 0 { scanNote = "Couldn't read the announcements. Showing what was saved." }
        else { scanNote = nil }
        save()
    }

    /// Replaces what was detected from one announcement. Entries the user edited or hid are left alone.
    private func apply(_ drafts: [DailyDraft], course: Course, disc: Discussion, posted: Date, byAI: Bool,
                       text: String, html: String) {
        let links = DailyText.links(html: html, text: text)
        let full = String(text.prefix(DailyText.fullLimit))
        let did = disc.discussion
        var keep: [DailyEntry] = []
        for e in entries {
            if e.discussionId == did && e.source == .announcement && e.edited != true && e.hidden != true { continue }
            keep.append(e)
        }
        for d in drafts where !d.kind.isWork {
            let id = DailyEntry.makeID(discussion: did, kind: d.kind, day: d.classDate ?? d.newDate)
            if keep.contains(where: { $0.id == id }) { continue }
            keep.append(DailyEntry(
                id: id, kind: d.kind, courseId: course.id, courseName: course.subjectName,
                summary: DailyText.withLinks(d.summary, links),
                classDate: d.classDate, startMin: d.startMin, newDate: d.newDate, newStartMin: d.newStartMin,
                venue: d.venue, notes: nil, source: .announcement, byAI: byAI, discussionId: did,
                announcementTitle: disc.name ?? disc.subject, postedAt: posted, edited: nil, hidden: nil,
                updated: Date(), fullText: full))
        }
        entries = keep
    }
}

// MARK: - Text helpers: links and the full message

enum DailyText {
    static let fullLimit = 6000       // how much of the original message is kept with an entry
    static let aiLimit = 6000         // how much of it is sent to the AI (the server cuts at the same size)

    /// Web links in a message: the href of every <a> in the HTML Moodle sent (the shown text of a link is often just a
    /// word), plus any address written out in the text. In reading order, no repeats, at most 5.
    static func links(html: String?, text: String) -> [String] {
        var out: [String] = []
        func add(_ raw: String) {
            var u = raw.replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
            while let last = u.last, ".,;:)]}>\"'".contains(last) { u.removeLast() }
            guard let url = URL(string: u), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  url.host != nil, !out.contains(u) else { return }
            out.append(u)
        }
        if let html, !html.isEmpty,
           let re = try? NSRegularExpression(pattern: #"href\s*=\s*["']([^"']+)["']"#, options: [.caseInsensitive]) {
            let ns = html as NSString
            for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges > 1 {
                add(ns.substring(with: m.range(at: 1)))
            }
        }
        if let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let ns = text as NSString
            for m in det.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                if let u = m.url, ["http", "https"].contains(u.scheme?.lowercased() ?? "") { add(u.absoluteString) }
            }
        }
        return Array(out.prefix(5))
    }

    /// The summary with the links under it (a link the summary already shows is not repeated)
    static func withLinks(_ summary: String, _ links: [String]) -> String {
        let missing = links.filter { !summary.contains($0) }
        guard !missing.isEmpty else { return summary }
        return summary + "\n" + missing.joined(separator: "\n")
    }
}

// MARK: - AI (through the user's own Cloudflare server)

enum DailyInfoAI {
    struct Item {
        let id: String
        let course: String
        let posted: Date
        let title: String
        let text: String
    }

    private struct Out: Decodable {
        var kind: String?
        var classDate: String?
        var startTime: String?
        var newDate: String?
        var newStartTime: String?
        var venue: String?
        var summary: String?
    }
    private struct Reply: Decodable {
        var results: [String: [Out]]?
        var failed: [String]?
        var sources: [String: String]?
    }
    private struct ImageReply: Decodable {
        var changes: [Out]?
        var courseHint: String?
        var extractedText: String?
        var source: String?
    }
    struct ImageOutcome {
        var drafts: [DailyDraft]
        var courseHint: String?
        var extractedText: String?
    }

    @MainActor static var ready: Bool { AutoAttendance.shared.serverReady }

    private static func formatter(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX")
        d.dateFormat = f
        return d
    }

    /// Items the server answered for (an empty list means "no schedule change in this announcement").
    /// Items it couldn't answer are left out, so the caller falls back to the built-in reader.
    @MainActor
    static func classify(_ items: [Item]) async -> [String: [DailyDraft]] {
        let auto = AutoAttendance.shared
        guard auto.serverReady, let base = auto.serverURL else { return [:] }
        let key = auto.state.key
        var all: [String: [DailyDraft]] = [:]
        var i = 0
        while i < items.count {
            let chunk = Array(items[i..<min(i + 6, items.count)])   // batched into 1 Gemini request per 6 items
            i += 6
            guard let reply = await request(base: base, key: key, items: chunk) else {
                DevLog.add(.ai, "\(chunk.count) announcement(s) not answered -> fallback used", ok: false)
                continue
            }
            for it in chunk {
                let tag = "\(it.id) [\(it.course)] \"\(it.title.prefix(50))\""
                guard let outs = reply.results?[it.id] else {
                    DevLog.add(.ai, "\(tag): no AI answer -> fallback used", ok: false)
                    continue
                }
                let src = reply.sources?[it.id] ?? "server"
                let drafts = outs.compactMap { draft($0, posted: it.posted) }
                all[it.id] = drafts
                DevLog.add(.ai, "\(tag) [\(src)]: " + (drafts.isEmpty ? "no schedule change"
                    : drafts.map { $0.kind.rawValue + ($0.classDate.map { " " + formatter("yyyy-MM-dd").string(from: $0) } ?? "") }.joined(separator: ", ")), ok: true)
            }
        }
        return all
    }

    /// Sends a compressed screenshot directly to Gemini 2.5 Flash on the Worker (`POST /classify-image`).
    /// Returns nil when the server isn't configured, offline, rate-limited (429), or errors out so the caller falls back.
    @MainActor
    static func classifyImage(_ imageData: Data, courses: [String], posted: Date = Date()) async -> ImageOutcome? {
        let auto = AutoAttendance.shared
        guard auto.serverReady, let base = auto.serverURL else { return nil }
        guard let jpeg = compressedJPEG(from: imageData, maxDimension: 1280, quality: 0.72) else { return nil }

        var req = URLRequest(url: base.appendingPathComponent("classify-image"))
        req.httpMethod = "POST"
        req.timeoutInterval = 35
        req.setValue(auto.state.key, forHTTPHeaderField: "x-key")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let day = formatter("yyyy-MM-dd EEEE")
        let body: [String: Any] = [
            "today": day.string(from: posted),
            "mimeType": "image/jpeg",
            "imageBase64": jpeg.base64EncodedString(),
            "courses": Array(courses.prefix(20)),
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        DevLog.add(.ai, "POST \(DevLog.label(base))/classify-image (\(jpeg.count / 1024) KB)")
        let result: (Data, URLResponse)
        do { result = try await URLSession.shared.data(for: req) }
        catch { DevLog.network(.ai, error, "classify-image"); return nil }
        let (data, resp) = result
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        let raw = String(data: data, encoding: .utf8) ?? "(not text)"
        guard code == 200, let reply = try? JSONDecoder().decode(ImageReply.self, from: data) else {
            DevLog.add(.ai, "classify-image HTTP \(code): \(raw.prefix(250))", ok: false)
            return nil
        }
        let drafts = (reply.changes ?? []).compactMap { draft($0, posted: posted) }
        let hint = (reply.courseHint ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let extracted = (reply.extractedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        DevLog.add(.ai, "classify-image [\(reply.source ?? "gemini")]: \(drafts.count) change(s), hint=\"\(hint)\"", ok: true)
        return ImageOutcome(drafts: drafts,
                            courseHint: hint.isEmpty ? nil : hint,
                            extractedText: extracted.isEmpty ? nil : extracted)
    }

    private static func compressedJPEG(from data: Data, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        guard let img = UIImage(data: data) else { return nil }
        let size = img.size
        let maxSide = max(size.width, size.height)
        let target: UIImage
        if maxSide > maxDimension && maxSide > 0 {
            let scale = maxDimension / maxSide
            let newSize = CGSize(width: size.width * scale, height: size.height * scale)
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            target = UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
                img.draw(in: CGRect(origin: .zero, size: newSize))
            }
        } else {
            target = img
        }
        return target.jpegData(compressionQuality: quality)
    }

    private static func request(base: URL, key: String, items: [Item]) async -> Reply? {
        var req = URLRequest(url: base.appendingPathComponent("classify"))
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue(key, forHTTPHeaderField: "x-key")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let day = formatter("yyyy-MM-dd EEEE")
        let stamp = formatter("yyyy-MM-dd EEEE HH:mm")
        let body: [String: Any] = [
            "today": day.string(from: Date()),
            "items": items.map { it -> [String: Any] in
                ["id": it.id, "course": it.course, "posted": stamp.string(from: it.posted),
                 "title": it.title, "text": String(it.text.prefix(DailyText.aiLimit))]
            },
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let sent = items.map { "\($0.id) (\($0.text.count) chars)" }.joined(separator: ", ")
        DevLog.add(.ai, "POST \(DevLog.label(base))/classify: \(sent)")
        let result: (Data, URLResponse)
        do { result = try await URLSession.shared.data(for: req) }
        catch { DevLog.network(.ai, error, "classify"); return nil }
        let (data, resp) = result
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        DevLog.host(DevLog.label(base), .ok, "answered \(code)")
        let raw = String(data: data, encoding: .utf8) ?? "(not text)"
        guard code == 200 else {
            DevLog.add(.ai, "server answered HTTP \(code): \(raw.prefix(300))", ok: false)
            return nil
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            DevLog.add(.ai, "server reply couldn't be read: \(raw.prefix(300))", ok: false)
            return nil
        }
        DevLog.add(.ai, "reply: answered \(reply.results?.count ?? 0) of \(items.count)"
                   + ((reply.failed ?? []).isEmpty ? "" : ", server failed on \((reply.failed ?? []).joined(separator: ", "))")
                   + " | \(raw.prefix(400))", ok: true)
        return reply
    }

    private static func draft(_ o: Out, posted: Date) -> DailyDraft? {
        guard let k = o.kind, let kind = DailyKind(rawValue: k), !kind.isWork else { return nil }
        let df = formatter("yyyy-MM-dd")
        let cal = Calendar.current
        // a date far from the announcement is almost certainly a misreading: drop it
        func day(_ s: String?) -> Date? {
            guard let s, !s.isEmpty, let d = df.date(from: s) else { return nil }
            let dd = cal.startOfDay(for: d)
            guard dd >= posted.addingTimeInterval(-14 * 86400), dd <= posted.addingTimeInterval(200 * 86400) else { return nil }
            return dd
        }
        func minutes(_ s: String?) -> Int? {
            guard let s, !s.isEmpty else { return nil }
            let p = s.split(separator: ":").compactMap { Int($0) }
            guard p.count >= 2, (0..<24).contains(p[0]), (0..<60).contains(p[1]) else { return nil }
            return p[0] * 60 + p[1]
        }
        func clean(_ s: String?) -> String? {
            let t = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        let cd = day(o.classDate), nd = day(o.newDate)
        let summary = clean(o.summary).map { String($0.prefix(700)) } ?? kind.title
        return DailyDraft(kind: kind, classDate: cd, startMin: minutes(o.startTime), newDate: nd,
                          newStartMin: minutes(o.newStartTime), venue: clean(o.venue).map { String($0.prefix(80)) },
                          summary: summary)
    }
}

// MARK: - On-device fallback: Apple Foundation Models (iPhone 15 Pro / 16+ running iOS 26+)

enum DailyInfoAppleAI {
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    static func classify(course: String, title: String, text: String, posted: Date) async -> [DailyDraft]? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return await runOnDevice(course: course, title: title, text: text, posted: posted)
        }
        #endif
        return nil
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    @Generable
    private struct AppleChange {
        @Guide(description: "One of: cancelled, online, venue, rescheduled, note")
        var kind: String
        @Guide(description: "Original class date in YYYY-MM-DD, or empty string")
        var classDate: String
        @Guide(description: "Original class time in 24-hour HH:MM, or empty string")
        var startTime: String
        @Guide(description: "New date in YYYY-MM-DD for rescheduled only, or empty string")
        var newDate: String
        @Guide(description: "New time in 24-hour HH:MM for rescheduled only, or empty string")
        var newStartTime: String
        @Guide(description: "New room or online platform, or empty string")
        var venue: String
        @Guide(description: "1 to 2 short English sentences summarizing what changed, when, where, and any action needed")
        var summary: String
    }

    @available(iOS 26.0, *)
    @Generable
    private struct AppleChanges {
        @Guide(description: "List of schedule changes only. Empty if none.")
        var changes: [AppleChange]
    }

    @available(iOS 26.0, *)
    private static func runOnDevice(course: String, title: String, text: String, posted: Date) async -> [DailyDraft]? {
        guard SystemLanguageModel.default.isAvailable else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd EEEE HH:mm"
        let instructions = """
        You read a university lecturer's announcement or screenshot text and list ONLY changes to a scheduled class, lab or tutorial.
        Allowed kinds: "cancelled", "online", "venue", "rescheduled", "note".
        Ignore grades, reading material, assignments, quizzes, tests, and exams. Return an empty list if there is no schedule change.
        Dates are YYYY-MM-DD (Malaysian dates are day first: 05/10 = 5 October). Times are 24-hour HH:MM.
        Work out relative dates (tomorrow, next Monday) from the Posted date. Leave unknown fields as "".
        """
        let prompt = "Subject: \(course)\nPosted: \(df.string(from: posted))\nTitle: \(title)\n\n\(String(text.prefix(4000)))"
        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt, generating: AppleChanges.self)
            let dateOnly = DateFormatter()
            dateOnly.locale = Locale(identifier: "en_US_POSIX")
            dateOnly.dateFormat = "yyyy-MM-dd"
            let cal = Calendar.current
            func parseDay(_ s: String) -> Date? {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty, let d = dateOnly.date(from: t) else { return nil }
                let dd = cal.startOfDay(for: d)
                guard dd >= posted.addingTimeInterval(-14 * 86400), dd <= posted.addingTimeInterval(200 * 86400) else { return nil }
                return dd
            }
            func parseMin(_ s: String) -> Int? {
                let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":").compactMap { Int($0) }
                guard parts.count >= 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
                return parts[0] * 60 + parts[1]
            }
            func clean(_ s: String) -> String? {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            return response.content.changes.prefix(4).compactMap { c in
                let rawKind = c.kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard let kind = DailyKind(rawValue: rawKind), !kind.isWork else { return nil }
                let summary = clean(c.summary).map { String($0.prefix(700)) } ?? kind.title
                return DailyDraft(
                    kind: kind,
                    classDate: parseDay(c.classDate),
                    startMin: parseMin(c.startTime),
                    newDate: parseDay(c.newDate),
                    newStartMin: parseMin(c.newStartTime),
                    venue: clean(c.venue).map { String($0.prefix(80)) },
                    summary: summary
                )
            }
        } catch {
            DevLog.add(.ai, "Apple on-device AI failed: \(error.localizedDescription)", ok: false)
            return nil
        }
    }
    #endif
}

// MARK: - Built-in reader (used when the AI server isn't set up or doesn't answer)
//
// Looks at each sentence: is it about a class / lecture / lab / test, and does it say cancelled / moved /
// online / another room? English and the common Malay words. Dates such as "26 Oct", "26/10", "Monday",
// "tomorrow" are worked out from the day the announcement was posted.

enum DailyRules {
    private static let classWords = #"\b(class|classes|lecture|lectures|tutorial|tutorials|tut|lab|labs|session|sessions|kelas|kuliah|makmal|meeting|slot)\b"#
    private static let cancelWords = #"cancel|no class|no lecture|no tutorial|no lab|will not be held|won't be held|not be conducted|\bis off\b|\bare off\b|dibatal|tiada kelas|tiada kuliah|ditiadakan"#
    private static let reschedWords = #"reschedul|postpone|brought forward|put forward|moved to|shifted to|moved from|replacement|make[- ]?up|\bganti|ditunda|ditangguh|dijadualkan semula|dipindahkan ke|change of (date|time)|new (date|time)"#
    private static let onlineWords = #"\bonline\b|\bzoom\b|google meet|\bgmeet\b|microsoft teams|ms teams|\bwebex\b|\bvirtual\b|atas talian|dalam talian|secara maya"#
    private static let venueVerbs = #"venue|location|tempat|moved|changed|shifted|relocat|pindah|tukar|bertukar"#
    private static let toAfterVerb = #"(moved|shifted|postponed|rescheduled|brought forward|put forward|ditunda|dipindahkan|dijadualkan semula)[^.\n]{0,40}?\b(to|until|ke|kepada)\b"#

    private static let months = "january|januari|jan|february|februari|feb|march|mac|mar|april|apr|may|mei|june|jun|july|julai|jul|august|ogos|aug|september|sept|sep|october|oktober|okt|oct|november|nov|december|disember|dec|dis"
    private static let weekdays = "monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sunday|isnin|selasa|rabu|khamis|jumaat|sabtu|ahad"
    private static let monthNumber: [String: Int] = ["jan": 1, "feb": 2, "mar": 3, "mac": 3, "apr": 4, "may": 5, "mei": 5,
        "jun": 6, "jul": 7, "aug": 8, "ogo": 8, "sep": 9, "oct": 10, "okt": 10, "nov": 11, "dec": 12, "dis": 12]
    private static let weekdayNumber: [String: Int] = ["mon": 2, "isn": 2, "tue": 3, "sel": 3, "wed": 4, "rab": 4,
        "thu": 5, "kha": 5, "fri": 6, "jum": 6, "sat": 7, "sab": 7, "sun": 1, "aha": 1]


    // MARK: entry point

    static func classify(title: String, text: String, posted: Date) -> [DailyDraft] {
        let whole = [title, text].filter { !$0.isEmpty }.joined(separator: ". ")
        let fallback = dates(in: whole, ref: posted)
        var out: [DailyDraft] = []
        var keys = Set<String>()
        for s in sentences(whole) {
            guard let (kind, venue) = detect(s) else { continue }
            var ds = dates(in: s, ref: posted)
            if ds.isEmpty, let f = fallback.first { ds = [f] }
            let start = AutoAttParse.times(s)?.0
            var d = DailyDraft(kind: kind, classDate: nil, startMin: nil, newDate: nil, newStartMin: nil,
                               venue: nil, summary: tidy(s))
            if kind == .rescheduled {
                if ds.count >= 2 {
                    // "Tomorrow's replacement class for 4th Nov": the day after "for" is the class being replaced,
                    // the other day is when the replacement happens (reading order would turn it around)
                    if let orig = replacedDay(in: s, ref: posted), ds.contains(orig), let new = ds.first(where: { $0 != orig }) {
                        d.classDate = orig; d.newDate = new
                    } else { d.classDate = ds[0]; d.newDate = ds[1] }
                    d.newStartMin = start
                }
                else if let one = ds.first {
                    if has(s, toAfterVerb) { d.newDate = one; d.newStartMin = start }
                    else { d.classDate = one; d.startMin = start }
                }
            } else {
                d.classDate = ds.first
                d.startMin = start
                if kind == .venue { d.venue = venue }
            }
            let key = "\(kind.rawValue)|\(d.classDate.map { String(Int($0.timeIntervalSince1970)) } ?? "x")|\(d.newDate.map { String(Int($0.timeIntervalSince1970)) } ?? "x")"
            if keys.insert(key).inserted { out.append(d) }
        }
        return Array(out.prefix(4))
    }

    /// "replacement / make-up class for <day>": that day is the class being replaced
    private static func replacedDay(in s: String, ref: Date) -> Date? {
        let pattern = #"(?:replacement|make[- ]?up|ganti)[^.\n]{0,40}?\bfor\b\s*(.{1,24})"#
        guard let g = groups(pattern, s).first, g.count > 1 else { return nil }
        return dates(in: g[1], ref: ref).first
    }

    // MARK: sentences and kinds

    private static func sentences(_ s: String) -> [String] {
        var t = s.replacingOccurrences(of: "([.!?;])\\s+", with: "$1\u{1}", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s*\\n+\\s*", with: "\u{1}", options: .regularExpression)
        return t.components(separatedBy: "\u{1}")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func tidy(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > 600 ? String(t.prefix(597)) + "…" : t
    }

    private static func has(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func detect(_ s: String) -> (DailyKind, String?)? {
        if has(s, classWords) {
            if has(s, cancelWords) { return (.cancelled, nil) }
            if has(s, venueVerbs), let v = venue(in: s) { return (.venue, v) }
            if has(s, reschedWords) { return (.rescheduled, nil) }
            if has(s, onlineWords) { return (.online, nil) }
        }
        return nil
    }

    private static func venue(in s: String) -> String? {
        let room = #"\b((?:lecture\s+hall|dewan(?:\s+kuliah)?|bilik(?:\s+kuliah)?|room|rm\.?|lab|makmal|hall|auditorium|block|blok)\s*(?:[0-9][A-Za-z0-9\-/]*(?:\.\d+)?|[A-Za-z]\b))"#
        if let g = groups(room, s).first, g.count > 1 {
            let v = g[1].trimmingCharacters(in: .whitespaces)
            if !v.isEmpty { return v }
        }
        let generic = #"(?:venue|location|tempat)\s*(?:is|:|-|will be|has been changed to|changed to|moved to)?\s*([^.\n;,]{2,40})"#
        if let g = groups(generic, s).first, g.count > 1 {
            let v = g[1].trimmingCharacters(in: .whitespaces)
            if !v.isEmpty { return v }
        }
        return nil
    }

    // MARK: dates

    private static func groups(_ pattern: String, _ s: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
            }
        }
    }

    private struct Found { let loc: Int; let len: Int; let date: Date }

    private static func make(_ y: Int, _ m: Int, _ d: Int) -> Date? {
        guard (1...12).contains(m), (1...31).contains(d) else { return nil }
        let cal = Calendar.current
        guard let date = cal.date(from: DateComponents(year: y, month: m, day: d)) else { return nil }
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return (c.year == y && c.month == m && c.day == d) ? date : nil   // rejects 30 Feb
    }

    /// Day + month with an optional year: no year means the nearest such day that isn't long past
    private static func resolve(day: Int, month: Int, year: Int?, ref: Date) -> Date? {
        let cal = Calendar.current
        if let y = year { return make(y < 100 ? 2000 + y : y, month, day) }
        let y = cal.component(.year, from: ref)
        guard let a = make(y, month, day) else { return nil }
        if a < ref.addingTimeInterval(-30 * 86400), let b = make(y + 1, month, day) { return b }
        return a
    }

    /// Every date mentioned, in reading order (no repeats)
    static func dates(in s: String, ref: Date) -> [Date] {
        let cal = Calendar.current
        let ns = s as NSString
        let today = cal.startOfDay(for: ref)
        var explicit: [Found] = []

        func add(_ pattern: String, _ build: ([String]) -> Date?) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                let g = (0..<m.numberOfRanges).map { i in
                    m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
                }
                if let d = build(g) { explicit.append(Found(loc: m.range.location, len: m.range.length, date: d)) }
            }
        }
        func month(_ w: String) -> Int? { monthNumber[String(w.lowercased().prefix(3))] }

        // 26 Oct, 26th October 2026
        add(#"\b(\d{1,2})(?:st|nd|rd|th)?\s*(?:of\s+)?("# + months + #")\b\.?,?\s*(\d{4})?"#) { g in
            guard let d = Int(g[1]), let m = month(g[2]) else { return nil }
            return resolve(day: d, month: m, year: Int(g[3]), ref: ref)
        }
        // Oct 26, October 26th, 2026
        add(#"\b("# + months + #")\b\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?![:\d])(?:,?\s*(\d{4}))?"#) { g in
            guard let m = month(g[1]), let d = Int(g[2]) else { return nil }
            return resolve(day: d, month: m, year: Int(g[3]), ref: ref)
        }
        // 26/10, 26/10/2026 (day first) and 26-10-2026
        add(#"\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#) { g in
            guard let d = Int(g[1]), let m = Int(g[2]) else { return nil }
            return resolve(day: d, month: m, year: Int(g[3]), ref: ref)
        }
        add(#"\b(\d{1,2})-(\d{1,2})-(\d{2,4})\b"#) { g in
            guard let d = Int(g[1]), let m = Int(g[2]), let y = Int(g[3]) else { return nil }
            return resolve(day: d, month: m, year: y, ref: ref)
        }

        var found = explicit
        func overlapsExplicit(_ loc: Int, _ len: Int) -> Bool {
            // "Monday 26 Oct" / "26 Oct (Monday)": the weekday is part of that date, not a second one
            explicit.contains { e in
                (e.loc >= loc + len && e.loc - (loc + len) <= 4) || (loc >= e.loc + e.len && loc - (e.loc + e.len) <= 4)
                    || (loc >= e.loc && loc < e.loc + e.len)
            }
        }

        // today / tomorrow / the day after
        if let re = try? NSRegularExpression(pattern: #"\b(day after tomorrow|lusa|tomorrow|tmrw|esok|today|tonight|hari ini)\b"#,
                                             options: [.caseInsensitive]) {
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                let w = ns.substring(with: m.range(at: 1)).lowercased()
                let add = (w == "day after tomorrow" || w == "lusa") ? 2 : (["tomorrow", "tmrw", "esok"].contains(w) ? 1 : 0)
                if let d = cal.date(byAdding: .day, value: add, to: today) {
                    found.append(Found(loc: m.range.location, len: m.range.length, date: d))
                }
            }
        }
        // Monday, next Thursday: the nearest such day from the announcement on
        if let re = try? NSRegularExpression(pattern: #"\b(?:(?:next|this|coming|upcoming)\s+)?("# + weekdays + #")\b"#,
                                             options: [.caseInsensitive]) {
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                if overlapsExplicit(m.range.location, m.range.length) { continue }
                let w = String(ns.substring(with: m.range(at: 1)).lowercased().prefix(3))
                guard let target = weekdayNumber[w] else { continue }
                let now = cal.component(.weekday, from: today)
                let ahead = (target - now + 7) % 7
                if let d = cal.date(byAdding: .day, value: ahead, to: today) {
                    found.append(Found(loc: m.range.location, len: m.range.length, date: d))
                }
            }
        }

        var out: [Date] = []
        for f in found.sorted(by: { $0.loc < $1.loc }) where !out.contains(f.date) { out.append(f.date) }
        return out
    }
}
