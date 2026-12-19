import Foundation
import SwiftUI

// MARK: - In-memory cache & selective batch pre-warmer for assignments and quizzes

final class ActivityCache {
    static let shared = ActivityCache()

    struct AssignSnapshot {
        let assign: Assign
        let status: StatusResp
        let graderName: String?
        let updatedAt: Date
    }

    struct QuizSnapshot {
        let quiz: QuizInfo
        let accessInfo: QuizAccessInfo?
        let attemptAccessInfo: QuizAttemptAccessInfo?
        let attempts: [QuizAttempt]
        let bestGrade: QuizBestGradeResp?
        let feedback: QuizFeedbackResp?
        let updatedAt: Date
    }

    private let lock = NSLock()
    private let warmCooldown: TimeInterval = 60

    private var assignSnapshots: [Int: AssignSnapshot] = [:]
    private var warmedAssigns: [Int: (assign: Assign, at: Date)] = [:]
    private var graderNames: [Int: String] = [:]

    private var quizSnapshots: [Int: QuizSnapshot] = [:]
    private var warmedQuizzesByCmid: [Int: QuizInfo] = [:]
    private var warmedQuizzesById: [Int: QuizInfo] = [:]

    private var warmedAssignCourseAt: [Int: Date] = [:]
    private var inFlightAssignCourses: Set<Int> = []
    private var warmedQuizCourseAt: [Int: Date] = [:]
    private var inFlightQuizCourses: Set<Int> = []

    private init() {}

    // MARK: Assignments

    func assignSnapshot(cmid: Int) -> AssignSnapshot? {
        lock.lock(); defer { lock.unlock() }
        return assignSnapshots[cmid]
    }

    func warmedAssign(cmid: Int) -> Assign? {
        lock.lock(); defer { lock.unlock() }
        return warmedAssigns[cmid]?.assign
    }

    func graderName(for id: Int) -> String? {
        lock.lock(); defer { lock.unlock() }
        return graderNames[id]
    }

    func storeGraderName(_ name: String, for id: Int) {
        guard id > 0, !name.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        graderNames[id] = name
    }

    func storeAssign(cmid: Int, assign: Assign, status: StatusResp?, graderName: String?) {
        let now = Date()
        lock.lock(); defer { lock.unlock() }
        warmedAssigns[cmid] = (assign, now)
        if let g = graderName, !g.isEmpty, let gid = status?.feedback?.grade?.grader, gid > 0 {
            graderNames[gid] = g
        }
        if let status {
            let resolvedGrader = graderName
                ?? assignSnapshots[cmid]?.graderName
                ?? status.feedback?.grade?.grader.flatMap { graderNames[$0] }
            assignSnapshots[cmid] = AssignSnapshot(
                assign: assign,
                status: status,
                graderName: resolvedGrader,
                updatedAt: now
            )
        }
    }

    func warmAssigns(courseId: Int) async {
        let shouldRun: Bool = {
            lock.lock(); defer { lock.unlock() }
            if inFlightAssignCourses.contains(courseId) { return false }
            if let last = warmedAssignCourseAt[courseId], Date().timeIntervalSince(last) < warmCooldown {
                return false
            }
            inFlightAssignCourses.insert(courseId)
            return true
        }()
        guard shouldRun else { return }
        defer {
            lock.lock()
            inFlightAssignCourses.remove(courseId)
            lock.unlock()
        }

        guard let r: AssignResp = try? await MoodleAPI.shared.call(
            "mod_assign_get_assignments", ["courseids": [courseId]]) else { return }
        let now = Date()
        lock.lock()
        for c in r.courses {
            for a in c.assignments {
                warmedAssigns[a.cmid] = (a, now)
            }
        }
        warmedAssignCourseAt[courseId] = now
        lock.unlock()
    }

    // MARK: Quizzes

    func quizSnapshot(cmid: Int) -> QuizSnapshot? {
        lock.lock(); defer { lock.unlock() }
        return quizSnapshots[cmid]
    }

    func warmedQuiz(cmid: Int, instance: Int?) -> QuizInfo? {
        lock.lock(); defer { lock.unlock() }
        if let q = warmedQuizzesByCmid[cmid] { return q }
        if let instance, let q = warmedQuizzesById[instance] { return q }
        return nil
    }

    func storeQuiz(cmid: Int, snapshot: QuizSnapshot) {
        lock.lock(); defer { lock.unlock() }
        quizSnapshots[cmid] = snapshot
        warmedQuizzesByCmid[cmid] = snapshot.quiz
        warmedQuizzesById[snapshot.quiz.id] = snapshot.quiz
    }

    func warmQuizzes(courseId: Int) async {
        let shouldRun: Bool = {
            lock.lock(); defer { lock.unlock() }
            if inFlightQuizCourses.contains(courseId) { return false }
            if let last = warmedQuizCourseAt[courseId], Date().timeIntervalSince(last) < warmCooldown {
                return false
            }
            inFlightQuizCourses.insert(courseId)
            return true
        }()
        guard shouldRun else { return }
        defer {
            lock.lock()
            inFlightQuizCourses.remove(courseId)
            lock.unlock()
        }

        guard let list = try? await MoodleAPI.shared.quizList(courseId: courseId) else { return }
        let now = Date()
        lock.lock()
        for q in list {
            if let cm = q.coursemodule { warmedQuizzesByCmid[cm] = q }
            warmedQuizzesById[q.id] = q
        }
        warmedQuizCourseAt[courseId] = now
        lock.unlock()
    }

