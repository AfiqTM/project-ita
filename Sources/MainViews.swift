import SwiftUI
import UserNotifications

extension Notification.Name {
    /// The Courses tab was tapped again while its list is already showing
    static let coursesScrollToTop = Notification.Name("coursesScrollToTop")
    /// The Tasks home-screen widget was tapped
    static let openTasksTab = Notification.Name("openTasksTab")
}

private enum TasksRoute: Hashable {
    case assignment(Int)
    case activity(AlertActivityDestination)
}

struct RootView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var assignments = AssignmentsModel()
    @StateObject private var notifs = NotifBadgeModel()
    @StateObject private var browser = SiteBrowser()
    @ObservedObject private var chat = ChatStore.shared   // unread chats, for the app-icon badge

    // Kept here (not inside the tabs) so they survive when the tabs are rebuilt for a new theme:
    // the selected tab and, in Others, the screen that is open (Others > Themes)
    @ObservedObject private var themes = ThemeStore.shared
    @ObservedObject private var notifications = NotificationManager.shared
    @State private var tasksPath: [TasksRoute] = []
    @State private var coursesPath: [Bool] = []
    @State private var navigationReset = UUID()
    @State private var tab = 0
    @State private var othersPath: [OthersRoute] = []
    /// The tab selection; tapping the tab that is already open sends Courses back to its main list
    private var selection: Binding<Int> {
        Binding(get: { tab }, set: { new in
            if new == tab && new == 0 {
                // already on Courses: leave any open screen first; if the list itself is showing, scroll it to the top
                if !popToRootAnimated() { NotificationCenter.default.post(name: .coursesScrollToTop, object: nil) }
            }
            tab = new
        })
    }

    /// Tapping the open Courses tab again: slide back out of every screen to the main course list (the normal back animation)
    @discardableResult
    private func popToRootAnimated() -> Bool {
        func nav(in vc: UIViewController) -> UINavigationController? {
            if let n = vc as? UINavigationController { return n }
            for c in vc.children { if let n = nav(in: c) { return n } }
            return nil
        }
        func tabBar(in vc: UIViewController) -> UITabBarController? {
            if let t = vc as? UITabBarController { return t }
            for c in vc.children { if let t = tabBar(in: c) { return t } }
            if let p = vc.presentedViewController { return tabBar(in: p) }
            return nil
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let root = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController,
              let tabs = tabBar(in: root), let selected = tabs.selectedViewController,
              let n = nav(in: selected), n.viewControllers.count > 1 else { return false }
        n.popToRootViewController(animated: true)
        return true
    }

    private func openTask(_ route: TasksRoute) {
        tab = 1
        navigationReset = UUID()
        tasksPath = [route]
    }

    private func routeNotification(_ id: String) {
        ToolPresenter.shared.close()
        MessagesPresenter.shared.isOpen = false
        if id.hasPrefix("due.assign."), let assignment = Int(id.dropFirst("due.assign.".count)) {
            openTask(.assignment(assignment))
        } else if id.hasPrefix("due.activity."),
                  let activity = AlertActivityDestination(String(id.dropFirst("due.activity.".count))) {
            openTask(.activity(activity))
        } else if id.hasPrefix("due.todo.") {
            tab = 0
            ToolPresenter.shared.open(.todo)
        } else if id.hasPrefix("daily.class.") {
            tab = 0
            coursesPath = [true]
        } else if id.hasPrefix("msg.") {
            MessagesPresenter.shared.open()
        } else if id.hasPrefix("alert.") {
            navigationReset = UUID()
            tab = 2
        } else if id == "sync.sent" {
            othersPath = []
            tab = 4
        } else if id.hasPrefix("queue.") {
            tasksPath = []
            navigationReset = UUID()
            tab = 1
        }
    }

    @ViewBuilder private func assignmentDestination(_ id: Int) -> some View {
        if let item = assignments.items.first(where: { $0.id == id }) {
            AssignmentView(courseId: item.courseId, module: item.module)
        } else if assignments.loading {
            ProgressView().tint(Theme.accent)
        } else {
            Text(assignments.error ?? "This assignment is unavailable.")
                .foregroundColor(Theme.muted).padding()
        }
    }

    var body: some View {
        TabView(selection: selection) {
            NavigationStack(path: $coursesPath) {
                CoursesHome().navigationDestination(for: Bool.self) { _ in DailyInfoView() }
            }   // My courses, swipe right for Noticeboard (DailyInfoView.swift)
                .background(TabBadgeTint(color: Theme.uiAccent, text: Theme.uiOnAccent))   // accent badges (TabBadgeTint.swift)
                .tabItem { Label("Courses", systemImage: "books.vertical") }
                .tag(0)
            NavigationStack(path: $tasksPath) {
                AssignmentsTabView(model: assignments)
                    .navigationDestination(for: TasksRoute.self) { route in
                        switch route {
                        case .activity(let activity):
                            if let item = assignments.items.first(where: { $0.a.cmid == activity.cmid }) {
                                AssignmentView(courseId: item.courseId, module: item.module)
                            } else {
                                ModuleLoaderView(cmid: activity.cmid, url: activity.url, title: "Activity")
                            }
                        case .assignment(let id):
                            assignmentDestination(id)
                        }
                    }
            }
            .id(navigationReset)
                .tabItem { Label("Tasks", systemImage: "checklist") }
                .badge(assignments.badgeCount)
                .tag(1)
            NavigationStack {
                AlertsView(badge: notifs, active: tab == 2) { openTask(.activity($0)) }
            }
                .id(navigationReset)
                .tabItem { Label("Alerts", systemImage: "bell") }
                .badge(notifs.count)   // unread notifications
                .tag(2)
            NavigationStack { SiteBrowserView(browser: browser) }
                .tabItem {
                    // IIUM logo (WebsiteTab asset): a template image, so the tab bar tints it like the other icons
                    // (accent when selected, grey when not) and the theme's navbar colour shows through the cut-outs
                    Label { Text("Website") } icon: { Image("WebsiteTab").renderingMode(.template) }
                }
                .tag(3)
            NavigationStack(path: $othersPath) {
                ProfileView()
                    .navigationDestination(for: OthersRoute.self) { route in
                        switch route {
                        case .themes: ThemesView()
                        case .widgetSettings: WidgetSettingsView()
                        case .devTools: DevLogsView()
                        }
                    }
            }
            .tabItem { Label("Others", systemImage: "ellipsis.circle") }
            .tag(4)
        }
        // A new identity per theme: every screen is rebuilt, so all colours are read again
        .id(themes.theme.usesGoogleSans)
        .id(themes.theme)
        .safeAreaInset(edge: .top, spacing: 0) { OfflineBanner().id(themes.theme) }   // small "Offline" pill, only while saved data is shown
        .overlay { ToolsOverlay() }      // Noticeboard tool screens: full-screen, slide in / out to the right (ToolsOverlay.swift)
        .overlay { MessagesOverlay() }   // Messages: full-screen, above the tab bar (Messages.swift)
        // Load at launch so the badges are right before either tab is opened
        .task(id: app.site?.userid) {
            guard let uid = app.site?.userid else { return }
            await OfflineCache.paintFromCache { await assignments.load(uid: uid) }   // last download first, instantly
            await assignments.load(uid: uid)                                          // then the online version
        }
        .task { await NotificationManager.shared.requestPermission() }
        // Offline support: download the lists in the background so they open with no internet
        .task(id: app.site?.userid) {
            if let uid = app.site?.userid { await OfflinePrefetch.run(uid: uid) }
        }
        // The website answered again after saved data was shown: refresh
        .onReceive(NotificationCenter.default.publisher(for: .offlineBackOnline)) { _ in
            guard let uid = app.site?.userid else { return }
            Task { await assignments.load(uid: uid); await notifs.refresh(uid: uid) }
        }
        // Newer data was saved in the background (slow connection): show it at once
        .onFreshData {
            guard let uid = app.site?.userid else { return }
            await assignments.load(uid: uid)
            await notifs.refresh(uid: uid)
        }
        // Changes made with no internet are sent when the app opens, and when the connection returns
        .task { await OfflineQueue.shared.flush() }
        .onReceive(NotificationCenter.default.publisher(for: .offlineQueueSent)) { _ in
            guard let uid = app.site?.userid else { return }
            Task { await assignments.load(uid: uid) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AssignmentMark.changed)) { _ in
            guard let uid = app.site?.userid else { return }
            assignments.items = assignments.marked(assignments.items, uid: uid)
            NotificationManager.shared.scheduleAssignments(assignments.items)
        }
        .task(id: notifications.tappedIdentifier) {
            guard let identifier = notifications.tappedIdentifier else { return }
            notifications.tappedIdentifier = nil
            routeNotification(identifier)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTasksTab)) { _ in
            tab = 1
        }
        // Home-screen widget data (maximum possible attendance per subject)
        .task(id: app.site?.userid) {
            if let uid = app.site?.userid { await AttendanceSync.refresh(userid: uid) }
        }
        // Unread alerts: check now, then every 15 s while the app is open
        .task(id: app.site?.userid) {
            guard let uid = app.site?.userid else { return }
            while !Task.isCancelled {
                await notifs.refresh(uid: uid)
                await NotificationManager.shared.checkIncoming(uid: uid)
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        // App-icon badge on the home screen = unread alerts + unread chats
        .onChange(of: notifs.count + chat.unread) { n in
            UNUserNotificationCenter.current().setBadgeCount(n) { _ in }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background { NotificationManager.shared.scheduleRefresh() }
            guard phase == .active, let uid = app.site?.userid else { return }
            Task {
                await OfflineQueue.shared.flush()
                await notifs.refresh(uid: uid)
                await assignments.load(uid: uid)
                await AttendanceSync.refresh(userid: uid)
                await AutoAttendance.shared.refreshAndPush(userid: uid)
                await NotificationManager.shared.checkIncoming(uid: uid)
                await OfflinePrefetch.run(uid: uid)
            }
        }
    }
}

// MARK: - My courses

enum CourseFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case inprogress = "In progress"
    case future = "Future"
    case past = "Past"
    case favourites = "Starred"
    case hidden = "Removed from view"

    var id: String { rawValue }
    var classification: String {
        switch self {
        case .all: return "all"
        case .inprogress: return "inprogress"
        case .future: return "future"
        case .past: return "past"
        case .favourites: return "favourites"
        case .hidden: return "hidden"
        }
    }
}

