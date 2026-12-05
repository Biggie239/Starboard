import Foundation
import SwiftData

public enum ProfileKind: String, Codable, Sendable {
    case local
    case apple
}

public enum ProfileTransferStatus: String, Codable, Sendable {
    case undecided
    case copyingLocalWorkspace
    case copiedLocalWorkspace
    case startedWithoutCopy
}

public enum TaskPriority: String, Codable, Sendable {
    case none
    case low
    case medium
    case high
}

public enum BoardColumnRole: String, Codable, Sendable {
    case none
    case completion

    public static func resolved(_ rawValue: String) -> BoardColumnRole {
        BoardColumnRole(rawValue: rawValue) ?? .none
    }
}

enum BoardifySchemaV1: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 0, 0)

    public static let schema = Schema(versionedSchema: BoardifySchemaV1.self)

    public static var models: [any PersistentModel.Type] {
        [
            Profile.self,
            Project.self,
            BoardColumn.self,
            BoardTask.self,
            Subtask.self,
            Tag.self,
            TaskTag.self,
            Note.self,
            CalendarEvent.self,
            Attachment.self
        ]
    }

    @Model
    final class Profile {
        public var id: UUID = UUID()
        public var kind: ProfileKind = ProfileKind.local
        public var displayName: String = ""
        /// `nil` means pre-feature/unknown, `true` system default, `false` explicit custom name.
        public var usesSystemDefaultDisplayName: Bool?
        @Attribute(.externalStorage) public var imageData: Data?
        public var transferStatus: ProfileTransferStatus = ProfileTransferStatus.undecided
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now

        public init(
            id: UUID = UUID(),
            kind: ProfileKind,
            displayName: String,
            usesSystemDefaultDisplayName: Bool? = nil,
            imageData: Data? = nil,
            transferStatus: ProfileTransferStatus = .undecided,
            createdAt: Date = .now,
            modifiedAt: Date = .now
        ) {
            self.id = id
            self.kind = kind
            self.displayName = displayName
            self.usesSystemDefaultDisplayName = usesSystemDefaultDisplayName
            self.imageData = imageData
            self.transferStatus = transferStatus
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt
        }
    }

    @Model
    final class Project {
        public var id: UUID = UUID()
        public var title: String = ""
        public var details: String?
        public var sortOrder: Double = 0
        public var isArchived: Bool = false
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now
        @Relationship(deleteRule: .nullify, inverse: \BoardColumn.project)
        public var columns: [BoardColumn]?
        @Relationship(deleteRule: .nullify, inverse: \BoardTask.project)
        public var tasks: [BoardTask]?
        @Relationship(deleteRule: .nullify, inverse: \Note.project)
        public var notes: [Note]?
        @Relationship(deleteRule: .nullify, inverse: \CalendarEvent.project)
        public var calendarEvents: [CalendarEvent]?
        @Relationship(deleteRule: .nullify, inverse: \Attachment.project)
        public var attachments: [Attachment]?

        public init(
            id: UUID = UUID(),
            title: String,
            details: String? = nil,
            sortOrder: Double = 0,
            isArchived: Bool = false,
            createdAt: Date = .now,
            modifiedAt: Date = .now
        ) {
            self.id = id
            self.title = title
            self.details = details
            self.sortOrder = sortOrder
            self.isArchived = isArchived
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt
        }
    }

    @Model
    final class BoardColumn {
        public var id: UUID = UUID()
        public var title: String = ""
        public var sortOrder: Double = 0
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now
        public var project: Project?
        @Relationship(deleteRule: .nullify, inverse: \BoardTask.column)
        public var tasks: [BoardTask]?

        public init(
            id: UUID = UUID(),
            title: String,
            sortOrder: Double = 0,
            project: Project? = nil,
            createdAt: Date = .now,
            modifiedAt: Date = .now
        ) {
            self.id = id
            self.title = title
            self.sortOrder = sortOrder
            self.project = project
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt
        }
    }

    @Model
    final class BoardTask {
        public var id: UUID = UUID()
        public var title: String = ""
        public var details: String?
        public var priority: TaskPriority = TaskPriority.none
        public var dueAt: Date?
        public var completedAt: Date?
        public var sortOrder: Double = 0
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now
        public var project: Project?
        public var column: BoardColumn?
        @Relationship(deleteRule: .nullify, inverse: \Subtask.task)
        public var subtasks: [Subtask]?
        @Relationship(deleteRule: .nullify, inverse: \TaskTag.task)
        public var taskTags: [TaskTag]?
        @Relationship(deleteRule: .nullify, inverse: \Attachment.task)
        public var attachments: [Attachment]?

        public init(
            id: UUID = UUID(),
            title: String,
            details: String? = nil,
            priority: TaskPriority = .none,
            dueAt: Date? = nil,
            completedAt: Date? = nil,
            sortOrder: Double = 0,
            project: Project? = nil,
            column: BoardColumn? = nil,
            createdAt: Date = .now,
            modifiedAt: Date = .now
        ) {
            self.id = id
            self.title = title
            self.details = details
            self.priority = priority
            self.dueAt = dueAt
            self.completedAt = completedAt
            self.sortOrder = sortOrder
            self.project = project
            self.column = column
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt
        }
    }

    @Model
    final class Subtask {
        public var id: UUID = UUID()
        public var title: String = ""
        public var isCompleted: Bool = false
        public var sortOrder: Double = 0
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now
        public var task: BoardTask?

        public init(
            id: UUID = UUID(),
            title: String,
            isCompleted: Bool = false,
            sortOrder: Double = 0,
            task: BoardTask? = nil,
            createdAt: Date = .now,
            modifiedAt: Date = .now
        ) {
            self.id = id
            self.title = title
            self.isCompleted = isCompleted
            self.sortOrder = sortOrder
            self.task = task
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt
        }
    }

    @Model
    final class Tag {
        public var id: UUID = UUID()
        public var name: String = ""
        public var colorValue: String = ""
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now
        @Relationship(deleteRule: .nullify, inverse: \TaskTag.tag)
        public var taskTags: [TaskTag]?

        public init(
            id: UUID = UUID(),
            name: String,
            colorValue: String,
            createdAt: Date = .now,
            modifiedAt: Date = .now
        ) {
            self.id = id
            self.name = name
            self.colorValue = colorValue
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt
        }
    }

    @Model
    final class TaskTag {
        public var id: UUID = UUID()
        public var task: BoardTask?
        public var tag: Tag?
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now

        public init(
            id: UUID = UUID(),
            task: BoardTask? = nil,
            tag: Tag? = nil,
            createdAt: Date = .now,
            modifiedAt: Date = .now
        ) {
            self.id = id
            self.task = task
            self.tag = tag
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt
        }
    }

    @Model
    final class Note {
        public var id: UUID = UUID()
        public var title: String = ""
        public var markdown: String = ""
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now
        public var project: Project?
        @Relationship(deleteRule: .nullify, inverse: \Attachment.note)
        public var attachments: [Attachment]?

        public init(
            id: UUID = UUID(),
            title: String,
            markdown: String = "",
            project: Project? = nil,
            createdAt: Date = .now,
            modifiedAt: Date = .now
        ) {
            self.id = id
            self.title = title
            self.markdown = markdown
            self.project = project
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt
        }
    }

    @Model
    final class CalendarEvent {
        public var id: UUID = UUID()
        public var title: String = ""
        public var details: String?
        public var startsAt: Date = Date.now
        public var endsAt: Date = Date.now
        public var isAllDay: Bool = false
        public var recurrenceValue: String?
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now
        public var project: Project?

        public init(
            id: UUID = UUID(),
            title: String,
            details: String? = nil,
            startsAt: Date,
            endsAt: Date,
            isAllDay: Bool = false,
            recurrenceValue: String? = nil,
            project: Project? = nil,
            createdAt: Date = .now,
            modifiedAt: Date = .now
        ) {
            self.id = id
            self.title = title
            self.details = details
            self.startsAt = startsAt
            self.endsAt = endsAt
            self.isAllDay = isAllDay
            self.recurrenceValue = recurrenceValue
            self.project = project
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt
        }
    }

    @Model
    final class Attachment {
        public var id: UUID = UUID()
        public var fileName: String = ""
        public var mediaType: String = "application/octet-stream"
        public var byteCount: Int64 = 0
        public var checksum: String = ""
        @Attribute(.externalStorage) public var data: Data?
        public var createdAt: Date = Date.now
        public var modifiedAt: Date = Date.now
        public var project: Project?
        public var task: BoardTask?
        public var note: Note?

        public init(
            id: UUID = UUID(),
            fileName: String,
            mediaType: String = "application/octet-stream",
            byteCount: Int64 = 0,
            checksum: String = "",
            data: Data? = nil,
            project: Project? = nil,
            task: BoardTask? = nil,
            note: Note? = nil,
            createdAt: Date = .now,
            modifiedAt: Date = .now
        ) {
            self.id = id
            self.fileName = fileName
            self.mediaType = mediaType
            self.byteCount = byteCount
            self.checksum = checksum
            self.data = data
            self.project = project
            self.task = task
            self.note = note
            self.createdAt = createdAt
            self.modifiedAt = modifiedAt
        }
    }
}
