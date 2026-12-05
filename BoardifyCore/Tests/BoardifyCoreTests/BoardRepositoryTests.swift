import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct BoardRepositoryTests {
    @Test("creating a project writes three locale-resolved columns with one completion role")
    @MainActor
    func createProjectBootstrapsDefaultColumns() throws {
        let repository = try makeBoardRepository()
        let created = try repository.createProject(
            title: "  Boardify  ",
            details: "M3",
            columnTitles: germanDefaultColumns
        )

        #expect(created.project.title == "Boardify")
        #expect(created.columns.map(\.title) == ["Offen", "In Arbeit", "Erledigt"])
        #expect(created.columns.map(\.role) == [.none, .none, .completion])
        #expect(created.columns.map(\.sortOrder) == [1, 2, 3])
        #expect(created.tasks.isEmpty)

        let reloaded = try #require(try repository.fetchBoard(projectID: created.project.id))
        #expect(reloaded == created)
        #expect(try repository.fetchProjects() == [created.project])
    }

    @Test("open tasks are counted per project in the store, without done tasks or other projects")
    @MainActor
    func countsOpenTasksPerProject() throws {
        let repository = try makeBoardRepository()
        let alpha = try repository.createProject(title: "Alpha", details: nil, columnTitles: germanDefaultColumns)
        let beta = try repository.createProject(title: "Beta", details: nil, columnTitles: germanDefaultColumns)
        let empty = try repository.createProject(title: "Leer", details: nil, columnTitles: germanDefaultColumns)
        for title in ["Eins", "Zwei"] {
            _ = try repository.createTask(projectID: alpha.project.id, columnID: alpha.columns[0].id, title: title, details: nil, priority: .none, dueOn: nil)
        }
        let done = try repository.createTask(projectID: alpha.project.id, columnID: alpha.columns[0].id, title: "Fertig", details: nil, priority: .none, dueOn: nil)
        _ = try repository.setTaskCompleted(id: done.id, isCompleted: true)
        _ = try repository.createTask(projectID: beta.project.id, columnID: beta.columns[1].id, title: "Beta", details: nil, priority: .high, dueOn: nil)

        let counts = try repository.countOpenTasks(inProjects: [alpha.project.id, beta.project.id, empty.project.id])

        #expect(counts == [alpha.project.id: 2, beta.project.id: 1, empty.project.id: 0])
    }

    @Test("invalid and overlong titles are rejected before any mutation")
    @MainActor
    func invalidTitlesAreRejectedWithoutMutation() throws {
        let repository = try makeBoardRepository()
        let cases: [(String, BoardRepositoryError)] = [
            ("   ", .invalidProjectTitle),
            ("\u{2060}", .invalidProjectTitle),
            (String(repeating: "A", count: 201), .titleTooLong),
        ]

        for (title, expectedError) in cases {
            #expect(throws: expectedError) {
                try repository.createProject(title: title, details: nil, columnTitles: germanDefaultColumns)
            }
        }
        #expect(try repository.fetchProjects().isEmpty)
    }

    @Test("a new task appends to its column and stores due dates as local midnight")
    @MainActor
    func createTaskAppendsAndNormalizesDueDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3600)!
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let repository = try makeBoardRepository(now: { now }, calendar: calendar)
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let afternoon = calendar.date(from: DateComponents(year: 2026, month: 9, day: 13, hour: 15, minute: 45))!

        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: " Aufgabe ",
            details: nil,
            priority: .high,
            dueOn: afternoon
        )

        #expect(task.title == "Aufgabe")
        #expect(task.columnID == board.columns[0].id)
        #expect(task.sortOrder == 1)
        #expect(task.dueAt == calendar.startOfDay(for: afternoon))
        #expect(task.completedAt == nil)
        #expect(task.modifiedAt == now)
    }

    @Test("renaming a task trims the title, keeps its other fields and touches task and project")
    @MainActor
    func renameTaskTrimsTitle() throws {
        var current = Date(timeIntervalSince1970: 1_700_000_000)
        let repository = try makeBoardRepository(now: { current })
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Alt",
            details: nil,
            priority: .high,
            dueOn: nil
        )

        current = Date(timeIntervalSince1970: 1_700_000_100)
        let renamed = try repository.renameTask(id: task.id, title: "  Neu  ")

        #expect(renamed.title == "Neu")
        #expect(renamed.priority == .high)
        #expect(renamed.columnID == board.columns[0].id)
        #expect(renamed.modifiedAt == current)
        #expect(try repository.fetchProjects().first?.modifiedAt == current)
        let reloaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(reloaded.tasks.map(\.title) == ["Neu"])
    }

    @Test("an empty or overlong task title is rejected and the old title stays")
    @MainActor
    func renameTaskRejectsInvalidTitles() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        #expect(throws: BoardRepositoryError.invalidTaskTitle) {
            try repository.renameTask(id: task.id, title: "   ")
        }
        #expect(throws: BoardRepositoryError.titleTooLong) {
            try repository.renameTask(id: task.id, title: String(repeating: "A", count: 201))
        }
        let reloaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(reloaded.tasks.map(\.title) == ["Aufgabe"])
    }

    @Test("a task description keeps its inner line breaks, loses outer blanks and clears when empty")
    @MainActor
    func setTaskDetailsNormalizes() throws {
        var current = Date(timeIntervalSince1970: 1_700_000_000)
        let repository = try makeBoardRepository(now: { current })
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .high,
            dueOn: nil
        )

        current = Date(timeIntervalSince1970: 1_700_000_100)
        let described = try repository.setTaskDetails(id: task.id, details: "\n  Erste Zeile\n\nZweite Zeile  \n")
        #expect(described.details == "Erste Zeile\n\nZweite Zeile")
        #expect(described.title == "Aufgabe")
        #expect(described.priority == .high)
        #expect(described.modifiedAt == current)
        #expect(try repository.fetchProjects().first?.modifiedAt == current)

        let cleared = try repository.setTaskDetails(id: task.id, details: " \n ")
        #expect(cleared.details == nil)
        let reloaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(reloaded.tasks.first?.details == nil)
    }

    @Test("an overlong task description or a read-only session keeps the old description")
    @MainActor
    func setTaskDetailsRejectsOverlongAndReadOnly() throws {
        let gate = DynamicBoardMutationAvailability()
        let repository = BoardRepository(container: try makeBoardContainer(), availability: gate)
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: "Alt",
            priority: .none,
            dueOn: nil
        )

        #expect(throws: BoardRepositoryError.bodyTooLong) {
            try repository.setTaskDetails(id: task.id, details: String(repeating: "A", count: 100_001))
        }
        gate.current = .readOnly
        #expect(throws: BoardRepositoryError.readOnlySession) {
            try repository.setTaskDetails(id: task.id, details: "Neu")
        }
        let reloaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(reloaded.tasks.first?.details == "Alt")
    }

    @Test("changing priority or due date touches only that field; due dates are local midnight")
    @MainActor
    func setTaskPriorityAndDueDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3600)!
        let repository = try makeBoardRepository(calendar: calendar)
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let afternoon = calendar.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 15, minute: 30))!

        let prioritized = try repository.setTaskPriority(id: task.id, priority: .medium)
        #expect(prioritized.priority == .medium)
        #expect(prioritized.title == "Aufgabe")
        #expect(prioritized.dueAt == nil)

        let due = try repository.setTaskDueDate(id: task.id, dueOn: afternoon)
        #expect(due.dueAt == calendar.startOfDay(for: afternoon))
        #expect(due.priority == .medium)

        let cleared = try repository.setTaskDueDate(id: task.id, dueOn: nil)
        #expect(cleared.dueAt == nil)
        #expect(cleared.priority == .medium)
    }

    @Test("editing an unknown task or in a read-only session changes nothing")
    @MainActor
    func editingTaskHonorsExistenceAndAvailability() throws {
        let gate = DynamicBoardMutationAvailability()
        let repository = BoardRepository(container: try makeBoardContainer(), availability: gate)
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let unknown = UUID()

        #expect(throws: BoardRepositoryError.taskNotFound(unknown)) {
            try repository.renameTask(id: unknown, title: "Neu")
        }
        gate.current = .readOnly
        #expect(throws: BoardRepositoryError.readOnlySession) {
            try repository.renameTask(id: task.id, title: "Neu")
        }
        #expect(throws: BoardRepositoryError.readOnlySession) {
            try repository.setTaskPriority(id: task.id, priority: .high)
        }
        #expect(throws: BoardRepositoryError.readOnlySession) {
            try repository.setTaskDueDate(id: task.id, dueOn: nil)
        }
        let reloaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(reloaded.tasks.map(\.title) == ["Aufgabe"])
        #expect(reloaded.tasks.map(\.priority) == [TaskPriority.none])
    }

    @Test("moving into and out of the completion column toggles completedAt")
    @MainActor
    func movingThroughCompletionTogglesCompletedAt() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_100)
        let later = Date(timeIntervalSince1970: 1_700_000_200)
        var current = now
        let repository = try makeBoardRepository(now: { current })
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        current = later
        let completed = try repository.moveTask(id: task.id, toColumnID: board.columns[2].id, beforeTaskID: nil)
        #expect(completed.columnID == board.columns[2].id)
        #expect(completed.completedAt == later)

        let reopened = try repository.moveTask(id: task.id, toColumnID: board.columns[0].id, beforeTaskID: nil)
        #expect(reopened.columnID == board.columns[0].id)
        #expect(reopened.completedAt == nil)
    }

    @Test("checking a task moves it into completion and unchecking restores the first open column")
    @MainActor
    func completingAndUncompletingMovesTheCard() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_300)
        let repository = try makeBoardRepository(now: { now })
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[1].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        let completed = try repository.setTaskCompleted(id: task.id, isCompleted: true)
        #expect(completed.task.completedAt == now)
        #expect(completed.task.columnID == board.columns[2].id)
        #expect(completed.needsDefaultColumnsHint == false)

        let reopened = try repository.setTaskCompleted(id: task.id, isCompleted: false)
        #expect(reopened.task.completedAt == nil)
        #expect(reopened.task.columnID == board.columns[0].id)
        #expect(reopened.needsDefaultColumnsHint == false)
    }

    @Test("checking without a completion column keeps the card in place and asks for default columns")
    @MainActor
    func completingWithoutCompletionColumnLeavesTheCard() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_400)
        let repository = try makeBoardRepository(now: { now })
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        try stripCompletionRole(projectID: board.project.id, in: repository.container)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        let completed = try repository.setTaskCompleted(id: task.id, isCompleted: true)
        #expect(completed.task.completedAt == now)
        #expect(completed.task.columnID == board.columns[0].id)
        #expect(completed.needsDefaultColumnsHint == true)
    }

    @Test("unchecking without an open column clears completedAt and leaves the card")
    @MainActor
    func uncompletingWithoutOpenColumnLeavesTheCard() throws {
        let container = try makeBoardContainer()
        let repository = BoardRepository(container: container)
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        _ = try repository.setTaskCompleted(id: task.id, isCompleted: true)
        try removeNonCompletionColumns(projectID: board.project.id, in: container)

        let reopened = try repository.setTaskCompleted(id: task.id, isCompleted: false)
        #expect(reopened.task.completedAt == nil)
        #expect(reopened.task.columnID == board.columns[2].id)
    }

    @Test("deleting a task removes its subtasks, tags, and attachments in one transaction")
    @MainActor
    func deleteTaskCascadesRelatedRecords() throws {
        let container = try makeBoardContainer()
        let repository = BoardRepository(container: container)
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        try insertTaskGraph(taskID: task.id, into: container)

        try repository.deleteTask(id: task.id)

        #expect(try container.mainContext.fetch(FetchDescriptor<BoardTask>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<Subtask>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<TaskTag>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<BoardifyCore.Attachment>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<BoardifyCore.Tag>()).count == 1)
    }

    @Test("deleting a project removes its board graph, notes, events, and attachments")
    @MainActor
    func deleteProjectCascadesRelatedRecords() throws {
        let container = try makeBoardContainer()
        let repository = BoardRepository(container: container)
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        try insertProjectGraph(projectID: board.project.id, taskID: task.id, into: container)

        try repository.deleteProject(id: board.project.id)

        #expect(try container.mainContext.fetch(FetchDescriptor<Project>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<BoardColumn>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<BoardTask>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<Subtask>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<TaskTag>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<Note>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<CalendarEvent>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<BoardifyCore.Attachment>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<BoardifyCore.Tag>()).count == 1)
    }

    @Test("loading a board repairs tasks that have a project but no column")
    @MainActor
    func fetchBoardRepairsColumnOrphans() throws {
        let container = try makeBoardContainer()
        let repository = BoardRepository(container: container)
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let context = ModelContext(container)
        let project = try #require(try fetchProject(id: board.project.id, in: context))
        context.insert(BoardTask(title: "Heimatlos", sortOrder: 9, project: project, column: nil))
        try context.save()

        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        let repaired = try #require(loaded.tasks.first { $0.title == "Heimatlos" })
        #expect(repaired.columnID == board.columns[0].id)
        #expect(repaired.sortOrder == 1)
    }

    @Test("writes keep the earliest completion column and demote extras")
    @MainActor
    func writesRepairDuplicateCompletionColumns() throws {
        let container = try makeBoardContainer()
        let repository = BoardRepository(container: container)
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let context = ModelContext(container)
        let project = try #require(try fetchProject(id: board.project.id, in: context))
        let extra = BoardColumn(
            title: "Extra",
            sortOrder: 4,
            role: BoardColumnRole.completion.rawValue,
            project: project
        )
        context.insert(extra)
        try context.save()

        _ = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(loaded.columns.map(\.role) == [.none, .none, .completion, .none])
    }

    @Test("a transfer lock blocks mutations and skips orphan repair")
    @MainActor
    func transferLockBlocksMutations() throws {
        let container = try makeBoardContainer()
        let gate = DynamicBoardMutationAvailability(current: .transferInProgress)
        let repository = BoardRepository(container: container, availability: gate)
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        }

        gate.current = .writable
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let context = ModelContext(container)
        let project = try #require(try fetchProject(id: board.project.id, in: context))
        context.insert(BoardTask(title: "Heimatlos", project: project, column: nil))
        try context.save()

        gate.current = .transferInProgress
        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        let orphan = try #require(loaded.tasks.first { $0.title == "Heimatlos" })
        #expect(orphan.columnID == nil)
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try repository.deleteProject(id: board.project.id)
        }
    }

    @Test("close sort orders are renormalized deterministically")
    @MainActor
    func closeSortOrdersAreRenormalized() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let first = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Erste",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let second = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Zweite",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        try collideSortOrders(firstID: first.id, secondID: second.id, in: repository.container)

        let moved = try repository.moveTask(id: second.id, toColumnID: board.columns[0].id, beforeTaskID: first.id)
        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        let columnTasks = loaded.tasks.filter { $0.columnID == board.columns[0].id }
        #expect(columnTasks.map(\.id) == [second.id, first.id])
        #expect(columnTasks.map(\.sortOrder) == [1, 2])
        #expect(moved.sortOrder == 1)
    }

    @Test("workspace repositories expose the board repository")
    @MainActor
    func workspaceRepositoriesExposeBoardRepository() throws {
        let container = try makeBoardContainer()
        let repositories = WorkspaceRepositories(container: container)
        let created = try repositories.board.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: germanDefaultColumns
        )
        #expect(try repositories.board.fetchProjects() == [created.project])
    }

    @Test("bootstrapping an empty project writes the three default columns once")
    @MainActor
    func bootstrapDefaultColumnsFillsAnEmptyProject() throws {
        let container = try makeBoardContainer()
        let context = ModelContext(container)
        let project = Project(title: "Leer", sortOrder: 1)
        context.insert(project)
        try context.save()
        let repository = BoardRepository(container: container)

        let filled = try repository.bootstrapDefaultColumns(
            projectID: project.id,
            titles: germanDefaultColumns
        )
        #expect(filled.columns.map(\.title) == ["Offen", "In Arbeit", "Erledigt"])
        #expect(filled.columns.map(\.role) == [.none, .none, .completion])

        let again = try repository.bootstrapDefaultColumns(
            projectID: project.id,
            titles: BoardDefaultColumnTitles(first: "A", second: "B", completion: "C")
        )
        #expect(again.columns.map(\.title) == ["Offen", "In Arbeit", "Erledigt"])
        #expect(again.columns.map(\.role) == [.none, .none, .completion])
    }

    @Test("a read-only session rejects writes and skips orphan repair")
    @MainActor
    func readOnlySessionBlocksWritesAndSkipsRepair() throws {
        let container = try makeBoardContainer()
        let gate = DynamicBoardMutationAvailability()
        let repository = BoardRepository(container: container, availability: gate)
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let context = ModelContext(container)
        let project = try #require(try fetchProject(id: board.project.id, in: context))
        context.insert(BoardTask(title: "Heimatlos", project: project, column: nil))
        try context.save()

        gate.current = .readOnly
        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        let orphan = try #require(loaded.tasks.first { $0.title == "Heimatlos" })
        #expect(orphan.columnID == nil)
        #expect(throws: BoardRepositoryError.readOnlySession) {
            try repository.createProject(title: "Neu", details: nil, columnTitles: germanDefaultColumns)
        }
        #expect(throws: BoardRepositoryError.readOnlySession) {
            try repository.bootstrapDefaultColumns(projectID: board.project.id, titles: germanDefaultColumns)
        }
    }

    @Test("loading a board without orphans does not save")
    @MainActor
    func fetchBoardWithoutOrphansDoesNotSave() throws {
        let container = try makeBoardContainer()
        var saveCount = 0
        let repository = BoardRepository(
            container: container,
            contextSaver: { context in
                saveCount += 1
                try context.save()
            }
        )
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let savesAfterCreate = saveCount
        let modifiedAt = board.project.modifiedAt

        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(saveCount == savesAfterCreate)
        #expect(loaded.project.modifiedAt == modifiedAt)
    }

    @Test("an empty task title is rejected without a random identifier")
    @MainActor
    func emptyTaskTitleIsRejected() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        #expect(throws: BoardRepositoryError.invalidTaskTitle) {
            try repository.createTask(
                projectID: board.project.id,
                columnID: board.columns[0].id,
                title: "   ",
                details: nil,
                priority: .none,
                dueOn: nil
            )
        }
    }

    @Test("workspace repositories honor a transfer lock")
    @MainActor
    func workspaceRepositoriesHonorTransferLock() throws {
        let container = try makeBoardContainer()
        let repositories = WorkspaceRepositories(
            container: container,
            availability: DynamicBoardMutationAvailability(current: .transferInProgress)
        )
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try repositories.board.createProject(
                title: "Projekt",
                details: nil,
                columnTitles: germanDefaultColumns
            )
        }
    }

    @Test("a created column appends with no completion role")
    @MainActor
    func createColumnAppendsWithoutCompletionRole() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)

        let created = try repository.createColumn(projectID: board.project.id, title: " Review ", role: .none)
        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))

        #expect(created.title == "Review")
        #expect(created.role == .none)
        #expect(created.sortOrder == 4)
        #expect(loaded.columns.map(\.title) == ["Offen", "In Arbeit", "Erledigt", "Review"])
        #expect(loaded.columns.map(\.role) == [.none, .none, .completion, .none])
    }

    @Test("creating a completion column demotes the previous one")
    @MainActor
    func createCompletionColumnDemotesThePrevious() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)

        let created = try repository.createColumn(projectID: board.project.id, title: "Fertig", role: .completion)
        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))

        #expect(created.role == .completion)
        #expect(loaded.columns.map(\.role) == [.none, .none, .none, .completion])
    }

    @Test("renaming a project trims the title and keeps its board")
    @MainActor
    func renameProjectTrimsTitle() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)

        let renamed = try repository.renameProject(id: board.project.id, title: "  Relaunch  ")
        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))

        #expect(renamed.title == "Relaunch")
        #expect(renamed.id == board.project.id)
        #expect(loaded.project.title == "Relaunch")
        #expect(loaded.columns.map(\.id) == board.columns.map(\.id))
        #expect(try repository.fetchProjects().map(\.title) == ["Relaunch"])
    }

    @Test("renaming a project rejects blank titles and unknown projects")
    @MainActor
    func renameProjectRejectsInvalidInput() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let unknown = UUID()

        #expect(throws: BoardRepositoryError.invalidProjectTitle) {
            try repository.renameProject(id: board.project.id, title: "   ")
        }
        #expect(throws: BoardRepositoryError.projectNotFound(unknown)) {
            try repository.renameProject(id: unknown, title: "Relaunch")
        }
        #expect(try repository.fetchProjects().map(\.title) == ["Projekt"])
    }

    @Test("renaming a column trims the title")
    @MainActor
    func renameColumnTrimsTitle() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)

        let renamed = try repository.renameColumn(id: board.columns[0].id, title: "  Backlog  ")
        #expect(renamed.title == "Backlog")
        #expect(throws: BoardRepositoryError.invalidColumnTitle) {
            try repository.renameColumn(id: board.columns[1].id, title: "   ")
        }
    }

    @Test("marking a column as completion demotes the previous completion column")
    @MainActor
    func setColumnRolePromotesTheChosenCompletion() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)

        let promoted = try repository.setColumnRole(id: board.columns[0].id, role: .completion)
        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))

        #expect(promoted.role == .completion)
        #expect(loaded.columns.map(\.role) == [.completion, .none, .none])
    }

    @Test("clearing the completion role leaves a valid board without a done column")
    @MainActor
    func setColumnRoleCanClearCompletion() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)

        let cleared = try repository.setColumnRole(id: board.columns[2].id, role: .none)
        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))

        #expect(cleared.role == .none)
        #expect(loaded.columns.map(\.role) == [.none, .none, .none])
    }

    @Test("deleting a column reassigns its tasks and applies completion automagic")
    @MainActor
    func deleteColumnReassignsTasks() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_500)
        let repository = try makeBoardRepository(now: { now })
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        try repository.deleteColumn(id: board.columns[0].id, reassignTasksTo: board.columns[2].id)
        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))

        #expect(loaded.columns.map(\.id) == [board.columns[1].id, board.columns[2].id])
        let moved = try #require(loaded.tasks.first { $0.id == task.id })
        #expect(moved.columnID == board.columns[2].id)
        #expect(moved.completedAt == now)
    }

    @Test("deleting a column with tasks requires a destination")
    @MainActor
    func deleteColumnWithTasksRequiresDestination() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        _ = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        #expect(throws: BoardRepositoryError.columnDestinationRequired) {
            try repository.deleteColumn(id: board.columns[0].id, reassignTasksTo: nil)
        }
        #expect(throws: BoardRepositoryError.columnDestinationRequired) {
            try repository.deleteColumn(id: board.columns[0].id, reassignTasksTo: board.columns[0].id)
        }
    }

    @Test("an empty last column can be deleted")
    @MainActor
    func emptyLastColumnCanBeDeleted() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)
        try repository.deleteColumn(id: board.columns[0].id, reassignTasksTo: nil)
        try repository.deleteColumn(id: board.columns[1].id, reassignTasksTo: nil)
        try repository.deleteColumn(id: board.columns[2].id, reassignTasksTo: nil)

        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(loaded.columns.isEmpty)
        #expect(loaded.tasks.isEmpty)
    }

    @Test("moving a column reorders it among siblings")
    @MainActor
    func moveColumnReordersSiblings() throws {
        let repository = try makeBoardRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: germanDefaultColumns)

        let moved = try repository.moveColumn(id: board.columns[2].id, beforeColumnID: board.columns[0].id)
        let loaded = try #require(try repository.fetchBoard(projectID: board.project.id))

        #expect(loaded.columns.map(\.id) == [board.columns[2].id, board.columns[0].id, board.columns[1].id])
        #expect(moved.sortOrder < loaded.columns[1].sortOrder)
    }

    @Test("a destination in another project is rejected")
    @MainActor
    func deleteColumnRejectsForeignDestination() throws {
        let repository = try makeBoardRepository()
        let first = try repository.createProject(title: "Alpha", details: nil, columnTitles: germanDefaultColumns)
        let second = try repository.createProject(title: "Beta", details: nil, columnTitles: germanDefaultColumns)
        _ = try repository.createTask(
            projectID: first.project.id,
            columnID: first.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        #expect(throws: BoardRepositoryError.columnProjectMismatch(columnID: second.columns[0].id)) {
            try repository.deleteColumn(id: first.columns[0].id, reassignTasksTo: second.columns[0].id)
        }
    }

    @Test("column mutations honor a transfer lock")
    @MainActor
    func columnMutationsHonorTransferLock() throws {
        let container = try makeBoardContainer()
        let repositories = WorkspaceRepositories(
            container: container,
            availability: DynamicBoardMutationAvailability(current: .transferInProgress)
        )
        let unknown = UUID()
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try repositories.board.createColumn(projectID: unknown, title: "Review", role: .none)
        }
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try repositories.board.renameProject(id: unknown, title: "Relaunch")
        }
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try repositories.board.renameColumn(id: unknown, title: "Review")
        }
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try repositories.board.setColumnRole(id: unknown, role: .completion)
        }
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try repositories.board.moveColumn(id: unknown, beforeColumnID: nil)
        }
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try repositories.board.deleteColumn(id: unknown, reassignTasksTo: nil)
        }
    }
}

