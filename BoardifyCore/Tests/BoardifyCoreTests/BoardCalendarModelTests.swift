import Foundation
import Testing
@testable import BoardifyCore

struct BoardCalendarModelTests {
    private let calendar = Calendar.current

    @Test("sync shows the current month agenda of the bound project")
    @MainActor
    func syncShowsCurrentMonth() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let other = try harness.createProject(title: "Beta")
        let now = BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 12)
        let inMonth = try harness.makeEvent(projectID: project.project.id, title: "Oktober", start: BoardTestCalendar.date(calendar, 2026, 10, 20, hour: 9))
        _ = try harness.makeEvent(projectID: project.project.id, title: "November", start: BoardTestCalendar.date(calendar, 2026, 11, 3, hour: 9))
        _ = try harness.makeEvent(projectID: other.project.id, title: "Fremd", start: BoardTestCalendar.date(calendar, 2026, 10, 21, hour: 9))
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })

        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        #expect(model.displayedMonth == BoardTestCalendar.date(calendar, 2026, 10, 1))
        #expect(model.isShowingCurrentMonth)
        #expect(model.agendaDays.flatMap(\.entries).map(\.occurrence.eventID) == [inMonth.id])
        #expect(model.loadState == .ready)
    }

    @Test("month navigation moves by one month and returns to the current month")
    @MainActor
    func monthNavigation() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 12)
        let november = try harness.makeEvent(projectID: project.project.id, title: "November", start: BoardTestCalendar.date(calendar, 2026, 11, 3, hour: 9))
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        model.showNextMonth()
        #expect(model.displayedMonth == BoardTestCalendar.date(calendar, 2026, 11, 1))
        #expect(model.isShowingCurrentMonth == false)
        #expect(model.agendaDays.flatMap(\.entries).map(\.occurrence.eventID) == [november.id])

        model.showPreviousMonth()
        model.showPreviousMonth()
        #expect(model.displayedMonth == BoardTestCalendar.date(calendar, 2026, 9, 1))

        model.showCurrentMonth()
        #expect(model.displayedMonth == BoardTestCalendar.date(calendar, 2026, 10, 1))
    }

    @Test("switching projects returns to the current month")
    @MainActor
    func projectSwitchResetsMonth() throws {
        let harness = try BoardSessionTestHarness()
        let first = try harness.createProject(title: "Alpha")
        let second = try harness.createProject(title: "Beta")
        let now = BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 12)
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })
        model.sync(projectID: first.project.id, workspaceEpoch: 1)
        model.showNextMonth()

        model.sync(projectID: second.project.id, workspaceEpoch: 1)

        #expect(model.projectID == second.project.id)
        #expect(model.displayedMonth == BoardTestCalendar.date(calendar, 2026, 10, 1))
    }

    @Test("creating through the editor saves into the bound project and reloads")
    @MainActor
    func createThroughEditor() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 12)
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        model.beginCreate()
        model.editor.title = "Planung"
        #expect(model.saveEditor())

        #expect(model.editor.isEditing == false)
        #expect(model.events.map(\.title) == ["Planung"])
        #expect(model.agendaDays.flatMap(\.entries).map(\.occurrence.title) == ["Planung"])
    }

    @Test("editing opens the stored series by id")
    @MainActor
    func beginEditLoadsSeries() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 12)
        let series = try harness.makeEvent(
            projectID: project.project.id,
            title: "Jour fixe",
            start: BoardTestCalendar.date(calendar, 2026, 2, 3, hour: 9),
            recurrence: .weekly
        )
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        model.beginEdit(eventID: series.id)

        #expect(model.editor.mode == .edit(eventID: series.id))
        #expect(model.editor.seriesStart == series.startsAt)
    }

    @Test("a project switch with a dirty editor waits for a discard decision")
    @MainActor
    func dirtyEditorDefersProjectSwitch() throws {
        let harness = try BoardSessionTestHarness()
        let first = try harness.createProject(title: "Alpha")
        let second = try harness.createProject(title: "Beta")
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: Date.init)
        model.sync(projectID: first.project.id, workspaceEpoch: 1)
        model.beginCreate()
        model.editor.title = "Entwurf"

        model.sync(projectID: second.project.id, workspaceEpoch: 1)
        #expect(model.pendingDiscard == .pendingProjectChange)
        #expect(model.projectID == first.project.id)
        #expect(model.editor.isEditing)

        model.confirmDiscard()
        #expect(model.pendingDiscard == nil)
        #expect(model.projectID == second.project.id)
        #expect(model.editor.isEditing == false)
    }

    @Test("continuing to edit after a project switch keeps the draft and drops the switch")
    @MainActor
    func cancelDiscardKeepsDraft() throws {
        let harness = try BoardSessionTestHarness()
        let first = try harness.createProject(title: "Alpha")
        let second = try harness.createProject(title: "Beta")
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: Date.init)
        model.sync(projectID: first.project.id, workspaceEpoch: 1)
        model.beginCreate()
        model.editor.title = "Entwurf"
        model.sync(projectID: second.project.id, workspaceEpoch: 1)

        #expect(model.cancelDiscard())

        #expect(model.pendingDiscard == nil)
        #expect(model.projectID == first.project.id)
        #expect(model.editor.title == "Entwurf")
    }

    @Test("a store switch with a dirty editor cannot continue editing")
    @MainActor
    func storeSwitchCannotContinue() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: Date.init)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.beginCreate()
        model.editor.title = "Entwurf"

        model.sync(projectID: nil, workspaceEpoch: 2)

        #expect(model.pendingDiscard == .pendingStoreChange)
        #expect(model.canContinueEditingAfterDiscardPrompt == false)
        #expect(model.cancelDiscard() == false)
        model.confirmDiscard()
        #expect(model.projectID == nil)
        #expect(model.events.isEmpty)
    }

    @Test("cancel without changes closes; a dirty cancel asks first")
    @MainActor
    func cancelRespectsDirtyState() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: Date.init)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        model.beginCreate()
        #expect(model.requestCancelEditor() == false)
        #expect(model.editor.isEditing == false)

        model.beginCreate()
        model.editor.title = "Entwurf"
        #expect(model.requestCancelEditor())
        #expect(model.pendingDiscard == .editorCancel)
        #expect(model.editor.isEditing)
    }

    @Test("deleting from the list removes the series and reloads")
    @MainActor
    func deleteFromList() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 12)
        let event = try harness.makeEvent(projectID: project.project.id, title: "Weg", start: BoardTestCalendar.date(calendar, 2026, 10, 9, hour: 9))
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        model.deleteEvent(id: event.id)

        #expect(model.events.isEmpty)
        #expect(model.agendaDays.isEmpty)
        #expect(model.lastMutationError == nil)
    }

    @Test("a failing reload reports a failed state and clears the agenda")
    @MainActor
    func reloadFailure() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let gate = CalendarFailGate()
        let model = BoardCalendarModel(
            session: harness.session,
            calendar: calendar,
            now: Date.init,
            fetchEvents: { projectID in
                if gate.shouldFail { throw CalendarReloadFailure() }
                return try harness.board.fetchEvents(projectID: projectID)
            }
        )
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        gate.shouldFail = true

        model.reload()

        #expect(model.loadState == .failed)
        #expect(model.agendaDays.isEmpty)
    }
}

private struct CalendarReloadFailure: Error {}

@MainActor
private final class CalendarFailGate {
    var shouldFail = false
}

extension BoardSessionTestHarness {
    func makeEvent(
        projectID: UUID,
        title: String,
        start: Date,
        recurrence: BoardRecurrence = .none
    ) throws -> CalendarEventValue {
        try board.createEvent(
            projectID: projectID,
            title: title,
            details: nil,
            startsAt: start,
            endsAt: start.addingTimeInterval(3_600),
            isAllDay: false,
            recurrence: recurrence
        )
    }
}

extension BoardCalendarModelTests {
    @Test("cancelling a new event whose time was changed asks before discarding")
    @MainActor
    func cancelNewEventWithChangedTimeAsks() throws {
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let model = BoardCalendarModel(session: harness.session, calendar: Calendar.current, now: Date.init)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.beginCreate()
        model.editor.setAllDay(true)

        #expect(model.requestCancelEditor())
        #expect(model.pendingDiscard == .editorCancel)
    }
}
