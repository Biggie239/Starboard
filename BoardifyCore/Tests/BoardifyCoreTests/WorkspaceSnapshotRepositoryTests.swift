import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct WorkspaceSnapshotRepositoryTests {
    @Test("reads a complete workspace graph including all relations and attachment bytes")
    @MainActor
    func readsCompleteGraph() throws {
        let container = try makeSnapshotContainer()
        let expected = try insertCompleteGraph(into: container)

        #expect(try WorkspaceSnapshotRepository(container: container).read() == expected)
    }

    @Test("preserves nil attachment bytes")
    @MainActor
    func preservesNilAttachmentBytes() throws {
        let container = try makeSnapshotContainer()
        let context = ModelContext(container)
        let attachment = Attachment(fileName: "Leer", data: nil)
        context.insert(attachment)
        try context.save()

        let snapshot = try WorkspaceSnapshotRepository(container: container).read()
        #expect(snapshot.attachments == [AttachmentValue(
            id: attachment.id, fileName: "Leer", mediaType: "application/octet-stream", byteCount: 0,
            checksum: "", data: nil, createdAt: attachment.createdAt, modifiedAt: attachment.modifiedAt,
            projectID: nil, taskID: nil, noteID: nil
        )])
    }

    @Test("attachment bytes remain an independent value after the source changes")
    @MainActor
    func attachmentBytesAreIndependentValues() throws {
        let container = try makeSnapshotContainer()
        let context = ModelContext(container)
        let originalData = Data([1, 2, 3])
        let attachment = Attachment(fileName: "Wert.bin", data: originalData)
        context.insert(attachment)
        try context.save()

        let snapshot = try WorkspaceSnapshotRepository(container: container).read()
        attachment.data = Data([9, 8, 7])
        try context.save()

        #expect(snapshot.attachments[0].data == originalData)
        #expect(try WorkspaceSnapshotRepository(container: container).read().attachments[0].data == Data([9, 8, 7]))
    }

    @Test("normalizes every collection by UUID independent of insert order")
    @MainActor
    func normalizesInsertOrder() throws {
        let container = try makeSnapshotContainer()
        let context = ModelContext(container)
        let high = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let low = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))

        context.insert(Project(id: high, title: "Hoch"))
        context.insert(Project(id: low, title: "Niedrig"))
        context.insert(BoardColumn(id: high, title: "Hoch"))
        context.insert(BoardColumn(id: low, title: "Niedrig"))
        context.insert(BoardTask(id: high, title: "Hoch"))
        context.insert(BoardTask(id: low, title: "Niedrig"))
        context.insert(Subtask(id: high, title: "Hoch"))
        context.insert(Subtask(id: low, title: "Niedrig"))
        context.insert(Tag(id: high, name: "Hoch", colorValue: "red"))
        context.insert(Tag(id: low, name: "Niedrig", colorValue: "blue"))
        context.insert(TaskTag(id: high))
        context.insert(TaskTag(id: low))
        context.insert(Note(id: high, title: "Hoch"))
        context.insert(Note(id: low, title: "Niedrig"))
        context.insert(CalendarEvent(id: high, title: "Hoch", startsAt: .now, endsAt: .now))
        context.insert(CalendarEvent(id: low, title: "Niedrig", startsAt: .now, endsAt: .now))
        context.insert(BoardifyCore.Attachment(id: high, fileName: "Hoch"))
        context.insert(BoardifyCore.Attachment(id: low, fileName: "Niedrig"))
        try context.save()

        let snapshot = try WorkspaceSnapshotRepository(container: container).read()
        #expect(snapshot.projects.map(\.id) == [low, high])
        #expect(snapshot.boardColumns.map(\.id) == [low, high])
        #expect(snapshot.tasks.map(\.id) == [low, high])
        #expect(snapshot.subtasks.map(\.id) == [low, high])
        #expect(snapshot.tags.map(\.id) == [low, high])
        #expect(snapshot.taskTags.map(\.id) == [low, high])
        #expect(snapshot.notes.map(\.id) == [low, high])
        #expect(snapshot.calendarEvents.map(\.id) == [low, high])
        #expect(snapshot.attachments.map(\.id) == [low, high])
    }

    @Test("excludes profiles from the workspace snapshot")
    @MainActor
    func excludesProfiles() throws {
        let container = try makeSnapshotContainer()
        let context = ModelContext(container)
        context.insert(Profile(kind: .local, displayName: "Nicht exportieren", imageData: Data([1])))
        context.insert(Project(title: "Arbeitsbereich"))
        try context.save()

        let snapshot = try WorkspaceSnapshotRepository(container: container).read()
        #expect(snapshot.projects.count == 1)
        #expect(snapshot.projects[0].title == "Arbeitsbereich")
    }

    @Test("rejects duplicate IDs with the concrete entity and ID")
    @MainActor
    func rejectsDuplicateIDs() throws {
        let container = try makeSnapshotContainer()
        let context = ModelContext(container)
        let id = UUID()
        context.insert(Project(id: id, title: "Erstes"))
        context.insert(Project(id: id, title: "Zweites"))
        try context.save()

        #expect(throws: WorkspaceSnapshotRepositoryError.duplicateID(entity: .project, id: id)) {
            try WorkspaceSnapshotRepository(container: container).read()
        }
    }

    @Test("rejects duplicate IDs for every workspace entity type")
    @MainActor
    func rejectsDuplicateIDsForEveryType() throws {
        let valid = try insertCompleteGraph(into: makeSnapshotContainer())
        let cases: [(WorkspaceSnapshotEntity, WorkspaceSnapshot)] = [
            (.project, WorkspaceSnapshot(projects: valid.projects + valid.projects, boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: [])),
            (.boardColumn, WorkspaceSnapshot(projects: [], boardColumns: valid.boardColumns + valid.boardColumns, tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: [])),
            (.workspaceTask, WorkspaceSnapshot(projects: [], boardColumns: [], tasks: valid.tasks + valid.tasks, subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: [])),
            (.subtask, WorkspaceSnapshot(projects: [], boardColumns: [], tasks: [], subtasks: valid.subtasks + valid.subtasks, tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: [])),
            (.tag, WorkspaceSnapshot(projects: [], boardColumns: [], tasks: [], subtasks: [], tags: valid.tags + valid.tags, taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: [])),
            (.taskTag, WorkspaceSnapshot(projects: [], boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: valid.taskTags + valid.taskTags, noteTags: [], notes: [], calendarEvents: [], attachments: [])),
            (.noteTag, WorkspaceSnapshot(projects: [], boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: valid.noteTags + valid.noteTags, notes: [], calendarEvents: [], attachments: [])),
            (.note, WorkspaceSnapshot(projects: [], boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: valid.notes + valid.notes, calendarEvents: [], attachments: [])),
            (.calendarEvent, WorkspaceSnapshot(projects: [], boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: valid.calendarEvents + valid.calendarEvents, attachments: [])),
            (.attachment, WorkspaceSnapshot(projects: [], boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: valid.attachments + valid.attachments)),
        ]
        for (entity, snapshot) in cases {
            let id: UUID
            switch entity {
            case .project:
                id = valid.projects[0].id
            case .boardColumn:
                id = valid.boardColumns[0].id
            case .workspaceTask:
                id = valid.tasks[0].id
            case .subtask:
                id = valid.subtasks[0].id
            case .tag:
                id = valid.tags[0].id
            case .taskTag:
                id = valid.taskTags[0].id
            case .noteTag:
                id = valid.noteTags[0].id
            case .note:
                id = valid.notes[0].id
            case .calendarEvent:
                id = valid.calendarEvents[0].id
            case .attachment:
                id = valid.attachments[0].id
            }
            #expect(throws: WorkspaceSnapshotRepositoryError.duplicateID(entity: entity, id: id)) {
                try WorkspaceSnapshotRepository.validate(snapshot)
            }
        }
    }

    @Test("rejects every dangling relation target category")
    @MainActor
    func rejectsDanglingRelations() throws {
        let valid = try insertCompleteGraph(into: makeSnapshotContainer())
        let missing = UUID()
        let projectID = try #require(valid.boardColumns[0].projectID)
        let task = valid.tasks[0]
        let taskTag = valid.taskTags[0]
        let noteTag = valid.noteTags[0]
        let note = valid.notes[0]
        let event = valid.calendarEvents[0]
        let attachment = valid.attachments[0]
        let cases: [(WorkspaceSnapshot, WorkspaceSnapshotRepositoryError)] = [
            (WorkspaceSnapshot(projects: [], boardColumns: valid.boardColumns, tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: []), .danglingRelation(sourceEntity: .boardColumn, sourceID: valid.boardColumns[0].id, relation: .project, targetEntity: .project, targetID: projectID)),
            (snapshot(tasks: [copy(task, projectID: missing, columnID: nil)]), .danglingRelation(sourceEntity: .workspaceTask, sourceID: task.id, relation: .project, targetEntity: .project, targetID: missing)),
            (snapshot(tasks: [copy(task, projectID: nil, columnID: missing)]), .danglingRelation(sourceEntity: .workspaceTask, sourceID: task.id, relation: .column, targetEntity: .boardColumn, targetID: missing)),
            (WorkspaceSnapshot(projects: [], boardColumns: [], tasks: [], subtasks: [SubtaskValue(id: valid.subtasks[0].id, title: "", isCompleted: false, sortOrder: 0, createdAt: .now, modifiedAt: .now, taskID: missing)], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: []), .danglingRelation(sourceEntity: .subtask, sourceID: valid.subtasks[0].id, relation: .task, targetEntity: .workspaceTask, targetID: missing)),
            (snapshot(taskTags: [copy(taskTag, taskID: missing, tagID: nil)]), .danglingRelation(sourceEntity: .taskTag, sourceID: taskTag.id, relation: .task, targetEntity: .workspaceTask, targetID: missing)),
            (snapshot(taskTags: [copy(taskTag, taskID: nil, tagID: missing)]), .danglingRelation(sourceEntity: .taskTag, sourceID: taskTag.id, relation: .tag, targetEntity: .tag, targetID: missing)),
            (snapshot(noteTags: [NoteTagValue(id: noteTag.id, createdAt: noteTag.createdAt, modifiedAt: noteTag.modifiedAt, noteID: missing, tagID: nil)]), .danglingRelation(sourceEntity: .noteTag, sourceID: noteTag.id, relation: .note, targetEntity: .note, targetID: missing)),
            (snapshot(noteTags: [NoteTagValue(id: noteTag.id, createdAt: noteTag.createdAt, modifiedAt: noteTag.modifiedAt, noteID: nil, tagID: missing)]), .danglingRelation(sourceEntity: .noteTag, sourceID: noteTag.id, relation: .tag, targetEntity: .tag, targetID: missing)),
            (snapshot(notes: [copy(note, projectID: missing)]), .danglingRelation(sourceEntity: .note, sourceID: note.id, relation: .project, targetEntity: .project, targetID: missing)),
            (snapshot(calendarEvents: [copy(event, projectID: missing)]), .danglingRelation(sourceEntity: .calendarEvent, sourceID: event.id, relation: .project, targetEntity: .project, targetID: missing)),
            (snapshot(attachments: [copy(attachment, projectID: missing, taskID: nil, noteID: nil)]), .danglingRelation(sourceEntity: .attachment, sourceID: attachment.id, relation: .project, targetEntity: .project, targetID: missing)),
            (snapshot(attachments: [copy(attachment, projectID: nil, taskID: missing, noteID: nil)]), .danglingRelation(sourceEntity: .attachment, sourceID: attachment.id, relation: .task, targetEntity: .workspaceTask, targetID: missing)),
            (snapshot(attachments: [copy(attachment, projectID: nil, taskID: nil, noteID: missing)]), .danglingRelation(sourceEntity: .attachment, sourceID: attachment.id, relation: .note, targetEntity: .note, targetID: missing)),
        ]
        for (snapshot, error) in cases {
            #expect(throws: error) {
                try WorkspaceSnapshotRepository.validate(snapshot)
            }
        }
    }

    @Test("persists and reopens an unchanged complete snapshot")
    @MainActor
    func persistentRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceSnapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("Workspace.store")
        let expected = try writeCompleteGraph(to: storeURL)

        let reopened = try makePersistentSnapshotContainer(at: storeURL)
        #expect(try WorkspaceSnapshotRepository(container: reopened).read() == expected)
    }

    @Test("workspace repositories expose the shared snapshot repository")
    @MainActor
    func workspaceRepositoriesExposeSnapshots() throws {
        let repositories = WorkspaceRepositories(container: try makeSnapshotContainer())
        #expect(try repositories.snapshots.read() == WorkspaceSnapshot(projects: [], boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: []))
    }
}

