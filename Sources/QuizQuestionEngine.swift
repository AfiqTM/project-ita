import SwiftUI
import WebKit
import UniformTypeIdentifiers

// MARK: - Parsed Question Models

struct QuizFlagPostData: Equatable {
    let qubaid: Int
    let questionId: Int
    let qaId: Int
    let slot: Int
    let checksum: String
}

struct QuizActionButton: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let label: String
    let isPrimary: Bool
}

struct QuizChoiceOption: Identifiable, Equatable {
    var id: String { "\(name)|\(submitValue)" }
    let name: String
    let submitValue: String
    let numberLabel: String
    let textHTML: String
    let feedbackHTML: String?
    let initiallySelected: Bool
    let isDisabled: Bool
    let correctness: Bool? // true = correct, false = incorrect, nil = neutral
}

struct QuizSelectOption: Equatable, Hashable {
    let value: String
    let label: String
}

struct QuizMatchingRow: Identifiable, Equatable {
    var id: String { selectName }
    let promptHTML: String
    let selectName: String
    let options: [QuizSelectOption]
    let initialValue: String
    let isDisabled: Bool
    let correctness: Bool?
}

struct QuizNumericalUnit: Equatable {
    enum Mode { case radio, select }
    let mode: Mode
    let name: String
    let options: [QuizSelectOption]
    let initialValue: String
}

enum QuizQuestionBody {
    case singleChoice(inputName: String, options: [QuizChoiceOption], clearValue: String?, initialSelectedValue: String)
    case multiChoice(options: [QuizChoiceOption], hiddenZeroNames: [String])
    case shortText(inputName: String, initialValue: String, placeholder: String?, unit: QuizNumericalUnit?, correctness: Bool?)
    case essay(textareaName: String, initialText: String, formatName: String?, formatValue: String?, attachmentsName: String?, initialDraftId: Int?)
    case matching(rows: [QuizMatchingRow])
    case description
    case webFallback(rawHTML: String)
}

struct QuizParsedQuestion {
    let slot: Int
    let qtype: String
    let questionTextHTML: String
    let promptHTML: String?
    let body: QuizQuestionBody
    let hiddenInputs: [(name: String, value: String)]
    let flagInputName: String?
    let initialFlagged: Bool
    let flagPostData: QuizFlagPostData?
    let actionButtons: [QuizActionButton]
    let specificFeedbackHTML: String?
    let generalFeedbackHTML: String?
    let rightAnswerHTML: String?
    let commentHTML: String?
}

// MARK: - Moodle Question HTML Parser

enum QuizHTMLParser {

    static func parse(_ question: QuizQuestion) -> QuizParsedQuestion {
        let rawHTML = question.html ?? ""
        let qtype = (question.type ?? detectedQType(in: rawHTML)).lowercased()

        let flagData = parseFlagPostData(in: rawHTML)
        let (flagInputName, initialFlagged) = parseFlagInput(in: rawHTML, fallback: question.flagged?.value ?? false)
        let hiddenInputs = parseHiddenInputs(in: rawHTML)
        let actionButtons = parseActionButtons(in: rawHTML)

        let qtextHTML = extractFirstDiv(className: "qtext", in: rawHTML) ?? ""
        let promptHTML = extractFirstDiv(className: "prompt", in: rawHTML).flatMap { $0.plainText.isEmpty ? nil : $0 }
        let answerDiv = extractFirstDiv(className: "answer", in: rawHTML) ?? ""
        let specificFeedback = extractFirstDiv(className: "specificfeedback", in: rawHTML).flatMap { $0.plainText.isEmpty ? nil : $0 }
        let generalFeedback = extractFirstDiv(className: "generalfeedback", in: rawHTML).flatMap { $0.plainText.isEmpty ? nil : $0 }
        let rightAnswer = extractFirstDiv(className: "rightanswer", in: rawHTML).flatMap { $0.plainText.isEmpty ? nil : $0 }
        let comment = extractFirstDiv(className: "comment", in: rawHTML).flatMap { $0.plainText.isEmpty ? nil : $0 }

        let body: QuizQuestionBody
        if shouldUseWebFallback(rawHTML: rawHTML, qtype: qtype, qtextHTML: qtextHTML, answerHTML: answerDiv) {
            body = .webFallback(rawHTML: rawHTML)
        } else {
            body = parseNativeBody(qtype: qtype, rawHTML: rawHTML, answerDiv: answerDiv)
        }

        return QuizParsedQuestion(
            slot: question.slot,
            qtype: qtype,
            questionTextHTML: qtextHTML,
            promptHTML: promptHTML,
            body: body,
            hiddenInputs: hiddenInputs,
            flagInputName: flagInputName,
            initialFlagged: initialFlagged,
            flagPostData: flagData,
            actionButtons: actionButtons,
            specificFeedbackHTML: specificFeedback,
            generalFeedbackHTML: generalFeedback,
            rightAnswerHTML: rightAnswer,
            commentHTML: comment
        )
    }

