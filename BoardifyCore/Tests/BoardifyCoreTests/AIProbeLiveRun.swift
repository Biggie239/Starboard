#if DEBUG && canImport(FoundationModels)
import Foundation
import Testing
@testable import BoardifyCore

/// The live run of the M9 probe against the on-device model. Off in the normal suite; it runs
/// only with `BOARDIFY_AI_PROBE_REPORT=<file>` and writes the measurement table there.
/// `BOARDIFY_AI_PROBE_RUNS` overrides the three runs per variant.
@Suite("AI probe live run")
struct AIProbeLiveRun {
    private static let reportPath = ProcessInfo.processInfo.environment["BOARDIFY_AI_PROBE_REPORT"]

    private static var deviceName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        ProcessInfo.processInfo.hostName
        #endif
    }

    @Test("asks the catalog and writes the report", .enabled(if: reportPath != nil))
    func liveRun() async throws {
        guard #available(macOS 26.4, iOS 26.4, *) else { return }
        let runner = AIProbeRunner()
        try #require(runner.isAvailable, "Apple Intelligence is not available on this device")
        let runs = ProcessInfo.processInfo.environment["BOARDIFY_AI_PROBE_RUNS"].flatMap(Int.init) ?? 3
        let results = await runner.run(runs: runs)
        let report = AIProbeReport.markdown(
            results: results,
            environment: runner.environment(),
            data: runner.data,
            device: Self.deviceName
        )
        let path = try #require(Self.reportPath)
        try report.write(toFile: path, atomically: true, encoding: .utf8)
    }
}

@Suite("AI probe report")
struct AIProbeReportTests {
    @Test("a run that is right everywhere and fast passes the Mac criteria")
    func passingSummary() throws {
        guard #available(macOS 26.4, iOS 26.4, *) else { return }
        let data = AIProbeDataset.make()
        let results = AIProbeCatalog.questions(for: data).map { question in
            let answer = Self.perfectAnswer(for: question)
            return AIProbeRunner.Result(
                variant: .tools, run: 1, question: question, answer: answer,
                score: AIProbeScorer.score(answer, for: question, in: data),
                seconds: 1.2, promptTokens: 300, chunked: false, toolCalls: 1, failure: nil, overflow: false
            )
        }
        let summary = AIProbeReport.summary(of: results, variant: .tools)
        #expect(summary.averageCorrect == 16)
        #expect(summary.passesMacCriteria)
        #expect(!summary.aborts)
    }

    @Test("three invented answers in one run trigger the abort criterion")
    func inventedAbort() throws {
        guard #available(macOS 26.4, iOS 26.4, *) else { return }
        let data = AIProbeDataset.make()
        let questions = Array(AIProbeCatalog.questions(for: data).prefix(3))
        let results = questions.map { question in
            let answer = AIProbeAnswerValue(text: "Das ist erfunden.", ids: ["A999"], count: nil)
            return AIProbeRunner.Result(
                variant: .preselection, run: 1, question: question, answer: answer,
                score: AIProbeScorer.score(answer, for: question, in: data),
                seconds: 1, promptTokens: nil, chunked: false, toolCalls: 0, failure: nil, overflow: false
            )
        }
        let summary = AIProbeReport.summary(of: results, variant: .preselection)
        #expect(summary.invented == 3)
        #expect(summary.aborts)
        #expect(AIProbeReport.markdown(results: results, environment: .init(contextSize: 4096, contextSizeMeasured: false, supportsGerman: true, systemVersion: "Test"), data: data, device: "Test").contains("erfunden: A999"))
    }

