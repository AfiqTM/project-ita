import SwiftUI
import PhotosUI

// MARK: - Helpers

private func clockText(_ min: Int?) -> String? { min.map { AutoAttParse.clock($0) } }

private func dayText(_ d: Date) -> String {
    let cal = Calendar.current
    if cal.isDateInToday(d) { return "Today" }
    if cal.isDateInTomorrow(d) { return "Tomorrow" }
    if cal.isDateInYesterday(d) { return "Yesterday" }
    let f = DateFormatter()
    f.dateFormat = cal.isDate(d, equalTo: Date(), toGranularity: .year) ? "EEE, d MMM" : "EEE, d MMM yyyy"
    return f.string(from: d)
}

private func minutesToDate(_ m: Int, on day: Date = Date()) -> Date {
    Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day) ?? day
}

private func dateToMinutes(_ d: Date) -> Int {
    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
    return (c.hour ?? 0) * 60 + (c.minute ?? 0)
}

private extension View {
    func dailyBox(focused: Bool = false) -> some View {
        self.padding(12)
            .background(Theme.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(focused ? Theme.accent : Theme.line, lineWidth: 1))
    }
}

// MARK: - Page container: Noticeboard (left)  <-  swipe left to right  ->  My courses (right)

struct CoursesHome: View {
    @EnvironmentObject var catalog: CourseCatalog
    @ObservedObject private var store = DailyInfoStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var page = 1            // 0 = Noticeboard (left), 1 = My courses (right, home)

    @StateObject private var pager = CoursesPager()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func pageSwipe(for index: Int) -> CoursesPageSwipe {
        CoursesPageSwipe(pager: pager, index: index, activePage: page, ended: { speed in
            let projected = pager.dragPosition - speed * 0.18
            settle(on: projected < 0.5 ? 0 : 1, velocity: -speed)
        }, cancelled: { settle(on: page) })
    }

    private func settle(on target: Int, velocity: CGFloat = 0) {
        pager.settle(to: target, velocity: velocity, animated: !reduceMotion)
        page = target
    }

    private let tabBarClearance: CGFloat = 96

    private var windowHeight: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }?.bounds.height
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen.bounds.height   // no key window yet at launch
            ?? 0
    }

    private var windowTopInset: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }?.safeAreaInsets.top ?? 0
    }

    var body: some View {
        Group {
            if ThemeStore.shared.theme == .cards {
                // Cards theme: a right swipe belongs to the deck.
                GeometryReader { geo in
                    let top = windowTopInset > 0 ? windowTopInset : geo.safeAreaInsets.top
                    CoursesView()
                        .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: top) }
                        .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: tabBarClearance) }
                        .ignoresSafeArea(.container, edges: [.top, .bottom])
                        .frame(width: geo.size.width, height: max(geo.size.height, windowHeight), alignment: .top)
                }
                .ignoresSafeArea(.container, edges: [.top, .bottom])
            } else {
                // Both vertical scroll views inherit the same safe area as the other root tabs.
                // Only their horizontal positions change when swiping to the Noticeboard.
                ZStack {
                    DailyInfoView(pageSwipe: pageSwipe(for: 0))
                        .allowsHitTesting(page == 0)
                        .accessibilityHidden(page != 0)
                        .accessibilityAction(named: "Show courses") { settle(on: 1) }
                    CoursesView(pageSwipe: pageSwipe(for: 1))
                        .allowsHitTesting(page == 1)
                        .accessibilityHidden(page != 1)
                        .accessibilityAction(named: "Show Noticeboard") { settle(on: 0) }
                }
                .background(TabBarFollower(pager: pager))
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .background(Theme.bg.ignoresSafeArea())
        .onChange(of: page) { new in
            guard new == 1 else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                if page == 1 { store.markAllSeen() }
            }
        }
        .task {
            await catalog.loadIfNeeded()
            await store.scan(courses: catalog.coursesWithPast)
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            Task { await store.scan(courses: catalog.coursesWithPast) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .offlineBackOnline)) { _ in
            Task { await store.scan(courses: catalog.coursesWithPast) }   // automatic: off while DailyInfoStore.autoScan is false
        }
    }
}

extension View {
    @ViewBuilder func noBottomEdgeEffect() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { self.scrollEdgeEffectHidden(true, for: .bottom) } else { self }
        #else
        self
        #endif
    }
}

// MARK: - Noticeboard screen

