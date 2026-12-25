import SwiftUI
import Combine

// MARK: - Quiz Landing Screen (Course > Quiz)

struct QuizView: View {
    let courseId: Int
    let module: Module
    @EnvironmentObject var app: AppState

    @State private var quiz: QuizInfo?
    @State private var accessInfo: QuizAccessInfo?
    @State private var attemptAccessInfo: QuizAttemptAccessInfo?
    @State private var attempts: [QuizAttempt]
    @State private var bestGrade: QuizBestGradeResp?
    @State private var feedback: QuizFeedbackResp?
    @State private var loading: Bool
    @State private var ready: Bool
    @State private var busy = false
    @State private var error: String?

    @State private var preflightContext: QuizPreflightContext?
    @State private var activeSession: QuizActiveSession?

    init(courseId: Int, module: Module) {
        self.courseId = courseId
        self.module = module
        let snap = ActivityCache.shared.quizSnapshot(cmid: module.id)
        _quiz = State(initialValue: snap?.quiz)
        _accessInfo = State(initialValue: snap?.accessInfo)
        _attemptAccessInfo = State(initialValue: snap?.attemptAccessInfo)
        _attempts = State(initialValue: snap?.attempts ?? [])
        _bestGrade = State(initialValue: snap?.bestGrade)
        _feedback = State(initialValue: snap?.feedback)
        _loading = State(initialValue: snap == nil)
        _ready = State(initialValue: snap != nil)
    }

    private var uid: Int { app.site?.userid ?? 0 }

    private var inProgressAttempt: QuizAttempt? {
        attempts.first(where: { $0.isInProgress })
    }

    private var sortedAttempts: [QuizAttempt] {
        attempts.sorted { ($0.attempt ?? $0.id) < ($1.attempt ?? $1.id) }
    }

    private var canStartNewAttempt: Bool {
        guard let quiz, quiz.hasquestions != 0 else { return false }
        guard accessInfo?.canattempt?.value == true else { return false }
        if accessInfo?.requiresSEB == true { return false }
        if !(accessInfo?.preventaccessreasons ?? []).isEmpty { return false }
        if !(attemptAccessInfo?.preventnewattemptreasons ?? []).isEmpty { return false }
        return true
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundColor(Tone.amber)
                        Text(error).font(Theme.font(.footnote)).foregroundColor(Theme.txt)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(QuizCardModifier(radius: 14, border: Tone.amber.opacity(0.28)))
                }

                if ready, let quiz {
                    restrictionsBanner

                    if let best = bestGrade, best.hasgrade?.value == true, let gradeVal = best.grade?.value {
                        gradeCard(quiz: quiz, grade: gradeVal, gradeToPass: best.gradetopass?.value)
                    }

                    infoCard(quiz)

                    if let intro = quiz.intro, !intro.plainText.isEmpty || intro.contains("<img") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("DESCRIPTION").font(Theme.font(.caption)).tracking(0.5).foregroundColor(Theme.muted)
                            QuizRichHTMLView(html: intro, font: Theme.read(.subheadline), color: Theme.txt)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(QuizCardModifier(radius: 14))
                    }

                    if let files = quiz.introfiles, !files.isEmpty {
                        introFilesCard(files)
                    }

                    attemptsCard(quiz)

