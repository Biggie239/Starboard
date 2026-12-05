import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct WorkspaceSnapshotWriterTests {
    @Test("writes an unordered complete workspace snapshot with every field, relation, and attachment byte")
    @MainActor
    func completeSnapshotRoundTrip() throws {
        let container = try makeWriterContainer()
        let input = makeCompleteWriterSnapshot()
        let unordered = WorkspaceSnapshot(
            projects: input.projects.reversed(), boardColumns: input.boardColumns.reversed(), tasks: input.tasks.reversed(),
            subtasks: input.subtasks.reversed(), tags: input.tags.reversed(), taskTags: input.taskTags.reversed(),
            noteTags: input.noteTags.reversed(),
            notes: input.notes.reversed(), calendarEvents: input.calendarEvents.reversed(), attachments: input.attachments.reversed()
        )

        try WorkspaceSnapshotWriter(container: container).writeToEmptyWorkspace(unordered)

        #expect(try WorkspaceSnapshotRepository(container: container).read() == input)
    }

    @Test("rejects populated targets with their exact summary without changing them")
    @MainActor
    func populatedTargetIsRejectedWithoutMutation() throws {
        let container = try makeWriterContainer()
        let existing = makeCompleteWriterSnapshot()
        try WorkspaceSnapshotWriter(container: container).writeToEmptyWorkspace(existing)
        let replacement = makeCompleteWriterSnapshot()
        let expectedSummary = WorkspaceContentSummary(snapshot: existing)

        #expect(throws: WorkspaceSnapshotWriterError.targetNotEmpty(expectedSummary)) {
            try WorkspaceSnapshotWriter(container: container).writeToEmptyWorkspace(replacement)
        }
        #expect(try WorkspaceSnapshotRepository(container: container).read() == existing)
    }

    @Test("rejects populated targets with duplicate IDs by their exact content summary")
    @MainActor
    func duplicateIDsInTargetStillProduceTargetNotEmpty() throws {
        let container = try makeWriterContainer()
        let context = ModelContext(container)
        let duplicateID = writerID(30)
        context.insert(Project(id: duplicateID, title: "Erstes Zielprojekt"))
        context.insert(Project(id: duplicateID, title: "Zweites Zielprojekt"))
        context.insert(Tag(id: writerID(31), name: "Ziel-Tag", colorValue: "#000000"))
        try context.save()
        let expectedSummary = WorkspaceContentSummary(
            projects: 2,
            boardColumns: 0,
            tasks: 0,
            subtasks: 0,
            tags: 1,
            taskTags: 0,
            noteTags: 0,
            notes: 0,
            calendarEvents: 0,
            attachments: 0
        )
        var saveCount = 0
        let writer = WorkspaceSnapshotWriter(container: container) { context, block in
            try block()
            saveCount += 1
            try context.save()
        }

        #expect(throws: WorkspaceSnapshotWriterError.targetNotEmpty(expectedSummary)) {
            try writer.writeToEmptyWorkspace(makeCompleteWriterSnapshot())
        }
        #expect(saveCount == 0)
        #expect(try context.fetch(FetchDescriptor<Project>()).map(\.title).sorted() == ["Erstes Zielprojekt", "Zweites Zielprojekt"])
        #expect(try context.fetch(FetchDescriptor<BoardifyCore.Tag>()).map(\.name) == ["Ziel-Tag"])
    }

    @Test("rejects duplicate and dangling snapshots before inserts or saves")
    @MainActor
    func invalidSnapshotsAreRejectedBeforeMutation() throws {
        let complete = makeCompleteWriterSnapshot()
        let duplicate = WorkspaceSnapshot(
            projects: complete.projects + complete.projects, boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: []
        )
        let dangling = WorkspaceSnapshot(
            projects: [], boardColumns: [complete.boardColumns[0]], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: []
        )
        let cases: [(WorkspaceSnapshot, WorkspaceSnapshotRepositoryError)] = [
            (duplicate, .duplicateID(entity: .project, id: complete.projects[0].id)),
            (dangling, .danglingRelation(sourceEntity: .boardColumn, sourceID: complete.boardColumns[0].id, relation: .project, targetEntity: .project, targetID: try #require(complete.boardColumns[0].projectID)))
        ]

        for (snapshot, error) in cases {
            let container = try makeWriterContainer()
            var saveCount = 0
            let writer = WorkspaceSnapshotWriter(container: container) { context, block in
                try block()
                saveCount += 1
                try context.save()
            }
            #expect(throws: error) { try writer.writeToEmptyWorkspace(snapshot) }
            #expect(saveCount == 0)
            #expect(try WorkspaceSnapshotRepository(container: container).read() == emptyWriterSnapshot)
        }
    }

    @Test("uses exactly one explicit save for a successful copy")
    @MainActor
    func successfulCopySavesExactlyOnce() throws {
        let container = try makeWriterContainer()
        var saveCount = 0
        let writer = WorkspaceSnapshotWriter(container: container) { context, block in
            try block()
            saveCount += 1
            try context.save()
        }

        try writer.writeToEmptyWorkspace(makeCompleteWriterSnapshot())

        #expect(saveCount == 1)
    }

    @Test("compensates its graph when a concurrent target mutation wins between the empty check and save")
    @MainActor
    func concurrentTargetMutationIsCompensated() throws {
        let container = try makeWriterContainer()
        let input = makeCompleteWriterSnapshot()
        let concurrentProject = ProjectValue(
            id: writerID(250),
            title: "Concurrent",
            details: nil,
            sortOrder: 1,
            isArchived: false,
            createdAt: Date(timeIntervalSince1970: 300),
            modifiedAt: Date(timeIntervalSince1970: 300)
        )
        let expectedSnapshot = WorkspaceSnapshot(
            projects: [concurrentProject], boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: []
        )
        let expectedSummary = WorkspaceContentSummary(snapshot: WorkspaceSnapshot(
            projects: input.projects + [concurrentProject], boardColumns: input.boardColumns,
            tasks: input.tasks, subtasks: input.subtasks, tags: input.tags,
            taskTags: input.taskTags, noteTags: input.noteTags, notes: input.notes,
            calendarEvents: input.calendarEvents, attachments: input.attachments
        ))
        let writer = WorkspaceSnapshotWriter(container: container) { context, block in
            try block()
            let concurrentContext = ModelContext(container)
            concurrentContext.insert(Project(
                id: concurrentProject.id,
                title: concurrentProject.title,
                sortOrder: concurrentProject.sortOrder,
                isArchived: concurrentProject.isArchived,
                createdAt: concurrentProject.createdAt,
                modifiedAt: concurrentProject.modifiedAt
            ))
            try concurrentContext.save()
            try context.save()
        }

        #expect(throws: WorkspaceSnapshotWriterError.targetChangedDuringWrite(expectedSummary)) {
            try writer.writeToEmptyWorkspace(input)
        }
        #expect(try WorkspaceSnapshotRepository(container: container).read() == expectedSnapshot)
    }

    @Test("compensates its graph when a duplicate concurrent ID makes post-write validation fail")
    @MainActor
    func postWriteValidationFailureIsCompensated() throws {
        let container = try makeWriterContainer()
        let input = makeCompleteWriterSnapshot()
        let duplicateProjectID = try #require(input.projects.first?.id)
        let concurrentProject = ProjectValue(
            id: duplicateProjectID,
            title: "Concurrent duplicate",
            details: "Must survive compensation",
            sortOrder: 250,
            isArchived: true,
            createdAt: Date(timeIntervalSince1970: 300),
            modifiedAt: Date(timeIntervalSince1970: 400)
        )
        let expectedSnapshot = WorkspaceSnapshot(
            projects: [concurrentProject], boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: []
        )
        let expectedError = WorkspaceSnapshotRepositoryError.duplicateID(entity: .project, id: duplicateProjectID)
        let writer = WorkspaceSnapshotWriter(container: container) { context, block in
            try block()
            let concurrentContext = ModelContext(container)
            concurrentContext.insert(Project(
                id: concurrentProject.id,
                title: concurrentProject.title,
                details: concurrentProject.details,
                sortOrder: concurrentProject.sortOrder,
                isArchived: concurrentProject.isArchived,
                createdAt: concurrentProject.createdAt,
                modifiedAt: concurrentProject.modifiedAt
            ))
            try concurrentContext.save()
            try context.save()
        }

        #expect(throws: expectedError) {
            try writer.writeToEmptyWorkspace(input)
        }

        #expect(try WorkspaceSnapshotRepository(container: container).read() == expectedSnapshot)
    }

    @Test("uses one save and rolls back with the identical save error")
    @MainActor
    func saveFailureRollsBackAndPreservesErrorIdentity() throws {
        let container = try makeWriterContainer()
        let expectedError = WriterIdentityError()
        var saveCount = 0
        var failedContext: ModelContext?
        let writer = WorkspaceSnapshotWriter(container: container) { context, block in
            try block()
            saveCount += 1
            failedContext = context
            throw expectedError
        }

        do {
            try writer.writeToEmptyWorkspace(makeCompleteWriterSnapshot())
            Issue.record("Expected injected save error")
        } catch let error as WriterIdentityError {
            #expect(error === expectedError)
        }
        #expect(saveCount == 1)
        #expect(try #require(failedContext).fetch(FetchDescriptor<Project>()).isEmpty)
        #expect(try WorkspaceSnapshotRepository(container: container).read() == emptyWriterSnapshot)
    }

    @Test("persists a complete copied snapshot across close and reopen")
    @MainActor
    func persistentRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceWriter-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("Workspace.store")
        let snapshot = makeCompleteWriterSnapshot()

        try writePersistentWriterSnapshot(snapshot, to: storeURL)

        let reopened = try makePersistentWriterContainer(at: storeURL)
        #expect(try WorkspaceSnapshotRepository(container: reopened).read() == snapshot)
    }

    @Test("keeps a local profile unchanged while treating its workspace as empty")
    @MainActor
    func localProfileDoesNotBlockOrChangeCopy() throws {
        let container = try makeWriterContainer()
        let context = ModelContext(container)
        let profile = Profile(kind: .local, displayName: "Lokal", imageData: Data([9]), transferStatus: .undecided)
        context.insert(profile)
        try context.save()

        try WorkspaceSnapshotWriter(container: container).writeToEmptyWorkspace(makeCompleteWriterSnapshot())

        let profiles = try container.mainContext.fetch(FetchDescriptor<Profile>())
        #expect(profiles.count == 1)
        #expect(profiles[0].id == profile.id)
        #expect(profiles[0].displayName == "Lokal")
        #expect(profiles[0].imageData == Data([9]))
    }

    @Test("workspace repositories expose the shared snapshot writer")
    @MainActor
    func workspaceRepositoriesExposeSnapshotWriter() throws {
        let container = try makeWriterContainer()
        let repositories = WorkspaceRepositories(container: container)
        try repositories.snapshotWriter.writeToEmptyWorkspace(makeCompleteWriterSnapshot())
        #expect(try repositories.snapshots.read().projects.count == 2)
    }
}

