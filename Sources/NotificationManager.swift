import Combine
import Foundation
import UserNotifications
import BackgroundTasks

// Local notifications for:
//  1. To-dos due in 24 h            (scheduled ahead of time, fire even if the app is closed)
//  2. Assignments due in < 24 h     (same)
//  3. Classes in Noticeboard, 1 h before they start   (scheduled ahead of time, fire even if the app is closed)
//  4. New messages / alerts / announcements  (found by polling: every 60 s while the app is open,
//     plus a BGAppRefreshTask in the background, whose timing iOS decides)

@MainActor
final class NotificationManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    /// Must match an entry in Info.plist > "Permitted background task scheduler identifiers"
    static let refreshTaskId = "italeem.refresh"

    private var checking = false
    private let defaults = UserDefaults.standard

    // MARK: Setup

    /// Call once from App.init (background tasks must be registered before launch finishes).
    func setup() {
        UNUserNotificationCenter.current().delegate = self
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskId, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { return }
            Task { @MainActor in NotificationManager.shared.handleRefresh(task) }
        }
    }

    /// Call once the user is signed in.
    func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    // Show banners even while the app is open
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler handler: @escaping (UNNotificationPresentationOptions) -> Void) {
        handler([.banner, .list, .sound])
    }

    @Published var tappedIdentifier: String?

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let request = response.notification.request
        let url = request.content.userInfo[AlertActivityDestination.notificationKey] as? String
        let identifier = url.map { "due.activity.\($0)" } ?? request.identifier
        await MainActor.run { self.tappedIdentifier = identifier }
    }

    // MARK: 1 + 2. Deadline reminders

    func scheduleTodos(_ items: [TodoItem]) {
        let entries = items.filter { $0.completedAt == nil }.map {
            Entry(id: "todo.\($0.id.uuidString)",
                  title: "To-do due within 24 hours",
                  body: [$0.title, $0.courseName].compactMap { $0 }.joined(separator: " · "),
                  due: $0.due)
        }
        Task { await schedule(prefix: "due.todo.", entries) }
    }

    func scheduleAssignments(_ items: [AssignItem]) {
        let entries = items
            .filter { $0.status != nil && !$0.complete && $0.due > 0 }   // status == nil: couldn't load, don't guess
            .map {
                Entry(id: "assign.\($0.a.id)",
                      title: "Assignment due within 24 hours",
                      body: [$0.a.name, $0.courseName].filter { !$0.isEmpty }.joined(separator: " · "),
                      due: Date(timeIntervalSince1970: TimeInterval($0.due)))
            }
        Task { await schedule(prefix: "due.assign.", entries) }
    }

    private struct Entry { let id: String; let title: String; let body: String; let due: Date }

    private func schedule(prefix: String, _ entries: [Entry]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })

        let now = Date()
        var done = Set(defaults.stringArray(forKey: "due.done") ?? [])

        // iOS keeps at most 64 pending notifications, so only the 25 soonest per type are scheduled
        for e in entries.filter({ $0.due > now }).sorted(by: { $0.due < $1.due }).prefix(25) {
            let key = "\(e.id)@\(Int(e.due.timeIntervalSince1970))"   // a changed due date counts as new
            let fireAt = e.due.addingTimeInterval(-24 * 3600)
            let delay: TimeInterval
            if fireAt > now {
                delay = fireAt.timeIntervalSince(now)
                done.insert(key)
            } else {
                // Already inside the 24 h window: remind once, right away
                guard !done.contains(key) else { continue }
                done.insert(key)
                delay = 5
            }
            let c = UNMutableNotificationContent()
            c.title = e.title
            c.body = e.body + " · due " + e.due.formatted(date: .abbreviated, time: .shortened)
            c.sound = .default
            let req = UNNotificationRequest(identifier: prefix + e.id.split(separator: ".", maxSplits: 1).last.map(String.init)!,
                                            content: c,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false))
            try? await center.add(req)
        }
        defaults.set(Array(done.suffix(500)), forKey: "due.done")
    }

    // MARK: 3. Noticeboard: 1 hour before the class

    private static let dailyPrefix = "daily.class."
    private var dailyTask: Task<Void, Never>?

    /// One local reminder per Noticeboard entry that has a day and a time, 1 hour before the class starts (the new day and
    /// time for a rescheduled class). Called every time the Noticeboard changes, so edits, removals and new announcements
    /// always leave exactly the right reminders. Entries that are removed, past, or start in less than an hour get none.
    func scheduleDailyReminders(_ entries: [DailyEntry]) {
        let now = Date()
        let cal = Calendar.current
        struct Item { let id: String; let kind: DailyKind; let course: String; let start: Date; let venue: String? }
        let items: [Item] = entries.compactMap { e in
            guard e.hidden != true, !e.kind.isWork, let day = e.relevantDate else { return nil }
            // a moved class starts at its new time; if only the day was given, it keeps the old time
            let minutes = (e.newDate != nil ? (e.newStartMin ?? e.startMin) : e.startMin)
            guard let minutes,
                  let start = cal.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day),
                  start.addingTimeInterval(-3600) > now else { return nil }
            return Item(id: e.id, kind: e.kind, course: e.courseName ?? "Class", start: start, venue: e.venue)
        }
        dailyTask?.cancel()
        dailyTask = Task {
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            guard !Task.isCancelled else { return }
            center.removePendingNotificationRequests(
                withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(Self.dailyPrefix) })
            // iOS keeps at most 64 pending notifications: the 20 soonest classes
            for it in items.sorted(by: { $0.start < $1.start }).prefix(20) {
                let time = it.start.formatted(date: .omitted, time: .shortened)
                let c = UNMutableNotificationContent()
                switch it.kind {
                case .cancelled:
                    c.title = "Class cancelled"
                    c.body = "\(it.course) · was at \(time). No need to go."
                case .online:
                    c.title = "Online class in 1 hour"
                    c.body = "\(it.course) · \(time)" + (it.venue.map { " · \($0)" } ?? "")
                case .venue:
                    c.title = "Class in 1 hour · new venue"
                    c.body = "\(it.course) · \(time)" + (it.venue.map { " · \($0)" } ?? "")
                case .rescheduled:
                    c.title = "Rescheduled class in 1 hour"
                    c.body = "\(it.course) · \(time)" + (it.venue.map { " · \($0)" } ?? "")
                default:
                    c.title = "Class in 1 hour"
                    c.body = "\(it.course) · \(time)"
                }
                c.sound = .default
                let fire = it.start.addingTimeInterval(-3600).timeIntervalSince(Date())
                guard fire > 1 else { continue }
                let req = UNNotificationRequest(identifier: Self.dailyPrefix + it.id, content: c,
                                                trigger: UNTimeIntervalNotificationTrigger(timeInterval: fire, repeats: false))
                try? await center.add(req)
            }
        }
    }

    // MARK: 1b. Queued offline submission still waiting before its deadline

    /// Local reminder (fires even if the app is closed): 1 h before the due time, telling the user to
    /// open the app so the waiting change gets sent. Cancelled when the job is sent, discarded or
    /// refused by the site (see OfflineQueue).
    private static let queueReminderOffsets: [TimeInterval] = [3600]

    func scheduleQueueReminders(_ job: SubmissionJob) {
        cancelQueueReminders(job.id)
        guard let due = job.due, due > 0 else { return }   // no deadline known: nothing to count down to
        let dueDate = Date(timeIntervalSince1970: TimeInterval(due))
        let now = Date()
        let what = (job.kind == .save && job.submit) ? "Your submission is" : "Your changes are"
        for (i, offset) in Self.queueReminderOffsets.enumerated() {
            let fireAt = dueDate.addingTimeInterval(-offset)
            guard fireAt > now else { continue }
            let c = UNMutableNotificationContent()
            c.title = "Still waiting to be sent: \(job.name)"
            c.body = what + " saved on your phone but not sent yet. Open the app while online to send it. Due "
                + dueDate.formatted(date: .abbreviated, time: .shortened) + "."
            c.sound = .default
            let req = UNNotificationRequest(
                identifier: "queue.remind.\(job.id.uuidString).\(i)", content: c,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: fireAt.timeIntervalSince(now), repeats: false))
            UNUserNotificationCenter.current().add(req) { _ in }
        }
    }

    func cancelQueueReminders(_ jobId: UUID) {
        let ids = Self.queueReminderOffsets.indices.map { "queue.remind.\(jobId.uuidString).\($0)" }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    // MARK: 4. New messages / alerts / announcements

    func checkIncoming(uid: Int) async {
        guard uid > 0, !checking else { return }
        checking = true
        defer { checking = false }
        defaults.set(uid, forKey: "notif.uid")   // the background task has no UI to get this from
        await checkAlerts(uid)
        await checkMessages(uid)
        await updateIconBadge(uid)
    }

    /// Home-screen icon badge = unread alerts + unread chats. Runs on every check, including the
    /// background refresh, so the number stays right even when the app isn't open.
    private func updateIconBadge(_ uid: Int) async {
        var alerts: Int?
        let group = AlertPreferences.groupDuplicates
        let muted = MutedAlertsStore.shared.mutedKeySet
        if group || !muted.isEmpty {
            if let r = await popupFeed(uid: uid, maxAge: 10) {
                alerts = AlertGrouper.unreadCount(in: r.notifications, mutedKeys: muted, groupDuplicates: group)
            }
        } else if let n: Int = try? await MoodleAPI.shared.call(
            "message_popup_get_unread_popup_notification_count", ["useridto": uid]) {
            alerts = n
        } else if let r: NotifResp = try? await MoodleAPI.shared.call(
            "message_popup_get_popup_notifications", ["useridto": uid]) {
            alerts = r.notifications.filter { $0.read != true }.count
        }
        guard let alerts else { return }   // offline: leave the badge as it was
        await ChatStore.shared.refreshBadge(userid: uid)
        UNUserNotificationCenter.current().setBadgeCount(alerts + ChatStore.shared.unread) { _ in }
    }

    /// The user, as last seen by a check (0 = no check has run yet)
    var knownUserID: Int { defaults.integer(forKey: "notif.uid") }

    private var lastFeed: (resp: NotifResp, at: Date)?

    /// The notifications feed (message_popup_get_popup_notifications). A copy younger than `maxAge` seconds is reused, so the
    /// alerts check and the Noticeboard scan don't each ask for it; 0 always asks.
    func popupFeed(uid: Int, maxAge: TimeInterval) async -> NotifResp? {
        if maxAge > 0, let f = lastFeed, Date().timeIntervalSince(f.at) < maxAge { return f.resp }
        guard let r: NotifResp = try? await MoodleAPI.shared.call(
            "message_popup_get_popup_notifications", ["useridto": uid]) else { return nil }
        lastFeed = (r, Date())
        return r
    }

    private func checkAlerts(_ uid: Int) async {
        guard let r = await popupFeed(uid: uid, maxAge: 0) else { return }
        let last = defaults.object(forKey: "notif.lastId") as? Int
        let now = Date().timeIntervalSince1970
        let seenKeyStorage = "notif.seenAlertKeys"
        let groupWindow: Double = 86_400
        var seenKeys = ((defaults.dictionary(forKey: seenKeyStorage) as? [String: Double]) ?? [:])
            .filter { now - $0.value < 172_800 }

        func alertGroupKeys(for n: Notif) -> [String] {
            var keys = [n.cloneKey]
            if let discId = n.effectiveDiscussionId {
                keys.append("disc:\(discId)")
            }
            return keys
        }

        // Seed recent existing alerts so duplicates/thread updates matching already-seen items don't fire a push.
        if let last {
            for n in r.notifications where n.id <= last {
                let ts = Double(n.timecreated ?? 0)
                guard ts > 0, now - ts < groupWindow else { continue }
                for key in alertGroupKeys(for: n) {
                    if let prev = seenKeys[key] {
                        seenKeys[key] = max(prev, ts)
                    } else {
                        seenKeys[key] = ts
                    }
                }
            }
        } else {
            // Very first run: remember what exists, don't notify for old items.
            for n in r.notifications {
                let ts = Double(n.timecreated ?? 0)
                guard ts > 0, now - ts < groupWindow else { continue }
                for key in alertGroupKeys(for: n) {
                    seenKeys[key] = max(seenKeys[key] ?? 0, ts)
                }
            }
            defaults.set(seenKeys, forKey: seenKeyStorage)
            defaults.set(r.notifications.map(\.id).max() ?? 0, forKey: "notif.lastId")
            return
        }

        defer {
            defaults.set(seenKeys, forKey: seenKeyStorage)
            defaults.set(max(r.notifications.map(\.id).max() ?? 0, last), forKey: "notif.lastId")
        }

        let fresh = r.notifications.filter { $0.id > last && $0.read != true }.sorted { $0.id < $1.id }
        let group = AlertPreferences.groupDuplicates
        let muted = MutedAlertsStore.shared.mutedKeySet
        var postedCount = 0

        for n in fresh {
            if muted.contains(n.muteKey) { continue }
            if group {
                let keys = alertGroupKeys(for: n)
                let alreadyNotified = keys.contains { key in
                    guard let seenAt = seenKeys[key] else { return false }
                    return now - seenAt < groupWindow
                }
                let itemTs = Double(n.timecreated ?? Int(now))
                for key in keys {
                    seenKeys[key] = max(seenKeys[key] ?? 0, itemTs)
                }
                if alreadyNotified { continue }
            }
            if postedCount >= 5 { continue }
            postedCount += 1

            let copy = AlertCopy(n)
            if copy.isFormatted {
                let activities = copy.activities
                let destination = activities.count == 1 ? activities.first?.destination : nil
                await post(id: "alert.\(n.id)", title: copy.title, body: copy.message.plainText,
                           activityURL: destination?.url, threadId: n.muteKey)
                continue
            }
            // Moodle often sends the same sentence as both "subject" and "smallmessage":
            // only show the second line when it adds something new.
            func norm(_ s: String) -> String {
                s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            }
            let subject = (n.subject ?? "").plainText
            let detail = (n.smallmessage ?? "").plainText
            var body = subject
            if !detail.isEmpty {
                let a = norm(subject), b = norm(detail)
                if a.isEmpty { body = detail }
                else if b == a || a.contains(b) { /* same text: keep one copy */ }
                else if b.contains(a) { body = detail }   // detail already includes the subject
                else { body += "\n" + detail }
            }
            await post(id: "alert.\(n.id)", title: "New alert", body: body, threadId: n.muteKey)
        }
    }

    private func checkMessages(_ uid: Int) async {
        guard let r: ChatConvResp = try? await MoodleAPI.shared.call(
            "core_message_get_conversations", ["userid": uid, "limitfrom": 0, "limitnum": 50]) else { return }
        let saved = defaults.dictionary(forKey: "msg.seen") as? [String: Int]
        let firstRun = saved == nil
        var seen = saved ?? [:]

        for c in r.conversations where c.type != 3 {   // 3 = notes to self
            guard let m = c.messages?.max(by: { $0.id < $1.id }) else { continue }
            let prev = seen[String(c.id)] ?? 0
            seen[String(c.id)] = max(prev, m.id)
            if !firstRun, m.id > prev, c.unread > 0, m.useridfrom != uid {
                await post(id: "msg.\(m.id)", title: c.title, body: m.text?.plainText ?? "New message")
            }
        }
        defaults.set(seen, forKey: "msg.seen")
    }

    /// A plain notification shown right away (used when offline changes have been sent)
    func notify(id: String, title: String, body: String) async { await post(id: id, title: title, body: body) }

    private func post(id: String, title: String, body: String, activityURL: URL? = nil, threadId: String? = nil) async {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = String(body.prefix(160))
        if let activityURL { c.userInfo[AlertActivityDestination.notificationKey] = activityURL.absoluteString }
        if let threadId { c.threadIdentifier = threadId }
        c.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    // MARK: Background refresh

    /// Ask iOS for another background check (call when the app goes to the background).
    func scheduleRefresh() {
        let r = BGAppRefreshTaskRequest(identifier: Self.refreshTaskId)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)   // a minimum, not a promise
        try? BGTaskScheduler.shared.submit(r)
    }

    private func handleRefresh(_ task: BGAppRefreshTask) {
        scheduleRefresh()   // chain the next one
        let work = Task {
            // The app may have been launched in the background without any UI: load the session ourselves
            if MoodleAPI.shared.token.isEmpty, let s = Keychain.load() {
                MoodleAPI.shared.token = s.token
                MoodleAPI.shared.privateToken = s.privateToken
            }
            await OfflineQueue.shared.flush()   // changes made offline, if the phone is online now
            await checkIncoming(uid: defaults.integer(forKey: "notif.uid"))
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = { work.cancel() }
    }
}
