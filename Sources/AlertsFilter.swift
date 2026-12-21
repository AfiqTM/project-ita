import Foundation
import SwiftUI

// MARK: - Alert Preferences

enum AlertPreferences {
    static let groupDuplicatesKey = "alerts.groupDuplicates"
    static let manualMarkReadKey = "alerts.manualMarkRead"

    static var groupDuplicates: Bool {
        UserDefaults.standard.object(forKey: groupDuplicatesKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: groupDuplicatesKey)
    }

    static var manualMarkRead: Bool {
        UserDefaults.standard.bool(forKey: manualMarkReadKey)
    }

    static var autoMarkRead: Bool { !manualMarkRead }
}

// MARK: - Muted Alert Rules Store

struct MutedAlertRule: Codable, Identifiable, Equatable {
    let key: String
    let title: String
    var id: String { key }
}

@MainActor
final class MutedAlertsStore: ObservableObject {
    static let shared = MutedAlertsStore()

    private static let storageKey = "alerts.mutedRules"
    @Published private(set) var rules: [MutedAlertRule] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([MutedAlertRule].self, from: data) {
            rules = decoded
        }
    }

    var mutedKeySet: Set<String> {
        Set(rules.map(\.key))
    }

    func isMuted(_ n: Notif) -> Bool {
        mutedKeySet.contains(n.muteKey)
    }

    func mute(_ n: Notif) {
        let key = n.muteKey
        guard !rules.contains(where: { $0.key == key }) else { return }
        let label = AlertCopy(n).title.trimmingCharacters(in: .whitespacesAndNewlines)
        rules.insert(MutedAlertRule(key: key, title: label.isEmpty ? "Muted alert" : label), at: 0)
        save()
    }

    func unmute(_ key: String) {
        rules.removeAll { $0.key == key }
        save()
    }

    func unmuteAll() {
        guard !rules.isEmpty else { return }
        rules.removeAll()
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

// MARK: - Notif Normalization & Grouping Helpers

extension Notif {
    static func normalizeAlertText(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "" }
        return s.plainText
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    var effectiveDiscussionId: Int? {
        discussionId ?? customdata?.discussionid
    }

    var normalizedContextURL: String? {
        guard let raw = contexturl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw.lowercased()
    }

    var contextURLWithoutFragment: String? {
        guard let u = normalizedContextURL else { return nil }
        if let hash = u.firstIndex(of: "#") {
            return String(u[..<hash])
        }
        return u
    }

    /// Identifies exact duplicate notifications (including Moodle's exponential-backoff SMTP/cron retry clones).
    var cloneKey: String {
        if let u = normalizedContextURL, u.contains("#p") {
            return "post:\(u)"
        }
        let u = normalizedContextURL ?? ""
        let subj = Self.normalizeAlertText(subject)
        let small = Self.normalizeAlertText(smallmessage)
        let full = Self.normalizeAlertText(fullmessage)
        return "msg:\(u)|\(subj)|\(small)|\(full)"
    }

    /// Stable key used when muting a thread or recurring similar alert.
    var muteKey: String {
        if let d = effectiveDiscussionId {
            return "disc:\(d)"
        }
        if let u = contextURLWithoutFragment, !u.isEmpty {
            return "url:\(u)"
        }
        let subj = Self.normalizeAlertText(subject ?? smallmessage)
        return "subj:\(subj)"
    }

    private static let courseCodeRegex = try? NSRegularExpression(
        pattern: #"\b([A-Za-z]{2,5})\s?(\d{4})\b"#,
        options: []
    )

    func resolvedCourse(from courses: [Course]) -> (key: String, label: String)? {
        if let cid = customdata?.courseid,
           let c = courses.first(where: { $0.id == cid }) {
            return ("id:\(cid)", c.subjectName)
        }
        let hay = (subject ?? "") + " " + (smallmessage ?? "")
        guard let re = Self.courseCodeRegex else { return nil }
        let ns = hay as NSString
        guard let m = re.firstMatch(in: hay, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 3 else { return nil }
        let letters = ns.substring(with: m.range(at: 1)).uppercased()
        let digits = ns.substring(with: m.range(at: 2))
        let compact = letters + digits
        let formatted = "\(letters) \(digits)"

        for c in courses {
            let candidate = ((c.shortname ?? "") + " " + c.fullname)
                .uppercased()
                .replacingOccurrences(of: " ", with: "")
            if candidate.contains(compact) {
                return ("id:\(c.id)", c.subjectName)
            }
        }
        return ("code:\(compact)", formatted)
    }
}

// MARK: - Hybrid Dedup & Thread Stacking

struct AlertEntry: Identifiable {
    let primary: Notif
    let allIds: [Int]
    let updates: [Notif]
    let isUnread: Bool

    var id: Int { primary.id }
    var updateCount: Int { updates.count }
}

enum AlertGrouper {
    private static let cloneWindow: Int = 86_400

    static func build(
        from raw: [Notif],
        readIds: Set<Int> = [],
        mutedKeys: Set<String>,
        groupDuplicates: Bool
    ) -> [AlertEntry] {
        let filtered = raw.filter { !mutedKeys.contains($0.muteKey) }
        let sorted = filtered.sorted { a, b in
            let ta = a.timecreated ?? 0
            let tb = b.timecreated ?? 0
            if ta != tb { return ta > tb }
            return a.id > b.id
        }

        if !groupDuplicates {
            return sorted.map { n in
                AlertEntry(
                    primary: n,
                    allIds: [n.id],
                    updates: [n],
                    isUnread: !(n.read == true || readIds.contains(n.id))
                )
            }
        }

        // Phase 1: Silently collapse exact retry clones (same post #p URL, or same message within 24h)
        struct UniqueItem {
            let representative: Notif
            var allIds: [Int]
            var anyRead: Bool
        }

        var uniqueItems: [UniqueItem] = []
        var indicesByCloneKey: [String: [Int]] = [:]

        for n in sorted {
            let key = n.cloneKey
            let isPostClone = key.hasPrefix("post:")
            let ts = n.timecreated ?? 0
            let nRead = (n.read == true) || readIds.contains(n.id)

            var matchedIdx: Int?
            if let candidates = indicesByCloneKey[key] {
                for idx in candidates {
                    if isPostClone {
                        matchedIdx = idx
                        break
                    }
                    let repTs = uniqueItems[idx].representative.timecreated ?? 0
                    if abs(repTs - ts) <= cloneWindow {
                        matchedIdx = idx
                        break
                    }
                }
            }

            if let idx = matchedIdx {
                uniqueItems[idx].allIds.append(n.id)
                if nRead { uniqueItems[idx].anyRead = true }
            } else {
                let newIdx = uniqueItems.count
                uniqueItems.append(UniqueItem(representative: n, allIds: [n.id], anyRead: nRead))
                indicesByCloneKey[key, default: []].append(newIdx)
            }
        }

        // Phase 2: Stack distinct non-clone updates belonging to the same discussion thread
        var entries: [AlertEntry] = []
        var entryIndexByDiscussion: [Int: Int] = [:]

        for item in uniqueItems {
            let n = item.representative
            let itemUnread = !item.anyRead
            if let discId = n.effectiveDiscussionId, let existingIdx = entryIndexByDiscussion[discId] {
                let existing = entries[existingIdx]
                entries[existingIdx] = AlertEntry(
                    primary: existing.primary,
                    allIds: existing.allIds + item.allIds,
                    updates: existing.updates + [n],
                    isUnread: existing.isUnread || itemUnread
                )
            } else {
                if let discId = n.effectiveDiscussionId {
                    entryIndexByDiscussion[discId] = entries.count
                }
                entries.append(AlertEntry(
                    primary: n,
                    allIds: item.allIds,
                    updates: [n],
                    isUnread: itemUnread
                ))
            }
        }

        return entries
    }

    static func unreadCount(
        in raw: [Notif],
        readIds: Set<Int> = [],
        mutedKeys: Set<String>,
        groupDuplicates: Bool
    ) -> Int {
        build(from: raw, readIds: readIds, mutedKeys: mutedKeys, groupDuplicates: groupDuplicates)
            .filter(\.isUnread)
            .count
    }
}
