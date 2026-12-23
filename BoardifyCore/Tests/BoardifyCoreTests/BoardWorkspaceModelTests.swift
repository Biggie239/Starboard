import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct BoardTaskMovePlannerTests {
    @Test("a drop before another card plans a move with that predecessor")
    func dropBeforeAnotherCard() {
        let tasks = [
            makeTask(id: first, columnID: inbox, sortOrder: 1),
            makeTask(id: second, columnID: inbox, sortOrder: 2),
        ]

        let planned = BoardTaskMovePlanner.plannedMove(
            sources: [second],
            destinationColumnID: inbox,
            position: .before(first),
            tasks: tasks
        )

        #expect(planned == PlannedBoardTaskMove(taskID: second, toColumnID: inbox, beforeTaskID: first))
    }

    @Test("a drop at the end of a column clears the predecessor")
    func dropAtEnd() {
        let tasks = [makeTask(id: first, columnID: inbox, sortOrder: 1)]

        let planned = BoardTaskMovePlanner.plannedMove(
            sources: [first],
            destinationColumnID: done,
            position: .end,
            tasks: tasks
        )

        #expect(planned == PlannedBoardTaskMove(taskID: first, toColumnID: done, beforeTaskID: nil))
    }

    @Test("unknown sources and empty drags produce no move")
    func unknownSourcesAreIgnored() {
        #expect(
            BoardTaskMovePlanner.plannedMove(
                sources: [],
                destinationColumnID: inbox,
                position: .end,
                tasks: [makeTask(id: first, columnID: inbox, sortOrder: 1)]
            ) == nil
        )
        #expect(
            BoardTaskMovePlanner.plannedMove(
                sources: [UUID()],
                destinationColumnID: inbox,
                position: .end,
                tasks: [makeTask(id: first, columnID: inbox, sortOrder: 1)]
            ) == nil
        )
    }
}

struct BoardColumnMovePlannerTests {
    @Test("a drop before another column plans that predecessor")
    func dropBeforeAnotherColumn() {
        let columns = [
            makeColumn(id: first, sortOrder: 1),
            makeColumn(id: second, sortOrder: 2),
        ]

        let planned = BoardColumnMovePlanner.plannedMove(
            sources: [second],
            position: .before(first),
            columns: columns
        )

        #expect(planned == PlannedBoardColumnMove(columnID: second, beforeColumnID: first))
    }

    @Test("a drop at the end clears the predecessor")
    func dropAtEnd() {
        let columns = [makeColumn(id: first, sortOrder: 1)]

        let planned = BoardColumnMovePlanner.plannedMove(
            sources: [first],
            position: .end,
            columns: columns
        )

        #expect(planned == PlannedBoardColumnMove(columnID: first, beforeColumnID: nil))
    }

    @Test("shifting left places a column before its predecessor")
    func shiftLeft() {
        let columns = [
            makeColumn(id: first, sortOrder: 1),
            makeColumn(id: second, sortOrder: 2),
        ]

        #expect(
            BoardColumnMovePlanner.plannedShift(
                columnID: second,
                direction: .left,
                columns: columns
            ) == PlannedBoardColumnMove(columnID: second, beforeColumnID: first)
        )
        #expect(
            BoardColumnMovePlanner.plannedShift(
                columnID: first,
                direction: .left,
                columns: columns
            ) == nil
        )
    }

    @Test("shifting right places a column after its neighbor")
    func shiftRight() {
        let third = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let columns = [
            makeColumn(id: first, sortOrder: 1),
            makeColumn(id: second, sortOrder: 2),
            makeColumn(id: third, sortOrder: 3),
        ]

        #expect(
            BoardColumnMovePlanner.plannedShift(
                columnID: first,
                direction: .right,
                columns: columns
            ) == PlannedBoardColumnMove(columnID: first, beforeColumnID: third)
        )
        #expect(
            BoardColumnMovePlanner.plannedShift(
                columnID: second,
                direction: .right,
                columns: columns
            ) == PlannedBoardColumnMove(columnID: second, beforeColumnID: nil)
        )
        #expect(
            BoardColumnMovePlanner.plannedShift(
                columnID: third,
                direction: .right,
                columns: columns
            ) == nil
        )
    }
}

struct BoardWorkspaceModelTests {
    @Test("a new workspace model starts at Today and still restores the stored project")
    @MainActor
    func restoreStoredProject() throws {
        let harness = try BoardWorkspaceHarness()
        let first = try harness.createProject(title: "Alpha")
        let second = try harness.createProject(title: "Beta")
        harness.selection.save(second.project.id, kind: .local)

        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()

        #expect(model.selectedProjectID == second.project.id)
        #expect(model.board?.project.id == second.project.id)
        #expect(model.projects.map(\.id) == [first.project.id, second.project.id])
        #expect(model.rootDestination == .today)
    }

    @Test("the sidebar counts each project's open tasks and leaves finished ones out")
    @MainActor
    func sidebarCountsOpenTasks() throws {
        let harness = try BoardWorkspaceHarness()
        let alpha = try harness.createProject(title: "Alpha")
        let beta = try harness.createProject(title: "Beta")
        let board = harness.session.repositories.board
        for title in ["Eins", "Zwei", "Drei"] {
            _ = try board.createTask(projectID: alpha.project.id, columnID: alpha.columns[0].id, title: title, details: nil, priority: .none, dueOn: nil)
        }
        let done = try board.createTask(projectID: alpha.project.id, columnID: alpha.columns[0].id, title: "Fertig", details: nil, priority: .none, dueOn: nil)
        _ = try board.setTaskCompleted(id: done.id, isCompleted: true)
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)

        model.reload()

        #expect(model.openTaskCount(forProject: alpha.project.id) == 3)
        #expect(model.openTaskCount(forProject: beta.project.id) == 0)

        model.selectRootDestination(.project(beta.project.id))
        model.createTask(title: "Neu", columnID: beta.columns[0].id, priority: .none, dueOn: nil)

