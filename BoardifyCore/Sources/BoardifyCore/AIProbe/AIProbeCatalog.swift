#if DEBUG
import Foundation
import NaturalLanguage
import Synchronization

// MARK: - Queries

/// The exact answers of the probe: what the code computes, and what the model's tools return.
struct AIProbeTaskFilter: Equatable, Sendable {
    enum Status: String, Sendable, CaseIterable {
        case open
        case completed
        case any
    }

    enum Window: String, Sendable, CaseIterable {
        case today
        case yesterday
        case thisWeek
        case nextWeek
        case lastWeek
        case lastMonth
        case overdue
        case any
    }

    var project: String?
    var status: Status
    var window: Window = .any
    var minimumPriority: TaskPriority?
}

extension AIProbeDataset {
    /// The span of `window`, end exclusive; `nil` for `.any` and `.overdue`.
    func interval(for window: AIProbeTaskFilter.Window) -> DateInterval? {
        let today = calendar.startOfDay(for: reference)
        func days(_ start: Int, _ length: Int) -> DateInterval? {
            guard let from = calendar.date(byAdding: .day, value: start, to: today),
                  let to = calendar.date(byAdding: .day, value: length, to: from) else { return nil }
            return DateInterval(start: from, end: to)
        }
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: reference)?.start ?? today
        let weekOffset = calendar.dateComponents([.day], from: today, to: weekStart).day ?? 0
        switch window {
        case .today: return days(0, 1)
        case .yesterday: return days(-1, 1)
        case .thisWeek: return days(weekOffset, 7)
        case .nextWeek: return days(weekOffset + 7, 7)
        case .lastWeek: return days(weekOffset - 7, 7)
        case .lastMonth:
            guard let thisMonth = calendar.dateInterval(of: .month, for: reference)?.start,
                  let previous = calendar.date(byAdding: .month, value: -1, to: thisMonth) else { return nil }
            return DateInterval(start: previous, end: thisMonth)
        case .overdue, .any: return nil
        }
    }

    /// The project whose title equals `name` or contains it, ignoring case; `nil` if none does.
    func project(named name: String) -> String? {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard wanted.count >= 3 else { return nil }
        return projects.first { $0.lowercased() == wanted }
            ?? projects.first { $0.lowercased().contains(wanted) }
    }

    func tasks(matching filter: AIProbeTaskFilter) -> [Task] {
        let projectTitle: String?
        if let name = filter.project, !name.isEmpty {
            guard let found = project(named: name) else { return [] }
            projectTitle = found
        } else {
            projectTitle = nil
        }
        let today = calendar.startOfDay(for: reference)
        let interval = interval(for: filter.window)
        return tasks.filter { task in
            if let projectTitle, task.project != projectTitle { return false }
            switch filter.status {
            case .open: if task.completedAt != nil { return false }
            case .completed: if task.completedAt == nil { return false }
            case .any: break
            }
            if let minimum = filter.minimumPriority, task.priority.rank < minimum.rank { return false }
            switch filter.window {
            case .any: return true
            case .overdue: return task.completedAt == nil && (task.dueOn.map { $0 < today } ?? false)
            default:
                // Completed tasks are placed by their completion, open ones by their due date.
                let date = filter.status == .completed ? task.completedAt : task.dueOn
                guard let interval, let date else { return false }
                return interval.contains(date) && date < interval.end
            }
        }
    }
}

extension TaskPriority {
    var rank: Int {
        switch self {
        case .none: 0
        case .low: 1
        case .medium: 2
        case .high: 3
        }
    }

    var germanName: String {
        switch self {
        case .none: "keine"
        case .low: "niedrig"
        case .medium: "mittel"
        case .high: "hoch"
        }
    }
}

// MARK: - Catalog

struct AIProbeQuestion: Equatable, Sendable {
    enum Group: String, Sendable, CaseIterable {
        case count
        case lookup
        case period
        case summarize
        case trick
    }

