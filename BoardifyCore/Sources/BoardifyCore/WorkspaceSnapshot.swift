import CoreTransferable
import Foundation
import UniformTypeIdentifiers

public struct BoardColumnValue: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let sortOrder: Double
    public let createdAt: Date
    public let modifiedAt: Date
    public let projectID: UUID?
    public let role: BoardColumnRole

    public init(
        id: UUID,
        title: String,
        sortOrder: Double,
        createdAt: Date,
        modifiedAt: Date,
        projectID: UUID?,
        role: BoardColumnRole = .none
    ) {
        self.id = id
        self.title = title
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.projectID = projectID
        self.role = role
    }
}

public struct WorkspaceTaskValue: Equatable, Identifiable, Sendable, Transferable {
    public let id: UUID
    public let title: String
    public let details: String?
    public let priority: TaskPriority
    public let dueAt: Date?
    public let completedAt: Date?
    public let sortOrder: Double
    public let createdAt: Date
    public let modifiedAt: Date
    public let projectID: UUID?
    public let columnID: UUID?

    public init(id: UUID, title: String, details: String?, priority: TaskPriority, dueAt: Date?, completedAt: Date?, sortOrder: Double, createdAt: Date, modifiedAt: Date, projectID: UUID?, columnID: UUID?) {
        self.id = id
        self.title = title
        self.details = details
        self.priority = priority
        self.dueAt = dueAt
        self.completedAt = completedAt
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.projectID = projectID
        self.columnID = columnID
    }

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(contentType: .json) { value in
            try dragPayloadData(for: value)
        } importing: { data in
            try value(fromDragPayload: data)
        }
    }

    /// Identity-only value decoded from a drag payload. Only `id` is meaningful.
    static func dragReference(id: UUID) -> WorkspaceTaskValue {
        WorkspaceTaskValue(
            id: id,
            title: "",
            details: nil,
            priority: .none,
            dueAt: nil,
            completedAt: nil,
            sortOrder: 0,
            createdAt: .distantPast,
            modifiedAt: .distantPast,
            projectID: nil,
            columnID: nil
        )
    }

    static func dragPayloadData(for value: WorkspaceTaskValue) throws -> Data {
        try JSONEncoder().encode(DragPayload(id: value.id))
    }

    static func value(fromDragPayload data: Data) throws -> WorkspaceTaskValue {
        dragReference(id: try JSONDecoder().decode(DragPayload.self, from: data).id)
    }

    private struct DragPayload: Codable {
        let id: UUID
    }
}

public struct SubtaskValue: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let isCompleted: Bool
    public let sortOrder: Double
    public let createdAt: Date
    public let modifiedAt: Date
    public let taskID: UUID?

    public init(id: UUID, title: String, isCompleted: Bool, sortOrder: Double, createdAt: Date, modifiedAt: Date, taskID: UUID?) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.taskID = taskID
    }
}

public struct TagValue: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let colorValue: String
    public let createdAt: Date
    public let modifiedAt: Date

    public init(id: UUID, name: String, colorValue: String, createdAt: Date, modifiedAt: Date) {
        self.id = id
        self.name = name
        self.colorValue = colorValue
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

public struct TaskTagValue: Equatable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let modifiedAt: Date
    public let taskID: UUID?
    public let tagID: UUID?

    public init(id: UUID, createdAt: Date, modifiedAt: Date, taskID: UUID?, tagID: UUID?) {
        self.id = id
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.taskID = taskID
        self.tagID = tagID
    }
}

/// A tag on a note; the counterpart of `TaskTagValue`.
public struct NoteTagValue: Equatable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let modifiedAt: Date
    public let noteID: UUID?
    public let tagID: UUID?

    public init(id: UUID, createdAt: Date, modifiedAt: Date, noteID: UUID?, tagID: UUID?) {
        self.id = id
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.noteID = noteID
        self.tagID = tagID
    }
}

public struct NoteValue: Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let markdown: String
    public let createdAt: Date
    public let modifiedAt: Date
    public let projectID: UUID?

    public init(id: UUID, title: String, markdown: String, createdAt: Date, modifiedAt: Date, projectID: UUID?) {
        self.id = id
        self.title = title
        self.markdown = markdown
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.projectID = projectID
    }
}

public struct CalendarEventValue: Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let details: String?
    public let startsAt: Date
    public let endsAt: Date
    public let isAllDay: Bool
    public let recurrenceValue: String?
    public let createdAt: Date
    public let modifiedAt: Date
    public let projectID: UUID?

    public init(id: UUID, title: String, details: String?, startsAt: Date, endsAt: Date, isAllDay: Bool, recurrenceValue: String?, createdAt: Date, modifiedAt: Date, projectID: UUID?) {
        self.id = id
        self.title = title
        self.details = details
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.isAllDay = isAllDay
        self.recurrenceValue = recurrenceValue
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.projectID = projectID
    }
}

public struct AttachmentValue: Equatable, Sendable {
    public let id: UUID
    public let fileName: String
    public let mediaType: String
    public let byteCount: Int64
    public let checksum: String
    public let data: Data?
    public let createdAt: Date
    public let modifiedAt: Date
    public let projectID: UUID?
    public let taskID: UUID?
    public let noteID: UUID?

    public init(id: UUID, fileName: String, mediaType: String, byteCount: Int64, checksum: String, data: Data?, createdAt: Date, modifiedAt: Date, projectID: UUID?, taskID: UUID?, noteID: UUID?) {
        self.id = id
        self.fileName = fileName
        self.mediaType = mediaType
        self.byteCount = byteCount
        self.checksum = checksum
        self.data = data
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.projectID = projectID
        self.taskID = taskID
        self.noteID = noteID
    }
}

public struct WorkspaceSnapshot: Equatable, Sendable {
    public let projects: [ProjectValue]
    public let boardColumns: [BoardColumnValue]
    public let tasks: [WorkspaceTaskValue]
    public let subtasks: [SubtaskValue]
    public let tags: [TagValue]
    public let taskTags: [TaskTagValue]
    public let noteTags: [NoteTagValue]
    public let notes: [NoteValue]
    public let calendarEvents: [CalendarEventValue]
    public let attachments: [AttachmentValue]

    public init(projects: [ProjectValue], boardColumns: [BoardColumnValue], tasks: [WorkspaceTaskValue], subtasks: [SubtaskValue], tags: [TagValue], taskTags: [TaskTagValue], noteTags: [NoteTagValue], notes: [NoteValue], calendarEvents: [CalendarEventValue], attachments: [AttachmentValue]) {
        self.projects = projects
        self.boardColumns = boardColumns
        self.tasks = tasks
        self.subtasks = subtasks
        self.tags = tags
        self.taskTags = taskTags
        self.noteTags = noteTags
        self.notes = notes
        self.calendarEvents = calendarEvents
        self.attachments = attachments
    }
}