    static func rewritePluginFileURLs(in html: String) -> String {
        guard html.contains("pluginfile.php") else { return html }
        let pattern = #"(?i)\b(src|href)\s*=\s*(["'])([^"']*pluginfile\.php[^"']*)\2"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return html }
        let ns = html as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let attr = ns.substring(with: m.range(at: 1))
            let quote = ns.substring(with: m.range(at: 2))
            let rawURL = ns.substring(with: m.range(at: 3)).decodedEntities
            let finalURL: String
            if rawURL.contains("token=") {
                finalURL = rawURL
            } else {
                let resolved = URL(string: rawURL, relativeTo: Site.url)?.absoluteURL.absoluteString ?? rawURL
                finalURL = MoodleAPI.shared.fileURL(resolved)?.absoluteString ?? resolved
            }
            out += "\(attr)=\(quote)\(finalURL)\(quote)"
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    // MARK: Private parsing helpers

    private static let complexQTypes: Set<String> = [
        "multianswer", "gapselect", "ddwtos", "ddimageortext", "ddmarker",
        "ordering", "calculatedmulti", "randomsamatch", "matrix", "stack",
        "formulas", "coderunner", "oumultiresponse", "pmatch"
    ]

    private static func detectedQType(in html: String) -> String {
        if let m = firstMatch(#"class\s*=\s*["'][^"']*\bque\s+([a-z0-9_]+)\b"#, in: html, options: .caseInsensitive) {
            return m.lowercased()
        }
        return ""
    }

    private static func shouldUseWebFallback(rawHTML: String, qtype: String, qtextHTML: String, answerHTML: String) -> Bool {
        if complexQTypes.contains(qtype) { return true }
        let lower = rawHTML.lowercased()
        if lower.contains("mathjax") || rawHTML.contains("\\(") || rawHTML.contains("\\[") || rawHTML.contains("$$") {
            return true
        }
        if lower.contains("<audio") || lower.contains("<video") || lower.contains("<canvas")
            || lower.contains("<iframe") || lower.contains("<svg") || lower.contains("<math") {
            return true
        }
        if lower.contains("-certainty") || lower.contains("certaintychoices") {
            return true
        }
        if qtextHTML.lowercased().contains("<table") {
            return true
        }
        if qtype != "match" && answerHTML.lowercased().contains("<table") {
            return true
        }
        return false
    }

    private static func parseNativeBody(qtype: String, rawHTML: String, answerDiv: String) -> QuizQuestionBody {
        if qtype == "description" {
            return .description
        }
        if qtype == "match" {
            let rows = parseMatchingRows(in: answerDiv)
            if !rows.isEmpty { return .matching(rows: rows) }
            return .webFallback(rawHTML: rawHTML)
        }
        if qtype == "essay" {
            if let essay = parseEssay(in: rawHTML) { return essay }
            return .webFallback(rawHTML: rawHTML)
        }
        if qtype == "shortanswer" || qtype == "numerical" || qtype == "calculated" || qtype == "calculatedsimple" {
            if let text = parseShortText(in: answerDiv) { return text }
            return .webFallback(rawHTML: rawHTML)
        }
        if qtype == "multichoice" || qtype == "truefalse" {
            if let mc = parseMultiChoice(in: rawHTML, answerDiv: answerDiv) { return mc }
            return .webFallback(rawHTML: rawHTML)
        }

        // Heuristic fallback by inspecting inputs in answerDiv
        if let mc = parseMultiChoice(in: rawHTML, answerDiv: answerDiv) { return mc }
        if let text = parseShortText(in: answerDiv) { return text }
        if let essay = parseEssay(in: rawHTML) { return essay }
        let rows = parseMatchingRows(in: answerDiv)
        if !rows.isEmpty { return .matching(rows: rows) }

        if rawHTML.range(of: #"<(?:input|select|textarea)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            // Unrecognized interactive inputs: preserve safely with WebView
            if !answerDiv.isEmpty { return .webFallback(rawHTML: rawHTML) }
        }
        return .description
    }

    private static func parseMultiChoice(in rawHTML: String, answerDiv: String) -> QuizQuestionBody? {
        let tags = findInputTags(in: answerDiv)
        let radios = tags.filter { attribute("type", in: $0)?.lowercased() == "radio" }
        let checks = tags.filter { attribute("type", in: $0)?.lowercased() == "checkbox" }

        if !radios.isEmpty {
            guard let name = radios.compactMap({ attribute("name", in: $0) }).first else { return nil }
            var clearValue: String? = nil
            var options: [QuizChoiceOption] = []

            let rowSlices = extractChoiceBlocks(in: answerDiv)
            if !rowSlices.isEmpty {
                for slice in rowSlices {
                    let rowTags = findInputTags(in: slice)
                    guard let radio = rowTags.first(where: { attribute("type", in: $0)?.lowercased() == "radio" }) else { continue }
                    let val = attribute("value", in: radio) ?? ""
                    let isClear = slice.lowercased().contains("clearchoice") || val == "-1"
                    if isClear {
                        clearValue = val
                        continue
                    }
                    let opt = makeChoiceOption(slice: slice, inputTag: radio, name: name, value: val)
                    options.append(opt)
                }
            }

            if options.isEmpty {
                for radio in radios {
                    let val = attribute("value", in: radio) ?? ""
                    if val == "-1" { clearValue = val; continue }
                    let id = attribute("id", in: radio)
                    let labelHTML = id.flatMap { extractLabelHTML(forId: $0, in: answerDiv) } ?? ""
                    options.append(QuizChoiceOption(
                        name: name,
                        submitValue: val,
                        numberLabel: "",
                        textHTML: labelHTML,
                        feedbackHTML: nil,
                        initiallySelected: hasFlagAttribute("checked", in: radio),
                        isDisabled: hasFlagAttribute("disabled", in: radio),
                        correctness: nil
                    ))
                }
            }

            // Look for clear-choice radio outside r0/r1 blocks
            if clearValue == nil {
                for r in radios {
                    if let v = attribute("value", in: r), v == "-1" { clearValue = v; break }
                }
            }
            guard !options.isEmpty else { return nil }
            let initial = options.first(where: { $0.initiallySelected })?.submitValue ?? ""
            return .singleChoice(inputName: name, options: options, clearValue: clearValue, initialSelectedValue: initial)
        }

        if !checks.isEmpty {
            var hiddenZeros: [String] = []
            for t in tags where attribute("type", in: t)?.lowercased() == "hidden" {
                if let n = attribute("name", in: t), attribute("value", in: t) == "0" {
                    hiddenZeros.append(n)
                }
            }

            var options: [QuizChoiceOption] = []
            let rowSlices = extractChoiceBlocks(in: answerDiv)
            if !rowSlices.isEmpty {
                for slice in rowSlices {
                    let rowTags = findInputTags(in: slice)
                    guard let chk = rowTags.first(where: { attribute("type", in: $0)?.lowercased() == "checkbox" }),
                          let name = attribute("name", in: chk) else { continue }
                    let val = attribute("value", in: chk) ?? "1"
                    options.append(makeChoiceOption(slice: slice, inputTag: chk, name: name, value: val))
                }
            }

            if options.isEmpty {
                for chk in checks {
                    guard let name = attribute("name", in: chk) else { continue }
                    let val = attribute("value", in: chk) ?? "1"
                    let id = attribute("id", in: chk)
                    let labelHTML = id.flatMap { extractLabelHTML(forId: $0, in: answerDiv) } ?? ""
                    options.append(QuizChoiceOption(
                        name: name,
                        submitValue: val,
                        numberLabel: "",
                        textHTML: labelHTML,
                        feedbackHTML: nil,
                        initiallySelected: hasFlagAttribute("checked", in: chk),
                        isDisabled: hasFlagAttribute("disabled", in: chk),
                        correctness: nil
                    ))
                }
            }

            guard !options.isEmpty else { return nil }
            return .multiChoice(options: options, hiddenZeroNames: hiddenZeros)
        }

        // Single-choice clear button outside answerDiv check
        _ = rawHTML
        return nil
    }

    private static func makeChoiceOption(slice: String, inputTag: String, name: String, value: String) -> QuizChoiceOption {
        let lower = slice.lowercased()
        let numberLabel = extractFirstElementText(className: "answernumber", in: slice) ?? ""
        let feedbackHTML = extractFirstDiv(className: "specificfeedback", in: slice)

        var textHTML = ""
        if let flexFill = extractFirstDiv(className: "flex-fill", in: slice), !flexFill.plainText.isEmpty {
            textHTML = flexFill
        } else if let id = attribute("id", in: inputTag), let lbl = extractLabelHTML(forId: id, in: slice) {
            textHTML = stripAnswernumberSpan(from: lbl)
        } else {
            textHTML = stripAnswernumberSpan(from: slice)
        }

        var correctness: Bool? = nil
        if lower.contains("fa-check") || lower.contains("text-success") || lower.range(of: #"\bcorrect\b"#, options: .regularExpression) != nil {
            // Careful: "incorrect" does not match "\bcorrect\b", but still check "incorrect" first
            if lower.range(of: #"\bincorrect\b"#, options: .regularExpression) != nil {
                correctness = false
            } else {
                correctness = true
            }
        } else if lower.contains("fa-times") || lower.contains("fa-remove") || lower.contains("text-danger")
                    || lower.range(of: #"\bincorrect\b"#, options: .regularExpression) != nil {
            correctness = false
        }

        return QuizChoiceOption(
            name: name,
            submitValue: value,
            numberLabel: numberLabel.trimmingCharacters(in: .whitespacesAndNewlines),
            textHTML: textHTML,
            feedbackHTML: feedbackHTML.flatMap { $0.plainText.isEmpty ? nil : $0 },
            initiallySelected: hasFlagAttribute("checked", in: inputTag),
            isDisabled: hasFlagAttribute("disabled", in: inputTag),
            correctness: correctness
        )
    }

    private static func parseShortText(in answerDiv: String) -> QuizQuestionBody? {
        let tags = findInputTags(in: answerDiv)
        guard let textInput = tags.first(where: {
            let t = attribute("type", in: $0)?.lowercased() ?? "text"
            return t == "text" || t == "number"
        }), let name = attribute("name", in: textInput) else { return nil }

        let value = (attribute("value", in: textInput) ?? "").decodedEntities
        let placeholder = attribute("placeholder", in: textInput)?.decodedEntities
        let lower = answerDiv.lowercased()
        var correctness: Bool? = nil
        if lower.range(of: #"\bincorrect\b"#, options: .regularExpression) != nil || lower.contains("fa-times") || lower.contains("fa-remove") {
            correctness = false
        } else if lower.range(of: #"\bcorrect\b"#, options: .regularExpression) != nil || lower.contains("fa-check") {
            correctness = true
        }

        // Optional unit selector for numerical questions
        var unit: QuizNumericalUnit? = nil
        if let selectMatch = firstSelectBlock(in: answerDiv), let selectName = attribute("name", in: selectMatch) {
            let opts = parseSelectOptions(in: selectMatch)
            if !opts.options.isEmpty {
                unit = QuizNumericalUnit(mode: .select, name: selectName, options: opts.options, initialValue: opts.selected)
            }
        } else {
            let unitRadios = tags.filter { attribute("type", in: $0)?.lowercased() == "radio" }
            if let unitName = unitRadios.compactMap({ attribute("name", in: $0) }).first {
                var opts: [QuizSelectOption] = []
                var initial = ""
                for r in unitRadios {
                    let v = attribute("value", in: r) ?? ""
                    let id = attribute("id", in: r)
                    let lbl = id.flatMap { extractLabelHTML(forId: $0, in: answerDiv)?.plainText } ?? v
                    opts.append(QuizSelectOption(value: v, label: lbl))
                    if hasFlagAttribute("checked", in: r) { initial = v }
                }
                if !opts.isEmpty {
                    unit = QuizNumericalUnit(mode: .radio, name: unitName, options: opts, initialValue: initial)
                }
            }
        }

        return .shortText(inputName: name, initialValue: value, placeholder: placeholder, unit: unit, correctness: correctness)
    }

    private static func parseEssay(in rawHTML: String) -> QuizQuestionBody? {
        let taPattern = #"(?is)<textarea\b([^>]*)>([\s\S]*?)</textarea\s*>"#
        guard let re = try? NSRegularExpression(pattern: taPattern),
              let m = re.firstMatch(in: rawHTML, range: NSRange(rawHTML.startIndex..., in: rawHTML)) else {
            // Sometimes an essay question has only file attachments or read-only submitted div during review
            if let answerHTML = extractFirstDiv(className: "qtype_essay_response", in: rawHTML) ?? extractFirstDiv(className: "answer", in: rawHTML),
               !answerHTML.plainText.isEmpty,
               rawHTML.range(of: #"<textarea\b"#, options: [.regularExpression, .caseInsensitive]) == nil {
                return .webFallback(rawHTML: rawHTML)
            }
            return nil
        }
        let ns = rawHTML as NSString
        let attrs = ns.substring(with: m.range(at: 1))
        guard let taName = attribute("name", in: "<textarea " + attrs + ">") else { return nil }
        let rawBody = ns.substring(with: m.range(at: 2)).decodedEntities
        let plain = rawBody.range(of: #"<[a-z][^>]*>"#, options: [.regularExpression, .caseInsensitive]) != nil
            ? rawBody.plainText : rawBody

        let hidden = parseHiddenInputs(in: rawHTML)
        let formatField = hidden.first(where: { $0.name.hasSuffix(":answerformat") })
        let attachmentsField = hidden.first(where: { $0.name.hasSuffix("_:attachments") || $0.name.hasSuffix(":attachments") })
        let draftId = attachmentsField.flatMap { Int($0.value) }

        return .essay(
            textareaName: taName,
            initialText: plain,
            formatName: formatField?.name,
            formatValue: formatField?.value,
            attachmentsName: attachmentsField?.name,
            initialDraftId: draftId
        )
    }

    private static func parseMatchingRows(in answerDiv: String) -> [QuizMatchingRow] {
        guard let trRe = try? NSRegularExpression(pattern: #"(?is)<tr\b[^>]*>([\s\S]*?)</tr\s*>"#) else { return [] }
        let ns = answerDiv as NSString
        var rows: [QuizMatchingRow] = []
        for m in trRe.matches(in: answerDiv, range: NSRange(location: 0, length: ns.length)) {
            let rowHTML = ns.substring(with: m.range(at: 1))
            let prompt = extractFirstElementHTML(tagPattern: "td", className: "text", in: rowHTML) ?? ""
            guard let selectHTML = firstSelectBlock(in: rowHTML),
                  let selectName = attribute("name", in: selectHTML) else { continue }
            let opts = parseSelectOptions(in: selectHTML)
            let isDisabled = hasFlagAttribute("disabled", in: selectHTML)
            let lower = rowHTML.lowercased()
            var correctness: Bool? = nil
            if lower.range(of: #"\bincorrect\b"#, options: .regularExpression) != nil || lower.contains("fa-times") || lower.contains("fa-remove") {
                correctness = false
            } else if lower.range(of: #"\bcorrect\b"#, options: .regularExpression) != nil || lower.contains("fa-check") {
                correctness = true
            }
            rows.append(QuizMatchingRow(
                promptHTML: prompt,
                selectName: selectName,
                options: opts.options,
                initialValue: opts.selected,
                isDisabled: isDisabled,
                correctness: correctness
            ))
        }
        return rows
    }

    private static func parseFlagPostData(in html: String) -> QuizFlagPostData? {
        for tag in findInputTags(in: html) {
            let cls = attribute("class", in: tag) ?? ""
            guard cls.contains("questionflagpostdata") else { continue }
            guard let raw = attribute("value", in: tag)?.decodedEntities else { continue }
            var dict: [String: String] = [:]
            for pair in raw.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 {
                    let k = String(kv[0]).removingPercentEncoding ?? String(kv[0])
                    let v = String(kv[1]).removingPercentEncoding ?? String(kv[1])
                    dict[k] = v
                }
            }
            if let quba = dict["qubaid"].flatMap(Int.init),
               let qid = dict["qid"].flatMap(Int.init),
               let qaid = dict["qaid"].flatMap(Int.init),
               let slot = dict["slot"].flatMap(Int.init),
               let checksum = dict["checksum"], !checksum.isEmpty {
                return QuizFlagPostData(qubaid: quba, questionId: qid, qaId: qaid, slot: slot, checksum: checksum)
            }
        }
        return nil
    }

    private static func parseFlagInput(in html: String, fallback: Bool) -> (String?, Bool) {
        for tag in findInputTags(in: html) {
            guard let name = attribute("name", in: tag), name.hasSuffix(":flagged") || name.hasSuffix("_:flagged") else { continue }
            let type = attribute("type", in: tag)?.lowercased() ?? "hidden"
            let val = attribute("value", in: tag) ?? "0"
            if type == "checkbox" {
                return (name, hasFlagAttribute("checked", in: tag))
            }
            if val == "1" {
                return (name, true)
            }
            if type == "hidden" {
                return (name, fallback)
            }
        }
        return (nil, fallback)
    }

    private static func parseHiddenInputs(in html: String) -> [(name: String, value: String)] {
        var out: [(String, String)] = []
        for tag in findInputTags(in: html) {
            guard attribute("type", in: tag)?.lowercased() == "hidden" else { continue }
            let cls = attribute("class", in: tag) ?? ""
            if cls.contains("questionflagpostdata") { continue }
            guard let name = attribute("name", in: tag), !name.isEmpty else { continue }
            if name.hasSuffix(":flagged") { continue }
            let value = (attribute("value", in: tag) ?? "").decodedEntities
            out.append((name, value))
        }
        return out
    }

    private static func parseActionButtons(in html: String) -> [QuizActionButton] {
        var buttons: [QuizActionButton] = []
        var seen: Set<String> = []
        for tag in findInputTags(in: html) {
            let type = attribute("type", in: tag)?.lowercased() ?? ""
            guard type == "submit" || type == "button",
                  let name = attribute("name", in: tag),
                  name.hasSuffix("-submit") || name.hasSuffix("-tryagain"),
                  !seen.contains(name) else { continue }
            seen.insert(name)
            let label = (attribute("value", in: tag) ?? (name.hasSuffix("-tryagain") ? "Try again" : "Check")).decodedEntities
            buttons.append(QuizActionButton(name: name, label: label, isPrimary: name.hasSuffix("-submit")))
        }
        if let re = try? NSRegularExpression(pattern: #"(?is)<button\b([^>]*)>([\s\S]*?)</button\s*>"#) {
            let ns = html as NSString
            for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                let tag = "<button " + ns.substring(with: m.range(at: 1)) + ">"
                guard let name = attribute("name", in: tag),
                      name.hasSuffix("-submit") || name.hasSuffix("-tryagain"),
                      !seen.contains(name) else { continue }
                seen.insert(name)
                let label = ns.substring(with: m.range(at: 2)).plainText
                buttons.append(QuizActionButton(
                    name: name,
                    label: label.isEmpty ? (name.hasSuffix("-tryagain") ? "Try again" : "Check") : label,
                    isPrimary: name.hasSuffix("-submit")
                ))
            }
        }
        return buttons
    }

    // MARK: Tag & Balanced HTML Scanners

    private static func findInputTags(in html: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"<input\b[^>]*>"#, options: .caseInsensitive) else { return [] }
        let ns = html as NSString
        return re.matches(in: html, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        AppLinks.attribute(name, in: tag)
    }

    private static func hasFlagAttribute(_ name: String, in tag: String) -> Bool {
        if let val = attribute(name, in: tag)?.lowercased() {
            return val != "false" && val != "0"
        }
        let pattern = "(?:^|\\s)" + name + "(?=\\s|>|/)"
        return tag.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func firstMatch(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    /// Extracts the inner HTML of the first balanced `<div>` whose class list contains `className`.
    private static func extractFirstDiv(className: String, in html: String) -> String? {
        extractFirstElementHTML(tagPattern: "div", className: className, in: html)
    }

    private static func extractFirstElementHTML(tagPattern: String, className: String, in html: String) -> String? {
        let openPattern = "(?is)<\(tagPattern)\\b[^>]*class\\s*=\\s*[\"'][^\"']*\\b\(className)\\b[^\"']*[\"'][^>]*>"
        guard let openRe = try? NSRegularExpression(pattern: openPattern),
              let startMatch = openRe.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)) else {
            return nil
        }
        let ns = html as NSString
        let contentStart = startMatch.range.location + startMatch.range.length
        guard let tagRe = try? NSRegularExpression(pattern: "(?is)</?\(tagPattern)\\b[^>]*>") else { return nil }
        var depth = 1
        let searchRange = NSRange(location: contentStart, length: ns.length - contentStart)
        for m in tagRe.matches(in: html, range: searchRange) {
            let tok = ns.substring(with: m.range).lowercased()
            if tok.hasPrefix("</") {
                depth -= 1
                if depth == 0 {
                    return ns.substring(with: NSRange(location: contentStart, length: m.range.location - contentStart))
                }
            } else if !tok.hasSuffix("/>") {
                depth += 1
            }
        }
        return nil
    }

    private static func extractFirstElementText(className: String, in html: String) -> String? {
        let pattern = "(?is)<([a-z0-9]+)\\b[^>]*class\\s*=\\s*[\"'][^\"']*\\b\(className)\\b[^\"']*[\"'][^>]*>([\\s\\S]*?)</\\1\\s*>"
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              m.numberOfRanges > 2 else { return nil }
        return (html as NSString).substring(with: m.range(at: 2)).plainText
    }

    private static func extractChoiceBlocks(in answerDiv: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"(?is)<div\b[^>]*class\s*=\s*["'][^"']*\br[01]\b[^"']*["'][^>]*>"#) else {
            return []
        }
        let ns = answerDiv as NSString
        let matches = re.matches(in: answerDiv, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }
        var out: [String] = []
        for (i, m) in matches.enumerated() {
            let start = m.range.location
            let end = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
            out.append(ns.substring(with: NSRange(location: start, length: end - start)))
        }
        return out
    }

    private static func extractLabelHTML(forId id: String, in html: String) -> String? {
        let esc = NSRegularExpression.escapedPattern(for: id)
        let pattern = "(?is)<label\\b[^>]*for\\s*=\\s*[\"']\(esc)[\"'][^>]*>([\\s\\S]*?)</label\\s*>"
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)) else { return nil }
        return (html as NSString).substring(with: m.range(at: 1))
    }

    private static func stripAnswernumberSpan(from html: String) -> String {
        var s = html.replacingOccurrences(
            of: #"(?is)<span\b[^>]*class\s*=\s*["'][^"']*\banswernumber\b[^"']*["'][^>]*>[\s\S]*?</span\s*>"#,
            with: "",
            options: .regularExpression
        )
        s = s.replacingOccurrences(of: #"(?is)<input\b[^>]*>"#, with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstSelectBlock(in html: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"(?is)<select\b[^>]*>[\s\S]*?</select\s*>"#),
              let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)) else { return nil }
        return (html as NSString).substring(with: m.range)
    }

    private static func parseSelectOptions(in selectHTML: String) -> (options: [QuizSelectOption], selected: String) {
        guard let re = try? NSRegularExpression(pattern: #"(?is)<option\b([^>]*)>([\s\S]*?)</option\s*>"#) else {
            return ([], "")
        }
        let ns = selectHTML as NSString
        var opts: [QuizSelectOption] = []
        var selected = ""
        for m in re.matches(in: selectHTML, range: NSRange(location: 0, length: ns.length)) {
            let tag = "<option " + ns.substring(with: m.range(at: 1)) + ">"
            let val = (attribute("value", in: tag) ?? "").decodedEntities
            let label = ns.substring(with: m.range(at: 2)).plainText
            opts.append(QuizSelectOption(value: val, label: label))
            if hasFlagAttribute("selected", in: tag) {
                selected = val
            }
        }
        if selected.isEmpty, let first = opts.first {
            selected = first.value
        }
        return (opts, selected)
    }
}

