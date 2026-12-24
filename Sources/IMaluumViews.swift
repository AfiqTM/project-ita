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
                // Linked status card (if already linked)
                if store.isLinked {
                    linkedStatusCard
                }

                // Where to access widgets
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "rectangle.grid.1x2").foregroundColor(Theme.accent)
                        Text("WHERE TO FIND WIDGETS")
                            .font(Theme.font(.caption).weight(.semibold))
                            .foregroundColor(Theme.muted)
                    }
                    Text("Once linked, open **Noticeboard** (swipe right on the Courses tab) to access your iMa'luum widgets: Class Timetable, CAMs, Final Exam, Result, MyMahallah, and Finance. Class Timetable is also available under Academic Tools and as a Home Screen widget.")
                        .font(Theme.read(.footnote))
                        .foregroundColor(Theme.muted)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).glowCard()

                // Mode chooser
                VStack(alignment: .leading, spacing: 12) {
                    Text("SIGN-IN METHOD")
                        .font(Theme.font(.caption).weight(.semibold))
                        .foregroundColor(Theme.muted)

                    modeOption(
                        mode: .autoLogin,
                        icon: "key.fill",
                        title: "Save login locally",
                        detail: "Saves your IIUM matric no. and password in your iPhone's Keychain (shared with Saved login for iTa'leem). When you open any iMa'luum widget, it signs in automatically if needed and reuses your active session while the app stays open."
                    )

                    modeOption(
                        mode: .oneTime,
                        icon: "arrow.down.doc",
                        title: "One-time login",
                        detail: "Signs in once, downloads your current iMa'luum info (Timetable, CAMs, Final Exam, Result, MyMahallah, and Finance PDF), and saves it locally. Your password is not stored—sign in again whenever you want to refresh."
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
                            useCustomCreds = true
                            matric = creds.user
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
                                useCustomCreds = false
                                password = ""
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
                                Text(actionButtonTitle)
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

                if devOn && DevMode.allowed(app.site?.fullname) {
                    DevLogCard(channel: .imaluum)
                }
            }
            .padding(16)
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
                store.unlink()
                statusText = "iMa'luum account unlinked."
                statusError = false
            }
        } message: {
            Text("Saved iMa'luum timetable, CAMs, exam, result, mahallah, and finance data will be removed from this phone. Your iTa'leem Saved login is kept.")
        }
    }

    private var linkedStatusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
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
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).glowCard()
    }

    private func modeOption(mode: IMaluumMode, icon: String, title: String, detail: String) -> some View {
        let selected = chosenMode == mode
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { chosenMode = mode }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundColor(selected ? Theme.accent : Theme.muted)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.accent)
                        Text(title)
                            .font(Theme.font(.subheadline).weight(.semibold))
                            .foregroundColor(Theme.txt)
                    }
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
                            camCourseCard(course)
                        }
                    }
                    updatedFooter(snap.savedAt)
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
        .appHeader("CAMs")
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

    private func camCourseCard(_ c: IMaluumCAMCourse) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(c.code)
                            .font(Theme.font(.caption).weight(.bold))
                            .foregroundColor(Theme.accent)
                        if !c.section.isEmpty {
                            Text("· Sec \(c.section)")
                                .font(Theme.font(.caption))
                                .foregroundColor(Theme.muted)
                        }
                        if !c.creditHour.isEmpty {
                            Text("· \(c.creditHour) chr")
                                .font(Theme.font(.caption))
                                .foregroundColor(Theme.muted)
                        }
                    }
                    Text(TimetableText.normalCase(c.name))
                        .font(Theme.font(.subheadline).weight(.semibold))
                        .foregroundColor(Theme.txt)
                }
                Spacer(minLength: 8)
                if !c.carryMark.isEmpty {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(c.carryMark)
                            .font(Theme.font(.headline).weight(.bold))
                            .foregroundColor(Theme.accent)
                        Text("Carry mark")
                            .font(Theme.font(.caption2))
                            .foregroundColor(Theme.muted)
                    }
                }
            }
            .padding(14)

            if !c.items.isEmpty {
                Rectangle().fill(Theme.line).frame(height: 1)
                VStack(spacing: 0) {
                    ForEach(Array(c.items.enumerated()), id: \.element.id) { idx, item in
                        HStack(alignment: .center, spacing: 10) {
                            Text(item.name)
                                .font(Theme.font(.footnote))
                                .foregroundColor(Theme.txt)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(item.actualScore.isEmpty ? "-" : item.actualScore)
                                    .font(Theme.font(.footnote).weight(.semibold))
                                    .foregroundColor(Theme.txt)
                                if !item.markingScore.isEmpty {
                                    Text("Mark: \(item.markingScore)")
                                        .font(Theme.font(.caption2))
                                        .foregroundColor(Theme.muted)
                                }
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .overlay(Rectangle().fill(Theme.line).frame(height: idx < c.items.count - 1 ? 1 : 0), alignment: .bottom)
                    }
                }
            }
        }
        .glowCard(radius: 14)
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

