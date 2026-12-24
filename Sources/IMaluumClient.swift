import Foundation
import SwiftUI
import JavaScriptCore

// MARK: - iMa'luum Integration (https://imaluum.iium.edu.my)
//
// Supports two linking modes:
//   1. oneTime   – signs in once, fetches & saves all 6 datasets locally, does NOT store password.
//   2. autoLogin – shares credentials with SavedLoginStore (Keychain), keeps an in-memory session
//                  cookie jar so widgets reuse the active session while the app is open, and only
//                  re-authenticates via cas.iium.edu.my:8448 when logged out / freshly launched.

enum IMaluumMode: String, Codable {
    case unlinked
    case oneTime
    case autoLogin
}

enum IMaluumTool: String, CaseIterable, Identifiable {
    case timetable
    case cams
    case finalExam
    case result
    case mahallah
    case finance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .timetable: return "Timetable"
        case .cams: return "CAMs"
        case .finalExam: return "Final Exam"
        case .result: return "Result"
        case .mahallah: return "MyMahallah"
        case .finance: return "Finance"
        }
    }

    var fullTitle: String {
        switch self {
        case .timetable: return "Class Timetable"
        case .cams: return "CAMs"
        case .finalExam: return "Final Exam"
        case .result: return "Result"
        case .mahallah: return "MyMahallah"
        case .finance: return "Finance"
        }
    }

    var icon: String {
        switch self {
        case .timetable: return "calendar"
        case .cams: return "chart.bar.doc.horizontal"
        case .finalExam: return "doc.text.magnifyingglass"
        case .result: return "graduationcap"
        case .mahallah: return "building.2"
        case .finance: return "banknote"
        }
    }
}

// MARK: - Models

struct IMaluumTerm: Codable, Hashable, Identifiable {
    var ses: String
    var sem: String

    var id: String { "\(ses)|\(sem)" }
    var label: String { "Sem \(sem), \(ses)" }
}

struct IMaluumScheduleSnapshot: Codable {
    var current: IMaluumTerm
    var allSem: [IMaluumTerm]
    var timetable: TimetableData
    var savedAt: Date
}

struct IMaluumCAMItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var markingScore: String
    var actualScore: String
}

struct IMaluumCAMCourse: Codable, Identifiable, Hashable {
    var id: String { "\(code)-\(section)" }
    var code: String
    var section: String
    var name: String
    var creditHour: String
    var carryMark: String
    var items: [IMaluumCAMItem]
}

struct IMaluumCAMSnapshot: Codable {
    var courses: [IMaluumCAMCourse]
    var savedAt: Date
}

struct IMaluumExamItem: Codable, Identifiable, Hashable {
    var id: String { "\(code)-\(section)-\(date)-\(time)" }
    var code: String
    var name: String
    var section: String
    var date: String
    var time: String
    var venue: String
    var seat: String
}

struct IMaluumExamSnapshot: Codable {
    var exams: [IMaluumExamItem]
    var savedAt: Date
}

struct IMaluumResultSubject: Codable, Identifiable, Hashable {
    var id: String { "\(code)-\(title)" }
    var code: String
    var title: String
    var grade: String
    var chr: String
}

struct IMaluumResultSummary: Codable, Hashable {
    var totalPoints: String
    var totalHours: String
    var gpa: String
    var status: String
    var remark: String
    var cumulativePoints: String
    var cumulativeHours: String
    var cgpa: String
}

struct IMaluumResultSnapshot: Codable {
    var label: String
    var current: IMaluumTerm
    var allSem: [IMaluumTerm]
    var subjects: [IMaluumResultSubject]
    var summary: IMaluumResultSummary?
    var blockMessages: [String]
    var savedAt: Date
}

struct IMaluumMahallahRecord: Codable, Identifiable, Hashable {
    var id: String { "\(mahallah)-\(block)-\(room)-\(semYear)-\(checkinDate)" }
    var mahallah: String
    var block: String
    var status: String
    var checkinDate: String
    var checkoutDate: String
    var room: String
    var compartment: String
    var semYear: String
}

struct IMaluumMahallahSnapshot: Codable {
    var records: [IMaluumMahallahRecord]
    var savedAt: Date
}

// MARK: - Lossy JSON string helper

private struct LossyString: Decodable {
    let value: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = "" }
        else if let s = try? c.decode(String.self) { value = s }
        else if let i = try? c.decode(Int.self) { value = String(i) }
        else if let d = try? c.decode(Double.self) { value = String(d) }
        else if let b = try? c.decode(Bool.self) { value = b ? "true" : "false" }
        else { value = "" }
    }
}

// MARK: - Store (persisted state & offline cache)

@MainActor
final class IMaluumStore: ObservableObject {
    static let shared = IMaluumStore()

    private let defaults = UserDefaults.standard
    private static let modeKey = "imaluum.mode.v1"
    private static let matricKey = "imaluum.matric.v1"
    private static let lastSyncKey = "imaluum.lastSync.v1"

    @Published var mode: IMaluumMode
    @Published var linkedMatric: String
    @Published var lastSync: Date?
    @Published var bannerMessage: String?

    @Published var defaultSchedule: IMaluumScheduleSnapshot?
    @Published var cams: IMaluumCAMSnapshot?
    @Published var exams: IMaluumExamSnapshot?
    @Published var defaultResult: IMaluumResultSnapshot?
    @Published var mahallah: IMaluumMahallahSnapshot?
    @Published var financePDFUpdatedAt: Date?

    var isLinked: Bool { mode != .unlinked }