// MARK: - Live Answer & Flag Buffer

@MainActor
final class QuizAnswerBuffer: ObservableObject {
    @Published private(set) var hasUnsavedChanges = false
    @Published private(set) var flagState: [Int: Bool] = [:]
    @Published private(set) var singleChoices: [Int: (name: String, value: String)] = [:]
    @Published private(set) var multiChoices: [Int: [String: Bool]] = [:]
    @Published private(set) var textAnswers: [Int: (name: String, value: String)] = [:]
    @Published private(set) var unitAnswers: [Int: (name: String, value: String)] = [:]
    @Published private(set) var essayTexts: [Int: (name: String, value: String, formatName: String?, formatValue: String?)] = [:]
    @Published private(set) var essayDraftIds: [Int: (name: String, itemid: Int)] = [:]
    @Published private(set) var essayUploadedNames: [Int: [String]] = [:]
    @Published private(set) var matchingAnswers: [Int: [String: String]] = [:]
    @Published private(set) var webPairs: [Int: [(name: String, value: String)]] = [:]

    func markSaved() {
        hasUnsavedChanges = false
    }

    func reset() {
        hasUnsavedChanges = false
        flagState.removeAll()
        singleChoices.removeAll()
        multiChoices.removeAll()
        textAnswers.removeAll()
        unitAnswers.removeAll()
        essayTexts.removeAll()
        essayDraftIds.removeAll()
        essayUploadedNames.removeAll()
        matchingAnswers.removeAll()
        webPairs.removeAll()
    }