struct CoursesView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var daily = DailyInfoStore.shared
    @State private var filter: CourseFilter = .all
    @State private var courses: [Course] = []
    @State private var favOverride: [Int: Bool] = [:]
    @State private var loading = false
    @State private var error: String?
    @State private var query = ""
    @State private var allCourses: [Course] = []     // every enrolled course, used for search suggestions
    @State private var openCourse: Course?
    @FocusState private var searchFocused: Bool

    var pageSwipe: CoursesPageSwipe? = nil

    // ---- search ----

    private var cleanQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    // 0 = every typed word starts a word in the course name, 1 = just contained somewhere, nil = no match
    private func rank(_ c: Course, _ q: String) -> Int? {
        let words = q.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return 0 }
        let hay = c.fullname + " " + (c.shortname ?? "")
        let hayWords = hay.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        var prefixAll = true
        for w in words {
            let f = w.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            if !hayWords.contains(where: { $0.hasPrefix(f) }) { prefixAll = false }
            if hay.range(of: w, options: [.caseInsensitive, .diacriticInsensitive]) == nil { return nil }
        }
        return prefixAll ? 0 : 1
    }

    // Suggestions come from all enrolled courses (plus whatever the current filter loaded)
    private var suggestions: [Course] {
        guard !cleanQuery.isEmpty else { return [] }
        var seen = Set<Int>()
        let pool = (allCourses + courses).filter { seen.insert($0.id).inserted }
        // split into steps: Xcode 27's type checker gave up on the one-line version
        var ranked: [(course: Course, rank: Int)] = []
        for c in pool {
            if let r = rank(c, cleanQuery) { ranked.append((c, r)) }
        }
        ranked.sort { (a: (course: Course, rank: Int), b: (course: Course, rank: Int)) -> Bool in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.course.fullname < b.course.fullname
        }
        return ranked.prefix(5).map { $0.course }
    }

    private var visibleCourses: [Course] {
        cleanQuery.isEmpty ? courses : courses.filter { rank($0, cleanQuery) != nil }
    }

    private func openFromSearch(_ c: Course) {
        searchFocused = false
        query = ""
        openCourse = c
    }

    private var firstTwoNames: String {
        (app.site?.fullname ?? "")
            .split(separator: " ").prefix(2)
            .map { w -> String in
                let s = String(w)
                return s == s.uppercased() ? s.prefix(1) + s.dropFirst().lowercased() : s
            }
            .joined(separator: " ")
    }

    var body: some View {
        ScrollViewReader { proxy in
            content
                // tapping the Courses tab again while the list is showing: back to the top
                .onReceive(NotificationCenter.default.publisher(for: .coursesScrollToTop)) { _ in
                    searchFocused = false
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo("coursesTop", anchor: .top) }
                }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // intro animation per theme (Themes.swift): gunshot, Pac-Man or decoding symbols
                HStack(spacing: 8) {
                    // new class changes in Noticeboard that you haven't looked at yet: a plain accent dot, no number
                    if daily.unseenCount > 0 {
                        Circle().fill(Theme.accent).frame(width: 9, height: 9)
                            .transition(.scale.combined(with: .opacity))
                            .accessibilityLabel("New in Noticeboard")
                    }
                    GreetingBar(hello: "Hello,", name: firstTwoNames) {
                        MessagesButton()   // chat icon + unread badge (Messages.swift)
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: daily.unseenCount > 0)

                searchBar
                suggestionList

                filterBar

                if let error { Text(error).font(Theme.font(.footnote)).foregroundColor(Theme.muted) }

                LazyVStack(spacing: 22) {
                    ForEach(visibleCourses) { c in
                        let starred = favOverride[c.id] ?? c.isfavourite ?? false
                        ZStack(alignment: .topTrailing) {
                            NavigationLink { CourseDetailView(course: c) } label: { CourseCard(course: c) }
                                .buttonStyle(.plain)
                            if filter == .hidden {
                                Button { Task { await toggleHide(c) } } label: {
                                    Label("Show again", systemImage: "eye")
                                        .font(Theme.font(.footnote).weight(.semibold))
                                        .foregroundColor(Theme.onAccent)
                                        .padding(.horizontal, 12).padding(.vertical, 7)
                                        .background(Theme.accent)
                                        .clipShape(Capsule())
                                }
                                .padding(10)
                                .padding(.top, ThemeStore.shared.theme.isNotebook ? NotebookFolder.tabHeight : 0)
                            } else {
                                Button { Task { await toggleStar(c) } } label: {
                                    Image(systemName: starred ? "star.fill" : "star")
                                        .foregroundColor(starred ? Color(hex: ThemeStore.shared.theme.onCoverAccent) : Color.white.opacity(0.85))
                                        .padding(10)
                                        .background(Color.black.opacity(0.45))
                                        .clipShape(Circle())
                                }
                                .padding(10)
                                .padding(.top, ThemeStore.shared.theme.isNotebook ? NotebookFolder.tabHeight : 0)
                            }
                        }
                        .contextMenu {
                            Button { Task { await toggleStar(c) } } label: {
                                Label(starred ? "Unstar" : "Star", systemImage: starred ? "star.slash" : "star")
                            }
                            Button { Task { await toggleHide(c) } } label: {
                                Label(filter == .hidden ? "Show again" : "Remove from view",
                                      systemImage: filter == .hidden ? "eye" : "eye.slash")
                            }
                        }
                    }
                }
                if !loading && visibleCourses.isEmpty && error == nil {
                    Text(cleanQuery.isEmpty ? "No courses here." : "No courses match \u{201C}\(cleanQuery)\u{201D}.")
                        .foregroundColor(Theme.muted)
                }
                if loading { ProgressView().tint(Theme.accent).frame(maxWidth: .infinity) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 16)
            .background(pageSwipe)
            .id("coursesTop")
        }
        .noTopEdgeEffect()
        .noBottomEdgeEffect()
        .background { if pageSwipe == nil { Theme.bg.ignoresSafeArea() } }
        .toolbar(.hidden, for: .navigationBar)
        .scrollDismissesKeyboard(.interactively)
        .navigationDestination(isPresented: Binding(get: { openCourse != nil },
                                                    set: { if !$0 { openCourse = nil } })) {
            if let c = openCourse { CourseDetailView(course: c) }
        }
        .refreshable { await load(); await loadAll() }
    }

    /// Cards theme: the courses as a stack of floating cards (CardsDeck.swift) instead of the list
    private var deck: some View {
        CourseDeckView(courses: courses, loading: loading, name: firstTwoNames,
                       starred: { favOverride[$0.id] ?? $0.isfavourite ?? false },
                       onOpen: { openCourse = $0 },
                       onStar: { c in Task { await toggleStar(c) } },
                       onHide: { c in Task { await toggleHide(c) } })
            .toolbar(.hidden, for: .navigationBar)
            .noBottomEdgeEffect()
            .navigationDestination(isPresented: Binding(get: { openCourse != nil },
                                                        set: { if !$0 { openCourse = nil } })) {
                if let c = openCourse { CourseDetailView(course: c) }
            }
    }

    private var content: some View {
        Group {
            if ThemeStore.shared.theme == .cards { deck } else { list }
        }
        .task(id: filter) {
            await OfflineCache.paintFromCache { await load() }   // last download first, instantly
            await load()                                          // then the online version
        }
        .task { await loadAll() }
        .onReceive(NotificationCenter.default.publisher(for: .offlineBackOnline)) { _ in Task { await load(); await loadAll() } }
        .onFreshData { await load(); await loadAll() }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundColor(Theme.muted)
            TextField("", text: $query, prompt: Text("Search my courses").foregroundColor(Theme.muted))
                .foregroundColor(Theme.txt)
                .tint(Theme.accent)
                .focused($searchFocused)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { if let c = suggestions.first { openFromSearch(c) } }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(Theme.muted)
                }
            }
        }
        .padding(12)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(searchFocused ? Theme.accent.opacity(0.6) : Theme.line))
        .background {   // Notebook: light edge on the right and bottom, like its cards
            if ThemeStore.shared.theme.isNotebook {
                let p = ThemeStore.shared.palette
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: p.glow))
                    .offset(x: p.hardOffset, y: p.hardOffset)
            }
        }
    }

    @ViewBuilder private var suggestionList: some View {
        let s = suggestions
        if searchFocused && !s.isEmpty {
            VStack(spacing: 0) {
                ForEach(s) { c in
                    Button { openFromSearch(c) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "book.closed").font(Theme.font(.footnote)).foregroundColor(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.prettyFull).foregroundColor(Theme.txt).multilineTextAlignment(.leading)
                                if let sn = c.prettyShort, !sn.isEmpty {
                                    Text(sn).font(Theme.font(.caption)).foregroundColor(Theme.muted)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .overlay(Rectangle().fill(Theme.line).frame(height: c.id == s.last?.id ? 0 : 1), alignment: .bottom)
                    }
                    .buttonStyle(.plain)
                }
            }
            .glowCard()
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(CourseFilter.allCases) { f in
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            filter = f
                        }
                    } label: {
                        Text(f.rawValue)
                            .fontWeight(filter == f ? .semibold : .regular)
                            .foregroundColor(filter == f ? Theme.accent : Theme.txt)
                            .rocks(17)
                    }
                }
            }
            .padding(.leading, 16)         // starts at the page margin, scrolls to the screen edge
            .padding(.trailing, 36)        // the last filter ends clear of the edge fade
        }
        .padding(.horizontal, -16)
        // soft fade at the right edge: shows there is more to scroll instead of cutting a word off
        .mask(
            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9),
                                   .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        )
    }

    private func load() async {
        loading = true; error = nil
        do {
            let r: CourseList = try await MoodleAPI.shared.call(
                "core_course_get_enrolled_courses_by_timeline_classification",
                ["classification": filter.classification, "limit": 0, "offset": 0, "sort": "fullname"])
            var list = r.courses
            if filter == .hidden && list.isEmpty {
                let a: CourseList? = try? await MoodleAPI.shared.call(
                    "core_course_get_enrolled_courses_by_timeline_classification",
                    ["classification": "allincludinghidden", "limit": 0, "offset": 0, "sort": "fullname"])
                let b: CourseList? = try? await MoodleAPI.shared.call(
                    "core_course_get_enrolled_courses_by_timeline_classification",
                    ["classification": "all", "limit": 0, "offset": 0, "sort": "fullname"])
                if let a, let b {
                    let visible = Set(b.courses.map { $0.id })
                    list = a.courses.filter { !visible.contains($0.id) }
                }
            }
            courses = list
            favOverride = [:]
            if filter != .hidden, let top = list.first { CoursePreviewStore.remember(top) }
        } catch {
            if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                self.error = error.localizedDescription
            }
        }
        loading = false
    }

    // All enrolled courses, loaded once in the background to power the search suggestions
    private func loadAll() async {
        let r: CourseList? = try? await MoodleAPI.shared.call(
            "core_course_get_enrolled_courses_by_timeline_classification",
            ["classification": "all", "limit": 0, "offset": 0, "sort": "fullname"])
        if let r { allCourses = r.courses }
    }

    // Star / unstar. Updates the card immediately and rolls back if Moodle refuses.
    private func toggleStar(_ c: Course) async {
        let now = !(favOverride[c.id] ?? c.isfavourite ?? false)
        favOverride[c.id] = now
        do {
            try await MoodleAPI.shared.setFavourite(c.id, now)
            if filter == .favourites && !now { courses.removeAll { $0.id == c.id } }
        } catch {
            favOverride[c.id] = !now
            self.error = error.localizedDescription
        }
    }

    // "Removed from view" = Moodle's own hide-course preference, so it also applies on the website.
    private func toggleHide(_ c: Course) async {
        let hide = filter != .hidden
        do {
            try await MoodleAPI.shared.setHidden(c.id, hide, userid: app.site?.userid ?? 0)
            courses.removeAll { $0.id == c.id }
            if hide { allCourses.removeAll { $0.id == c.id } } else { await loadAll() }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct CourseCard: View {
    let course: Course
    @ObservedObject private var themes = ThemeStore.shared
    @ObservedObject private var timetable = TimetableManager.shared
    @AppStorage(BicsDisplayFont.previousStyleKey) private var usePreviousStyle = false
    @AppStorage("ui.preferOldCourseCards") private var preferOldCourseCards = false

    var body: some View {
        if themes.theme.isNotebook {
            NotebookFolderTab { normalCard }   // Notebook: a black folder tab behind the card
        } else {
            normalCard
        }
    }

    private var normalCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            cover.frame(height: 110).frame(maxWidth: .infinity).clipped()
            VStack(alignment: .leading, spacing: 8) {
                Text(preferOldCourseCards && !usePreviousStyle ? course.prettyFull : course.cardTitle)
                    .foregroundColor(Theme.txt)
                    .multilineTextAlignment(.leading)
                    .textGlow(radius: 3)
                    .pixelHeading(12, normal: .subheadline.weight(.semibold), pt: themes.theme.isNotebook ? 14.5 : 15)
                if let p = course.completionProgress(timetable: timetable.data) {
                    ProgressView(value: min(max(p, 0), 100), total: 100).tint(Theme.accent)
                    Text("\(Int(p.rounded()))% complete").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .glowCard()
    }

    @ViewBuilder private var cover: some View {
        if themes.theme.isNotebook {
            DefaultCover(course: course)   // Notebook: its own sticker-and-dots cover instead of the course photo
        } else if let str = course.courseimage, str.hasPrefix("http"), !str.lowercased().contains(".svg"),
           let u = MoodleAPI.shared.fileURL(str) {
            AsyncImage(url: u) { phase in
                switch phase {
                case .success(let img):
                    img.resizable().scaledToFill()
                        .saturation(themes.theme.coverSaturation)
                        .brightness(themes.theme.coverBrightness)
                        .overlay {
                            if let t = themes.theme.coverTint { Color(hex: t).opacity(0.4).blendMode(.multiply) }
                        }
                default: DefaultCover(course: course)
                }
            }
        } else {
            DefaultCover(course: course)
        }
    }
}

// Used when a course has no (usable) image: a tonal gradient picked per course, in the colours of the theme
struct DefaultCover: View {
    let course: Course
    @ObservedObject private var themes = ThemeStore.shared
    @ObservedObject private var timetable = TimetableManager.shared
    @AppStorage(BicsDisplayFont.previousStyleKey) private var usePreviousStyle = false
    @AppStorage("ui.preferOldCourseCards") private var preferOldCourseCards = false
    @AppStorage("ui.darkerCourseCardWallpaper") private var darkerCourseCardWallpaper = false
    @AppStorage(CoursePreviewStore.strengthKey) private var titleStrength = CoursePreviewStore.defaultStrength
    @AppStorage(CoursePreviewStore.codeSizeKey) private var codeSize = CoursePreviewStore.defaultCodeSize

    private static let darkerCovers: [(UInt32, UInt32)] = [
        (0x13110D, 0x2A2219),
        (0x0F1114, 0x202A33),
        (0x130E11, 0x2C1E25),
        (0x0D1310, 0x1B2B22),
        (0x110F0C, 0x352A19),
        (0x0F0F14, 0x232235)
    ]

    /// Solid colour matching the book icon on this card's cover (`Theme.accent` at 16% blended over the right side of the `(p.0, p.1)` gradient).
    private static func bookColor(p0: UInt32, p1: UInt32, accent: UInt32, weight: Double = 0.16) -> Color {
        let r0 = Double((p0 >> 16) & 255), g0 = Double((p0 >> 8) & 255), b0 = Double(p0 & 255)
        let r1 = Double((p1 >> 16) & 255), g1 = Double((p1 >> 8) & 255), b1 = Double(p1 & 255)
        let ra = Double((accent >> 16) & 255), ga = Double((accent >> 8) & 255), ba = Double(accent & 255)
        let bgR = r0 * 0.18 + r1 * 0.82
        let bgG = g0 * 0.18 + g1 * 0.82
        let bgB = b0 * 0.18 + b1 * 0.82
        return Color(.sRGB,
                     red: (bgR * (1 - weight) + ra * weight) / 255,
                     green: (bgG * (1 - weight) + ga * weight) / 255,
                     blue: (bgB * (1 - weight) + ba * weight) / 255)
    }

    var body: some View {
        let covers = (themes.theme == .dark && darkerCourseCardWallpaper) ? Self.darkerCovers : themes.theme.covers
        let p = covers[abs(course.id) % covers.count]
        let baseColor = themes.theme.westernHeadings ? Color.white : Theme.accent
        let strength = min(max(titleStrength, 0.05), 1)
        let tags = course.coverTags(timetable: timetable.data)
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Color(hex: p.0), Color(hex: p.1)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if themes.theme.isNotebook {
                NotebookPattern(seed: course.id)
            } else if !usePreviousStyle {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 64))
                    .foregroundColor(Self.bookColor(p0: p.0, p1: p.1, accent: themes.theme.westernHeadings ? 0xFFFFFF : themes.palette.accent))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(14)
            } else {
                // The previous design uses a tilted book cropped at the right and bottom edges.
                GeometryReader { g in
                    Image(systemName: "book.closed.fill")
                        .font(.system(size: 140))
                        .rotationEffect(.degrees(-8))
                        .foregroundColor(Self.bookColor(p0: p.0, p1: p.1, accent: themes.theme.westernHeadings ? 0xFFFFFF : themes.palette.accent, weight: 0.05))
                        .fixedSize()
                        .position(x: g.size.width * 0.73 + 62, y: g.size.height * 0.20 + 70)
                }
                .clipped()
            }
            if usePreviousStyle {
                let color = Self.bookColor(p0: p.0, p1: p.1,
                                           accent: themes.theme.westernHeadings ? 0xFFFFFF : themes.palette.accent,
                                           weight: 0.3)
                previousCoverTitle(tags: tags, titleColor: color)
            } else if preferOldCourseCards {
                Text(course.prettyShort ?? "")
                    .foregroundColor(themes.theme.westernHeadings ? Color.white : Theme.accent.opacity(0.92))
                    .textGlow()
                    .pixelHeading(16, normal: .system(size: 22, weight: .bold), pt: 22)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .padding(14)
            } else {
                ViewThatFits(in: .horizontal) {
                    coverTitle(tags: tags, color: baseColor, strength: strength, scale: 1)
                        .fixedSize(horizontal: true, vertical: false)
                    coverTitle(tags: tags, color: baseColor, strength: strength, scale: 0.8)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 9)
            }
        }
    }

    private func previousCoverTitle(tags: [String], titleColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(course.courseCode(timetable: timetable.data))
                .font(BicsDisplayFont.available ? .custom(BicsDisplayFont.activeName, size: 48) : .system(size: 38, weight: .bold))
                .foregroundColor(titleColor)
                .lineLimit(1).minimumScaleFactor(0.5)
            HStack(spacing: 6) {
                ForEach(Array(tags.enumerated()), id: \.offset) { idx, tag in
                    if idx > 0 {
                        Text("•")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(titleColor.opacity(0.8))
                    }
                    Text(tag)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(titleColor)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.5)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 9)
    }

    private func coverTitle(tags: [String], color: Color, strength: Double, scale: CGFloat) -> some View {
        let size = CGFloat(codeSize) * scale
        return HStack(alignment: .firstTextBaseline, spacing: 6 * scale) {
            Text(course.courseCode(timetable: timetable.data))
                .foregroundColor(color.opacity(strength))
                .textGlow()
                .pixelHeading(size * 16 / 22, normal: .system(size: size, weight: .bold), pt: size)
                .padding(.trailing, 2 * scale)
            ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                Rectangle()
                    .fill(color.opacity(strength * 0.5))
                    .frame(width: 1, height: 13.5 * scale)
                    .alignmentGuide(.firstTextBaseline) { $0.height - scale }
                    .accessibilityHidden(true)
                Text(tag)
                    .font(.system(size: 12.5 * scale, weight: .medium))
                    .foregroundColor(color.opacity(strength * 0.9))
                    .baselineOffset(1.5 * scale)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }
}

// MARK: - Alerts

// Unread-notification count shown on the Alerts tab icon
@MainActor
final class NotifBadgeModel: ObservableObject {
    @Published var count = 0

    func refresh(uid: Int) async {
        let group = AlertPreferences.groupDuplicates
        let muted = MutedAlertsStore.shared.mutedKeySet
        if group || !muted.isEmpty {
            if let r = await NotificationManager.shared.popupFeed(uid: uid, maxAge: 10) {
                count = AlertGrouper.unreadCount(in: r.notifications, mutedKeys: muted, groupDuplicates: group)
                return
            }
            if let r: NotifResp = try? await MoodleAPI.shared.call(
                "message_popup_get_popup_notifications", ["useridto": uid]) {
                count = AlertGrouper.unreadCount(in: r.notifications, mutedKeys: muted, groupDuplicates: group)
            }
            return
        }
        do {
            let n: Int = try await MoodleAPI.shared.call(
                "message_popup_get_unread_popup_notification_count", ["useridto": uid])
            count = n
        } catch {
            if error is CancellationError { return }
            // Site doesn't expose the count function: count unread items in the list instead
            if let r: NotifResp = try? await MoodleAPI.shared.call(
                "message_popup_get_popup_notifications", ["useridto": uid]) {
                count = r.notifications.filter { $0.read != true }.count
            }
        }
    }
}

extension Notif {
    /// Forum discussion id taken from the link (".../mod/forum/discuss.php?d=123#p456"), if it is one
    var discussionId: Int? {
        guard let s = contexturl, s.contains("forum/discuss.php"),
              let items = URLComponents(string: s)?.queryItems,
              let d = items.first(where: { $0.name == "d" })?.value else { return nil }
        return Int(d)
    }
    /// Activity id from ".../mod/<type>/view.php?id=123" (assignments, quizzes, pages/announcements, ...)
    var cmid: Int? {
        guard let s = contexturl, s.contains("/mod/"),
              let items = URLComponents(string: s)?.queryItems,
              let v = items.first(where: { $0.name == "id" || $0.name == "cmid" })?.value else { return nil }
        return Int(v)
    }
    /// Quiz attempt id from ".../mod/quiz/review.php?attempt=123"
    var quizAttemptId: Int? {
        guard let s = contexturl, s.contains("mod/quiz/review.php"),
              let items = URLComponents(string: s)?.queryItems,
              let a = items.first(where: { $0.name == "attempt" })?.value else { return nil }
        return Int(a)
    }
}

struct AlertsView: View {
    @ObservedObject var badge: NotifBadgeModel
    var active: Bool = true
    let openActivity: (AlertActivityDestination) -> Void
    @State private var activityChoices: [AlertCopy.Activity] = []
    @State private var choosingActivity = false
    @EnvironmentObject var app: AppState
    @EnvironmentObject var catalog: CourseCatalog
    @ObservedObject private var mutedStore = MutedAlertsStore.shared
    @AppStorage(AlertPreferences.groupDuplicatesKey) private var groupDuplicates = true
    @AppStorage(AlertPreferences.manualMarkReadKey) private var manualMarkRead = false
    @State private var items: [Notif] = []
    @State private var readIds: Set<Int> = []
    @State private var loading = true
    @State private var error: String?
    @State private var onlyUnread = false
    @State private var courseFilter: String? = nil
    @State private var expandedThreads: Set<Int> = []

    private var uid: Int { app.site?.userid ?? 0 }
    private func isRead(_ n: Notif) -> Bool { n.read == true || readIds.contains(n.id) }

    private var groupedEntries: [AlertEntry] {
        AlertGrouper.build(
            from: items,
            readIds: readIds,
            mutedKeys: mutedStore.mutedKeySet,
            groupDuplicates: groupDuplicates
        )
    }

    private var availableCourses: [(key: String, label: String)] {
        var map: [String: String] = [:]
        for entry in groupedEntries {
            if let c = entry.primary.resolvedCourse(from: catalog.coursesWithPast) {
                map[c.key] = c.label
            }
        }
        return map.map { ($0.key, $0.value) }.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    private var visibleEntries: [AlertEntry] {
        groupedEntries.filter { entry in
            if manualMarkRead && onlyUnread && !entry.isUnread { return false }
            if let cf = courseFilter {
                let resolved = entry.primary.resolvedCourse(from: catalog.coursesWithPast)
                if resolved?.key != cf { return false }
            }
            return true
        }
    }

    private var unread: Int { groupedEntries.filter(\.isUnread).count }

    private func filterPill(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.font(.footnote).weight(.semibold))
                .foregroundColor(on ? Theme.onAccent : Theme.txt)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(on ? Theme.accent : Theme.surface2)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(on ? Color.clear : Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            if manualMarkRead {
                filterPill("All", on: !onlyUnread) { onlyUnread = false }
                filterPill("Unread", on: onlyUnread) { onlyUnread = true }
            }

            if !availableCourses.isEmpty {
                let currentLabel = courseFilter.flatMap { key in
                    availableCourses.first(where: { $0.key == key })?.label
                } ?? "All subjects"
                Menu {
                    Button {
                        courseFilter = nil
                    } label: {
                        if courseFilter == nil { Label("All subjects", systemImage: "checkmark") }
                        else { Text("All subjects") }
                    }
                    ForEach(availableCourses, id: \.key) { course in
                        Button {
                            courseFilter = course.key
                        } label: {
                            if courseFilter == course.key { Label(course.label, systemImage: "checkmark") }
                            else { Text(course.label) }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(currentLabel)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(Theme.font(.footnote).weight(.semibold))
                    .foregroundColor(courseFilter == nil ? Theme.txt : Theme.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(courseFilter == nil ? Theme.surface2 : Theme.accent)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(courseFilter == nil ? Theme.line : Color.clear, lineWidth: 1))
                }
            }

            Spacer(minLength: 0)

            if !mutedStore.rules.isEmpty {
                Menu {
                    ForEach(mutedStore.rules) { rule in
                        Button {
                            mutedStore.unmute(rule.key)
                            syncBadgeCount()
                        } label: {
                            Label("Unmute: \(rule.title)", systemImage: "bell")
                        }
                    }
                    Divider()
                    Button {
                        mutedStore.unmuteAll()
                        syncBadgeCount()
                    } label: {
                        Label("Unmute all", systemImage: "bell.badge")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bell.slash")
                            .font(.system(size: 11, weight: .semibold))
                        Text("\(mutedStore.rules.count) muted")
                    }
                    .font(Theme.font(.caption).weight(.semibold))
                    .foregroundColor(Theme.muted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.surface2)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                }
            }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                // title on the left, like Tasks and My courses
                Text("Alerts").foregroundColor(Theme.txt).textGlow(radius: 4)
                    .rocksHeading(16, normal: Theme.navHeaderFont, pt: 19)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 4)   // just slightly to the right of the boxes' edge
                if !items.isEmpty || !mutedStore.rules.isEmpty {
                    filterBar
                }
                if let error { Text(error).font(Theme.font(.footnote)).foregroundColor(Theme.muted) }
                ForEach(visibleEntries) { entry in
                    let n = entry.primary
                    let entryRead = !entry.isUnread
                    let expanded = expandedThreads.contains(entry.id)
                    let copy = AlertCopy(n)
                    let preview = copy.activities.isEmpty ? copy.message.linkedText : AttributedString(copy.message)
                    let activities = copy.activities.filter { $0.destination != nil }
                    let hasLinks = preview.runs.contains { $0.link != nil }
                    let message = Text(preview).font(Theme.font(.caption)).foregroundColor(Theme.muted).lineLimit(copy.activities.isEmpty ? 3 : nil)
                    let footerRow = HStack(spacing: 8) {
                        Text(fmt(n.timecreated)).font(Theme.font(.caption2)).foregroundColor(Theme.muted)
                        if entry.updateCount > 1 {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    if expanded { expandedThreads.remove(entry.id) }
                                    else { expandedThreads.insert(entry.id) }
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text("\(entry.updateCount) updates")
                                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 8, weight: .bold))
                                }
                                .font(Theme.font(.caption2).weight(.semibold))
                                .foregroundColor(Theme.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Theme.accent.opacity(0.16))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                    let card = VStack(alignment: .leading, spacing: 4) {
                        Text(copy.title)
                            .foregroundColor(Theme.txt).fontWeight(entryRead ? .regular : .semibold)
                        if !hasLinks, !preview.characters.isEmpty { message }
                        footerRow
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())

                    VStack(alignment: .leading, spacing: 4) {
                        if !activities.isEmpty {
                            Button {
                                Task { await markRead(entry) }
                                if activities.count == 1, let destination = activities.first?.destination {
                                    openActivity(destination)
                                } else {
                                    activityChoices = activities
                                    choosingActivity = true
                                }
                            } label: {
                                card.padding(14).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        } else if let d = n.discussionId {
                            // Announcements / forum posts open inside the app, not the website
                            NavigationLink { PostsView(discussionId: d, title: copy.title) } label: { card }
                                .buttonStyle(.plain)
                                .simultaneousGesture(TapGesture().onEnded { Task { await markRead(entry) } })
                        } else if let attemptId = n.quizAttemptId {
                            NavigationLink { QuizReviewView(attemptId: attemptId, quiz: nil, title: copy.title) } label: { card }
                                .buttonStyle(.plain)
                                .simultaneousGesture(TapGesture().onEnded { Task { await markRead(entry) } })
                        } else if let cm = n.cmid {
                            // Announcements, assignments, pages...: opened with the app's own screens
                            NavigationLink { ModuleLoaderView(cmid: cm, url: n.contexturl.flatMap { URL(string: $0) },
                                                              title: n.subject ?? "Alert") } label: { card }
                                .buttonStyle(.plain)
                                .simultaneousGesture(TapGesture().onEnded { Task { await markRead(entry) } })
                        } else if let s = n.contexturl, let u = URL(string: s) {
                            NavigationLink { WebActivityView(url: u, title: n.subject ?? "Alert") } label: { card }
                                .buttonStyle(.plain)
                                .simultaneousGesture(TapGesture().onEnded { Task { await markRead(entry) } })
                        } else {
                            card.onTapGesture { Task { await markRead(entry) } }
                        }
                        if hasLinks { message }
                        if expanded, entry.updateCount > 1 {
                            VStack(alignment: .leading, spacing: 6) {
                                Rectangle().fill(Theme.line).frame(height: 1)
                                ForEach(entry.updates.dropFirst()) { u in
                                    let uc = AlertCopy(u)
                                    VStack(alignment: .leading, spacing: 2) {
                                        if !uc.message.isEmpty {
                                            Text(uc.message.plainText)
                                                .font(Theme.font(.caption2))
                                                .foregroundColor(Theme.muted)
                                                .lineLimit(2)
                                        }
                                        Text(fmt(u.timecreated))
                                            .font(Theme.font(.caption2))
                                            .foregroundColor(Theme.muted.opacity(0.8))
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(.top, 4)
                            .padding(.horizontal, activities.isEmpty ? 0 : 14)
                            .padding(.bottom, activities.isEmpty ? 0 : 12)
                        }
                    }
                    .padding(activities.isEmpty ? 14 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(entryRead ? Theme.bg : Theme.surface2)
                    .glowCard()
                    .contextMenu {
                        if manualMarkRead && entry.isUnread {
                            Button {
                                Task { await markRead(entry) }
                            } label: {
                                Label("Mark as read", systemImage: "checkmark.circle")
                            }
                        }
                        Button(role: .destructive) {
                            mutedStore.mute(n)
                            syncBadgeCount()
                        } label: {
                            Label(
                                n.effectiveDiscussionId != nil ? "Mute this thread" : "Mute similar alerts",
                                systemImage: "bell.slash"
                            )
                        }
                    }
                }
                if loading { ProgressView().tint(Theme.accent) }
                else if visibleEntries.isEmpty && error == nil {
                    Text(
                        items.isEmpty
                            ? "You have no alerts"
                            : (onlyUnread && manualMarkRead ? "No unread alerts" : "No matching alerts")
                    )
                    .foregroundColor(Theme.muted)
                }
            }
            .padding(16)
            .padding(.bottom, (manualMarkRead && unread > 0) ? 56 : 0)   // room so the floating button never covers the last card
        }
        .background(Theme.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .bottom) {
            if manualMarkRead && unread > 0 {
                Button { Task { await markAllRead() } } label: {
                    Label("Mark all read", systemImage: "checkmark.circle.fill")
                        .fontWeight(.semibold)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .foregroundColor(Theme.bg)
                        .background(Theme.accent)
                        .clipShape(Capsule())
                        .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                }
                .padding(.bottom, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .confirmationDialog("Open activity", isPresented: $choosingActivity, titleVisibility: .visible) {
            ForEach(activityChoices) { activity in
                Button(activity.line) {
                    if let destination = activity.destination { openActivity(destination) }
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: manualMarkRead && unread > 0)
        .refreshable { await load() }
        .task {
            await OfflineCache.paintFromCache { await load() }
            await load()
        }
        .onChange(of: active) { isActive in
            if isActive { Task { await load() } }
        }
        .onChange(of: manualMarkRead) { isManual in
            if !isManual {
                onlyUnread = false
                if active { Task { await autoMarkIfNeeded() } }
            }
        }
        .onChange(of: groupDuplicates) { _ in
            syncBadgeCount()
        }
        .onReceive(NotificationCenter.default.publisher(for: .offlineBackOnline)) { _ in Task { await load() } }
        .onFreshData { await load() }
    }

    private func syncBadgeCount() {
        badge.count = AlertGrouper.unreadCount(
            in: items,
            readIds: readIds,
            mutedKeys: mutedStore.mutedKeySet,
            groupDuplicates: groupDuplicates
        )
    }

    private func load() async {
        guard app.site?.userid != nil else { loading = false; return }
        do {
            let r: NotifResp = try await MoodleAPI.shared.call(
                "message_popup_get_popup_notifications", ["useridto": uid])
            items = r.notifications
            if active && !manualMarkRead && !OfflineCache.cacheOnly {
                await autoMarkIfNeeded()
            } else {
                syncBadgeCount()
            }
        } catch {
            if !(error is CancellationError) { self.error = error.localizedDescription }
        }
        loading = false
    }

    private func autoMarkIfNeeded() async {
        if items.contains(where: { !isRead($0) }) || badge.count > 0 {
            await markAllRead()
        }
    }

    // Opening a notification marks it (and any collapsed duplicates / stacked thread updates) read on the server
    private func markRead(_ entry: AlertEntry) async {
        let unreadIds = entry.allIds.filter { id in
            if readIds.contains(id) { return false }
            if let notif = items.first(where: { $0.id == id }), notif.read == true { return false }
            return true
        }
        guard !unreadIds.isEmpty else { return }
        for id in unreadIds { readIds.insert(id) }
        syncBadgeCount()
        for id in unreadIds {
            _ = try? await MoodleAPI.shared.raw("core_message_mark_notification_read", ["notificationid": id])
        }
    }

    private func markAllRead() async {
        for n in items { readIds.insert(n.id) }
        badge.count = 0
        _ = try? await MoodleAPI.shared.raw("core_message_mark_all_notifications_as_read", ["useridto": uid])
    }
}

// MARK: - Profile

/// Screens in Others that are opened by value, so the open one can be kept when the tabs are rebuilt for a new theme
enum OthersRoute: Hashable { case themes, widgetSettings, devTools }

struct ProfileView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var todos: TodoStore
    @EnvironmentObject var driveAuth: DriveAuth
    @ObservedObject private var themes = ThemeStore.shared
    @ObservedObject private var studyPlan = StudyPlanStore.shared
    @ObservedObject private var autoAtt = AutoAttendance.shared
    @ObservedObject private var timetable = TimetableManager.shared
    @ObservedObject private var imaluum = IMaluumStore.shared
    /// "AFIQ TAUFIQ BIN MUHAMMAD 2412345" -> "Afiq Taufiq bin Muhammad 2412345" (full name and matric number under My Profile)
    private var shortName: String {
        let words = (app.site?.fullname ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return "Your details" }
        let particles: Set<String> = ["bin", "binti", "bt", "bte", "b", "a/l", "a/p"]
        return words.map { w in
            if w.allSatisfy(\.isNumber) { return w }
            let l = w.lowercased()
            return particles.contains(l) ? l : l.prefix(1).uppercased() + l.dropFirst()
        }.joined(separator: " ")
    }

    private var imaluumSubtitle: String {
        switch imaluum.mode {
        case .unlinked: return "Sync timetable, CAMs, exam, result & finance"
        case .oneTime: return "One-time sync · \(imaluum.linkedMatric)"
        case .autoLogin: return "Auto sign-in · \(imaluum.linkedMatric)"
        }
    }

    private var savedLoginSubtitle: String {
        guard SavedLogin.shared.hasSaved else { return "Sign in again automatically" }
        if SavedLogin.shared.badCredentials { return "Password rejected · update it" }
        return SavedLogin.shared.enabled ? "On · \(SavedLoginStore.load()?.user ?? "")" : "Saved · automatic sign-in off"
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(ThemeStore.shared.theme.isNotebook ? Theme.font(.subheadline) : Theme.font(.footnote).weight(.semibold))
            .foregroundColor(Theme.muted)
            .textCase(.uppercase).padding(.horizontal, ThemeStore.shared.theme.isNotebook ? 0 : 6).padding(.bottom, -8)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // title on the left; the page pads 16 like Tasks, My courses and Alerts, so the boxes start where the title starts
                Text("Others").foregroundColor(Theme.txt).textGlow(radius: 4)
                    .rocksHeading(16, normal: Theme.navHeaderFont, pt: 19)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // 1. account
                sectionTitle("Account")
                VStack(spacing: 0) {
                    NavigationLink {
                        UserProfileView(userid: app.site?.userid ?? 0,
                                        name: app.site?.fullname ?? "My Profile",
                                        imageURL: app.site?.userpictureurl)
                    } label: {
                        ProfileRow(icon: "person.crop.circle", title: "My Profile",
                                   subtitle: shortName, subtitleLines: 2, showLine: false)
                    }
                }
                .buttonStyle(.plain)
                .glowCard()

                // 2. Academic Tools
                sectionTitle("Academic Tools")
                VStack(spacing: 0) {
                    NavigationLink { TodoListView() } label: {
                        let n = todos.pending.count
                        ProfileRow(icon: "todo.book", title: "To-Do List",
                                   subtitle: n == 0 ? "Nothing to do" : "\(n) to do", badge: n, showLine: true)
                    }
                    NavigationLink { CAMSCalculatorScreen() } label: {
                        ProfileRow(icon: "function", title: "Final Exam Calculator",
                                   subtitle: "Marks needed in the final exam", showLine: true)
                    }
                    NavigationLink { MyDriveView() } label: {
                        ProfileRow(icon: "externaldrive", title: "My Drive",
                                   subtitle: driveAuth.email ?? "Browse your Google Drive", showLine: true)
                    }
                    NavigationLink { AutoAttendanceView() } label: {
                        ProfileRow(icon: "checkmark.circle", title: "Auto Attendance",
                                   subtitle: autoAtt.state.master ? "On · \(autoAtt.enabledCount) subject\(autoAtt.enabledCount == 1 ? "" : "s")" : "Off",
                                   showLine: true)
                    }
                    NavigationLink { TimetableView() } label: {
                        ProfileRow(icon: "calendar", title: "Class Timetable",
                                   subtitle: timetable.data.map { "\($0.title) · \($0.codes.count) subjects" } ?? "Link iMa'luum account to sync",
                                   showLine: true)
                    }
                    NavigationLink { StudyPlanTrackerView() } label: {
                        ProfileRow(icon: "calendar.badge.checkmark", title: "Study Plan Tracker",
                                   subtitle: studyPlan.plan == nil ? "Upload your study plan PDF"
                                       : "\(Int((studyPlan.percent * 100).rounded()))% · \(Int(studyPlan.creditsTaken)) of \(Int(studyPlan.totalRequired)) credits",
                                   showLine: true)
                    }
                    NavigationLink { SemesterResourcesView() } label: {
                        ProfileRow(icon: "books.vertical", title: "Semester Resources",
                                   subtitle: "Academic calendar, weekly calendar, CS study plan", showLine: false)
                    }
                }
                .buttonStyle(.plain)
                .glowCard()

                // 3. App Preferences
                sectionTitle("App Preferences")
                VStack(spacing: 0) {
                    NavigationLink { IMaluumLinkView() } label: {
                        ProfileRow(icon: "link", title: "Link iMa'luum Account",
                                   subtitle: imaluumSubtitle, showLine: true)
                    }
                    NavigationLink(value: OthersRoute.themes) {
                        ProfileRow(icon: "paintpalette", title: "Themes",
                                   subtitle: themes.theme.name, showLine: true)
                    }
                    NavigationLink(value: OthersRoute.widgetSettings) {
                        ProfileRow(icon: "rectangle.3.group", title: "Preferences",
                                   subtitle: "Course cards, alerts, and widgets", showLine: true)
                    }
                    NavigationLink { SavedLoginView() } label: {
                        ProfileRow(icon: "key", title: "Saved login",
                                   subtitle: savedLoginSubtitle, showLine: true)
                    }
                    if DevMode.allowed(app.site?.fullname) { DevModeRow() }
                    OfflineSupportRow()
                    if !ThemeStore.shared.theme.isNotebook { Rectangle().fill(Theme.line).frame(height: 1) }   // Offline support has its own line
                    SyncStatusRow()
                }
                .buttonStyle(.plain)
                .glowCard()

                // sign out, below everything else
                Button(role: .destructive) {
                    SiteBrowser.wipeSession(); AttendanceStore.clear()
                    UNUserNotificationCenter.current().setBadgeCount(0) { _ in }
                    app.signOut(manual: true)
                } label: {
                    Text("Sign out").font(Theme.font(.subheadline).weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.surface2).foregroundColor(.red.opacity(0.85))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(.top, 6)
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct ProfileRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var badge = 0
    var subtitleLines = 1
    var showLine = true

    var body: some View {
        HStack(spacing: 14) {
            RowIcon {
                Group {
                    if icon == "todo.book" { TodoBookIcon(size: 22) } else { Image(systemName: icon) }
                }
            }.textGlow()
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundColor(Theme.txt).textGlow(radius: 3).rocksHeading(12, normal: .subheadline.weight(.semibold), pt: ThemeStore.shared.theme.isNotebook ? 14.5 : 15)
                Text(subtitle).font(Theme.font(.caption)).foregroundColor(Theme.muted).lineLimit(subtitleLines)
            }
            Spacer()
            if badge > 0 {
                Text("\(badge)").font(Theme.font(.caption).weight(.bold)).foregroundColor(Theme.onAccent)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.accent).clipShape(Capsule())
            }
            Image(systemName: "chevron.right").font(Theme.font(.caption)).foregroundColor(Theme.muted)
        }
        .padding(ThemeStore.shared.theme.isNotebook ? 16 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(RowDivider().frame(height: showLine ? 1 : 0).opacity(showLine ? 1 : 0), alignment: .bottom)
    }
}

// The calculator lives on its own screen (Others > Final Exam Calculator)
struct CAMSCalculatorScreen: View {
    var body: some View {
        ScrollView {
            FinalExamCalculator().padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { hideKeyboard() }.foregroundColor(Theme.accent)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader("Final Exam Calculator")
        .notebookBack()
    }
}

func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

// MARK: - Final exam calculator

struct FinalExamCalculator: View {
    private enum Weight: Hashable { case sixty, fifty, custom }
    private enum Field { case cams, custom }

    private struct GradeRow: Identifiable {
        let id: String
        let letter: String
        let threshold: Double
        let remark: String
    }

    // Lowest grade shown is B-
    private let grades: [GradeRow] = [
        .init(id: "A",  letter: "A",  threshold: 80, remark: "Excellent"),
        .init(id: "A-", letter: "A-", threshold: 75, remark: "Extremely Good"),
        .init(id: "B+", letter: "B+", threshold: 70, remark: "Very Good"),
        .init(id: "B",  letter: "B",  threshold: 65, remark: "Good"),
        .init(id: "B-", letter: "B-", threshold: 60, remark: "Fairly Good")
    ]

    @State private var weight: Weight = .sixty
    @State private var customText = ""
    @State private var camsText = ""
    @FocusState private var focus: Field?

    private func number(_ s: String) -> Double? {
        Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    /// CAMS total (what the coursework is marked out of)
    private var camsTotal: Double? {
        switch weight {
        case .sixty: return 60
        case .fifty: return 50
        case .custom:
            guard let v = number(customText), v > 0, v < 100 else { return nil }
            return v
        }
    }
    private var examTotal: Double? { camsTotal.map { 100 - $0 } }
    private var cams: Double? { number(camsText) }

    private var customInvalid: Bool {
        weight == .custom && !customText.isEmpty && camsTotal == nil
    }
    private var camsInvalid: Bool {
        guard let c = cams, let t = camsTotal else { return !camsText.isEmpty && cams == nil }
        return c < 0 || c > t
    }
    private var ready: Bool { camsTotal != nil && cams != nil && !camsInvalid }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            weightPicker

            if weight == .custom {
                inputRow(title: "CAMS total", suffix: "marks", placeholder: "e.g. 70",
                         text: $customText, field: .custom, invalid: customInvalid)
            }

            inputRow(title: "Your CAMS mark",
                     suffix: camsTotal.map { "/ \(clean($0))" } ?? "/ ?",
                     placeholder: "0", text: $camsText, field: .cams, invalid: camsInvalid)

            if customInvalid {
                hint("CAMS total must be between 1 and 99.")
            } else if camsInvalid, let t = camsTotal {
                hint("CAMS mark must be between 0 and \(clean(t)).")
            }

            Rectangle().fill(Theme.line).frame(height: 1)

            if ready, let c = cams, let e = examTotal {
                results(cams: c, exam: e)
            } else {
                Text("Enter your CAMS mark to see what you need in the final exam.")
                    .font(Theme.font(.footnote)).foregroundColor(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .glowCard()
    }

    // MARK: pieces

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "function").foregroundColor(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Final Exam Calculator").font(Theme.font(.headline)).foregroundColor(Theme.txt)
                Text("Marks needed for each grade").font(Theme.font(.caption)).foregroundColor(Theme.muted)
            }
            Spacer()
            if focus != nil {
                Button { focus = nil; hideKeyboard() } label: {
                    Label("Hide keyboard", systemImage: "keyboard.chevron.compact.down")
                        .labelStyle(.iconOnly).font(Theme.font(.title3)).foregroundColor(Theme.accent)
                }
            }
        }
    }

    private var weightPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CAMS is out of").font(Theme.font(.caption).weight(.medium)).foregroundColor(Theme.muted)
            HStack(spacing: 8) {
                chip("60", .sixty)
                chip("50", .fifty)
                chip("Custom", .custom)
            }
        }
    }

    private func chip(_ title: String, _ value: Weight) -> some View {
        let on = weight == value
        return Button {
            weight = value
            focus = nil
        } label: {
            Text(title)
                .font(Theme.font(.subheadline).weight(.semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 10)
                .background(on ? Theme.accent : Theme.surface2)
                .foregroundColor(on ? Theme.onAccent : Theme.txt)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(on ? Theme.accent : Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func inputRow(title: String, suffix: String, placeholder: String,
                          text: Binding<String>, field: Field, invalid: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.font(.caption).weight(.medium)).foregroundColor(Theme.muted)
            HStack {
                TextField("", text: text, prompt: Text(placeholder).foregroundColor(Theme.muted.opacity(0.6)))
                    .keyboardType(.decimalPad)
                    .focused($focus, equals: field)
                    .foregroundColor(Theme.txt)
                Text(suffix).foregroundColor(Theme.muted).font(Theme.font(.subheadline))
            }
            .padding(.horizontal, 12).padding(.vertical, 12)
            .background(Theme.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(invalid ? Color.red.opacity(0.7) : (focus == field ? Theme.accent : Theme.line), lineWidth: 1))
        }
    }

    private func hint(_ s: String) -> some View {
        Text(s).font(Theme.font(.footnote)).foregroundColor(.red.opacity(0.85))
    }

    private func results(cams: Double, exam: Double) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Grade").frame(width: 56, alignment: .leading)
                Text("Remark")
                Spacer()
                Text("Exam needed (/\(clean(exam)))")
            }
            .font(Theme.font(.caption).weight(.medium)).foregroundColor(Theme.muted)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.titleBar)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            ForEach(Array(grades.enumerated()), id: \.element.id) { i, g in
                let needed = ceil((g.threshold - cams) * 100) / 100
                HStack {
                    Text(g.letter).font(Theme.font(.headline)).foregroundColor(Theme.accent)
                        .frame(width: 56, alignment: .leading)
                    Text(g.remark.linkedText).font(Theme.font(.footnote)).foregroundColor(Theme.muted)
                    Spacer()
                    outcome(needed: needed, exam: exam)
                }
                .padding(.horizontal, 12).padding(.vertical, 12)
                if i < grades.count - 1 {
                    Rectangle().fill(Theme.line).frame(height: 1)
                }
            }
        }
    }

    @ViewBuilder
    private func outcome(needed: Double, exam: Double) -> some View {
        if needed <= 0 {
            Label("Secured", systemImage: "checkmark.circle.fill")
                .font(Theme.font(.subheadline).weight(.semibold)).foregroundColor(Theme.accent)
        } else if needed > exam {
            Text("Not achievable").font(Theme.font(.subheadline)).foregroundColor(.red.opacity(0.8))
        } else {
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(clean(needed / exam * 100))%")
                    .font(Theme.font(.subheadline).weight(.semibold)).foregroundColor(Theme.txt)
                Text("\(clean(needed)) / \(clean(exam))")
                    .font(Theme.font(.caption2)).foregroundColor(Theme.muted)
            }
        }
    }

    private func clean(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        return r == r.rounded() ? String(Int(r)) : String(format: "%.2f", r).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
    }
}

// MARK: - Tab badge colour

// Colours the tab badges (Tasks, Alerts) in the app's accent without a custom UITabBarAppearance.
//
// On iOS 26 a custom UITabBarAppearance makes the glass tab bar lay its items out unevenly, so there the
// appearance is left alone (see Theme.applyAppearance) and the badge colour is set on the UITabBarItems here.
// SwiftUI's own .badge draws the badge and may reset the colour, so it is applied again:
//   - on every layout pass of the tab bar controller (before the frame is drawn, so no red flash), and
//   - whenever an item's badgeValue changes (key-value observing, in the same run-loop pass as the change).
//
// Put it as a .background of a tab that is loaded at launch (the first tab); it finds the UITabBarController
// that SwiftUI built through its parent chain.
struct TabBadgeTint: UIViewControllerRepresentable {
    let color: UIColor
    let text: UIColor

    func makeUIViewController(context: Context) -> TabBadgeProbe { TabBadgeProbe() }

    func updateUIViewController(_ vc: TabBadgeProbe, context: Context) {
        vc.color = color
        vc.text = text
        vc.apply()
    }
}

final class TabBadgeProbe: UIViewController {
    var color: UIColor = .systemRed
    var text: UIColor = .white
    private var observers: [NSKeyValueObservation] = []
    private var observedItems: [ObjectIdentifier] = []

    override func loadView() {
        let v = UIView()
        v.isUserInteractionEnabled = false
        view = v
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        apply()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        apply()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        apply()
    }

    func apply() {
        guard let items = tabBarController?.tabBar.items else { return }
        for item in items { paint(item) }

        // Watch each item's badge so a new count is painted straight away. Only re-created when the items change
        // (a theme switch rebuilds the whole TabView).
        let ids = items.map { ObjectIdentifier($0) }
        guard ids != observedItems else { return }
        observedItems = ids
        observers = items.map { item in
            item.observe(\.badgeValue, options: [.new]) { [weak self] item, _ in
                self?.paint(item)
            }
        }
    }

    private func paint(_ item: UITabBarItem) {
        if item.badgeColor != color { item.badgeColor = color }
        item.setBadgeTextAttributes([.foregroundColor: text], for: .normal)
        item.setBadgeTextAttributes([.foregroundColor: text], for: .selected)
    }
}


// Course identity used for the sample card in UI Preference and Dev tools
enum CoursePreviewStore {
    static let strengthKey = "ui.courseTitleStrength"
    static let defaultStrength = 1.0
    static let codeSizeKey = "ui.courseCodeSize"
    static let defaultCodeSize = 22.0
    private static let key = "ui.previewCourse"
    static let selectionKey = "dev.previewCourseSelection"
    private struct Saved: Codable { var id: Int; var fullname: String; var shortname: String? }

    static func snapshot(_ course: Course) -> Data? {
        try? JSONEncoder().encode(Saved(id: course.id, fullname: course.fullname, shortname: course.shortname))
    }

    static func remember(_ course: Course) {
        if let data = snapshot(course) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// A sample card (50% done, no photo) using the chosen course or the top course.
    static func sample(selection: Data? = nil) -> Course {
        let decoder = JSONDecoder()
        let saved = selection.flatMap { try? decoder.decode(Saved.self, from: $0) }
        let automatic = UserDefaults.standard.data(forKey: key).flatMap { try? decoder.decode(Saved.self, from: $0) }
        if let v = saved ?? automatic {
            return Course(id: v.id, fullname: v.fullname, shortname: v.shortname, progress: 50,
                          isfavourite: false, hidden: false, courseimage: nil)
        }
        return Course(id: 1, fullname: "SEM1 BICS 1306 Section 05 Digital & Embedded Systems", shortname: nil,
                      progress: 50, isfavourite: false, hidden: false, courseimage: nil)
    }
}