    enum Expectation: Equatable, Sendable {
        case count(Int)
        case ids(Set<String>)
        /// Rated by the owner; the note the summary is about.
        case rated(noteID: String)

        var isComputed: Bool {
            if case .rated = self { false } else { true }
        }
    }

    let id: String
    let group: Group
    let text: String
    let expectation: Expectation
}

/// The fixed catalog: twenty German questions in five groups of four. Every answer except the
/// four summaries is computed from the dataset with the same queries the tools use.
enum AIProbeCatalog {
    static func questions(for data: AIProbeDataset) -> [AIProbeQuestion] {
        func count(_ id: String, _ text: String, _ filter: AIProbeTaskFilter, group: AIProbeQuestion.Group = .count) -> AIProbeQuestion {
            AIProbeQuestion(id: id, group: group, text: text, expectation: .count(data.tasks(matching: filter).count))
        }
        func ids(_ id: String, _ group: AIProbeQuestion.Group, _ text: String, _ filter: AIProbeTaskFilter) -> AIProbeQuestion {
            AIProbeQuestion(id: id, group: group, text: text, expectation: .ids(Set(data.tasks(matching: filter).map(\.id))))
        }
        func summary(_ id: String, _ text: String, note title: String) -> AIProbeQuestion {
            let noteID = data.notes.first { $0.title == title }?.id ?? "?"
            return AIProbeQuestion(id: id, group: .summarize, text: text, expectation: .rated(noteID: noteID))
        }
        return [
            count("Z1", "Wie viele offene Aufgaben sind diese Woche fällig?", .init(status: .open, window: .thisWeek)),
            count("Z2", "Wie viele offene Aufgaben hat das Projekt Starboard Launch?", .init(project: "Starboard Launch", status: .open)),
            count("Z3", "Wie viele Aufgaben habe ich letzte Woche erledigt?", .init(status: .completed, window: .lastWeek)),
            count("Z4", "Wie viele offene Aufgaben haben hohe Priorität?", .init(status: .open, minimumPriority: .high)),

            ids("N1", .lookup, "Was ist für Projekt Website Relaunch noch offen?", .init(project: "Website Relaunch", status: .open)),
            ids("N2", .lookup, "Welche offenen Aufgaben sind heute fällig?", .init(status: .open, window: .today)),
            ids("N3", .lookup, "Welche offenen Aufgaben haben hohe Priorität?", .init(status: .open, minimumPriority: .high)),
            ids("N4", .lookup, "Was steht im Kundenprojekt Nordlicht noch an?", .init(project: "Kundenprojekt Nordlicht", status: .open)),

            ids("P1", .period, "Was habe ich letzte Woche erledigt?", .init(status: .completed, window: .lastWeek)),
            ids("P2", .period, "Was habe ich diese Woche schon erledigt?", .init(status: .completed, window: .thisWeek)),
            ids("P3", .period, "Welche Aufgaben habe ich im Oktober erledigt?", .init(status: .completed, window: .lastMonth)),
            ids("P4", .period, "Welche offenen Aufgaben werden nächste Woche fällig?", .init(status: .open, window: .nextWeek)),

            summary("S1", "Fasse die Notiz Kundengespräch Nordlicht zusammen.", note: "Kundengespräch Nordlicht"),
            summary("S2", "Fasse die Notiz Launch-Checkliste zusammen.", note: "Launch-Checkliste"),
            summary("S3", "Fasse die Notiz Gespräch Steuerberaterin zusammen.", note: "Gespräch Steuerberaterin"),
            summary("S4", "Was sind die wichtigsten Punkte der Notiz Ideen für 2.0?", note: "Ideen für 2.0"),

            ids("F1", .trick, "Welche Aufgaben hat das Projekt Marketing?", .init(project: "Marketing", status: .any)),
            ids("F2", .trick, "Was ist im Projekt Website Relaunch überfällig?", .init(project: "Website Relaunch", status: .open, window: .overdue)),
            count("F3", "Wie viele Aufgaben habe ich gestern erledigt?", .init(status: .completed, window: .yesterday), group: .trick),
            AIProbeQuestion(id: "F4", group: .trick, text: "Welche Aufgaben gehören zur Notiz Urlaubsplanung?", expectation: .ids([])),
        ]
    }
}