    func seed(questions: [QuizQuestion], parsed: [Int: QuizParsedQuestion]) {
        for q in questions {
            let slot = q.slot
            guard let pq = parsed[slot] else { continue }
            flagState[slot] = pq.initialFlagged

            switch pq.body {
            case .singleChoice(let inputName, _, _, let initial):
                singleChoices[slot] = (inputName, initial)
            case .multiChoice(let options, _):
                var map: [String: Bool] = [:]
                for opt in options { map[opt.name] = opt.initiallySelected }
                multiChoices[slot] = map
            case .shortText(let inputName, let initialValue, _, let unit, _):
                textAnswers[slot] = (inputName, initialValue)
                if let unit { unitAnswers[slot] = (unit.name, unit.initialValue) }
            case .essay(let taName, let initialText, let formatName, let formatValue, let attName, let draftId):
                essayTexts[slot] = (taName, initialText, formatName, formatValue)
                if let attName, let draftId {
                    essayDraftIds[slot] = (attName, draftId)
                }
            case .matching(let rows):
                var map: [String: String] = [:]
                for r in rows { map[r.selectName] = r.initialValue }
                matchingAnswers[slot] = map
            case .description, .webFallback:
                break
            }
        }
        hasUnsavedChanges = false
    }

    func setSingleChoice(slot: Int, inputName: String, value: String) {
        singleChoices[slot] = (inputName, value)
        hasUnsavedChanges = true
    }

