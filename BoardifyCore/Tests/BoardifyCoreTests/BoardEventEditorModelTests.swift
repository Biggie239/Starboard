import Foundation
import Testing
@testable import BoardifyCore

struct BoardEventEditorModelTests {
    private let calendar = Calendar.current

    @Test("create starts at the next full hour for one hour, timed and not repeating")
    @MainActor
    func createDefaults() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 14, minute: 20)
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: { now })

        editor.beginCreate(projectID: project.project.id)

        #expect(editor.mode == .create(projectID: project.project.id))
        #expect(editor.startsAt == BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 15))
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 16))
        #expect(editor.isAllDay == false)
        #expect(editor.recurrenceChoice == .none)
        #expect(editor.recurrenceChoices == [.none, .daily, .weekly, .monthly, .yearly])
        #expect(editor.hasUnsavedChanges == false)
    }

    @Test("saving a new weekly event persists it and closes the editor")
    @MainActor
    func saveCreatesEvent() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 8)
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: { now })
        editor.beginCreate(projectID: project.project.id)
        editor.title = "Jour fixe"
        editor.recurrenceChoice = .weekly
        #expect(editor.hasUnsavedChanges)

        let saved = try #require(editor.save())

        #expect(saved.title == "Jour fixe")
        #expect(saved.recurrenceValue == "weekly")
        #expect(saved.projectID == project.project.id)
        #expect(editor.mode == nil)
        #expect(try harness.board.fetchEvents(projectID: project.project.id).map(\.id) == [saved.id])
    }

    @Test("a blank title keeps the editor open with a mutation error")
    @MainActor
    func blankTitleSurfacesError() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)
        editor.beginCreate(projectID: project.project.id)
        editor.title = "   "

        #expect(editor.save() == nil)
        #expect(editor.lastMutationError == .invalidEventTitle)
        #expect(editor.mode != nil)
    }

    @Test("editing loads the stored event and only reports changes after an edit")
    @MainActor
    func beginEditLoadsEvent() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let start = BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 9)
        let event = try harness.board.createEvent(
            projectID: project.project.id,
            title: "Review",
            details: "Agenda",
            startsAt: start,
            endsAt: start.addingTimeInterval(3_600),
            isAllDay: false
        )
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)

        editor.beginEdit(event: event)

        #expect(editor.mode == .edit(eventID: event.id))
        #expect(editor.title == "Review")
        #expect(editor.details == "Agenda")
        #expect(editor.startsAt == start)
        #expect(editor.hasUnsavedChanges == false)
        editor.title = "Review neu"
        #expect(editor.hasUnsavedChanges)
    }

    @Test("switching to all-day keeps the covered local days")
    @MainActor
    func allDayOnKeepsDays() throws {
        let harness = try BoardSessionTestHarness()
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)
        editor.beginCreate(projectID: UUID())
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 14, minute: 30))
        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 9, hour: 11))

        editor.setAllDay(true)

        #expect(editor.isAllDay)
        #expect(editor.startsAt == BoardTestCalendar.date(calendar, 2026, 10, 7))
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 9))
    }

    @Test("a timed span ending exactly at midnight becomes a single all-day day")
    @MainActor
    func allDayOnMidnightEndStaysOneDay() throws {
        let harness = try BoardSessionTestHarness()
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)
        editor.beginCreate(projectID: UUID())
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 20))
        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 8))

        editor.setAllDay(true)

        #expect(editor.startsAt == BoardTestCalendar.date(calendar, 2026, 10, 7))
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 7))
    }

    @Test("switching off all-day starts at the next full hour on the first day for one hour")
    @MainActor
    func allDayOffUsesNextFullHourOnFirstDay() throws {
        let harness = try BoardSessionTestHarness()
        let now = BoardTestCalendar.date(calendar, 2026, 10, 1, hour: 10, minute: 5)
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: { now })
        editor.beginCreate(projectID: UUID())
        editor.setAllDay(true)
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 12))
        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 14))

        editor.setAllDay(false)

        #expect(editor.isAllDay == false)
        #expect(editor.startsAt == BoardTestCalendar.date(calendar, 2026, 10, 12, hour: 11))
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 12, hour: 12))
    }

    @Test("switching all-day on and off again restores the time and the duration")
    @MainActor
    func allDayRoundTripRestoresTimedSpan() throws {
        let harness = try BoardSessionTestHarness()
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)
        editor.beginCreate(projectID: UUID())
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 14, minute: 30))
        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 16, minute: 15))

        editor.setAllDay(true)
        editor.setAllDay(false)

        #expect(editor.startsAt == BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 14, minute: 30))
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 16, minute: 15))
    }

    @Test("an untouched all-day round trip returns the exact instants, also in the repeated hour of the clock change")
    @MainActor
    func allDayRoundTripKeepsExactInstantsAcrossClockChange() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        // 25 Oct 2026, the second 02:30 (after the clocks went back), with a fraction of a second.
        let start = Date(timeIntervalSince1970: 1_792_891_800.25)
        #expect(berlin.component(.hour, from: start) == 2)
        #expect(berlin.timeZone.isDaylightSavingTime(for: start) == false)
        let event = try harness.board.createEvent(
            projectID: project.project.id,
            title: "Nachtschicht",
            details: nil,
            startsAt: start,
            endsAt: start.addingTimeInterval(2_700.5),
            isAllDay: false
        )
        let editor = BoardEventEditorModel(session: harness.session, calendar: berlin, now: Date.init)
        editor.beginEdit(event: event)

        editor.setAllDay(true)
        editor.setAllDay(false)

        #expect(editor.startsAt == event.startsAt)
        #expect(editor.endsAt == event.endsAt)
        #expect(editor.hasUnsavedChanges == false)
    }

    @Test("a multi-day timed span ending at midnight survives an untouched all-day round trip")
    @MainActor
    func allDayRoundTripKeepsMidnightEnd() throws {
        let harness = try BoardSessionTestHarness()
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)
        editor.beginCreate(projectID: UUID())
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 20))
        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 9))

        editor.setAllDay(true)
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 8))
        editor.setAllDay(false)

        #expect(editor.startsAt == BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 20))
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 9))
    }

    @Test("days moved while all-day carry the remembered time and duration to the new first day")
    @MainActor
    func allDayOffAppliesRememberedTimeToMovedDay() throws {
        let harness = try BoardSessionTestHarness()
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)
        editor.beginCreate(projectID: UUID())
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 9))
        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 11, minute: 30))
        editor.setAllDay(true)
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 12))

        editor.setAllDay(false)

        #expect(editor.startsAt == BoardTestCalendar.date(calendar, 2026, 10, 12, hour: 9))
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 12, hour: 11, minute: 30))
    }

    @Test("switching all-day off and on again restores the day span")
    @MainActor
    func timedRoundTripRestoresDaySpan() throws {
        let harness = try BoardSessionTestHarness()
        let now = BoardTestCalendar.date(calendar, 2026, 10, 1, hour: 10, minute: 5)
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: { now })
        editor.beginCreate(projectID: UUID())
        editor.setAllDay(true)
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 12))
        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 14))

        editor.setAllDay(false)
        editor.setAllDay(true)

        #expect(editor.startsAt == BoardTestCalendar.date(calendar, 2026, 10, 12))
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 14))
    }

    @Test("a time edited after switching all-day off decides the days when switching back on")
    @MainActor
    func editedTimedSpanIsNotOverwrittenByRememberedDays() throws {
        let harness = try BoardSessionTestHarness()
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)
        editor.beginCreate(projectID: UUID())
        editor.setAllDay(true)
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 12))
        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 14))
        editor.setAllDay(false)
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 20, hour: 8))
        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 20, hour: 9))

        editor.setAllDay(true)

        #expect(editor.startsAt == BoardTestCalendar.date(calendar, 2026, 10, 20))
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 20))
    }

    @Test("a newly opened editor does not reuse the time remembered for the previous event")
    @MainActor
    func rememberedSpanEndsWithTheEditorSession() throws {
        let harness = try BoardSessionTestHarness()
        let now = BoardTestCalendar.date(calendar, 2026, 10, 1, hour: 10, minute: 5)
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: { now })
        let project = try harness.createProject(title: "Alpha")
        let day = BoardTestCalendar.date(calendar, 2026, 10, 12)
        let allDayEvent = try harness.board.createEvent(
            projectID: project.project.id,
            title: "Messe",
            details: nil,
            startsAt: day,
            endsAt: day,
            isAllDay: true
        )
        editor.beginCreate(projectID: project.project.id)
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 18, minute: 45))
        editor.setAllDay(true)

        editor.beginEdit(event: allDayEvent)
        editor.setAllDay(false)

        #expect(editor.startsAt == BoardTestCalendar.date(calendar, 2026, 10, 12, hour: 11))
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 12, hour: 12))
    }

    @Test("moving the start keeps a timed duration")
    @MainActor
    func setStartKeepsTimedDuration() throws {
        let harness = try BoardSessionTestHarness()
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)
        editor.beginCreate(projectID: UUID())
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 9))
        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 11))

        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 8, hour: 13))

        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 8, hour: 15))
    }

    @Test("moving the start keeps an all-day day span")
    @MainActor
    func setStartKeepsAllDaySpan() throws {
        let harness = try BoardSessionTestHarness()
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)
        editor.beginCreate(projectID: UUID())
        editor.setAllDay(true)
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 7))
        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 9))

        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 20, hour: 15))

        #expect(editor.startsAt == BoardTestCalendar.date(calendar, 2026, 10, 20))
        #expect(editor.endsAt == BoardTestCalendar.date(calendar, 2026, 10, 22))
    }

    @Test("an end before the start is pulled up to the start")
    @MainActor
    func setEndNeverPrecedesStart() throws {
        let harness = try BoardSessionTestHarness()
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)
        editor.beginCreate(projectID: UUID())
        editor.setStart(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 9))

        editor.setEnd(BoardTestCalendar.date(calendar, 2026, 10, 6, hour: 9))

        #expect(editor.endsAt == editor.startsAt)
    }

    @Test("an unknown stored recurrence is offered as kept and survives a title edit")
    @MainActor
    func unknownRecurrenceIsKept() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let event = try harness.createEvent(projectID: project.project.id, recurrence: nil)
        try harness.forceRecurrenceValue("FREQ=WEEKLY;INTERVAL=2", eventID: event.id)
        let stored = try #require(try harness.board.fetchEvents(projectID: project.project.id).first)
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)

        editor.beginEdit(event: stored)

        #expect(editor.recurrenceChoice == .unsupported(raw: "FREQ=WEEKLY;INTERVAL=2"))
        #expect(editor.recurrenceChoices.last == .unsupported(raw: "FREQ=WEEKLY;INTERVAL=2"))
        #expect(editor.isEditingSeries == false)
        editor.title = "Neu"
        let saved = try #require(editor.save())
        #expect(saved.recurrenceValue == "FREQ=WEEKLY;INTERVAL=2")
    }

    @Test("clearing a known recurrence removes it; picking another replaces it")
    @MainActor
    func knownRecurrenceChanges() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let weekly = try harness.createEvent(projectID: project.project.id, recurrence: .weekly)
        let monthly = try harness.createEvent(projectID: project.project.id, recurrence: .monthly)
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)

        editor.beginEdit(event: weekly)
        editor.recurrenceChoice = .none
        #expect(editor.hasUnsavedChanges)
        #expect(try #require(editor.save()).recurrenceValue == nil)

        editor.beginEdit(event: monthly)
        editor.recurrenceChoice = .daily
        #expect(try #require(editor.save()).recurrenceValue == "daily")
    }

    @Test("editing a known series reports the series start")
    @MainActor
    func seriesHint() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let series = try harness.createEvent(projectID: project.project.id, recurrence: .weekly)
        let single = try harness.createEvent(projectID: project.project.id, recurrence: nil)
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)

        editor.beginEdit(event: series)
        #expect(editor.isEditingSeries)
        #expect(editor.seriesStart == series.startsAt)

        editor.beginEdit(event: single)
        #expect(editor.isEditingSeries == false)
        #expect(editor.seriesStart == nil)
    }

    @Test("deleting the edited event removes the whole record and closes the editor")
    @MainActor
    func deleteRemovesEvent() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let series = try harness.createEvent(projectID: project.project.id, recurrence: .daily)
        let editor = BoardEventEditorModel(session: harness.session, calendar: calendar, now: Date.init)
        editor.beginEdit(event: series)

        #expect(editor.deleteEditedEvent())

        #expect(editor.mode == nil)
        #expect(try harness.board.fetchEvents(projectID: project.project.id).isEmpty)
    }
}

