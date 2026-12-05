import Foundation
import Testing
@testable import BoardifyCore

struct BoardTodayModelTests {
    private let calendar = Calendar.current

    @Test("reload fills overdue, events today and due today for the reference day")
    @MainActor
    func reloadBuildsSections() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let open = try #require(graph.columns.first { $0.title == "Offen" })
        let clock = TodayClock(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 10))
        let overdue = try harness.board.createTask(projectID: graph.project.id, columnID: open.id, title: "Alt", details: nil, priority: .none, dueOn: BoardTestCalendar.date(calendar, 2026, 10, 5))
        let due = try harness.board.createTask(projectID: graph.project.id, columnID: open.id, title: "Heute", details: nil, priority: .none, dueOn: BoardTestCalendar.date(calendar, 2026, 10, 7))
        let event = try harness.makeEvent(projectID: graph.project.id, title: "Call", start: BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 14))
        let model = BoardTodayModel(session: harness.session, calendar: calendar, now: clock.read)

        model.sync(workspaceEpoch: 1)

        #expect(model.sections.overdue.map(\.id) == [overdue.id])
        #expect(model.sections.dueToday.map(\.id) == [due.id])
        #expect(model.sections.eventsToday.map(\.occurrence.eventID) == [event.id])
        #expect(model.sections.overdue.first?.projectTitle == "Alpha")
        #expect(model.loadState == .ready)
        #expect(model.isEmpty == false)
    }

    @Test("completing a task removes it and offers an undo that restores it")
    @MainActor
    func completeAndUndo() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let inProgress = try #require(graph.columns.first { $0.title == "In Arbeit" })
        let clock = TodayClock(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 10))
        let task = try harness.board.createTask(projectID: graph.project.id, columnID: inProgress.id, title: "Heute", details: nil, priority: .none, dueOn: BoardTestCalendar.date(calendar, 2026, 10, 7))
        let model = BoardTodayModel(session: harness.session, calendar: calendar, now: clock.read)
        model.sync(workspaceEpoch: 1)

        var reported = 0
        model.onTaskCompleted = { reported += 1 }
        let revisionBefore = model.mutationRevision
        model.completeTask(id: task.id)

        #expect(reported == 1)
        #expect(model.mutationRevision == revisionBefore + 1)
        #expect(model.sections.dueToday.isEmpty)
        #expect(model.pendingUndo?.taskID == task.id)
        #expect(model.pendingUndo?.title == "Heute")

        model.undoLastCompletion()

        #expect(model.mutationRevision == revisionBefore + 2)
        #expect(model.pendingUndo == nil)
        #expect(model.sections.dueToday.map(\.id) == [task.id])
        let restored = try #require(try harness.board.fetchBoard(projectID: graph.project.id)?.tasks.first { $0.id == task.id })
        #expect(restored.columnID == inProgress.id)
        #expect(restored.completedAt == nil)
    }

    @Test("a second completion replaces the undo target; dismissing clears it")
    @MainActor
    func undoTargetsLatestCompletion() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let open = try #require(graph.columns.first { $0.title == "Offen" })
        let clock = TodayClock(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 10))
        let first = try harness.board.createTask(projectID: graph.project.id, columnID: open.id, title: "Eins", details: nil, priority: .none, dueOn: BoardTestCalendar.date(calendar, 2026, 10, 7))
        let second = try harness.board.createTask(projectID: graph.project.id, columnID: open.id, title: "Zwei", details: nil, priority: .none, dueOn: BoardTestCalendar.date(calendar, 2026, 10, 7))
        let model = BoardTodayModel(session: harness.session, calendar: calendar, now: clock.read)
        model.sync(workspaceEpoch: 1)

        model.completeTask(id: first.id)
        model.completeTask(id: second.id)
        #expect(model.pendingUndo?.taskID == second.id)

        model.dismissUndo()
        #expect(model.pendingUndo == nil)
        #expect(model.sections.dueToday.isEmpty)
    }

    @Test("a new local day moves yesterday's due task into overdue")
    @MainActor
    func dayChangeReloads() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let open = try #require(graph.columns.first { $0.title == "Offen" })
        let clock = TodayClock(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 23, minute: 50))
        let task = try harness.board.createTask(projectID: graph.project.id, columnID: open.id, title: "Heute", details: nil, priority: .none, dueOn: BoardTestCalendar.date(calendar, 2026, 10, 7))
        let model = BoardTodayModel(session: harness.session, calendar: calendar, now: clock.read)
        model.sync(workspaceEpoch: 1)
        #expect(model.reloadIfDayChanged() == false)

        clock.value = BoardTestCalendar.date(calendar, 2026, 10, 8, hour: 0, minute: 5)

        #expect(model.reloadIfDayChanged())
        #expect(model.sections.dueToday.isEmpty)
        #expect(model.sections.overdue.map(\.id) == [task.id])
        #expect(model.referenceDay == BoardTestCalendar.date(calendar, 2026, 10, 8))
    }

    @Test("events open in the shared editor and saving reloads Today")
    @MainActor
    func editEventFromToday() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let clock = TodayClock(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 8))
        let event = try harness.makeEvent(projectID: graph.project.id, title: "Call", start: BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 14))
        let model = BoardTodayModel(session: harness.session, calendar: calendar, now: clock.read)
        model.sync(workspaceEpoch: 1)

        model.beginEdit(eventID: event.id)
        #expect(model.editor.mode == .edit(eventID: event.id))
        model.editor.title = "Call verschoben"
        let revisionBefore = model.mutationRevision
        #expect(model.saveEditor())

        #expect(model.mutationRevision == revisionBefore + 1)
        #expect(model.sections.eventsToday.map(\.occurrence.title) == ["Call verschoben"])
        #expect(model.editor.isEditing == false)
    }

    @Test("a store switch with a dirty editor asks before discarding")
    @MainActor
    func storeSwitchWithDirtyEditor() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let clock = TodayClock(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 8))
        let event = try harness.makeEvent(projectID: graph.project.id, title: "Call", start: BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 14))
        let model = BoardTodayModel(session: harness.session, calendar: calendar, now: clock.read)
        model.sync(workspaceEpoch: 1)
        model.beginEdit(eventID: event.id)
        model.editor.title = "Entwurf"

        model.sync(workspaceEpoch: 2)

        #expect(model.pendingDiscard == .pendingStoreChange)
        #expect(model.editor.isEditing)
        model.confirmDiscard()
        #expect(model.pendingDiscard == nil)
        #expect(model.editor.isEditing == false)
    }

    @Test("an empty workspace reports an empty Today")
    @MainActor
    func emptyWorkspace() throws {
        let harness = try BoardSessionTestHarness()
        let model = BoardTodayModel(session: harness.session, calendar: calendar, now: Date.init)

        model.sync(workspaceEpoch: 1)

        #expect(model.isEmpty)
        #expect(model.loadState == .ready)
    }
}