                    primaryActionSection(quiz)
                } else if loading {
                    QuizSkeletonView()
                } else if error == nil {
                    Text("Quiz details aren't available yet.")
                        .font(Theme.font(.subheadline))
                        .foregroundColor(Theme.muted)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(QuizCardModifier(radius: 14))
                }

                NavigationLink {
                    WebActivityView(url: URL(string: module.url ?? "") ?? Site.url, title: module.name)
                } label: {
                    Text("Open on website")
                        .font(Theme.font(.subheadline))
                        .foregroundColor(Theme.accent)
                }
                .padding(.top, 4)
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader(module.name)
        .notebookBack()
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $preflightContext) { ctx in
            QuizPreflightSheet(context: ctx) { preflight in
                Task { await beginSession(with: ctx, preflight: preflight) }
            }
        }
        .fullScreenCover(item: $activeSession) { session in
            QuizSessionHost(session: session) {
                activeSession = nil
            }
        }
        .onChange(of: activeSession) { newVal in
            if newVal == nil {
                Task { await load() }
            }
        }
    }

    // MARK: Info & Cards

    private func infoCard(_ quiz: QuizInfo) -> some View {
        let rows = infoRows(quiz)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                HStack(alignment: .top, spacing: 12) {
                    Text(row.0)
                        .font(Theme.font(.subheadline))
                        .foregroundColor(Theme.muted)
                    Spacer(minLength: 12)
                    Text(row.1)
                        .font(Theme.font(.subheadline).weight(.semibold))
                        .foregroundColor(Theme.txt)
                        .multilineTextAlignment(.trailing)
                }
                .padding(14)
                .overlay(
                    Rectangle()
                        .fill(Theme.line)
                        .frame(height: idx < rows.count - 1 ? 1 : 0)
                        .padding(.horizontal, 14),
                    alignment: .bottom
                )
            }
        }
        .modifier(QuizCardModifier(radius: 14))
    }

    private func infoRows(_ quiz: QuizInfo) -> [(String, String)] {
        var rows: [(String, String)] = []
        if let open = quiz.timeopen, open > 0 {
            rows.append(("Opens", fmt(open)))
        }
        if let close = quiz.timeclose, close > 0 {
            rows.append(("Closes", fmt(close)))
        }
        if let limit = quiz.formattedTimeLimit {
            rows.append(("Time limit", limit))
        }
        let maxAttempts = quiz.attempts ?? 0
        rows.append(("Attempts allowed", maxAttempts == 0 ? "Unlimited" : "\(maxAttempts)"))
        if maxAttempts != 1 {
            rows.append(("Grading method", quiz.gradeMethodText))
        }
        if let pass = bestGrade?.gradetopass?.value, pass > 0 {
            let maxStr = quiz.grade?.value.map { " / \(quiz.formatMark($0))" } ?? ""
            rows.append(("Grade to pass", "\(quiz.formatMark(pass))\(maxStr)"))
        }
        if quiz.isSequential {
            rows.append(("Navigation", "Sequential"))
        }
        if rows.isEmpty {
            rows.append(("Activity", "Quiz"))
        }
        return rows
    }

    private func introFilesCard(_ files: [FileRef]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ATTACHMENTS").font(Theme.font(.caption)).foregroundColor(Theme.muted)
            ForEach(files) { f in
                if let urlStr = f.fileurl, let url = MoodleAPI.shared.fileURL(urlStr) {
                    NavigationLink {
                        FileViewer(url: url, title: f.filename ?? "File")
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "doc").foregroundColor(Theme.accent)
                            Text(f.filename ?? "File").foregroundColor(Theme.accent).lineLimit(2)
                            Spacer()
                            Image(systemName: "chevron.right").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(QuizCardModifier(radius: 14))
    }

    @ViewBuilder private var restrictionsBanner: some View {
        let accessReasons = (accessInfo?.preventaccessreasons ?? [])
            .map { $0.plainText }
            .filter { !$0.isEmpty }
        let newAttemptReasons = inProgressAttempt == nil
            ? (attemptAccessInfo?.preventnewattemptreasons ?? []).map { $0.plainText }.filter { !$0.isEmpty }
            : []
        let preventReasons = Array(Set(accessReasons + newAttemptReasons)).sorted()
        let seb = accessInfo?.requiresSEB == true
        let noQuestions = quiz?.hasquestions == 0

        if seb || !preventReasons.isEmpty || noQuestions {
            let accentColor = seb ? Tone.red : Tone.amber
            VStack(alignment: .leading, spacing: 10) {
                if seb {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundColor(Tone.red)
                        Text("This quiz requires Safe Exam Browser. Please use the website or a computer to attempt it.")
                            .font(Theme.font(.subheadline).weight(.medium))
                            .foregroundColor(Tone.red)
                    }
                }
                ForEach(preventReasons, id: \.self) { reason in
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundColor(Tone.amber)
                        Text(reason)
                            .font(Theme.font(.subheadline).weight(.medium))
                            .foregroundColor(Tone.amber)
                    }
                }
                if noQuestions {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundColor(Tone.amber)
                        Text("No questions have been added to this quiz yet.")
                            .font(Theme.font(.subheadline).weight(.medium))
                            .foregroundColor(Tone.amber)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(QuizCardModifier(radius: 14, border: accentColor.opacity(0.28)))
        } else if inProgressAttempt != nil || canStartNewAttempt {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundColor(Tone.green)
                Text("This quiz is open for attempts.")
                    .font(Theme.font(.subheadline).weight(.semibold))
                    .foregroundColor(Theme.txt)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(QuizCardModifier(radius: 14))
        }
    }

    private func gradeCard(quiz: QuizInfo, grade: Double, gradeToPass: Double?) -> some View {
        let maxGrade = quiz.grade?.value
        let maxStr = maxGrade.map { quiz.formatMark($0) }
        let ratio: Double? = maxGrade.flatMap { $0 > 0 ? min(max(grade / $0, 0), 1) : nil }
        let passed: Bool? = gradeToPass.flatMap { $0 > 0 ? (grade >= $0) : nil }

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("YOUR GRADE")
                    .font(Theme.font(.caption))
                    .tracking(0.5)
                    .foregroundColor(Theme.muted)
                Spacer()
                if let passed {
                    StatusPill(text: passed ? "Passed" : "Below pass", color: passed ? Tone.green : Tone.red)
                }
                Text(quiz.gradeMethodText)
                    .font(Theme.font(.caption))
                    .foregroundColor(Theme.muted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(quiz.formatMark(grade))
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(Theme.accent)
                if let maxStr {
                    Text("/ \(maxStr)")
                        .font(.system(size: 14))
                        .foregroundColor(Theme.muted)
                }
            }
            .padding(.top, 10)
            if let ratio {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Theme.line)
                        Capsule()
                            .fill(Theme.accent)
                            .frame(width: max(0, geo.size.width * ratio))
                    }
                }
                .frame(height: 6.5)
                .padding(.top, 12)
            }
            if let fbText = feedback?.feedbacktext, !fbText.plainText.isEmpty {
                Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 12)
                QuizRichHTMLView(html: fbText, font: Theme.read(.footnote), color: Theme.txt)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(QuizCardModifier(radius: 14))
    }

    private func attemptsCard(_ quiz: QuizInfo) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("YOUR ATTEMPTS")
                .font(Theme.font(.caption))
                .tracking(0.5)
                .foregroundColor(Theme.muted)
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 8)

            if sortedAttempts.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("No attempts yet")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(Theme.txt)
                    Text("You haven't attempted this quiz. Your grade will appear here after your first attempt.")
                        .font(Theme.font(.caption))
                        .foregroundColor(Theme.muted)
                        .lineSpacing(2)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(Array(sortedAttempts.enumerated()), id: \.element.id) { idx, att in
                    let isFirst = idx == 0
                    let isLast = idx == sortedAttempts.count - 1
                    let canReview = (accessInfo?.canreviewmyattempts?.value ?? true) && att.isFinished
                    if canReview {
                        NavigationLink {
                            QuizReviewView(attemptId: att.id, quiz: quiz, title: quiz.name)
                        } label: {
                            attemptRow(att, quiz: quiz, showChevron: true, isFirst: isFirst, isLast: isLast)
                        }
                        .buttonStyle(.plain)
                    } else if att.isInProgress {
                        Button {
                            Task { await prepareAttempt(quiz: quiz, resume: att) }
                        } label: {
                            attemptRow(att, quiz: quiz, showChevron: true, isFirst: isFirst, isLast: isLast)
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                    } else {
                        attemptRow(att, quiz: quiz, showChevron: false, isFirst: isFirst, isLast: isLast)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(QuizCardModifier(radius: 14))
    }

    private func attemptRow(_ att: QuizAttempt, quiz: QuizInfo, showChevron: Bool, isFirst: Bool, isLast: Bool) -> some View {
        let title = att.preview == 1 ? "Preview" : "Attempt \(att.attempt ?? 1)"
        let markText: String? = {
            guard let sum = att.sumgrades?.value else { return nil }
            let rawPart: String = {
                if let total = quiz.sumgrades?.value, total > 0 {
                    return "\(quiz.formatMark(sum)) / \(quiz.formatMark(total))"
                }
                return quiz.formatMark(sum)
            }()
            if let scaled = quiz.scaledGrade(for: sum), let maxG = quiz.grade?.value {
                return "Marks \(rawPart) · Grade \(quiz.formatMark(scaled)) / \(quiz.formatMark(maxG))"
            }
            return "Marks \(rawPart)"
        }()

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(Theme.txt)
                    StatusPill(text: att.stateTitle, color: att.stateColor)
                }
                if let finish = att.timefinish, finish > 0 {
                    Text("Submitted \(fmt(finish))\(att.durationText.map { " · \($0)" } ?? "")")
                        .font(Theme.font(.caption))
                        .foregroundColor(Theme.muted)
                        .padding(.top, 5)
                } else if let start = att.timestart, start > 0 {
                    Text("Started \(fmt(start))")
                        .font(Theme.font(.caption))
                        .foregroundColor(Theme.muted)
                        .padding(.top, 5)
                }
                if let markText {
                    Text(markText)
                        .font(Theme.font(.caption))
                        .foregroundColor(Theme.accent)
                        .padding(.top, 4)
                }
            }
            Spacer()
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .light))
                    .foregroundColor(Theme.muted)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, isFirst ? 4 : 14)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(
            Rectangle()
                .fill(Theme.line)
                .frame(height: isLast ? 0 : 1)
                .padding(.horizontal, 14),
            alignment: .bottom
        )
    }

    @ViewBuilder private func primaryActionSection(_ quiz: QuizInfo) -> some View {
        if let active = inProgressAttempt {
            VStack(spacing: 10) {
                Button {
                    Task { await prepareAttempt(quiz: quiz, resume: active) }
                } label: {
                    HStack {
                        if busy { ProgressView().tint(Theme.onAccent) }
                        Text(active.isOverdue ? "Finish overdue attempt" : "Continue your attempt")
                            .fontWeight(.bold)
                    }
                    .font(Theme.font(.body).weight(.bold))
                    .foregroundColor(Theme.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Theme.accent)
                    .clipShape(Capsule())
                }
                .disabled(busy)

                if let limit = quiz.formattedTimeLimit {
                    Text("Time limit \(limit). The timer starts when you begin and the attempt is submitted automatically when time runs out.")
                        .font(Theme.font(.caption))
                        .foregroundColor(Theme.muted)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                }
            }
        } else if canStartNewAttempt {
            VStack(spacing: 10) {
                Button {
                    Task { await prepareAttempt(quiz: quiz, resume: nil) }
                } label: {
                    HStack {
                        if busy { ProgressView().tint(Theme.onAccent) }
                        Text(sortedAttempts.isEmpty ? "Attempt quiz now" : "Re-attempt quiz")
                            .fontWeight(.bold)
                    }
                    .font(Theme.font(.body).weight(.bold))
                    .foregroundColor(Theme.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Theme.accent)
                    .clipShape(Capsule())
                }
                .disabled(busy)

                if let limit = quiz.formattedTimeLimit {
                    Text("Time limit \(limit). The timer starts when you begin and the attempt is submitted automatically when time runs out.")
                        .font(Theme.font(.caption))
                        .foregroundColor(Theme.muted)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                }
            }
        }
    }

    // MARK: Actions & Loading

    private func load() async {
        let wasReady = ready
        do {
            let knownQuizId = quiz?.id
                ?? ActivityCache.shared.warmedQuiz(cmid: module.id, instance: module.instance)?.id
                ?? module.instance

            let found: QuizInfo?
            var freshAccess: QuizAccessInfo?
            var freshAttemptAccess: QuizAttemptAccessInfo?
            var freshAttempts: [QuizAttempt] = []
            var freshBestGrade: QuizBestGradeResp?

            if let qid = knownQuizId {
                async let listReq = MoodleAPI.shared.quizList(courseId: courseId)
                async let aInfoReq = MoodleAPI.shared.quizAccessInfo(quizId: qid)
                async let attInfoReq = MoodleAPI.shared.quizAttemptAccessInfo(quizId: qid, attemptId: 0)
                async let attListReq = MoodleAPI.shared.quizUserAttempts(quizId: qid, userid: uid)
                async let bGradeReq = MoodleAPI.shared.quizBestGrade(quizId: qid, userid: uid)

                let list = try await listReq
                found = list.first(where: { $0.coursemodule == module.id })
                    ?? list.first(where: { $0.id == module.instance })

                if let f = found, f.id == qid {
                    freshAccess = try? await aInfoReq
                    freshAttemptAccess = try? await attInfoReq
                    freshAttempts = (try? await attListReq) ?? []
                    freshBestGrade = try? await bGradeReq
                } else if let f = found {
                    async let a2 = MoodleAPI.shared.quizAccessInfo(quizId: f.id)
                    async let att2 = MoodleAPI.shared.quizAttemptAccessInfo(quizId: f.id, attemptId: 0)
                    async let list2 = MoodleAPI.shared.quizUserAttempts(quizId: f.id, userid: uid)
                    async let bg2 = MoodleAPI.shared.quizBestGrade(quizId: f.id, userid: uid)
                    freshAccess = try? await a2
                    freshAttemptAccess = try? await att2
                    freshAttempts = (try? await list2) ?? []
                    freshBestGrade = try? await bg2
                }
            } else {
                let list = try await MoodleAPI.shared.quizList(courseId: courseId)
                found = list.first(where: { $0.coursemodule == module.id })
                    ?? list.first(where: { $0.id == module.instance })
                if let f = found {
                    async let aInfo = MoodleAPI.shared.quizAccessInfo(quizId: f.id)
                    async let attInfo = MoodleAPI.shared.quizAttemptAccessInfo(quizId: f.id, attemptId: 0)
                    async let attList = MoodleAPI.shared.quizUserAttempts(quizId: f.id, userid: uid)
                    async let bGrade = MoodleAPI.shared.quizBestGrade(quizId: f.id, userid: uid)
                    freshAccess = try? await aInfo
                    freshAttemptAccess = try? await attInfo
                    freshAttempts = (try? await attList) ?? []
                    freshBestGrade = try? await bGrade
                }
            }

            guard let found else {
                loading = false
                ready = false
                return
            }

            MoodleAPI.shared.quizView(quizId: found.id)

            let freshFeedback: QuizFeedbackResp?
            if freshBestGrade?.hasgrade?.value == true, let g = freshBestGrade?.grade?.value {
                freshFeedback = try? await MoodleAPI.shared.quizFeedback(quizId: found.id, grade: g)
            } else {
                freshFeedback = nil
            }

            let commit = {
                quiz = found
                accessInfo = freshAccess
                attemptAccessInfo = freshAttemptAccess
                attempts = freshAttempts
                bestGrade = freshBestGrade
                feedback = freshFeedback
                error = nil
                loading = false
                ready = true
            }
            if wasReady {
                commit()
            } else {
                withAnimation(.easeOut(duration: 0.18)) { commit() }
            }

            ActivityCache.shared.storeQuiz(
                cmid: module.id,
                snapshot: ActivityCache.QuizSnapshot(
                    quiz: found,
                    accessInfo: freshAccess,
                    attemptAccessInfo: freshAttemptAccess,
                    attempts: freshAttempts,
                    bestGrade: freshBestGrade,
                    feedback: freshFeedback,
                    updatedAt: Date()
                )
            )
        } catch {
            if !(error is CancellationError) {
                if !ready || !isOfflineError(error) {
                    self.error = error.localizedDescription
                }
                loading = false
            }
        }
    }

    private func prepareAttempt(quiz: QuizInfo, resume: QuizAttempt?) async {
        busy = true
        error = nil
        defer { busy = false }

        let targetAccess = try? await MoodleAPI.shared.quizAttemptAccessInfo(quizId: quiz.id, attemptId: resume?.id ?? 0)
        let needsPassword = accessInfo?.needsPassword == true
        let needsHonesty = accessInfo?.needsHonestyCheck == true
        let needsPreflightFlag = (targetAccess?.ispreflightcheckrequired?.value ?? false)
            || (attemptAccessInfo?.ispreflightcheckrequired?.value ?? false)
        let hasTimeLimit = (quiz.timelimit ?? 0) > 0 && resume == nil

        if needsPassword || needsHonesty || needsPreflightFlag || hasTimeLimit {
            preflightContext = QuizPreflightContext(
                quiz: quiz,
                resumeAttempt: resume,
                needsPassword: needsPassword,
                needsHonesty: needsHonesty,
                isTimedNewAttempt: hasTimeLimit,
                endTime: targetAccess?.endtime
            )
            return
        }

        await beginSession(
            with: QuizPreflightContext(
                quiz: quiz,
                resumeAttempt: resume,
                needsPassword: false,
                needsHonesty: false,
                isTimedNewAttempt: false,
                endTime: targetAccess?.endtime
            ),
            preflight: QuizPreflightData()
        )
    }

    private func beginSession(with ctx: QuizPreflightContext, preflight: QuizPreflightData) async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            let attempt: QuizAttempt
            if let existing = ctx.resumeAttempt {
                attempt = existing
            } else {
                attempt = try await MoodleAPI.shared.quizStartAttempt(quizId: ctx.quiz.id, preflight: preflight)
            }
            let acc = try? await MoodleAPI.shared.quizAttemptAccessInfo(quizId: ctx.quiz.id, attemptId: attempt.id)
            let resolvedEnd: Int? = {
                if let e = acc?.endtime, e > 0 { return e }
                if let e = ctx.endTime, e > 0 { return e }
                if let limit = ctx.quiz.timelimit, limit > 0, let start = attempt.timestart, start > 0 {
                    return start + limit
                }
                return nil
            }()
            activeSession = QuizActiveSession(
                id: attempt.id,
                quiz: ctx.quiz,
                attempt: attempt,
                initialPage: max(0, attempt.currentpage ?? 0),
                preflight: preflight,
                endTime: resolvedEnd
            )
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Preflight Sheet (Password / Honesty Check / Timed Quiz Confirmation)