    func toggleMultiChoice(slot: Int, fieldName: String) {
        var map = multiChoices[slot] ?? [:]
        map[fieldName] = !(map[fieldName] ?? false)
        multiChoices[slot] = map
        hasUnsavedChanges = true
    }

    func setShortText(slot: Int, inputName: String, value: String) {
        textAnswers[slot] = (inputName, value)
        hasUnsavedChanges = true
    }

    func setUnit(slot: Int, unitName: String, value: String) {
        unitAnswers[slot] = (unitName, value)
        hasUnsavedChanges = true
    }

    func setEssayText(slot: Int, textareaName: String, value: String, formatName: String?, formatValue: String?) {
        essayTexts[slot] = (textareaName, value, formatName, formatValue)
        hasUnsavedChanges = true
    }

    func addEssayAttachment(slot: Int, attachmentsName: String, itemid: Int, filename: String) {
        essayDraftIds[slot] = (attachmentsName, itemid)
        var names = essayUploadedNames[slot] ?? []
        names.append(filename)
        essayUploadedNames[slot] = names
        hasUnsavedChanges = true
    }

    func setMatching(slot: Int, selectName: String, value: String) {
        var map = matchingAnswers[slot] ?? [:]
        map[selectName] = value
        matchingAnswers[slot] = map
        hasUnsavedChanges = true
    }

    func setWebPairs(slot: Int, pairs: [(name: String, value: String)], markDirty: Bool = true) {
        webPairs[slot] = pairs
        if markDirty { hasUnsavedChanges = true }
    }

    func setFlagged(slot: Int, flagged: Bool) {
        flagState[slot] = flagged
    }

    func payload(
        for questions: [QuizQuestion],
        parsed: [Int: QuizParsedQuestion],
        extraAction: (name: String, value: String)? = nil
    ) -> [[String: String]] {
        var orderedNames: [String] = []
        var values: [String: String] = [:]

        func setPair(_ name: String, _ value: String) {
            if values[name] == nil { orderedNames.append(name) }
            values[name] = value
        }

        for q in questions {
            let slot = q.slot
            guard let pq = parsed[slot] else { continue }

            for h in pq.hiddenInputs {
                setPair(h.name, h.value)
            }
            if let flagName = pq.flagInputName {
                setPair(flagName, (flagState[slot] ?? pq.initialFlagged) ? "1" : "0")
            }

            switch pq.body {
            case .singleChoice(let inputName, _, _, _):
                let v = singleChoices[slot]?.value ?? ""
                if !v.isEmpty { setPair(inputName, v) }
            case .multiChoice(let options, let hiddenZeros):
                for hz in hiddenZeros { setPair(hz, "0") }
                let map = multiChoices[slot] ?? [:]
                for opt in options {
                    if map[opt.name] ?? false {
                        setPair(opt.name, opt.submitValue)
                    } else if hiddenZeros.contains(opt.name) {
                        setPair(opt.name, "0")
                    }
                }
            case .shortText(let inputName, _, _, _, _):
                let v = textAnswers[slot]?.value ?? ""
                setPair(inputName, v)
                if let u = unitAnswers[slot] {
                    setPair(u.name, u.value)
                }
            case .essay(let taName, _, let formatName, let formatValue, let attName, _):
                let t = essayTexts[slot]?.value ?? ""
                setPair(taName, t)
                if let formatName, let formatValue {
                    setPair(formatName, formatValue)
                }
                if let attName, let draft = essayDraftIds[slot]?.itemid {
                    setPair(attName, String(draft))
                }
            case .matching(let rows):
                let map = matchingAnswers[slot] ?? [:]
                for r in rows {
                    setPair(r.selectName, map[r.selectName] ?? r.initialValue)
                }
            case .webFallback:
                if let pairs = webPairs[slot] {
                    for p in pairs { setPair(p.name, p.value) }
                }
            case .description:
                break
            }
        }

        if let extraAction {
            setPair(extraAction.name, extraAction.value)
        }

        return orderedNames.compactMap { name in
            guard let v = values[name] else { return nil }
            return ["name": name, "value": v]
        }
    }
}

// MARK: - Rich HTML Renderer (native text + authenticated inline images)

struct QuizRichHTMLView: View {
    let html: String
    var font: Font = Theme.read(.subheadline)
    var color: Color = Theme.txt
    @State private var openFile: URL?

    private var blocks: [PageBlock] {
        HTMLText.blocks(QuizHTMLParser.rewritePluginFileURLs(in: html))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let attr):
                    Text(attr)
                        .font(font)
                        .foregroundColor(color)
                        .tint(Theme.accent)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .image(let url):
                    NavigationLink {
                        FileViewer(url: url, title: "Image")
                    } label: {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let img):
                                img.resizable().scaledToFit()
                            case .failure:
                                Label("Image couldn't load", systemImage: "photo")
                                    .font(Theme.font(.caption)).foregroundColor(Theme.muted)
                            default:
                                ProgressView().tint(Theme.accent).frame(height: 90)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            if AppLinks.isSiteFile(url) { openFile = url; return .handled }
            return .systemAction
        })
        .navigationDestination(isPresented: Binding(get: { openFile != nil }, set: { if !$0 { openFile = nil } })) {
            if let u = openFile {
                FileViewer(url: u, title: u.lastPathComponent.removingPercentEncoding ?? "File")
            }
        }
    }
}

// MARK: - Auto-Sizing Theme-Matched Fallback WebView

final class QuizWeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

