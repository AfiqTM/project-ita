import SwiftUI
import PDFKit

// MARK: - Top Status Banner (matches OfflineBanner pill style)

struct IMaluumStatusBanner: View {
    let message: String?

    var body: some View {
        Group {
            if let message, !message.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: message.lowercased().contains("offline") ? "wifi.slash" : "exclamationmark.triangle")
                    Text(message)
                }
                .font(Theme.font(.caption2).weight(.semibold))
                .foregroundColor(Theme.muted)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Theme.surface2)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.line))
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: message)
    }
}

// MARK: - Link iMa'luum Account (Others > App Preferences > Link iMa'luum Account)

struct IMaluumLinkView: View {
    @ObservedObject private var store = IMaluumStore.shared
    @EnvironmentObject var app: AppState
    @AppStorage(DevMode.key) private var devOn = false
    @State private var chosenMode: IMaluumMode = IMaluumStore.shared.mode == .oneTime ? .oneTime : .autoLogin
    @State private var matric = ""
    @State private var password = ""
    @State private var useCustomCreds = false
    @State private var editingCredentials = false
    @State private var busy = false
    @State private var statusText: String?
    @State private var statusError = false
    @State private var confirmUnlink = false

    private var savedCreds: SavedCredentials? { SavedLoginStore.load() }
    private var usingSavedAuto: Bool {
        chosenMode == .autoLogin && savedCreds != nil && !useCustomCreds
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if store.isLinked && !editingCredentials {
                    linkedStatusCard
                } else {
                    // Mode chooser
                    VStack(alignment: .leading, spacing: 12) {
                        Text("SIGN-IN METHOD")
                            .font(Theme.font(.caption).weight(.semibold))
                            .foregroundColor(Theme.muted)

                        modeOption(
                            mode: .autoLogin,
                            title: "Save login locally",
                            detail: "Saves your IIUM login locally (shared with iTa'leem). iMa'luum widgets sign in automatically and reuse your active session while the app is open."
                        )

                        modeOption(
                            mode: .oneTime,
                            title: "One-time login",
                            detail: "Signs in once to save your iMa'luum info locally. No password is stored, sign in again to refresh new data."
                        )
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).glowCard()

                    // Credentials & Link action
                    VStack(alignment: .leading, spacing: 12) {
                        Text("IIUM ACCOUNT")
                            .font(Theme.font(.caption).weight(.semibold))
                            .foregroundColor(Theme.muted)

                        if usingSavedAuto, let creds = savedCreds {
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark.shield.fill")
                                    .font(.system(size: 20))
                                    .foregroundColor(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Using saved IIUM login")
                                        .font(Theme.font(.subheadline).weight(.semibold))
                                        .foregroundColor(Theme.txt)
                                    Text("Matric no. \(creds.user) · already saved on this iPhone")
                                        .font(Theme.font(.caption))
                                        .foregroundColor(Theme.muted)
                                }
                                Spacer()
                            }
                            .padding(12)
                            .background(Theme.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                            Button("Use a different matric no. or password") {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                    useCustomCreds = true
                                    matric = creds.user
                                }
                            }
                            .font(Theme.font(.caption).weight(.semibold))
                            .foregroundColor(Theme.accent)
                            .buttonStyle(.plain)
                        } else {
                            TextField("Matric no.", text: $matric)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(10)
                                .background(Theme.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            SecureField("Password", text: $password)
                                .padding(10)
                                .background(Theme.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                            if chosenMode == .autoLogin && savedCreds != nil {
                                Button("Use already-saved login instead") {
                                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                        useCustomCreds = false
                                        password = ""
                                    }
                                }
                                .font(Theme.font(.caption).weight(.semibold))
                                .foregroundColor(Theme.accent)
                                .buttonStyle(.plain)
                            }
                        }

                        Button {
                            Task { await performLink() }
                        } label: {
                            HStack(spacing: 8) {
                                if busy {
                                    ProgressView().tint(Theme.onAccent)
                                    Text("Signing in & syncing…")
                                } else {
                                    Image(systemName: "link")
                                    Text("Login & Sync")
                                }
                            }
                            .font(Theme.font(.subheadline).weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(canSubmit ? Theme.accent : Theme.surface2)
                            .foregroundColor(canSubmit ? Theme.onAccent : Theme.muted)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(busy || !canSubmit)

                        if editingCredentials && store.isLinked {
                            Button("Cancel") {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                    editingCredentials = false
                                    useCustomCreds = false
                                    password = ""
                                }
                            }
                            .font(Theme.font(.caption).weight(.semibold))
                            .foregroundColor(Theme.muted)
                            .frame(maxWidth: .infinity)
                            .buttonStyle(.plain)
                        }

                        if let statusText {
                            Text(statusText)
                                .font(Theme.font(.caption))
                                .foregroundColor(statusError ? Color(hex: ThemeStore.shared.palette.red) : Theme.accent)
                        }

                        Text("iMa'luum and iTa'leem share the same IIUM account. Saving your login locally here also fills Saved login for iTa'leem so you don't have to enter it twice.")
                            .font(Theme.font(.caption))
                            .foregroundColor(Theme.muted)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).glowCard()
                }

                Text("Once linked, swipe right on Courses to open **Noticeboard** and view your iMa'luum widgets (Timetable, CAMs, Finals, Results, MyMahallah, and Finance).")
                    .font(Theme.font(.caption))
                    .foregroundColor(Theme.muted)
                    .padding(.horizontal, 4)

                if devOn && DevMode.allowed(app.site?.fullname) {
                    DevLogCard(channel: .imaluum)
                }
            }
            .padding(16)
            .animation(.spring(response: 0.30, dampingFraction: 0.86), value: store.isLinked)
            .animation(.spring(response: 0.30, dampingFraction: 0.86), value: editingCredentials)
            .animation(.spring(response: 0.26, dampingFraction: 0.86), value: useCustomCreds)
            .animation(.easeInOut(duration: 0.2), value: statusText)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.bg.ignoresSafeArea())
        .appHeader("Link iMa'luum Account")
        .notebookBack()
        .onAppear {
            if matric.isEmpty {
                matric = store.linkedMatric.isEmpty ? (savedCreds?.user ?? "") : store.linkedMatric
            }
        }
        .confirmationDialog("Unlink iMa'luum account?", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("Unlink & clear saved data", role: .destructive) {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                    store.unlink()
                    editingCredentials = false
                    statusText = "iMa'luum account unlinked."
                    statusError = false
                }
            }
        } message: {
            Text("Saved iMa'luum timetable, CAMs, exam, result, mahallah, and finance data will be removed from this phone. Your iTa'leem Saved login is kept.")
        }
    }

    private var linkedStatusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("IIUM ACCOUNT")
                .font(Theme.font(.caption).weight(.semibold))
                .foregroundColor(Theme.muted)

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.mode == .autoLogin ? "Linked · Auto sign-in" : "Linked · One-time sync")
                        .font(Theme.font(.headline))
                        .foregroundColor(Theme.txt)
                    if !store.linkedMatric.isEmpty {
                        Text("Matric no. \(store.linkedMatric)")
                            .font(Theme.font(.caption))
                            .foregroundColor(Theme.accent)
                    }
                    if let d = store.lastSync {
                        Text("Last updated \(d.formatted(date: .abbreviated, time: .shortened))")
                            .font(Theme.font(.caption2))
                            .foregroundColor(Theme.muted)
                    }
                }
                Spacer()
                Text("Connected")
                    .font(Theme.font(.caption2).weight(.semibold))
                    .foregroundColor(Theme.accent)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Theme.accent.opacity(0.16))
                    .clipShape(Capsule())
            }

            Button("Use a different matric no. or password") {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                    editingCredentials = true
                    useCustomCreds = true
                    chosenMode = store.mode == .oneTime ? .oneTime : .autoLogin
                    matric = store.linkedMatric
                }
            }
            .font(Theme.font(.caption).weight(.semibold))
            .foregroundColor(Theme.accent)
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                if store.mode == .autoLogin {
                    Button {
                        Task { await refreshAllNow() }
                    } label: {
                        HStack(spacing: 6) {
                            if busy { ProgressView().tint(Theme.accent) }
                            else { Image(systemName: "arrow.clockwise") }
                            Text("Sync now")
                        }
                        .font(Theme.font(.caption).weight(.semibold))
                        .foregroundColor(Theme.accent)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.surface2)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Theme.line))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                } else {
                    Button {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                            editingCredentials = true
                            chosenMode = .oneTime
                            useCustomCreds = true
                            matric = store.linkedMatric
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise")
                            Text("Sign in & refresh")
                        }
                        .font(Theme.font(.caption).weight(.semibold))
                        .foregroundColor(Theme.accent)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.surface2)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Theme.line))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }

                Button(role: .destructive) {
                    confirmUnlink = true
                } label: {
                    Text("Unlink")
                        .font(Theme.font(.caption).weight(.semibold))
                        .foregroundColor(Color(hex: ThemeStore.shared.palette.red))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.surface2)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Theme.line))
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }

            if let statusText {
                Text(statusText)
                    .font(Theme.font(.caption))
                    .foregroundColor(statusError ? Color(hex: ThemeStore.shared.palette.red) : Theme.accent)
            }

            Text(store.mode == .autoLogin
                 ? "iMa'luum and iTa'leem share the same IIUM account. Saving your login locally here also fills Saved login for iTa'leem so you don't have to enter it twice."
                 : "One-time sync does not store your password on this iPhone. Sign in again whenever you want to refresh your iMa'luum data.")
                .font(Theme.font(.caption))
                .foregroundColor(Theme.muted)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).glowCard()
    }

    private func modeOption(mode: IMaluumMode, title: String, detail: String) -> some View {
        let selected = chosenMode == mode
        return Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) { chosenMode = mode }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundColor(selected ? Theme.accent : Theme.muted)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(Theme.font(.subheadline).weight(.semibold))
                        .foregroundColor(Theme.txt)
                    Text(detail)
                        .font(Theme.font(.caption))
                        .foregroundColor(Theme.muted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Theme.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected ? Theme.accent : Theme.line, lineWidth: selected ? 1.2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var actionButtonTitle: String {
        if usingSavedAuto {
            return store.isLinked ? "Switch to saved login & sync" : "Link with saved login"
        }
        if chosenMode == .oneTime {
            return store.isLinked ? "Sign in & refresh info" : "Sign in once & fetch info"
        }
        return store.isLinked ? "Update saved login & sync" : "Save login & link account"
    }

    private var canSubmit: Bool {
        if usingSavedAuto { return true }
        return !matric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    private func performLink() async {
        busy = true
        statusText = nil
        statusError = false
        defer { busy = false }

        let user: String
        let pass: String
        if usingSavedAuto, let creds = savedCreds {
            user = creds.user
            pass = creds.pass
        } else {
            user = matric.trimmingCharacters(in: .whitespacesAndNewlines)
            pass = password
        }

        do {
            try await IMaluumClient.shared.login(user: user, pass: pass)
            if chosenMode == .autoLogin {
                // Share credentials with Saved login (Keychain) so iTa'leem & iMa'luum stay in sync
                SavedLoginStore.save(SavedCredentials(user: user, pass: pass))
                SavedLogin.shared.badCredentials = false
                SavedLogin.shared.enabled = true
                SavedLogin.shared.manualSignOut = false
            }
            store.setLinked(mode: chosenMode, matric: user)
            _ = await IMaluumClient.shared.syncAll(quiet: false)
            if chosenMode == .oneTime {
                IMaluumClient.shared.clearSession()
            }
            password = ""
            useCustomCreds = false
            editingCredentials = false
            statusError = false
            statusText = chosenMode == .autoLogin
                ? "Linked and synced! Your iMa'luum widgets are ready on Noticeboard."
                : "Synced and saved locally! Your password was not stored."
        } catch {
            statusError = true
            statusText = error.localizedDescription
        }
    }

    private func refreshAllNow() async {
        busy = true
        statusText = nil
        statusError = false
        defer { busy = false }
        let ok = await IMaluumClient.shared.syncAll(quiet: false)
        if ok {
            statusText = "iMa'luum data updated."
        } else {
            statusError = true
            statusText = store.bannerMessage ?? "Unable to sync right now."
        }
    }
}

// MARK: - 2. CAMs (Continuous Assessment Marks)

func imaluumLoadedSubtitle(_ date: Date?) -> String? {
    guard let date else { return nil }
    return "Loaded \(date.formatted(date: .abbreviated, time: .shortened))"
}

struct IMaluumCAMView: View {
    @ObservedObject private var store = IMaluumStore.shared
    @State private var loading = false
    @State private var banner: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                IMaluumStatusBanner(message: banner)

                if let snap = store.cams {
                    if snap.courses.isEmpty {
                        emptyCard(icon: "chart.bar.doc.horizontal", title: "No CAM records",
                                  detail: "Continuous assessment marks will appear here once lecturers publish them on iMa'luum.")
                    } else {
                        ForEach(snap.courses) { course in
                            IMaluumCAMCourseCard(course: course)
                        }
                    }
                } else if loading {
                    loadingView("Loading CAMs…")
                } else {
                    emptyCard(icon: "chart.bar.doc.horizontal", title: "No CAM data yet",
                              detail: store.isLinked ? "Pull down to refresh from iMa'luum." : "Link your iMa'luum account in Others to view CAMs.")
                }
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader("CAMs", subtitle: imaluumLoadedSubtitle(store.cams?.savedAt))
        .notebookBack()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { Task { await refresh(force: true) } } label: {
                    if loading { ProgressView().tint(Theme.accent) }
                    else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(loading || store.mode != .autoLogin)
            }
        }
        .refreshable { await refresh(force: true) }
        .task {
            if let d = store.cams?.savedAt, Date().timeIntervalSince(d) < 45 { return }
            await refresh(force: false)
        }
    }

    private func refresh(force: Bool) async {
        guard store.mode == .autoLogin else {
            if store.mode == .oneTime, let d = store.cams?.savedAt {
                banner = "One-time sync · saved \(d.formatted(date: .abbreviated, time: .shortened))"
            }
            return
        }
        loading = true
        defer { loading = false }
        do {
            _ = try await IMaluumClient.shared.fetchCAMs()
            banner = nil
        } catch {
            IMaluumClient.shared.updateFailureBanner(error)
            banner = store.bannerMessage
        }
    }
}

