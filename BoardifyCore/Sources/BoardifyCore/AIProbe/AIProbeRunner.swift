#if DEBUG && canImport(FoundationModels)
import Foundation
import FoundationModels
import Synchronization

/// Runs the probe catalog against Apple's on-device model (M9 Slice 8). Debug only; no user text of
/// the probe ever reaches the app.
@available(iOS 26.4, macOS 26.4, *)
struct AIProbeRunner {
    enum Variant: String, Sendable, CaseIterable {
        /// The model calls tools that return exact results from the code.
        case tools
        /// The code picks matching records and passes them as text.
        case preselection
    }

    struct Result: Sendable {
        let variant: Variant
        let run: Int
        let question: AIProbeQuestion
        let answer: AIProbeAnswerValue?
        let score: AIProbeScore?
        let seconds: Double
        /// Tokens of instructions and prompt, plus what the tools returned; without the tool and
        /// answer schemas, which the system does not count separately.
        let promptTokens: Int?
        let chunked: Bool
        let toolCalls: Int
        let failure: String?
        /// Prompt and answer together did not fit the model window; the cause is not known.
        let overflow: Bool
        /// Sections of long notes that could not be condensed.
        var failedPieces = 0
    }

    struct Environment: Sendable {
        let contextSize: Int
        let contextSizeMeasured: Bool
        let supportsGerman: Bool
        let systemVersion: String
    }

    let data: AIProbeDataset
    let model = SystemLanguageModel.default

    init(data: AIProbeDataset = .make()) {
        self.data = data
    }

    var isAvailable: Bool {
        if case .available = model.availability { true } else { false }
    }

    func environment() -> Environment {
        var size = 4096
        var measured = false
        if #available(iOS 27, macOS 27, *) {
            size = model.contextSize
            measured = true
        }
        let german = model.supportedLanguages.contains { $0.languageCode?.identifier == "de" }
        return Environment(
            contextSize: size,
            contextSizeMeasured: measured,
            supportsGerman: german,
            systemVersion: ProcessInfo.processInfo.operatingSystemVersionString
        )
    }

    /// Input may use at most 60 % of the window (plan Slice 8).
    var inputBudget: Int {
        environment().contextSize * 60 / 100
    }

    /// Every question is asked cold: long notes are condensed again inside its measured time.
    func run(runs: Int = 3, variants: [Variant] = Variant.allCases) async -> [Result] {
        var results: [Result] = []
        for variant in variants {
            for run in 1...runs {
                for question in AIProbeCatalog.questions(for: data) {
                    results.append(await ask(question, variant: variant, run: run))
                }
            }
        }
        return results
    }

    // MARK: - One question

    private var instructions: String {
        """
        Du beantwortest Fragen zu den Aufgaben und Notizen in der Planungs-App Starboard. \
        Heute ist \(data.referenceDescription). Eine Woche beginnt am Montag. \
        Stütze dich ausschließlich auf die gelieferten Daten und erfinde nichts. \
        Kennungen von Aufgaben beginnen mit A, von Notizen mit N, gefolgt von einer Zahl; übernimm sie nur aus den gelieferten Daten. Nenne in „kennungen“ genau die Kennungen der Aufgaben und Notizen, auf die sich deine Antwort stützt. \
        Passt nichts, sag das und lass „kennungen“ leer. Antworte immer auf Deutsch.
        """
    }

    private func ask(_ question: AIProbeQuestion, variant: Variant, run: Int) async -> Result {
        let recorder = CondensingRecorder()
        let model = model
        let budget = AIProbeTokenBudget(limit: inputBudget) { text in try await model.tokenCount(for: text) }
        let start = ContinuousClock.now
        var session = LanguageModelSession(model: model, instructions: instructions)
        do {
            _ = try await budget.fit { _ in instructions }
            let prompt: String
            switch variant {
            case .tools:
                session = LanguageModelSession(
                    model: model,
                    tools: [
                        FindTasksTool(data: data, countOnly: false, budget: budget),
                        FindTasksTool(data: data, countOnly: true, budget: budget),
                        ReadNoteTool(data: data, pieceBudget: inputBudget / 2, budget: budget, condense: condense, recorder: recorder),
                    ],
                    instructions: instructions
                )
                prompt = try await budget.fit { _ in question.text }
            case .preselection:
                prompt = try await preselectionPrompt(for: question.text, budget: budget, recorder: recorder)
            }
            let response = try await session.respond(to: prompt, generating: AIProbeModelAnswer.self)
            let answer = AIProbeAnswerValue(text: response.content.antwort, ids: response.content.kennungen, count: response.content.anzahl)
            return Result(
                variant: variant, run: run, question: question, answer: answer,
                score: AIProbeScorer.score(answer, for: question, in: data),
                seconds: Self.seconds(since: start), promptTokens: budget.used, chunked: recorder.chunked,
                toolCalls: Self.toolCalls(in: session), failure: nil, overflow: false,
                failedPieces: recorder.failedPieces
            )
        } catch {
            return Result(
                variant: variant, run: run, question: question, answer: nil, score: nil,
                seconds: Self.seconds(since: start), promptTokens: budget.used, chunked: recorder.chunked,
                toolCalls: Self.toolCalls(in: session), failure: String(describing: error).prefix(160).description,
                overflow: Self.isOverflow(error),
                failedPieces: recorder.failedPieces
            )
        }
    }

    /// Variant (b) from the question text alone; long notes it names are condensed here, inside
    /// the measured time. The budget checks the whole prompt with the model's tokenizer.
    private func preselectionPrompt(for question: String, budget: AIProbeTokenBudget, recorder: CondensingRecorder) async throws -> String {
        let context = AIProbePreselector.context(for: question, in: data, tokenBudget: budget.remaining)
        var condensed: [String: String] = [:]
        for noteID in context.oversizedNoteIDs {
            guard let note = data.note(withID: noteID) else { continue }
            let result = await AIProbeCondenser.condense(note, pieceBudget: inputBudget / 2, summarize: condense)
            recorder.record(result)
            condensed[noteID] = result.text
        }
        let data = data
        return try await budget.fit { allowance in
            AIProbePreselector.prompt(question: question, in: data, tokenBudget: allowance, condensed: condensed).text
        }
    }

    // MARK: - Long notes

    private var condense: @Sendable (String) async throws -> String {
        let model = model
        return { piece in
            let session = LanguageModelSession(model: model, instructions: "Fasse den Abschnitt in höchstens fünf Stichpunkten auf Deutsch zusammen. Erfinde nichts.")
            return try await session.respond(to: piece).content
        }
    }

    // MARK: - Helpers

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
    }

    private static func toolCalls(in session: LanguageModelSession) -> Int {
        session.transcript.reduce(0) { count, entry in
            if case let .toolCalls(calls) = entry { count + calls.count } else { count }
        }
    }

    private static func isOverflow(_ error: any Error) -> Bool {
        if #available(iOS 27, macOS 27, *), let error = error as? LanguageModelError, case .contextSizeExceeded = error {
            return true
        }
        if let error = error as? LanguageModelSession.GenerationError, case .exceededContextWindowSize = error {
            return true
        }
        return false
    }
}

