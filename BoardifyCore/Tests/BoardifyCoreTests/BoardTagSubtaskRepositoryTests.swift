import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct BoardTagSubtaskRepositoryTests {
    @Test("creating a tag persists trimmed name and palette color on the board graph")
    @MainActor
    func createTagPersistsOnBoardGraph() throws {
        let repository = try makeTagSubtaskRepository()
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: tagSubtaskDefaultColumns
        )

        let tag = try repository.createTag(name: "  Wichtig ", colorValue: BoardTagColor.orange.rawValue)
        #expect(tag.name == "Wichtig")
        #expect(tag.colorValue == BoardTagColor.orange.rawValue)

        let reloaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(reloaded.tags == [tag])
        #expect(reloaded.taskTags.isEmpty)
        #expect(reloaded.subtasks.isEmpty)
    }

    @Test("invalid tag names and unknown colors are rejected")
    @MainActor
    func invalidTagInputIsRejected() throws {
        let repository = try makeTagSubtaskRepository()
        #expect(throws: BoardRepositoryError.invalidTagName) {
            try repository.createTag(name: "   ", colorValue: BoardTagColor.blue.rawValue)
        }
        #expect(throws: BoardRepositoryError.invalidTagColor) {
            try repository.createTag(name: "Wichtig", colorValue: "neon")
        }
    }

    @Test("a note takes and loses a tag; assigning twice keeps one assignment")
    @MainActor
    func noteTagAssignment() throws {
        let repository = try makeTagSubtaskRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: tagSubtaskDefaultColumns)
        let other = try repository.createProject(title: "Anderes", details: nil, columnTitles: tagSubtaskDefaultColumns)
        let note = try repository.createNote(projectID: board.project.id, title: "Notiz", markdown: "")
        let foreign = try repository.createNote(projectID: other.project.id, title: "Fremd", markdown: "")
        let launch = try repository.createTag(name: "launch", colorValue: BoardTagColor.orange.rawValue)
        let alpha = try repository.createTag(name: "alpha", colorValue: BoardTagColor.blue.rawValue)

        let first = try repository.assignTag(noteID: note.id, tagID: launch.id)
        let again = try repository.assignTag(noteID: note.id, tagID: launch.id)
        _ = try repository.assignTag(noteID: foreign.id, tagID: alpha.id)

        #expect(first == again)
        let listing = try repository.fetchNoteTags(projectID: board.project.id)
        #expect(listing.tags.map(\.name) == ["alpha", "launch"])
        #expect(listing.noteTags.map(\.id) == [first.id])
        #expect(listing.tags(for: note.id) == [launch])
        #expect(listing.tags(for: foreign.id).isEmpty)

        try repository.unassignTag(noteID: note.id, tagID: launch.id)
        try repository.unassignTag(noteID: note.id, tagID: launch.id)
        #expect(try repository.fetchNoteTags(projectID: board.project.id).noteTags.isEmpty)
        #expect(try repository.fetchNoteTags(projectID: other.project.id).tags(for: foreign.id) == [alpha])

        let missing = UUID()
        #expect(throws: BoardRepositoryError.noteNotFound(missing)) {
            try repository.assignTag(noteID: missing, tagID: launch.id)
        }
        #expect(throws: BoardRepositoryError.tagNotFound(missing)) {
            try repository.assignTag(noteID: note.id, tagID: missing)
        }
    }

    @Test("a tag change counts as a change of the note; assigning the same tag again does not")
    @MainActor
    func noteTagChangeUpdatesModificationDate() throws {
        let clock = TagTestClock()
        let repository = BoardRepository(container: try makeTagSubtaskContainer(), now: { clock.now })
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: tagSubtaskDefaultColumns)
        let older = try repository.createNote(projectID: board.project.id, title: "Älter", markdown: "")
        clock.advance()
        let newer = try repository.createNote(projectID: board.project.id, title: "Neuer", markdown: "")
        let tag = try repository.createTag(name: "launch", colorValue: BoardTagColor.orange.rawValue)
        func note(_ id: UUID) throws -> NoteValue { try #require(try repository.fetchNote(id: id)) }
        func project() throws -> ProjectValue { try #require(try repository.fetchBoard(projectID: board.project.id)).project }
        #expect(try repository.fetchNotes(projectID: board.project.id).map(\.id) == [newer.id, older.id])

        clock.advance()
        let assignedAt = clock.now
        _ = try repository.assignTag(noteID: older.id, tagID: tag.id)
        #expect(try note(older.id).modifiedAt == assignedAt)
        #expect(try project().modifiedAt == assignedAt)
        #expect(try repository.fetchNotes(projectID: board.project.id).map(\.id) == [older.id, newer.id])

        // Nothing changes, so the date stays.
        clock.advance()
        _ = try repository.assignTag(noteID: older.id, tagID: tag.id)
        try repository.unassignTag(noteID: newer.id, tagID: tag.id)
        #expect(try note(older.id).modifiedAt == assignedAt)
        #expect(try note(newer.id).modifiedAt == newer.modifiedAt)
        #expect(try project().modifiedAt == assignedAt)

        clock.advance()
        try repository.unassignTag(noteID: older.id, tagID: tag.id)
        #expect(try note(older.id).modifiedAt == clock.now)

        clock.advance()
        _ = try repository.createTag(name: "presse", colorValue: BoardTagColor.blue.rawValue, assigningToNote: newer.id)
        #expect(try note(newer.id).modifiedAt == clock.now)
        #expect(try project().modifiedAt == clock.now)
    }

    @Test("creating a tag for a note stores both or neither")
    @MainActor
    func createTagAssigningToNoteIsAllOrNothing() throws {
        let repository = try makeTagSubtaskRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: tagSubtaskDefaultColumns)
        let note = try repository.createNote(projectID: board.project.id, title: "Notiz", markdown: "")

        let tag = try repository.createTag(name: " presse ", colorValue: BoardTagColor.blue.rawValue, assigningToNote: note.id)
        #expect(tag.name == "presse")
        #expect(try repository.fetchNoteTags(projectID: board.project.id).tags(for: note.id) == [tag])

        let missing = UUID()
        #expect(throws: BoardRepositoryError.noteNotFound(missing)) {
            try repository.createTag(name: "verwaist", colorValue: BoardTagColor.blue.rawValue, assigningToNote: missing)
        }
        #expect(throws: BoardRepositoryError.invalidTagName) {
            try repository.createTag(name: "  ", colorValue: BoardTagColor.blue.rawValue, assigningToNote: note.id)
        }
        #expect(try repository.fetchNoteTags(projectID: board.project.id).tags == [tag])
    }

    @Test("deleting a tag, a note or a project leaves no note tag behind")
    @MainActor
    func deletionsRemoveNoteTags() throws {
        let container = try makeTagSubtaskContainer()
        let repository = BoardRepository(container: container)
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: tagSubtaskDefaultColumns)
        let task = try repository.createTask(projectID: board.project.id, columnID: board.columns[0].id, title: "Aufgabe", details: nil, priority: .none, dueOn: nil)
        func noteTagCount() throws -> Int { try ModelContext(container).fetchCount(FetchDescriptor<NoteTag>()) }
        func note(_ title: String, tagged tags: [TagValue]) throws -> NoteValue {
            let note = try repository.createNote(projectID: board.project.id, title: title, markdown: "")
            for tag in tags { _ = try repository.assignTag(noteID: note.id, tagID: tag.id) }
            return note
        }
        let shared = try repository.createTag(name: "geteilt", colorValue: BoardTagColor.orange.rawValue)
        let kept = try repository.createTag(name: "bleibt", colorValue: BoardTagColor.blue.rawValue)
        _ = try repository.assignTag(taskID: task.id, tagID: shared.id)
        let first = try note("Eins", tagged: [shared, kept])
        _ = try note("Zwei", tagged: [kept])
        #expect(try noteTagCount() == 3)

        // The tag goes from the task and the note; the other tag stays on both notes.
        try repository.deleteTag(id: shared.id)
        #expect(try noteTagCount() == 2)
        #expect(try #require(try repository.fetchBoard(projectID: board.project.id)).taskTags.isEmpty)

        try repository.deleteNote(id: first.id)
        #expect(try noteTagCount() == 1)

        try repository.deleteProject(id: board.project.id)
        #expect(try noteTagCount() == 0)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<BoardifySchemaV1_2.Tag>()) == 1)
    }

    @Test("creating a tag for a task stores the tag and its assignment together")
    @MainActor
    func createTagAssigningToTask() throws {
        let repository = try makeTagSubtaskRepository()
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: tagSubtaskDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        let tag = try repository.createTag(name: " launch ", colorValue: BoardTagColor.blue.rawValue, assigningTo: task.id)

        let reloaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(tag.name == "launch")
        #expect(reloaded.tags == [tag])
        #expect(reloaded.taskTags.map(\.tagID) == [tag.id])
        #expect(reloaded.taskTags.map(\.taskID) == [task.id])
    }

    @Test("creating a tag for a missing task or with a failed save leaves no tag behind")
    @MainActor
    func createTagAssigningToTaskIsAllOrNothing() throws {
        var failsSave = false
        let repository = BoardRepository(
            container: try makeTagSubtaskContainer(),
            contextSaver: { context in
                if failsSave { throw TagAssignmentTestError.saveFailed }
                try context.save()
            }
        )
        let board = try repository.createProject(title: "Projekt", details: nil, columnTitles: tagSubtaskDefaultColumns)
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let missing = UUID()

        #expect(throws: BoardRepositoryError.taskNotFound(missing)) {
            try repository.createTag(name: "launch", colorValue: BoardTagColor.blue.rawValue, assigningTo: missing)
        }
        failsSave = true
        #expect(throws: TagAssignmentTestError.saveFailed) {
            try repository.createTag(name: "launch", colorValue: BoardTagColor.blue.rawValue, assigningTo: task.id)
        }
        failsSave = false

        let reloaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(reloaded.tags.isEmpty)
        #expect(reloaded.taskTags.isEmpty)
    }

    @Test("assigning and unassigning a tag updates taskTags without duplicating")
    @MainActor
    func assignAndUnassignTagIsIdempotent() throws {
        let repository = try makeTagSubtaskRepository()
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: tagSubtaskDefaultColumns
        )
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let tag = try repository.createTag(name: "Kunde", colorValue: BoardTagColor.blue.rawValue)

        let first = try repository.assignTag(taskID: task.id, tagID: tag.id)
        let second = try repository.assignTag(taskID: task.id, tagID: tag.id)
        #expect(first.id == second.id)

        let assigned = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(assigned.taskTags.map(\.tagID) == [tag.id])
        #expect(assigned.taskTags.map(\.taskID) == [task.id])

        try repository.unassignTag(taskID: task.id, tagID: tag.id)
        try repository.unassignTag(taskID: task.id, tagID: tag.id)

        let cleared = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(cleared.taskTags.isEmpty)
        #expect(cleared.tags == [tag])
    }

    @Test("deleting a tag removes its assignments but keeps the task")
    @MainActor
    func deleteTagRemovesAssignments() throws {
        let repository = try makeTagSubtaskRepository()
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: tagSubtaskDefaultColumns
        )
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let tag = try repository.createTag(name: "Dringend", colorValue: BoardTagColor.red.rawValue)
        _ = try repository.assignTag(taskID: task.id, tagID: tag.id)

        try repository.deleteTag(id: tag.id)

        let reloaded = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(reloaded.tags.isEmpty)
        #expect(reloaded.taskTags.isEmpty)
        #expect(reloaded.tasks.map(\.id) == [task.id])
    }

    @Test("updating a tag renames and recolors it across the workspace")
    @MainActor
    func updateTagRenamesAndRecolors() throws {
        let repository = try makeTagSubtaskRepository()
        _ = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: tagSubtaskDefaultColumns
        )
        let tag = try repository.createTag(name: "Alt", colorValue: BoardTagColor.gray.rawValue)

        let updated = try repository.updateTag(
            id: tag.id,
            name: " Neu ",
            colorValue: BoardTagColor.green.rawValue
        )
        #expect(updated.name == "Neu")
        #expect(updated.colorValue == BoardTagColor.green.rawValue)
    }

    @Test("subtasks append, toggle, rename, reorder, and delete on their task")
    @MainActor
    func subtaskLifecycle() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var current = now
        let repository = try makeTagSubtaskRepository(now: { current })
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: tagSubtaskDefaultColumns
        )
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )

        let first = try repository.createSubtask(taskID: task.id, title: " Erster Schritt ")
        current = Date(timeIntervalSince1970: 1_700_000_100)
        let second = try repository.createSubtask(taskID: task.id, title: "Zweiter Schritt")
        #expect(first.title == "Erster Schritt")
        #expect(first.isCompleted == false)
        #expect(first.sortOrder == 1)
        #expect(second.sortOrder == 2)

        current = Date(timeIntervalSince1970: 1_700_000_200)
        let completed = try repository.setSubtaskCompleted(id: first.id, isCompleted: true)
        #expect(completed.isCompleted)
        #expect(completed.modifiedAt == current)

        let renamed = try repository.renameSubtask(id: second.id, title: "  Umbenannt ")
        #expect(renamed.title == "Umbenannt")

        let moved = try repository.moveSubtask(id: second.id, beforeSubtaskID: first.id)
        #expect(moved.id == second.id)

        let ordered = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(ordered.subtasks.map(\.id) == [second.id, first.id])

        try repository.deleteSubtask(id: first.id)
        let remaining = try #require(try repository.fetchBoard(projectID: board.project.id))
        #expect(remaining.subtasks.map(\.id) == [second.id])
    }

    @Test("moving a subtask before a sibling from another task is rejected")
    @MainActor
    func moveSubtaskRejectsForeignSibling() throws {
        let repository = try makeTagSubtaskRepository()
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: tagSubtaskDefaultColumns
        )
        let firstTask = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte A",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let secondTask = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte B",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        let first = try repository.createSubtask(taskID: firstTask.id, title: "A")
        let foreign = try repository.createSubtask(taskID: secondTask.id, title: "B")
        #expect(throws: BoardRepositoryError.subtaskNotFound(foreign.id)) {
            try repository.moveSubtask(id: first.id, beforeSubtaskID: foreign.id)
        }
    }

    @Test("invalid subtask titles are rejected")
    @MainActor
    func invalidSubtaskTitleIsRejected() throws {
        let repository = try makeTagSubtaskRepository()
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: tagSubtaskDefaultColumns
        )
        let task = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )
        #expect(throws: BoardRepositoryError.invalidSubtaskTitle) {
            try repository.createSubtask(taskID: task.id, title: "  ")
        }
    }

    @Test("transfer lock blocks tag and subtask mutations")
    @MainActor
    func transferLockBlocksTagAndSubtaskMutations() throws {
        let availability = DynamicBoardMutationAvailability(current: .transferInProgress)
        let repository = BoardRepository(
            container: try makeTagSubtaskContainer(),
            availability: availability
        )
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try repository.createTag(name: "Tag", colorValue: BoardTagColor.orange.rawValue)
        }
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try repository.createSubtask(taskID: UUID(), title: "Schritt")
        }
    }
}

private let tagSubtaskDefaultColumns = BoardDefaultColumnTitles(
    first: "Offen",
    second: "In Arbeit",
    completion: "Erledigt"
)

@MainActor
private func makeTagSubtaskRepository(
    now: @escaping () -> Date = { Date(timeIntervalSince1970: 1_700_000_000) }
) throws -> BoardRepository {
    BoardRepository(container: try makeTagSubtaskContainer(), now: now)
}

@MainActor
private func makeTagSubtaskContainer() throws -> ModelContainer {
    try WorkspaceStoreFactory(
        locations: WorkspaceStoreLocations(rootDirectory: FileManager.default.temporaryDirectory)
    ).makeInMemoryContainer()
}

private enum TagAssignmentTestError: Error, Equatable {
    case saveFailed
}

private final class TagTestClock: @unchecked Sendable {
    private(set) var now = Date(timeIntervalSince1970: 1_800_000_000)

    func advance() {
        now = now.addingTimeInterval(60)
    }
}