        #expect(model.openTaskCount(forProject: beta.project.id) == 1)
    }

    @Test("the workspace follows the iPhone's tabs and stays as it is behind the profile")
    @MainActor
    func workspaceFollowsCompactNavigation() throws {
        let harness = try BoardWorkspaceHarness()
        let alpha = try harness.createProject(title: "Alpha")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()

        model.select(CompactNavigationState(tab: .projects, projectPath: [.project(alpha.project.id)]).workspaceSelection)
        #expect(model.rootDestination == .project(alpha.project.id))

        model.select(CompactNavigationState(tab: .profile).workspaceSelection)
        #expect(model.rootDestination == .project(alpha.project.id))

        model.select(CompactNavigationState(tab: .today).workspaceSelection)
        #expect(model.rootDestination == .today)
    }

    @Test("a failed open-task count keeps the project list usable")
    @MainActor
    func failedCountKeepsProjectList() throws {
        struct CountFailure: Error {}
        let harness = try BoardWorkspaceHarness()
        let alpha = try harness.createProject(title: "Alpha")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection) { _, _ in
            throw CountFailure()
        }

        model.reload()

        #expect(model.loadState == .ready)
        #expect(model.projects.map(\.id) == [alpha.project.id])
        #expect(model.openTaskCount(forProject: alpha.project.id) == 0)
    }

    @Test("the board knows how many attachments each of its tasks has")
    @MainActor
    func attachmentCountsFollowTheBoard() throws {
        let harness = try BoardWorkspaceHarness()
        let alpha = try harness.createProject(title: "Alpha")
        let board = harness.session.repositories.board
        let withFile = try board.createTask(projectID: alpha.project.id, columnID: alpha.columns[0].id, title: "Mit Anhang", details: nil, priority: .none, dueOn: nil)
        let later = try board.createTask(projectID: alpha.project.id, columnID: alpha.columns[0].id, title: "Später", details: nil, priority: .none, dueOn: nil)
        try board.addAttachment(to: .task(withFile.id), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)

        model.reload()
        #expect(model.attachmentCount(forTask: withFile.id) == 1)
        #expect(model.attachmentCount(forTask: later.id) == 0)

        try board.addAttachment(to: .task(later.id), fileName: "b.txt", mediaType: "text/plain", data: Data("b".utf8))
        model.refreshAttachmentCounts()
        #expect(model.attachmentCount(forTask: later.id) == 1)
    }

    @Test("a failed attachment count keeps the board usable without numbers")
    @MainActor
    func failedAttachmentCountKeepsBoard() throws {
        struct CountFailure: Error {}
        let harness = try BoardWorkspaceHarness()
        let alpha = try harness.createProject(title: "Alpha")
        let task = try harness.session.repositories.board.createTask(projectID: alpha.project.id, columnID: alpha.columns[0].id, title: "Eins", details: nil, priority: .none, dueOn: nil)
        try harness.session.repositories.board.addAttachment(to: .task(task.id), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))
        let model = BoardWorkspaceModel(
            session: harness.session,
            selectionStore: harness.selection,
            attachmentCounter: { _, _ in throw CountFailure() }
        )

        model.reload()

        #expect(model.loadState == .ready)
        #expect(model.columns.flatMap(\.tasks).map(\.id) == [task.id])
        #expect(model.attachmentCount(forTask: task.id) == 0)
    }

    @Test("reload keeps the project list open instead of opening the stored project")
    @MainActor
    func reloadKeepsProjectListOpen() throws {
        let harness = try BoardWorkspaceHarness()
        let project = try harness.createProject(title: "Alpha")
        harness.selection.save(project.project.id, kind: .local)
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()

        model.selectRootDestination(nil)
        model.reload()

        #expect(model.rootDestination == nil)
        #expect(model.selectedProjectID == project.project.id)
    }

    @Test("switching the workspace opens Today and ignores a project of the previous one")
    @MainActor
    func workspaceSwitchOpensToday() throws {
        let harness = try BoardWorkspaceHarness(initialKind: .cloud)
        let cloudProject = try harness.createProject(title: "Cloud")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.selectRootDestination(.project(cloudProject.project.id))
        #expect(model.rootDestination == .project(cloudProject.project.id))

        _ = try harness.session.activateLocalWorkspace()
        model.reload()

        #expect(model.workspaceEpoch == 1)
        #expect(model.rootDestination == .today)
        model.selectRootDestination(.project(cloudProject.project.id))
        #expect(model.rootDestination == .today)
    }

    @Test("reload keeps the open task detail current and closes it when the task is gone")
    @MainActor
    func reloadRefreshesOpenTask() throws {
        let harness = try BoardWorkspaceHarness()
        let board = try harness.createProject(title: "Alpha")
        let task = try harness.session.repositories.board.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Alt",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.showTask(model.board?.tasks.first?.id)

        _ = try harness.session.repositories.board.renameTask(id: task.id, title: "Von einem anderen Gerät")
        model.reload()
        #expect(model.taskBeingEdited?.title == "Von einem anderen Gerät")

        try harness.session.repositories.board.deleteTask(id: task.id)
        model.reload()
        #expect(model.taskBeingEdited == nil)
    }

    @Test("today remains selected across reload and is not persisted")
    @MainActor
    func todaySurvivesReloadWithoutPersistence() throws {
        let harness = try BoardWorkspaceHarness()
        let project = try harness.createProject(title: "Alpha")
        harness.selection.save(project.project.id, kind: .local)

        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.selectRootDestination(.today)
        #expect(model.rootDestination == .today)
        #expect(model.selectedProjectID == project.project.id)

        model.reload()
        #expect(model.rootDestination == .today)
        #expect(harness.selection.load(kind: .local) == project.project.id)
    }

    @Test("project surface resets to board when switching projects")
    @MainActor
    func projectSurfaceResetsOnProjectChange() throws {
        let harness = try BoardWorkspaceHarness()
        let first = try harness.createProject(title: "Alpha")
        let second = try harness.createProject(title: "Beta")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.selectRootDestination(.project(first.project.id))
        model.selectProjectSurface(.notes)
        #expect(model.projectSurface == .notes)

        model.selectRootDestination(.project(second.project.id))
        #expect(model.projectSurface == .board)
        #expect(model.rootDestination == .project(second.project.id))
    }

    @Test("returning from today to the same project updates the root destination")
    @MainActor
    func returningFromTodayToSameProjectUpdatesDestination() throws {
        let harness = try BoardWorkspaceHarness()
        let project = try harness.createProject(title: "Alpha")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.selectRootDestination(.project(project.project.id))
        model.selectRootDestination(.today)
        #expect(model.rootDestination == .today)

        model.selectRootDestination(.project(project.project.id))
        #expect(model.rootDestination == .project(project.project.id))
        #expect(model.selectedProjectID == project.project.id)
    }

    @Test("surface shortcuts from today open the current project")
    @MainActor
    func surfaceShortcutFromTodayOpensCurrentProject() throws {
        let harness = try BoardWorkspaceHarness()
        let project = try harness.createProject(title: "Alpha")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.selectRootDestination(.today)

        model.selectProjectSurface(.notes)
        #expect(model.rootDestination == .project(project.project.id))
        #expect(model.projectSurface == .notes)

        model.selectRootDestination(.today)
        model.selectProjectSurface(.calendar)
        #expect(model.rootDestination == .project(project.project.id))
        #expect(model.projectSurface == .calendar)
    }

    @Test("creating a project from today selects the new project destination")
    @MainActor
    func createProjectFromTodaySelectsNewProject() throws {
        let harness = try BoardWorkspaceHarness()
        let existing = try harness.createProject(title: "Alpha")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.selectRootDestination(.today)
        #expect(model.rootDestination == .today)

        model.createProject(title: "Beta", columnTitles: germanDefaultColumns)
        let createdID = try #require(model.projects.first(where: { $0.title == "Beta" })?.id)

        #expect(model.rootDestination == .project(createdID))
        #expect(model.selectedProjectID == createdID)
        #expect(createdID != existing.project.id)
    }

    @Test("clearing root destination keeps the persisted project selection")
    @MainActor
    func clearingRootDestinationKeepsPersistedSelection() throws {
        let harness = try BoardWorkspaceHarness()
        let project = try harness.createProject(title: "Alpha")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.selectRootDestination(.today)
        #expect(model.rootDestination == .today)

        model.selectRootDestination(nil)
        #expect(model.rootDestination == nil)
        #expect(model.selectedProjectID == project.project.id)
        #expect(harness.selection.load(kind: .local) == project.project.id)
    }

    @Test("a missing stored selection falls back to the first project")
    @MainActor
    func missingSelectionFallsBack() throws {
        let harness = try BoardWorkspaceHarness()
        let first = try harness.createProject(title: "Alpha")
        _ = try harness.createProject(title: "Beta")
        harness.selection.save(UUID(), kind: .local)

        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()

        #expect(model.selectedProjectID == first.project.id)
        #expect(harness.selection.load(kind: .local) == first.project.id)
    }

    @Test("creating a project selects it and persists the id")
    @MainActor
    func createProjectSelectsIt() throws {
        let harness = try BoardWorkspaceHarness()
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()

        model.createProject(title: "Neues Board", columnTitles: germanDefaultColumns)

        #expect(model.projects.count == 1)
        #expect(model.selectedProjectID == model.projects[0].id)
        #expect(harness.selection.load(kind: .local) == model.projects[0].id)
        #expect(model.columns.count == 3)
        #expect(model.columns.last?.column.role == .completion)
        #expect(model.canMutate)
    }

    @Test("deleting the selected project selects the remaining one")
    @MainActor
    func deleteSelectedProjectRepairsSelection() throws {
        let harness = try BoardWorkspaceHarness()
        let first = try harness.createProject(title: "Alpha")
        let second = try harness.createProject(title: "Beta")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.selectProject(second.project.id)

        model.deleteProject(id: second.project.id)

        #expect(model.projects.map(\.id) == [first.project.id])
        #expect(model.selectedProjectID == first.project.id)
    }

    @Test("renaming a project keeps the selection and shows the new title")
    @MainActor
    func renameProjectKeepsSelection() throws {
        let harness = try BoardWorkspaceHarness()
        let first = try harness.createProject(title: "Alpha")
        let second = try harness.createProject(title: "Beta")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.selectProject(second.project.id)

        model.renameProject(id: first.project.id, title: "  Relaunch ")

        #expect(model.projects.map(\.title) == ["Relaunch", "Beta"])
        #expect(model.selectedProjectID == second.project.id)
        #expect(model.lastMutationError == nil)

        model.renameProject(id: first.project.id, title: "  ")

        #expect(model.projects.map(\.title) == ["Relaunch", "Beta"])
        #expect(model.lastMutationError == .invalidProjectTitle)
    }

    @Test("a rename or deletion asked for in another workspace changes neither workspace")
    @MainActor
    func projectEditRequestStaysInItsWorkspace() throws {
        let harness = try BoardWorkspaceHarness(initialKind: .cloud)
        let cloudProject = try harness.createProject(title: "Apple")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        let request = model.editRequest(for: cloudProject.project)
        #expect(model.isCurrent(request))

        _ = try harness.session.activateLocalWorkspace()
        // Same id in the local workspace, as after the first copy.
        let context = harness.session.repositories.container.mainContext
        context.insert(Project(id: cloudProject.project.id, title: "Lokal", sortOrder: 0))
        try context.save()
        model.reload()

        #expect(model.isCurrent(request) == false)
        model.renameProject(request, title: "Falsch")
        #expect(model.lastMutationError == .projectNotFound(cloudProject.project.id))
        model.deleteProject(request)

        #expect(model.projects.map(\.title) == ["Lokal"])
    }

    @Test("a transfer lock disables mutations and shows the banner")
    @MainActor
    func transferLockDisablesMutations() throws {
        let harness = try BoardWorkspaceHarness()
        _ = try harness.createProject(title: "Alpha")
        harness.session.boardMutationAvailability.current = .transferInProgress
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()

        #expect(model.canMutate == false)
        #expect(model.banner == .transferInProgress)

        model.createProject(title: "Blocked", columnTitles: germanDefaultColumns)
        #expect(model.projects.count == 1)
        #expect(model.lastMutationError == nil)
    }

    @Test("checking a task without a completion column surfaces the default-columns hint")
    @MainActor
    func completionHintWithoutRole() throws {
        let harness = try BoardWorkspaceHarness()
        let board = try harness.createProject(title: "Alpha")
        let task = try harness.session.repositories.board.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        try stripCompletionRole(projectID: board.project.id, in: harness.session.repositories.board.container)
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()

        model.setTaskCompleted(id: task.id, isCompleted: true)

        #expect(model.needsDefaultColumnsHint)
        #expect(model.banner == .needsDefaultColumns)
        #expect(model.board?.tasks.first?.completedAt != nil)
    }

    @Test("moving a focused task to another column relocates it")
    @MainActor
    func moveFocusedTaskToAnotherColumn() throws {
        let harness = try BoardWorkspaceHarness()
        let board = try harness.createProject(title: "Alpha")
        let task = try harness.session.repositories.board.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        let destinationID = model.columns[1].id

        model.moveTaskToColumn(id: task.id, columnID: destinationID)

        #expect(model.board?.tasks.first?.id == task.id)
        #expect(model.board?.tasks.first?.columnID == destinationID)
        #expect(model.columns[1].tasks.map(\.id) == [task.id])
        #expect(model.columns[0].tasks.isEmpty)
    }

    @Test("checking off and moving into the completion column report a completed task once")
    @MainActor
    func completionsAreReported() throws {
        let harness = try BoardWorkspaceHarness()
        let board = try harness.createProject(title: "Alpha")
        let checked = try harness.session.repositories.board.createTask(
            projectID: board.project.id, columnID: board.columns[0].id,
            title: "Abhaken", details: nil, priority: .none, dueOn: nil
        )
        let moved = try harness.session.repositories.board.createTask(
            projectID: board.project.id, columnID: board.columns[0].id,
            title: "Ziehen", details: nil, priority: .none, dueOn: nil
        )
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        var reported = 0
        model.onTaskCompleted = { reported += 1 }
        model.reload()
        let completionID = try #require(model.columns.first { $0.column.role == .completion }?.id)

        model.setTaskCompleted(id: checked.id, isCompleted: true)
        #expect(reported == 1)
        model.setTaskCompleted(id: checked.id, isCompleted: true)
        model.setTaskCompleted(id: checked.id, isCompleted: false)
        #expect(reported == 1)

        model.moveTaskToColumn(id: moved.id, columnID: model.columns[1].id)
        #expect(reported == 1)
        model.moveTaskToColumn(id: moved.id, columnID: completionID)
        #expect(reported == 2)
        model.moveTaskToColumn(id: moved.id, columnID: completionID)
        #expect(reported == 2)
    }

    @Test("a transfer lock ignores a column move")
    @MainActor
    func transferLockIgnoresColumnMove() throws {
        let harness = try BoardWorkspaceHarness()
        let board = try harness.createProject(title: "Alpha")
        let task = try harness.session.repositories.board.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        harness.session.boardMutationAvailability.current = .transferInProgress
        model.reload()

        model.moveTaskToColumn(id: task.id, columnID: model.columns[1].id)

        #expect(model.board?.tasks.first?.columnID == board.columns[0].id)
        #expect(model.lastMutationError == nil)
    }

    @Test("local and cloud selections stay independent")
    @MainActor
    func selectionsArePerWorkspaceKind() throws {
        let store = MemoryBoardProjectSelectionStore()
        let localID = UUID()
        let cloudID = UUID()
        store.save(localID, kind: .local)
        store.save(cloudID, kind: .cloud)

        #expect(store.load(kind: .local) == localID)
        #expect(store.load(kind: .cloud) == cloudID)

        store.save(nil, kind: .local)
        #expect(store.load(kind: .local) == nil)
        #expect(store.load(kind: .cloud) == cloudID)
    }

    @Test("creating a column appends it to the selected project")
    @MainActor
    func createColumnAppendsToSelectedProject() throws {
        let harness = try BoardWorkspaceHarness()
        _ = try harness.createProject(title: "Alpha")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()

        model.createColumn(title: "Review", role: .none)

        #expect(model.columns.map(\.column.title) == ["Offen", "In Arbeit", "Erledigt", "Review"])
        #expect(model.columns.last?.column.role == BoardColumnRole.none)
        #expect(model.lastMutationError == nil)
    }

    @Test("tags and subtasks surface on the selected board after mutations")
    @MainActor
    func tagsAndSubtasksSurfaceOnBoard() throws {
        let harness = try BoardWorkspaceHarness()
        let board = try harness.createProject(title: "Alpha")
        let task = try harness.session.repositories.board.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()

        model.createTag(name: "Kunde", colorValue: BoardTagColor.blue.rawValue)
        let tagID = try #require(model.board?.tags.first?.id)
        model.assignTag(taskID: task.id, tagID: tagID)
        model.createSubtask(taskID: task.id, title: "Schritt 1")
        let subtaskID = try #require(model.subtasks(for: task.id).first?.id)
        model.setSubtaskCompleted(id: subtaskID, isCompleted: true)

        #expect(model.tags(for: task.id).map(\.tag.name) == ["Kunde"])
        #expect(model.subtaskProgress(for: task.id) == BoardSubtaskProgress(completed: 1, total: 1))
        #expect(model.lastMutationError == nil)

        model.updateTag(id: tagID, name: "Partner", colorValue: BoardTagColor.green.rawValue)
        model.renameSubtask(id: subtaskID, title: "Schritt A")
        model.createSubtask(taskID: task.id, title: "Schritt B")
        let secondID = try #require(model.subtasks(for: task.id).last?.id)
        model.shiftSubtask(id: secondID, direction: .left)

        #expect(model.board?.tags.first?.name == "Partner")
        #expect(model.board?.tags.first?.colorValue == BoardTagColor.green.rawValue)
        #expect(model.subtasks(for: task.id).map(\.id) == [secondID, subtaskID])
        #expect(model.subtasks(for: task.id).map(\.title) == ["Schritt B", "Schritt A"])
        #expect(model.lastMutationError == nil)
    }

    @Test("editing a task's title, priority and due date updates the board and the open detail")
    @MainActor
    func editTaskFields() throws {
        let harness = try BoardWorkspaceHarness()
        let board = try harness.createProject(title: "Alpha")
        let task = try harness.session.repositories.board.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.showTask(model.board?.tasks.first?.id)

        var draft = "  Angebot schicken "
        #expect(model.commitTaskTitle(&draft, taskID: task.id) == .saved)
        #expect(draft == "Angebot schicken")
        model.setTaskPriority(id: task.id, priority: .high)
        model.setTaskDueDate(id: task.id, dueOn: Date(timeIntervalSince1970: 1_790_000_000))

        let edited = try #require(model.board?.tasks.first)
        #expect(edited.title == "Angebot schicken")
        #expect(edited.priority == .high)
        #expect(edited.dueAt != nil)
        #expect(model.taskBeingEdited == edited)
        #expect(model.lastMutationError == nil)

        model.setTaskDueDate(id: task.id, dueOn: nil)
        #expect(model.board?.tasks.first?.dueAt == nil)
        #expect(model.taskBeingEdited?.dueAt == nil)
    }

    @Test("a task description is saved once editing ends and shows in the board and the open detail")
    @MainActor
    func commitTaskDetailsSaves() throws {
        let (_, model, taskID) = try makeTaskEditingModel()

        var draft = "Screens exportieren\nDunkelmodus nicht vergessen  "
        #expect(model.commitTaskDetails(&draft, taskID: taskID) == .saved)

        #expect(draft == "Screens exportieren\nDunkelmodus nicht vergessen")
        #expect(model.board?.tasks.first?.details == draft)
        #expect(model.taskBeingEdited?.details == draft)
        #expect(model.commitTaskDetails(&draft, taskID: taskID) == .unchanged)

        var emptied = "  \n"
        #expect(model.commitTaskDetails(&emptied, taskID: taskID) == .saved)
        #expect(emptied == "")
        #expect(model.board?.tasks.first?.details == nil)
        #expect(model.lastMutationError == nil)
    }

    @Test("an overlong task description is refused and kept as typed")
    @MainActor
    func overlongTaskDetailsAreKept() throws {
        let (_, model, taskID) = try makeTaskEditingModel()
        let overlong = String(repeating: "A", count: 100_001)

        var draft = overlong
        #expect(model.commitTaskDetails(&draft, taskID: taskID) == .refused(.bodyTooLong))

        #expect(draft == overlong)
        #expect(model.board?.tasks.first?.details == nil)
        #expect(model.lastMutationError == nil)
    }

    @Test("a refused title does not keep a valid description from being saved")
    @MainActor
    func refusedTitleStillSavesDescription() throws {
        let (_, model, taskID) = try makeTaskEditingModel()
        let task = try #require(model.board?.tasks.first)
        var drafts = TaskTextDrafts(task: task)
        drafts.title = String(repeating: "A", count: 201)
        drafts.details = "Gültige Beschreibung"

        let allSaved = drafts.commitAll(in: model, taskID: taskID)
        #expect(allSaved == false)

        #expect(model.board?.tasks.first?.details == "Gültige Beschreibung")
        #expect(drafts.refusals == [.title: .titleTooLong])
        #expect(drafts.details == "Gültige Beschreibung")

        let stored = try #require(model.board?.tasks.first)
        drafts.discardRefused(stored: stored)
        #expect(drafts.title == "Aufgabe")
        #expect(drafts.refusals.isEmpty)
        #expect(drafts.hasUnsavedText(comparedTo: stored) == false)
        let savedAfterDiscard = drafts.commitAll(in: model, taskID: taskID)
        #expect(savedAfterDiscard)
        #expect(model.board?.tasks.first?.details == "Gültige Beschreibung")
    }

    @Test("both refused drafts are reported and discarded together")
    @MainActor
    func bothRefusedDraftsAreDiscarded() throws {
        let (_, model, taskID) = try makeTaskEditingModel()
        let task = try #require(model.board?.tasks.first)
        var drafts = TaskTextDrafts(task: task)
        drafts.title = String(repeating: "A", count: 201)
        drafts.details = String(repeating: "B", count: 100_001)

        let bothSaved = drafts.commitAll(in: model, taskID: taskID)
        #expect(bothSaved == false)
        #expect(drafts.refusals == [.title: .titleTooLong, .details: .bodyTooLong])

        drafts.discardRefused(stored: task)
        #expect(drafts.title == "Aufgabe")
        #expect(drafts.details == "")
        #expect(drafts.refusals.isEmpty)
    }

    @Test("a saved draft clears its earlier refusal, and drafts follow changes made elsewhere")
    @MainActor
    func draftsClearRefusalsAndFollowOutsideChanges() throws {
        let (_, model, taskID) = try makeTaskEditingModel()
        let task = try #require(model.board?.tasks.first)
        var drafts = TaskTextDrafts(task: task)
        drafts.title = String(repeating: "A", count: 201)
        let overlongSaved = drafts.commit(.title, in: model, taskID: taskID)
        #expect(overlongSaved == false)
        drafts.title = "Kürzer"
        let shorterSaved = drafts.commit(.title, in: model, taskID: taskID)
        #expect(shorterSaved)
        #expect(drafts.refusals.isEmpty)

        let before = try #require(model.board?.tasks.first)
        var outside = drafts
        outside.follow(from: before, to: WorkspaceTaskValue(
            id: before.id, title: "Von anderswo", details: "Neu", priority: before.priority, dueAt: before.dueAt,
            completedAt: before.completedAt, sortOrder: before.sortOrder, createdAt: before.createdAt,
            modifiedAt: before.modifiedAt, projectID: before.projectID, columnID: before.columnID
        ))
        #expect(outside.title == "Von anderswo")
        #expect(outside.details == "Neu")
    }

    @Test("deleting a task reports whether it is gone")
    @MainActor
    func deleteTaskReportsSuccess() throws {
        let (harness, model, taskID) = try makeTaskEditingModel()

        harness.session.boardMutationAvailability.current = .readOnly
        #expect(model.deleteTask(id: taskID) == false)
        #expect(model.board?.tasks.count == 1)

        harness.session.boardMutationAvailability.current = .writable
        let unknown = UUID()
        #expect(model.deleteTask(id: unknown) == false)
        #expect(model.lastMutationError == .taskNotFound(unknown))

        #expect(model.deleteTask(id: taskID))
        #expect(model.board?.tasks.isEmpty == true)
    }

    @Test("a created tag is assigned by its own identity, also next to a tag with the same name")
    @MainActor
    func createdTagIsAssignedByIdentity() throws {
        let (harness, model, taskID) = try makeTaskEditingModel()
        let older = try harness.session.repositories.board.createTag(name: "launch", colorValue: BoardTagColor.orange.rawValue)
        model.reload()

        let created = try #require(model.createAndAssignTag(taskID: taskID, name: " launch ", colorValue: BoardTagColor.blue.rawValue))

        #expect(created.id != older.id)
        #expect(model.tags(for: taskID).map(\.id) == [created.id])
        #expect(model.lastMutationError == nil)

        let missing = UUID()
        #expect(model.createAndAssignTag(taskID: missing, name: "neu", colorValue: BoardTagColor.blue.rawValue) == nil)
        #expect(model.lastMutationError == .taskNotFound(missing))
        #expect(model.board?.tags.contains { $0.name == "neu" } == false)

        harness.session.boardMutationAvailability.current = .readOnly
        #expect(model.createAndAssignTag(taskID: taskID, name: "neu", colorValue: BoardTagColor.blue.rawValue) == nil)
    }

    @Test("switching to another task with a refused draft keeps the task and the draft open")
    @MainActor
    func switchingTaskKeepsRefusedDraft() throws {
        let (harness, model, taskID) = try makeTaskEditingModel()
        let other = try harness.session.repositories.board.createTask(
            projectID: try #require(model.selectedProjectID),
            columnID: try #require(model.columns.first?.id),
            title: "Andere",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        model.reload()
        let overlong = String(repeating: "A", count: 201)
        model.taskDrafts?.title = overlong
        model.taskDrafts?.details = "Gültig"

        #expect(model.showTask(other.id) == false)
        #expect(model.taskBeingEdited?.id == taskID)
        #expect(model.taskDrafts?.title == overlong)
        #expect(model.taskDrafts?.refusals == [.title: .titleTooLong])
        #expect(model.board?.tasks.first { $0.id == taskID }?.details == "Gültig")

        model.discardRefusedTaskDrafts()
        #expect(model.showTask(other.id))
        #expect(model.taskBeingEdited?.id == other.id)
        #expect(model.taskDrafts?.title == "Andere")
    }

    @Test("leaving the board for notes or the calendar closes the open task and saves its texts")
    @MainActor
    func leavingBoardClosesOpenTask() throws {
        let (_, model, taskID) = try makeTaskEditingModel()
        model.taskDrafts?.details = "Vor dem Wechsel getippt"

        model.selectProjectSurface(.notes)

        #expect(model.projectSurface == .notes)
        #expect(model.taskBeingEdited == nil)
        #expect(model.board?.tasks.first { $0.id == taskID }?.details == "Vor dem Wechsel getippt")
    }

    @Test("a refused draft keeps the task open and the board in front")
    @MainActor
    func refusedDraftKeepsBoardInFront() throws {
        let (_, model, taskID) = try makeTaskEditingModel()
        model.taskDrafts?.title = String(repeating: "A", count: 201)

        model.selectProjectSurface(.calendar)

        #expect(model.projectSurface == .board)
        #expect(model.taskBeingEdited?.id == taskID)
        #expect(model.taskDrafts?.refusals == [.title: .titleTooLong])
    }

    @Test("a read-only workspace keeps an edited description open instead of dropping it")
    @MainActor
    func readOnlyKeepsEditedDescription() throws {
        let (harness, model, taskID) = try makeTaskEditingModel()
        model.taskDrafts?.details = "Noch nicht gesichert"
        harness.session.boardMutationAvailability.current = .readOnly

        #expect(model.showTask(nil) == false)
        #expect(model.taskBeingEdited?.id == taskID)
        #expect(model.taskDrafts?.details == "Noch nicht gesichert")
        #expect(model.taskDrafts?.refusals == [.details: .readOnlySession])
    }

    @Test("choosing another project with a refused draft stays on the open task")
    @MainActor
    func projectSwitchKeepsRefusedDraft() throws {
        let (harness, model, taskID) = try makeTaskEditingModel()
        let beta = try harness.createProject(title: "Beta")
        model.reload()
        let alphaID = try #require(model.selectedProjectID)
        model.selectRootDestination(.project(alphaID))
        model.taskDrafts?.title = String(repeating: "A", count: 201)

        model.selectRootDestination(.project(beta.project.id))

        #expect(model.selectedProjectID == alphaID)
        #expect(model.rootDestination == .project(alphaID))
        #expect(model.taskBeingEdited?.id == taskID)

        model.taskDrafts?.title = "Gültig"
        model.selectRootDestination(.project(beta.project.id))
        #expect(model.selectedProjectID == beta.project.id)
        #expect(model.taskBeingEdited == nil)
        #expect(model.taskDrafts == nil)
    }

    @Test("closing saves valid drafts, and Today leaves the task open for later")
    @MainActor
    func closingSavesDraftsAndTodayKeepsTask() throws {
        let (_, model, taskID) = try makeTaskEditingModel()
        model.taskDrafts?.details = "Gesichert beim Schließen"

        model.selectRootDestination(.today)
        #expect(model.taskBeingEdited?.id == taskID)

        #expect(model.showTask(nil))
        #expect(model.taskBeingEdited == nil)
        #expect(model.taskDrafts == nil)
        #expect(model.board?.tasks.first?.details == "Gesichert beim Schließen")
    }

    @Test("the project search keeps matching cards in their columns and ends with the project")
    @MainActor
    func projectSearchFiltersCards() throws {
        let (harness, model, taskID) = try makeTaskEditingModel()
        let board = harness.session.repositories.board
        let projectID = try #require(model.selectedProjectID)
        let columnID = try #require(model.columns.first?.id)
        let other = try board.createTask(projectID: projectID, columnID: columnID, title: "Pressekit", details: "Kontakte sammeln", priority: .none, dueOn: nil)
        let tag = try board.createTag(name: "launch", colorValue: BoardTagColor.orange.rawValue)
        _ = try board.assignTag(taskID: taskID, tagID: tag.id)
        _ = try board.createSubtask(taskID: taskID, title: "Gerät-Rahmen auswählen")
        model.reload()
        #expect(model.visibleColumns == model.columns)

        model.searchText = "kontakte"
        #expect(model.visibleColumns.count == model.columns.count)
        #expect(model.visibleColumns.flatMap(\.tasks).map(\.id) == [other.id])

        model.searchText = "LAUNCH"
        #expect(model.visibleColumns.flatMap(\.tasks).map(\.id) == [taskID])
        model.searchText = "rahmen"
        #expect(model.visibleColumns.flatMap(\.tasks).map(\.id) == [taskID])
        model.searchText = "xyz"
        #expect(model.visibleColumns.flatMap(\.tasks).isEmpty)
        #expect(model.columns.flatMap(\.tasks).count == 2)

        let beta = try harness.createProject(title: "Beta")
        model.reload()
        model.showTask(nil)
        model.selectRootDestination(.project(beta.project.id))
        #expect(model.searchText.isEmpty)
    }

    @Test("a drop at the end of a filtered column lands after the last card shown, not after hidden ones")
    @MainActor
    func filteredDropLandsAfterLastShownCard() throws {
        let (harness, model, firstID) = try makeTaskEditingModel()
        let board = harness.session.repositories.board
        let projectID = try #require(model.selectedProjectID)
        let columnID = try #require(model.columns.first?.id)
        let otherColumnID = try #require(model.columns.dropFirst().first?.id)
        func add(_ title: String, in column: UUID) throws -> UUID {
            try board.createTask(projectID: projectID, columnID: column, title: title, details: nil, priority: .none, dueOn: nil).id
        }
        let shownA = try add("Treffer A", in: columnID)
        let hidden = try add("Anderes", in: columnID)
        let shownB = try add("Treffer B", in: columnID)
        let tail = try add("Schluss", in: columnID)
        let incoming = try add("Treffer neu", in: otherColumnID)
        model.reload()
        func stored() -> [UUID] { model.columns.first { $0.id == columnID }?.tasks.map(\.id) ?? [] }
        #expect(stored() == [firstID, shownA, hidden, shownB, tail])

        model.searchText = "treffer"
        // Within the column: A goes below B, the last card shown, and stays above the hidden tail.
        model.moveTasks(sources: [shownA], destinationColumnID: columnID, position: .end)
        #expect(model.visibleColumns.first { $0.id == columnID }?.tasks.map(\.id) == [shownB, shownA])
        #expect(stored() == [firstID, hidden, shownB, shownA, tail])

        // From another column, also through "move to column".
        model.moveTaskToColumn(id: incoming, columnID: columnID)
        #expect(stored() == [firstID, hidden, shownB, shownA, incoming, tail])

        // The last card shown dropped at the end stays where it is.
        model.moveTasks(sources: [incoming], destinationColumnID: columnID, position: .end)
        #expect(stored() == [firstID, hidden, shownB, shownA, incoming, tail])

        // The same with a hidden card right before it and one behind it.
        model.searchText = ""
        model.moveTasks(sources: [hidden], destinationColumnID: columnID, position: .before(incoming))
        #expect(stored() == [firstID, shownB, shownA, hidden, incoming, tail])
        model.searchText = "treffer"
        model.moveTasks(sources: [incoming], destinationColumnID: columnID, position: .end)
        #expect(stored() == [firstID, shownB, shownA, hidden, incoming, tail])

        // A single card shown between hidden ones stays as well.
        model.searchText = "anderes"
        #expect(model.visibleColumns.first { $0.id == columnID }?.tasks.map(\.id) == [hidden])
        model.moveTasks(sources: [hidden], destinationColumnID: columnID, position: .end)
        model.searchText = ""
        #expect(stored() == [firstID, shownB, shownA, hidden, incoming, tail])

        // Without a search the end is the end of the column.
        model.moveTasks(sources: [shownB], destinationColumnID: columnID, position: .end)
        #expect(stored() == [firstID, shownA, hidden, incoming, tail, shownB])
        #expect(model.lastMutationError == nil)
    }

    @Test("an empty task title returns to the stored one without an error")
    @MainActor
    func emptyTaskTitleReturnsToStored() throws {
        let (_, model, taskID) = try makeTaskEditingModel()

        var draft = "   "
        #expect(model.commitTaskTitle(&draft, taskID: taskID) == .unchanged)

        #expect(draft == "Aufgabe")
        #expect(model.board?.tasks.first?.title == "Aufgabe")
        #expect(model.lastMutationError == nil)
    }

    @Test("an overlong task title is refused, kept as typed and not shown on the board")
    @MainActor
    func overlongTaskTitleIsKept() throws {
        let (_, model, taskID) = try makeTaskEditingModel()
        let overlong = String(repeating: "A", count: 201)

        var draft = overlong
        #expect(model.commitTaskTitle(&draft, taskID: taskID) == .refused(.titleTooLong))

        #expect(draft == overlong)
        #expect(model.board?.tasks.first?.title == "Aufgabe")
        #expect(model.taskBeingEdited?.title == "Aufgabe")
        #expect(model.lastMutationError == nil)

        draft = "Kurz"
        #expect(model.commitTaskTitle(&draft, taskID: taskID) == .saved)
        #expect(model.board?.tasks.first?.title == "Kurz")
        #expect(model.taskBeingEdited?.title == "Kurz")
    }

    @Test("a title edited before the workspace turned read-only is refused and stays as typed")
    @MainActor
    func titleRefusedAfterTurningReadOnly() throws {
        let (harness, model, taskID) = try makeTaskEditingModel()
        harness.session.boardMutationAvailability.current = .readOnly

        var draft = "Neu"
        #expect(model.commitTaskTitle(&draft, taskID: taskID) == .refused(.readOnlySession))

        #expect(draft == "Neu")
        #expect(model.board?.tasks.first?.title == "Aufgabe")
        #expect(model.lastMutationError == nil)
    }

    @Test("opening a task from a link shows its project's board with the task's details")
    @MainActor
    func openTaskShowsItsBoardAndDetails() throws {
        let harness = try BoardWorkspaceHarness()
        _ = try harness.createProject(title: "Alpha")
        let beta = try harness.createProject(title: "Beta")
        let task = try harness.session.repositories.board.createTask(
            projectID: beta.project.id,
            columnID: beta.columns[0].id,
            title: "Im Widget angetippt",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.selectProjectSurface(.notes)
        model.selectRootDestination(.today)

        #expect(model.openTask(id: task.id))

        #expect(model.rootDestination == .project(beta.project.id))
        #expect(model.projectSurface == .board)
        #expect(model.taskBeingEdited?.id == task.id)
    }

    @Test("a task is found by its id with its project, and a missing one is nil")
    @MainActor
    func fetchTaskFindsTaskWithProject() throws {
        let harness = try BoardWorkspaceHarness()
        let alpha = try harness.createProject(title: "Alpha")
        let task = try harness.session.repositories.board.createTask(
            projectID: alpha.project.id,
            columnID: alpha.columns[0].id,
            title: "Gesucht",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        let found = try harness.session.repositories.board.fetchTask(id: task.id)

        #expect(found?.title == "Gesucht")
        #expect(found?.projectID == alpha.project.id)
        #expect(try harness.session.repositories.board.fetchTask(id: UUID()) == nil)
    }

    @Test("opening a note from Siri shows its project's notes; a missing one opens Today")
    @MainActor
    func openNoteShowsItsProjectNotes() throws {
        let harness = try BoardWorkspaceHarness()
        _ = try harness.createProject(title: "Alpha")
        let beta = try harness.createProject(title: "Beta")
        let note = try harness.session.repositories.board.createNote(projectID: beta.project.id, title: "Protokoll", markdown: "")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()

        #expect(model.openNote(id: note.id))
        #expect(model.rootDestination == .project(beta.project.id))
        #expect(model.projectSurface == .notes)

        #expect(model.openNote(id: UUID()) == false)
        #expect(model.rootDestination == .today)
    }

    @Test("saving a due date in the app is reported once, clearing one is not")
    @MainActor
    func savedDueDatesAreReported() throws {
        let harness = try BoardWorkspaceHarness()
        _ = try harness.createProject(title: "Alpha")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        var reports = 0
        model.onDueDateSaved = { reports += 1 }

        model.createTask(title: "Ohne Datum", columnID: nil, priority: .none, dueOn: nil)
        #expect(reports == 0)
        model.createTask(title: "Mit Datum", columnID: nil, priority: .none, dueOn: .now)
        #expect(reports == 1)
        let taskID = try #require(model.board?.tasks.first { $0.title == "Ohne Datum" }?.id)
        model.setTaskDueDate(id: taskID, dueOn: .now)
        #expect(reports == 2)
        model.setTaskDueDate(id: taskID, dueOn: nil)
        #expect(reports == 2)
    }

    @Test("a task that no longer exists opens Today instead")
    @MainActor
    func openMissingTaskOpensToday() throws {
        let harness = try BoardWorkspaceHarness()
        let alpha = try harness.createProject(title: "Alpha")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.selectRootDestination(.project(alpha.project.id))

        #expect(model.openTask(id: UUID()) == false)

        #expect(model.rootDestination == .today)
        #expect(model.taskBeingEdited == nil)
    }

    @MainActor
    private func makeTaskEditingModel() throws -> (BoardWorkspaceHarness, BoardWorkspaceModel, UUID) {
        let harness = try BoardWorkspaceHarness()
        let board = try harness.createProject(title: "Alpha")
        let task = try harness.session.repositories.board.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        model.showTask(model.board?.tasks.first?.id)
        return (harness, model, task.id)
    }

    @Test("saving a column can promote it to completion")
    @MainActor
    func saveColumnPromotesCompletion() throws {
        let harness = try BoardWorkspaceHarness()
        _ = try harness.createProject(title: "Alpha")
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        let firstColumnID = try #require(model.columns.first?.id)

        model.saveColumn(id: firstColumnID, title: "Backlog", role: .completion)

        #expect(model.columns.map(\.column.title).first == "Backlog")
        #expect(model.columns.map(\.column.role) == [.completion, .none, .none])
    }

    @Test("deleting a column reassigns its cards through the model")
    @MainActor
    func deleteColumnReassignsThroughModel() throws {
        let harness = try BoardWorkspaceHarness()
        let board = try harness.createProject(title: "Alpha")
        let task = try harness.session.repositories.board.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let model = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model.reload()
        let destinationID = model.columns[1].id

        model.deleteColumn(id: board.columns[0].id, reassignTasksTo: destinationID)

        #expect(model.columns.count == 2)
        #expect(model.board?.tasks.first?.id == task.id)
        #expect(model.board?.tasks.first?.columnID == destinationID)
    }

    @Test("reloading keeps a window's own valid project and open task draft when another window switches projects")
    @MainActor
    func reloadPreservesWindowSelectionAcrossSharedSelectionStore() throws {
        let harness = try BoardWorkspaceHarness()
        let alpha = try harness.createProject(title: "Alpha")
        let beta = try harness.createProject(title: "Beta")
        let task = try harness.session.repositories.board.createTask(
            projectID: alpha.project.id,
            columnID: alpha.columns[0].id,
            title: "Offene Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let window1 = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        let window2 = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        window1.reload()
        window2.reload()

        window1.selectProject(alpha.project.id)
        window1.showTask(task.id)
        window1.taskDrafts?.title = "Ungesicherter Entwurf"

        // Another window selects Beta and writes it to the shared selection store.
        window2.selectProject(beta.project.id)

        // An automatic reload in Window 1 must keep Alpha, the open task, and its draft.
        window1.reload()

        #expect(window1.selectedProjectID == alpha.project.id)
        #expect(window1.taskBeingEdited?.id == task.id)
        #expect(window1.taskDrafts?.title == "Ungesicherter Entwurf")
    }

    @Test("project move planner computes downward, upward, end-of-list, multi-selection, and no-op moves")
    func projectMovePlannerCases() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()
        let ids = [a, b, c, d]

        // Downward (destination is pre-removal index): [A] before C -> [B, A, C, D]
        #expect(BoardProjectMovePlanner.plannedMove(from: ids, movingOffsets: IndexSet(integer: 0), toOffset: 2) == PlannedBoardProjectMove(projectIDs: [a], beforeProjectID: c))
        // End of list: [A] to end -> [B, C, D, A]
        #expect(BoardProjectMovePlanner.plannedMove(from: ids, movingOffsets: IndexSet(integer: 0), toOffset: 4) == PlannedBoardProjectMove(projectIDs: [a], beforeProjectID: nil))
        // Upward to top: [D] before A -> [D, A, B, C]
        #expect(BoardProjectMovePlanner.plannedMove(from: ids, movingOffsets: IndexSet(integer: 3), toOffset: 0) == PlannedBoardProjectMove(projectIDs: [d], beforeProjectID: a))
        // Multi-selection to end: [A, C] to end -> [B, D, A, C]
        #expect(BoardProjectMovePlanner.plannedMove(from: ids, movingOffsets: IndexSet([0, 2]), toOffset: 4) == PlannedBoardProjectMove(projectIDs: [a, c], beforeProjectID: nil))
        // No-op (same position or right after itself)
        #expect(BoardProjectMovePlanner.plannedMove(from: ids, movingOffsets: IndexSet(integer: 1), toOffset: 1) == nil)
        #expect(BoardProjectMovePlanner.plannedMove(from: ids, movingOffsets: IndexSet(integer: 1), toOffset: 2) == nil)

        // Shift boundaries
        #expect(BoardProjectMovePlanner.canShift(projectID: a, direction: .up, projects: ids) == false)
        #expect(BoardProjectMovePlanner.canShift(projectID: d, direction: .down, projects: ids) == false)
        #expect(BoardProjectMovePlanner.canShift(projectID: b, direction: .up, projects: ids))
        #expect(BoardProjectMovePlanner.canShift(projectID: c, direction: .down, projects: ids))
    }

    @Test("reordering projects updates only changed entries, preserves selection and open task draft, and handles concurrent sync")
    @MainActor
    func reorderProjectsPreservesSelectionDraftsAndUntouchedEntries() throws {
        let harness = try BoardWorkspaceHarness()
        let alpha = try harness.createProject(title: "Alpha")
        let beta = try harness.createProject(title: "Beta")
        let gamma = try harness.createProject(title: "Gamma")
        let delta = try harness.createProject(title: "Delta")
        let task = try harness.session.repositories.board.createTask(
            projectID: beta.project.id,
            columnID: beta.columns[0].id,
            title: "Offene Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        let model1 = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        let model2 = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model1.reload()
        model2.reload()

        model1.selectProject(beta.project.id)
        model1.showTask(task.id)
        model1.taskDrafts?.title = "Ungesicherter Titel"

        let deltaBefore = try #require(model1.projects.first { $0.id == delta.project.id })

        // Model 1 swaps Alpha and Beta -> [Beta, Alpha, Gamma, Delta]; Delta stays untouched.
        model1.moveProjects(fromOffsets: IndexSet(integer: 0), toOffset: 2)
        #expect(model1.projects.map(\.id) == [beta.project.id, alpha.project.id, gamma.project.id, delta.project.id])
        #expect(model1.selectedProjectID == beta.project.id)
        #expect(model1.taskBeingEdited?.id == task.id)
        #expect(model1.taskDrafts?.title == "Ungesicherter Titel")
        let deltaAfter = try #require(model1.projects.first { $0.id == delta.project.id })
        #expect(deltaAfter.modifiedAt == deltaBefore.modifiedAt)

        // Model 2 still shows the stale [Alpha, Beta, Gamma, Delta] and moves Gamma past Delta via moveProjects.
        // The newer [Beta, Alpha] order from Model 1 must NOT be reverted.
        model2.moveProjects(fromOffsets: IndexSet(integer: 2), toOffset: 4)
        #expect(model2.projects.map(\.id) == [beta.project.id, alpha.project.id, delta.project.id, gamma.project.id])

        // Stale model3 uses shiftProject(.up) on Gamma while store already has [Beta, Alpha, Delta, Gamma]:
        // shifting Gamma up moves it before Delta without clobbering [Beta, Alpha].
        let model3 = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model3.reload()
        #expect(model3.canShiftProject(id: beta.project.id, direction: .up) == false)
        #expect(model3.canShiftProject(id: gamma.project.id, direction: .down) == false)
        model3.shiftProject(id: gamma.project.id, direction: .up)
        #expect(model3.projects.map(\.id) == [beta.project.id, alpha.project.id, gamma.project.id, delta.project.id])

        // Concurrent addition: newly added project stays in place when moving another project.
        let epsilon = try harness.createProject(title: "Epsilon")
        let moved = try harness.session.repositories.board.moveProjects(
            ids: [UUID(), delta.project.id],
            beforeProjectID: gamma.project.id
        )
        #expect(moved.map(\.id) == [beta.project.id, alpha.project.id, delta.project.id, gamma.project.id, epsilon.project.id])
    }

    @Test("a save failure while reordering projects leaves stored order and timestamps unchanged")
    @MainActor
    func reorderProjectsSaveFailureRollsBack() throws {
        struct SaveFailure: Error {}
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: FileManager.default.temporaryDirectory)
        )
        let container = try factory.makeInMemoryContainer()
        let writer = BoardRepository(container: container)
        let alpha = try writer.createProject(title: "Alpha", details: nil, columnTitles: germanDefaultColumns).project
        let beta = try writer.createProject(title: "Beta", details: nil, columnTitles: germanDefaultColumns).project
        let before = try writer.fetchProjects()

        let failingRepo = BoardRepository(
            container: container,
            contextSaver: { _ in throw SaveFailure() }
        )
        #expect(throws: SaveFailure.self) {
            _ = try failingRepo.moveProjects(ids: [beta.id], beforeProjectID: alpha.id)
        }

        let after = try writer.fetchProjects()
        #expect(after.map(\.id) == before.map(\.id))
        #expect(after.map(\.modifiedAt) == before.map(\.modifiedAt))
    }

    @Test("shifting a project from a stale window respects the store's current upper and lower boundaries")
    @MainActor
    func staleShiftRespectsCurrentStoreBoundaries() throws {
        let harness = try BoardWorkspaceHarness()
        let a = try harness.createProject(title: "A").project.id
        let b = try harness.createProject(title: "B").project.id
        let c = try harness.createProject(title: "C").project.id

        // Upper boundary: Model 1 moves A to end -> [B, C, A].
        // Stale Model 2 still sees [A, B, C] and shifts B up -> B is already at top, order stays [B, C, A].
        let model1 = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        let model2 = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model1.reload()
        model2.reload()

        model1.moveProjects(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(model1.projects.map(\.id) == [b, c, a])

        model2.shiftProject(id: b, direction: .up)
        #expect(model2.projects.map(\.id) == [b, c, a])

        // Lower boundary: reset to [A, B, C], load two models, Model 3 moves C to top -> [C, A, B].
        // Stale Model 4 still sees [A, B, C] and shifts B down -> B is already at bottom, order stays [C, A, B].
        _ = try harness.session.repositories.board.moveProjects(ids: [a], beforeProjectID: b)
        let model3 = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        let model4 = BoardWorkspaceModel(session: harness.session, selectionStore: harness.selection)
        model3.reload()
        model4.reload()
        #expect(model3.projects.map(\.id) == [a, b, c])

        model3.moveProjects(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(model3.projects.map(\.id) == [c, a, b])

        model4.shiftProject(id: b, direction: .down)
        #expect(model4.projects.map(\.id) == [c, a, b])
    }
}

@MainActor
private final class BoardWorkspaceHarness {
    let session: ProfileSession
    let selection = MemoryBoardProjectSelectionStore()

    init(initialKind: WorkspaceStoreKind = .local) throws {
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: FileManager.default.temporaryDirectory)
        )
        let local = try factory.makeInMemoryContainer()
        let cloud = try factory.makeInMemoryContainer()
        session = try ProfileSession(initialKind: initialKind) { kind in
            switch kind {
            case .local: local
            case .cloud: cloud
            }
        }
    }

    func createProject(title: String) throws -> BoardGraphValue {
        try session.repositories.board.createProject(
            title: title,
            details: nil,
            columnTitles: germanDefaultColumns
        )
    }
}

