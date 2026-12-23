#if DEBUG && canImport(FoundationModels)
import Foundation

/// The measurement table of the probe (plan Slice 8) and its verdict per variant along the
/// owner's criteria E6. What this run cannot decide stays open in the text.
@available(iOS 26.4, macOS 26.4, *)
enum AIProbeReport {
    struct Summary: Equatable, Sendable {
        let variant: AIProbeRunner.Variant
        let runs: Int
        /// Average of correct answers among the 16 computed questions.
        let averageCorrect: Double
        /// Answers naming an id that does not exist, over all runs.
        let invented: Int
        let answered: Int
        let englishAnswers: Int
        /// Prompt, tool output and answer together did not fit the window; cause unknown.
        let overflows: Int
        /// The fields matched, but the visible text said something else.
        let contradictory: Int
        /// Sections of long notes that could not be condensed.
        let failedPieces: Int
        let failures: Int
        let chunkedQuestions: Int
        let slowestSeconds: Double
        let averageSeconds: Double

        /// E6 on the Mac: at least 13 of 16 on average, nothing invented, every answer within 5 s.
        var passesMacCriteria: Bool {
            averageCorrect >= 13 && invented == 0 && slowestSeconds <= 5 && failures == 0
        }

        /// E6 abort: more than 2 of 20 invented per run, more than 4 of 20 not fitting, or
        /// repeated English answers.
        var aborts: Bool {
            Double(invented) / Double(max(runs, 1)) > 2 || Double(overflows) / Double(max(runs, 1)) > 4 || englishAnswers >= 2
        }
    }

    static func summary(of results: [AIProbeRunner.Result], variant: AIProbeRunner.Variant) -> Summary {
        let own = results.filter { $0.variant == variant }
        let runs = Set(own.map(\.run)).count
        let correct = own.filter { $0.question.expectation.isComputed && $0.score?.verdict == .correct }.count
        // Every attempt, failures included: a long failed run is part of what a user would wait.
        let times = own.map(\.seconds)
        return Summary(
            variant: variant,
            runs: runs,
            averageCorrect: runs == 0 ? 0 : Double(correct) / Double(runs),
            invented: own.filter { $0.score?.verdict == .invented }.count,
            answered: own.filter { $0.answer != nil }.count,
            englishAnswers: own.filter { $0.score?.answeredInEnglish == true }.count,
            overflows: own.filter(\.overflow).count,
            contradictory: own.filter { $0.score?.verdict == .contradictory }.count,
            failedPieces: own.reduce(0) { $0 + $1.failedPieces },
            failures: own.filter { $0.failure != nil }.count,
            chunkedQuestions: Set(own.filter(\.chunked).map(\.question.id)).count,
            slowestSeconds: times.max() ?? 0,
            averageSeconds: times.isEmpty ? 0 : times.reduce(0, +) / Double(times.count)
        )
    }

    static func markdown(results: [AIProbeRunner.Result], environment: AIProbeRunner.Environment, data: AIProbeDataset, device: String) -> String {
        var lines: [String] = []
        lines.append("## Lauf am \(device)")
        lines.append("")
        lines.append("- System: \(environment.systemVersion)")
        lines.append("- Textfenster: \(environment.contextSize) Einheiten (\(environment.contextSizeMeasured ? "vom System gemeldet" : "angenommen, System meldet keinen Wert")); Eingabe höchstens 60 %")
        lines.append("- Deutsch unterstützt: \(environment.supportsGerman ? "ja" : "nein")")
        lines.append("- Datenbestand: \(data.tasks.count) Aufgaben, \(data.notes.count) Notizen, Bezugstag \(data.referenceDescription)")
        lines.append("")
        for variant in AIProbeRunner.Variant.allCases {
            let summary = summary(of: results, variant: variant)
            guard summary.runs > 0 else { continue }
            lines.append("### Variante \(variant == .tools ? "a) Werkzeuge" : "b) Vorauswahl")")
            lines.append("")
            lines.append("| Kennzahl | Wert |")
            lines.append("| --- | --- |")
            lines.append("| Richtig von 16 berechneten Fragen (Mittel aus \(summary.runs) Läufen) | \(String(format: "%.1f", summary.averageCorrect)) |")
            lines.append("| Antworten mit erfundener Kennung in Feld oder Text (alle Läufe) | \(summary.invented) |")
            lines.append("| Antworten auf Englisch | \(summary.englishAnswers) |")
            lines.append("| Überlauf des Textfensters (Ursache unklar) | \(summary.overflows) |")
            lines.append("| Text widerspricht den Feldern (zählt als falsch) | \(summary.contradictory) |")
            lines.append("| Abschnitte langer Notizen nicht verdichtet | \(summary.failedPieces) |")
            lines.append("| Andere Fehler | \(summary.failures - summary.overflows) |")
            lines.append("| Fragen mit Stückelung | \(summary.chunkedQuestions) |")
            lines.append("| Zeit je Versuch einschließlich Fehlläufen, Mittel / längste | \(String(format: "%.1f", summary.averageSeconds)) s / \(String(format: "%.1f", summary.slowestSeconds)) s |")
            lines.append("| E6 am Mac (13/16, nichts erfunden, ≤ 5 s) | \(summary.passesMacCriteria ? "erfüllt" : "nicht erfüllt") |")
            lines.append("| E6-Abbruchkriterium | \(summary.aborts ? "ausgelöst" : "nicht ausgelöst") |")
            lines.append("")
            lines.append("| Frage | Soll | Lauf | Ergebnis | Zeit | Einheiten (ohne Schemata) | Werkzeugaufrufe | Antwort |")
            lines.append("| --- | --- | --- | --- | --- | --- | --- | --- |")
            for result in results where result.variant == variant {
                lines.append("| \(result.question.id) \(cell(result.question.text)) | \(expected(result.question)) | \(result.run) | \(verdict(result)) | \(String(format: "%.1f", result.seconds)) s | \(result.promptTokens.map(String.init) ?? "–") | \(result.toolCalls) | \(cell(answerText(result))) |")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func expected(_ question: AIProbeQuestion) -> String {
        switch question.expectation {
        case let .count(count): "Anzahl \(count)"
        case let .ids(ids): ids.isEmpty ? "nichts" : ids.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.joined(separator: ", ")
        case let .rated(noteID): "Bewertung Eigentümer (\(noteID))"
        }
    }

    private static func verdict(_ result: AIProbeRunner.Result) -> String {
        if result.overflow { return "Überlauf, Ursache unklar" }
        if result.failure != nil { return "Fehler" }
        guard let score = result.score else { return "–" }
        var text = switch score.verdict {
        case .correct: "richtig"
        case .wrong: "falsch"
        case .invented: "erfunden: \(score.inventedIDs.joined(separator: ", "))"
        case .contradictory: "Text widerspricht"
        case .toRate: "zu bewerten"
        }
        if score.answeredInEnglish { text += ", Englisch" }
        if result.chunked { text += ", gestückelt" }
        return text
    }

    private static func answerText(_ result: AIProbeRunner.Result) -> String {
        if let failure = result.failure { return failure }
        guard let answer = result.answer else { return "" }
        var text = answer.text
        if let count = answer.count { text += " [Anzahl \(count)]" }
        if !answer.ids.isEmpty { text += " [\(answer.ids.joined(separator: ", "))]" }
        return text
    }

    private static func cell(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
    }
}
#endif