extension BoardSessionTestHarness {
    func createEvent(projectID: UUID, recurrence: BoardRecurrence?) throws -> CalendarEventValue {
        let start = BoardTestCalendar.date(Calendar.current, 2026, 10, 7, hour: 9)
        return try board.createEvent(
            projectID: projectID,
            title: "Termin",
            details: nil,
            startsAt: start,
            endsAt: start.addingTimeInterval(3_600),
            isAllDay: false,
            recurrence: recurrence ?? .none
        )
    }
}

extension BoardEventEditorModelTests {
    @Test("a new event counts as unsaved once any planning field changes", arguments: BoardEventDraftField.allCases)
    @MainActor
    func createDraftDetectsPlanningChanges(field: BoardEventDraftField) throws {
        let harness = try BoardSessionTestHarness()
        let now = BoardTestCalendar.date(Calendar.current, 2026, 10, 7, hour: 10)
        let editor = BoardEventEditorModel(session: harness.session, calendar: Calendar.current, now: { now })
        editor.beginCreate(projectID: UUID())
        #expect(editor.hasUnsavedChanges == false)

        switch field {
        case .start:
            editor.setStart(BoardTestCalendar.date(Calendar.current, 2026, 10, 9, hour: 9))
        case .end:
            editor.setEnd(BoardTestCalendar.date(Calendar.current, 2026, 10, 7, hour: 18))
        case .allDay:
            editor.setAllDay(true)
        case .recurrence:
            editor.recurrenceChoice = .weekly
        }

        #expect(editor.hasUnsavedChanges)
    }
}

enum BoardEventDraftField: CaseIterable, Sendable {
    case start
    case end
    case allDay
    case recurrence
}

extension BoardEventEditorModelTests {
    @Test("a whitespace-only title is not an unsaved change, matching the trimmed save")
    @MainActor
    func whitespaceTitleIsNotAChange() throws {
        let harness = try BoardSessionTestHarness()
        let editor = BoardEventEditorModel(session: harness.session, calendar: Calendar.current, now: Date.init)
        editor.beginCreate(projectID: UUID())

        editor.title = "   "

        #expect(editor.hasUnsavedChanges == false)
    }
}