private let germanDefaultColumns = BoardDefaultColumnTitles(
    first: "Offen",
    second: "In Arbeit",
    completion: "Erledigt"
)

@MainActor
private func makeBoardRepository(
    now: @escaping () -> Date = { Date(timeIntervalSince1970: 1_700_000_000) },
    calendar: Calendar = Calendar(identifier: .gregorian)
) throws -> BoardRepository {
    BoardRepository(container: try makeBoardContainer(), now: now, calendar: calendar)
}

@MainActor
private func makeBoardContainer() throws -> ModelContainer {
    try WorkspaceStoreFactory(
        locations: WorkspaceStoreLocations(rootDirectory: FileManager.default.temporaryDirectory)
    ).makeInMemoryContainer()
}

@MainActor
private func fetchProject(id: UUID, in context: ModelContext) throws -> Project? {
    var descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
}

@MainActor
private func fetchColumn(id: UUID, in context: ModelContext) throws -> BoardColumn? {
    var descriptor = FetchDescriptor<BoardColumn>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
}

@MainActor
private func fetchTask(id: UUID, in context: ModelContext) throws -> BoardTask? {
    var descriptor = FetchDescriptor<BoardTask>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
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

@MainActor
private func removeNonCompletionColumns(projectID: UUID, in container: ModelContainer) throws {
    let context = ModelContext(container)
    let columns = try context.fetch(FetchDescriptor<BoardColumn>())
    for column in columns where column.project?.id == projectID && column.resolvedRole != .completion {
        context.delete(column)
    }
    try context.save()
}

@MainActor
private func collideSortOrders(firstID: UUID, secondID: UUID, in container: ModelContainer) throws {
    let context = ModelContext(container)
    let first = try #require(try fetchTask(id: firstID, in: context))
    let second = try #require(try fetchTask(id: secondID, in: context))
    first.sortOrder = 1
    second.sortOrder = 1 + 1e-12
    try context.save()
}

@MainActor
private func insertTaskGraph(taskID: UUID, into container: ModelContainer) throws {
    let context = ModelContext(container)
    let task = try #require(try fetchTask(id: taskID, in: context))
    let tag = BoardifyCore.Tag(name: "Wichtig", colorValue: "orange")
    context.insert(tag)
    context.insert(Subtask(title: "Schritt", task: task))
    context.insert(TaskTag(task: task, tag: tag))
    context.insert(BoardifyCore.Attachment(fileName: "karte.txt", task: task))
    try context.save()
}

@MainActor
private func insertProjectGraph(projectID: UUID, taskID: UUID, into container: ModelContainer) throws {
    let context = ModelContext(container)
    let project = try #require(try fetchProject(id: projectID, in: context))
    let task = try #require(try fetchTask(id: taskID, in: context))
    let tag = BoardifyCore.Tag(name: "Wichtig", colorValue: "orange")
    context.insert(tag)
    context.insert(Subtask(title: "Schritt", task: task))
    context.insert(TaskTag(task: task, tag: tag))
    let note = Note(title: "Notiz", project: project)
    context.insert(note)
    context.insert(BoardifyCore.Attachment(fileName: "notiz.txt", note: note))
    context.insert(CalendarEvent(title: "Termin", startsAt: .now, endsAt: .now, project: project))
    context.insert(BoardifyCore.Attachment(fileName: "projekt.txt", project: project))
    context.insert(BoardifyCore.Attachment(fileName: "karte.txt", task: task))
    try context.save()
}