/// Mutable test clock; tests run on one actor, so no isolation is needed.
final class TodayClock {
    var value: Date

    init(_ value: Date) {
        self.value = value
    }

    func read() -> Date { value }
}

extension BoardTodayModelTests {
    @Test("undo after the task was reopened elsewhere reports a conflict and keeps the newer state")
    @MainActor
    func undoConflictKeepsNewerState() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let open = try #require(graph.columns.first { $0.title == "Offen" })
        let clock = TodayClock(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 10))
        let task = try harness.board.createTask(projectID: graph.project.id, columnID: open.id, title: "Heute", details: nil, priority: .none, dueOn: BoardTestCalendar.date(calendar, 2026, 10, 7))
        let model = BoardTodayModel(session: harness.session, calendar: calendar, now: clock.read)
        model.sync(workspaceEpoch: 1)
        model.completeTask(id: task.id)
        _ = try harness.board.setTaskCompleted(id: task.id, isCompleted: false)
        let reopened = try harness.task(task.id, in: graph)

        model.undoLastCompletion()

        #expect(model.pendingUndo == nil)
        #expect(model.lastMutationError == .completionUndoConflict(task.id))
        #expect(try harness.task(task.id, in: graph) == reopened)
        #expect(model.sections.dueToday.map(\.id) == [task.id])
    }
}

extension BoardTodayModelTests {
    @Test("completing a task already completed elsewhere offers no undo and keeps that completion")
    @MainActor
    func staleCompletionOffersNoUndo() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let open = try #require(graph.columns.first { $0.title == "Offen" })
        let clock = TodayClock(BoardTestCalendar.date(calendar, 2026, 10, 7, hour: 10))
        let task = try harness.board.createTask(projectID: graph.project.id, columnID: open.id, title: "Heute", details: nil, priority: .none, dueOn: BoardTestCalendar.date(calendar, 2026, 10, 7))
        let model = BoardTodayModel(session: harness.session, calendar: calendar, now: clock.read)
        model.sync(workspaceEpoch: 1)
        var reported = 0
        model.onTaskCompleted = { reported += 1 }
        _ = try harness.board.setTaskCompleted(id: task.id, isCompleted: true)
        let completedElsewhere = try harness.task(task.id, in: graph)

        model.completeTask(id: task.id)

        #expect(reported == 0)

        #expect(model.pendingUndo == nil)
        #expect(model.lastMutationError == .taskAlreadyCompleted(task.id))
        #expect(model.sections.dueToday.isEmpty)
        #expect(try harness.task(task.id, in: graph) == completedElsewhere)
    }
}