    private var cacheDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("imaluum_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var financePDFURL: URL { cacheDir.appendingPathComponent("MyFinancial.pdf") }

    var hasFinancePDF: Bool {
        FileManager.default.fileExists(atPath: financePDFURL.path)
    }

    private init() {
        let raw = UserDefaults.standard.string(forKey: Self.modeKey) ?? IMaluumMode.unlinked.rawValue
        let m = IMaluumMode(rawValue: raw) ?? .unlinked
        self.mode = m
        self.linkedMatric = UserDefaults.standard.string(forKey: Self.matricKey) ?? ""
        let ts = UserDefaults.standard.double(forKey: Self.lastSyncKey)
        self.lastSync = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
        loadCachedSnapshots()
    }

    func setLinked(mode: IMaluumMode, matric: String) {
        self.mode = mode
        self.linkedMatric = matric
        defaults.set(mode.rawValue, forKey: Self.modeKey)
        defaults.set(matric, forKey: Self.matricKey)
    }

    func markSynced() {
        let now = Date()
        lastSync = now
        defaults.set(now.timeIntervalSince1970, forKey: Self.lastSyncKey)
        bannerMessage = nil
    }

    func unlink() {
        mode = .unlinked
        linkedMatric = ""
        lastSync = nil
        bannerMessage = nil
        defaults.removeObject(forKey: Self.modeKey)
        defaults.removeObject(forKey: Self.matricKey)
        defaults.removeObject(forKey: Self.lastSyncKey)
        clearCache()
        TimetableManager.shared.remove()
        IMaluumClient.shared.clearSession()
    }

    func clearCache() {
        defaultSchedule = nil
        cams = nil
        exams = nil
        defaultResult = nil
        mahallah = nil
        financePDFUpdatedAt = nil
        try? FileManager.default.removeItem(at: cacheDir)
    }

    // MARK: Disk persistence

    private func fileURL(_ name: String) -> URL { cacheDir.appendingPathComponent(name) }

    private func safeKey(_ s: String) -> String {
        s.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "|", with: "_")
    }

    private func save<T: Encodable>(_ obj: T, to name: String) {
        if let data = try? JSONEncoder().encode(obj) {
            try? data.write(to: fileURL(name), options: .atomic)
        }
    }

    private func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: fileURL(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func loadCachedSnapshots() {
        defaultSchedule = load(IMaluumScheduleSnapshot.self, from: "schedule_default.json")
        cams = load(IMaluumCAMSnapshot.self, from: "cams.json")
        exams = load(IMaluumExamSnapshot.self, from: "exams.json")
        defaultResult = load(IMaluumResultSnapshot.self, from: "result_default.json")
        mahallah = load(IMaluumMahallahSnapshot.self, from: "mahallah.json")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: financePDFURL.path),
           let mod = attrs[.modificationDate] as? Date {
            financePDFUpdatedAt = mod
        }
    }

    func saveSchedule(_ snap: IMaluumScheduleSnapshot, isDefault: Bool) {
        save(snap, to: "schedule_\(safeKey(snap.current.id)).json")
        if isDefault {
            defaultSchedule = snap
            save(snap, to: "schedule_default.json")
            TimetableManager.shared.replace(with: snap.timetable)
        }
    }

    func loadSchedule(for term: IMaluumTerm?) -> IMaluumScheduleSnapshot? {
        guard let term else { return defaultSchedule }
        if defaultSchedule?.current == term { return defaultSchedule }
        return load(IMaluumScheduleSnapshot.self, from: "schedule_\(safeKey(term.id)).json")
    }

    func saveCAMs(_ snap: IMaluumCAMSnapshot) {
        cams = snap
        save(snap, to: "cams.json")
    }

    func saveExams(_ snap: IMaluumExamSnapshot) {
        exams = snap
        save(snap, to: "exams.json")
    }

    func saveResult(_ snap: IMaluumResultSnapshot, isDefault: Bool) {
        save(snap, to: "result_\(safeKey(snap.current.id)).json")
        if isDefault {
            defaultResult = snap
            save(snap, to: "result_default.json")
        }
    }

    func loadResult(for term: IMaluumTerm?) -> IMaluumResultSnapshot? {
        guard let term else { return defaultResult }
        if defaultResult?.current == term { return defaultResult }
        return load(IMaluumResultSnapshot.self, from: "result_\(safeKey(term.id)).json")
    }

    func saveMahallah(_ snap: IMaluumMahallahSnapshot) {
        mahallah = snap
        save(snap, to: "mahallah.json")
    }

    func saveFinancePDF(_ data: Data) {
        try? data.write(to: financePDFURL, options: .atomic)
        financePDFUpdatedAt = Date()
    }
}

// MARK: - Client (CAS login + session reuse + 6 parsers)

enum IMaluumError: LocalizedError {
    case notLinked
    case offline
    case badCredentials
    case loginFailed(String)
    case parseFailed(String)
    case notPDF
    case rateLimited

    var errorDescription: String? {
        switch self {
        case .notLinked: return "iMa'luum account is not linked."
        case .offline: return "No internet connection."
        case .badCredentials: return "IIUM rejected the matric no. or password."
        case .loginFailed(let m): return m
        case .parseFailed(let m): return m
        case .notPDF: return "iMa'luum did not return a PDF statement."
        case .rateLimited: return "iMa'luum is rate-limiting requests (HTTP 429). Wait a moment and try again."
        }
    }
}

@MainActor
final class IMaluumClient {
    static let shared = IMaluumClient()

    static let baseURL = URL(string: "https://imaluum.iium.edu.my")!
    static let casLoginURL = URL(string: "https://cas.iium.edu.my:8448/cas/login?service=https%3A%2F%2Fimaluum.iium.edu.my%2Fhome")!
    private static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    private var session: URLSession
    private var isAuthenticated = false
    private var inflightLogin: Task<Void, Error>?
    private var lastAutoFail = Date.distantPast

