import Foundation
import SwiftUI

// MARK: - Tolerant JSON decoders

struct QuizFlexDouble: Decodable, Hashable {
    let value: Double?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            value = nil
        } else if let d = try? c.decode(Double.self) {
            value = d
        } else if let i = try? c.decode(Int.self) {
            value = Double(i)
        } else if let s = try? c.decode(String.self) {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "-" {
                value = nil
            } else {
                value = Double(trimmed.replacingOccurrences(of: ",", with: "."))
            }
        } else {
            value = nil
        }
    }
}

struct QuizFlexString: Decodable, Hashable {
    let value: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            value = ""
        } else if let s = try? c.decode(String.self) {
            value = s
        } else if let i = try? c.decode(Int.self) {
            value = String(i)
        } else if let d = try? c.decode(Double.self) {
            if d == d.rounded() {
                value = String(Int(d))
            } else {
                value = String(d)
            }
        } else if let b = try? c.decode(Bool.self) {
            value = b ? "1" : "0"
        } else {
            value = ""
        }
    }
}

// MARK: - Duration & countdown formatting

func quizFormatDuration(_ seconds: Int) -> String {
    guard seconds > 0 else { return "-" }
    let days = seconds / 86400
    let hours = (seconds % 86400) / 3600
    let mins = (seconds % 3600) / 60
    let secs = seconds % 60
    var parts: [String] = []
    if days > 0 { parts.append("\(days) \(days == 1 ? "day" : "days")") }
    if hours > 0 { parts.append("\(hours) \(hours == 1 ? "hr" : "hrs")") }
    if mins > 0 { parts.append("\(mins) \(mins == 1 ? "min" : "mins")") }
    if parts.isEmpty && secs > 0 { parts.append("\(secs) \(secs == 1 ? "sec" : "secs")") }
    return parts.joined(separator: " ")
}

func quizFormatCountdown(_ seconds: Int) -> String {
    let s = max(0, seconds)
    let h = s / 3600
    let m = (s % 3600) / 60
    let sec = s % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, sec)
    }
    return String(format: "%02d:%02d", m, sec)
}

// MARK: - Moodle Quiz Models

struct QuizWarning: Decodable {
    let item: String?
    let itemid: Int?
    let warningcode: String?
    let message: String?
}

struct QuizNameValue: Decodable, Hashable {
    let name: String?
    let value: QuizFlexString?
}

struct QuizListResp: Decodable {
    let quizzes: [QuizInfo]
    let warnings: [QuizWarning]?
}

struct QuizInfo: Decodable, Identifiable {
    let id: Int
    let course: Int?
    let coursemodule: Int?
    let name: String
    let intro: String?
    let introfiles: [FileRef]?
    let timeopen: Int?
    let timeclose: Int?
    let timelimit: Int?
    let overduehandling: String?
    let graceperiod: Int?
    let preferredbehaviour: String?
    let canredoquestions: Int?
    let attempts: Int?
    let attemptonlast: Int?
    let grademethod: Int?
    let decimalpoints: Int?
    let questiondecimalpoints: Int?
    let sumgrades: QuizFlexDouble?
    let grade: QuizFlexDouble?
    let hasfeedback: Int?
    let hasquestions: Int?
    let navmethod: String?
    let shuffleanswers: Int?
    let questionsperpage: Int?

    var isSequential: Bool {
        navmethod?.lowercased() == "sequential"
    }

    var gradeMethodText: String {
        switch grademethod {
        case 1: return "Highest grade"
        case 2: return "Average grade"
        case 3: return "First attempt"
        case 4: return "Last attempt"
        default: return "Highest grade"
        }
    }

    var formattedTimeLimit: String? {
        guard let limit = timelimit, limit > 0 else { return nil }
        return quizFormatDuration(limit)
    }

    func scaledGrade(for attemptSumGrades: Double) -> Double? {
        guard let total = sumgrades?.value, let maxGrade = grade?.value, total > 0, maxGrade > 0 else {
            return nil
        }
        return (attemptSumGrades / total) * maxGrade
    }

    func formatMark(_ value: Double, decimals: Int? = nil) -> String {
        let dp = max(0, min(5, decimals ?? decimalpoints ?? 2))
        if dp == 0 || value == value.rounded() && dp <= 2 && value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.\(dp)f", value)
        }
        return String(format: "%.\(dp)f", value)
    }
}