private let first = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let second = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
private let inbox = UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!
private let done = UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!

private let germanDefaultColumns = BoardDefaultColumnTitles(
    first: "Offen",
    second: "In Arbeit",
    completion: "Erledigt"
)

private func makeTask(id: UUID, columnID: UUID, sortOrder: Double) -> WorkspaceTaskValue {
    WorkspaceTaskValue(
        id: id,
        title: "Task",
        details: nil,
        priority: .none,
        dueAt: nil,
        completedAt: nil,
        sortOrder: sortOrder,
        createdAt: Date(timeIntervalSince1970: 0),
        modifiedAt: Date(timeIntervalSince1970: 0),
        projectID: UUID(),
        columnID: columnID
    )
}

private func makeColumn(id: UUID, sortOrder: Double) -> BoardColumnValue {
    BoardColumnValue(
        id: id,
        title: "Spalte",
        sortOrder: sortOrder,
        createdAt: Date(timeIntervalSince1970: 0),
        modifiedAt: Date(timeIntervalSince1970: 0),
        projectID: UUID(),
        role: .none
    )
}

@MainActor
private func stripCompletionRole(projectID: UUID, in container: ModelContainer) throws {
    let context = ModelContext(container)
    let columns = try context.fetch(FetchDescriptor<BoardColumn>())
    for column in columns where column.project?.id == projectID {
        column.role = BoardColumnRole.none.rawValue
    }
    try context.save()
}
