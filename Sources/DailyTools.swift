import SwiftUI
import PhotosUI

// MARK: - Three shortcut tiles at the top of Noticeboard
//
// The student picks up to three of the Academic Tools to keep one tap away: To-Do List, Final Exam Calculator, My Drive,
// Auto Attendance, Study Plan Tracker, Semester Resources. Each tile shows a live line (what is due, on / off, progress).
// Touch and hold a tile to change or remove it.

enum DailyTool: String, CaseIterable, Identifiable {
    case todo, calculator, drive, attendance, timetable, studyPlan, resources
    var id: String { rawValue }

    var title: String {
        switch self {
        case .todo: return "To-Do List"
        case .calculator: return "Final Exam"
        case .drive: return "My Drive"
        case .attendance: return "Auto Attendance"
        case .timetable: return "Timetable"
        case .studyPlan: return "Study Plan"
        case .resources: return "Resources"
        }
    }
    var fullTitle: String {
        switch self {
        case .todo: return "To-Do List"
        case .calculator: return "Final Exam Calculator"
        case .drive: return "My Drive"
        case .attendance: return "Auto Attendance"
        case .timetable: return "Class Timetable"
        case .studyPlan: return "Study Plan Tracker"
        case .resources: return "Semester Resources"
        }
    }
    var icon: String {
        switch self {
        case .todo: return "todo.book"
        case .calculator: return "function"
        case .drive: return "externaldrive"
        case .attendance: return "checkmark.circle"
        case .timetable: return "calendar"
        case .studyPlan: return "calendar.badge.checkmark"
        case .resources: return "books.vertical"
        }
    }
}

/// The tool's icon. "todo.book" is not an SF Symbol (it is drawn, see TodoBookIcon), so Image(systemName:) shows nothing for it
private struct DailyToolIcon: View {
    let tool: DailyTool
    var size: CGFloat = 16
    var body: some View {
        if tool.icon == "todo.book" { TodoBookIcon(size: size) } else { Image(systemName: tool.icon) }
    }
}

@MainActor
final class DailyToolStore: ObservableObject {
    static let shared = DailyToolStore()
    private static let key = "daily.tools.v1"
    static let slotCount = 3

    /// Three slots; nil = empty
    @Published private(set) var slots: [DailyTool?]

    private init() {
        let saved = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        slots = (0..<Self.slotCount).map { i in i < saved.count ? DailyTool(rawValue: saved[i]) : nil }
    }

    /// A tool lives in one slot only: choosing it again moves it
    func set(_ tool: DailyTool?, at slot: Int) {
        guard slots.indices.contains(slot) else { return }
        if let tool, let old = slots.firstIndex(where: { $0 == tool }) { slots[old] = nil }
        slots[slot] = tool
        UserDefaults.standard.set(slots.map { $0?.rawValue ?? "" }, forKey: Self.key)
    }
}

private struct ToolSlot: Identifiable { let id: Int }

private extension View {
    @ViewBuilder func unclippedScroll() -> some View {
        if #available(iOS 17.0, *) {
            self.scrollClipDisabled()
        } else {
            self.padding(.vertical, 16)
                .padding(.vertical, -16)
        }
    }
}

struct DailyToolsRow: View {
    @ObservedObject private var imaluum = IMaluumStore.shared
    @ObservedObject private var timetable = TimetableManager.shared

    /// Width of one tile so 3 fit cleanly in one row with the 4th slightly peeking in
    private var tileWidth: CGFloat {
        let screenW = UIScreen.main.bounds.width
        let available = max(260, screenW - 32)   // matches 16 pt horizontal page padding
        // 3 tiles + 2 gaps (10 pt each) + ~20 pt peek of the 4th tile
        return floor((available - 20 - 20) / 3)
    }

    private func subtitle(for tool: IMaluumTool) -> String {
        switch tool {
        case .timetable:
            if let t = imaluum.defaultSchedule?.timetable ?? timetable.data {
                return "\(t.codes.count) subject\(t.codes.count == 1 ? "" : "s")"
            }
            return "Schedule"
        case .cams:
            if let c = imaluum.cams?.courses, !c.isEmpty {
                return "\(c.count) course\(c.count == 1 ? "" : "s")"
            }
            return "Carry marks"
        case .finalExam:
            if let e = imaluum.exams?.exams, !e.isEmpty {
                return "\(e.count) paper\(e.count == 1 ? "" : "s")"
            }
            return "Schedule"
        case .result:
            if let gpa = imaluum.defaultResult?.summary?.gpa, !gpa.isEmpty {
                return "GPA \(gpa)"
            }
            return "Grades"
        case .mahallah:
            if let m = imaluum.mahallah?.records.first {
                return m.room.isEmpty ? m.mahallah : "Room \(m.room)"
            }
            return "Hostel"
        case .finance:
            return imaluum.hasFinancePDF ? "Statement PDF" : "Statement"
        }
    }