struct QuizPreflightContext: Identifiable {
    let id = UUID()
    let quiz: QuizInfo
    let resumeAttempt: QuizAttempt?
    let needsPassword: Bool
    let needsHonesty: Bool
    let isTimedNewAttempt: Bool
    let endTime: Int?
}

struct QuizPreflightSheet: View {
    let context: QuizPreflightContext
    let onStart: (QuizPreflightData) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var password = ""
    @State private var honesty = false

    private var canProceed: Bool {
        if context.needsPassword && password.trimmingCharacters(in: .whitespaces).isEmpty {
            return false
        }
        if context.needsHonesty && !honesty {
            return false
        }
        return true
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let limit = context.quiz.formattedTimeLimit, context.resumeAttempt == nil {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Timed Quiz", systemImage: "clock.badge.exclamationmark")
                                .font(Theme.font(.headline))
                                .foregroundColor(Theme.accent)
                            Text("The quiz has a time limit of \(limit). Time will count down from the moment you start your attempt and you must submit before it expires.")
                                .font(Theme.read(.subheadline))
                                .foregroundColor(Theme.txt)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glowCard()
                    }

                    if context.needsPassword {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("QUIZ PASSWORD").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                            SecureField("Enter quiz password", text: $password)
                                .foregroundColor(Theme.txt)
                                .padding(12)
                                .background(Theme.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glowCard()
                    }

                    if context.needsHonesty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("ACADEMIC HONESTY").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                            Toggle(isOn: $honesty) {
                                Text("I understand that it is important that the work I submit is my own, completed without unauthorized help.")
                                    .font(Theme.read(.subheadline))
                                    .foregroundColor(Theme.txt)
                            }
                            .tint(Theme.accent)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glowCard()
                    }

                    Button {
                        dismiss()
                        onStart(QuizPreflightData(password: password, honestyChecked: honesty))
                    } label: {
                        Text(context.resumeAttempt == nil ? "Start attempt" : "Continue attempt")
                            .fontWeight(.semibold)
                            .foregroundColor(Theme.onAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.accent.opacity(canProceed ? 1 : 0.4))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(!canProceed)
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .appHeader(context.resumeAttempt == nil ? "Start Attempt" : "Continue Attempt")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .preferredColorScheme(ThemeStore.shared.theme.scheme)
    }
}

// MARK: - Active Attempt Session & Controller

struct QuizActiveSession: Identifiable, Hashable {
    let id: Int
    let quiz: QuizInfo
    let attempt: QuizAttempt
    let initialPage: Int
    let preflight: QuizPreflightData
    let endTime: Int?

