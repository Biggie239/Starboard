import Foundation
import Testing
@testable import BoardifyCore

struct ProjectSearchTests {
    private let moment = Date(timeIntervalSince1970: 1_800_000_000)

    private func note(_ title: String, _ markdown: String) -> NoteValue {
        NoteValue(id: UUID(), title: title, markdown: markdown, createdAt: moment, modifiedAt: moment, projectID: nil)
    }

    private func entry(_ title: String, _ details: String?) -> BoardAgendaEntry {
        BoardAgendaEntry(
            occurrence: BoardEventOccurrence(
                eventID: UUID(), title: title, details: details, startsAt: moment, endsAt: moment,
                isAllDay: false, recurrenceValue: nil, projectID: nil
            ),
            dayIndex: 1,
            dayCount: 1,
            day: moment
        )
    }

    @Test("an empty search is inactive and shows everything in its order")
    func emptyQueryShowsAll() {
        let notes = [note("Eins", "a"), note("Zwei", "b")]

        #expect(ProjectSearch("").isActive == false)
        #expect(ProjectSearch("  \n ").isActive == false)
        #expect(ProjectSearch("").notes(notes).map(\.title) == ["Eins", "Zwei"])
        #expect(ProjectSearch("x").isActive)
    }

    @Test("notes are found by title and text, whatever the case or accents")
    func notesByTitleAndText() {
        let notes = [
            note("Pressetext Entwurf", "Boardify ist das Planungstool für Solo-Gründer."),
            note("Ideen", "Fokus-Timer im Widget"),
            note("Café-Liste", "Treffen"),
        ]

        #expect(ProjectSearch("presse").notes(notes).map(\.title) == ["Pressetext Entwurf"])
        #expect(ProjectSearch("WIDGET").notes(notes).map(\.title) == ["Ideen"])
        #expect(ProjectSearch("grunder").notes(notes).map(\.title) == ["Pressetext Entwurf"])
        #expect(ProjectSearch("cafe").notes(notes).map(\.title) == ["Café-Liste"])
        #expect(ProjectSearch("xyz").notes(notes).isEmpty)
    }

    @Test("several words must all occur, each in any of the fields")
    func everyWordMustOccur() {
        let search = ProjectSearch("launch pressekit")

        #expect(search.matches(["Launch-Checkliste", "Screenshots und Pressekit"]))
        #expect(search.matches(["Pressekit", "Kontakte"]) == false)
        #expect(search.matches(["Pressekit", nil, "#launch"]))
    }

    @Test("the agenda keeps matching events and drops days left empty")
    func agendaKeepsMatchingEvents() {
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        let second = first.addingTimeInterval(86_400)
        let days = [
            BoardAgendaDay(day: first, relative: .today, entries: [entry("Call Steuerberaterin", "Belege Q3"), entry("Design-Review", nil)]),
            BoardAgendaDay(day: second, relative: .tomorrow, entries: [entry("Workshop", "Raum 3")]),
        ]

        let found = ProjectSearch("belege").agendaDays(days)
        #expect(found.map(\.day) == [first])
        #expect(found.first?.entries.map(\.occurrence.title) == ["Call Steuerberaterin"])
        #expect(found.first?.relative == .today)
        #expect(ProjectSearch("").agendaDays(days) == days)
    }

    @Test("the end of a filtered column is the place after its last card shown")
    func endOfFilteredColumn() {
        let ids = (0..<5).map { _ in UUID() }
        let shown = [ids[1], ids[3]]

        // After the last card shown comes the hidden ids[4].
        #expect(ProjectSearch.storedPosition(.end, shown: shown, stored: ids, moving: [ids[1]]) == .before(ids[4]))
        // The last card shown, dropped at the end, keeps its place before the hidden ids[4].
        #expect(ProjectSearch.storedPosition(.end, shown: shown, stored: ids, moving: [ids[3]]) == .before(ids[4]))
        #expect(ProjectSearch.storedPosition(.end, shown: [ids[2]], stored: ids, moving: [ids[2]]) == .before(ids[3]))
        // A moved card is never its own neighbour.
        #expect(ProjectSearch.storedPosition(.end, shown: [ids[3], ids[4]], stored: ids, moving: [ids[3]]) == .end)
        #expect(ProjectSearch.storedPosition(.end, shown: [ids[1]], stored: ids, moving: [ids[1], ids[2]]) == .before(ids[3]))
        // Nothing shown, or the last card shown is the last stored one: the end.
        #expect(ProjectSearch.storedPosition(.end, shown: [], stored: ids, moving: [UUID()]) == .end)
        #expect(ProjectSearch.storedPosition(.end, shown: [ids[4]], stored: ids, moving: [UUID()]) == .end)
        // A drop before a card keeps its anchor.
        #expect(ProjectSearch.storedPosition(.before(ids[3]), shown: shown, stored: ids, moving: [ids[1]]) == .before(ids[3]))
    }

    @Test("notes are also found by the names of their tags")
    func notesByTagName() {
        let tagged = note("Checkliste", "Screenshots")
        let plain = note("Ideen", "Widget")
        let tag = TagValue(id: UUID(), name: "Launch", colorValue: "orange", createdAt: moment, modifiedAt: moment)
        let unused = TagValue(id: UUID(), name: "Presse", colorValue: "blue", createdAt: moment, modifiedAt: moment)
        let listing = NoteTagListing(
            tags: [tag, unused],
            noteTags: [NoteTagValue(id: UUID(), createdAt: moment, modifiedAt: moment, noteID: tagged.id, tagID: tag.id)]
        )

        #expect(ProjectSearch("launch").notes([tagged, plain], tags: listing).map(\.title) == ["Checkliste"])
        #expect(ProjectSearch("launch screenshots").notes([tagged, plain], tags: listing).map(\.title) == ["Checkliste"])
        #expect(ProjectSearch("presse").notes([tagged, plain], tags: listing).isEmpty)
        #expect(ProjectSearch("launch").notes([tagged, plain]).isEmpty)
    }
}
