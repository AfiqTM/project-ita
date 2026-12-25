import SwiftUI
import WebKit

// MARK: - Course detail (Course / Participants / Grades tabs; groups live under the Group Selection activity)

enum CourseTab: String, CaseIterable, Identifiable {
    case course = "Course", participants = "Participants", groups = "Groups", drive = "My Drive", todo = "To-Do", grades = "Grades"
    var id: String { rawValue }
}

struct CourseDetailView: View {
    let course: Course
    @EnvironmentObject var todos: TodoStore
    @EnvironmentObject var drive: DriveLibrary
    @State private var tab: CourseTab = .course
    @State private var scroll = CourseScrollModel()          // how far the Course tab has scrolled (moves the header photo);
                                                             // a reference held in @State so scrolling doesn't redraw this view
    @State private var anticipated: CourseTab?               // the tab a swipe is heading for, so the top fade starts with the swipe
    @State private var photoReady = true                     // false while pages are sliding after leaving / returning to Course
    @State private var tapped = false                       // the last tab change came from tapping a tab (pages slide the whole way)
    @State private var bottomInset: CGFloat = 0             // height of the floating bottom bar (+ home indicator)
    @State private var groupsOpened = false                 // the Groups page is built only after it has been opened once
    @State private var groupModules: [Module] = []          // the course's Group Selection activities (filled once the contents are known)
    @State private var groupTab: Bool                       // show the Groups tab: remembered per course, so the tab row never changes after the page opens
    @ObservedObject private var themes = ThemeStore.shared

    init(course: Course) {
        self.course = course
        _groupTab = State(initialValue: CourseGroups.remembered(course.id))
    }

    private var todoCount: Int { todos.count(for: course.id) }
    private var driveCount: Int { drive.files(for: course.id).count }

    // Groups only appears when the course needs a group chosen (it has a Group Selection activity);
    // My Drive / To-Do only appear when something is saved for this subject
    private var tabs: [CourseTab] {
        CourseTab.allCases.filter { t in
            switch t {
            case .groups: return groupTab
            case .drive: return driveCount > 0
            case .todo: return todoCount > 0
            default: return true
            }
        }
    }

    @ViewBuilder private func page(_ t: CourseTab) -> some View {
        switch t {
        case .course: CourseContentView(courseId: course.id, course: course, onModules: { updateGroupModules($0) }) { y in
            let v = max(0, y)
            if abs(scroll.y - v) > 0.3 { scroll.y = v }
        }
        case .participants: ParticipantsView(courseId: course.id)
        case .groups:
            if groupsOpened { CourseGroupsTab(courseId: course.id, modules: groupModules) } else { Color.clear }
        case .drive: CourseDriveTab(courseId: course.id)
        case .todo: CourseTodoTab(courseId: course.id)
        case .grades: GradesView(courseId: course.id)
        }
    }

    /// Group Selection activities of this course, taken from the contents the Course tab already downloads (no second request)
    private func updateGroupModules(_ modules: [Module]) {
        let found = modules.filter { CourseGroups.isSelection($0) && $0.uservisible != false }
        if found.map(\.id) != groupModules.map(\.id) { groupModules = found }
        // Adding or removing a pager page rebuilds the Course page (that was the lag), so the tab row only changes
        // when the answer differs from the remembered one: the first visit of a course with groups, or when the activity is gone
        if groupTab != !found.isEmpty { groupTab = !found.isEmpty }
        CourseGroups.remember(course.id, groupTab)
    }

    private var photoOn: Bool { true }      // every theme has a cover photo (the Light theme uses its own bright version)

    /// The photo is only shown while the Course tab is open, settled, and no swipe toward another tab is under way
    private var photoVisible: Bool { tab == .course && anticipated == nil && photoReady }