struct QuizAccessInfo: Decodable {
    let canattempt: FlexBool?
    let canmanage: FlexBool?
    let canpreview: FlexBool?
    let canreviewmyattempts: FlexBool?
    let canviewreports: FlexBool?
    let accessrules: [String]?
    let activerulenames: [String]?
    let preventaccessreasons: [String]?
    let warnings: [QuizWarning]?

    var needsPassword: Bool {
        (activerulenames ?? []).contains { $0.localizedCaseInsensitiveContains("password") }
    }

    var needsHonestyCheck: Bool {
        (activerulenames ?? []).contains { $0.localizedCaseInsensitiveContains("honesty") }
    }

    var requiresSEB: Bool {
        (activerulenames ?? []).contains {
            $0.localizedCaseInsensitiveContains("seb") || $0.localizedCaseInsensitiveContains("safebrowser")
        } || (preventaccessreasons ?? []).contains {
            $0.localizedCaseInsensitiveContains("Safe Exam Browser")
        }
    }
}

struct QuizAttemptAccessInfo: Decodable {
    let endtime: Int?
    let isfinished: FlexBool?
    let ispreflightcheckrequired: FlexBool?
    let preventnewattemptreasons: [String]?
    let warnings: [QuizWarning]?
}

struct QuizAttemptsResp: Decodable {
    let attempts: [QuizAttempt]
    let warnings: [QuizWarning]?
}

struct QuizAttempt: Decodable, Identifiable, Hashable {
    let id: Int
    let quiz: Int?
    let userid: Int?
    let attempt: Int?
    let uniqueid: Int?
    let layout: String?
    let currentpage: Int?
    let preview: Int?
    let state: String?
    let timestart: Int?
    let timefinish: Int?
    let timemodified: Int?
    let timecheckstate: Int?
    let sumgrades: QuizFlexDouble?

    var isInProgress: Bool { state == "inprogress" || state == "overdue" }
    var isFinished: Bool { state == "finished" }
    var isOverdue: Bool { state == "overdue" }
    var isAbandoned: Bool { state == "abandoned" }

    var stateTitle: String {
        switch state {
        case "inprogress": return "In progress"
        case "overdue": return "Overdue"
        case "finished": return "Finished"
        case "abandoned": return "Never submitted"
        default: return (state ?? "Unknown").capitalized
        }
    }

    var stateColor: Color {
        switch state {
        case "inprogress": return Tone.amber
        case "overdue", "abandoned": return Tone.red
        case "finished": return Tone.green
        default: return Theme.muted
        }
    }

    var totalPages: Int {
        guard let layout, !layout.isEmpty else { return 1 }
        let pages = layout.split(separator: "0").filter { !$0.trimmingCharacters(in: CharacterSet(charactersIn: ",")).isEmpty }
        return max(1, pages.count)
    }

    var durationText: String? {
        guard let start = timestart, let finish = timefinish, start > 0, finish >= start else { return nil }
        return quizFormatDuration(max(1, finish - start))
    }
}

struct QuizBestGradeResp: Decodable {
    let hasgrade: FlexBool?
    let grade: QuizFlexDouble?
    let gradetopass: QuizFlexDouble?
    let warnings: [QuizWarning]?
}

struct QuizFeedbackResp: Decodable {
    let feedbacktext: String?
    let feedbackinlinefiles: [FileRef]?
    let warnings: [QuizWarning]?
}

struct QuizReviewOptionsResp: Decodable {
    let someoptions: [QuizNameValue]?
    let alloptions: [QuizNameValue]?

    func allAllows(_ name: String) -> Bool {
        alloptions?.first(where: { $0.name == name })?.value?.value == "1"
    }

    func someAllow(_ name: String) -> Bool {
        someoptions?.first(where: { $0.name == name })?.value?.value == "1"
    }
}

struct QuizStartAttemptResp: Decodable {
    let attempt: QuizAttempt
    let warnings: [QuizWarning]?
}

enum QuizQuestionOutcome: Hashable {
    case correct, partial, incorrect, answered, unanswered, needsGrading, info
}

struct QuizQuestion: Decodable, Identifiable {
    let slot: Int
    let type: String?
    let page: Int?
    let questionnumber: String?
    let number: Int?
    let html: String?
    let sequencecheck: Int?
    let lastactiontime: Int?
    let hasautosavedstep: FlexBool?
    let flagged: FlexBool?
    let state: String?
    let stateclass: String?
    let status: String?
    let blockedbyprevious: FlexBool?
    let mark: QuizFlexString?
    let maxmark: QuizFlexDouble?
    let settings: String?