    var body: some View {
        if !imaluum.isLinked {
            Button { ToolPresenter.shared.openIMaluumLink() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "link")
                        .font(Theme.font(.subheadline).weight(.semibold))
                        .foregroundColor(Theme.accent)
                        .frame(width: 34, height: 34)
                        .background(Theme.accent.opacity(0.16))
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Link your iMa'luum account to access widgets")
                            .font(Theme.font(.subheadline).weight(.semibold))
                            .foregroundColor(Theme.txt)
                            .multilineTextAlignment(.leading)
                        Text("Timetable, CAMs, Final Exam, Result, MyMahallah & Finance")
                            .font(Theme.font(.caption))
                            .foregroundColor(Theme.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(Theme.font(.caption).weight(.semibold))
                        .foregroundColor(Theme.muted)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glowCard(radius: 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(IMaluumTool.allCases) { tool in
                        Button { ToolPresenter.shared.openIMaluum(tool) } label: {
                            IMaluumToolTile(tool: tool, subtitle: subtitle(for: tool), width: tileWidth)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .unclippedScroll()
            .padding(.horizontal, -16)
        }
    }
}

private struct IMaluumToolTile: View {
    let tool: IMaluumTool
    let subtitle: String
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: tool.icon)
                .font(.system(size: 20, weight: .regular))
                .foregroundColor(Theme.accent)
                .frame(width: 26, height: 26, alignment: .leading)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 1) {
                Text(tool.title)
                    .font(Theme.font(.footnote).weight(.semibold))
                    .foregroundColor(Theme.txt)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(subtitle)
                    .font(Theme.font(.caption2))
                    .foregroundColor(Theme.muted)
                    .lineLimit(1)
            }
        }
        .padding(11)
        .frame(width: width, height: 92, alignment: .leading)
        .background {
            Color.clear
                .frame(width: width, height: 92)
                .glowCard(radius: 14)
                .padding(32)
                .drawingGroup()
                .allowsHitTesting(false)
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius(14), style: .continuous))
    }
}

// MARK: - Back Tap setup

struct DailyBackTapGuide: View {
    @Environment(\.dismiss) private var dismiss

    private let steps: [(String, String)] = [
        ("Make the Shortcut", "Open the Shortcuts app, tap + and add two actions: Take Screenshot, then Send to Noticeboard (search for iTa'leem). Add the second action directly under the first so its Screenshot field fills itself in; if it is empty, tap it and pick the Screenshot output of Take Screenshot. If you made the Shortcut before, delete the old Send to Noticeboard action and add it again. Name it \"Noticeboard\"."),
        ("Turn on Back Tap", "Settings > Accessibility > Touch > Back Tap > Double Tap, then choose that Shortcut."),
        ("Use it", "On any screen with a message about a cancelled, online or moved class, double-tap the back of the iPhone. The screenshot is read on the phone and the result shows up here."),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .top, spacing: 14) {
                            Text("\(i + 1)").font(Theme.font(.subheadline).weight(.bold)).foregroundColor(Theme.onAccent)
                                .frame(width: 28, height: 28).background(Theme.accent).clipShape(Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text(s.0).font(Theme.font(.subheadline).weight(.semibold)).foregroundColor(Theme.txt)
                                Text(s.1).font(Theme.read(.footnote)).foregroundColor(Theme.muted)
                            }
                        }
                    }
                    Button {
                        if let u = URL(string: "shortcuts://") { UIApplication.shared.open(u) }
                    } label: {
                        Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
                            .font(Theme.font(.subheadline).weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Theme.accent).foregroundColor(Theme.onAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    Text("Copied a message instead? \"Send Clipboard to Noticeboard\" (its own action, no Screenshot field) uses the picture or text on the clipboard. The subject is found from its name, course code or short form (DES, SE...). Anything it can't place is saved as a notice so you can edit it.")
                        .font(Theme.read(.footnote)).foregroundColor(Theme.muted)
                }
                .padding(20)
            }
            .background(Theme.bg.ignoresSafeArea())
            .appHeader("Send with Back Tap")
            .topNavFade()
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .preferredColorScheme(ThemeStore.shared.theme.scheme)
        .presentationDetents([.medium, .large])
    }
}