private struct IMaluumCAMCourseCard: View {
    let course: IMaluumCAMCourse
    @State private var expanded = true
    @State private var ringAppear = false

    private var parsedCarry: (earned: Double, total: Double)? {
        let cleaned = course.carryMark
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        if cleaned.contains("/") {
            let parts = cleaned.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count == 2,
                  let earned = Double(parts[0]),
                  let total = Double(parts[1]),
                  total > 0 else { return nil }
            return (earned, total)
        }

        if let earned = Double(cleaned) {
            let summedMax = course.items.reduce(0.0) { acc, item in
                let raw = item.markingScore
                    .replacingOccurrences(of: "%", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return acc + (Double(raw) ?? 0)
            }
            if summedMax > 0 {
                return (earned, summedMax)
            }
        }
        return nil
    }

    private func formatScore(_ value: Double) -> String {
        let formatted = String(format: "%.2f", value)
        var s = formatted
        while s.contains(".") && (s.hasSuffix("0") || s.hasSuffix(".")) {
            s.removeLast()
        }
        return s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerContent
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !course.items.isEmpty else { return }
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                        expanded.toggle()
                    }
                }

            if expanded && !course.items.isEmpty {
                Rectangle().fill(Theme.softLine).frame(height: 1)
                VStack(spacing: 0) {
                    ForEach(Array(course.items.enumerated()), id: \.element.id) { idx, item in
                        HStack(alignment: .center, spacing: 10) {
                            Text(item.name)
                                .font(Theme.font(.footnote))
                                .foregroundColor(Theme.txt)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            scoreText(for: item)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .overlay(
                            Rectangle()
                                .fill(Theme.softLine)
                                .frame(height: idx < course.items.count - 1 ? 1 : 0),
                            alignment: .bottom
                        )
                    }
                }
            }
        }
        .glowCard(radius: 20)
    }

    private var headerContent: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0) {
                    Text(course.code)
                        .font(Theme.font(.caption).weight(.bold))
                        .foregroundColor(Theme.accent)
                    if !course.section.isEmpty {
                        Text(" · Sec \(course.section)")
                            .font(Theme.font(.caption))
                            .foregroundColor(Theme.muted)
                    }
                    if !course.creditHour.isEmpty {
                        Text(" · \(course.creditHour) chr")
                            .font(Theme.font(.caption))
                            .foregroundColor(Theme.muted)
                    }
                }

                Text(TimetableText.normalCase(course.name))
                    .font(Theme.font(.subheadline).weight(.semibold))
                    .foregroundColor(Theme.txt)
                    .multilineTextAlignment(.leading)

                if let carry = parsedCarry, carry.total < 100 {
                    targetALine(earned: carry.earned, total: carry.total)
                }
            }

            Spacer(minLength: 8)

            if let carry = parsedCarry, carry.total > 0 {
                let ratio = min(max(carry.earned / carry.total, 0), 1)
                ZStack {
                    Circle()
                        .stroke(Theme.line, lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: ringAppear ? ratio : 0)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 6, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                        .shadow(color: Theme.accent.opacity(0.32), radius: 9)
                        .animation(.spring(response: 0.65, dampingFraction: 0.86), value: ringAppear)
                        .animation(.spring(response: 0.55, dampingFraction: 0.86), value: ratio)
                        .onAppear { ringAppear = true }
                    VStack(spacing: 1) {
                        Text(formatScore(carry.earned))
                            .font(Theme.font(.headline).weight(.bold))
                            .foregroundColor(Theme.accent)
                        Text("/ \(formatScore(carry.total))")
                            .font(Theme.font(.caption2))
                            .foregroundColor(Theme.muted)
                    }
                }
                .frame(width: 80, height: 80)
            } else if !course.carryMark.isEmpty {
                Text(course.carryMark)
                    .font(Theme.font(.headline).weight(.bold))
                    .foregroundColor(Theme.accent)
            }
        }
    }

    @ViewBuilder
    private func targetALine(earned: Double, total: Double) -> some View {
        let finalWeight = 100.0 - total
        let needed = 80.0 - earned
        if needed <= 0 {
            Text("Already secured an A")
                .font(Theme.font(.caption2))
                .foregroundColor(Theme.accent)
        } else if needed > finalWeight {
            Text("Max possible: \(formatScore(earned + finalWeight))%")
                .font(Theme.font(.caption2))
                .foregroundColor(Theme.muted)
        } else {
            (Text("Need ").foregroundColor(Theme.muted)
             + Text("\(formatScore(needed)) / \(formatScore(finalWeight))").fontWeight(.bold).foregroundColor(Theme.accent)
             + Text(" for an A").foregroundColor(Theme.muted))
                .font(Theme.font(.caption2))
        }
    }

    private func scoreText(for item: IMaluumCAMItem) -> some View {
        let actual = item.actualScore.isEmpty ? "-" : item.actualScore
        if !item.markingScore.isEmpty && !actual.contains("/") {
            return (Text(actual).fontWeight(.semibold).foregroundColor(Theme.txt)
                    + Text(" / \(item.markingScore)").foregroundColor(Theme.muted))
                .font(Theme.font(.footnote))
        }
        return Text(actual)
            .font(Theme.font(.footnote).weight(.semibold))
            .foregroundColor(Theme.txt)
    }
}