@MainActor private func makeWriterContainer() throws -> ModelContainer {
    try WorkspaceStoreFactory(locations: .init(rootDirectory: FileManager.default.temporaryDirectory)).makeInMemoryContainer()
}

@MainActor private func makePersistentWriterContainer(at storeURL: URL) throws -> ModelContainer {
    try WorkspaceStoreFactory(locations: .init(rootDirectory: storeURL.deletingLastPathComponent())).makeTemporaryPersistentContainer(at: storeURL)
}

@MainActor private func writePersistentWriterSnapshot(_ snapshot: WorkspaceSnapshot, to storeURL: URL) throws {
    let container = try makePersistentWriterContainer(at: storeURL)
    try WorkspaceSnapshotWriter(container: container).writeToEmptyWorkspace(snapshot)
}

private let emptyWriterSnapshot = WorkspaceSnapshot(projects: [], boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: [])

private func makeCompleteWriterSnapshot() -> WorkspaceSnapshot {
    let created = Date(timeIntervalSince1970: 100)
    let modified = Date(timeIntervalSince1970: 200)
    let firstProject = ProjectValue(id: writerID(2), title: "Alpha", details: "A", sortOrder: 20, isArchived: true, createdAt: created, modifiedAt: modified)
    let secondProject = ProjectValue(id: writerID(1), title: "Beta", details: nil, sortOrder: 10, isArchived: false, createdAt: modified, modifiedAt: modified)
    let column = BoardColumnValue(id: writerID(3), title: "Plan", sortOrder: 8, createdAt: created, modifiedAt: modified, projectID: firstProject.id)
    let unassignedColumn = BoardColumnValue(id: writerID(11), title: "Ohne Projekt", sortOrder: 9, createdAt: modified, modifiedAt: modified, projectID: nil)
    let task = WorkspaceTaskValue(id: writerID(4), title: "Aufgabe", details: "Details", priority: .high, dueAt: modified, completedAt: created, sortOrder: 7, createdAt: created, modifiedAt: modified, projectID: firstProject.id, columnID: column.id)
    let unassignedTask = WorkspaceTaskValue(id: writerID(12), title: "Unzugeordnet", details: nil, priority: .none, dueAt: nil, completedAt: nil, sortOrder: 10, createdAt: modified, modifiedAt: modified, projectID: nil, columnID: nil)
    let subtask = SubtaskValue(id: writerID(5), title: "Teilaufgabe", isCompleted: true, sortOrder: 6, createdAt: created, modifiedAt: modified, taskID: task.id)
    let unassignedSubtask = SubtaskValue(id: writerID(13), title: "Freie Teilaufgabe", isCompleted: false, sortOrder: 11, createdAt: modified, modifiedAt: modified, taskID: nil)
    let tag = TagValue(id: writerID(6), name: "Dringend", colorValue: "#123456", createdAt: created, modifiedAt: modified)
    let taskTag = TaskTagValue(id: writerID(7), createdAt: created, modifiedAt: modified, taskID: task.id, tagID: tag.id)
    let unassignedTaskTag = TaskTagValue(id: writerID(14), createdAt: modified, modifiedAt: modified, taskID: nil, tagID: nil)
    let note = NoteValue(id: writerID(8), title: "Notiz", markdown: "# Inhalt", createdAt: created, modifiedAt: modified, projectID: firstProject.id)
    let unassignedNote = NoteValue(id: writerID(15), title: "Freie Notiz", markdown: "", createdAt: modified, modifiedAt: modified, projectID: nil)
    let noteTag = NoteTagValue(id: writerID(18), createdAt: created, modifiedAt: modified, noteID: note.id, tagID: tag.id)
    let unassignedNoteTag = NoteTagValue(id: writerID(19), createdAt: modified, modifiedAt: modified, noteID: nil, tagID: nil)
    let event = CalendarEventValue(id: writerID(9), title: "Termin", details: "Raum", startsAt: created, endsAt: modified, isAllDay: true, recurrenceValue: "weekly", createdAt: created, modifiedAt: modified, projectID: firstProject.id)
    let unassignedEvent = CalendarEventValue(id: writerID(16), title: "Freier Termin", details: nil, startsAt: modified, endsAt: modified, isAllDay: false, recurrenceValue: nil, createdAt: modified, modifiedAt: modified, projectID: nil)
    let attachment = AttachmentValue(id: writerID(10), fileName: "Beleg.pdf", mediaType: "application/pdf", byteCount: 3, checksum: "abc", data: Data([1, 2, 3]), createdAt: created, modifiedAt: modified, projectID: firstProject.id, taskID: task.id, noteID: note.id)
    let emptyAttachment = AttachmentValue(id: writerID(17), fileName: "Leer.txt", mediaType: "text/plain", byteCount: 0, checksum: "", data: nil, createdAt: modified, modifiedAt: modified, projectID: nil, taskID: nil, noteID: nil)
    return WorkspaceSnapshot(projects: [secondProject, firstProject], boardColumns: [column, unassignedColumn], tasks: [task, unassignedTask], subtasks: [subtask, unassignedSubtask], tags: [tag], taskTags: [taskTag, unassignedTaskTag], noteTags: [noteTag, unassignedNoteTag], notes: [note, unassignedNote], calendarEvents: [event, unassignedEvent], attachments: [attachment, emptyAttachment])
}

private func writerID(_ value: UInt8) -> UUID {
    UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, value))
}

private final class WriterIdentityError: Error {}