    var id: Int { slot }

    var displayNumber: String {
        if let qn = questionnumber?.trimmingCharacters(in: .whitespacesAndNewlines), !qn.isEmpty {
            return qn
        }
        if let number, number > 0 { return String(number) }
        return String(slot)
    }

    var isDescription: Bool {
        type?.lowercased() == "description"
    }

    var outcome: QuizQuestionOutcome {
        if isDescription { return .info }
        let sc = (stateclass ?? "").lowercased()
        let st = (state ?? "").lowercased()
        let statusLower = (status ?? "").lowercased()

        if sc.contains("partiallycorrect") || st.contains("partial") { return .partial }
        if sc.contains("incorrect") || sc == "notanswered" && st.contains("gaveup") || st.contains("wrong") {
            return .incorrect
        }
        if sc == "correct" || st.contains("gradedright") || st.contains("mangrright") { return .correct }
        if sc.contains("requiresgrading") || st.contains("needsgrading") || statusLower.contains("requires grading") {
            return .needsGrading
        }
        if sc.contains("notyetanswered") || sc.contains("notanswered") || sc.contains("todo")
            || statusLower.contains("not yet answered") || statusLower.contains("not answered") {
            return .unanswered
        }
        if sc.contains("answersaved") || sc.contains("complete") || sc.contains("invalid")
            || statusLower.contains("saved") || statusLower.contains("complete") {
            return .answered
        }
        if sc.contains("incorrect") { return .incorrect }
        return .unanswered
    }

    var outcomeColor: Color {
        switch outcome {
        case .correct: return Tone.green
        case .partial: return Tone.amber
        case .incorrect: return Tone.red
        case .answered: return Tone.blue
        case .needsGrading: return Tone.amber
        case .unanswered, .info: return Theme.muted
        }
    }

    var statusLabel: String {
        if let s = status?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        switch outcome {
        case .correct: return "Correct"
        case .partial: return "Partially correct"
        case .incorrect: return "Incorrect"
        case .answered: return "Answer saved"
        case .needsGrading: return "Requires grading"
        case .unanswered: return "Not yet answered"
        case .info: return "Information"
        }
    }
}

struct QuizAttemptDataResp: Decodable {
    let attempt: QuizAttempt
    let messages: [String]?
    let nextpage: Int
    let questions: [QuizQuestion]
    let warnings: [QuizWarning]?
}

struct QuizAttemptSummaryResp: Decodable {
    let questions: [QuizQuestion]
    let warnings: [QuizWarning]?
}

struct QuizProcessResp: Decodable {
    let state: String
    let warnings: [QuizWarning]?
}

struct QuizSaveResp: Decodable {
    let status: FlexBool?
    let warnings: [QuizWarning]?
}

struct QuizAdditionalData: Decodable, Identifiable {
    let id: String
    let title: String
    let content: String
}

struct QuizAttemptReviewResp: Decodable {
    let grade: QuizFlexString?
    let attempt: QuizAttempt
    let additionaldata: [QuizAdditionalData]?
    let questions: [QuizQuestion]
    let warnings: [QuizWarning]?
}

struct QuizPreflightData: Equatable {
    var password: String = ""
    var honestyChecked: Bool = false

    var params: [[String: String]] {
        var list: [[String: String]] = []
        if !password.isEmpty {
            list.append(["name": "quizpassword", "value": password])
        }
        if honestyChecked {
            list.append(["name": "honestycheck", "value": "1"])
        }
        return list
    }
}

// MARK: - Moodle Quiz Web Service Endpoints

extension MoodleAPI {
    func quizList(courseId: Int) async throws -> [QuizInfo] {
        let r: QuizListResp = try await call("mod_quiz_get_quizzes_by_courses", ["courseids": [courseId]])
        return r.quizzes
    }

    func quizAccessInfo(quizId: Int) async throws -> QuizAccessInfo {
        try await call("mod_quiz_get_quiz_access_information", ["quizid": quizId])
    }

    func quizAttemptAccessInfo(quizId: Int, attemptId: Int) async throws -> QuizAttemptAccessInfo {
        try await call("mod_quiz_get_attempt_access_information", ["quizid": quizId, "attemptid": attemptId])
    }