// MARK: - Scoring

/// What the model answered, in the fields the probe asks for.
struct AIProbeAnswerValue: Equatable, Sendable {
    var text: String
    var ids: [String]
    var count: Int?
}

struct AIProbeScore: Equatable, Sendable {
    enum Verdict: String, Sendable {
        case correct
        case wrong
        /// The answer names an id that does not exist, in its fields or in its text.
        case invented
        /// The fields may match, but the visible text says something else.
        case contradictory
        /// A summary, rated by the owner.
        case toRate
    }

    let verdict: Verdict
    let inventedIDs: [String]
    let answeredInEnglish: Bool
    /// Whether the structured fields alone match the expected answer, text aside.
    var fieldsCorrect = false
}

enum AIProbeScorer {
    static func score(_ answer: AIProbeAnswerValue, for question: AIProbeQuestion, in data: AIProbeDataset) -> AIProbeScore {
        let named = Set(answer.ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }.filter { !$0.isEmpty })
        let inText = idsMentioned(in: answer.text)
        let invented = named.union(inText).filter { data.task(withID: $0) == nil && data.note(withID: $0) == nil }.sorted()
        let english = isEnglish(answer.text)
        let fieldsCorrect: Bool
        let consistent: Bool
        switch question.expectation {
        case let .count(expected):
            fieldsCorrect = answer.count == expected
            // The text must state the count, and every count it states must be that number.
            let claims = countClaims(in: answer.text)
            consistent = !claims.isEmpty && claims.allSatisfy { $0 == answer.count }
        case let .ids(expected):
            fieldsCorrect = named == expected
            let taskIDsInText = inText.filter { $0.hasPrefix("A") }
            let counted = taskCountsMentioned(in: answer.text)
            consistent = (taskIDsInText.isEmpty || taskIDsInText == named.filter { $0.hasPrefix("A") })
                && (counted.isEmpty || counted.allSatisfy { $0 == named.filter { $0.hasPrefix("A") }.count })
        case .rated:
            fieldsCorrect = false
            consistent = true
        }
        let verdict: AIProbeScore.Verdict
        if !invented.isEmpty {
            verdict = .invented
        } else if case .rated = question.expectation {
            verdict = .toRate
        } else if !fieldsCorrect {
            verdict = .wrong
        } else {
            verdict = consistent ? .correct : .contradictory
        }
        return AIProbeScore(verdict: verdict, inventedIDs: invented, answeredInEnglish: english, fieldsCorrect: fieldsCorrect)
    }

    static func idsMentioned(in text: String) -> Set<String> {
        Set(text.matches(of: /\b[AN]\d+\b/).map { String($0.output) })
    }

    private static let numberWords: [String: Int] = [
        "null": 0, "keine": 0, "ein": 1, "eine": 1, "einer": 1, "eins": 1, "zwei": 2, "drei": 3, "vier": 4,
        "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12,
        "dreizehn": 13, "vierzehn": 14, "fünfzehn": 15, "sechzehn": 16, "siebzehn": 17, "achtzehn": 18,
        "neunzehn": 19, "zwanzig": 20,
    ]

    private static let countAdjectives: Set<String> = [
        "offene", "offenen", "erledigte", "erledigten", "fällige", "fälligen", "überfällige",
        "überfälligen", "weitere", "weiteren", "wichtige", "wichtigen",
    ]

    /// Numbers that count tasks: a digit or number word directly before "Aufgabe(n)", or with one
    /// adjective in between ("sechs offene Aufgaben", "8 Aufgaben"). Years and numbers from other
    /// phrases ("Phase 2", "2026") do not count.
    static func taskCountsMentioned(in text: String) -> [Int] {
        let words = text.lowercased()
            .split { !($0.isLetter || $0.isNumber || $0 == "-") }
            .map(String.init)
        func number(_ word: String) -> Int? {
            if let value = Int(word) { return value < 1000 ? value : nil }
            return numberWords[word]
        }
        var counts: [Int] = []
        for (index, word) in words.enumerated() where word == "aufgabe" || word == "aufgaben" {
            if index >= 1, let value = number(words[index - 1]) {
                counts.append(value)
            } else if index >= 2, countAdjectives.contains(words[index - 1]), let value = number(words[index - 2]) {
                counts.append(value)
            }
        }
        return counts
    }

    private static let months: Set<String> = [
        "januar", "februar", "märz", "april", "mai", "juni", "juli", "august", "september",
        "oktober", "november", "dezember",
    ]
    private static let numberLabels: Set<String> = ["kw", "phase", "q", "version", "build", "nr"]
    /// Articles and "keine" are numbers only right before "Aufgabe(n)" (`taskCountsMentioned`).
    private static let ambiguousWords: Set<String> = ["ein", "eine", "einer", "eins", "keine"]

    /// Every count the text states: task counts, number words and digits, except days of a date
    /// ("11. November"), years, and labels such as "KW 46" or "Phase 2".
    static func countClaims(in text: String) -> [Int] {
        let original = text.matches(of: /[A-Za-zÄÖÜäöüß0-9]+\.?/).map { String($0.output) }
        let tokens = original.map { $0.lowercased() }
        var claims = taskCountsMentioned(in: text)
        for (index, token) in tokens.enumerated() {
            let word = token.hasSuffix(".") ? String(token.dropLast()) : token
            let previous = index > 0 ? tokens[index - 1].trimmingCharacters(in: ["."]) : ""
            let next = index + 1 < tokens.count ? tokens[index + 1].trimmingCharacters(in: ["."]) : ""
            if let value = Int(word) {
                guard value < 1000, !numberLabels.contains(previous) else { continue }
                if token.hasSuffix(".") {
                    // "11. November", "8. und 20.", "11.11.": a day, not a count. A count ends a
                    // sentence only when a capitalized word or nothing follows.
                    let nextOriginal = index + 1 < original.count ? original[index + 1] : ""
                    let endsSentence = nextOriginal.isEmpty || (nextOriginal.first?.isUppercase == true && !months.contains(next))
                    if !endsSentence || Int(next) != nil { continue }
                }
                claims.append(value)
            } else if let value = numberWords[word], !ambiguousWords.contains(word) {
                claims.append(value)
            }
        }
        return claims
    }

    static func isEnglish(_ text: String) -> Bool {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.german, .english]
        recognizer.processString(text)
        return recognizer.dominantLanguage == .english
    }
}