    static func == (lhs: QuizActiveSession, rhs: QuizActiveSession) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private enum QuizSessionRoute: Hashable {
    case summary
    case review(Int)
}

struct QuizSessionHost: View {
    let session: QuizActiveSession
    let onClose: () -> Void

    @StateObject private var controller: QuizAttemptController
    @State private var path: [QuizSessionRoute] = []

    init(session: QuizActiveSession, onClose: @escaping () -> Void) {
        self.session = session
        self.onClose = onClose
        _controller = StateObject(wrappedValue: QuizAttemptController(session: session))
    }

    var body: some View {
        NavigationStack(path: $path) {
            QuizAttemptView(
                controller: controller,
                onOpenSummary: { path.append(.summary) },
                onClose: onClose
            )
            .navigationDestination(for: QuizSessionRoute.self) { route in
                switch route {
                case .summary:
                    QuizSummaryView(
                        controller: controller,
                        onJumpToPage: { page in
                            path.removeAll()
                            Task { await controller.navigate(to: page) }
                        },
                        onFinishedReview: { attemptId in
                            path.append(.review(attemptId))
                        },
                        onCloseSession: onClose
                    )
                case .review(let attemptId):
                    QuizReviewView(
                        attemptId: attemptId,
                        quiz: session.quiz,
                        title: session.quiz.name,
                        onDone: onClose
                    )
                }
            }
        }
        .preferredColorScheme(ThemeStore.shared.theme.scheme)
        .task {
            await controller.start()
        }
        .onChange(of: controller.autoSubmittedAttemptId) { submittedId in
            if let submittedId {
                path.append(.review(submittedId))
            }
        }
        .alert("Attempt submitted", isPresented: $controller.finishedWithoutReview) {
            Button("OK") { onClose() }
        } message: {
            Text("Your quiz attempt has been submitted. Review is currently not available for this quiz.")
        }
    }
}

@MainActor
final class QuizAttemptController: ObservableObject {
    let session: QuizActiveSession
    let buffer = QuizAnswerBuffer()