struct DailyInfoView: View {
    var pageSwipe: CoursesPageSwipe? = nil
    @EnvironmentObject var catalog: CourseCatalog
    @EnvironmentObject var app: AppState
    @AppStorage(DevMode.key) private var devOn = false
    @ObservedObject private var store = DailyInfoStore.shared
    @State private var kindFilter: DailyKind?
    @Namespace private var segmentNS
    @State private var courseFilter: Int?
    @State private var showPast = false
    @State private var showRemoved = false
    @State private var editing: DailyEntry?
    @State private var showAdd = false
    @State private var highlight: Set<String> = []
    @State private var showGuide = false
    @State private var photo: PhotosPickerItem?
    @State private var showPhotos = false
    @State private var reading = false
    @State private var readResult: String?
    @State private var fading: Set<String> = []       // rows that are fading out (first step of removing one)
    @State private var collapsing: Set<String> = []   // rows that are closing up (second step), just before they leave the list

    private var visible: [DailyEntry] {
        store.entries.filter { e in
            (showRemoved ? e.hidden == true : e.hidden != true)
                && (kindFilter == nil || e.kind == kindFilter)
                && (courseFilter == nil || e.courseId == courseFilter)
                && (showRemoved || e.isPast() == showPast)
        }
    }

    private var groups: [(title: String, items: [DailyEntry])] {
        let cal = Calendar.current
        var dict: [Date: [DailyEntry]] = [:]
        var undated: [DailyEntry] = []
        for e in visible {
            if let d = e.relevantDate { dict[cal.startOfDay(for: d), default: []].append(e) } else { undated.append(e) }
        }
        let days = dict.keys.sorted { showPast ? $0 > $1 : $0 < $1 }
        var out = days.map { d in
            (title: dayText(d), items: dict[d]!.sorted { ($0.startMin ?? 0) < ($1.startMin ?? 0) })
        }
        if !undated.isEmpty { out.append((title: "No date", items: undated.sorted { $0.postedAt > $1.postedAt })) }
        return out
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                DailyToolsRow()
                filters
                if let n = store.scanNote {
                    Text(n).font(Theme.font(.footnote)).foregroundColor(Theme.muted)
                }
                // One block for all the days, each day carrying its own 16 pt gap, so a day that closes up takes its gap with it
                // and nothing pops when it finally leaves the list
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(groups, id: \.title) { g in
                        let dayGone = g.items.allSatisfy { collapsing.contains($0.id) }
                        let dayFading = g.items.allSatisfy { fading.contains($0.id) }
                        Collapsible(collapsed: dayGone, clip: false) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(g.title).font(Theme.font(.subheadline).weight(.semibold)).foregroundColor(Theme.muted)
                                VStack(spacing: 0) {
                                    ForEach(g.items) { e in
                                        // a day that is going closes as one piece; otherwise just this row closes
                                        Collapsible(collapsed: collapsing.contains(e.id) && !dayGone, clip: true) {
                                            DailyRow(entry: e, isNew: highlight.contains(e.id), showLine: e.id != g.items.last?.id)
                                                .opacity(fading.contains(e.id) ? 0 : 1)
                                                .onTapGesture { editing = e }
                                                .contextMenu { menu(e) }
                                        }
                                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                                    }
                                }
                                .glowCard(radius: 12)
                            }
                            .padding(.bottom, 16)
                            // the last entry of a day takes the day's heading and card with it
                            .opacity(dayFading ? 0 : 1)
                        }
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                    }
                }
                if devOn && DevMode.allowed(app.site?.fullname) { DevLogCard(channel: .ai) }
                if visible.isEmpty { emptyState.padding(.top, -16).transition(.opacity) }   // -16: the empty block above still has its gap
                Spacer(minLength: 110)
            }
            .padding(16)
            .background(pageSwipe)
            // every add / remove / restore / filter change moves the list the same way, whoever made the change
            .animation(.easeInOut(duration: 0.35), value: visible.map(\.id))
        }
        .background { if pageSwipe == nil { Theme.bg.ignoresSafeArea() } }
        .noBottomEdgeEffect()
        .refreshable { await store.scan(courses: catalog.coursesWithPast, force: true) }
        .sheet(isPresented: $showAdd) { DailyEditSheet() }
        .sheet(isPresented: $showGuide) { DailyBackTapGuide() }
        .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
        .onChange(of: photo) { item in
            guard let item else { return }
            reading = true
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                let r = await DailyCapture.process(imageData: data, text: nil)
                reading = false
                photo = nil
                readResult = r.message
            }
        }
        .alert("Noticeboard", isPresented: Binding(get: { readResult != nil }, set: { if !$0 { readResult = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(readResult ?? "") }
        .sheet(item: $editing) { DailyEditSheet(existing: $0) }
        .task {
            await catalog.loadIfNeeded()
            highlight = store.unseenIDs
        }
    }

    // MARK: pieces

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Noticeboard").font(Theme.font(.largeTitle).weight(.bold)).foregroundColor(Theme.txt)
                Text("Class changes and notices")
                    .font(Theme.font(.footnote)).foregroundColor(Theme.muted)
            }
            Spacer()
            if store.scanning || reading { ProgressView().tint(Theme.accent) }
            else {
                Button { Task { await store.scan(courses: catalog.coursesWithPast, force: true) } } label: {
                    Image(systemName: "arrow.clockwise").foregroundColor(Theme.accent)
                }
            }
            Menu {
                Button { showAdd = true } label: { Label("Add by hand", systemImage: "square.and.pencil") }
                Button { showPhotos = true } label: { Label("Read a screenshot", systemImage: "photo") }
                Button { showGuide = true } label: { Label("Send with Back Tap", systemImage: "hand.tap") }
            } label: {
                Image(systemName: "plus").font(Theme.font(.body).weight(.bold))
                    .foregroundColor(Theme.onAccent)
                    .frame(width: 34, height: 34).background(Theme.accent).clipShape(Circle())
            }
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    pill("All", icon: nil, on: kindFilter == nil) {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) { kindFilter = nil }
                    }
                    ForEach(DailyKind.shown) { k in
                        pill(k.title, icon: k.icon, on: kindFilter == k) {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) { kindFilter = (kindFilter == k ? nil : k) }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .animation(.spring(response: 0.26, dampingFraction: 0.86), value: kindFilter)
            }
            .padding(.horizontal, -16)
            HStack(spacing: 10) {
                segment("Upcoming", on: !showPast && !showRemoved) {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) { showPast = false; showRemoved = false }
                }
                segment("Past", on: showPast && !showRemoved) {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) { showPast = true; showRemoved = false }
                }
                segment("Removed", on: showRemoved) {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) { showRemoved = true }
                }
                Spacer()
                Menu {
                    Button("All subjects") { courseFilter = nil }
                    ForEach(catalog.coursesWithPast) { c in
                        Button { courseFilter = c.id } label: {
                            if courseFilter == c.id { Label(c.subjectName, systemImage: "checkmark") }
                            else { Text(c.subjectName) }
                        }
                    }
                } label: {
                    Image(systemName: courseFilter == nil ? "line.3.horizontal.decrease.circle"
                                                          : "line.3.horizontal.decrease.circle.fill")
                        .font(Theme.font(.title3)).foregroundColor(Theme.accent)
                }
            }
        }
    }

    private func pill(_ title: String, icon: String?, on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(Theme.font(.footnote).weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(on ? Theme.accent : Theme.surface2)
            .foregroundColor(on ? Theme.onAccent : Theme.txt)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(on ? Theme.accent : Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func segment(_ title: String, on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(title).font(Theme.font(.subheadline).weight(on ? .bold : .regular))
                .foregroundColor(on ? Theme.accent : Theme.muted)
                .padding(.vertical, 4)
                .overlay(alignment: .bottom) {
                    if on {
                        Rectangle().fill(Theme.accent).frame(height: 2)
                            .matchedGeometryEffect(id: "dailySegLine", in: segmentNS)
                    } else {
                        Color.clear.frame(height: 2)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    /// Remove / restore in three steps, so the list never draws a row over another one:
    /// 1. wait until the context menu has gone, then fade the row out where it stands;
    /// 2. close the gap it leaves (its height, or the whole day's block, shrinks to nothing) so the rows below glide up;
    /// 3. take it out of the data with no animation: it is already invisible and has no height, so nothing moves.
    private func fadeOut(_ id: String, then change: @escaping () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 420_000_000)
            withAnimation(.easeOut(duration: 0.18)) { fading.insert(id) }
            try? await Task.sleep(nanoseconds: 190_000_000)
            withAnimation(.easeInOut(duration: 0.34)) { collapsing.insert(id) }
            try? await Task.sleep(nanoseconds: 360_000_000)
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                change()
                fading.remove(id)
                collapsing.remove(id)
            }
        }
    }

    @ViewBuilder private func menu(_ e: DailyEntry) -> some View {
        Button { editing = e } label: { Label("Edit", systemImage: "pencil") }
        if e.hidden == true {
            Button {
                fadeOut(e.id) { store.unhide(e.id) }
            } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
        } else {
            Button(role: .destructive) {
                fadeOut(e.id) { store.remove(e.id) }
            } label: {
                Label(e.source == .manual ? "Delete" : "Remove", systemImage: "trash")
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar.badge.checkmark").font(Theme.font(.largeTitle)).foregroundColor(Theme.accent)
            Text(showRemoved ? "Nothing removed" : (showPast ? "Nothing in the past" : "Nothing coming up"))
                .fontWeight(.semibold).foregroundColor(Theme.txt)
            Text("Cancelled, online or moved classes found in your announcements show up here. You get a reminder 1 hour before each class that has a time. Send a screenshot with Back Tap, or tap + to add your own.")
                .font(Theme.font(.footnote)).foregroundColor(Theme.muted).multilineTextAlignment(.center)
        }
        .padding(.vertical, 40).frame(maxWidth: .infinity)
    }
}

// MARK: - Row

struct DailyRow: View {
    let entry: DailyEntry
    var isNew = false
    var showLine = true

    private var when: String? {
        var parts: [String] = []
        if let nd = entry.newDate, entry.kind == .rescheduled {
            if let cd = entry.classDate {
                parts.append("From \(dayText(cd))" + (clockText(entry.startMin).map { " \($0)" } ?? ""))
            }
            parts.append("To \(dayText(nd))" + (clockText(entry.newStartMin).map { " \($0)" } ?? ""))
        } else if let cd = entry.classDate {
            parts.append(dayText(cd) + (clockText(entry.startMin).map { " · \($0)" } ?? ""))
        } else if let t = clockText(entry.startMin) {
            parts.append(t)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  →  ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: entry.kind.icon)
                .font(Theme.font(.body).weight(.semibold))
                .foregroundColor(entry.kind.color)
                .frame(width: 34, height: 34)
                .background(entry.kind.color.opacity(0.16))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(entry.kind.title).font(Theme.font(.caption).weight(.bold)).foregroundColor(entry.kind.color)
                    if isNew {
                        Text("NEW").font(Theme.font(.caption2).weight(.bold)).foregroundColor(Theme.onAccent)
                            .padding(.horizontal, 5).padding(.vertical, 1).background(Theme.accent).clipShape(Capsule())
                    }
                    Spacer(minLength: 0)
                    Text(entry.source == .manual ? "Added by you" : (entry.source == .screenshot ? "Screenshot" : (entry.byAI == true ? "AI" : "Auto")))
                        .font(Theme.font(.caption2)).foregroundColor(Theme.muted)
                }
                if let n = entry.courseName {
                    Text(n).fontWeight(.semibold).foregroundColor(Theme.txt).multilineTextAlignment(.leading)
                }
                if let w = when {
                    Label(w, systemImage: "clock").font(Theme.font(.footnote)).foregroundColor(Theme.txt)
                }
                if let v = entry.venue, !v.isEmpty {
                    Label(v, systemImage: entry.kind == .online ? "video" : "mappin.and.ellipse")
                        .font(Theme.font(.footnote)).foregroundColor(Theme.txt)
                }
                // the whole summary (the links in it can be tapped); the original message is in the entry's sheet
                Text(AppLinks.plain(entry.summary)).font(Theme.read(.footnote)).foregroundColor(Theme.muted)
                    .multilineTextAlignment(.leading)
                if let n = entry.notes, !n.isEmpty {
                    Text(AppLinks.plain(n)).font(Theme.read(.footnote)).foregroundColor(Theme.muted).italic()
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(Rectangle().fill(Theme.line).frame(height: showLine ? 1 : 0), alignment: .bottom)
        .contentShape(Rectangle())
    }
}

// MARK: - Add / edit

struct DailyEditSheet: View {
    var existing: DailyEntry? = nil

    @EnvironmentObject var catalog: CourseCatalog
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Bool

    @State private var kind: DailyKind
    @State private var courseId: Int?
    @State private var summary: String
    @State private var notes: String
    @State private var venue: String
    @State private var hasDate: Bool
    @State private var classDate: Date
    @State private var hasTime: Bool
    @State private var time: Date
    @State private var hasNewDate: Bool
    @State private var newDate: Date
    @State private var hasNewTime: Bool
    @State private var newTime: Date

    init(existing: DailyEntry? = nil) {
        self.existing = existing
        let base = Calendar.current.startOfDay(for: Date())
        let startKind: DailyKind = (existing?.kind.isWork == false) ? (existing?.kind ?? .cancelled) : .cancelled
        _kind = State(initialValue: startKind)
        _courseId = State(initialValue: existing?.courseId)
        _summary = State(initialValue: existing?.summary ?? "")
        _notes = State(initialValue: existing?.notes ?? "")
        _venue = State(initialValue: existing?.venue ?? "")
        _hasDate = State(initialValue: existing == nil ? true : existing?.classDate != nil)
        _classDate = State(initialValue: existing?.classDate ?? Calendar.current.date(byAdding: .day, value: 1, to: base) ?? base)
        _hasTime = State(initialValue: existing?.startMin != nil)
        _time = State(initialValue: minutesToDate(existing?.startMin ?? 540))
        _hasNewDate = State(initialValue: existing?.newDate != nil)
        _newDate = State(initialValue: existing?.newDate ?? Calendar.current.date(byAdding: .day, value: 2, to: base) ?? base)
        _hasNewTime = State(initialValue: existing?.newStartMin != nil)
        _newTime = State(initialValue: minutesToDate(existing?.newStartMin ?? 540))
    }

    private var subjectName: String? {
        guard let id = courseId else { return nil }
        if let c = catalog.coursesWithPast.first(where: { $0.id == id }) { return c.subjectName }
        return existing?.courseId == id ? existing?.courseName : nil
    }
    private var canSave: Bool { courseId != nil || !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    label("Type")
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(DailyKind.shown) { chip($0) }
                    }

                    label("Subject")
                    subjectMenu

                    label(kind == .rescheduled ? "Original class" : "Class on")
                    dateRow(on: $hasDate, date: $classDate, optionalLabel: "Set date")
                    timeRow(on: $hasTime, time: $time, optionalLabel: "Set time")

                    if kind == .rescheduled {
                        label("Moved to")
                        dateRow(on: $hasNewDate, date: $newDate, optionalLabel: "Set new date")
                        timeRow(on: $hasNewTime, time: $newTime, optionalLabel: "Set new time")
                    }

                    if kind == .venue || kind == .online || kind == .rescheduled {
                        label(kind == .online ? "Platform / link (optional)" : "Room / venue (optional)")
                        TextField("", text: $venue,
                                  prompt: Text(kind == .online ? "e.g. Zoom, Google Meet" : "e.g. Room 3.12, KICT")
                                      .foregroundColor(Theme.muted.opacity(0.6)))
                            .foregroundColor(Theme.txt).focused($focus).dailyBox(focused: focus)
                    }

                    label("What changed")
                    TextField("", text: $summary,
                              prompt: Text("e.g. Lecture cancelled, or moved to Room 3.12").foregroundColor(Theme.muted.opacity(0.6)),
                              axis: .vertical)
                        .lineLimit(2...14).foregroundColor(Theme.txt).dailyBox()

                    // the message this was read from, whole and not cropped (links can be tapped)
                    if let full = existing?.fullText, !full.isEmpty {
                        label("Original message")
                        Text(AppLinks.plain(full)).font(Theme.read(.footnote)).foregroundColor(Theme.muted)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).dailyBox()
                    }

                    label("Notes (optional)")
                    TextField("", text: $notes,
                              prompt: Text("Anything else to remember").foregroundColor(Theme.muted.opacity(0.6)),
                              axis: .vertical)
                        .lineLimit(2...6).foregroundColor(Theme.txt).dailyBox()

                    if let e = existing, e.source == .announcement, let t = e.announcementTitle {
                        Text("From the announcement: \(t)").font(Theme.font(.caption)).foregroundColor(Theme.muted)
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg.ignoresSafeArea())
            .appHeader(existing == nil ? "Add to Noticeboard" : "Edit entry")
            .topNavFade()
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }.foregroundColor(Theme.muted)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Save") { save() }.fontWeight(.semibold).disabled(!canSave)
                }
            }
        }
        .preferredColorScheme(ThemeStore.shared.theme.scheme)
        .task { await catalog.loadIfNeeded() }
    }

    private func label(_ s: String) -> some View {
        Text(s).font(Theme.font(.caption).weight(.medium)).foregroundColor(Theme.muted)
    }

    private func chip(_ k: DailyKind) -> some View {
        let on = kind == k
        return Button { kind = k } label: {
            Label(k.title, systemImage: k.icon)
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

    private var subjectMenu: some View {
        Menu {
            Button("No subject") { courseId = nil }
            ForEach(catalog.coursesWithPast) { c in
                Button { courseId = c.id } label: {
                    if courseId == c.id { Label(c.subjectName, systemImage: "checkmark") }
                    else { Text(c.subjectName) }
                }
            }
        } label: {
            HStack {
                Text(subjectName ?? (catalog.loaded ? "Choose subject" : "Loading subjects…"))
                    .foregroundColor(subjectName == nil ? Theme.muted : Theme.txt)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(Theme.font(.caption)).foregroundColor(Theme.muted)
            }
            .dailyBox()
        }
    }

    private func dateRow(on: Binding<Bool>, date: Binding<Date>, optionalLabel: String) -> some View {
        HStack {
            Toggle(optionalLabel, isOn: on).tint(Theme.accent).foregroundColor(Theme.txt)
            if on.wrappedValue {
                DatePicker("", selection: date, displayedComponents: .date).labelsHidden().tint(Theme.accent)
            }
        }
        .dailyBox()
    }

    private func timeRow(on: Binding<Bool>, time: Binding<Date>, optionalLabel: String) -> some View {
        HStack {
            Toggle(optionalLabel, isOn: on).tint(Theme.accent).foregroundColor(Theme.txt)
            if on.wrappedValue {
                DatePicker("", selection: time, displayedComponents: .hourAndMinute).labelsHidden().tint(Theme.accent)
            }
        }
        .dailyBox()
    }

    private func save() {
        let cal = Calendar.current
        let s = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let v = venue.trimmingCharacters(in: .whitespacesAndNewlines)
        let cd = hasDate ? cal.startOfDay(for: classDate) : nil
        let nd = (kind == .rescheduled && hasNewDate) ? cal.startOfDay(for: newDate) : nil
        var e = existing ?? DailyEntry(
            id: "m" + UUID().uuidString, kind: kind, courseId: nil, courseName: nil, summary: "",
            classDate: nil, startMin: nil, newDate: nil, newStartMin: nil, venue: nil, notes: nil,
            source: .manual, byAI: nil, discussionId: nil, announcementTitle: nil, postedAt: Date(),
            edited: nil, hidden: nil, updated: Date())
        e.kind = kind
        e.courseId = courseId
        e.courseName = subjectName
        e.summary = s.isEmpty ? kind.title : s
        e.classDate = cd
        e.startMin = hasTime ? dateToMinutes(time) : nil
        e.newDate = nd
        e.newStartMin = (kind == .rescheduled && hasNewTime) ? dateToMinutes(newTime) : nil
        e.venue = (kind == .venue || kind == .online || kind == .rescheduled) && !v.isEmpty ? v : nil
        e.notes = n.isEmpty ? nil : n
        if existing == nil { DailyInfoStore.shared.add(e) } else { DailyInfoStore.shared.update(e) }
        dismiss()
    }
}


// Keep swipe progress in UIKit so each frame only moves the two scroll views
// and updates the tab bar. SwiftUI receives the selected page once per swipe.
@MainActor
final class CoursesPager: NSObject, ObservableObject {
    private weak var noticeboard: UIScrollView?
    private weak var courses: UIScrollView?
    fileprivate weak var tabBar: TabBarFollower.ProbeView?
    private var animator: CADisplayLink?
    private var startTime: CFTimeInterval?
    private var startPosition: CGFloat = 1
    private var initialSlope: CGFloat = 0
    private var duration: CFTimeInterval = 0
    private var dragging = false
    private(set) var dragPosition: CGFloat = 1
    private var targetPage = 1
    private var dragStart: CGFloat = 1
    private(set) var position: CGFloat = 1

    func attach(_ scroll: UIScrollView, index: Int) {
        if index == 0 { noticeboard = scroll } else { courses = scroll }
        place(scroll, at: index)
    }

    func beginDrag() {
        stopAnimation()
        dragStart = position
        dragPosition = position
        dragging = true
        startDisplayLink()
    }

    func drag(by distance: CGFloat) {
        dragPosition = min(1, max(0, dragStart - distance))
    }

    func settle(to page: Int, velocity: CGFloat, animated: Bool) {
        if dragging { position = dragPosition }
        dragging = false
        stopAnimation()
        targetPage = page
        guard animated, abs(position - CGFloat(page)) > 0.001 else {
            position = CGFloat(page)
            updateViews()
            return
        }
        startPosition = position
        let distance = CGFloat(page) - startPosition
        duration = 0.20 + 0.14 * abs(Double(distance))
        // Match the release velocity where possible, with a monotonic finish.
        initialSlope = min(3, max(0, velocity * CGFloat(duration) / distance))
        startTime = CACurrentMediaTime()
        startDisplayLink()
    }

    private func startDisplayLink() {
        let window = courses?.window ?? noticeboard?.window
        let rate = Float(min(120, window?.windowScene?.screen.maximumFramesPerSecond ?? 60))
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, rate), maximum: rate, preferred: rate)
        animator = link
        link.add(to: .main, forMode: .common)
    }

    func finishTransition() {
        dragging = false
        stopAnimation()
        position = CGFloat(targetPage)
        updateViews()
    }

    @objc private func step(_ link: CADisplayLink) {
        if dragging {
            guard position != dragPosition else { return }
            position = dragPosition
            updateViews()
            return
        }

        guard let startTime else { return }
        let elapsed = link.targetTimestamp - startTime
        let t = CGFloat(min(1, max(0, elapsed / duration)))
        let remaining = 1 - t
        let progress = t * t * (3 - 2 * t) + initialSlope * t * remaining * remaining
        position = startPosition + (CGFloat(targetPage) - startPosition) * progress
        if t == 1 { finishTransition() } else { updateViews() }
    }

    private func stopAnimation() {
        animator?.invalidate()
        animator = nil
        startTime = nil
    }

    private func place(_ scroll: UIScrollView, at index: Int) {
        let x = (CGFloat(index) - position) * scroll.bounds.width
        scroll.transform = CGAffineTransform(translationX: x, y: 0)
    }

    private func updateViews() {
        UIView.performWithoutAnimation {
            if let noticeboard { place(noticeboard, at: 0) }
            if let courses { place(courses, at: 1) }
            tabBar?.follow(progress: position)
        }
    }
}

