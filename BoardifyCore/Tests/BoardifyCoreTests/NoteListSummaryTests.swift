import Foundation
import Testing
@testable import BoardifyCore

struct NoteListSummaryTests {
    @Test("the excerpt takes the first lines as plain text and skips a heading that repeats the title")
    func excerptIsPlainText() {
        let summary = NoteListSummary(
            markdown: """
            # Launch-Checkliste

            Alles, was vor dem **Einreichen** fertig sein muss.
            - [x] Screenshots DE
            - [ ] Screenshots EN
            """,
            title: "Launch-Checkliste"
        )

        #expect(summary.excerptLines == ["Alles, was vor dem Einreichen fertig sein muss.", "Screenshots DE"])
    }

    @Test("headings, quotes, lists, code and links lose their markdown signs in the excerpt")
    func excerptStripsMarkdownSigns() {
        let summary = NoteListSummary(
            markdown: "## Vielleicht\n> `CHF 4.90` runden, siehe [Preisseite](https://example.com)\n1. Dritter",
            title: "Ideen"
        )

        #expect(summary.excerptLines == ["Vielleicht", "CHF 4.90 runden, siehe Preisseite"])
    }

    @Test("a checklist reports how many of its items are done")
    func checklistProgress() {
        let summary = NoteListSummary(
            markdown: "- [x] Eins\n* [X] Zwei\n  - [ ] Drei\n- [ ] Vier\n- kein Kästchen",
            title: "Liste"
        )

        #expect(summary.checklist == NoteChecklistProgress(done: 2, total: 4))
    }

    @Test("a note without a checklist reports its words, an empty note nothing")
    func wordCount() {
        let text = NoteListSummary(markdown: "Boardify 1.0 ist das **Planungstool**\nfür Solo-Gründer.", title: "Presse")
        #expect(text.checklist == nil)
        #expect(text.wordCount == 7)

        let empty = NoteListSummary(markdown: "  \n", title: "Leer")
        #expect(empty.excerptLines.isEmpty)
        #expect(empty.wordCount == 0)
        #expect(empty.checklist == nil)
    }

    @Test("a checkbox inside a fenced code block is code, not a checklist item")
    func fencedCodeIsNotAChecklist() {
        let summary = NoteListSummary(
            markdown: "So sieht es aus:\n```markdown\n- [x] sample\n# kein Titel\n```\n~~~\n- [ ] noch eins\n~~~",
            title: "Beispiel"
        )

        #expect(summary.checklist == nil)
        #expect(summary.excerptLines == ["So sieht es aus:", "- [x] sample"])
    }

    @Test("identifiers, inline code and lone signs keep their characters")
    func literalCharactersStay() {
        let summary = NoteListSummary(
            markdown: "Den API_KEY in `my_var * 2` setzen, 2 * 3 = 6 und snake_case bleibt\n_kursiv_ und **fett** verlieren ihre Zeichen",
            title: "Technik"
        )

        #expect(summary.excerptLines == [
            "Den API_KEY in my_var * 2 setzen, 2 * 3 = 6 und snake_case bleibt",
            "kursiv und fett verlieren ihre Zeichen",
        ])
        #expect(summary.wordCount == 18)
    }

    @Test("escaped signs stay as written, and a hash without a space is no heading")
    func escapedSignsStayLiteral() {
        let summary = NoteListSummary(
            markdown: "\\- kein Listenpunkt mit \\*Sternchen\\*\n#hashtag bleibt\n\\# kein Titel",
            title: "Zeichen"
        )

        #expect(summary.excerptLines == ["- kein Listenpunkt mit *Sternchen*", "#hashtag bleibt"])
        #expect(summary.checklist == nil)
    }

    @Test("signs without a partner stay, and a link target may hold balanced brackets")
    func unmatchedSignsAndBalancedLinkTargets() {
        let summary = NoteListSummary(
            markdown: "*todo und foo_ bleiben, [Info](https://example.com/a(b)) endet sauber\n[offen ohne Ziel und `ohne Ende",
            title: "Zeichen"
        )

        #expect(summary.excerptLines == [
            "*todo und foo_ bleiben, Info endet sauber",
            "[offen ohne Ziel und `ohne Ende",
        ])
    }

    @Test("a note at the size limit full of open brackets is summarised without delay")
    func hugeMalformedNoteStaysFast() {
        let singleLine = String(repeating: "[", count: 100_000)
        let manyLines = String(repeating: "[[[[ *a _b `c\n", count: 7_000)
        let clock = ContinuousClock()

        let elapsed = clock.measure {
            let first = NoteListSummary(markdown: singleLine, title: "Groß")
            let second = NoteListSummary(markdown: manyLines, title: "Groß")
            #expect(first.excerptLines.count == 1)
            #expect(second.excerptLines.count == 2)
            #expect(second.wordCount == 21_000)
        }

        // Linear work: far below a second even in a debug build; the quadratic scan took six.
        #expect(elapsed < .seconds(1))
    }

    @Test("the date names minutes within the hour, the time earlier today, yesterday or the day")
    func listDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 7200))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 15, minute: 30)))
        func ago(_ minutes: Int) -> Date { now.addingTimeInterval(TimeInterval(-minutes * 60)) }

        #expect(NoteListDate(modifiedAt: ago(0), now: now, calendar: calendar) == .minutesAgo(0))
        #expect(NoteListDate(modifiedAt: ago(9), now: now, calendar: calendar) == .minutesAgo(9))
        #expect(NoteListDate(modifiedAt: ago(59), now: now, calendar: calendar) == .minutesAgo(59))
        #expect(NoteListDate(modifiedAt: ago(60), now: now, calendar: calendar) == .today(ago(60)))
        #expect(NoteListDate(modifiedAt: ago(16 * 60), now: now, calendar: calendar) == .yesterday)
        let earlier = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 23, hour: 9)))
        #expect(NoteListDate(modifiedAt: earlier, now: now, calendar: calendar) == .day(earlier, showsYear: false))
        let lastYear = try #require(calendar.date(from: DateComponents(year: 2025, month: 12, day: 30, hour: 9)))
        #expect(NoteListDate(modifiedAt: lastYear, now: now, calendar: calendar) == .day(lastYear, showsYear: true))
        // A clock set back must not show a negative time.
        #expect(NoteListDate(modifiedAt: now.addingTimeInterval(120), now: now, calendar: calendar) == .minutesAgo(0))
    }
}