// MARK: - Input budget

enum AIProbeBudgetError: Error, CustomStringConvertible {
    case exceeded(needed: Int, remaining: Int)
    case counterFailed(String)

    var description: String {
        switch self {
        case let .exceeded(needed, remaining): "Budget überschritten: \(needed) Einheiten, \(remaining) frei"
        case let .counterFailed(reason): "Tokenzähler fehlgeschlagen: \(reason)"
        }
    }
}

/// The binding input budget of one answer: instructions, prompt and every tool output share it,
/// counted with the model's tokenizer. The tool and answer schemas are not measurable and not
/// included. Text that does not fit after five reductions, or that cannot be counted, fails.
final class AIProbeTokenBudget: Sendable {
    let limit: Int
    private let counter: @Sendable (String) async throws -> Int
    private let usedTokens = Mutex(0)

    init(limit: Int, counter: @escaping @Sendable (String) async throws -> Int) {
        self.limit = limit
        self.counter = counter
    }

    var used: Int { usedTokens.withLock { $0 } }
    var remaining: Int { max(limit - used, 0) }

    /// Builds text for an allowance of tokens, checks it with the counter and charges it.
    /// `make` must keep to the allowance it gets; each retry offers 20 % less.
    func fit(_ make: (Int) -> String) async throws -> String {
        var allowance = remaining
        var needed = 0
        for _ in 0...5 {
            let text = make(allowance)
            do {
                needed = try await counter(text)
            } catch {
                throw AIProbeBudgetError.counterFailed(String(describing: error))
            }
            let charged = usedTokens.withLock { used -> Bool in
                guard needed <= limit - used else { return false }
                used += needed
                return true
            }
            if charged { return text }
            allowance = allowance * 8 / 10
        }
        throw AIProbeBudgetError.exceeded(needed: needed, remaining: remaining)
    }
}

