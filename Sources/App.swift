import SwiftUI
import Security
import WebKit

enum Site {
    static let url = URL(string: "https://italeemc.iium.edu.my")!
}

@main
struct iTaleemApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate   // background uploads (BackgroundUpload.swift)
    @StateObject private var app = AppState()
    @StateObject private var todos = TodoStore.shared
    @StateObject private var driveLib = DriveLibrary()
    @StateObject private var driveAuth = DriveAuth()
    @StateObject private var catalog = CourseCatalog()
    @StateObject private var sync = SyncManager()
    @ObservedObject private var themes = ThemeStore.shared   // chosen look (Others > Themes)
    @Environment(\.scenePhase) private var scenePhase
    init() { PixelFont.register(); WesternFont.register(); RocksFont.register(); JakartaFont.register(); GoogleSansFont.register(); BicsDisplayFont.register(); Theme.applyAppearance(); NotificationManager.shared.setup(); OfflineNet.shared.start() }

    var body: some Scene {
        WindowGroup {
            Group {
                if app.loggedIn { RootView() } else { LoginView() }
            }
            .environmentObject(app)
            .environmentObject(todos)
            .environmentObject(driveLib)
            .environmentObject(driveAuth)
            .environmentObject(catalog)
            .environmentObject(sync)
            .onAppear { _ = StudyPlanStore.shared; sync.configure(todos: todos, lib: driveLib, auth: driveAuth) }
            .onOpenURL { url in   // the Class Timetable, Tasks, To-Do, and Study Plan widgets open their screens in the app
                guard url.scheme == "italeem" else { return }
                if url.host == "timetable" { ToolPresenter.shared.open(.timetable) }
                else if url.host == "todo" { ToolPresenter.shared.open(.todo) }
                else if url.host == "studyplan" { ToolPresenter.shared.open(.studyPlan) }
                else if url.host == "tasks" { ToolPresenter.shared.close(); NotificationCenter.default.post(name: .openTasksTab, object: nil) }
            }
            .onChange(of: scenePhase) { phase in if phase == .active { sync.syncNow(); AppIcon.syncWithTheme() } }
            .modifier(ThemeFont(mono: themes.theme.mono))
            .environment(\.font, (themes.theme.westernHeadings || themes.theme.interfaceFonts != nil) ? Theme.font(.body) : nil)
            .preferredColorScheme(themes.theme.scheme)
            .tint(Theme.accent)
            .background(Theme.bg.ignoresSafeArea())
            .overlay { if themes.theme.scanlines { ScanlineOverlay() } }   // Terminal: CRT scanlines
            .overlay { if themes.theme.aged { AgedOverlay() } }            // Red Dead: vignette and grain
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var loggedIn = false
    @Published var site: SiteInfo?

    init() {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-layout-fixture") {
            site = SiteInfo(userid: 123, fullname: "Muhammad Afiq Example", userpictureurl: nil, sitename: nil)
            loggedIn = true
            return
        }
        #endif
        if let s = Keychain.load() {
            MoodleAPI.shared.token = s.token
            MoodleAPI.shared.privateToken = s.privateToken
            loggedIn = true
            Task { await refreshSite() }
        }
    }

    func signIn(_ s: Session) async throws {
        MoodleAPI.shared.token = s.token
        MoodleAPI.shared.privateToken = s.privateToken
        site = try await MoodleAPI.shared.siteInfo()
        Keychain.save(s)
        SavedLogin.shared.manualSignOut = false
        loggedIn = true
    }

    func refreshSite() async {
        do { site = try await MoodleAPI.shared.siteInfo() }
        catch let e as APIError where e.isAuth { signOut() }
        catch { /* offline: keep cached session */ }
    }

    /// `manual`: the Sign out button. The app then stays signed out instead of using the saved login info.
    func signOut(manual: Bool = false) {
        if manual { SavedLogin.shared.manualSignOut = true }
        Keychain.delete()
        MoodleAPI.shared.token = ""
        MoodleAPI.shared.privateToken = nil
        site = nil
        loggedIn = false
        OfflineCache.clearAll()
        OfflineFileStore.shared.clearAll()
        OfflineQueue.shared.clear()
        OfflineMonitor.shared.usingCache = false
        WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast) {}
    }
}

enum Keychain {
    private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "italeem",
         kSecAttrAccount as String: "session"]
    }
    static func save(_ s: Session) {
        guard let d = try? JSONEncoder().encode(s) else { return }
        SecItemDelete(query() as CFDictionary)
        var q = query()
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
    static func load() -> Session? {
        var q = query()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(Session.self, from: d)
    }
    static func delete() { SecItemDelete(query() as CFDictionary) }
}