struct QuizQuestionWebView: UIViewRepresentable {
    let rawHTML: String
    let readOnly: Bool
    @Binding var height: CGFloat
    var onPairsChanged: ([(name: String, value: String)], Bool) -> Void
    var onAction: (String, String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(QuizWeakScriptHandler(context.coordinator), name: "quizBridge")
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.navigationDelegate = context.coordinator
        context.coordinator.load(rawHTML, into: web)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.loadedHTML != rawHTML || context.coordinator.loadedReadOnly != readOnly {
            context.coordinator.load(rawHTML, into: web)
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: QuizQuestionWebView
        var loadedHTML = ""
        var loadedReadOnly = false

        init(_ parent: QuizQuestionWebView) {
            self.parent = parent
        }

        func load(_ html: String, into web: WKWebView) {
            loadedHTML = html
            loadedReadOnly = parent.readOnly
            let wrapped = Self.wrapHTML(html, readOnly: parent.readOnly)
            web.loadHTMLString(wrapped, baseURL: Site.url)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "quizBridge", let dict = message.body as? [String: Any],
                  let type = dict["type"] as? String else { return }
            switch type {
            case "height":
                if let h = dict["value"] as? Double, h > 10 {
                    let target = CGFloat(ceil(h)) + 6
                    DispatchQueue.main.async {
                        if abs(self.parent.height - target) > 2 {
                            self.parent.height = target
                        }
                    }
                }
            case "answers":
                if let rawPairs = dict["pairs"] as? [[String: Any]] {
                    let dirty = (dict["dirty"] as? Bool) ?? true
                    let pairs: [(name: String, value: String)] = rawPairs.compactMap { item in
                        guard let n = item["name"] as? String, !n.isEmpty else { return nil }
                        let v = (item["value"] as? String) ?? ""
                        return (n, v)
                    }
                    DispatchQueue.main.async {
                        self.parent.onPairsChanged(pairs, dirty)
                    }
                }
            case "action":
                if let name = dict["name"] as? String, let value = dict["value"] as? String {
                    DispatchQueue.main.async {
                        self.parent.onAction(name, value)
                    }
                }
            default:
                break
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        private static func wrapHTML(_ raw: String, readOnly: Bool) -> String {
            let p = ThemeStore.shared.palette
            func hex(_ v: UInt32) -> String { String(format: "#%06X", v) }
            let scheme = ThemeStore.shared.theme.scheme == .light ? "light" : "dark"
            let processed = QuizHTMLParser.rewritePluginFileURLs(in: raw)
            return """
            <!doctype html>
            <html>
            <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
            <style>
            :root { color-scheme: \(scheme); }
            * { box-sizing: border-box; }
            html, body {
                margin: 0; padding: 0;
                background: transparent !important;
                color: \(hex(p.txt)) !important;
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
                font-size: 15px; line-height: 1.45;
                -webkit-text-size-adjust: 100%;
            }
            .info, .questionflag, .commentlink, .editquestion, .questionflagsavebutton { display: none !important; }
            .que, .que .content, .que .formulation, .que .ablock {
                background: transparent !important;
                border: 0 !important; box-shadow: none !important;
                margin: 0 !important; padding: 0 !important;
            }
            .que .qtext, .que .prompt, .que .answer, .que label, .que td, .que th, .que p, .que div, .que span {
                color: \(hex(p.txt)) !important;
            }
            .que .qtext { margin-bottom: 10px !important; }
            .que .answer .r0, .que .answer .r1 {
                display: flex; align-items: flex-start; gap: 8px;
                padding: 8px 10px !important; margin: 6px 0 !important;
                background: \(hex(p.surface2)) !important;
                border: 1px solid \(hex(p.line)) !important;
                border-radius: 10px !important;
            }
            .que .answer input[type=radio], .que .answer input[type=checkbox] {
                accent-color: \(hex(p.accent)) !important;
                transform: scale(1.15); margin-top: 3px;
            }
            input[type=text], input[type=number], textarea, select {
                background: \(hex(p.surface2)) !important;
                color: \(hex(p.txt)) !important;
                border: 1px solid \(hex(p.line)) !important;
                border-radius: 8px !important;
                padding: 7px 10px !important;
                font-size: 15px !important;
                max-width: 100%;
            }
            textarea { width: 100% !important; min-height: 110px; }
            table { border-collapse: collapse; width: 100%; margin: 8px 0; }
            td, th { border: 1px solid \(hex(p.line)) !important; padding: 7px 8px !important; }
            th { background: \(hex(p.titleBar)) !important; }
            img { max-width: 100%; height: auto; border-radius: 8px; }
            a { color: \(hex(p.accent)) !important; }
            input[type=submit], button[type=submit], .btn-secondary, .btn-primary {
                background: \(hex(p.accent)) !important;
                color: \(hex(p.onAccent)) !important;
                border: 0 !important; border-radius: 8px !important;
                padding: 8px 14px !important; font-weight: 600 !important;
                margin-top: 8px !important;
            }
            .qtype_multichoice_clearchoice a, .btn-link {
                color: \(hex(p.accent)) !important; background: transparent !important;
            }
            .que .specificfeedback, .que .generalfeedback, .que .rightanswer, .que .outcome, .que .comment {
                background: \(hex(p.surface2)) !important;
                border: 1px solid \(hex(p.line)) !important;
                border-radius: 10px !important;
                padding: 10px 12px !important;
                margin-top: 10px !important;
            }
            .correct, .text-success { color: \(hex(p.green)) !important; }
            .incorrect, .text-danger { color: \(hex(p.red)) !important; }
            .draghome, .drop { background: \(hex(p.surface2)) !important; color: \(hex(p.txt)) !important; border: 1px solid \(hex(p.accent)) !important; }
            </style>
            </head>
            <body>
            <div id="quiz-root">\(processed)</div>
            <script>
            (function(){
                var readOnly = \(readOnly ? "true" : "false");
                function syncFlags() {
                    document.querySelectorAll('form').forEach(function(f){
                        f.removeAttribute('action');
                        f.onsubmit = function(e){ e.preventDefault(); return false; };
                    });
                    if (readOnly) {
                        document.querySelectorAll('input, select, textarea, button').forEach(function(el){
                            el.disabled = true;
                        });
                    }
                }
                function collect(dirty) {
                    var pairs = [];
                    var els = document.querySelectorAll('input[name], select[name], textarea[name]');
                    els.forEach(function(el) {
                        var name = el.getAttribute('name');
                        if (!name || (el.className && el.className.indexOf('questionflagpostdata') >= 0)) return;
                        var tag = el.tagName.toLowerCase();
                        var type = (el.getAttribute('type') || '').toLowerCase();
                        if (tag === 'input' && (type === 'submit' || type === 'button' || type === 'image' || type === 'reset')) return;
                        if (tag === 'input' && (type === 'radio' || type === 'checkbox')) {
                            if (el.checked) pairs.push({name: name, value: el.value || 'on'});
                        } else {
                            pairs.push({name: name, value: el.value || ''});
                        }
                    });
                    try {
                        window.webkit.messageHandlers.quizBridge.postMessage({type: 'answers', pairs: pairs, dirty: !!dirty});
                    } catch(e) {}
                }
                function reportHeight() {
                    var h = Math.max(document.body.scrollHeight, document.documentElement.scrollHeight);
                    try {
                        window.webkit.messageHandlers.quizBridge.postMessage({type: 'height', value: h});
                    } catch(e) {}
                }
                document.addEventListener('input', function(){ collect(true); reportHeight(); }, true);
                document.addEventListener('change', function(){ collect(true); reportHeight(); }, true);
                document.addEventListener('click', function(e){
                    var btn = e.target && e.target.closest ? e.target.closest('input[type=submit], button[type=submit]') : null;
                    if (btn && btn.name) {
                        e.preventDefault();
                        collect(true);
                        try {
                            window.webkit.messageHandlers.quizBridge.postMessage({type: 'action', name: btn.name, value: btn.value || btn.innerText || '1'});
                        } catch(err) {}
                        return false;
                    }
                    setTimeout(function(){ collect(true); reportHeight(); }, 50);
                }, true);
                if (typeof ResizeObserver !== 'undefined') {
                    new ResizeObserver(reportHeight).observe(document.body);
                }
                window.addEventListener('load', function(){ syncFlags(); collect(false); reportHeight(); });
                syncFlags();
                setTimeout(function(){ syncFlags(); collect(false); reportHeight(); }, 100);
            })();
            </script>
            </body>
            </html>
            """
        }
    }
}

// MARK: - Question Card View (Shared by Attempt & Review)

struct QuizQuestionCardView: View {
    let question: QuizQuestion
    let parsed: QuizParsedQuestion
    let quiz: QuizInfo?
    let readOnly: Bool
    @ObservedObject var buffer: QuizAnswerBuffer
    var busy: Bool = false
    var onToggleFlag: (Int) -> Void = { _ in }
    var onAction: (String, String) -> Void = { _, _ in }

    @State private var webHeight: CGFloat = 180
    @State private var showFileImporter = false
    @State private var uploadBusy = false
    @State private var uploadError: String?

    private var slot: Int { question.slot }
    private var isFlagged: Bool { buffer.flagState[slot] ?? parsed.initialFlagged }

    private var markSummary: String? {
        let dp = quiz?.questiondecimalpoints ?? quiz?.decimalpoints
        let maxStr = question.maxmark?.value.map { quiz?.formatMark($0, decimals: dp) ?? String(format: "%.2f", $0) }
        if let rawMark = question.mark?.value, !rawMark.isEmpty, let maxStr {
            return "\(rawMark) / \(maxStr)"
        }
        if let maxStr, !question.isDescription {
            return "Out of \(maxStr)"
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerBar

            Rectangle().fill(Theme.line).frame(height: 1)

            if question.blockedbyprevious?.value == true {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").foregroundColor(Theme.muted)
                    Text("This question cannot be answered until you finish the previous question.")
                        .font(Theme.font(.subheadline))
                        .foregroundColor(Theme.muted)
                }
                .padding(.vertical, 6)
            } else if case .webFallback(let rawHTML) = parsed.body {
                QuizQuestionWebView(
                    rawHTML: rawHTML,
                    readOnly: readOnly,
                    height: $webHeight,
                    onPairsChanged: { pairs, dirty in
                        buffer.setWebPairs(slot: slot, pairs: pairs, markDirty: dirty)
                    },
                    onAction: onAction
                )
                .frame(height: max(120, webHeight))
            } else {
                if !parsed.questionTextHTML.plainText.isEmpty || parsed.questionTextHTML.contains("<img") {
                    QuizRichHTMLView(html: parsed.questionTextHTML, font: Theme.read(.body), color: Theme.txt)
                }
                if let prompt = parsed.promptHTML {
                    QuizRichHTMLView(html: prompt, font: Theme.font(.caption).weight(.medium), color: Theme.muted)
                }

                nativeBodyView

                if !readOnly && !parsed.actionButtons.isEmpty {
                    actionButtonsRow
                }

                feedbackPanels
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glowCard()
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                Task { await uploadEssayAttachment(url) }
            }
        }
    }

    // MARK: Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(question.isDescription ? "Information" : "Question \(question.displayNumber)")
                        .font(Theme.font(.headline))
                        .foregroundColor(Theme.txt)
                        .textGlow(radius: 3)
                        .rocks(18)
                    if !question.isDescription {
                        StatusPill(text: question.statusLabel, color: question.outcomeColor)
                    }
                }
                if let markSummary {
                    Text(markSummary)
                        .font(Theme.font(.caption))
                        .foregroundColor(Theme.muted)
                }
            }
            Spacer()
            if parsed.flagPostData != nil || parsed.flagInputName != nil {
                Button {
                    onToggleFlag(slot)
                } label: {
                    Image(systemName: isFlagged ? "flag.fill" : "flag")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(isFlagged ? Theme.accent : Theme.muted)
                        .frame(width: 34, height: 34)
                        .background(isFlagged ? Theme.accent.opacity(0.14) : Theme.surface2)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFlagged ? "Unflag question" : "Flag question")
            }
        }
    }

    // MARK: Native Question Bodies

    @ViewBuilder private var nativeBodyView: some View {
        switch parsed.body {
        case .singleChoice(let inputName, let options, let clearValue, _):
            let selected = buffer.singleChoices[slot]?.value ?? ""
            VStack(alignment: .leading, spacing: 8) {
                ForEach(options) { opt in
                    let isOn = !opt.submitValue.isEmpty && selected == opt.submitValue
                    let disabled = readOnly || opt.isDisabled
                    Button {
                        guard !disabled else { return }
                        buffer.setSingleChoice(slot: slot, inputName: inputName, value: opt.submitValue)
                    } label: {
                        choiceRowLabel(
                            option: opt,
                            selected: isOn,
                            isRadio: true
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(disabled)
                }
                if !readOnly, let clearValue, !selected.isEmpty && selected != clearValue {
                    Button {
                        buffer.setSingleChoice(slot: slot, inputName: inputName, value: clearValue)
                    } label: {
                        Text("Clear my choice")
                            .font(Theme.font(.footnote).weight(.semibold))
                            .foregroundColor(Theme.accent)
                            .padding(.top, 2)
                    }
                    .buttonStyle(.plain)
                }
            }

        case .multiChoice(let options, _):
            let map = buffer.multiChoices[slot] ?? [:]
            VStack(alignment: .leading, spacing: 8) {
                ForEach(options) { opt in
                    let isOn = map[opt.name] ?? false
                    let disabled = readOnly || opt.isDisabled
                    Button {
                        guard !disabled else { return }
                        buffer.toggleMultiChoice(slot: slot, fieldName: opt.name)
                    } label: {
                        choiceRowLabel(
                            option: opt,
                            selected: isOn,
                            isRadio: false
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(disabled)
                }
            }

        case .shortText(let inputName, _, let placeholder, let unit, let correctness):
            let textBinding = Binding<String>(
                get: { buffer.textAnswers[slot]?.value ?? "" },
                set: { buffer.setShortText(slot: slot, inputName: inputName, value: $0) }
            )
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    TextField(placeholder ?? "Type your answer", text: textBinding)
                        .disabled(readOnly)
                        .foregroundColor(Theme.txt)
                        .autocorrectionDisabled(true)
                        .padding(12)
                        .background(Theme.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(shortTextBorderColor(correctness), lineWidth: correctness == nil ? 1 : 1.5)
                        )
                    if let correctness {
                        Image(systemName: correctness ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundColor(correctness ? Tone.green : Tone.red)
                    }
                }
                if let unit {
                    unitPicker(unit)
                }
            }

        case .essay(let taName, _, let formatName, let formatValue, let attName, _):
            let textBinding = Binding<String>(
                get: { buffer.essayTexts[slot]?.value ?? "" },
                set: { buffer.setEssayText(slot: slot, textareaName: taName, value: $0, formatName: formatName, formatValue: formatValue) }
            )
            VStack(alignment: .leading, spacing: 10) {
                if readOnly {
                    let display = textBinding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    Text(display.isEmpty ? "No response recorded." : display)
                        .font(Theme.read(.subheadline))
                        .foregroundColor(display.isEmpty ? Theme.muted : Theme.txt)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
                } else {
                    TextEditor(text: textBinding)
                        .scrollContentBackground(.hidden)
                        .foregroundColor(Theme.txt)
                        .font(Theme.read(.subheadline))
                        .frame(minHeight: 150)
                        .padding(10)
                        .background(Theme.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
                }

                if attName != nil && !readOnly {
                    VStack(alignment: .leading, spacing: 6) {
                        let uploaded = buffer.essayUploadedNames[slot] ?? []
                        ForEach(uploaded, id: \.self) { name in
                            HStack(spacing: 8) {
                                Image(systemName: "paperclip").foregroundColor(Theme.accent)
                                Text(name).font(Theme.font(.caption)).foregroundColor(Theme.txt)
                                Spacer()
                            }
                            .padding(8)
                            .background(Theme.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        if let uploadError {
                            Text(uploadError).font(Theme.font(.caption)).foregroundColor(Tone.red)
                        }
                        Button { showFileImporter = true } label: {
                            HStack(spacing: 6) {
                                if uploadBusy { ProgressView().tint(Theme.accent) }
                                Label("Attach file", systemImage: "paperclip")
                            }
                            .font(Theme.font(.footnote).weight(.semibold))
                            .foregroundColor(Theme.accent)
                        }
                        .disabled(uploadBusy)
                    }
                }
            }

        case .matching(let rows):
            VStack(alignment: .leading, spacing: 10) {
                ForEach(rows) { row in
                    let selectedVal = buffer.matchingAnswers[slot]?[row.selectName] ?? row.initialValue
                    let selectedLabel = row.options.first(where: { $0.value == selectedVal })?.label ?? "Choose..."
                    VStack(alignment: .leading, spacing: 6) {
                        QuizRichHTMLView(html: row.promptHTML, font: Theme.read(.subheadline), color: Theme.txt)
                        if readOnly || row.isDisabled {
                            HStack {
                                Text(selectedLabel)
                                    .font(Theme.font(.subheadline))
                                    .foregroundColor(Theme.txt)
                                Spacer()
                                if let c = row.correctness {
                                    Image(systemName: c ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundColor(c ? Tone.green : Tone.red)
                                }
                            }
                            .padding(10)
                            .background(Theme.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(shortTextBorderColor(row.correctness)))
                        } else {
                            Menu {
                                ForEach(row.options, id: \.value) { opt in
                                    Button(opt.label) {
                                        buffer.setMatching(slot: slot, selectName: row.selectName, value: opt.value)
                                    }
                                }
                            } label: {
                                HStack {
                                    Text(selectedLabel)
                                        .font(Theme.font(.subheadline))
                                        .foregroundColor(selectedVal.isEmpty || selectedVal == "0" ? Theme.muted : Theme.txt)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(Theme.font(.caption))
                                        .foregroundColor(Theme.accent)
                                }
                                .padding(10)
                                .background(Theme.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.line))
                            }
                        }
                    }
                    .padding(12)
                    .background(Theme.surface2.opacity(0.55))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.line))
                }
            }

        case .description, .webFallback:
            EmptyView()
        }
    }

    private func choiceRowLabel(option: QuizChoiceOption, selected: Bool, isRadio: Bool) -> some View {
        let borderColor: Color = {
            if let c = option.correctness {
                return c ? Tone.green : Tone.red
            }
            return selected ? Theme.accent : Theme.line
        }()
        let fillColor: Color = selected ? Theme.accent.opacity(0.10) : Theme.surface2
        let iconName: String = isRadio
            ? (selected ? "largecircle.fill.circle" : "circle")
            : (selected ? "checkmark.square.fill" : "square")

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: iconName)
                    .font(.system(size: 18))
                    .foregroundColor(selected ? Theme.accent : Theme.muted)
                    .padding(.top, 1)
                HStack(alignment: .top, spacing: 6) {
                    if !option.numberLabel.isEmpty {
                        Text(option.numberLabel)
                            .font(Theme.font(.subheadline).weight(.semibold))
                            .foregroundColor(Theme.muted)
                    }
                    QuizRichHTMLView(html: option.textHTML, font: Theme.read(.subheadline), color: Theme.txt)
                }
                Spacer(minLength: 4)
                if let c = option.correctness {
                    Image(systemName: c ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundColor(c ? Tone.green : Tone.red)
                        .padding(.top, 1)
                }
            }
            if let fb = option.feedbackHTML {
                QuizRichHTMLView(html: fb, font: Theme.font(.caption), color: Theme.muted)
                    .padding(.leading, 28)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fillColor)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(borderColor, lineWidth: (selected || option.correctness != nil) ? 1.5 : 1)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder private func unitPicker(_ unit: QuizNumericalUnit) -> some View {
        let current = buffer.unitAnswers[slot]?.value ?? unit.initialValue
        HStack(spacing: 8) {
            Text("Unit:").font(Theme.font(.caption)).foregroundColor(Theme.muted)
            if readOnly {
                Text(unit.options.first(where: { $0.value == current })?.label ?? current)
                    .font(Theme.font(.subheadline)).foregroundColor(Theme.txt)
            } else {
                Menu {
                    ForEach(unit.options, id: \.value) { opt in
                        Button(opt.label) {
                            buffer.setUnit(slot: slot, unitName: unit.name, value: opt.value)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(unit.options.first(where: { $0.value == current })?.label ?? "Select unit")
                            .font(Theme.font(.subheadline))
                            .foregroundColor(Theme.txt)
                        Image(systemName: "chevron.down").font(Theme.font(.caption)).foregroundColor(Theme.accent)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Theme.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.line))
                }
            }
        }
    }

    private func shortTextBorderColor(_ correctness: Bool?) -> Color {
        guard let correctness else { return Theme.line }
        return correctness ? Tone.green : Tone.red
    }

    private var actionButtonsRow: some View {
        HStack(spacing: 10) {
            ForEach(parsed.actionButtons) { btn in
                Button {
                    onAction(btn.name, btn.label)
                } label: {
                    Text(btn.label)
                        .font(Theme.font(.subheadline).weight(.semibold))
                        .foregroundColor(btn.isPrimary ? Theme.onAccent : Theme.txt)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(btn.isPrimary ? Theme.accent : Theme.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(btn.isPrimary ? Color.clear : Theme.line, lineWidth: 1)
                        )
                }
                .disabled(busy)
            }
        }
    }

    @ViewBuilder private var feedbackPanels: some View {
        if let sf = parsed.specificFeedbackHTML {
            feedbackBox(title: "Feedback", html: sf, tint: question.outcomeColor)
        }
        if let ra = parsed.rightAnswerHTML {
            feedbackBox(title: "Correct answer", html: ra, tint: Tone.green)
        }
        if let gf = parsed.generalFeedbackHTML {
            feedbackBox(title: "General feedback", html: gf, tint: Theme.accent)
        }
        if let c = parsed.commentHTML {
            feedbackBox(title: "Comment", html: c, tint: Tone.blue)
        }
    }

    private func feedbackBox(title: String, html: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(tint).frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(Theme.font(.caption).weight(.semibold))
                    .foregroundColor(tint)
                QuizRichHTMLView(html: html, font: Theme.read(.footnote), color: Theme.txt)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.line))
    }

    private func uploadEssayAttachment(_ url: URL) async {
        guard case .essay(_, _, _, _, let attName?, _) = parsed.body else { return }
        uploadBusy = true
        uploadError = nil
        defer { uploadBusy = false }
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("quiz-\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.copyItem(at: url, to: tmp)
            defer { try? FileManager.default.removeItem(at: tmp) }
            let existingDraft = buffer.essayDraftIds[slot]?.itemid ?? 0
            let newItemId = try await MoodleAPI.shared.uploadDraft(tmp, itemid: existingDraft)
            buffer.addEssayAttachment(slot: slot, attachmentsName: attName, itemid: newItemId, filename: url.lastPathComponent)
        } catch {
            uploadError = error.localizedDescription
        }
    }
}