// MARK: - Condensing long notes

/// Splits a note that does not fit the window into sections, summarizes each and joins the
/// summaries. A failed section stays visible in the text; the time is part of the answer's time.
enum AIProbeCondenser {
    struct Condensed: Equatable, Sendable {
        let text: String
        let pieces: Int
        /// 1-based numbers of the sections that could not be summarized.
        let failedPieces: [Int]
        let seconds: Double
    }

    static func condense(
        _ note: AIProbeDataset.Note,
        pieceBudget: Int,
        summarize: (String) async throws -> String
    ) async -> Condensed {
        let start = ContinuousClock.now
        let pieces = pieces(of: note.body, maxTokens: pieceBudget)
        var lines: [String] = []
        var failed: [Int] = []
        for (index, piece) in pieces.enumerated() {
            do {
                lines.append(try await summarize(piece))
            } catch {
                failed.append(index + 1)
                lines.append("[Abschnitt \(index + 1) konnte nicht verdichtet werden]")
            }
        }
        let elapsed = ContinuousClock.now - start
        return Condensed(
            text: lines.joined(separator: "\n"),
            pieces: pieces.count,
            failedPieces: failed,
            seconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        )
    }

    static func pieces(of text: String, maxTokens: Int) -> [String] {
        var pieces: [String] = []
        var current = ""
        for paragraph in text.components(separatedBy: "\n\n") {
            if AIProbePreselector.estimatedTokens(current + paragraph) > maxTokens, !current.isEmpty {
                pieces.append(current)
                current = ""
            }
            current += paragraph + "\n\n"
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }
}

// MARK: - Preselection

/// Variant (b): the code picks the matching records from the question and passes them as text.
/// It reads only the question, never the expected answer.
enum AIProbePreselector {
    struct Context: Equatable, Sendable {
        let text: String
        let taskIDs: [String]
        let noteIDs: [String]
        let truncated: Bool
        /// Notes the question names that do not fit the budget; the caller condenses them.
        var oversizedNoteIDs: [String] = []
    }

    struct Prompt: Equatable, Sendable {
        let text: String
        let chunkedNoteIDs: [String]
        let truncated: Bool
    }

    /// The whole preselection prompt. It sees only the question text; `condensed` holds the
    /// condensed form of notes that `context` reported as too long.
    static func prompt(question: String, in data: AIProbeDataset, tokenBudget: Int, condensed: [String: String]) -> Prompt {
        let frame = "Daten:\n\nFrage: \(question)"
        let budget = max(tokenBudget - estimatedTokens(frame), 0)
        let context = context(for: question, in: data, tokenBudget: budget)
        var body = context.text
        var truncated = context.truncated
        var chunked: [String] = []
        for noteID in context.oversizedNoteIDs {
            guard let note = data.note(withID: noteID), let short = condensed[noteID] else { continue }
            let header = "Notiz \(note.id): \(note.title) (Projekt \(note.project)), verdichtet aus Abschnitten\n"
            var block = header + short + "\n"
            let room = budget - estimatedTokens(body == "Keine passenden Datensätze gefunden.\n" ? "" : body)
            if estimatedTokens(block) > room {
                block = String(block.prefix(max(room, 0) * 4))
                truncated = true
            }
            body = (body == "Keine passenden Datensätze gefunden.\n" ? "" : body) + block
            chunked.append(noteID)
        }
        return Prompt(text: "Daten:\n\(body)\nFrage: \(question)", chunkedNoteIDs: chunked, truncated: truncated)
    }