extension AIProbeQuestion.Expectation {
    var ratedNoteID: String? {
        if case let .rated(noteID) = self { noteID } else { nil }
    }
}

@available(iOS 26.4, macOS 26.4, *)
@Generable
struct AIProbeModelAnswer {
    @Guide(description: "Die Antwort auf Deutsch, ein bis vier Sätze.")
    var antwort: String
    @Guide(description: "Die Kennungen aller Aufgaben und Notizen aus den gelieferten Daten, auf die sich die Antwort stützt. Leer, wenn nichts passt.")
    var kennungen: [String]
    @Guide(description: "Die gezählte Anzahl, nur bei Fragen nach einer Anzahl, sonst leer.")
    var anzahl: Int?
}

// MARK: - Tools

@available(iOS 26.4, macOS 26.4, *)
struct FindTasksTool: Tool {
    let data: AIProbeDataset
    let countOnly: Bool
    /// Shared with the prompt and the other tools of this answer.
    let budget: AIProbeTokenBudget

    var name: String { countOnly ? "zaehleAufgaben" : "findeAufgaben" }
    var description: String {
        countOnly
            ? "Zählt Aufgaben nach Projekt, Status, Zeitraum und Priorität und liefert die genaue Anzahl mit den Kennungen."
            : "Findet Aufgaben nach Projekt, Status, Zeitraum und Priorität und liefert sie mit Kennung, Titel, Fälligkeit und Erledigt-Datum."
    }