private func snapshot(
    tasks: [WorkspaceTaskValue] = [],
    taskTags: [TaskTagValue] = [],
    noteTags: [NoteTagValue] = [],
    notes: [NoteValue] = [],
    calendarEvents: [CalendarEventValue] = [],
    attachments: [AttachmentValue] = []
) -> WorkspaceSnapshot {
    WorkspaceSnapshot(
        projects: [],
        boardColumns: [],
        tasks: tasks,
        subtasks: [],
        tags: [],
        taskTags: taskTags,
        noteTags: noteTags,
        notes: notes,
        calendarEvents: calendarEvents,
        attachments: attachments
    )
}

private func copy(_ value: WorkspaceTaskValue, projectID: UUID?, columnID: UUID?) -> WorkspaceTaskValue {
    WorkspaceTaskValue(
        id: value.id,
        title: value.title,
        details: value.details,
        priority: value.priority,
        dueAt: value.dueAt,
        completedAt: value.completedAt,
        sortOrder: value.sortOrder,
        createdAt: value.createdAt,
        modifiedAt: value.modifiedAt,
        projectID: projectID,
        columnID: columnID
    )
}

private func copy(_ value: TaskTagValue, taskID: UUID?, tagID: UUID?) -> TaskTagValue {
    TaskTagValue(
        id: value.id,
        createdAt: value.createdAt,
        modifiedAt: value.modifiedAt,
        taskID: taskID,
        tagID: tagID
    )
}