// Attach to the page's vertical scroll view so only swipes that start on this page
// can turn it. Vertical scrolling, pull to refresh and horizontal filter strips
// keep their own gestures.
struct CoursesPageSwipe: UIViewRepresentable {
    let pager: CoursesPager
    let index: Int
    let activePage: Int
    let ended: (CGFloat) -> Void
    let cancelled: () -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: Probe, context: Context) {
        view.swipe = self
        view.attach()
    }
    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.detach() }

    final class Probe: UIView, UIGestureRecognizerDelegate {
        var swipe: CoursesPageSwipe?
        private lazy var pan: UIPanGestureRecognizer = {
            let g = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            g.delegate = self
            g.maximumNumberOfTouches = 1
            return g
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { attach() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            attach()
        }

        func attach() {
            guard window != nil, let swipe else { return }
            var ancestor = superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    if pan.view !== scroll { scroll.addGestureRecognizer(pan) }
                    swipe.pager.attach(scroll, index: swipe.index)
                    return
                }
                ancestor = view.superview
            }
        }
        func detach() { pan.view?.removeGestureRecognizer(pan) }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let speed = pan.velocity(in: pan.view)
            guard let swipe, swipe.index == swipe.activePage, abs(speed.x) > abs(speed.y) else { return false }
            return swipe.activePage == 1 ? speed.x > 0 : speed.x < 0
        }
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var child = touch.view
            while let view = child, view !== pan.view {
                if let scroll = view as? UIScrollView,
                   scroll.alwaysBounceHorizontal || scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                child = view.superview
            }
            return true
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other === (pan.view as? UIScrollView)?.panGestureRecognizer
        }
        @objc private func handle(_ g: UIPanGestureRecognizer) {
            guard let swipe, let view = g.view, view.bounds.width > 0 else { return }
            // Window coordinates stay fixed while the page slides under the finger.
            let distance = g.translation(in: window).x / view.bounds.width
            switch g.state {
            case .began:
                swipe.pager.beginDrag()
                swipe.pager.drag(by: distance)
            case .changed:
                swipe.pager.drag(by: distance)
            case .ended:
                swipe.pager.drag(by: distance)
                swipe.ended(g.velocity(in: window).x / view.bounds.width)
            case .cancelled, .failed: swipe.cancelled()
            default: break
            }
        }
    }
}