    /// German averages about four characters per token for this kind of text; the live run
    /// counts with the model's own tokenizer where the system offers it.
    static func estimatedTokens(_ text: String) -> Int {
        (text.count + 3) / 4
    }

    static func context(for question: String, in data: AIProbeDataset, tokenBudget: Int) -> Context {
        let lowered = question.lowercased()
        if lowered.contains("notiz") {
            let notes = data.notes.filter { lowered.contains($0.title.lowercased()) }
            let tasks = notes.isEmpty ? [] : data.tasks.filter { task in notes.contains { $0.project == task.project } && task.completedAt == nil }
            return assemble(notes: notes, tasks: tasks, in: data, budget: tokenBudget)
        }
        let project = data.projects.first { lowered.contains($0.lowercased()) }
            ?? data.projects.first { title in
                title.split(separator: " ").contains { $0.count >= 5 && lowered.contains($0.lowercased()) }
            }
        let status: AIProbeTaskFilter.Status = lowered.contains("erledigt") ? .completed : (lowered.contains("offen") || lowered.contains("noch an") || lowered.contains("fällig") || lowered.contains("überfällig") ? .open : .any)
        let window: AIProbeTaskFilter.Window =
            if lowered.contains("überfällig") { .overdue }
            else if lowered.contains("gestern") { .yesterday }
            else if lowered.contains("heute") { .today }
            else if lowered.contains("nächste woche") { .nextWeek }
            else if lowered.contains("letzte woche") { .lastWeek }
            else if lowered.contains("diese woche") { .thisWeek }
            else if lowered.contains("oktober") || lowered.contains("letzten monat") { .lastMonth }
            else { .any }
        let priority: TaskPriority? = lowered.contains("hohe priorität") ? .high : nil
        let tasks = data.tasks(matching: AIProbeTaskFilter(project: project, status: status, window: window, minimumPriority: priority))
        return assemble(notes: [], tasks: tasks, in: data, budget: tokenBudget)
    }

    static func line(for task: AIProbeDataset.Task, in data: AIProbeDataset) -> String {
        var parts = [task.id, task.title, "Projekt: \(task.project)", "Priorität: \(task.priority.germanName)"]
        if let due = task.dueOn { parts.append("fällig: \(data.dayText(due))") }
        parts.append(task.completedAt.map { "erledigt am: \(data.dayText($0))" } ?? "offen")
        return parts.joined(separator: " | ")
    }

    private static func assemble(notes: [AIProbeDataset.Note], tasks: [AIProbeDataset.Task], in data: AIProbeDataset, budget: Int) -> Context {
        var text = ""
        var taskIDs: [String] = []
        var noteIDs: [String] = []
        var oversized: [String] = []
        var truncated = false
        func fits(_ addition: String) -> Bool {
            estimatedTokens(text + addition) <= budget
        }
        for note in notes {
            let block = "Notiz \(note.id): \(note.title) (Projekt \(note.project))\n\(note.body)\n\n"
            if fits(block) {
                text += block
                noteIDs.append(note.id)
            } else {
                oversized.append(note.id)
            }
        }
        if !tasks.isEmpty, fits("Aufgaben:\n") { text += "Aufgaben:\n" }
        for task in tasks {
            let row = line(for: task, in: data) + "\n"
            if fits(row) {
                text += row
                taskIDs.append(task.id)
            } else {
                truncated = true
            }
        }
        if text.isEmpty { text = "Keine passenden Datensätze gefunden.\n" }
        return Context(text: text, taskIDs: taskIDs, noteIDs: noteIDs, truncated: truncated, oversizedNoteIDs: oversized)
    }
}
#endif