private func copy(_ value: NoteValue, projectID: UUID?) -> NoteValue {
    NoteValue(
        id: value.id,
        title: value.title,
        markdown: value.markdown,
        createdAt: value.createdAt,
        modifiedAt: value.modifiedAt,
        projectID: projectID
    )
}

private func copy(_ value: CalendarEventValue, projectID: UUID?) -> CalendarEventValue {
    CalendarEventValue(
        id: value.id,
        title: value.title,
        details: value.details,
        startsAt: value.startsAt,
        endsAt: value.endsAt,
        isAllDay: value.isAllDay,
        recurrenceValue: value.recurrenceValue,
        createdAt: value.createdAt,
        modifiedAt: value.modifiedAt,
        projectID: projectID
    )
}

private func copy(
    _ value: AttachmentValue,
    projectID: UUID?,
    taskID: UUID?,
    noteID: UUID?
) -> AttachmentValue {
    AttachmentValue(
        id: value.id,
        fileName: value.fileName,
        mediaType: value.mediaType,
        byteCount: value.byteCount,
        checksum: value.checksum,
        data: value.data,
        createdAt: value.createdAt,
        modifiedAt: value.modifiedAt,
        projectID: projectID,
        taskID: taskID,
        noteID: noteID
    )
}

@MainActor private func makeSnapshotContainer() throws -> ModelContainer {
    try WorkspaceStoreFactory(locations: .init(rootDirectory: FileManager.default.temporaryDirectory)).makeInMemoryContainer()
}