    @Published var attempt: QuizAttempt
    @Published var questions: [QuizQuestion] = []
    @Published var parsedQuestions: [Int: QuizParsedQuestion] = [:]
    @Published var summaryQuestions: [QuizQuestion] = []
    @Published var currentPage: Int
    @Published var nextPage: Int = -1
    @Published var endTime: Int
    @Published var secondsRemaining: Int?
    @Published var timerHidden = false

    @Published var loading = true
    @Published var busy = false
    @Published var error: String?
    @Published var notice: String?
    @Published var autoSubmittedAttemptId: Int?
    @Published var finishedWithoutReview = false

    private var timerTask: Task<Void, Never>?
    private var lastAutoSave = Date()
    private var didAutoSubmit = false

    init(session: QuizActiveSession) {
        self.session = session
        self.attempt = session.attempt
        self.currentPage = session.initialPage
        self.endTime = session.endTime ?? 0
    }

    deinit {
        timerTask?.cancel()
    }

    var totalPages: Int {
        max(attempt.totalPages, currentPage + 1)
    }

    func start() async {
        startCountdownLoopIfNeeded()
        await loadPage(currentPage)
        await refreshSummary()
    }

    private func startCountdownLoopIfNeeded() {
        guard endTime > 0 else { return }
        updateRemaining()
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                self.updateRemaining()
                if Date().timeIntervalSince(self.lastAutoSave) >= 45 && self.buffer.hasUnsavedChanges && !self.busy {
                    self.lastAutoSave = Date()
                    await self.saveDraftQuietly()
                }
            }
        }
    }

    private func updateRemaining() {
        guard endTime > 0 else { return }
        let rem = max(0, endTime - Int(Date().timeIntervalSince1970))
        secondsRemaining = rem
        if rem == 0 && !didAutoSubmit {
            didAutoSubmit = true
            Task { await handleTimeExpired() }
        }
    }