    private static func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieAcceptPolicy = .always
        cfg.httpShouldSetCookies = true
        cfg.timeoutIntervalForRequest = 25
        cfg.httpAdditionalHeaders = ["User-Agent": ua, "Accept-Language": "en"]
        return URLSession(configuration: cfg)
    }

    private init() {
        self.session = Self.makeSession()
    }

    func clearCookiesOnly() {
        isAuthenticated = false
        if let cookies = session.configuration.httpCookieStorage?.cookies {
            for c in cookies { session.configuration.httpCookieStorage?.deleteCookie(c) }
        }
    }

    func clearSession() {
        isAuthenticated = false
        inflightLogin?.cancel()
        inflightLogin = nil
        session.invalidateAndCancel()
        session = Self.makeSession()
    }

    // MARK: Authentication

    /// Explicit login with matric no. and password (used by Link iMa'luum Account or auto-login).
    func login(user: String, pass: String) async throws {
        guard OfflineNet.shared.online else { throw IMaluumError.offline }
        clearCookiesOnly()

        // 1. Load CAS login page
        DevLog.add(.imaluum, "login: GET \(DevLog.exact(Self.casLoginURL))")
        let (pageData, pageResp) = try await session.data(from: Self.casLoginURL)
        let pageURL = pageResp.url ?? Self.casLoginURL
        let pageStatus = (pageResp as? HTTPURLResponse)?.statusCode ?? 0
        let html = String(decoding: pageData, as: UTF8.self)
        let getCookies = (session.configuration.httpCookieStorage?.cookies ?? []).map(\.name).sorted().joined(separator: ",")
        DevLog.add(.imaluum, "login: GET -> HTTP \(pageStatus) \(DevLog.exact(pageURL)) len=\(html.count) cookies=[\(getCookies)]")

        // Already redirected into iMa'luum?
        if pageURL.host == Self.baseURL.host, !isLoginLanding(url: pageURL, html: html) {
            isAuthenticated = true
            DevLog.add(.imaluum, "login: already authenticated", ok: true)
            return
        }

        guard let form = HTMLForm.loginForm(in: html, base: pageURL) else {
            DevLog.add(.imaluum, "login: form not found in HTML", ok: false)
            throw IMaluumError.loginFailed("Couldn't read the iMa'luum sign-in form.")
        }

        // 2. Submit credentials + hidden fields (execution, _eventId, geolocation)
        var fields = form.fields
        fields[form.userField] = user.trimmingCharacters(in: .whitespacesAndNewlines)
        fields[form.passField] = pass
        if fields["_eventId"] == nil { fields["_eventId"] = "submit" }
        fields["submit"] = "LOGIN"

        var req = URLRequest(url: form.action)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(pageURL.absoluteString, forHTTPHeaderField: "Referer")
        if let scheme = pageURL.scheme, let host = pageURL.host {
            let port = pageURL.port.map { ":\($0)" } ?? ""
            req.setValue("\(scheme)://\(host)\(port)", forHTTPHeaderField: "Origin")
        }
        req.httpBody = fields.map { "\(Self.urlEncode($0.key))=\(Self.urlEncode($0.value))" }
            .joined(separator: "&").data(using: .utf8)

        let (postData, postResp) = try await session.data(for: req)
        let finalURL = postResp.url ?? form.action
        let postStatus = (postResp as? HTTPURLResponse)?.statusCode ?? 0
        let finalHTML = String(decoding: postData, as: UTF8.self)
        let postCookies = (session.configuration.httpCookieStorage?.cookies ?? []).map(\.name).sorted().joined(separator: ",")
        DevLog.add(.imaluum, "login: POST -> HTTP \(postStatus) \(DevLog.exact(finalURL)) len=\(finalHTML.count) cookies=[\(postCookies)]")

        if finalURL.host == Self.baseURL.host, !isLoginLanding(url: finalURL, html: finalHTML) {
            isAuthenticated = true
            lastAutoFail = .distantPast
            DevLog.add(.imaluum, "login: authenticated OK", ok: true)
            return
        }

        if finalURL.host?.contains("cas.iium.edu.my") == true {
            let lower = finalHTML.lowercased()
            if lower.contains("invalid") || lower.contains("incorrect") || lower.contains("wrong") || lower.contains("failed") || lower.contains("bad credentials") {
                DevLog.add(.imaluum, "login: bad credentials", ok: false)
                throw IMaluumError.badCredentials
            }
            if let alert = Self.firstMatch(#"<div[^>]*class="[^"]*alert-danger[^"]*"[^>]*>(.*?)</div>"#, in: finalHTML, group: 1) {
                let clean = Self.cleanHTML(alert)
                if !clean.isEmpty {
                    DevLog.add(.imaluum, "login: CAS alert: \(clean)", ok: false)
                    throw IMaluumError.loginFailed(clean)
                }
            }
            DevLog.add(.imaluum, "login: stuck on CAS title=\(Self.pageTitle(finalHTML))", ok: false)
            throw IMaluumError.loginFailed("iMa'luum sign-in didn't complete.")
        }

        DevLog.add(.imaluum, "login: unexpected host \(finalURL.host ?? "nil")", ok: false)
        throw IMaluumError.loginFailed("Unexpected response from iMa'luum.")
    }

    /// Ensures the current session is authenticated in `autoLogin` mode (single-flight; skips if already logged in).
    func ensureSession(force: Bool = false) async throws {
        let store = IMaluumStore.shared
        if !force && isAuthenticated { return }

        guard store.mode == .autoLogin else {
            if isAuthenticated { return }
            throw IMaluumError.notLinked
        }
        guard OfflineNet.shared.online else { throw IMaluumError.offline }
        guard !SavedLogin.shared.badCredentials else { throw IMaluumError.badCredentials }
        guard let creds = SavedLoginStore.load() else { throw IMaluumError.notLinked }

        if let task = inflightLogin {
            try await task.value
            return
        }
        if !force, Date().timeIntervalSince(lastAutoFail) < 20 {
            throw IMaluumError.loginFailed("Unable to sign in right now.")
        }

        let task = Task<Void, Error> { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.login(user: creds.user, pass: creds.pass)
                LoginLog.add("iMa'luum", ok: true, note: "Auto sign-in")
            } catch IMaluumError.badCredentials {
                SavedLogin.shared.badCredentials = true
                self.lastAutoFail = Date()
                LoginLog.add("iMa'luum", ok: false, note: "Password rejected")
                throw IMaluumError.badCredentials
            } catch {
                self.lastAutoFail = Date()
                LoginLog.add("iMa'luum", ok: false, note: error.localizedDescription)
                throw error
            }
        }
        inflightLogin = task
        defer { inflightLogin = nil }
        try await task.value
    }

    private func isLoginLanding(url: URL?, html: String) -> Bool {
        guard let url else { return true }
        if url.host?.contains("cas.iium.edu.my") == true { return true }
        if url.path.lowercased().contains("/cas/login") { return true }
        if (url.path.isEmpty || url.path == "/") && html.contains("Login | i-Ma") { return true }
        return false
    }

    /// Performs an authenticated GET; automatically re-logs in once if session expired (in `autoLogin` mode).
    private func authedGet(_ url: URL, headers: [String: String] = [:], allowRetry: Bool = true) async throws -> (Data, HTTPURLResponse) {
        if !isAuthenticated && IMaluumStore.shared.mode == .autoLogin {
            try await ensureSession(force: false)
        }
        guard OfflineNet.shared.online else { throw IMaluumError.offline }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw IMaluumError.loginFailed("Invalid server response.")
        }

        let ct = http.value(forHTTPHeaderField: "Content-Type") ?? ""
        let isPDF = ct.lowercased().contains("pdf")
        let finalStr = http.url.map { DevLog.exact($0) } ?? "nil"
        DevLog.add(.imaluum, "GET \(url.path) -> HTTP \(http.statusCode) bytes=\(data.count) ct=\(ct) final=\(finalStr)")

        if http.statusCode == 429 {
            DevLog.add(.imaluum, "GET \(url.path) -> HTTP 429 Too Many Requests (allowRetry=\(allowRetry))", ok: false)
            if allowRetry {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                return try await authedGet(url, headers: headers, allowRetry: false)
            }
            throw IMaluumError.rateLimited
        }

        let textPreview = isPDF ? "" : String(decoding: data.prefix(2048), as: UTF8.self)
        if isLoginLanding(url: http.url, html: textPreview) || http.statusCode == 401 || http.statusCode == 419 {
            DevLog.add(.imaluum, "GET \(url.path) treated as logged out (status=\(http.statusCode) allowRetry=\(allowRetry))", ok: false)
            isAuthenticated = false
            if allowRetry && IMaluumStore.shared.mode == .autoLogin {
                try await ensureSession(force: true)
                return try await authedGet(url, headers: headers, allowRetry: false)
            }
            throw IMaluumError.loginFailed("Session expired.")
        }
        return (data, http)
    }

    // MARK: 1. Class Timetable

    func fetchSchedule(term: IMaluumTerm? = nil) async throws -> IMaluumScheduleSnapshot {
        var comps = URLComponents(url: Self.baseURL.appendingPathComponent("MyAcademic/schedule"), resolvingAgainstBaseURL: false)!
        if let term {
            comps.queryItems = [
                URLQueryItem(name: "ses", value: term.ses),
                URLQueryItem(name: "sem", value: term.sem)
            ]
        }
        let pageURL = comps.url!
        let (htmlData, httpResp) = try await authedGet(pageURL)
        let html = String(decoding: htmlData, as: UTF8.self)
        let resolvedPageURL = httpResp.url ?? pageURL

        // Extract #schedule-app data-token and data-endpoint
        let appTagMatch = Self.firstMatch(#"<[^>]*\bid\s*=\s*["']schedule-app["'][^>]*>"#, in: html, group: 0)
        let appTag = appTagMatch ?? html
        let token = Self.extractAttr("data-token", in: appTag) ?? Self.extractAttr("data-token", in: html) ?? ""
        let rawEndpoint = (Self.extractAttr("data-endpoint", in: appTag) ?? Self.extractAttr("data-endpoint", in: html))?
            .replacingOccurrences(of: "&amp;", with: "&")
        let endpointURL: URL
        if let rawEndpoint, !rawEndpoint.isEmpty, let u = URL(string: rawEndpoint, relativeTo: resolvedPageURL)?.absoluteURL {
            endpointURL = u
        } else {
            endpointURL = Self.baseURL.appendingPathComponent("MyAcademic/schedule/data")
        }

        let csrf = Self.extractMetaContent("csrf-token", in: html) ?? ""
        DevLog.add(.imaluum, "schedule: appTag=\(appTagMatch != nil) tokenLen=\(token.count) csrfLen=\(csrf.count) endpoint=\(DevLog.exact(endpointURL)) title=\(Self.pageTitle(html))")

        var headers = [
            "X-Requested-With": "XMLHttpRequest",
            "Accept": "application/json",
            "Referer": resolvedPageURL.absoluteString
        ]
        if !token.isEmpty { headers["X-Page-Token"] = token }
        if !csrf.isEmpty { headers["X-CSRF-TOKEN"] = csrf }

        let (jsonData, _) = try await authedGet(endpointURL, headers: headers)
        do {
            let snap = try Self.parseScheduleJSON(jsonData, fallbackTerm: term)
            DevLog.add(.imaluum, "schedule: parsed classes=\(snap.timetable.classes.count) terms=\(snap.allSem.count) cur=\(snap.current.label)", ok: true)
            IMaluumStore.shared.saveSchedule(snap, isDefault: term == nil)
            IMaluumStore.shared.markSynced()
            return snap
        } catch {
            let preview = String(decoding: jsonData.prefix(200), as: UTF8.self).replacingOccurrences(of: "\n", with: " ")
            DevLog.add(.imaluum, "schedule: parse failed \(error.localizedDescription) preview=\(preview)", ok: false)
            throw error
        }
    }

    // MARK: 2. CAMs

    func fetchCAMs() async throws -> IMaluumCAMSnapshot {
        let url = Self.baseURL.appendingPathComponent("MyAcademic/cam")
        let (data, _) = try await authedGet(url)
        let html = String(decoding: data, as: UTF8.self)
        let courses = Self.parseCAMHTML(html)
        Self.logTableParse("cam", html: html, parsedCount: courses.count)
        let snap = IMaluumCAMSnapshot(courses: courses, savedAt: Date())
        IMaluumStore.shared.saveCAMs(snap)
        IMaluumStore.shared.markSynced()
        return snap
    }

    // MARK: 3. Final Exam

    func fetchFinalExam() async throws -> IMaluumExamSnapshot {
        let url = Self.baseURL.appendingPathComponent("MyAcademic/final-exam")
        let (data, _) = try await authedGet(url)
        let html = String(decoding: data, as: UTF8.self)
        let exams = Self.parseFinalExamHTML(html)
        Self.logTableParse("final-exam", html: html, parsedCount: exams.count)
        let snap = IMaluumExamSnapshot(exams: exams, savedAt: Date())
        IMaluumStore.shared.saveExams(snap)
        IMaluumStore.shared.markSynced()
        return snap
    }

    // MARK: 4. Result

    func fetchResult(term: IMaluumTerm? = nil) async throws -> IMaluumResultSnapshot {
        var urlStr = Self.baseURL.absoluteString + "/MyAcademic/result"
        if let term {
            urlStr += "?ses=\(term.ses)&sem=\(term.sem)"
        }
        guard let url = URL(string: urlStr) else {
            throw IMaluumError.parseFailed("Invalid result URL.")
        }
        let (data, _) = try await authedGet(url)
        let html = String(decoding: data, as: UTF8.self)
        let hasMarker = html.contains("window.__RESULT__")
        do {
            let snap = try Self.parseResultHTML(html, fallbackTerm: term)
            DevLog.add(.imaluum, "result: marker=\(hasMarker) subjects=\(snap.subjects.count) terms=\(snap.allSem.count) cur=\(snap.current.label)", ok: true)
            IMaluumStore.shared.saveResult(snap, isDefault: term == nil)
            IMaluumStore.shared.markSynced()
            return snap
        } catch {
            DevLog.add(.imaluum, "result: failed marker=\(hasMarker) title=\(Self.pageTitle(html)) err=\(String(describing: error))", ok: false)
            throw error
        }
    }

    // MARK: 5. MyMahallah

    func fetchMahallah() async throws -> IMaluumMahallahSnapshot {
        let url = Self.baseURL.appendingPathComponent("MyMahallah/mahallah")
        let (data, _) = try await authedGet(url)
        let html = String(decoding: data, as: UTF8.self)
        let records = Self.parseMahallahHTML(html)
        Self.logTableParse("mahallah", html: html, parsedCount: records.count)
        let snap = IMaluumMahallahSnapshot(records: records, savedAt: Date())
        IMaluumStore.shared.saveMahallah(snap)
        IMaluumStore.shared.markSynced()
        return snap
    }

    // MARK: 6. Finance PDF

    func fetchFinancePDF() async throws -> URL {
        let url = Self.baseURL.appendingPathComponent("MyFinancial")
        let (data, resp) = try await authedGet(url, headers: ["Accept": "application/pdf,*/*"])
        let ct = (resp.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let isPDFMagic = data.prefix(4) == Data([0x25, 0x50, 0x44, 0x46]) // %PDF
        DevLog.add(.imaluum, "finance: bytes=\(data.count) ct=\(ct) pdfMagic=\(isPDFMagic)", ok: ct.contains("pdf") || isPDFMagic)
        guard ct.contains("pdf") || isPDFMagic else {
            throw IMaluumError.notPDF
        }
        IMaluumStore.shared.saveFinancePDF(data)
        IMaluumStore.shared.markSynced()
        return IMaluumStore.shared.financePDFURL
    }

    // MARK: Full sync (used on Link / One-time login / Offline prefetch)

    /// Downloads all 6 iMa'luum datasets using the active session (or auto-login).
    @discardableResult
    func syncAll(quiet: Bool = false) async -> Bool {
        if !isAuthenticated && IMaluumStore.shared.mode == .autoLogin {
            do { try await ensureSession(force: false) }
            catch {
                DevLog.add(.imaluum, "syncAll: login failed \(error.localizedDescription)", ok: false)
                if !quiet { updateFailureBanner(error) }
                return false
            }
        }
        guard isAuthenticated else {
            DevLog.add(.imaluum, "syncAll: skipped (not authenticated)", ok: false)
            return false
        }

        var anyOK = false
        let pause: UInt64 = 500_000_000
        do { _ = try await fetchSchedule(term: nil); anyOK = true } catch { DevLog.add(.imaluum, "syncAll schedule err: \(error.localizedDescription)", ok: false) }
        try? await Task.sleep(nanoseconds: pause)
        do { _ = try await fetchCAMs(); anyOK = true } catch { DevLog.add(.imaluum, "syncAll cam err: \(error.localizedDescription)", ok: false) }
        try? await Task.sleep(nanoseconds: pause)
        do { _ = try await fetchFinalExam(); anyOK = true } catch { DevLog.add(.imaluum, "syncAll final-exam err: \(error.localizedDescription)", ok: false) }
        try? await Task.sleep(nanoseconds: pause)
        do { _ = try await fetchResult(term: nil); anyOK = true } catch { DevLog.add(.imaluum, "syncAll result err: \(error.localizedDescription)", ok: false) }
        try? await Task.sleep(nanoseconds: pause)
        do { _ = try await fetchMahallah(); anyOK = true } catch { DevLog.add(.imaluum, "syncAll mahallah err: \(error.localizedDescription)", ok: false) }
        try? await Task.sleep(nanoseconds: pause)
        do { _ = try await fetchFinancePDF(); anyOK = true } catch { DevLog.add(.imaluum, "syncAll finance err: \(error.localizedDescription)", ok: false) }
        return anyOK
    }

    func updateFailureBanner(_ error: Error) {
        if !OfflineNet.shared.online {
            IMaluumStore.shared.bannerMessage = "Offline · showing last saved iMa'luum info"
        } else if case IMaluumError.rateLimited = error {
            IMaluumStore.shared.bannerMessage = "iMa'luum rate-limited (HTTP 429) · wait a moment"
        } else if case IMaluumError.badCredentials = error {
            IMaluumStore.shared.bannerMessage = "Unable to sign in (wrong password) · showing last saved info"
        } else if case IMaluumError.parseFailed(let msg) = error {
            IMaluumStore.shared.bannerMessage = "\(msg) · showing last saved info"
        } else if case IMaluumError.notPDF = error {
            IMaluumStore.shared.bannerMessage = "Statement PDF unavailable · showing last saved info"
        } else if case IMaluumError.loginFailed(let msg) = error {
            IMaluumStore.shared.bannerMessage = "\(msg) · showing last saved info"
        } else {
            IMaluumStore.shared.bannerMessage = "Unable to sign in to iMa'luum · showing last saved info"
        }
    }

    // MARK: - Parsers

    private struct RawScheduleEnvelope: Decodable {
        let data: RawScheduleData?
    }
    private struct RawScheduleData: Decodable {
        let ses: LossyString?
        let sem: LossyString?
        let all_sem: [RawTerm]?
        let subjects: [RawScheduleSubject]?
    }
    private struct RawTerm: Decodable {
        let ses: LossyString?
        let sem: LossyString?
    }
    private struct RawScheduleSubject: Decodable {
        let code: LossyString?
        let sect: LossyString?
        let stat: LossyString?
        let title: LossyString?
        let chr: LossyString?
        let schedule: [RawScheduleSlot]?
    }
    private struct RawScheduleSlot: Decodable {
        let day: LossyString?
        let start: LossyString?
        let ends: LossyString?
        let lect: LossyString?
        let venue: LossyString?
    }

    static func parseScheduleJSON(_ data: Data, fallbackTerm: IMaluumTerm?) throws -> IMaluumScheduleSnapshot {
        let dec = JSONDecoder()
        let d: RawScheduleData
        if let env = try? dec.decode(RawScheduleEnvelope.self, from: data), let inner = env.data {
            d = inner
        } else if let direct = try? dec.decode(RawScheduleData.self, from: data), direct.subjects != nil {
            d = direct
        } else {
            let preview = String(decoding: data.prefix(120), as: UTF8.self).replacingOccurrences(of: "\n", with: " ")
            throw IMaluumError.parseFailed("Unexpected timetable response: \(preview)")
        }
        let ses = d.ses?.value ?? fallbackTerm?.ses ?? ""
        let sem = d.sem?.value ?? fallbackTerm?.sem ?? ""
        let current = IMaluumTerm(ses: ses, sem: sem)
        let allSem = (d.all_sem ?? []).compactMap { t -> IMaluumTerm? in
            let s = t.ses?.value ?? "", m = t.sem?.value ?? ""
            return (!s.isEmpty && !m.isEmpty) ? IMaluumTerm(ses: s, sem: m) : nil
        }

        var classes: [TimetableClass] = []
        for subj in d.subjects ?? [] {
            let status = (subj.stat?.value ?? "").lowercased()
            if status.contains("withdraw") || status.contains("drop") { continue }
            let code = (subj.code?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else { continue }
            let sect = Int((subj.sect?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let title = (subj.title?.value ?? code).trimmingCharacters(in: .whitespacesAndNewlines)
            let credit = Double((subj.chr?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0

            for slot in subj.schedule ?? [] {
                let dayStr = (slot.day?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let startStr = (slot.start?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let endStr = (slot.ends?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let venue = (slot.venue?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let days = parseDayNumbers(dayStr)
                guard !days.isEmpty,
                      let startMin = parseHHMM(startStr),
                      let endMin = parseHHMM(endStr),
                      endMin > startMin else { continue }
                for dayNum in days {
                    let c = TimetableClass(
                        code: code, section: sect, title: title, credit: credit,
                        day: dayNum, startMin: startMin, endMin: endMin, venue: venue
                    )
                    if !classes.contains(where: { $0.id == c.id }) { classes.append(c) }
                }
            }
        }
        classes.sort { ($0.day, $0.startMin) < ($1.day, $1.startMin) }
        let timetable = TimetableData(session: ses, semester: sem, classes: classes, updated: Date())
        return IMaluumScheduleSnapshot(current: current, allSem: allSem, timetable: timetable, savedAt: Date())
    }

    static func parseDayNumbers(_ raw: String) -> [Int] {
        let s = raw.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s != "-" else { return [] }
        let full: [String: Int] = [
            "MON": 1, "MONDAY": 1,
            "TUE": 2, "TUES": 2, "TUESDAY": 2,
            "WED": 3, "WEDNESDAY": 3,
            "THU": 4, "THUR": 4, "THURS": 4, "THURSDAY": 4,
            "FRI": 5, "FRIDAY": 5,
            "SAT": 6, "SATURDAY": 6,
            "SUN": 7, "SUNDAY": 7
        ]
        if let n = full[s] { return [n] }
        let short: [String: Int] = [
            "M": 1, "MON": 1,
            "T": 2, "TUE": 2,
            "W": 3, "WED": 3,
            "TH": 4, "THU": 4, "THUR": 4,
            "F": 5, "FRI": 5,
            "S": 6, "SAT": 6,
            "SU": 7, "SUN": 7
        ]
        let parts = s.split(whereSeparator: { $0 == "-" || $0 == "," || $0 == "/" || $0 == " " })
        var out: [Int] = []
        for p in parts {
            if let n = short[String(p)], !out.contains(n) { out.append(n) }
        }
        return out
    }

    /// Parses "830", "0830", "1000", "1400", "15:20" -> minutes after midnight.
    static func parseHHMM(_ raw: String) -> Int? {
        let digits = raw.filter { $0.isNumber }
        guard digits.count == 3 || digits.count == 4 else { return nil }
        let hStr = digits.count == 3 ? String(digits.prefix(1)) : String(digits.prefix(2))
        let mStr = String(digits.suffix(2))
        guard let h = Int(hStr), let m = Int(mStr), (0...23).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }

    /// Strips `<thead>...</thead>` so rows work whether or not the server emits explicit `<tbody>...</tbody>` tags.
    private static func dataTableRows(in html: String) -> [[String]] {
        let tables = allMatches(#"<table\b[^>]*>(.*?)</table>"#, in: html)
        var out: [[String]] = []
        for t in tables {
            var body = t[1]
            if let tb = firstMatch(#"<tbody\b[^>]*>(.*?)</tbody>"#, in: body, group: 1) {
                body = tb
            } else {
                body = body.replacingOccurrences(of: #"(?s)<thead\b[^>]*>.*?</thead>"#, with: "", options: [.regularExpression, .caseInsensitive])
            }
            out.append(contentsOf: allMatches(#"<tr\b([^>]*)>(.*?)</tr>"#, in: body))
        }
        return out
    }

    static func parseCAMHTML(_ html: String) -> [IMaluumCAMCourse] {
        let rows = dataTableRows(in: html)
        var courses: [IMaluumCAMCourse] = []

        for row in rows {
            let attrs = row[1].lowercased()
            let cells = extractTDs(row[2])
            guard cells.count >= 5 else { continue }
            let code = cells[0]
            let isCourseRow = attrs.contains("lightgrey") || attrs.contains("lightgray") || !code.isEmpty
            if isCourseRow && !code.isEmpty {
                courses.append(IMaluumCAMCourse(
                    code: code,
                    section: cells[1],
                    name: cells[2],
                    creditHour: cells[3],
                    carryMark: cells[4],
                    items: []
                ))
            } else if !courses.isEmpty {
                let itemName = cells[2]
                if !itemName.isEmpty {
                    courses[courses.count - 1].items.append(IMaluumCAMItem(
                        name: itemName,
                        markingScore: cells[3],
                        actualScore: cells[4]
                    ))
                }
            }
        }
        return courses
    }

    static func parseFinalExamHTML(_ html: String) -> [IMaluumExamItem] {
        let rows = dataTableRows(in: html)
        var out: [IMaluumExamItem] = []
        for row in rows {
            let cells = extractTDs(row[2])
            guard cells.count >= 7, !cells[0].isEmpty else { continue }
            out.append(IMaluumExamItem(
                code: cells[0], name: cells[1], section: cells[2],
                date: cells[3], time: cells[4], venue: cells[5], seat: cells[6]
            ))
        }
        return out
    }

    private struct RawResultPayload: Decodable {
        let label: LossyString?
        let current: RawTerm?
        let data: RawResultData?
    }
    private struct RawResultData: Decodable {
        let all_sem: [RawTerm]?
        let subjects: [RawResultSubject]?
        let cgpa: [RawResultCGPA]?
        let block: [RawResultBlock]?
    }
    private struct RawResultSubject: Decodable {
        let code: LossyString?
        let title: LossyString?
        let grade: LossyString?
        let chr: LossyString?
    }
    private struct RawResultCGPA: Decodable {
        let tot_pts: LossyString?
        let tot_hrs: LossyString?
        let gpa: LossyString?
        let status: LossyString?
        let remark: LossyString?
        let cc_pts: LossyString?
        let cc_hrs: LossyString?
        let cgpa: LossyString?
    }
    private struct RawResultBlock: Decodable {
        let msg: LossyString?

        private enum CodingKeys: String, CodingKey { case msg }

        init(from decoder: Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) {
                msg = nil
                _ = s
                self.fallback = s
            } else if let c = try? decoder.container(keyedBy: CodingKeys.self) {
                msg = try? c.decode(LossyString.self, forKey: .msg)
                self.fallback = nil
            } else {
                msg = nil
                self.fallback = nil
            }
        }
        let fallback: String?
        var text: String { msg?.value ?? fallback ?? "" }
    }

    static func parseResultHTML(_ html: String, fallbackTerm: IMaluumTerm?) throws -> IMaluumResultSnapshot {
        guard let jsExpr = extractJSObject(after: "window.__RESULT__", in: html) else {
            throw IMaluumError.parseFailed("Couldn't read result data from iMa'luum.")
        }
        // Laravel Blade may emit a JS object literal (unquoted keys / trailing commas), so normalize via JavaScriptCore
        let strictJSON: String
        if let ctx = JSContext(),
           let val = ctx.evaluateScript("JSON.stringify(\(jsExpr))"),
           !val.isUndefined, !val.isNull,
           let s = val.toString(), s.first == "{" {
            strictJSON = s
        } else {
            strictJSON = jsExpr
        }
        guard let jsonData = strictJSON.data(using: .utf8) else {
            throw IMaluumError.parseFailed("Couldn't read result data from iMa'luum.")
        }
        let payload = try JSONDecoder().decode(RawResultPayload.self, from: jsonData)
        let ses = payload.current?.ses?.value ?? fallbackTerm?.ses ?? ""
        let sem = payload.current?.sem?.value ?? fallbackTerm?.sem ?? ""
        let current = IMaluumTerm(ses: ses, sem: sem)
        let allSem = (payload.data?.all_sem ?? []).compactMap { t -> IMaluumTerm? in
            let s = t.ses?.value ?? "", m = t.sem?.value ?? ""
            return (!s.isEmpty && !m.isEmpty) ? IMaluumTerm(ses: s, sem: m) : nil
        }
        let subjects = (payload.data?.subjects ?? []).map {
            IMaluumResultSubject(
                code: $0.code?.value ?? "",
                title: $0.title?.value ?? "",
                grade: $0.grade?.value ?? "",
                chr: $0.chr?.value ?? ""
            )
        }
        let summary = payload.data?.cgpa?.first.map {
            IMaluumResultSummary(
                totalPoints: $0.tot_pts?.value ?? "",
                totalHours: $0.tot_hrs?.value ?? "",
                gpa: $0.gpa?.value ?? "",
                status: $0.status?.value ?? "",
                remark: $0.remark?.value ?? "",
                cumulativePoints: $0.cc_pts?.value ?? "",
                cumulativeHours: $0.cc_hrs?.value ?? "",
                cgpa: $0.cgpa?.value ?? ""
            )
        }
        let blocks = (payload.data?.block ?? []).compactMap { b -> String? in
            let m = b.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return m.isEmpty ? nil : m
        }
        return IMaluumResultSnapshot(
            label: payload.label?.value ?? "Sem",
            current: current,
            allSem: allSem,
            subjects: subjects,
            summary: summary,
            blockMessages: blocks,
            savedAt: Date()
        )
    }

    static func parseMahallahHTML(_ html: String) -> [IMaluumMahallahRecord] {
        let rows = dataTableRows(in: html)
        var out: [IMaluumMahallahRecord] = []
        for row in rows {
            let cells = extractTDs(row[2])
            guard cells.count >= 8, !cells[0].isEmpty else { continue }
            out.append(IMaluumMahallahRecord(
                mahallah: cells[0], block: cells[1], status: cells[2],
                checkinDate: cells[3], checkoutDate: cells[4],
                room: cells[5], compartment: cells[6], semYear: cells[7]
            ))
        }
        return out
    }

    // MARK: - Tiny HTML / JS extractors

    private static func pageTitle(_ html: String) -> String {
        cleanHTML(firstMatch(#"<title\b[^>]*>(.*?)</title>"#, in: html, group: 1) ?? "")
    }

    private static func logTableParse(_ tag: String, html: String, parsedCount: Int) {
        let tables = allMatches(#"<table\b[^>]*>(.*?)</table>"#, in: html)
        let rows = dataTableRows(in: html)
        let hasTbody = html.lowercased().contains("<tbody")
        if parsedCount > 0 {
            DevLog.add(.imaluum, "\(tag): parsed=\(parsedCount) tables=\(tables.count) rows=\(rows.count) tbody=\(hasTbody) len=\(html.count)", ok: true)
        } else {
            let sample = tables.first.map { String(cleanHTML($0[1]).prefix(160)) } ?? String(cleanHTML(html).prefix(160))
            DevLog.add(.imaluum, "\(tag): parsed=0 tables=\(tables.count) rows=\(rows.count) tbody=\(hasTbody) len=\(html.count) title=\(pageTitle(html)) sample=\(sample)", ok: false)
        }
    }

    private static func extractAttr(_ name: String, in html: String) -> String? {
        firstMatch(#"\b\#(name)\s*=\s*["']([^"']*)["']"#, in: html, group: 1)
    }

    private static func extractMetaContent(_ name: String, in html: String) -> String? {
        guard let tag = firstMatch(#"<meta\b[^>]*\bname\s*=\s*["']\#(name)["'][^>]*>"#, in: html, group: 0) else { return nil }
        return extractAttr("content", in: tag)
    }

    private static func extractTDs(_ rowHTML: String) -> [String] {
        allMatches(#"<td\b[^>]*>(.*?)</td>"#, in: rowHTML).map { cleanHTML($0[1]) }
    }

    private static func cleanHTML(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
        return t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstMatch(_ pattern: String, in text: String, group: Int) -> String? {
        guard let rx = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return nil }
        let ns = text as NSString
        guard let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > group, m.range(at: group).location != NSNotFound else { return nil }
        return ns.substring(with: m.range(at: group))
    }

    private static func allMatches(_ pattern: String, in text: String) -> [[String]] {
        guard let rx = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        return rx.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
            }
        }
    }

    /// Extracts a balanced JSON `{...}` object assigned after a marker like `window.__RESULT__`,
    /// supporting both direct object literals and `JSON.parse("...")`.
    private static func extractJSObject(after marker: String, in html: String) -> String? {
        guard let markerRange = html.range(of: marker) else { return nil }
        let after = html[markerRange.upperBound...]
        let trimmed = after.drop(while: { $0.isWhitespace || $0 == "=" })

        // Support window.__RESULT__ = JSON.parse("...") or JSON.parse('...')
        if trimmed.hasPrefix("JSON.parse(") {
            let inside = trimmed.dropFirst("JSON.parse(".count).drop(while: { $0.isWhitespace })
            guard let quote = inside.first, quote == "\"" || quote == "'" else { return nil }
            var raw = ""
            var escaped = false
            var idx = inside.index(after: inside.startIndex)
            while idx < inside.endIndex {
                let ch = inside[idx]
                if escaped {
                    raw.append("\\")
                    raw.append(ch)
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == quote {
                    break
                } else {
                    raw.append(ch)
                }
                idx = inside.index(after: idx)
            }
            let wrapped = "\"\(raw)\""
            if let data = wrapped.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(String.self, from: data) {
                return decoded
            }
            return raw
        }

        guard let braceStart = trimmed.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = braceStart
        while idx < html.endIndex {
            let ch = html[idx]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                else if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(html[braceStart...idx])
                    }
                }
            }
            idx = html.index(after: idx)
        }
        return nil
    }

    private static func urlEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}