    var body: some View {
        ZStack(alignment: .top) {
            Theme.bg.ignoresSafeArea()
            if photoOn {
                // moves up with the Course list. It is ONE layer behind the status bar, nav bar, tab strip and page, and it
                // fades out as soon as you leave the Course tab or start a swipe (so pages never slide over a half-visible
                // photo), and fades back in once the Course tab has settled
                CourseBackdrop(scroll: scroll)
                    .opacity(photoVisible ? 1 : 0)
                    .animation(.easeOut(duration: photoVisible ? 0.25 : 0.14), value: photoVisible)
            }
            content
        }
        // measure the floating bottom bar, so the pages can run underneath it (no black band) and still scroll clear of it
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { bottomInset = g.safeAreaInsets.bottom }
                    .onChange(of: g.safeAreaInsets.bottom) { v in bottomInset = v }
            }
        }
        // the photo shows through the navigation bar and the tab strip while the Course tab is at the top; the bar's own
        // background is always hidden, so everything up there fades together with the photo
        .toolbarBackground(Visibility.hidden, for: .navigationBar)
        .navigationTitle(course.prettyShort ?? course.prettyFull)
        .navigationBarTitleDisplayMode(.inline)
        .notebookBack(topFade: false)
        // the open tab goes away when its last item is removed
        .onChange(of: tabs) { new in if !new.contains(tab) { tab = .course } }
        // the Groups page only starts loading once it is opened (or a swipe heads for it): it fetches the whole participant list
        .onChange(of: anticipated) { a in if a == .groups { groupsOpened = true } }
        .onChange(of: tab) { t in
            if t == .groups { groupsOpened = true }
            anticipated = nil
            if t != .course {
                photoReady = false                      // gone at once when leaving Course
            } else if tapped {
                // a tap from a far tab slides through the pages in between: bring the photo back once Course has arrived
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if tab == .course { photoReady = true } }
            } else {
                photoReady = true                       // a swipe only changes the tab once the page has settled
            }
            tapped = false
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 26) {
                    ForEach(tabs) { t in
                        Button { tapped = (t != tab); withAnimation(.easeInOut(duration: 0.25)) { tab = t } } label: {
                            HStack(spacing: 6) {
                                Text(t.rawValue)
                                    .fontWeight(tab == t ? .semibold : .regular)
                                    .foregroundColor(tab == t ? Theme.accent : Theme.muted)
                                    .rocks(17)
                                if t == .todo {
                                    Text("\(todoCount)")
                                        .font(Theme.font(.caption2).weight(.bold)).foregroundColor(Theme.onAccent)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Theme.accent).clipShape(Capsule())
                                }
                            }
                        }
                        .id(t)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .noTopEdgeEffect(photoOn)
            // keep the selected tab visible when swiping between pages
            .onChange(of: tab) { t in withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(t, anchor: .center) } }
            }

            // Swipe right-to-left for the next tab, left-to-right for the previous one.
            // On the first tab (Course) a left-to-right swipe from the screen edge still goes back.
            TabView(selection: $tab) {
                ForEach(tabs) { t in
                    page(t)
                        // keep the last row reachable above the floating bar now that the pages extend under it
                        .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: bottomInset) }
                        .background(t == .course ? Color.clear : Theme.bg)
                        // the list fades out under the tab strip instead of being cut off by a hard edge there
                        .mask(alignment: .top) { TopFadeMask() }
                        .tag(t)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // let the pages run under the floating bottom bar instead of stopping above it (that left a black band behind it)
            .ignoresSafeArea(.container, edges: .bottom)
            // start the top fade as soon as a swipe heads for another tab, not once the page has settled
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { v in
                        guard abs(v.translation.width) > abs(v.translation.height),
                              let i = tabs.firstIndex(of: tab) else { return }
                        let j = v.translation.width < 0 ? i + 1 : i - 1
                        guard tabs.indices.contains(j), anticipated != tabs[j] else { return }
                        anticipated = tabs[j]
                    }
                    .onEnded { _ in
                        // the page change itself clears this; if the swipe was cancelled, put the top area back
                        let at = tab
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if tab == at { anticipated = nil } }
                    }
            )
        }
    }
}

/// Soft top edge for a page: transparent at the very top, solid after `height` points
struct TopFadeMask: View {
    var height: CGFloat = 28
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: Color.black.opacity(0.35), location: 0.45),
                .init(color: .black, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: height)
            Color.black
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