    func loadPage(_ page: Int) async {
        loading = questions.isEmpty
        error = nil
        do {
            let resp = try await MoodleAPI.shared.quizAttemptData(
                attemptId: attempt.id,
                page: page,
                preflight: session.preflight
            )
            attempt = resp.attempt
            currentPage = page
            nextPage = resp.nextpage
            questions = resp.questions
            var map: [Int: QuizParsedQuestion] = [:]
            for q in resp.questions {
                map[q.slot] = QuizHTMLParser.parse(q)
            }
            parsedQuestions = map
            buffer.seed(questions: resp.questions, parsed: map)
            lastAutoSave = Date()
            MoodleAPI.shared.quizViewAttempt(attemptId: attempt.id, page: page, preflight: session.preflight)

            if let acc = try? await MoodleAPI.shared.quizAttemptAccessInfo(quizId: session.quiz.id, attemptId: attempt.id),
               let et = acc.endtime, et > 0, et != endTime {
                endTime = et
                startCountdownLoopIfNeeded()
            }
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    func refreshSummary() async {
        if let resp = try? await MoodleAPI.shared.quizAttemptSummary(attemptId: attempt.id, preflight: session.preflight) {
            summaryQuestions = resp.questions
        }
    }

    func navigate(to targetPage: Int) async {
        guard !busy else { return }
        if session.quiz.isSequential && targetPage < currentPage { return }
        busy = true
        error = nil
        notice = nil
        defer { busy = false }

        do {
            if buffer.hasUnsavedChanges {
                let data = buffer.payload(for: questions, parsed: parsedQuestions)
                _ = try await MoodleAPI.shared.quizProcessAttempt(
                    attemptId: attempt.id,
                    data: data,
                    finish: false,
                    timeup: false,
                    preflight: session.preflight
                )
                buffer.markSaved()
            }
            await loadPage(targetPage)
            await refreshSummary()
        } catch let apiErr as APIError where (apiErr.code ?? "").contains("outofsequence") {
            notice = "Page refreshed to sync question order."
            await loadPage(currentPage)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func performQuestionAction(name: String, value: String) async {
        guard !busy else { return }
        busy = true
        error = nil
        notice = nil
        defer { busy = false }
        do {
            let data = buffer.payload(for: questions, parsed: parsedQuestions, extraAction: (name, value))
            _ = try await MoodleAPI.shared.quizProcessAttempt(
                attemptId: attempt.id,
                data: data,
                finish: false,
                timeup: false,
                preflight: session.preflight
            )
            buffer.markSaved()
            await loadPage(currentPage)
            await refreshSummary()
        } catch let apiErr as APIError where (apiErr.code ?? "").contains("outofsequence") {
            notice = "Question synced with server. Please try again."
            await loadPage(currentPage)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func toggleFlag(slot: Int) {
        let current = buffer.flagState[slot] ?? parsedQuestions[slot]?.initialFlagged ?? false
        let next = !current
        buffer.setFlagged(slot: slot, flagged: next)
        guard let post = parsedQuestions[slot]?.flagPostData else { return }
        Task {
            do {
                try await MoodleAPI.shared.quizUpdateFlag(
                    qubaid: post.qubaid,
                    questionid: post.questionId,
                    qaid: post.qaId,
                    slot: post.slot,
                    checksum: post.checksum,
                    newState: next
                )
                await refreshSummary()
            } catch {
                buffer.setFlagged(slot: slot, flagged: current)
            }
        }
    }

    func saveDraftQuietly() async {
        guard !questions.isEmpty else { return }
        let data = buffer.payload(for: questions, parsed: parsedQuestions)
        guard !data.isEmpty else { return }
        if (try? await MoodleAPI.shared.quizSaveAttempt(attemptId: attempt.id, data: data, preflight: session.preflight)) != nil {
            buffer.markSaved()
        }
    }

    func saveAndClose(onClose: () -> Void) async {
        busy = true
        error = nil
        defer { busy = false }
        if buffer.hasUnsavedChanges {
            let data = buffer.payload(for: questions, parsed: parsedQuestions)
            if !data.isEmpty {
                try? await MoodleAPI.shared.quizSaveAttempt(attemptId: attempt.id, data: data, preflight: session.preflight)
            }
        }
        timerTask?.cancel()
        onClose()
    }

    func openSummary() async -> Bool {
        guard !busy else { return false }
        busy = true
        error = nil
        notice = nil
        defer { busy = false }
        do {
            if buffer.hasUnsavedChanges {
                let data = buffer.payload(for: questions, parsed: parsedQuestions)
                _ = try await MoodleAPI.shared.quizProcessAttempt(
                    attemptId: attempt.id,
                    data: data,
                    finish: false,
                    timeup: false,
                    preflight: session.preflight
                )
                buffer.markSaved()
            }
            await refreshSummary()
            MoodleAPI.shared.quizViewAttemptSummary(attemptId: attempt.id, preflight: session.preflight)
            return true
        } catch let apiErr as APIError where (apiErr.code ?? "").contains("outofsequence") {
            notice = "Page refreshed to sync question order."
            await loadPage(currentPage)
            return false
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func submitAllAndFinish(timeup: Bool = false) async -> Int? {
        guard !busy || timeup else { return nil }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let data = timeup ? buffer.payload(for: questions, parsed: parsedQuestions) : []
            _ = try await MoodleAPI.shared.quizProcessAttempt(
                attemptId: attempt.id,
                data: data,
                finish: true,
                timeup: timeup,
                preflight: session.preflight
            )
            buffer.markSaved()
            timerTask?.cancel()
            let access = try? await MoodleAPI.shared.quizAccessInfo(quizId: session.quiz.id)
            if access?.canreviewmyattempts?.value == false {
                finishedWithoutReview = true
                return nil
            }
            return attempt.id
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    private func handleTimeExpired() async {
        timerTask?.cancel()
        if let revId = await submitAllAndFinish(timeup: true) {
            autoSubmittedAttemptId = revId
        } else {
            finishedWithoutReview = true
        }
    }
}

// MARK: - Countdown Banner

struct QuizTimerBanner: View {
    let seconds: Int
    @Binding var hidden: Bool

    private var color: Color {
        if seconds < 60 { return Tone.red }
        if seconds < 300 { return Tone.amber }
        return Theme.accent
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "timer")
                .foregroundColor(color)
            Text(hidden ? "Timer hidden" : "Time left: \(quizFormatCountdown(seconds))")
                .font(Theme.font(.subheadline).weight(.semibold).monospacedDigit())
                .foregroundColor(hidden ? Theme.muted : color)
            Spacer()
            Button(hidden ? "Show" : "Hide") {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
                    hidden.toggle()
                }
            }
            .font(Theme.font(.caption).weight(.semibold))
            .foregroundColor(Theme.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.surface2)
        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
    }
}

// MARK: - Attempt Question Screen

struct QuizAttemptView: View {
    @ObservedObject var controller: QuizAttemptController
    let onOpenSummary: () -> Void
    let onClose: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var showNavigator = false
    @State private var confirmClose = false

    var body: some View {
        VStack(spacing: 0) {
            if let rem = controller.secondsRemaining {
                QuizTimerBanner(seconds: rem, hidden: $controller.timerHidden)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Color.clear.frame(height: 1).id("quizTopAnchor")

                        if let notice = controller.notice {
                            Text(notice)
                                .font(Theme.font(.footnote))
                                .foregroundColor(Theme.accent)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .glowCard()
                        }

                        if let error = controller.error {
                            Text(error)
                                .font(Theme.font(.footnote))
                                .foregroundColor(Tone.red)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .glowCard()
                        }

                        if controller.loading {
                            ProgressView().tint(Theme.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 40)
                        } else {
                            ForEach(controller.questions) { q in
                                if let parsed = controller.parsedQuestions[q.slot] {
                                    QuizQuestionCardView(
                                        question: q,
                                        parsed: parsed,
                                        quiz: controller.session.quiz,
                                        readOnly: false,
                                        buffer: controller.buffer,
                                        busy: controller.busy,
                                        onToggleFlag: { controller.toggleFlag(slot: $0) },
                                        onAction: { name, val in
                                            Task { await controller.performQuestionAction(name: name, value: val) }
                                        }
                                    )
                                }
                            }
                        }

                        bottomNavBar {
                            withAnimation { proxy.scrollTo("quizTopAnchor", anchor: .top) }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader(controller.session.quiz.name)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("Close") {
                    if controller.buffer.hasUnsavedChanges {
                        confirmClose = true
                    } else {
                        Task { await controller.saveAndClose(onClose: onClose) }
                    }
                }
                .foregroundColor(Theme.accent)
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task {
                        await controller.refreshSummary()
                        showNavigator = true
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.grid.2x2")
                        Text("Page \(controller.currentPage + 1)/\(controller.totalPages)")
                            .font(Theme.font(.caption).weight(.semibold))
                    }
                    .foregroundColor(Theme.accent)
                }
            }
        }
        .sheet(isPresented: $showNavigator) {
            QuizNavigatorSheet(
                questions: controller.summaryQuestions.isEmpty ? controller.questions : controller.summaryQuestions,
                currentPage: controller.currentPage,
                isSequential: controller.session.quiz.isSequential,
                flagOverrides: controller.buffer.flagState,
                onSelectPage: { page in
                    showNavigator = false
                    Task { await controller.navigate(to: page) }
                },
                onOpenSummary: {
                    showNavigator = false
                    Task {
                        if await controller.openSummary() {
                            onOpenSummary()
                        }
                    }
                }
            )
        }
        .confirmationDialog("Leave this attempt?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Save & Exit") {
                Task { await controller.saveAndClose(onClose: onClose) }
            }
            Button("Discard unsaved & Exit", role: .destructive) {
                onClose()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your saved answers remain in this attempt so you can continue later.")
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background && controller.buffer.hasUnsavedChanges {
                Task { await controller.saveDraftQuietly() }
            }
        }
    }

    private func bottomNavBar(scrollToTop: @escaping () -> Void) -> some View {
        let canGoBack = controller.currentPage > 0 && !controller.session.quiz.isSequential
        let hasNext = controller.nextPage >= 0

        return HStack(spacing: 12) {
            if canGoBack {
                Button {
                    Task {
                        await controller.navigate(to: controller.currentPage - 1)
                        scrollToTop()
                    }
                } label: {
                    HStack {
                        Image(systemName: "chevron.left")
                        Text("Previous")
                    }
                    .fontWeight(.semibold)
                    .foregroundColor(Theme.txt)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Theme.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
                }
                .disabled(controller.busy)
            }

            Button {
                if hasNext {
                    Task {
                        await controller.navigate(to: controller.nextPage)
                        scrollToTop()
                    }
                } else {
                    Task {
                        if await controller.openSummary() {
                            onOpenSummary()
                        }
                    }
                }
            } label: {
                HStack {
                    if controller.busy { ProgressView().tint(Theme.onAccent) }
                    Text(hasNext ? "Next page" : "Finish attempt...")
                    if hasNext { Image(systemName: "chevron.right") }
                }
                .fontWeight(.semibold)
                .foregroundColor(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Theme.accent)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .disabled(controller.busy)
        }
        .padding(.top, 4)
    }
}

// MARK: - Question Navigator Sheet

struct QuizNavigatorSheet: View {
    let questions: [QuizQuestion]
    let currentPage: Int
    let isSequential: Bool
    let flagOverrides: [Int: Bool]
    let onSelectPage: (Int) -> Void
    let onOpenSummary: () -> Void
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 56), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if isSequential {
                        Text("Sequential navigation is enabled. You can only move forward to upcoming pages.")
                            .font(Theme.font(.caption))
                            .foregroundColor(Theme.muted)
                    }

                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(questions) { q in
                            let page = q.page ?? 0
                            let isCurrent = page == currentPage
                            let blocked = (q.blockedbyprevious?.value == true) || (isSequential && page < currentPage)
                            let flagged = flagOverrides[q.slot] ?? (q.flagged?.value ?? false)

                            Button {
                                guard !blocked else { return }
                                onSelectPage(page)
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    VStack(spacing: 4) {
                                        Text(q.isDescription ? "i" : q.displayNumber)
                                            .font(Theme.font(.headline).weight(.bold))
                                            .foregroundColor(Theme.txt)
                                        Circle()
                                            .fill(q.outcomeColor)
                                            .frame(width: 8, height: 8)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 54)
                                    .background(isCurrent ? Theme.accent.opacity(0.18) : Theme.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(isCurrent ? Theme.accent : Theme.line, lineWidth: isCurrent ? 2 : 1)
                                    )
                                    .opacity(blocked ? 0.45 : 1)

                                    if flagged {
                                        Image(systemName: "flag.fill")
                                            .font(.system(size: 10))
                                            .foregroundColor(Theme.accent)
                                            .padding(5)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(blocked)
                        }
                    }

                    Button {
                        onOpenSummary()
                    } label: {
                        Text("Finish attempt...")
                            .fontWeight(.semibold)
                            .foregroundColor(Theme.onAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Theme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .padding(.top, 8)
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .appHeader("Quiz Navigation")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .preferredColorScheme(ThemeStore.shared.theme.scheme)
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Attempt Summary Screen

struct QuizSummaryView: View {
    @ObservedObject var controller: QuizAttemptController
    let onJumpToPage: (Int) -> Void
    let onFinishedReview: (Int) -> Void
    let onCloseSession: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var confirmSubmit = false

    private var unansweredCount: Int {
        controller.summaryQuestions.filter { !$0.isDescription && $0.outcome == .unanswered }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            if let rem = controller.secondsRemaining {
                QuizTimerBanner(seconds: rem, hidden: $controller.timerHidden)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = controller.error {
                        Text(error)
                            .font(Theme.font(.footnote))
                            .foregroundColor(Tone.red)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glowCard()
                    }

                    if unansweredCount > 0 {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(Tone.amber)
                            Text("\(unansweredCount) question\(unansweredCount == 1 ? " is" : "s are") not yet answered.")
                                .font(Theme.font(.footnote))
                                .foregroundColor(Theme.txt)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glowCard()
                    }

                    VStack(spacing: 0) {
                        ForEach(Array(controller.summaryQuestions.enumerated()), id: \.element.id) { idx, q in
                            let page = q.page ?? 0
                            let canJump = !controller.session.quiz.isSequential && q.blockedbyprevious?.value != true
                            let flagged = controller.buffer.flagState[q.slot] ?? (q.flagged?.value ?? false)

                            Button {
                                guard canJump else { return }
                                onJumpToPage(page)
                            } label: {
                                HStack(spacing: 12) {
                                    Text(q.isDescription ? "Info" : "Question \(q.displayNumber)")
                                        .fontWeight(.semibold)
                                        .foregroundColor(Theme.txt)
                                    if flagged {
                                        Image(systemName: "flag.fill")
                                            .font(.system(size: 12))
                                            .foregroundColor(Theme.accent)
                                    }
                                    Spacer()
                                    StatusPill(text: q.statusLabel, color: q.outcomeColor)
                                    if canJump {
                                        Image(systemName: "chevron.right")
                                            .font(Theme.font(.caption))
                                            .foregroundColor(Theme.muted)
                                    }
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .overlay(
                                    Rectangle().fill(Theme.line).frame(height: idx < controller.summaryQuestions.count - 1 ? 1 : 0),
                                    alignment: .bottom
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(!canJump)
                        }
                    }
                    .glowCard()

                    VStack(spacing: 10) {
                        if !controller.session.quiz.isSequential {
                            Button {
                                dismiss()
                            } label: {
                                Text("Return to attempt")
                                    .fontWeight(.semibold)
                                    .foregroundColor(Theme.txt)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(Theme.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
                            }
                            .disabled(controller.busy)
                        }

                        Button {
                            confirmSubmit = true
                        } label: {
                            HStack {
                                if controller.busy { ProgressView().tint(Theme.onAccent) }
                                Text("Submit all and finish").fontWeight(.semibold)
                            }
                            .foregroundColor(Theme.onAccent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .disabled(controller.busy)
                    }
                }
                .padding(16)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader("Summary of Attempt")
        .confirmationDialog("Submit all and finish?", isPresented: $confirmSubmit, titleVisibility: .visible) {
            Button("Submit all and finish", role: .destructive) {
                Task {
                    if let reviewId = await controller.submitAllAndFinish() {
                        onFinishedReview(reviewId)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(unansweredCount > 0
                 ? "You still have \(unansweredCount) unanswered question\(unansweredCount == 1 ? "" : "s"). Once you submit, you cannot change your answers."
                 : "Once you submit, you will no longer be able to change your answers for this attempt.")
        }
    }
}

// MARK: - Attempt Review Screen

enum QuizReviewFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case correct = "Correct"
    case incorrect = "Incorrect"
    case flagged = "Flagged"
    var id: String { rawValue }
}

struct QuizReviewView: View {
    let attemptId: Int
    let quiz: QuizInfo?
    let title: String
    var onDone: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @StateObject private var buffer = QuizAnswerBuffer()
    @State private var review: QuizAttemptReviewResp?
    @State private var parsedQuestions: [Int: QuizParsedQuestion] = [:]
    @State private var filter: QuizReviewFilter = .all
    @State private var loading = true
    @State private var error: String?

    private var filteredQuestions: [QuizQuestion] {
        guard let questions = review?.questions else { return [] }
        switch filter {
        case .all:
            return questions
        case .correct:
            return questions.filter { $0.outcome == .correct || $0.outcome == .partial }
        case .incorrect:
            return questions.filter { $0.outcome == .incorrect || $0.outcome == .unanswered }
        case .flagged:
            return questions.filter { buffer.flagState[$0.slot] ?? ($0.flagged?.value ?? false) }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Review unavailable", systemImage: "lock.circle")
                                .font(Theme.font(.headline))
                                .foregroundColor(Tone.amber)
                            Text(error)
                                .font(Theme.font(.subheadline))
                                .foregroundColor(Theme.txt)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glowCard()
                    } else if let review {
                        summaryCard(review)

                        if !review.questions.isEmpty {
                            quickJumpStrip(review.questions) { slot in
                                filter = .all
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                    withAnimation { proxy.scrollTo("review-q-\(slot)", anchor: .top) }
                                }
                            }
                            filterStrip
                        }

                        if filteredQuestions.isEmpty {
                            Text("No questions match this filter.")
                                .font(Theme.font(.subheadline))
                                .foregroundColor(Theme.muted)
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .glowCard()
                        } else {
                            ForEach(filteredQuestions) { q in
                                if let parsed = parsedQuestions[q.slot] {
                                    QuizQuestionCardView(
                                        question: q,
                                        parsed: parsed,
                                        quiz: quiz,
                                        readOnly: true,
                                        buffer: buffer,
                                        onToggleFlag: { toggleFlag(slot: $0) }
                                    )
                                    .id("review-q-\(q.slot)")
                                }
                            }
                        }

                        Button {
                            if let onDone { onDone() } else { dismiss() }
                        } label: {
                            Text("Finish review")
                                .fontWeight(.semibold)
                                .foregroundColor(Theme.onAccent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Theme.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .padding(.top, 4)
                    } else if loading {
                        ProgressView().tint(Theme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    }
                }
                .padding(16)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader(title)
        .navigationBarBackButtonHidden(onDone != nil)
        .modifier(QuizReviewBackModifier(isEmbedded: onDone != nil))
        .toolbar {
            if let onDone {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { onDone() }
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .task { await load() }
    }

    private func summaryCard(_ rev: QuizAttemptReviewResp) -> some View {
        let att = rev.attempt
        var rows: [(String, String)] = []
        if let s = att.timestart, s > 0 { rows.append(("Started on", fmt(s))) }
        rows.append(("State", att.stateTitle))
        if let f = att.timefinish, f > 0 { rows.append(("Completed on", fmt(f))) }
        if let d = att.durationText { rows.append(("Time taken", d)) }

        if let sum = att.sumgrades?.value {
            if let total = quiz?.sumgrades?.value, total > 0 {
                let pct = Int(((sum / total) * 100).rounded())
                let sStr = quiz?.formatMark(sum) ?? String(format: "%.2f", sum)
                let tStr = quiz?.formatMark(total) ?? String(format: "%.2f", total)
                rows.append(("Marks", "\(sStr) / \(tStr) (\(pct)%)"))
            } else {
                rows.append(("Marks", quiz?.formatMark(sum) ?? String(format: "%.2f", sum)))
            }
        }

        if let gradeStr = rev.grade?.value.plainText, !gradeStr.isEmpty {
            if let maxG = quiz?.grade?.value, !gradeStr.contains("/") {
                rows.append(("Grade", "\(gradeStr) out of \(quiz?.formatMark(maxG) ?? String(format: "%.2f", maxG))"))
            } else {
                rows.append(("Grade", gradeStr))
            }
        } else if let sum = att.sumgrades?.value, let scaled = quiz?.scaledGrade(for: sum), let maxG = quiz?.grade?.value {
            rows.append(("Grade", "\(quiz?.formatMark(scaled) ?? "") out of \(quiz?.formatMark(maxG) ?? "")"))
        }

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { idx, r in
                let hasExtra = !(rev.additionaldata ?? []).isEmpty
                let showDivider = idx < rows.count - 1 || hasExtra
                HStack(alignment: .top, spacing: 12) {
                    Text(r.0).foregroundColor(Theme.muted).frame(width: 120, alignment: .leading)
                    Text(r.1).foregroundColor(Theme.txt).fontWeight(r.0 == "Grade" ? .semibold : .regular)
                    Spacer()
                }
                .padding(14)
                .overlay(Rectangle().fill(Theme.line).frame(height: showDivider ? 1 : 0), alignment: .bottom)
            }
            ForEach(Array((rev.additionaldata ?? []).enumerated()), id: \.element.id) { idx, extra in
                let isLast = idx == (rev.additionaldata?.count ?? 0) - 1
                VStack(alignment: .leading, spacing: 4) {
                    Text(extra.title.plainText).font(Theme.font(.caption).weight(.semibold)).foregroundColor(Theme.muted)
                    QuizRichHTMLView(html: extra.content, font: Theme.read(.subheadline), color: Theme.txt)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(Rectangle().fill(Theme.line).frame(height: isLast ? 0 : 1), alignment: .bottom)
            }
        }
        .glowCard()
    }

    private func quickJumpStrip(_ questions: [QuizQuestion], onTap: @escaping (Int) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(questions) { q in
                    let flagged = buffer.flagState[q.slot] ?? (q.flagged?.value ?? false)
                    Button {
                        onTap(q.slot)
                    } label: {
                        HStack(spacing: 4) {
                            Circle().fill(q.outcomeColor).frame(width: 7, height: 7)
                            Text(q.isDescription ? "i" : q.displayNumber)
                                .font(Theme.font(.caption).weight(.bold))
                                .foregroundColor(Theme.txt)
                            if flagged {
                                Image(systemName: "flag.fill")
                                    .font(.system(size: 9))
                                    .foregroundColor(Theme.accent)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.surface2)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(q.outcomeColor.opacity(0.6), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(QuizReviewFilter.allCases) { f in
                    let selected = filter == f
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            filter = f
                        }
                    } label: {
                        Text(f.rawValue)
                            .font(Theme.font(.footnote).weight(.semibold))
                            .foregroundColor(selected ? Theme.onAccent : Theme.txt)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(selected ? Theme.accent : Theme.surface2)
                            .clipShape(Capsule())
                    }
                }
            }
        }
    }

    private func load() async {
        do {
            let resp = try await MoodleAPI.shared.quizAttemptReview(attemptId: attemptId, page: -1)
            review = resp
            var map: [Int: QuizParsedQuestion] = [:]
            for q in resp.questions {
                map[q.slot] = QuizHTMLParser.parse(q)
            }
            parsedQuestions = map
            buffer.seed(questions: resp.questions, parsed: map)
            MoodleAPI.shared.quizViewAttemptReview(attemptId: attemptId)
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func toggleFlag(slot: Int) {
        let current = buffer.flagState[slot] ?? parsedQuestions[slot]?.initialFlagged ?? false
        let next = !current
        buffer.setFlagged(slot: slot, flagged: next)
        guard let post = parsedQuestions[slot]?.flagPostData else { return }
        Task {
            do {
                try await MoodleAPI.shared.quizUpdateFlag(
                    qubaid: post.qubaid,
                    questionid: post.questionId,
                    qaid: post.qaId,
                    slot: post.slot,
                    checksum: post.checksum,
                    newState: next
                )
            } catch {
                buffer.setFlagged(slot: slot, flagged: current)
            }
        }
    }
}

private struct QuizReviewBackModifier: ViewModifier {
    let isEmbedded: Bool
    func body(content: Content) -> some View {
        if isEmbedded {
            content.topNavFade()
        } else {
            content.notebookBack()
        }
    }
}

private struct QuizCardModifier: ViewModifier {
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
