import Foundation
import SwiftData

public enum WorkspaceSnapshotEntity: String, Equatable, Sendable {
    case project
    case boardColumn
    case workspaceTask
    case subtask
    case tag
    case taskTag
    case noteTag
    case note
    case calendarEvent
    case attachment
}

public enum WorkspaceSnapshotRelation: String, Equatable, Sendable {
    case project
    case column
    case task
    case tag
    case note
}

public enum WorkspaceSnapshotRepositoryError: Error, Equatable, Sendable {
    case duplicateID(entity: WorkspaceSnapshotEntity, id: UUID)
    case danglingRelation(sourceEntity: WorkspaceSnapshotEntity, sourceID: UUID, relation: WorkspaceSnapshotRelation, targetEntity: WorkspaceSnapshotEntity, targetID: UUID)
}

/// Not bound to an actor: every read uses its own context, so backups can read off the
/// main actor.
public final class WorkspaceSnapshotRepository {
    private let container: ModelContainer

    init(container: ModelContainer) {
        self.container = container
    }

    public func read() throws -> WorkspaceSnapshot {
        try read(includingAttachmentData: true)
    }

    /// Without attachment data the snapshot carries attachment metadata only,
    /// so large workspaces can be read without loading every attachment.
    func read(includingAttachmentData: Bool) throws -> WorkspaceSnapshot {
        try Self.read(in: ModelContext(container), includingAttachmentData: includingAttachmentData)
    }

    /// The same through a given context, so a writer can check the workspace inside the
    /// transaction that replaces it.
    static func read(in context: ModelContext, includingAttachmentData: Bool) throws -> WorkspaceSnapshot {
        let snapshot = WorkspaceSnapshot(
            projects: try context.fetch(FetchDescriptor<Project>())
                .sortedByID(\.id)
                .map(ProjectValue.init),
            boardColumns: try context.fetch(FetchDescriptor<BoardColumn>())
                .sortedByID(\.id)
                .map(BoardColumnValue.init),
            tasks: try context.fetch(FetchDescriptor<BoardTask>())
                .sortedByID(\.id)
                .map(WorkspaceTaskValue.init),
            subtasks: try context.fetch(FetchDescriptor<Subtask>())
                .sortedByID(\.id)
                .map(SubtaskValue.init),
            tags: try context.fetch(FetchDescriptor<Tag>())
                .sortedByID(\.id)
                .map(TagValue.init),
            taskTags: try context.fetch(FetchDescriptor<TaskTag>())
                .sortedByID(\.id)
                .map(TaskTagValue.init),
            noteTags: try context.fetch(FetchDescriptor<NoteTag>())
                .sortedByID(\.id)
                .map(NoteTagValue.init),
            notes: try context.fetch(FetchDescriptor<Note>())
                .sortedByID(\.id)
                .map(NoteValue.init),
            calendarEvents: try context.fetch(FetchDescriptor<CalendarEvent>())
                .sortedByID(\.id)
                .map(CalendarEventValue.init),
            attachments: try context.fetch(FetchDescriptor<Attachment>())
                .sortedByID(\.id)
                .map { AttachmentValue($0, includingData: includingAttachmentData) }
        )
        try Self.validate(snapshot)
        return snapshot
    }

    nonisolated static func validate(_ snapshot: WorkspaceSnapshot) throws {
        let projectIDs = try uniqueIDs(in: snapshot.projects, entity: .project, id: \.id)
        let columnIDs = try uniqueIDs(in: snapshot.boardColumns, entity: .boardColumn, id: \.id)
        let taskIDs = try uniqueIDs(in: snapshot.tasks, entity: .workspaceTask, id: \.id)
        _ = try uniqueIDs(in: snapshot.subtasks, entity: .subtask, id: \.id)
        let tagIDs = try uniqueIDs(in: snapshot.tags, entity: .tag, id: \.id)
        _ = try uniqueIDs(in: snapshot.taskTags, entity: .taskTag, id: \.id)
        _ = try uniqueIDs(in: snapshot.noteTags, entity: .noteTag, id: \.id)
        let noteIDs = try uniqueIDs(in: snapshot.notes, entity: .note, id: \.id)
        _ = try uniqueIDs(in: snapshot.calendarEvents, entity: .calendarEvent, id: \.id)
        _ = try uniqueIDs(in: snapshot.attachments, entity: .attachment, id: \.id)

        for value in snapshot.boardColumns {
            try validateRelation(value.projectID, sourceEntity: .boardColumn, sourceID: value.id, relation: .project, targetEntity: .project, targetIDs: projectIDs)
        }
        for value in snapshot.tasks {
            try validateRelation(value.projectID, sourceEntity: .workspaceTask, sourceID: value.id, relation: .project, targetEntity: .project, targetIDs: projectIDs)
            try validateRelation(value.columnID, sourceEntity: .workspaceTask, sourceID: value.id, relation: .column, targetEntity: .boardColumn, targetIDs: columnIDs)
        }
        for value in snapshot.subtasks {
            try validateRelation(value.taskID, sourceEntity: .subtask, sourceID: value.id, relation: .task, targetEntity: .workspaceTask, targetIDs: taskIDs)
        }
        for value in snapshot.taskTags {
            try validateRelation(value.taskID, sourceEntity: .taskTag, sourceID: value.id, relation: .task, targetEntity: .workspaceTask, targetIDs: taskIDs)
            try validateRelation(value.tagID, sourceEntity: .taskTag, sourceID: value.id, relation: .tag, targetEntity: .tag, targetIDs: tagIDs)
        }
        for value in snapshot.noteTags {
            try validateRelation(value.noteID, sourceEntity: .noteTag, sourceID: value.id, relation: .note, targetEntity: .note, targetIDs: noteIDs)
            try validateRelation(value.tagID, sourceEntity: .noteTag, sourceID: value.id, relation: .tag, targetEntity: .tag, targetIDs: tagIDs)
        }
        for value in snapshot.notes {
            try validateRelation(value.projectID, sourceEntity: .note, sourceID: value.id, relation: .project, targetEntity: .project, targetIDs: projectIDs)
        }
        for value in snapshot.calendarEvents {
            try validateRelation(value.projectID, sourceEntity: .calendarEvent, sourceID: value.id, relation: .project, targetEntity: .project, targetIDs: projectIDs)
        }
        for value in snapshot.attachments {
            try validateRelation(value.projectID, sourceEntity: .attachment, sourceID: value.id, relation: .project, targetEntity: .project, targetIDs: projectIDs)
            try validateRelation(value.taskID, sourceEntity: .attachment, sourceID: value.id, relation: .task, targetEntity: .workspaceTask, targetIDs: taskIDs)
            try validateRelation(value.noteID, sourceEntity: .attachment, sourceID: value.id, relation: .note, targetEntity: .note, targetIDs: noteIDs)
        }
    }