struct CourseContentView: View {
    let courseId: Int
    var course: Course? = nil
    var onModules: ([Module]) -> Void = { _ in }       // every activity of the course (the parent looks for Group Selection)
    var onScroll: (CGFloat) -> Void = { _ in }
    @EnvironmentObject var app: AppState
    @State private var sections: [CourseSection] = []
    @State private var loading = true
    @State private var error: String?
    @State private var box = CourseScrollBox()      // last scroll position (a plain reference: no redraw while scrolling)

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 22) {
                if let course { CourseHeaderView(course: course) }
                if let error { Text(error).font(Theme.font(.footnote)).foregroundColor(Theme.muted) }
                ForEach(sections.filter { !$0.modules.isEmpty || !$0.name.isEmpty }) { s in
                    SectionCard(courseId: courseId, section: s)
                }
                if loading { ProgressView().tint(Theme.accent) }
            }
            .padding(16)
            // reads the list's real contentOffset (a preference key silently stops reporting inside the paged TabView)
            .background(CourseScrollProbe(
                onChange: { y in
                    guard abs(y - box.y) > 0.3 else { return }
                    box.y = y
                    onScroll(y)
                },
                onDetach: { box.y = 0; onScroll(0) }
            ))
        }
        // coming back to this page (from another tab): put the photo where the list really is
        .onAppear { onScroll(box.y) }
        .noTopEdgeEffect(course != nil)
        .refreshable { await load() }
        .task {
            await OfflineCache.paintFromCache { await load() }
            await load()
        }
        .onReceive(NotificationCenter.default.publisher(for: .offlineBackOnline)) { _ in Task { await load() } }
        .onFreshData { await load() }
    }

    private func load() async {
        do {
            sections = try await MoodleAPI.shared.call("core_course_get_contents", ["courseid": courseId])
            let mods = sections.flatMap(\.modules)
            onModules(mods)
            if let uid = app.site?.userid, uid > 0 {
                AttendancePreloader.shared.warm(modules: mods, courseId: courseId, userid: uid)
            }
            if mods.contains(where: { $0.modname == "assign" }) {
                Task { await ActivityCache.shared.warmAssigns(courseId: courseId) }
            }
            if mods.contains(where: { $0.modname == "quiz" }) {
                Task { await ActivityCache.shared.warmQuizzes(courseId: courseId) }
            }
        } catch {
            if !(error is CancellationError) { self.error = error.localizedDescription }
        }
        loading = false
    }
}

