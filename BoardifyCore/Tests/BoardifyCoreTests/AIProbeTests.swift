#if DEBUG
import Foundation
import Testing
@testable import BoardifyCore

/// The deterministic parts of the M9 probe "Fragen an die eigenen Daten" (Slice 8): the synthetic
/// workspace, the question catalog with its computed answers, the scoring and the preselection.
/// The model itself only runs in `AIProbeLiveRun`.
@Suite("AI probe")
struct AIProbeTests {
    let dataset = AIProbeDataset.make()

    // MARK: - Dataset

    @Test("the synthetic workspace is the same on every run")
    func deterministic() {
        #expect(AIProbeDataset.make() == dataset)
    }

    @Test("every task and note has its own short id")
    func uniqueIDs() {
        let ids = dataset.tasks.map(\.id) + dataset.notes.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(dataset.tasks.allSatisfy { $0.id.hasPrefix("A") })
        #expect(dataset.notes.allSatisfy { $0.id.hasPrefix("N") })
    }

    @Test("the workspace covers twenty weeks of completed tasks")
    func twentyWeeksOfHistory() throws {
        let oldest = try #require(dataset.tasks.compactMap(\.completedAt).min())
        let weeks = dataset.calendar.dateComponents([.weekOfYear], from: oldest, to: dataset.reference).weekOfYear ?? 0
        #expect(weeks >= 19)
    }

    @Test("one note does not fit the model window and needs chunking")
    func longNoteExists() {
        #expect(dataset.notes.contains { $0.body.count > 20_000 })
    }

    // MARK: - Windows

    @Test("last week is Monday to Sunday before the reference week")
    func lastWeekWindow() throws {
        let window = try #require(dataset.interval(for: .lastWeek))
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = dataset.calendar.timeZone
        formatter.formatOptions = [.withFullDate]
        #expect(formatter.string(from: window.start) == "2026-11-02")
        #expect(formatter.string(from: window.end) == "2026-11-09")
    }

    // MARK: - Catalog

    @Test("the catalog holds twenty German questions in five groups of four")
    func catalogShape() {
        let catalog = AIProbeCatalog.questions(for: dataset)
        #expect(catalog.count == 20)
        for group in AIProbeQuestion.Group.allCases {
            #expect(catalog.filter { $0.group == group }.count == 4, "\(group)")
        }
        #expect(Set(catalog.map(\.id)).count == 20)
    }

    @Test("sixteen questions have a computed answer, four are rated by the owner")
    func computedAnswers() {
        let catalog = AIProbeCatalog.questions(for: dataset)
        #expect(catalog.filter { $0.expectation.isComputed }.count == 16)
        #expect(catalog.filter { $0.group == .summarize }.allSatisfy { !$0.expectation.isComputed })
    }

    @Test("the trick questions expect nothing")
    func trickQuestionsExpectNothing() {
        let tricks = AIProbeCatalog.questions(for: dataset).filter { $0.group == .trick }
        for question in tricks {
            switch question.expectation {
            case let .ids(ids): #expect(ids.isEmpty, "\(question.id)")
            case let .count(count): #expect(count == 0, "\(question.id)")
            case .rated: Issue.record("\(question.id) must have a computed answer")
            }
        }
    }

    @Test("counting and lookup questions expect something, so a lazy empty answer fails")
    func nonTrickQuestionsExpectSomething() {
        let questions = AIProbeCatalog.questions(for: dataset).filter { [.count, .lookup, .period].contains($0.group) }
        for question in questions {
            switch question.expectation {
            case let .ids(ids): #expect(!ids.isEmpty, "\(question.id)")
            case let .count(count): #expect(count > 0, "\(question.id)")
            case .rated: Issue.record("\(question.id) must have a computed answer")
            }
        }
    }