    // MARK: Reset

    func clear() {
        lock.lock(); defer { lock.unlock() }
        assignSnapshots.removeAll()
        warmedAssigns.removeAll()
        graderNames.removeAll()
        quizSnapshots.removeAll()
        warmedQuizzesByCmid.removeAll()
        warmedQuizzesById.removeAll()
        warmedAssignCourseAt.removeAll()
        inFlightAssignCourses.removeAll()
        warmedQuizCourseAt.removeAll()
        inFlightQuizCourses.removeAll()
    }
}

// MARK: - Skeleton Placeholders (cold load)

private struct SkeletonPulse: ViewModifier {
    @State private var dim = false
    func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.42 : 0.92)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: dim)
            .onAppear { dim = true }
    }
}

private struct SkeletonBar: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12
    var radius: CGFloat = 6

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Theme.txt.opacity(0.09))
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

private struct SkeletonCard<Content: View>: View {
    @ObservedObject private var themes = ThemeStore.shared
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glowCard(radius: 14)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius(14), style: .continuous)
                    .stroke(Theme.line, lineWidth: themes.theme.palette.card == .glow ? 1 : 0)
            )
    }
}

struct AssignSkeletonView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Progress card skeleton
            SkeletonCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        SkeletonBar(width: 72, height: 10)
                        Spacer()
                        SkeletonBar(width: 78, height: 22, radius: 11)
                    }
                    HStack(spacing: 0) {
                        Spacer()
                        Circle().fill(Theme.txt.opacity(0.09)).frame(width: 13, height: 13)
                        Rectangle().fill(Theme.txt.opacity(0.09)).frame(height: 2)
                        Circle().fill(Theme.txt.opacity(0.09)).frame(width: 13, height: 13)
                        Rectangle().fill(Theme.txt.opacity(0.09)).frame(height: 2)
                        Circle().fill(Theme.txt.opacity(0.09)).frame(width: 13, height: 13)
                        Spacer()
                    }
                    .padding(.vertical, 4)
                    HStack {
                        VStack(spacing: 6) {
                            SkeletonBar(width: 68, height: 13)
                            SkeletonBar(width: 56, height: 10)
                        }
                        Spacer()
                        VStack(spacing: 6) {
                            SkeletonBar(width: 44, height: 13)
                            SkeletonBar(width: 56, height: 10)
                        }
                        Spacer()
                        VStack(spacing: 6) {
                            SkeletonBar(width: 64, height: 13)
                            SkeletonBar(width: 48, height: 10)
                        }
                    }
                    Rectangle().fill(Theme.line).frame(height: 1)
                    SkeletonBar(width: 180, height: 11)
                }
            }

            // Attachments card skeleton
            SkeletonCard {
                VStack(alignment: .leading, spacing: 14) {
                    SkeletonBar(width: 90, height: 10)
                    VStack(alignment: .leading, spacing: 6) {
                        SkeletonBar(width: 220, height: 15)
                        SkeletonBar(width: 110, height: 10)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        SkeletonBar(width: 170, height: 15)
                        SkeletonBar(width: 95, height: 10)
                    }
                }
            }

            // Submission card skeleton
            SkeletonCard {
                VStack(alignment: .leading, spacing: 14) {
                    SkeletonBar(width: 115, height: 10)
                    SkeletonBar(width: 200, height: 15)
                    SkeletonBar(width: 165, height: 15)
                    SkeletonBar(height: 46, radius: 23)
                }
            }
        }
        .modifier(SkeletonPulse())
        .accessibilityHidden(true)
    }
}

struct QuizSkeletonView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Status banner skeleton
            SkeletonCard {
                HStack(spacing: 10) {
                    Circle().fill(Theme.txt.opacity(0.09)).frame(width: 18, height: 18)
                    SkeletonBar(width: 190, height: 14)
                }
            }

            // Info card skeleton
            SkeletonCard {
                VStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { idx in
                        HStack {
                            SkeletonBar(width: idx % 2 == 0 ? 78 : 108, height: 13)
                            Spacer()
                            SkeletonBar(width: idx % 2 == 0 ? 118 : 82, height: 13)
                        }
                        .padding(.vertical, 12)
                        .overlay(
                            Rectangle()
                                .fill(Theme.line)
                                .frame(height: idx < 3 ? 1 : 0),
                            alignment: .bottom
                        )
                    }
                }
            }

            // Attempts card skeleton
            SkeletonCard {
                VStack(alignment: .leading, spacing: 10) {
                    SkeletonBar(width: 105, height: 10)
                    SkeletonBar(width: 130, height: 16)
                    SkeletonBar(width: 230, height: 11)
                }
            }
        }
        .modifier(SkeletonPulse())
        .accessibilityHidden(true)
    }
}