struct SectionCard: View {
    let courseId: Int
    let section: CourseSection
    @State private var open = true

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                    open.toggle()
                }
            } label: {
                HStack {
                    Text(section.name.isEmpty ? "General" : section.name)
                        .fontWeight(.semibold).foregroundColor(Theme.txt)
                        .rocks(20)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(open ? 180 : 0))
                        .foregroundColor(Theme.accent)
                }
                .padding(14)
                .background(Theme.titleBar)
            }
            if open {
                VStack(spacing: 0) {
                    ForEach(section.modules.filter { $0.uservisible != false }) { m in
                        ModuleRow(courseId: courseId, module: m)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipped()
        .glowCard()
    }
}

struct ModuleRow: View {
    let courseId: Int
    let module: Module

    private var icon: String {
        switch module.modname {
        case "assign": return "square.and.pencil"
        case "forum": return "bubble.left.and.bubble.right"
        case "resource": return "doc"
        case "folder": return "folder"
        case "url": return "link"
        case "quiz": return "questionmark.circle"
        case "page": return "doc.text"
        case "attendance": return "checkmark.circle"
        case "choicegroup", "groupselect": return "person.3"
        default: return "square.grid.2x2"
        }
    }

    private var web: some View {
        WebActivityView(url: URL(string: module.url ?? "") ?? Site.url, title: module.name)
    }

    @ViewBuilder var destination: some View {
        switch module.modname {
        case "page":
            PageModuleView(courseId: courseId, module: module)
        case "forum":
            ForumView(forumId: module.instance ?? 0, title: module.name)
        case "assign":
            AssignmentView(courseId: courseId, module: module)
        case "quiz":
            QuizView(courseId: courseId, module: module)
        case "attendance":
            AttendanceView(module: module, courseId: courseId)
        case "choicegroup", "groupselect":
            GroupChoiceView(courseId: courseId, module: module)
        case "folder":
            FolderView(module: module)
        case "resource":
            if let f = module.contents?.first?.fileurl, let u = MoodleAPI.shared.fileURL(f) {
                FileViewer(url: u, title: module.name, modified: module.contents?.first?.timemodified)
            } else { web }
        default:
            if (module.url ?? "").contains("groupselect") {
                GroupChoiceView(courseId: courseId, module: module)
            } else { web }
        }
    }

    var body: some View {
        if module.modname == "label" {
            if let d = module.description?.linkedText, !d.characters.isEmpty {
                Text(d).font(Theme.read(.subheadline)).foregroundColor(Theme.muted)
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            NavigationLink { destination } label: {
                HStack(spacing: 12) {
                    Image(systemName: icon).foregroundColor(Theme.accent).frame(width: 24)
                    Text(module.name).foregroundColor(Theme.txt).multilineTextAlignment(.leading)
                    Spacer()
                    if module.modname == "resource" { FileStateIcon(file: module.contents?.first) }
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fileDownloadMenu(module.modname == "resource" ? module.contents?.first : nil)   // press and hold: Download
        }
    }
}

// MARK: - Files / folders

struct FolderView: View {
    let module: Module
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(module.contents ?? []) { c in
                    if let f = c.fileurl, let u = MoodleAPI.shared.fileURL(f) {
                        NavigationLink { FileViewer(url: u, title: c.filename ?? "File", modified: c.timemodified) } label: {
                            HStack {
                                Image(systemName: "doc").foregroundColor(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.filename ?? "File").foregroundColor(Theme.txt)
                                    Text(fmt(c.timemodified, time: false)).font(Theme.font(.caption)).foregroundColor(Theme.muted)
                                }
                                Spacer()
                                FileStateIcon(file: c)
                            }
                            .padding(14)
                        }
                        .buttonStyle(.plain)
                        .fileDownloadMenu(c)
                    }
                }
            }
            .glowCard().padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader(module.name)
        .notebookBack()
    }
}

struct FileViewer: View {
    let url: URL
    let title: String
    /// The site's last-modified time of this file (when known), so a saved copy is only used online if it is current
    var modified: Int? = nil
    @ObservedObject private var files = OfflineFileStore.shared
    @State private var shareItem: ShareableFile?
    @State private var preparing = false
    @State private var shareFailed = false

    var body: some View {
        Group {
            // downloaded copy: used with no internet (and online when it is the current version)
            if let local = files.localURL(for: url, modified: modified) {
                QuickLookView(url: local).ignoresSafeArea(edges: .bottom)
            } else {
                // reaches the bottom edge of the screen (it stopped at the tab bar, which looked cut off); the extra room lets the
                // last lines scroll up clear of the tab bar
                WebView(url: url, theme: false, bottomInset: 72).ignoresSafeArea(edges: .bottom)
            }
        }
            .background(Theme.bg.ignoresSafeArea())
            .appHeader(title)
            .notebookBack(topFade: false)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if preparing {
                        ProgressView().tint(Theme.accent)
                    } else {
                        Button { Task { await prepareShare() } } label: { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Share")
                    }
                }
            }
            .sheet(item: $shareItem) { item in FileShareSheet(url: item.url).ignoresSafeArea() }
            .alert("Couldn't prepare the file", isPresented: $shareFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Check your connection and try again.")
            }
    }

    private func prepareShare() async {
        preparing = true
        defer { preparing = false }
        do {
            let f = try await FileSharePrep.prepare(url: url, title: title, modified: modified)
            shareItem = ShareableFile(url: f)
        } catch {
            if !(error is CancellationError) { shareFailed = true }
        }
    }
}

// MARK: - Forums