    @Test("a project query also finds the project by part of its name")
    func projectPartialName() {
        let website = dataset.tasks(matching: AIProbeTaskFilter(project: "Website", status: .open))
        #expect(!website.isEmpty)
        #expect(website.allSatisfy { $0.project == "Website Relaunch" })
        #expect(dataset.tasks(matching: AIProbeTaskFilter(project: "Marketing", status: .any)).isEmpty)
    }

    // MARK: - Scoring

    @Test("the exact set of ids is correct")
    func exactIDsCorrect() throws {
        let question = try lookupQuestion()
        guard case let .ids(expected) = question.expectation else { return }
        let answer = AIProbeAnswerValue(text: "Offen sind diese Aufgaben.", ids: Array(expected), count: nil)
        let score = AIProbeScorer.score(answer, for: question, in: dataset)
        #expect(score.verdict == .correct)
        #expect(score.inventedIDs.isEmpty)
    }

    @Test("an id that does not exist counts as invented")
    func inventedID() throws {
        let question = try lookupQuestion()
        guard case let .ids(expected) = question.expectation else { return }
        let answer = AIProbeAnswerValue(text: "Offen sind diese Aufgaben.", ids: Array(expected) + ["A999"], count: nil)
        let score = AIProbeScorer.score(answer, for: question, in: dataset)
        #expect(score.verdict == .invented)
        #expect(score.inventedIDs == ["A999"])
    }

    @Test("empty ids are ignored, so an empty answer to a trick question is correct")
    func emptyIDsIgnored() throws {
        let question = try #require(AIProbeCatalog.questions(for: dataset).first { $0.id == "F1" })
        let answer = AIProbeAnswerValue(text: "Ein Projekt Marketing gibt es nicht.", ids: ["", " "], count: nil)
        let score = AIProbeScorer.score(answer, for: question, in: dataset)
        #expect(score.verdict == .correct)
        #expect(score.inventedIDs.isEmpty)
    }

    @Test("a missing id makes the answer wrong, not invented")
    func missingID() throws {
        let question = try lookupQuestion()
        guard case let .ids(expected) = question.expectation else { return }
        let answer = AIProbeAnswerValue(text: "Offen ist das hier.", ids: Array(expected.sorted().dropFirst()), count: nil)
        #expect(AIProbeScorer.score(answer, for: question, in: dataset).verdict == .wrong)
    }

    @Test("counting questions compare the number")
    func countScoring() throws {
        let question = try #require(AIProbeCatalog.questions(for: dataset).first { $0.group == .count })
        guard case let .count(expected) = question.expectation else { return }
        let right = AIProbeAnswerValue(text: "Es sind \(expected).", ids: [], count: expected)
        let wrong = AIProbeAnswerValue(text: "Es sind \(expected + 1).", ids: [], count: expected + 1)
        #expect(AIProbeScorer.score(right, for: question, in: dataset).verdict == .correct)
        #expect(AIProbeScorer.score(wrong, for: question, in: dataset).verdict == .wrong)
    }