    private nonisolated static func uniqueIDs<Value>(in values: [Value], entity: WorkspaceSnapshotEntity, id: (Value) -> UUID) throws -> Set<UUID> {
        var IDs = Set<UUID>()
        for value in values {
            let valueID = id(value)
            guard IDs.insert(valueID).inserted else {
                throw WorkspaceSnapshotRepositoryError.duplicateID(entity: entity, id: valueID)
            }
        }
        return IDs
    }

    private nonisolated static func validateRelation(_ targetID: UUID?, sourceEntity: WorkspaceSnapshotEntity, sourceID: UUID, relation: WorkspaceSnapshotRelation, targetEntity: WorkspaceSnapshotEntity, targetIDs: Set<UUID>) throws {
        guard let targetID, !targetIDs.contains(targetID) else {
            return
        }
        throw WorkspaceSnapshotRepositoryError.danglingRelation(sourceEntity: sourceEntity, sourceID: sourceID, relation: relation, targetEntity: targetEntity, targetID: targetID)
    }
}

private extension Array {
    func sortedByID(_ id: (Element) -> UUID) -> [Element] {
        sorted { id($0).uuidString < id($1).uuidString }
    }
}

private extension BoardColumnValue {
    init(_ value: BoardColumn) {
        self.init(
            id: value.id,
            title: value.title,
            sortOrder: value.sortOrder,
            createdAt: value.createdAt,
            modifiedAt: value.modifiedAt,
            projectID: value.project?.id,
            role: value.resolvedRole
        )
    }
}

private extension SubtaskValue {
    init(_ value: Subtask) {
        self.init(id: value.id, title: value.title, isCompleted: value.isCompleted, sortOrder: value.sortOrder, createdAt: value.createdAt, modifiedAt: value.modifiedAt, taskID: value.task?.id)
    }
}

private extension TagValue {
    init(_ value: Tag) {
        self.init(id: value.id, name: value.name, colorValue: value.colorValue, createdAt: value.createdAt, modifiedAt: value.modifiedAt)
    }
}

private extension TaskTagValue {
    init(_ value: TaskTag) {
        self.init(id: value.id, createdAt: value.createdAt, modifiedAt: value.modifiedAt, taskID: value.task?.id, tagID: value.tag?.id)
    }
}

private extension NoteTagValue {
    init(_ value: NoteTag) {
        self.init(id: value.id, createdAt: value.createdAt, modifiedAt: value.modifiedAt, noteID: value.note?.id, tagID: value.tag?.id)
    }
}

private extension NoteValue {
    init(_ value: Note) {
        self.init(id: value.id, title: value.title, markdown: value.markdown, createdAt: value.createdAt, modifiedAt: value.modifiedAt, projectID: value.project?.id)
    }
}

private extension CalendarEventValue {
    init(_ value: CalendarEvent) {
        self.init(id: value.id, title: value.title, details: value.details, startsAt: value.startsAt, endsAt: value.endsAt, isAllDay: value.isAllDay, recurrenceValue: value.recurrenceValue, createdAt: value.createdAt, modifiedAt: value.modifiedAt, projectID: value.project?.id)
    }
}

extension AttachmentValue {
    init(_ value: Attachment, includingData: Bool) {
        self.init(id: value.id, fileName: value.fileName, mediaType: value.mediaType, byteCount: value.byteCount, checksum: value.checksum, data: includingData ? value.data : nil, createdAt: value.createdAt, modifiedAt: value.modifiedAt, projectID: value.project?.id, taskID: value.task?.id, noteID: value.note?.id)
    }
}
