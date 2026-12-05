import Foundation

/// The text fields of a task in its detail.
public enum TaskTextField: Hashable, Sendable {
    case title
    case details
}

/// The typed title and description of an open task detail. Each is saved on its own, so a
/// refused text never keeps the other from being saved; the refused ones stay as typed until
/// they are saved or discarded.
@MainActor
public struct TaskTextDrafts: Equatable {
    public var title: String
    public var details: String
    /// Drafts that could not be saved, with the reason.
    public private(set) var refusals: [TaskTextField: BoardRepositoryError] = [:]

    public init(task: WorkspaceTaskValue) {
        title = task.title
        details = task.details ?? ""
    }

    /// Whether a draft differs from what is stored; blanks around the description do not count.
    public func hasUnsavedText(comparedTo task: WorkspaceTaskValue) -> Bool {
        title != task.title
            || details.trimmingCharacters(in: .whitespacesAndNewlines) != (task.details ?? "")
    }

    /// Saves one draft and returns whether it is stored.
    @discardableResult
    public mutating func commit(_ field: TaskTextField, in model: BoardWorkspaceModel, taskID: UUID) -> Bool {
        let result = switch field {
        case .title: model.commitTaskTitle(&title, taskID: taskID)
        case .details: model.commitTaskDetails(&details, taskID: taskID)
        }
        switch result {
        case .unchanged, .saved:
            refusals[field] = nil
            return true
        case .refused(let reason):
            refusals[field] = reason
            return false
        }
    }

    /// Saves both drafts, each independently, and returns whether both are stored.
    @discardableResult
    public mutating func commitAll(in model: BoardWorkspaceModel, taskID: UUID) -> Bool {
        let titleSaved = commit(.title, in: model, taskID: taskID)
        let detailsSaved = commit(.details, in: model, taskID: taskID)
        return titleSaved && detailsSaved
    }

    /// Returns every refused draft to the stored text; saved drafts stay untouched.
    public mutating func discardRefused(stored task: WorkspaceTaskValue) {
        if refusals[.title] != nil {
            title = task.title
        }
        if refusals[.details] != nil {
            details = task.details ?? ""
        }
        refusals = [:]
    }

    /// Forgets the refusals without touching the drafts, so editing can go on.
    public mutating func keepEditing() {
        refusals = [:]
    }

    /// Follows a task changed elsewhere, unless a field holds an edit of its own.
    public mutating func follow(from old: WorkspaceTaskValue, to new: WorkspaceTaskValue) {
        if title == old.title {
            title = new.title
        }
        if details == (old.details ?? "") {
            details = new.details ?? ""
        }
    }
}