fileprivate struct TabBarFollower: UIViewRepresentable {
    let pager: CoursesPager

    func makeUIView(context: Context) -> ProbeView {
        let v = ProbeView()
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ view: ProbeView, context: Context) {
        view.pager = pager
        view.attach()
    }

    final class ProbeView: UIView {
        weak var pager: CoursesPager?
        private weak var bar: UITabBar?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                if pager?.tabBar === self { pager?.tabBar = nil }
                pager?.finishTransition()
                restoreBar()
                bar = nil
            } else {
                attach()
            }
        }

        func attach() {
            guard window != nil, let pager else { return }
            pager.tabBar = self
            follow(progress: pager.position)
        }

        private func findTabBar() -> UITabBar? {
            var r: UIResponder? = self
            while let n = r?.next {
                if let vc = n as? UIViewController, let tbc = vc.tabBarController { return tbc.tabBar }
                r = n
            }
            return nil
        }

        /// The bar's own alpha is NOT used: the system tab bar is a glass material, and when its alpha drops the glass is
        /// dropped by the system part-way through, so the bar looked like it vanished at about half. Instead the bar stays at
        /// alpha 1 and a veil in the page's background colour is laid over it and faded IN in a straight line: 0 = bar fully
        /// visible, 1 = bar fully covered. It is covered completely exactly when the Daily page has fully arrived.
        func follow(progress: CGFloat) {
            guard window != nil else { return }
            if bar == nil { bar = findTabBar() }
            guard let bar, let host = bar.superview else { return }
            let p = progress
            if p >= 1 {
                // My courses at rest: the plain bar, and no veil anywhere (nothing of it may stay on screen)
                removeVeil()
                bar.alpha = 1
                bar.isUserInteractionEnabled = true
            } else if p <= 0 {
                // Noticeboard at rest: the bar is simply not drawn (the veil was fully opaque a moment ago, so no change shows)
                removeVeil()
                bar.alpha = 0
                bar.isUserInteractionEnabled = false
            } else {
                // in between: the bar stays at alpha 1 and the veil covers it by 1 - p.
                bar.alpha = 1
                bar.isUserInteractionEnabled = false
                let v = veil ?? makeVeil()
                if v.superview !== host {
                    // Cover only the floating bar. Its geometry stays fixed during the swipe.
                    let parts = bar.subviews.filter { !$0.isHidden && $0.frame.width > 1 && $0.frame.height > 1 }
                    let pill = parts.reduce(CGRect.null) { $0.union($1.frame) }
                    let area = pill.isNull ? bar.bounds : pill
                    v.frame = bar.convert(area, to: host).insetBy(dx: -1, dy: -1)
                    v.layer.cornerRadius = v.frame.height / 2
                    v.layer.masksToBounds = true
                    v.backgroundColor = UIColor(Theme.bg)
                    host.insertSubview(v, aboveSubview: bar)
                }
                v.alpha = 1 - p
            }
        }

        private func removeVeil() {
            veil?.removeFromSuperview()
            veil = nil
        }

        private var veil: UIView?
        private func makeVeil() -> UIView {
            let v = UIView()
            v.isUserInteractionEnabled = false
            veil = v
            return v
        }

        private func restoreBar() {
            removeVeil()
            guard let bar else { return }
            bar.alpha = 1
            bar.isUserInteractionEnabled = true
        }
    }
}


// MARK: - A view that can close up to nothing (used when an entry is removed)

private struct CollapseHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Measures its content, and when `collapsed` turns on animates its height down to zero (SwiftUI can't animate to or from
/// "natural height", so the height is measured first). `clip` hides what overflows while it closes (not for the day blocks:
/// clipping them would cut off the card's glow).
private struct Collapsible<Content: View>: View {
    let collapsed: Bool
    var clip = true
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat?

    var body: some View {
        content()
            .background(GeometryReader { g in Color.clear.preference(key: CollapseHeightKey.self, value: g.size.height) })
            .onPreferenceChange(CollapseHeightKey.self) { h in if !collapsed && h > 0 { height = h } }
            .frame(height: collapsed ? 0 : height, alignment: .top)
            .modifier(OptionalClip(on: clip))
    }
}

private struct OptionalClip: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.clipped() } else { content }
    }
}