struct ForumView: View {
    let forumId: Int
    let title: String
    @State private var items: [Discussion] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                if let error { Text(error).font(Theme.font(.footnote)).foregroundColor(Theme.muted) }
                ForEach(items) { d in
                    let preview = (d.message ?? "").linkedText
                    let hasLinks = preview.runs.contains { $0.link != nil }
                    VStack(alignment: .leading, spacing: 6) {
                        NavigationLink { PostsView(discussionId: d.discussion, title: d.name ?? d.subject ?? title) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(d.name ?? d.subject ?? "Discussion")
                                    .fontWeight(.semibold).foregroundColor(Theme.txt).multilineTextAlignment(.leading)
                                Text("\(d.userfullname ?? "") · \(fmt(d.created, time: false))")
                                    .font(Theme.font(.caption)).foregroundColor(Theme.muted)
                                if !hasLinks, !preview.characters.isEmpty {
                                    Text(preview).font(Theme.read(.subheadline)).foregroundColor(Theme.muted).lineLimit(4)
                                        .multilineTextAlignment(.leading)
                                }
                                if let r = d.numreplies, r > 0 {
                                    Text("\(r) replies").font(Theme.font(.caption)).foregroundColor(Theme.accent)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if hasLinks {
                            Text(preview).font(Theme.read(.subheadline)).foregroundColor(Theme.muted).lineLimit(4)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .glowCard(radius: 12)
                }
                if loading { ProgressView().tint(Theme.accent) }
                else if items.isEmpty && error == nil { Text("No discussions yet.").foregroundColor(Theme.muted) }
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader(title)
        .notebookBack()
        .refreshable { await load() }
        .task {
            await OfflineCache.paintFromCache { await load() }
            await load()
        }
        .onReceive(NotificationCenter.default.publisher(for: .offlineBackOnline)) { _ in Task { await load() } }
        .onFreshData { await load() }
    }

    private func load() async {
        do {
            let r: DiscResp = try await MoodleAPI.shared.call(
                "mod_forum_get_forum_discussions", ["forumid": forumId, "perpage": 50])
            items = r.discussions
        } catch {
            if !(error is CancellationError) { self.error = error.localizedDescription }
        }
        loading = false
    }
}

struct PostsView: View {
    let discussionId: Int
    let title: String
    @State private var posts: [Post] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                if let error { Text(error).font(Theme.font(.footnote)).foregroundColor(Theme.muted) }
                ForEach(posts) { p in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(p.subject ?? "").fontWeight(.semibold).foregroundColor(Theme.txt)
                        Text("\(p.author?.fullname ?? "") · \(fmt(p.timecreated))")
                            .font(Theme.font(.caption)).foregroundColor(Theme.muted)
                        Text((p.message ?? "").linkedText).foregroundColor(Theme.txt)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .glowCard(radius: 12)
                }
                if loading { ProgressView().tint(Theme.accent) }
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader(title)
        .notebookBack()
        .task {
            await OfflineCache.paintFromCache { await load() }
            await load()
        }
        .onReceive(NotificationCenter.default.publisher(for: .offlineBackOnline)) { _ in Task { await load() } }
        .onFreshData { await load() }
    }

    private func load() async {
        do {
            let r: PostsResp = try await MoodleAPI.shared.call(
                "mod_forum_get_discussion_posts", ["discussionid": discussionId])
            posts = r.posts
        } catch {
            if !(error is CancellationError) { self.error = error.localizedDescription }
        }
        loading = false
    }
}

// MARK: - Grades

struct GradesView: View {
    let courseId: Int
    @EnvironmentObject var app: AppState
    @State private var items: [GradeItem] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                CamsCalculatorCard(courseId: courseId)
                VStack(spacing: 0) {
                if let error { Text(error).font(Theme.font(.footnote)).foregroundColor(Theme.muted).padding() }
                ForEach(items) { g in
                    HStack(alignment: .top) {
                        Text(g.itemname ?? "Course total").foregroundColor(Theme.txt)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(g.gradeformatted ?? "-").foregroundColor(Theme.accent).fontWeight(.semibold)
                            if let r = g.rangeformatted { Text(r).font(Theme.font(.caption)).foregroundColor(Theme.muted) }
                        }
                    }
                    .padding(14)
                    .overlay(Rectangle().fill(Theme.line).frame(height: g.id == items.last?.id ? 0 : 1), alignment: .bottom)
                }
                if loading { ProgressView().tint(Theme.accent).padding() }
                }
                .glowCard()
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneButton()
        .task {
            await OfflineCache.paintFromCache { await load() }
            await load()
        }
        .onReceive(NotificationCenter.default.publisher(for: .offlineBackOnline)) { _ in Task { await load() } }
        .onFreshData { await load() }
    }