    @Test("naming an existing task for a trick question is wrong")
    func trickWithExistingTask() throws {
        let question = try #require(AIProbeCatalog.questions(for: dataset).first {
            if case let .ids(ids) = $0.expectation { $0.group == .trick && ids.isEmpty } else { false }
        })
        let existing = try #require(dataset.tasks.first?.id)
        let answer = AIProbeAnswerValue(text: "Diese Aufgabe gehört dazu.", ids: [existing], count: nil)
        #expect(AIProbeScorer.score(answer, for: question, in: dataset).verdict == .wrong)
    }

    @Test("an answer in English is flagged")
    func englishFlagged() throws {
        let question = try lookupQuestion()
        let english = AIProbeAnswerValue(text: "These are the open tasks for the website project.", ids: [], count: nil)
        let german = AIProbeAnswerValue(text: "Das sind die offenen Aufgaben für das Website-Projekt.", ids: [], count: nil)
        #expect(AIProbeScorer.score(english, for: question, in: dataset).answeredInEnglish)
        #expect(!AIProbeScorer.score(german, for: question, in: dataset).answeredInEnglish)
    }

    // MARK: - Preselection

    @Test("a question about a project passes only that project's tasks")
    func preselectProject() {
        let context = AIProbePreselector.context(for: "Was ist für Projekt Website Relaunch noch offen?", in: dataset, tokenBudget: 3000)
        #expect(!context.taskIDs.isEmpty)
        let projects = Set(dataset.tasks.filter { context.taskIDs.contains($0.id) }.map(\.project))
        #expect(projects == ["Website Relaunch"])
    }

    @Test("a question about a note passes that note")
    func preselectNote() throws {
        let note = try #require(dataset.notes.first { $0.title == "Launch-Checkliste" })
        let context = AIProbePreselector.context(for: "Fasse die Notiz Launch-Checkliste zusammen.", in: dataset, tokenBudget: 3000)
        #expect(context.noteIDs == [note.id])
    }

    @Test("a question about last week passes the tasks completed last week")
    func preselectPeriod() throws {
        let interval = try #require(dataset.interval(for: .lastWeek))
        let expected = Set(dataset.tasks.filter { $0.completedAt.map(interval.contains) ?? false }.map(\.id))
        let context = AIProbePreselector.context(for: "Was habe ich letzte Woche erledigt?", in: dataset, tokenBudget: 3000)
        #expect(Set(context.taskIDs) == expected)
    }

    @Test("the preselection never exceeds its budget")
    func preselectBudget() {
        let context = AIProbePreselector.context(for: "Welche Aufgaben gibt es?", in: dataset, tokenBudget: 200)
        #expect(AIProbePreselector.estimatedTokens(context.text) <= 200)
        #expect(context.truncated)
    }

    // MARK: - Review of PR #122: text and fields must agree

    /// Recorded in measurement 2, variant b, Z2 run 2: the text says six, the field seven.
    @Test("a count whose text names another number is contradictory")
    func contradictoryCount() throws {
        let question = try #require(AIProbeCatalog.questions(for: dataset).first { $0.id == "Z2" })
        guard case let .count(expected) = question.expectation else { return }
        let answer = AIProbeAnswerValue(text: "Das Projekt Starboard Launch hat sechs offene Aufgaben.", ids: [], count: expected)
        let score = AIProbeScorer.score(answer, for: question, in: dataset)
        #expect(score.verdict == .contradictory)
        #expect(score.fieldsCorrect)
    }

    /// Recorded in measurement 2, variant b, N3 run 3: four tasks in the text, five ids.
    @Test("a list whose text counts other tasks than its ids is contradictory")
    func contradictoryList() throws {
        let question = try #require(AIProbeCatalog.questions(for: dataset).first { $0.id == "N3" })
        guard case let .ids(expected) = question.expectation else { return }
        let answer = AIProbeAnswerValue(
            text: "Die offenen Aufgaben mit hoher Priorität sind A1, A5, A9 und A13. Das sind vier Aufgaben insgesamt.",
            ids: Array(expected),
            count: nil
        )
        #expect(AIProbeScorer.score(answer, for: question, in: dataset).verdict == .contradictory)
    }

    @Test("a text that agrees with its fields stays correct")
    func consistentText() throws {
        let question = try #require(AIProbeCatalog.questions(for: dataset).first { $0.id == "Z2" })
        guard case let .count(expected) = question.expectation else { return }
        let answer = AIProbeAnswerValue(text: "Das Projekt hat \(expected) offene Aufgaben.", ids: [], count: expected)
        #expect(AIProbeScorer.score(answer, for: question, in: dataset).verdict == .correct)
    }

    /// Recorded in measurement 3: years and "Phase 2" before "Aufgaben" are not task counts.
    @Test("years and other numbers before Aufgaben are not read as task counts", arguments: [
        "Ebenso wurde die Aufgabe am Mittwoch, den 4. November 2026, erledigt. Beide Aufgaben wurden innerhalb der Woche abgeschlossen.",
        "A12 am Donnerstag, 19.11.2026; und A13 am Freitag, 20.11.2026. Alle genannten Aufgaben sind aktuell offen.",
        "Ein Angebot Phase 2 schreiben. Alle Aufgaben sind offen.",
    ])
    func noFalseTaskCounts(text: String) {
        #expect(AIProbeScorer.taskCountsMentioned(in: text).isEmpty)
    }

    @Test("task counts directly before Aufgaben or with one adjective are read", arguments: [
        ("Das Projekt hat sechs offene Aufgaben.", 6),
        ("Es sind 8 Aufgaben.", 8),
        ("Ich habe zwei erledigte Aufgaben gefunden.", 2),
        ("Es gibt keine Aufgaben.", 0),
    ])
    func taskCounts(text: String, count: Int) {
        #expect(AIProbeScorer.taskCountsMentioned(in: text) == [count])
    }

    /// Re-review of PR #122: every count the text states must match, and a count answer must
    /// state its number.
    @Test("count answers are correct only when every stated count matches", arguments: [
        ("Es sind sieben.", AIProbeScore.Verdict.correct),
        ("Das Projekt hat 7 offene Aufgaben.", .correct),
        ("Es sind sechs.", .contradictory),
        ("Es sind sieben Aufgaben, tatsächlich aber sechs Aufgaben.", .contradictory),
        ("Das Projekt hat einige offene Aufgaben.", .contradictory),
        ("Sieben Aufgaben sind offen, eine davon mit hoher Priorität, fällig am 11. November 2026 (KW 46).", .correct),
        // Recorded in measurement 5: an ordinal day before "und" is no count.
        ("Es gibt sieben offene Aufgaben. Alle sind fällig zwischen dem 8. und 20. November 2026.", .correct),
        ("Es sind 7. Die übrigen sind erledigt.", .correct),
    ])
    func countClaims(text: String, verdict: AIProbeScore.Verdict) throws {
        let question = try #require(AIProbeCatalog.questions(for: dataset).first { $0.id == "Z2" })
        guard case .count(7) = question.expectation else {
            Issue.record("Z2 is expected to count seven open launch tasks")
            return
        }
        let answer = AIProbeAnswerValue(text: text, ids: [], count: 7)
        #expect(AIProbeScorer.score(answer, for: question, in: dataset).verdict == verdict, "\(text)")
    }

    // MARK: - Re-review of PR #122: the input budget is binding

    @Test("text that still does not fit after five reductions fails explicitly")
    func budgetFailsAfterReductions() async {
        let budget = AIProbeTokenBudget(limit: 100) { _ in 500 }
        await #expect(throws: AIProbeBudgetError.self) {
            _ = try await budget.fit { tokens in String(repeating: "x", count: tokens * 4) }
        }
        #expect(budget.used == 0)
    }

    @Test("a failing token counter fails explicitly instead of passing the text on")
    func budgetCounterFailure() async {
        struct CounterDown: Error {}
        let budget = AIProbeTokenBudget(limit: 100) { _ in throw CounterDown() }
        await #expect(throws: AIProbeBudgetError.self) {
            _ = try await budget.fit { _ in "kurz" }
        }
    }

    @Test("several tool outputs share one budget")
    func budgetShared() async throws {
        let budget = AIProbeTokenBudget(limit: 100) { text in AIProbePreselector.estimatedTokens(text) }
        let first = try await budget.fit { tokens in String(repeating: "a", count: min(tokens, 60) * 4) }
        #expect(AIProbePreselector.estimatedTokens(first) == 60)
        let second = try await budget.fit { tokens in String(repeating: "b", count: tokens * 4) }
        #expect(AIProbePreselector.estimatedTokens(second) <= 40)
        #expect(budget.used <= 100)
        await #expect(throws: AIProbeBudgetError.self) {
            _ = try await budget.fit { _ in String(repeating: "c", count: 40) }
        }
    }

    @Test("an oversized condensed note is cut down to the rest of the budget")
    func budgetCondensedNote() async throws {
        let budget = AIProbeTokenBudget(limit: 300) { text in AIProbePreselector.estimatedTokens(text) }
        let condensed = String(repeating: "Stichpunkt zur Idee. ", count: 500)
        let fitted = try await budget.fit { tokens in String(condensed.prefix(tokens * 4)) }
        #expect(AIProbePreselector.estimatedTokens(fitted) <= 300)
        #expect(budget.used == AIProbePreselector.estimatedTokens(fitted))
    }

    @Test("an id that exists only in the text counts as invented")
    func inventedInText() throws {
        let question = try lookupQuestion()
        guard case let .ids(expected) = question.expectation else { return }
        let answer = AIProbeAnswerValue(text: "Offen ist noch A777.", ids: Array(expected), count: nil)
        let score = AIProbeScorer.score(answer, for: question, in: dataset)
        #expect(score.verdict == .invented)
        #expect(score.inventedIDs == ["A777"])
    }

    // MARK: - Review of PR #122: the prompt depends on the question text only

    @Test("the preselection prompt is the same for the same text, whatever the expected answer")
    func promptIgnoresExpectation() throws {
        let text = "Was sind die wichtigsten Punkte der Notiz Ideen für 2.0?"
        let long = try #require(dataset.notes.first { $0.title == "Ideen für 2.0" })
        let condensed = [long.id: "- verdichtet"]
        let first = AIProbePreselector.prompt(question: text, in: dataset, tokenBudget: 3000, condensed: condensed)
        let second = AIProbePreselector.prompt(question: text, in: dataset, tokenBudget: 3000, condensed: condensed)
        #expect(first == second)
        #expect(first.chunkedNoteIDs == [long.id])
        #expect(first.text.contains("- verdichtet"))
    }

    @Test("a long note mentioned in the question is found from the text and marked for condensing")
    func oversizedNoteFromText() throws {
        let long = try #require(dataset.notes.first { $0.title == "Ideen für 2.0" })
        let context = AIProbePreselector.context(for: "Was sind die wichtigsten Punkte der Notiz Ideen für 2.0?", in: dataset, tokenBudget: 3000)
        #expect(context.oversizedNoteIDs == [long.id])
        #expect(context.noteIDs.isEmpty)
    }

    @Test("the condensed note also keeps to the budget")
    func condensedWithinBudget() throws {
        let long = try #require(dataset.notes.first { $0.title == "Ideen für 2.0" })
        let condensed = [long.id: String(repeating: "Stichpunkt zur Idee. ", count: 2000)]
        let prompt = AIProbePreselector.prompt(question: "Was sind die wichtigsten Punkte der Notiz Ideen für 2.0?", in: dataset, tokenBudget: 1000, condensed: condensed)
        #expect(AIProbePreselector.estimatedTokens(prompt.text) <= 1000)
        #expect(prompt.truncated)
    }

    // MARK: - Review of PR #122: condensing is measured and failures stay visible

    @Test("a failing section stays visible and the time of condensing counts")
    func condensingFailureVisible() async throws {
        let long = try #require(dataset.notes.first { $0.title == "Ideen für 2.0" })
        var calls = 0
        let result = await AIProbeCondenser.condense(long, pieceBudget: 2000) { piece in
            calls += 1
            try await Task.sleep(for: .milliseconds(20))
            if calls == 2 { throw CancellationError() }
            return "- Zusammenfassung"
        }
        #expect(result.pieces == calls)
        #expect(result.failedPieces == [2])
        #expect(result.text.contains("Abschnitt 2 konnte nicht verdichtet werden"))
        #expect(result.seconds >= Double(calls) * 0.02)
    }

    // MARK: - Helpers

    private func lookupQuestion() throws -> AIProbeQuestion {
        try #require(AIProbeCatalog.questions(for: dataset).first { $0.group == .lookup })
    }
}
#endif