    func quizUserAttempts(quizId: Int, userid: Int) async throws -> [QuizAttempt] {
        let r: QuizAttemptsResp = try await call("mod_quiz_get_user_attempts", [
            "quizid": quizId,
            "userid": userid,
            "status": "all",
            "includepreviews": 1
        ])
        return r.attempts
    }

    func quizBestGrade(quizId: Int, userid: Int) async throws -> QuizBestGradeResp {
        try await call("mod_quiz_get_user_best_grade", ["quizid": quizId, "userid": userid])
    }

    func quizFeedback(quizId: Int, grade: Double) async throws -> QuizFeedbackResp {
        try await call("mod_quiz_get_quiz_feedback_for_grade", ["quizid": quizId, "grade": grade])
    }

    func quizCombinedReviewOptions(quizId: Int) async throws -> QuizReviewOptionsResp {
        try await call("mod_quiz_get_combined_review_options", ["quizid": quizId])
    }

    func quizStartAttempt(quizId: Int, preflight: QuizPreflightData) async throws -> QuizAttempt {
        var params: [String: Any] = ["quizid": quizId]
        if !preflight.params.isEmpty { params["preflightdata"] = preflight.params }
        let r: QuizStartAttemptResp = try await call("mod_quiz_start_attempt", params)
        return r.attempt
    }

    func quizAttemptData(attemptId: Int, page: Int, preflight: QuizPreflightData) async throws -> QuizAttemptDataResp {
        var params: [String: Any] = ["attemptid": attemptId, "page": page]
        if !preflight.params.isEmpty { params["preflightdata"] = preflight.params }
        return try await call("mod_quiz_get_attempt_data", params)
    }

    func quizAttemptSummary(attemptId: Int, preflight: QuizPreflightData) async throws -> QuizAttemptSummaryResp {
        var params: [String: Any] = ["attemptid": attemptId]
        if !preflight.params.isEmpty { params["preflightdata"] = preflight.params }
        return try await call("mod_quiz_get_attempt_summary", params)
    }

    func quizSaveAttempt(attemptId: Int, data: [[String: String]], preflight: QuizPreflightData) async throws {
        var params: [String: Any] = ["attemptid": attemptId, "data": data]
        if !preflight.params.isEmpty { params["preflightdata"] = preflight.params }
        let _: QuizSaveResp = try await call("mod_quiz_save_attempt", params)
    }

    func quizProcessAttempt(attemptId: Int, data: [[String: String]], finish: Bool, timeup: Bool, preflight: QuizPreflightData) async throws -> QuizProcessResp {
        var params: [String: Any] = [
            "attemptid": attemptId,
            "data": data,
            "finishattempt": finish ? 1 : 0,
            "timeup": timeup ? 1 : 0
        ]
        if !preflight.params.isEmpty { params["preflightdata"] = preflight.params }
        return try await call("mod_quiz_process_attempt", params)
    }

    func quizAttemptReview(attemptId: Int, page: Int = -1) async throws -> QuizAttemptReviewResp {
        try await call("mod_quiz_get_attempt_review", ["attemptid": attemptId, "page": page])
    }

    func quizUpdateFlag(qubaid: Int, questionid: Int, qaid: Int, slot: Int, checksum: String, newState: Bool) async throws {
        _ = try await raw("core_question_update_flag", [
            "qubaid": qubaid,
            "questionid": questionid,
            "qaid": qaid,
            "slot": slot,
            "checksum": checksum,
            "newstate": newState ? 1 : 0
        ])
    }

    func quizView(quizId: Int) {
        Task { _ = try? await raw("mod_quiz_view_quiz", ["quizid": quizId]) }
    }

    func quizViewAttempt(attemptId: Int, page: Int, preflight: QuizPreflightData) {
        Task {
            var params: [String: Any] = ["attemptid": attemptId, "page": page]
            if !preflight.params.isEmpty { params["preflightdata"] = preflight.params }
            _ = try? await raw("mod_quiz_view_attempt", params)
        }
    }

    func quizViewAttemptSummary(attemptId: Int, preflight: QuizPreflightData) {
        Task {
            var params: [String: Any] = ["attemptid": attemptId]
            if !preflight.params.isEmpty { params["preflightdata"] = preflight.params }
            _ = try? await raw("mod_quiz_view_attempt_summary", params)
        }
    }

    func quizViewAttemptReview(attemptId: Int) {
        Task { _ = try? await raw("mod_quiz_view_attempt_review", ["attemptid": attemptId]) }
    }
}
