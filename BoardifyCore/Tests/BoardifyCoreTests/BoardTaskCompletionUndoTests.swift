import Foundation
import Testing
@testable import BoardifyCore

struct BoardTaskCompletionUndoTests {
    @Test("undoing an unchanged completion returns the task to its original column and position")
    @MainActor
    func undoRestoresColumnAndOrder() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let inProgress = try #require(graph.columns.first { $0.title == "In Arbeit" })
        let first = try harness.createTask(graph, column: inProgress, title: "Eins")
        let second = try harness.createTask(graph, column: inProgress, title: "Zwei")
        let before = try harness.task(first.id, in: graph)

        let receipt = try harness.board.completeTask(id: first.id)
        let restored = try harness.board.undoTaskCompletion(receipt)

        #expect(restored.completedAt == nil)
        #expect(restored.columnID == inProgress.id)
        #expect(restored.sortOrder == before.sortOrder)
        let order = try #require(try harness.board.fetchBoard(projectID: graph.project.id))
            .tasks.filter { $0.columnID == inProgress.id }
            .sorted { $0.sortOrder < $1.sortOrder }
            .map(\.id)
        #expect(order == [first.id, second.id])
    }

    @Test("undo is refused when the task was moved after completing and keeps the move")
    @MainActor
    func undoConflictsAfterMove() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let open = try #require(graph.columns.first { $0.title == "Offen" })
        let inProgress = try #require(graph.columns.first { $0.title == "In Arbeit" })
        let task = try harness.createTask(graph, column: inProgress, title: "Eins")
        let receipt = try harness.board.completeTask(id: task.id)
        _ = try harness.board.setTaskCompleted(id: task.id, isCompleted: false)
        _ = try harness.board.moveTask(id: task.id, toColumnID: open.id, beforeTaskID: nil)
        let afterMove = try harness.task(task.id, in: graph)

        #expect(throws: BoardRepositoryError.completionUndoConflict(task.id)) {
            try harness.board.undoTaskCompletion(receipt)
        }
        let current = try harness.task(task.id, in: graph)
        #expect(current == afterMove)
    }

    @Test("undo is refused when the task was reopened on the board after completing")
    @MainActor
    func undoConflictsAfterReopen() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let inProgress = try #require(graph.columns.first { $0.title == "In Arbeit" })
        let task = try harness.createTask(graph, column: inProgress, title: "Eins")
        let receipt = try harness.board.completeTask(id: task.id)
        _ = try harness.board.setTaskCompleted(id: task.id, isCompleted: false)
        let reopened = try harness.task(task.id, in: graph)

        #expect(throws: BoardRepositoryError.completionUndoConflict(task.id)) {
            try harness.board.undoTaskCompletion(receipt)
        }
        #expect(try harness.task(task.id, in: graph) == reopened)
    }

    @Test("undo of a deleted task reports it missing and does not recreate it")
    @MainActor
    func undoAfterDeleteDoesNotRecreate() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let open = try #require(graph.columns.first { $0.title == "Offen" })
        let task = try harness.createTask(graph, column: open, title: "Eins")
        let receipt = try harness.board.completeTask(id: task.id)
        try harness.board.deleteTask(id: task.id)

        #expect(throws: BoardRepositoryError.taskNotFound(task.id)) {
            try harness.board.undoTaskCompletion(receipt)
        }
        #expect(try harness.board.fetchBoard(projectID: graph.project.id)?.tasks.contains { $0.id == task.id } == false)
    }

    @Test("an unchanged completion whose original column is gone reopens in the first open column")
    @MainActor
    func undoFallsBackWhenColumnDeleted() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let open = try #require(graph.columns.first { $0.title == "Offen" })
        let inProgress = try #require(graph.columns.first { $0.title == "In Arbeit" })
        let task = try harness.createTask(graph, column: inProgress, title: "Eins")
        let receipt = try harness.board.completeTask(id: task.id)
        try harness.board.deleteColumn(id: inProgress.id, reassignTasksTo: nil)

        let restored = try harness.board.undoTaskCompletion(receipt)

        #expect(restored.completedAt == nil)
        #expect(restored.columnID == open.id)
    }
}

extension BoardSessionTestHarness {
    func createTask(_ graph: BoardGraphValue, column: BoardColumnValue, title: String) throws -> WorkspaceTaskValue {
        try board.createTask(projectID: graph.project.id, columnID: column.id, title: title, details: nil, priority: .none, dueOn: nil)
    }

    func task(_ id: UUID, in graph: BoardGraphValue) throws -> WorkspaceTaskValue {
        try #require(try board.fetchBoard(projectID: graph.project.id)?.tasks.first { $0.id == id })
    }
}

extension BoardTaskCompletionUndoTests {
    @Test("completing an already completed task fails without a receipt and changes nothing")
    @MainActor
    func completeRefusesAlreadyCompletedTask() throws {
        let harness = try BoardSessionTestHarness()
        let graph = try harness.createProject(title: "Alpha")
        let open = try #require(graph.columns.first { $0.title == "Offen" })
        let task = try harness.createTask(graph, column: open, title: "Eins")
        _ = try harness.board.setTaskCompleted(id: task.id, isCompleted: true)
        let completedElsewhere = try harness.task(task.id, in: graph)

        #expect(throws: BoardRepositoryError.taskAlreadyCompleted(task.id)) {
            try harness.board.completeTask(id: task.id)
        }
        #expect(try harness.task(task.id, in: graph) == completedElsewhere)
    }
}