// MARK: - 3. Final Exam

private struct VerticalDashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return p
    }
}

private struct ParsedExamEntry: Identifiable {
    let exam: IMaluumExamItem
    let date: Date?
    let formattedDate: String
    var id: String { exam.id }
}

struct IMaluumFinalExamView: View {
    @ObservedObject private var store = IMaluumStore.shared
    @State private var loading = false
    @State private var banner: String?

    private static let parseFormats = [
        "dd/MM/yyyy", "d/M/yyyy", "dd-MM-yyyy", "yyyy-MM-dd", "dd MMM yyyy"
    ]

    private static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let cal = Calendar.current
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in parseFormats {
            df.dateFormat = fmt
            if let d = df.date(from: trimmed) {
                return cal.startOfDay(for: d)
            }
        }
        return nil
    }

    private static func formatDisplayDate(_ date: Date?, fallback: String) -> String {
        guard let date else { return fallback }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEE, d MMM yyyy"
        return df.string(from: date)
    }

    private static func timeSortRank(_ raw: String) -> Int {
        let up = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if up == "AM" { return 0 }
        if up == "PM" { return 1 }
        return 2
    }

    private func sortedEntries(from exams: [IMaluumExamItem]) -> [ParsedExamEntry] {
        let mapped = exams.enumerated().map { idx, e -> (Int, ParsedExamEntry) in
            let d = Self.parseDate(e.date)
            let formatted = Self.formatDisplayDate(d, fallback: e.date)
            return (idx, ParsedExamEntry(exam: e, date: d, formattedDate: formatted))
        }
        return mapped.sorted { lhs, rhs in
            switch (lhs.1.date, rhs.1.date) {
            case let (ld?, rd?):
                if ld != rd { return ld < rd }
                let lr = Self.timeSortRank(lhs.1.exam.time)
                let rr = Self.timeSortRank(rhs.1.exam.time)
                if lr != rr { return lr < rr }
                return lhs.0 < rhs.0
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.0 < rhs.0
            }
        }.map { $0.1 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                IMaluumStatusBanner(message: banner)

                if let snap = store.exams {
                    if snap.exams.isEmpty {
                        emptyCard(icon: "doc.text.magnifyingglass", title: "No final exam schedule",
                                  detail: "Your final exam timetable will appear here once released on iMa'luum.")
                    } else {
                        let entries = sortedEntries(from: snap.exams)
                        countdownHero(entries: entries)
                        if let strip = calendarDays(for: entries), !strip.days.isEmpty {
                            calendarGrid(days: strip.days, examDays: strip.examDays)
                        }
                        timelineList(entries: entries)
                    }
                } else if loading {
                    loadingView("Loading final exams…")
                } else {
                    emptyCard(icon: "doc.text.magnifyingglass", title: "No exam data yet",
                              detail: store.isLinked ? "Pull down to refresh from iMa'luum." : "Link your iMa'luum account in Others to view your final exam schedule.")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader("Final Exam", subtitle: imaluumLoadedSubtitle(store.exams?.savedAt))
        .notebookBack()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { Task { await refresh() } } label: {
                    if loading { ProgressView().tint(Theme.accent) }
                    else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(loading || store.mode != .autoLogin)
            }
        }
        .refreshable { await refresh() }
        .task {
            if let d = store.exams?.savedAt, Date().timeIntervalSince(d) < 45 { return }
            await refresh()
        }
    }

    @ViewBuilder
    private func countdownHero(entries: [ParsedExamEntry]) -> some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let upcomingIdx = entries.firstIndex { entry in
            guard let d = entry.date else { return false }
            return d >= today
        }
        let hasAnyParsedDate = entries.contains { $0.date != nil }

        HStack(alignment: .center, spacing: 16) {
            if let idx = upcomingIdx, let nextDate = entries[idx].date {
                let days = cal.dateComponents([.day], from: today, to: nextDate).day ?? 0
                let headline: String = {
                    if days == 0 { return "exam today" }
                    let word = days == 1 ? "day" : "days"
                    return idx == 0 ? "\(word) to your first exam" : "\(word) to your next exam"
                }()

                Text("\(days)")
                    .font(Theme.font(.largeTitle).weight(.bold))
                    .foregroundColor(Theme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                VStack(alignment: .leading, spacing: 2) {
                    Text(headline)
                        .font(Theme.font(.subheadline).weight(.semibold))
                        .foregroundColor(Theme.txt)
                    Text("\(entries.count) paper\(entries.count == 1 ? "" : "s")")
                        .font(Theme.font(.caption))
                        .foregroundColor(Theme.muted)
                }
            } else {
                Text("\(entries.count)")
                    .font(Theme.font(.largeTitle).weight(.bold))
                    .foregroundColor(Theme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                VStack(alignment: .leading, spacing: 2) {
                    Text(hasAnyParsedDate ? "all exams completed" : "paper\(entries.count == 1 ? "" : "s") scheduled")
                        .font(Theme.font(.subheadline).weight(.semibold))
                        .foregroundColor(Theme.txt)
                    if hasAnyParsedDate {
                        Text("\(entries.count) paper\(entries.count == 1 ? "" : "s")")
                            .font(Theme.font(.caption))
                            .foregroundColor(Theme.muted)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
    }

    private func calendarDays(for entries: [ParsedExamEntry]) -> (days: [Date], examDays: Set<Date>)? {
        let cal = Calendar.current
        let parsedDates = entries.compactMap(\.date)
        guard let first = parsedDates.min(), let last = parsedDates.max() else { return nil }
        let examDays = Set(parsedDates)
        let cap = cal.date(byAdding: .day, value: 31, to: first) ?? last
        let end = min(last, cap)
        var days: [Date] = []
        var cursor = first
        while cursor <= end && days.count < 32 {
            days.append(cursor)
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return (days, examDays)
    }

    private func calendarGrid(days: [Date], examDays: Set<Date>) -> some View {
        let cal = Calendar.current
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 8)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(days, id: \.self) { d in
                let isExam = examDays.contains(d)
                let num = cal.component(.day, from: d)
                if isExam {
                    Text("\(num)")
                        .font(Theme.font(.footnote).weight(.bold))
                        .foregroundColor(Theme.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background(Theme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else {
                    Text("\(num)")
                        .font(Theme.font(.footnote).weight(.bold))
                        .foregroundColor(Theme.muted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .glowCard(radius: 9)
                }
            }
        }
    }

    private func timelineList(entries: [ParsedExamEntry]) -> some View {
        let cal = Calendar.current
        return VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                let prevDate = idx > 0 ? entries[idx - 1].date : nil
                let connector = connectorSpec(idx: idx, prevDate: prevDate, currentDate: entry.date, cal: cal)

                HStack(spacing: 14) {
                    VerticalDashedLine()
                        .stroke(Theme.accent.opacity(0.45), style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
                        .frame(width: 2)
                    if !connector.label.isEmpty {
                        Text(connector.label)
                            .font(Theme.font(.caption))
                            .foregroundColor(Theme.muted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 24)
                .frame(height: connector.height)

                examTicketCard(entry)
            }
        }
    }

    private func connectorSpec(idx: Int, prevDate: Date?, currentDate: Date?, cal: Calendar) -> (height: CGFloat, label: String) {
        if idx == 0 { return (24, "") }
        guard let prev = prevDate, let curr = currentDate,
              let diff = cal.dateComponents([.day], from: prev, to: curr).day else {
            return (22, "")
        }
        if diff <= 0 { return (20, "Same day") }
        if diff == 1 { return (26, "Next day") }
        if diff == 2 { return (30, "2 days later") }
        if diff == 3 { return (36, "3 days later") }
        if diff == 7 { return (54, "After a week") }
        return (min(64, CGFloat(20 + diff * 6)), "\(diff) days later")
    }

    @ViewBuilder
    private func examTimeView(_ raw: String) -> some View {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let up = trimmed.uppercased()
        if trimmed.isEmpty {
            EmptyView()
        } else if up == "AM" {
            HStack(spacing: 5) {
                Image(systemName: "sun.max")
                Text("9:00 AM")
            }
            .font(Theme.font(.footnote))
            .foregroundColor(Theme.txt)
        } else if up == "PM" {
            HStack(spacing: 5) {
                Image(systemName: "circle.lefthalf.filled")
                Text("2:30 PM")
            }
            .font(Theme.font(.footnote))
            .foregroundColor(Theme.txt)
        } else if trimmed.rangeOfCharacter(from: .decimalDigits) != nil {
            Text(trimmed)
                .font(Theme.font(.footnote))
                .foregroundColor(Theme.txt)
        } else {
            Text("Time unclear (“\(trimmed)”), please check")
                .font(Theme.font(.footnote))
                .foregroundColor(Theme.txt)
        }
    }

    private func examTicketCard(_ entry: ParsedExamEntry) -> some View {
        let e = entry.exam
        let codeAndSec = e.section.isEmpty ? e.code : "\(e.code), Sec \(e.section)"
        let meta = [e.venue.trimmingCharacters(in: .whitespacesAndNewlines), codeAndSec.trimmingCharacters(in: .whitespacesAndNewlines)]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.formattedDate)
                    .font(Theme.font(.caption).weight(.bold))
                    .foregroundColor(Theme.accent)

                Text(TimetableText.normalCase(e.name))
                    .font(Theme.font(.subheadline).weight(.semibold))
                    .foregroundColor(Theme.txt)
                    .fixedSize(horizontal: false, vertical: true)

                examTimeView(e.time)

                if !meta.isEmpty {
                    Text(meta)
                        .font(Theme.font(.caption))
                        .foregroundColor(Theme.muted)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)

            if !e.seat.isEmpty && e.seat != "-" {
                VStack(spacing: 0) {
                    Text("Seat")
                        .font(Theme.font(.caption2))
                    Text(e.seat)
                        .font(Theme.font(.title2).weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                }
                .foregroundColor(Theme.onAccent)
                .frame(width: 72)
                .frame(maxHeight: .infinity)
                .background(Theme.accent)
                .overlay(alignment: .leading) {
                    VerticalDashedLine()
                        .stroke(Theme.bg, style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
                        .frame(width: 2)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .glowCard(radius: 14)
    }

    private func refresh() async {
        guard store.mode == .autoLogin else {
            if store.mode == .oneTime, let d = store.exams?.savedAt {
                banner = "One-time sync · saved \(d.formatted(date: .abbreviated, time: .shortened))"
            }
            return
        }
        loading = true
        defer { loading = false }
        do {
            _ = try await IMaluumClient.shared.fetchFinalExam()
            banner = nil
        } catch {
            IMaluumClient.shared.updateFailureBanner(error)
            banner = store.bannerMessage
        }
    }
}

// MARK: - 4. Result

struct IMaluumResultView: View {
    @ObservedObject private var store = IMaluumStore.shared
    @State private var selectedTerm: IMaluumTerm?
    @State private var snapshot: IMaluumResultSnapshot?
    @State private var loading = false
    @State private var banner: String?
    @State private var ringAppear = false

    private static let letterGrades: Set<String> = [
        "A", "A-", "A+", "B+", "B", "B-", "C+", "C", "C-", "D+", "D", "D-", "E", "F"
    ]

    private var activeSnapshot: IMaluumResultSnapshot? { snapshot ?? store.defaultResult }
    private var terms: [IMaluumTerm] { activeSnapshot?.allSem ?? store.defaultResult?.allSem ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                IMaluumStatusBanner(message: banner)

                if let snap = activeSnapshot {
                    // Block warnings if any
                    ForEach(snap.blockMessages, id: \.self) { msg in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(Color(hex: ThemeStore.shared.palette.red))
                            Text(msg)
                                .font(Theme.font(.footnote).weight(.medium))
                                .foregroundColor(Color(hex: ThemeStore.shared.palette.red))
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glowCard(radius: 14)
                    }

                    // GPA & CGPA ring summary card
                    if let sum = snap.summary {
                        summaryCard(sum)
                    }

                    // Subjects split into graded and non-graded
                    if snap.subjects.isEmpty {
                        emptyCard(icon: "graduationcap", title: "No results available",
                                  detail: "No course evaluations processed for \(snap.current.label).")
                    } else {
                        let graded = snap.subjects.filter { isLetterGrade($0.grade) }
                        let other = snap.subjects.filter { !isLetterGrade($0.grade) }

                        if !graded.isEmpty {
                            gradedListCard(graded)
                        }

                        if !other.isEmpty {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                ForEach(other) { s in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(TimetableText.normalCase(s.title))
                                            .font(Theme.font(.footnote).weight(.semibold))
                                            .foregroundColor(Theme.txt)
                                            .lineLimit(2)
                                        Text(nonGradedLabel(for: s))
                                            .font(Theme.font(.caption))
                                            .foregroundColor(Theme.muted)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .glowCard(radius: 14)
                                }
                            }
                        }
                    }
                } else if loading {
                    loadingView("Loading results…")
                } else {
                    emptyCard(icon: "graduationcap", title: "No result data yet",
                              detail: store.isLinked ? "Pull down to refresh from iMa'luum." : "Link your iMa'luum account in Others to view your exam results.")
                }
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader("Result", subtitle: imaluumLoadedSubtitle(activeSnapshot?.savedAt))
        .notebookBack()
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if !terms.isEmpty {
                    semesterMenu(current: activeSnapshot?.current)
                }
                Button { Task { await load(term: selectedTerm) } } label: {
                    if loading { ProgressView().tint(Theme.accent) }
                    else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(loading || store.mode != .autoLogin)
            }
        }
        .refreshable { await load(term: selectedTerm) }
        .task {
            snapshot = store.defaultResult
            if let d = store.defaultResult?.savedAt, Date().timeIntervalSince(d) < 45 { return }
            await load(term: nil)
        }
    }

    private func isLetterGrade(_ raw: String) -> Bool {
        Self.letterGrades.contains(raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    private func formatCredits(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasSuffix(".00") { return String(trimmed.dropLast(3)) }
        if trimmed.hasSuffix(".0") { return String(trimmed.dropLast(2)) }
        return trimmed
    }

    private func isZeroCredits(_ raw: String) -> Bool {
        let c = formatCredits(raw)
        return c.isEmpty || c == "0"
    }

    private func displayStatus(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == trimmed.uppercased() && trimmed.count > 1 {
            return trimmed.capitalized
        }
        return trimmed
    }

    private func nonGradedLabel(for s: IMaluumResultSubject) -> String {
        let up = s.grade.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch up {
        case "PA": return "Passed (PA)"
        case "W":  return "Withdrawn (W)"
        case "AU": return "Audit (AU)"
        case "EX": return "Exempted (EX)"
        case "IP": return "In Progress (IP)"
        case "I":  return "Incomplete (I)"
        case "S":  return "Satisfactory (S)"
        case "U":  return "Unsatisfactory (U)"
        case "TR": return "Transferred (TR)"
        default:   return s.grade.isEmpty ? s.code : s.grade
        }
    }

    private func gradeBadgeColors(_ raw: String) -> (bg: Color, fg: Color) {
        let up = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch up {
        case "A", "A+", "A-":
            return (Theme.accent, Theme.onAccent)
        case "B+", "B":
            return (Theme.accent.opacity(0.18), Theme.accent)
        case "B-", "C+", "C":
            return (Theme.surface2, Theme.txt.opacity(0.85))
        default:
            let red = Color(hex: ThemeStore.shared.palette.red)
            return (red.opacity(0.18), red)
        }
    }

    private func semesterMenu(current: IMaluumTerm?) -> some View {
        Menu {
            ForEach(terms) { t in
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        selectedTerm = t
                        if let cached = store.loadResult(for: t) { snapshot = cached }
                    }
                    Task { await load(term: t) }
                } label: {
                    if t == current {
                        Label(t.label, systemImage: "checkmark")
                    } else {
                        Text(t.label)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(current?.label ?? "Semester")
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .font(Theme.font(.caption).weight(.semibold))
            .foregroundColor(Theme.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.surface2)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Theme.line))
        }
    }

    private func summaryCard(_ s: IMaluumResultSummary) -> some View {
        let gpaRatio = min(max((Double(s.gpa) ?? 0) / 4.0, 0), 1)
        let semCredits = formatCredits(s.totalHours)
        let totalCredits = formatCredits(s.cumulativeHours)

        return HStack(alignment: .center, spacing: 18) {
            ZStack {
                Circle()
                    .stroke(Theme.line, lineWidth: 8)
                Circle()
                    .trim(from: 0, to: ringAppear ? gpaRatio : 0)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 8, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.65, dampingFraction: 0.86), value: ringAppear)
                    .animation(.spring(response: 0.55, dampingFraction: 0.86), value: gpaRatio)
                    .onAppear { ringAppear = true }
                VStack(spacing: 2) {
                    Text(s.gpa.isEmpty ? "-" : s.gpa)
                        .font(Theme.font(.title).weight(.bold))
                        .foregroundColor(Theme.txt)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    Text("GPA out of 4")
                        .font(Theme.font(.caption2))
                        .foregroundColor(Theme.muted)
                }
            }
            .frame(width: 118, height: 118)

            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("CGPA")
                        .font(Theme.font(.caption2))
                        .foregroundColor(Theme.muted)
                    Text(s.cgpa.isEmpty ? "-" : s.cgpa)
                        .font(Theme.font(.title2).weight(.bold))
                        .foregroundColor(Theme.accent)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                }

                if !semCredits.isEmpty || !totalCredits.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        if !semCredits.isEmpty {
                            Text("\(semCredits) credits this semester")
                        }
                        if !totalCredits.isEmpty {
                            Text("\(totalCredits) credits in total")
                        }
                    }
                    .font(Theme.font(.caption))
                    .foregroundColor(Theme.muted)
                }

                if !s.status.isEmpty {
                    Text(displayStatus(s.status))
                        .font(Theme.font(.caption).weight(.bold))
                        .foregroundColor(Theme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 3)
                        .overlay(Capsule().stroke(Theme.accent, lineWidth: 1))
                }

                if !s.remark.isEmpty && s.remark != "-" {
                    Text(s.remark)
                        .font(Theme.font(.caption2))
                        .foregroundColor(Theme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .glowCard(radius: 14)
    }

    private func gradedListCard(_ graded: [IMaluumResultSubject]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(graded.enumerated()), id: \.element.id) { idx, s in
                let colors = gradeBadgeColors(s.grade)
                let cr = formatCredits(s.chr)
                let subtitle = isZeroCredits(s.chr) ? s.code : "\(s.code), \(cr) credit\(cr == "1" ? "" : "s")"

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(TimetableText.normalCase(s.title))
                            .font(Theme.font(.subheadline).weight(.semibold))
                            .foregroundColor(Theme.txt)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(Theme.font(.caption))
                            .foregroundColor(Theme.muted)
                    }
                    Spacer(minLength: 8)
                    Text(s.grade)
                        .font(Theme.font(.subheadline).weight(.bold))
                        .frame(width: 40, height: 30)
                        .background(colors.bg)
                        .foregroundColor(colors.fg)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .padding(.vertical, 8)
                .frame(minHeight: 52)
                .overlay(alignment: .top) {
                    if idx > 0 {
                        Rectangle().fill(Theme.softLine).frame(height: 1)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .glowCard(radius: 14)
    }

    private func load(term: IMaluumTerm?) async {
        guard store.mode == .autoLogin else {
            if let cached = store.loadResult(for: term) {
                snapshot = cached
                banner = "One-time sync · saved \(cached.savedAt.formatted(date: .abbreviated, time: .shortened))"
            } else if term != nil {
                banner = "One-time sync only saved your default semester. Switch to Save login locally to browse other semesters."
            }
            return
        }
        loading = true
        defer { loading = false }
        do {
            let fresh = try await IMaluumClient.shared.fetchResult(term: term)
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                snapshot = fresh
            }
            banner = nil
        } catch {
            IMaluumClient.shared.updateFailureBanner(error)
            banner = store.bannerMessage
        }
    }
}

// MARK: - 5. MyMahallah

struct IMaluumMahallahView: View {
    @ObservedObject private var store = IMaluumStore.shared
    @State private var loading = false
    @State private var banner: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                IMaluumStatusBanner(message: banner)

                if let snap = store.mahallah {
                    if snap.records.isEmpty {
                        emptyCard(icon: "building.2", title: "No mahallah records",
                                  detail: "No mahallah placement records were found on iMa'luum.")
                    } else {
                        VStack(spacing: 24) {
                            ForEach(snap.records) { rec in
                                mahallahCard(rec)
                            }
                        }
                    }
                } else if loading {
                    loadingView("Loading MyMahallah…")
                } else {
                    emptyCard(icon: "building.2", title: "No mahallah data yet",
                              detail: store.isLinked ? "Pull down to refresh from iMa'luum." : "Link your iMa'luum account in Others to view your mahallah info.")
                }
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader("MyMahallah", subtitle: imaluumLoadedSubtitle(store.mahallah?.savedAt))
        .notebookBack()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { Task { await refresh() } } label: {
                    if loading { ProgressView().tint(Theme.accent) }
                    else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(loading || store.mode != .autoLogin)
            }
        }
        .refreshable { await refresh() }
        .task {
            if let d = store.mahallah?.savedAt, Date().timeIntervalSince(d) < 45 { return }
            await refresh()
        }
    }

    private func formattedMahallahName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "-" }
        let name = TimetableText.normalCase(trimmed)
        if name.lowercased().hasPrefix("mahallah") {
            return name
        }
        return "Mahallah \(name)"
    }

    private func formattedMahallahDate(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.split(separator: "-", omittingEmptySubsequences: false).map { part in
            let s = String(part)
            if !s.isEmpty && s.allSatisfy({ $0.isLetter }) {
                return s.capitalized
            }
            return s
        }.joined(separator: "-")
    }

    private func mahallahCard(_ r: IMaluumMahallahRecord) -> some View {
        let hasCheckin = !r.checkinDate.isEmpty && r.checkinDate != "-"
        let hasCheckout = !r.checkoutDate.isEmpty && r.checkoutDate != "-"
        let compartment = r.compartment.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        return VStack(spacing: 14) {
            VStack(spacing: 6) {
                Text(formattedMahallahName(r.mahallah))
                    .font(Theme.font(.title).weight(.bold))
                    .foregroundColor(Theme.txt)
                    .multilineTextAlignment(.center)
                if !r.semYear.isEmpty {
                    Text(r.semYear)
                        .font(Theme.font(.footnote).weight(.medium))
                        .foregroundColor(Theme.accent)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
            .padding(.bottom, 8)

            HStack(spacing: 12) {
                statTile(value: r.block, label: "Block")
                statTile(value: r.room, label: "Room")
                statTile(value: compartment, label: "Compartment")
            }

            if hasCheckin || hasCheckout {
                VStack(spacing: 0) {
                    if hasCheckin {
                        dateRow(label: "Check-in", value: formattedMahallahDate(r.checkinDate))
                    }
                    if hasCheckin && hasCheckout {
                        Rectangle().fill(Theme.softLine).frame(height: 1)
                    }
                    if hasCheckout {
                        dateRow(label: "Check-out", value: formattedMahallahDate(r.checkoutDate))
                    }
                }
                .glowCard(radius: 18)
            }
        }
    }

    private func statTile(value: String, label: String) -> some View {
        VStack(spacing: 4) {
            Text(value.isEmpty ? "-" : value)
                .font(Theme.font(.title2).weight(.bold))
                .foregroundColor(Theme.txt)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(Theme.font(.caption))
                .foregroundColor(Theme.muted)
                .lineLimit(1)
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .glowCard(radius: 18)
    }

    private func dateRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(Theme.font(.subheadline))
                .foregroundColor(Theme.muted)
            Spacer()
            Text(value)
                .font(Theme.font(.subheadline).weight(.bold))
                .foregroundColor(Theme.txt)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    private func refresh() async {
        guard store.mode == .autoLogin else {
            if store.mode == .oneTime, let d = store.mahallah?.savedAt {
                banner = "One-time sync · saved \(d.formatted(date: .abbreviated, time: .shortened))"
            }
            return
        }
        loading = true
        defer { loading = false }
        do {
            _ = try await IMaluumClient.shared.fetchMahallah()
            banner = nil
        } catch {
            IMaluumClient.shared.updateFailureBanner(error)
            banner = store.bannerMessage
        }
    }
}

// MARK: - 6. Finance (shows MyFinancial.pdf directly)

struct IMaluumFinanceView: View {
    @ObservedObject private var store = IMaluumStore.shared
    @State private var loading = false
    @State private var banner: String?
    @State private var reloadToken = UUID()

    var body: some View {
        VStack(spacing: 0) {
            if let banner, !banner.isEmpty {
                IMaluumStatusBanner(message: banner)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
            }

            if store.hasFinancePDF {
                PDFKitView(url: store.financePDFURL)
                    .id(reloadToken)
                    .ignoresSafeArea(edges: .bottom)
            } else if loading {
                Spacer()
                loadingView("Loading financial statement PDF…")
                Spacer()
            } else {
                ScrollView {
                    emptyCard(
                        icon: "banknote",
                        title: "No financial statement yet",
                        detail: store.isLinked ? "Tap the refresh button to load your Finance PDF from iMa'luum." : "Link your iMa'luum account in Others to view your financial statement."
                    )
                    .padding(16)
                }
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader("Finance", subtitle: imaluumLoadedSubtitle(store.financePDFUpdatedAt))
        .notebookBack()
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if store.hasFinancePDF {
                    ShareLink(item: store.financePDFURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                Button { Task { await refresh() } } label: {
                    if loading { ProgressView().tint(Theme.accent) }
                    else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(loading || store.mode != .autoLogin)
            }
        }
        .task {
            if store.hasFinancePDF, let d = store.financePDFUpdatedAt, Date().timeIntervalSince(d) < 45 { return }
            await refresh()
        }
    }

    private func refresh() async {
        guard store.mode == .autoLogin else {
            if store.mode == .oneTime, let d = store.financePDFUpdatedAt {
                banner = "One-time sync · saved \(d.formatted(date: .abbreviated, time: .shortened))"
            }
            return
        }
        loading = true
        defer { loading = false }
        do {
            _ = try await IMaluumClient.shared.fetchFinancePDF()
            reloadToken = UUID()
            banner = nil
        } catch {
            IMaluumClient.shared.updateFailureBanner(error)
            banner = store.bannerMessage
        }
    }
}

// MARK: - Shared UI Helpers

private func emptyCard(icon: String, title: String, detail: String) -> some View {
    VStack(spacing: 10) {
        Image(systemName: icon)
            .font(.system(size: 34))
            .foregroundColor(Theme.accent)
        Text(title)
            .font(Theme.font(.headline))
            .foregroundColor(Theme.txt)
        Text(detail)
            .font(Theme.font(.footnote))
            .foregroundColor(Theme.muted)
            .multilineTextAlignment(.center)
    }
    .padding(.vertical, 32)
    .padding(.horizontal, 16)
    .frame(maxWidth: .infinity)
    .glowCard(radius: 14)
}

private func loadingView(_ text: String) -> some View {
    VStack(spacing: 10) {
        ProgressView().tint(Theme.accent)
        Text(text).font(Theme.font(.footnote)).foregroundColor(Theme.muted)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 48)
}