// MARK: - 3. Final Exam

struct IMaluumFinalExamView: View {
    @ObservedObject private var store = IMaluumStore.shared
    @State private var loading = false
    @State private var banner: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                IMaluumStatusBanner(message: banner)

                if let snap = store.exams {
                    if snap.exams.isEmpty {
                        emptyCard(icon: "doc.text.magnifyingglass", title: "No final exam schedule",
                                  detail: "Your final exam timetable will appear here once released on iMa'luum.")
                    } else {
                        ForEach(snap.exams) { exam in
                            examCard(exam)
                        }
                    }
                    updatedFooter(snap.savedAt)
                } else if loading {
                    loadingView("Loading final exams…")
                } else {
                    emptyCard(icon: "doc.text.magnifyingglass", title: "No exam data yet",
                              detail: store.isLinked ? "Pull down to refresh from iMa'luum." : "Link your iMa'luum account in Others to view your final exam schedule.")
                }
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader("Final Exam")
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

    private func examCard(_ e: IMaluumExamItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(e.code)
                            .font(Theme.font(.caption).weight(.bold))
                            .foregroundColor(Theme.accent)
                        if !e.section.isEmpty {
                            Text("· Sec \(e.section)")
                                .font(Theme.font(.caption))
                                .foregroundColor(Theme.muted)
                        }
                    }
                    Text(TimetableText.normalCase(e.name))
                        .font(Theme.font(.subheadline).weight(.semibold))
                        .foregroundColor(Theme.txt)
                }
                Spacer(minLength: 8)
                if !e.seat.isEmpty && e.seat != "-" {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Seat \(e.seat)")
                            .font(Theme.font(.caption).weight(.bold))
                            .foregroundColor(Theme.onAccent)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Theme.accent)
                            .clipShape(Capsule())
                    }
                }
            }

            HStack(spacing: 14) {
                Label(e.date, systemImage: "calendar")
                    .font(Theme.font(.caption))
                    .foregroundColor(Theme.txt)
                if !e.time.isEmpty {
                    Label(e.time, systemImage: "clock")
                        .font(Theme.font(.caption))
                        .foregroundColor(Theme.accent)
                }
            }

            if !e.venue.isEmpty {
                Label(e.venue, systemImage: "mappin.and.ellipse")
                    .font(Theme.font(.caption))
                    .foregroundColor(Theme.muted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private var activeSnapshot: IMaluumResultSnapshot? { snapshot ?? store.defaultResult }
    private var terms: [IMaluumTerm] { activeSnapshot?.allSem ?? store.defaultResult?.allSem ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                IMaluumStatusBanner(message: banner)

                if let snap = activeSnapshot {
                    // Semester header
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(snap.current.label)
                                .font(Theme.font(.subheadline).weight(.semibold))
                                .foregroundColor(Theme.txt)
                            Text("\(snap.subjects.count) subject\(snap.subjects.count == 1 ? "" : "s")")
                                .font(Theme.font(.caption))
                                .foregroundColor(Theme.muted)
                        }
                        Spacer()
                        if !terms.isEmpty {
                            semesterMenu(current: snap.current)
                        }
                    }
                    .padding(.horizontal, 2)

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

                    // GPA & CGPA summary card
                    if let sum = snap.summary {
                        summaryCard(sum)
                    }

                    // Subjects list
                    if snap.subjects.isEmpty {
                        emptyCard(icon: "graduationcap", title: "No results available",
                                  detail: "No course evaluations processed for \(snap.current.label).")
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(snap.subjects.enumerated()), id: \.element.id) { idx, s in
                                HStack(alignment: .center, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.code)
                                            .font(Theme.font(.caption).weight(.bold))
                                            .foregroundColor(Theme.accent)
                                        Text(TimetableText.normalCase(s.title))
                                            .font(Theme.font(.subheadline).weight(.medium))
                                            .foregroundColor(Theme.txt)
                                        if !s.chr.isEmpty {
                                            Text("\(s.chr) credit hour\(s.chr == "1" ? "" : "s")")
                                                .font(Theme.font(.caption2))
                                                .foregroundColor(Theme.muted)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    Text(s.grade.isEmpty ? "-" : s.grade)
                                        .font(Theme.font(.headline).weight(.bold))
                                        .foregroundColor(Theme.accent)
                                        .frame(minWidth: 34, alignment: .trailing)
                                }
                                .padding(14)
                                .overlay(Rectangle().fill(Theme.line).frame(height: idx < snap.subjects.count - 1 ? 1 : 0), alignment: .bottom)
                            }
                        }
                        .glowCard(radius: 14)
                    }

                    updatedFooter(snap.savedAt)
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
        .appHeader("Result")
        .notebookBack()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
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

    private func semesterMenu(current: IMaluumTerm) -> some View {
        Menu {
            ForEach(terms) { t in
                Button {
                    selectedTerm = t
                    if let cached = store.loadResult(for: t) { snapshot = cached }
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
                Text("Semester")
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .font(Theme.font(.caption).weight(.semibold))
            .foregroundColor(Theme.accent)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Theme.surface2)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Theme.line))
        }
    }

    private func summaryCard(_ s: IMaluumResultSummary) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                statBox(title: "GPA", value: s.gpa.isEmpty ? "-" : s.gpa, sub: s.totalHours.isEmpty ? "" : "\(s.totalHours) chr")
                statBox(title: "CGPA", value: s.cgpa.isEmpty ? "-" : s.cgpa, sub: s.cumulativeHours.isEmpty ? "" : "\(s.cumulativeHours) chr")
            }
            if !s.status.isEmpty || (!s.remark.isEmpty && s.remark != "-") {
                Rectangle().fill(Theme.line).frame(height: 1)
                HStack {
                    if !s.status.isEmpty {
                        Text("Status: ")
                            .font(Theme.font(.caption)).foregroundColor(Theme.muted)
                        + Text(s.status)
                            .font(Theme.font(.caption).weight(.semibold)).foregroundColor(Theme.txt)
                    }
                    Spacer()
                    if !s.remark.isEmpty && s.remark != "-" {
                        Text(s.remark)
                            .font(Theme.font(.caption))
                            .foregroundColor(Theme.muted)
                    }
                }
            }
        }
        .padding(14)
        .glowCard(radius: 14)
    }

    private func statBox(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.font(.caption2).weight(.semibold))
                .foregroundColor(Theme.muted)
            Text(value)
                .font(Theme.font(.title2).weight(.bold))
                .foregroundColor(Theme.accent)
            if !sub.isEmpty {
                Text(sub)
                    .font(Theme.font(.caption2))
                    .foregroundColor(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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
            snapshot = fresh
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
                        ForEach(snap.records) { rec in
                            mahallahCard(rec)
                        }
                    }
                    updatedFooter(snap.savedAt)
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
        .appHeader("MyMahallah")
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

    private func mahallahCard(_ r: IMaluumMahallahRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.mahallah)
                        .font(Theme.font(.headline))
                        .foregroundColor(Theme.txt)
                    if !r.semYear.isEmpty {
                        Text(r.semYear)
                            .font(Theme.font(.caption))
                            .foregroundColor(Theme.accent)
                    }
                }
                Spacer()
                if !r.status.isEmpty {
                    Text(r.status)
                        .font(Theme.font(.caption2).weight(.semibold))
                        .foregroundColor(Theme.accent)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Theme.accent.opacity(0.16))
                        .clipShape(Capsule())
                }
            }

            Rectangle().fill(Theme.line).frame(height: 1)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                infoPair("Block", r.block)
                infoPair("Room", r.room)
                if !r.compartment.isEmpty && r.compartment != "-" { infoPair("Compartment", r.compartment) }
                if !r.checkinDate.isEmpty && r.checkinDate != "-" { infoPair("Check-in", r.checkinDate) }
                if !r.checkoutDate.isEmpty && r.checkoutDate != "-" { infoPair("Check-out", r.checkoutDate) }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glowCard(radius: 14)
    }

    private func infoPair(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).font(Theme.font(.caption2)).foregroundColor(Theme.muted)
            Text(v.isEmpty ? "-" : v).font(Theme.font(.footnote).weight(.semibold)).foregroundColor(Theme.txt)
        }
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
        .appHeader("Finance")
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

private func updatedFooter(_ date: Date) -> some View {
    Text("Saved \(date.formatted(date: .abbreviated, time: .shortened))")
        .font(Theme.font(.caption2))
        .foregroundColor(Theme.muted)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 4)
}
