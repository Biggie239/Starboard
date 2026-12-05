import Foundation

// The values `BoardWorkspaceModel` hands to its surfaces and takes back from them.

public struct BoardColumnPresentation: Equatable, Identifiable, Sendable {
    public let column: BoardColumnValue
    public let tasks: [WorkspaceTaskValue]

    public var id: UUID { column.id }

    public init(column: BoardColumnValue, tasks: [WorkspaceTaskValue]) {
        self.column = column
        self.tasks = tasks
    }
}

public struct BoardTaskTagPresentation: Equatable, Identifiable, Sendable {
    public let tag: TagValue

    public var id: UUID { tag.id }

    public init(tag: TagValue) {
        self.tag = tag
    }
}

public struct BoardSubtaskProgress: Equatable, Sendable {
    public let completed: Int
    public let total: Int

    public var isEmpty: Bool { total == 0 }

    public init(completed: Int, total: Int) {
        self.completed = completed
        self.total = total
    }
}

public enum BoardWorkspaceBanner: Equatable, Sendable {
    case none
    case transferInProgress
    case backupInProgress
    case readOnly
    case needsDefaultColumns
}

public enum BoardWorkspaceLoadState: Equatable, Sendable {
    case ready
    case failed
}

/// How saving an edited task title or description ended.
public enum TaskTextCommit: Equatable, Sendable {
    /// Nothing to save; the draft shows the stored text again.
    case unchanged
    /// Stored; the draft shows the text as saved.
    case saved
    /// Not stored; the draft stays as typed.
    case refused(BoardRepositoryError)
}

/// A project picked for renaming or deleting, with the workspace it was picked in. After the
/// first copy the local and the Apple workspace hold the same project ids, so the id alone
/// does not say which store is meant.
public struct ProjectEditRequest: Identifiable, Equatable, Sendable {
    public let project: ProjectValue
    public let kind: WorkspaceStoreKind
    public let scope: WorkspaceScope?

    public var id: UUID { project.id }
}