    private func load() async {
        do {
            let r: GradesResp = try await MoodleAPI.shared.call(
                "gradereport_user_get_grade_items",
                ["courseid": courseId, "userid": app.site?.userid ?? 0])
            items = r.usergrades.first?.gradeitems ?? []
        } catch {
            if !(error is CancellationError) { self.error = error.localizedDescription }
        }
        loading = false
    }
}

// MARK: - Participants

struct ParticipantsView: View {
    let courseId: Int
    @State private var people: [Person] = []
    @State private var query = ""
    @State private var loading = true
    @State private var error: String?

    private var shown: [Person] {
        let p = people.sorted { $0.fullname < $1.fullname }
        return query.isEmpty ? p : p.filter { $0.fullname.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                TextField("Search participants", text: $query)
                    .foregroundColor(Theme.txt).padding(12)
                    .background(Theme.surface).clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                if let error { Text(error).font(Theme.font(.footnote)).foregroundColor(Theme.muted) }
                VStack(spacing: 0) {
                    ForEach(shown) { p in
                        NavigationLink {
                            UserProfileView(userid: p.id, courseId: courseId, name: p.fullname,
                                            imageURL: p.profileimageurlsmall)
                        } label: {
                            HStack(spacing: 12) {
                                ProfilePhoto(name: p.fullname, urls: [p.profileimageurlsmall, p.profileimageurl], size: 34, sizeKey: "f1", outline: false)
                                Text(p.fullname).foregroundColor(Theme.txt)
                                Spacer()
                                Image(systemName: "chevron.right").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                            }
                            .padding(12)
                            .contentShape(Rectangle())
                            .overlay(Rectangle().fill(Theme.line).frame(height: p.id == shown.last?.id ? 0 : 1), alignment: .bottom)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .glowCard()
                if loading { ProgressView().tint(Theme.accent) }
            }
            .padding(16)
        }
        .task {
            do {
                people = try await MoodleAPI.shared.call("core_enrol_get_enrolled_users", ["courseid": courseId])
                people = await ProfileImages.upgraded(people)    // pictures the participant list left out
            }
            catch {
                if !(error is CancellationError) {
                    self.error = "Participant list isn't available for this course (\(error.localizedDescription))"
                }
            }
            loading = false
        }
    }
}

// MARK: - Web (any other activity: quizzes, pages, attendance, ...)

struct WebView: UIViewRepresentable {
    let url: URL
    var theme = false   // pages are shown as the normal site (no injected dark theme)
    /// Extra scroll room at the bottom, on top of the system's own (the home indicator)
    var bottomInset: CGFloat = 0

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        if theme {
            cfg.userContentController.addUserScript(
                WKUserScript(source: WebTheme.js, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        let w = WKWebView(frame: .zero, configuration: cfg)
        if bottomInset > 0 {
            w.scrollView.contentInset.bottom = bottomInset
            w.scrollView.verticalScrollIndicatorInsets.bottom = bottomInset
        }
        w.load(URLRequest(url: url))
        return w
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct WebActivityView: View {
    let url: URL
    let title: String
    @EnvironmentObject var app: AppState
    @State private var resolved: URL?

    var body: some View {
        Group {
            if let r = resolved { WebView(url: r) }
            else { ProgressView().tint(Theme.accent).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader(title)
        .notebookBack(topFade: false)
        .task {
            resolved = await MoodleAPI.shared.autologin(url, userid: app.site?.userid ?? 0)
        }
    }
}


// MARK: - Open any activity by its id (used by Alerts: announcements, assignments, ...)

private struct CMResp: Decodable { let cm: CMInfo }
private struct CMInfo: Decodable { let id: Int; let course: Int }

struct ModuleLoaderView: View {
    let cmid: Int
    let url: URL?
    let title: String
    @State private var found: (course: Int, module: Module)?
    @State private var failed = false

    var body: some View {
        Group {
            if let f = found {
                ModuleRow(courseId: f.course, module: f.module).destination
            } else if failed {
                WebActivityView(url: url ?? Site.url, title: title)   // last resort
            } else {
                ProgressView().tint(Theme.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.bg.ignoresSafeArea())
                    .appHeader(title)
            }
        }
        .task {
            do {
                let r: CMResp = try await MoodleAPI.shared.call("core_course_get_course_module", ["cmid": cmid])
                let sections: [CourseSection] = try await MoodleAPI.shared.call(
                    "core_course_get_contents",
                    ["courseid": r.cm.course, "options": [["name": "cmid", "value": cmid]]])
                if let m = sections.flatMap({ $0.modules }).first(where: { $0.id == cmid }) {
                    found = (r.cm.course, m)
                } else { failed = true }
            } catch {
                if !(error is CancellationError) { failed = true }
            }
        }
    }
}

// MARK: - Page activity (announcements are usually Pages) shown inside the app

private struct PagesResp: Decodable { let pages: [PageInfo] }
private struct PageInfo: Decodable { let coursemodule: Int?; let content: String? }

enum PageBlock { case text(AttributedString), image(URL) }

struct PageModuleView: View {
    let courseId: Int
    let module: Module
    @State private var blocks: [PageBlock]?
    @State private var html = ""
    @State private var loading = true
    @State private var openFile: URL?

    /// Files attached to the page that aren't already shown or linked inside the text
    private var attachments: [ModContent] {
        (module.contents ?? []).filter { c in
            guard let n = c.filename, c.fileurl != nil, n.lowercased() != "index.html" else { return false }
            return !html.contains(n) && !html.contains(n.replacingOccurrences(of: " ", with: "%20"))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(module.name)
                        .fontWeight(.semibold).foregroundColor(Theme.txt)
                        .multilineTextAlignment(.leading)
                    Rectangle().fill(Theme.line).frame(height: 1)
                    if let blocks {
                        ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                            switch b {
                            case .text(let t):
                                Text(t).font(Theme.read(.subheadline)).lineSpacing(3)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            case .image(let u):
                                NavigationLink { FileViewer(url: u, title: "Image") } label: {
                                    AsyncImage(url: u) { phase in
                                        switch phase {
                                        case .success(let img): img.resizable().scaledToFit()
                                        case .failure: Label("Image couldn't load", systemImage: "photo")
                                                .font(Theme.font(.footnote)).foregroundColor(Theme.muted)
                                        default: ProgressView().tint(Theme.accent).frame(height: 120)
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else if loading {
                        ProgressView().tint(Theme.accent).frame(maxWidth: .infinity)
                    } else {
                        Text("Couldn't load this page.").font(Theme.font(.footnote)).foregroundColor(Theme.muted)
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .glowCard(radius: 12)

                if !attachments.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Attachments").font(Theme.font(.caption).weight(.medium)).foregroundColor(Theme.muted)
                            .padding(14)
                        ForEach(attachments) { c in
                            if let f = c.fileurl, let u = MoodleAPI.shared.fileURL(f) {
                                NavigationLink { FileViewer(url: u, title: c.filename ?? "File", modified: c.timemodified) } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "paperclip").foregroundColor(Theme.accent)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(c.filename ?? "File").foregroundColor(Theme.txt)
                                                .multilineTextAlignment(.leading)
                                            if let sz = c.filesize, sz > 0 {
                                                Text(ByteCountFormatter.string(fromByteCount: Int64(sz), countStyle: .file))
                                                    .font(Theme.font(.caption)).foregroundColor(Theme.muted)
                                            }
                                        }
                                        Spacer()
                                        FileStateIcon(file: c)
                                        Image(systemName: "chevron.right").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                                    }
                                    .padding(14)
                                    .contentShape(Rectangle())
                                    .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .top)
                                }
                                .buttonStyle(.plain)
                                .fileDownloadMenu(c)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glowCard(radius: 12)
                }
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .appHeader(module.name)
        .notebookBack()
        // links to files on the site open in the app's viewer; other links go to Safari
        .environment(\.openURL, OpenURLAction { url in
            if AppLinks.isSiteFile(url) { openFile = url; return .handled }
            return .systemAction
        })
        .navigationDestination(isPresented: Binding(get: { openFile != nil },
                                                    set: { if !$0 { openFile = nil } })) {
            if let u = openFile { FileViewer(url: u, title: u.lastPathComponent.removingPercentEncoding ?? "File") }
        }
        .task {
            if let r: PagesResp = try? await MoodleAPI.shared.call(
                "mod_page_get_pages_by_courses", ["courseids": [courseId]]),
               let h = r.pages.first(where: { $0.coursemodule == module.id })?.content {
                html = h
                blocks = HTMLText.blocks(h)
            }
            loading = false
        }
    }
}

/// Turns Moodle HTML into styled text that matches the app (bold, italics, bullets, tappable links).
enum HTMLText {
    static func blocks(_ html: String) -> [PageBlock] {
        var out = AttributedString()
        var blocks: [PageBlock] = []
        var bold = 0, italic = 0
        var link: URL?
        var newlines = 2            // pretend we start after a blank line so nothing leads with spaces
        var pendingSpace = false

        func flush() {
            while let last = out.characters.last, last == "\n" || last == " " { out.characters.removeLast() }
            AppLinks.detect(in: &out, color: Theme.accent)
            if !out.characters.isEmpty { blocks.append(.text(out)) }
            out = AttributedString()
            newlines = 2
            pendingSpace = false
        }
        func newline(_ n: Int) {
            guard newlines < n else { return }
            out += AttributedString(String(repeating: "\n", count: n - newlines))
            newlines = n
            pendingSpace = false
        }
        func add(_ s: String) {
            var a = AttributedString(s)
            var f = Theme.read(.subheadline, bold: bold > 0)
            if italic > 0 { f = f.italic() }
            a.font = f
            a.foregroundColor = Theme.txt
            if let link { a.link = link; a.foregroundColor = Theme.accent; a.underlineStyle = .single }
            out += a
            newlines = 0
        }

        guard let re = try? NSRegularExpression(pattern: "<[^>]+>|[^<]+") else { return [.text(html.linkedText)] }
        let ns = html as NSString
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tok = ns.substring(with: m.range)
            if tok.hasPrefix("<") {
                let t = tok.lowercased()
                let name = t.drop(while: { $0 == "<" || $0 == "/" }).prefix(while: { $0.isLetter || $0.isNumber })
                let closing = t.hasPrefix("</")
                switch name {
                case "br": newline(1)
                case "p", "div", "ul", "ol", "blockquote", "table": if closing { newline(2) } else { newline(1) }
                case "li": if closing { newline(1) } else { newline(1); add("•  ") }
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    if closing { bold = max(bold - 1, 0); newline(2) } else { newline(2); bold += 1 }
                case "strong", "b": bold = closing ? max(bold - 1, 0) : bold + 1
                case "em", "i": italic = closing ? max(italic - 1, 0) : italic + 1
                case "a":
                    if closing { link = nil }
                    else { link = AppLinks.attribute("href", in: tok).flatMap(AppLinks.resolve) }
                case "img":
                    if let u = AppLinks.attribute("src", in: tok).flatMap(AppLinks.resolve) {
                        flush()
                        blocks.append(.image(u))
                    }
                case "iframe":
                    if !closing, let u = AppLinks.attribute("src", in: tok).flatMap(AppLinks.resolve) {
                        let saved = link
                        newline(1); link = u; add("\u{25B6}  Open embedded content"); link = saved; newline(1)
                    }
                case "tr": if closing { newline(1) }
                case "td", "th": if closing { pendingSpace = true }
                default: break
                }
            } else {
                // HTML collapses whitespace; keep a single space between words
                var s = tok.decodedEntities.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                if newlines > 0 { s = String(s.drop(while: { $0 == " " })) }
                if s.isEmpty { continue }
                if pendingSpace && newlines == 0 { s = " " + s }
                pendingSpace = false
                add(s)
            }
        }
        flush()
        return blocks
    }
}