    /// Review of PR #122: a short prompt says nothing about the cause; tool output and schemas
    /// are not in the count.
    @Test("an overflow always counts as an overflow, whatever the prompt length")
    func overflowCounts() throws {
        guard #available(macOS 26.4, iOS 26.4, *) else { return }
        let data = AIProbeDataset.make()
        let question = try #require(AIProbeCatalog.questions(for: data).first)
        func result(tokens: Int) -> AIProbeRunner.Result {
            AIProbeRunner.Result(
                variant: .tools, run: 1, question: question, answer: nil, score: nil,
                seconds: 170, promptTokens: tokens, chunked: false, toolCalls: 2,
                failure: "Content contains 8193 tokens", overflow: true
            )
        }
        let summary = AIProbeReport.summary(of: [result(tokens: 280), result(tokens: 6000)], variant: .tools)
        #expect(summary.overflows == 2)
    }

    /// Review round 3 of PR #122: the unknown-project answer goes through the shared budget.
    @Test("an unknown project answer is charged to the shared budget and fails when nothing is left")
    func unknownProjectCharged() async throws {
        guard #available(macOS 26.4, iOS 26.4, *) else { return }
        let data = AIProbeDataset.make()
        let budget = AIProbeTokenBudget(limit: 200) { text in AIProbePreselector.estimatedTokens(text) }
        let tool = FindTasksTool(data: data, countOnly: false, budget: budget)
        let arguments = FindTasksTool.Arguments(projekt: "Marketing", status: "alle", zeitraum: nil, nurHohePrioritaet: nil)
        let first = try await tool.call(arguments: arguments)
        #expect(first.contains("gibt es nicht"))
        #expect(budget.used == AIProbePreselector.estimatedTokens(first))
        _ = try await tool.call(arguments: arguments)
        #expect(budget.used == 2 * AIProbePreselector.estimatedTokens(first))
        await #expect(throws: AIProbeBudgetError.self) {
            for _ in 0..<10 { _ = try await tool.call(arguments: arguments) }
        }
        #expect(budget.used <= 200)
    }

    @Test("an unknown project answer fails when the token counter fails")
    func unknownProjectCounterFailure() async throws {
        guard #available(macOS 26.4, iOS 26.4, *) else { return }
        struct CounterDown: Error {}
        let budget = AIProbeTokenBudget(limit: 200) { _ in throw CounterDown() }
        let tool = FindTasksTool(data: AIProbeDataset.make(), countOnly: true, budget: budget)
        await #expect(throws: AIProbeBudgetError.self) {
            _ = try await tool.call(arguments: .init(projekt: "Marketing", status: "alle", zeitraum: nil, nurHohePrioritaet: nil))
        }
    }

    /// Review round 3 of PR #122, P3: the times cover every attempt, failures included.
    @Test("the time summary includes failed attempts")
    func timesIncludeFailures() throws {
        guard #available(macOS 26.4, iOS 26.4, *) else { return }
        let data = AIProbeDataset.make()
        let question = try #require(AIProbeCatalog.questions(for: data).first)
        let ok = AIProbeRunner.Result(
            variant: .tools, run: 1, question: question, answer: nil, score: nil,
            seconds: 2, promptTokens: 100, chunked: false, toolCalls: 1, failure: nil, overflow: false
        )
        let failed = AIProbeRunner.Result(
            variant: .tools, run: 1, question: question, answer: nil, score: nil,
            seconds: 198, promptTokens: 100, chunked: false, toolCalls: 1, failure: "overflow", overflow: true
        )
        let summary = AIProbeReport.summary(of: [ok, failed], variant: .tools)
        #expect(summary.averageSeconds == 100)
        #expect(summary.slowestSeconds == 198)
    }

    private static func perfectAnswer(for question: AIProbeQuestion) -> AIProbeAnswerValue {
        switch question.expectation {
        case let .count(count): AIProbeAnswerValue(text: "Es sind \(count) Aufgaben.", ids: [], count: count)
        case let .ids(ids): AIProbeAnswerValue(text: "Das sind die passenden Aufgaben.", ids: Array(ids), count: nil)
        case let .rated(noteID): AIProbeAnswerValue(text: "Die Notiz fasst das Gespräch zusammen.", ids: [noteID], count: nil)
        }
    }
}
#endif