    @Generable
    struct Arguments {
        @Guide(description: "Name oder Teil des Projektnamens; leer für alle Projekte.")
        var projekt: String?
        @Guide(description: "offen, erledigt oder alle", .anyOf(["offen", "erledigt", "alle"]))
        var status: String
        @Guide(description: "Nur angeben, wenn die Frage einen Zeitraum nennt: Fälligkeit bei offenen, Erledigung bei erledigten Aufgaben. letzterMonat ist der Vormonat. Sonst leer lassen.", .anyOf(["heute", "gestern", "dieseWoche", "naechsteWoche", "letzteWoche", "letzterMonat", "ueberfaellig"]))
        var zeitraum: String?
        @Guide(description: "Nur true, wenn die Frage ausdrücklich nach hoher Priorität fragt, sonst leer lassen.")
        var nurHohePrioritaet: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let status: AIProbeTaskFilter.Status = switch arguments.status {
        case "offen": .open
        case "erledigt": .completed
        default: .any
        }
        let window: AIProbeTaskFilter.Window = switch arguments.zeitraum ?? "" {
        case "heute": .today
        case "gestern": .yesterday
        case "dieseWoche": .thisWeek
        case "naechsteWoche": .nextWeek
        case "letzteWoche": .lastWeek
        case "letzterMonat": .lastMonth
        case "ueberfaellig": .overdue
        default: .any
        }
        if let project = arguments.projekt, !project.isEmpty, data.project(named: project) == nil {
            let name = String(project.prefix(40))
            let text = "Ein Projekt „\(name)“ gibt es nicht. Vorhandene Projekte: \(data.projects.joined(separator: ", "))."
            return try await budget.fit { _ in text }
        }
        let tasks = data.tasks(matching: AIProbeTaskFilter(
            project: arguments.projekt,
            status: status,
            window: window,
            minimumPriority: arguments.nurHohePrioritaet == true ? .high : nil
        ))
        if countOnly {
            let text = "Anzahl: \(tasks.count). Kennungen: \(tasks.map(\.id).joined(separator: ", "))"
            return try await budget.fit { _ in text }
        }
        guard !tasks.isEmpty else { return try await budget.fit { _ in "Keine passenden Aufgaben." } }
        let lines = tasks.map { AIProbePreselector.line(for: $0, in: data) }
        // At most half of what is left, so a later call still has room.
        return try await budget.fit { allowance in
            var output = ""
            for line in lines {
                guard AIProbePreselector.estimatedTokens(output + line + "\n(weitere gekürzt)") <= allowance / 2 else {
                    return output + "(weitere Aufgaben gekürzt)"
                }
                output += line + "\n"
            }
            return output
        }
    }
}

@available(iOS 26.4, macOS 26.4, *)
private struct ReadNoteTool: Tool {
    let data: AIProbeDataset
    /// Section size for condensing; each section goes to its own session.
    let pieceBudget: Int
    let budget: AIProbeTokenBudget
    let condense: @Sendable (String) async throws -> String
    let recorder: CondensingRecorder

    let name = "liesNotiz"
    let description = "Liest eine Notiz anhand ihres Titels oder eines Teils davon."

    @Generable
    struct Arguments {
        @Guide(description: "Titel der Notiz oder ein Teil davon.")
        var titel: String
    }

    func call(arguments: Arguments) async throws -> String {
        let wanted = arguments.titel.lowercased()
        guard let note = data.notes.first(where: { $0.title.lowercased().contains(wanted) || wanted.contains($0.title.lowercased()) }) else {
            let text = "Keine Notiz mit diesem Titel. Vorhandene Notizen: \(data.notes.map(\.title).joined(separator: ", "))."
            return try await budget.fit { _ in text }
        }
        let full = "Notiz \(note.id): \(note.title) (Projekt \(note.project))\n\(note.body)"
        if AIProbePreselector.estimatedTokens(full) <= budget.remaining {
            do {
                return try await budget.fit { _ in full }
            } catch AIProbeBudgetError.exceeded {
                // The estimate was too low; condense instead.
            }
        }
        // Too long for the window: condensed now, within the measured time of the answer, and cut
        // to what is left of the budget.
        let result = await AIProbeCondenser.condense(note, pieceBudget: pieceBudget, summarize: condense)
        recorder.record(result)
        let header = "Notiz \(note.id): \(note.title), zu lang, verdichtet aus Abschnitten:\n"
        return try await budget.fit { allowance in
            let room = max(allowance - AIProbePreselector.estimatedTokens(header), 0) * 4
            return header + String(result.text.prefix(room))
        }
    }
}

/// Collects what condensing long notes cost one answer; tools run off the caller's task.
final class CondensingRecorder: Sendable {
    private let state = Mutex<(chunked: Bool, failedPieces: Int)>((false, 0))

    func record(_ result: AIProbeCondenser.Condensed) {
        state.withLock { $0 = (true, $0.failedPieces + result.failedPieces.count) }
    }

    var chunked: Bool { state.withLock { $0.chunked } }
    var failedPieces: Int { state.withLock { $0.failedPieces } }
}
#endif