@MainActor private func writeCompleteGraph(to storeURL: URL) throws -> WorkspaceSnapshot {
    let container = try makePersistentSnapshotContainer(at: storeURL)
    return try insertCompleteGraph(into: container)
}

@MainActor private func makePersistentSnapshotContainer(at storeURL: URL) throws -> ModelContainer {
    try WorkspaceStoreFactory(locations: .init(rootDirectory: storeURL.deletingLastPathComponent())).makeTemporaryPersistentContainer(at: storeURL)
}

@MainActor private func insertCompleteGraph(into container: ModelContainer) throws -> WorkspaceSnapshot {
    let context = ModelContext(container)
    let date = Date(timeIntervalSince1970: 100)
    let changed = Date(timeIntervalSince1970: 200)
    let project = Project(title: "Projekt", details: "Details", sortOrder: 2, isArchived: true, createdAt: date, modifiedAt: changed)
    let column = BoardColumn(title: "Spalte", sortOrder: 3, project: project, createdAt: date, modifiedAt: changed)
    let task = BoardTask(title: "Aufgabe", details: "Text", priority: .high, dueAt: changed, completedAt: date, sortOrder: 4, project: project, column: column, createdAt: date, modifiedAt: changed)
    let subtask = Subtask(title: "Teilaufgabe", isCompleted: true, sortOrder: 5, task: task, createdAt: date, modifiedAt: changed)
    let tag = Tag(name: "Wichtig", colorValue: "#123456", createdAt: date, modifiedAt: changed)
    let taskTag = TaskTag(task: task, tag: tag, createdAt: date, modifiedAt: changed)
    let note = Note(title: "Notiz", markdown: "# Inhalt", project: project, createdAt: date, modifiedAt: changed)
    let noteTag = NoteTag(note: note, tag: tag, createdAt: date, modifiedAt: changed)
    let event = CalendarEvent(title: "Termin", details: "Ort", startsAt: date, endsAt: changed, isAllDay: true, recurrenceValue: "weekly", project: project, createdAt: date, modifiedAt: changed)
    let attachment = Attachment(fileName: "bild.png", mediaType: "image/png", byteCount: 3, checksum: "checksum", data: Data([1, 2, 3]), project: project, task: task, note: note, createdAt: date, modifiedAt: changed)
    context.insert(project)
    context.insert(column)
    context.insert(task)
    context.insert(subtask)
    context.insert(tag)
    context.insert(taskTag)
    context.insert(note)
    context.insert(noteTag)
    context.insert(event)
    context.insert(attachment)
    try context.save()
    return WorkspaceSnapshot(
        projects: [ProjectValue(id: project.id, title: "Projekt", details: "Details", sortOrder: 2, isArchived: true, createdAt: date, modifiedAt: changed)],
        boardColumns: [BoardColumnValue(id: column.id, title: "Spalte", sortOrder: 3, createdAt: date, modifiedAt: changed, projectID: project.id)],
        tasks: [WorkspaceTaskValue(id: task.id, title: "Aufgabe", details: "Text", priority: .high, dueAt: changed, completedAt: date, sortOrder: 4, createdAt: date, modifiedAt: changed, projectID: project.id, columnID: column.id)],
        subtasks: [SubtaskValue(id: subtask.id, title: "Teilaufgabe", isCompleted: true, sortOrder: 5, createdAt: date, modifiedAt: changed, taskID: task.id)],
        tags: [TagValue(id: tag.id, name: "Wichtig", colorValue: "#123456", createdAt: date, modifiedAt: changed)],
        taskTags: [TaskTagValue(id: taskTag.id, createdAt: date, modifiedAt: changed, taskID: task.id, tagID: tag.id)],
        noteTags: [NoteTagValue(id: noteTag.id, createdAt: date, modifiedAt: changed, noteID: note.id, tagID: tag.id)],
        notes: [NoteValue(id: note.id, title: "Notiz", markdown: "# Inhalt", createdAt: date, modifiedAt: changed, projectID: project.id)],
        calendarEvents: [CalendarEventValue(id: event.id, title: "Termin", details: "Ort", startsAt: date, endsAt: changed, isAllDay: true, recurrenceValue: "weekly", createdAt: date, modifiedAt: changed, projectID: project.id)],
        attachments: [AttachmentValue(id: attachment.id, fileName: "bild.png", mediaType: "image/png", byteCount: 3, checksum: "checksum", data: Data([1, 2, 3]), createdAt: date, modifiedAt: changed, projectID: project.id, taskID: task.id, noteID: note.id)]
    )
}
