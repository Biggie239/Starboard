import Foundation

/// The open task and its unsaved texts: every way out of a task goes through `showTask(_:)`.
extension BoardWorkspaceModel {
    /// Opens, switches or closes the task detail (`nil`). The open task's title and description
    /// are saved first; if one is refused, the task stays open with its draft and the reason in
    /// `taskDrafts`, and this returns `false`.
    @discardableResult
    public func showTask(_ id: UUID?) -> Bool {
        if let id, id == taskBeingEdited?.id { return true }
        guard commitTaskDrafts() else { return false }
        let task = id.flatMap { id in board?.tasks.first { $0.id == id } }
        taskBeingEdited = task
        taskDrafts = task.map { TaskTextDrafts(task: $0) }
        return id == nil || task != nil
    }

    /// Saves both texts of the open task and returns whether nothing is left unsaved.
    @discardableResult
    public func commitTaskDrafts() -> Bool {
        guard var drafts = taskDrafts, let taskID = taskBeingEdited?.id else { return true }
        let saved = drafts.commitAll(in: self, taskID: taskID)
        taskDrafts = drafts
        return saved
    }

    /// Saves one text of the open task, for example when its field loses focus.
    @discardableResult
    public func commitTaskDraft(_ field: TaskTextField) -> Bool {
        guard var drafts = taskDrafts, let taskID = taskBeingEdited?.id else { return true }
        let saved = drafts.commit(field, in: self, taskID: taskID)
        taskDrafts = drafts
        return saved
    }

    /// Returns the refused texts of the open task to what is stored.
    public func discardRefusedTaskDrafts() {
        guard let task = taskBeingEdited else { return }
        taskDrafts?.discardRefused(stored: task)
    }
}
