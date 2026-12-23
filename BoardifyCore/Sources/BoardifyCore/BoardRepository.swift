import Foundation
import SwiftData

public struct BoardDefaultColumnTitles: Equatable, Sendable {
    public let first: String
    public let second: String
    public let completion: String

    public init(first: String, second: String, completion: String) {
        self.first = first
        self.second = second
        self.completion = completion
    }
}

public struct BoardGraphValue: Equatable, Sendable {
    public let project: ProjectValue
    public let columns: [BoardColumnValue]
    public let tasks: [WorkspaceTaskValue]
    public let tags: [TagValue]
    public let taskTags: [TaskTagValue]
    public let subtasks: [SubtaskValue]

    public init(
        project: ProjectValue,
        columns: [BoardColumnValue],
        tasks: [WorkspaceTaskValue],
        tags: [TagValue] = [],
        taskTags: [TaskTagValue] = [],
        subtasks: [SubtaskValue] = []
    ) {
        self.project = project
        self.columns = columns
        self.tasks = tasks
        self.tags = tags
        self.taskTags = taskTags
        self.subtasks = subtasks
    }
}

public enum BoardTagColor: String, CaseIterable, Sendable, Equatable {
    case orange
    case blue
    case green
    case purple
    case red
    case gray
}

public struct TaskCompletionChange: Equatable, Sendable {
    public let task: WorkspaceTaskValue
    public let needsDefaultColumnsHint: Bool

    public init(task: WorkspaceTaskValue, needsDefaultColumnsHint: Bool) {
        self.task = task
        self.needsDefaultColumnsHint = needsDefaultColumnsHint
    }
}

/// Proof of one completion: the state before (to restore) and right after (to detect
/// later edits). Undo only applies while the task still matches `completed*`.
public struct BoardTaskCompletionReceipt: Equatable, Sendable {
    public let taskID: UUID
    public let title: String
    let previousColumnID: UUID?
    let previousSortOrder: Double
    let completedAt: Date?
    let completedColumnID: UUID?
    let completedSortOrder: Double
}

public enum BoardMutationAvailability: Equatable, Sendable {
    case writable
    case transferInProgress
    /// A backup is being written or restored; the workspace must not change meanwhile.
    case backupInProgress
    case readOnly
}

public protocol BoardMutationAvailabilityProviding: Sendable {
    func availability() -> BoardMutationAvailability
}

struct AlwaysWritableBoardMutationAvailability: BoardMutationAvailabilityProviding {
    func availability() -> BoardMutationAvailability { .writable }
}

/// The session's write lock. `current` is what the profile allows. A backup step locks on top
/// of it, so a profile refresh that sets `current` cannot unlock a workspace that is being
/// exported or replaced. Safe from any thread: backup steps run off the main actor.
public final class DynamicBoardMutationAvailability: BoardMutationAvailabilityProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var profileState: BoardMutationAvailability
    private var backupRunning = false

    public init(current: BoardMutationAvailability = .writable) {
        profileState = current
    }

    public var current: BoardMutationAvailability {
        get { lock.withLock { profileState } }
        set { lock.withLock { profileState = newValue } }
    }

    public var isBackupRunning: Bool {
        lock.withLock { backupRunning }
    }

    public func availability() -> BoardMutationAvailability {
        lock.withLock { backupRunning ? .backupInProgress : profileState }
    }

    /// Locks the workspace for one backup step; the holder ends it with `endBackup()`.
    /// Refused while another step holds the lock or a transfer runs, and for a step that
    /// writes unless the workspace is writable. An export locks a read-only workspace too:
    /// what is read-only now may become writable while the export still reads.
    public func beginBackup(requiringWritable: Bool = true) -> Bool {
        lock.withLock {
            guard backupRunning == false, profileState != .transferInProgress else { return false }
            guard requiringWritable == false || profileState == .writable else { return false }
            backupRunning = true
            return true
        }
    }

    public func endBackup() {
        lock.withLock { backupRunning = false }
    }
}

public enum BoardRepositoryError: Error, Equatable, Sendable {
    case invalidProjectTitle
    case invalidColumnTitle
    case invalidTaskTitle
    case invalidTagName
    case invalidTagColor
    case invalidSubtaskTitle
    case titleTooLong
    case projectNotFound(UUID)
    case columnNotFound(UUID)
    case taskNotFound(UUID)
    case tagNotFound(UUID)
    case subtaskNotFound(UUID)
    case columnProjectMismatch(columnID: UUID)
    case transferInProgress
    case backupInProgress
    case readOnlySession
    case columnDestinationRequired
    case invalidNoteTitle
    case invalidEventTitle
    case bodyTooLong
    case invalidEventTimeRange
    case invalidRecurrence
    case noteNotFound(UUID)
    case eventNotFound(UUID)
    case completionUndoConflict(UUID)
    case taskAlreadyCompleted(UUID)
    case attachmentTooLarge
    case attachmentNotFound(UUID)
    /// The bytes have not reached this device from iCloud yet.
    case attachmentUnavailable(UUID)
    case attachmentImportFailed
    /// Another profile became active while the import was running; nothing was stored.
    case attachmentProfileChanged
}

@MainActor
public final class BoardRepository {
    static let maxTitleLength = 200
    static let maxBodyLength = 100_000
    static let sortCollisionThreshold = 1e-9

    let container: ModelContainer
    private let availability: any BoardMutationAvailabilityProviding
    let now: () -> Date
    let calendar: Calendar
    private let contextSaver: (ModelContext) throws -> Void
    /// Told after every saved mutation, never after a failed one.
    private let changeObserver: (@MainActor () -> Void)?

    init(
        container: ModelContainer,
        availability: any BoardMutationAvailabilityProviding = AlwaysWritableBoardMutationAvailability(),
        now: @escaping () -> Date = Date.init,
        calendar: Calendar = .current,
        contextSaver: @escaping (ModelContext) throws -> Void = { try $0.save() },
        changeObserver: (@MainActor () -> Void)? = nil
    ) {
        self.container = container
        self.availability = availability
        self.now = now
        self.calendar = calendar
        self.contextSaver = contextSaver
        self.changeObserver = changeObserver
    }

    public func fetchProjects() throws -> [ProjectValue] {
        let context = ModelContext(container)
        return try context.fetch(FetchDescriptor<Project>())
            .filter { $0.isArchived == false }
            .stableSorted(order: \.sortOrder, id: \.id)
            .map(ProjectValue.init)
    }

    /// The task with `id` in this workspace; `nil` when it does not exist (any more).
    public func fetchTask(id: UUID) throws -> WorkspaceTaskValue? {
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<BoardTask>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first.map(WorkspaceTaskValue.init)
    }

    /// The open tasks of each project, counted in the store without loading the tasks.
    public func countOpenTasks(inProjects projectIDs: [UUID]) throws -> [UUID: Int] {
        let context = ModelContext(container)
        var counts: [UUID: Int] = [:]
        for projectID in projectIDs {
            let descriptor = FetchDescriptor<BoardTask>(predicate: #Predicate { task in
                task.completedAt == nil && task.project?.id == projectID
            })
            counts[projectID] = try context.fetchCount(descriptor)
        }
        return counts
    }

    /// Every task, open or done, of the projects that are not archived.
    public func fetchAllTasks() throws -> [WorkspaceTaskValue] {
        let context = ModelContext(container)
        return try context.fetch(FetchDescriptor<BoardTask>())
            .filter { $0.project.map { $0.isArchived == false } ?? false }
            .map(WorkspaceTaskValue.init)
    }

    public func fetchBoard(projectID: UUID) throws -> BoardGraphValue? {
        switch availability.availability() {
        case .writable:
            let context = ModelContext(container)
            do {
                guard let project = try fetchProject(id: projectID, in: context) else {
                    return nil
                }
                let repairedOrphans = try repairColumnOrphans(in: project)
                if repairedOrphans {
                    try contextSaver(context)
                }
                return try boardGraph(from: project, in: context)
            } catch {
                context.rollback()
                throw error
            }
        case .transferInProgress, .backupInProgress, .readOnly:
            let context = ModelContext(container)
            return try loadBoard(projectID: projectID, in: context, repairingOrphans: false)
        }
    }

    public func createProject(
        title: String,
        details: String?,
        columnTitles: BoardDefaultColumnTitles
    ) throws -> BoardGraphValue {
        let projectTitle = try requireTitle(title, invalid: .invalidProjectTitle)
        let columns = BoardDefaultColumnTitles(
            first: try requireTitle(columnTitles.first, invalid: .invalidColumnTitle),
            second: try requireTitle(columnTitles.second, invalid: .invalidColumnTitle),
            completion: try requireTitle(columnTitles.completion, invalid: .invalidColumnTitle)
        )

        return try mutate { context in
            let timestamp = now()
            let project = Project(
                title: projectTitle,
                details: details,
                sortOrder: nextSortOrder(in: try context.fetch(FetchDescriptor<Project>()), order: \.sortOrder, id: \.id),
                createdAt: timestamp,
                modifiedAt: timestamp
            )
            context.insert(project)
            insertDefaultColumns(columns, into: project, at: timestamp, context: context)
            guard let graph = try loadBoard(projectID: project.id, in: context, repairingOrphans: false) else {
                throw BoardRepositoryError.projectNotFound(project.id)
            }
            return graph
        }
    }

    public func renameProject(id: UUID, title: String) throws -> ProjectValue {
        let projectTitle = try requireTitle(title, invalid: .invalidProjectTitle)
        return try mutate { context in
            let project = try requireProject(id: id, in: context)
            project.title = projectTitle
            project.modifiedAt = now()
            return ProjectValue(project)
        }
    }

    /// Moves `movedIDs` atomically before `beforeProjectID` (or to the end when `nil` or
    /// missing) relative to the store's current active projects, preserving any concurrent
    /// reordering of other projects. Only projects whose `sortOrder` changes are updated.
    @discardableResult
    public func moveProjects(ids movedIDs: [UUID], beforeProjectID: UUID?) throws -> [ProjectValue] {
        let timestamp = now()
        return try mutate { context in
            let activeProjects = try activeSortedProjects(in: context)
            guard activeProjects.isEmpty == false else { return [] }

            let byID = Dictionary(uniqueKeysWithValues: activeProjects.map { ($0.id, $0) })
            var movedSet = Set<UUID>()
            let moving = movedIDs.compactMap { id -> Project? in
                guard movedSet.insert(id).inserted else { return nil }
                return byID[id]
            }
            guard moving.isEmpty == false else { return activeProjects.map(ProjectValue.init) }

            let remaining = activeProjects.filter { movedSet.contains($0.id) == false }
            let insertionIndex = beforeProjectID.flatMap { targetID in
                remaining.firstIndex(where: { $0.id == targetID })
            } ?? remaining.count

            var resolved = remaining
            resolved.insert(contentsOf: moving, at: insertionIndex)
            return applyProjectOrder(activeProjects: activeProjects, resolved: resolved, timestamp: timestamp)
        }
    }

    /// Shifts a single active project one position up or down relative to the store's current
    /// order. If the project is already at the boundary (or missing), the store stays untouched.
    @discardableResult
    public func shiftProject(id: UUID, direction: BoardProjectShiftDirection) throws -> [ProjectValue] {
        let timestamp = now()
        return try mutate { context in
            let activeProjects = try activeSortedProjects(in: context)
            guard let index = activeProjects.firstIndex(where: { $0.id == id }) else {
                return activeProjects.map(ProjectValue.init)
            }
            let targetIndex: Int
            switch direction {
            case .up:
                guard index > 0 else { return activeProjects.map(ProjectValue.init) }
                targetIndex = index - 1
            case .down:
                guard index + 1 < activeProjects.count else { return activeProjects.map(ProjectValue.init) }
                targetIndex = index + 1
            }
            var resolved = activeProjects
            let moved = resolved.remove(at: index)
            resolved.insert(moved, at: targetIndex)
            return applyProjectOrder(activeProjects: activeProjects, resolved: resolved, timestamp: timestamp)
        }
    }

    private func activeSortedProjects(in context: ModelContext) throws -> [Project] {
        try context.fetch(FetchDescriptor<Project>())
            .filter { $0.isArchived == false }
            .stableSorted(order: \.sortOrder, id: \.id)
    }

    private func applyProjectOrder(
        activeProjects: [Project],
        resolved: [Project],
        timestamp: Date
    ) -> [ProjectValue] {
        let sameOrder = zip(activeProjects, resolved).allSatisfy { $0.id == $1.id }
        let strictlyIncreasing = zip(activeProjects, activeProjects.dropFirst()).allSatisfy { $0.sortOrder < $1.sortOrder }
        if sameOrder && strictlyIncreasing {
            return activeProjects.map(ProjectValue.init)
        }
        for (index, project) in resolved.enumerated() {
            let targetOrder = Double(index + 1)
            if project.sortOrder != targetOrder {
                project.sortOrder = targetOrder
                project.modifiedAt = timestamp
            }
        }
        return resolved.map(ProjectValue.init)
    }

    public func bootstrapDefaultColumns(
        projectID: UUID,
        titles: BoardDefaultColumnTitles
    ) throws -> BoardGraphValue {
        let columns = BoardDefaultColumnTitles(
            first: try requireTitle(titles.first, invalid: .invalidColumnTitle),
            second: try requireTitle(titles.second, invalid: .invalidColumnTitle),
            completion: try requireTitle(titles.completion, invalid: .invalidColumnTitle)
        )

        return try mutate { context in
            let project = try requireProject(id: projectID, in: context)
            if (project.columns ?? []).isEmpty {
                insertDefaultColumns(columns, into: project, at: now(), context: context)
                project.modifiedAt = now()
            }
            guard let graph = try loadBoard(projectID: projectID, in: context, repairingOrphans: true) else {
                throw BoardRepositoryError.projectNotFound(projectID)
            }
            return graph
        }
    }

    public func createTask(
        projectID: UUID,
        columnID: UUID,
        title: String,
        details: String?,
        priority: TaskPriority,
        dueOn: Date?
    ) throws -> WorkspaceTaskValue {
        let taskTitle = try requireTitle(title, invalid: .invalidTaskTitle)
        return try mutate { context in
            let project = try requireProject(id: projectID, in: context)
            try repairDuplicateCompletionColumns(in: project)
            let column = try requireColumn(id: columnID, in: context)
            guard column.project?.id == projectID else {
                throw BoardRepositoryError.columnProjectMismatch(columnID: columnID)
            }

            let timestamp = now()
            let task = BoardTask(
                title: taskTitle,
                details: details,
                priority: priority,
                dueAt: dueOn.map { calendar.startOfDay(for: $0) },
                sortOrder: 0,
                project: project,
                column: column,
                createdAt: timestamp,
                modifiedAt: timestamp
            )
            context.insert(task)
            assignSortOrder(to: task, among: column.tasks ?? [], beforeTaskID: nil)
            applyCompletionAutomagic(for: task, previousColumn: nil, currentColumn: column, timestamp: timestamp)
            project.modifiedAt = timestamp
            return WorkspaceTaskValue(task)
        }
    }

    public func renameTask(id: UUID, title: String) throws -> WorkspaceTaskValue {
        let taskTitle = try requireTitle(title, invalid: .invalidTaskTitle)
        return try updateTask(id: id) { $0.title = taskTitle }
    }

    /// Keeps line breaks inside the description and drops blank lines around it; a
    /// description without visible text is removed.
    public func setTaskDetails(id: UUID, details: String?) throws -> WorkspaceTaskValue {
        let trimmed = details?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stored = try requireBody(trimmed)
        return try updateTask(id: id) { $0.details = stored.isEmpty ? nil : stored }
    }

    public func setTaskPriority(id: UUID, priority: TaskPriority) throws -> WorkspaceTaskValue {
        try updateTask(id: id) { $0.priority = priority }
    }

    /// Stores the due day as local midnight, like a new task; `nil` removes the due date.
    public func setTaskDueDate(id: UUID, dueOn: Date?) throws -> WorkspaceTaskValue {
        let dueAt = dueOn.map { calendar.startOfDay(for: $0) }
        return try updateTask(id: id) { $0.dueAt = dueAt }
    }

    public func moveTask(id: UUID, toColumnID: UUID, beforeTaskID: UUID?) throws -> WorkspaceTaskValue {
        try mutate { context in
            let task = try requireTask(id: id, in: context)
            guard let project = task.project else {
                throw BoardRepositoryError.taskNotFound(id)
            }
            try repairDuplicateCompletionColumns(in: project)
            let destination = try requireColumn(id: toColumnID, in: context)
            guard destination.project?.id == project.id else {
                throw BoardRepositoryError.columnProjectMismatch(columnID: toColumnID)
            }

            let timestamp = now()
            let previousColumn = task.column
            task.column = destination
            assignSortOrder(to: task, among: destination.tasks ?? [task], beforeTaskID: beforeTaskID)
            applyCompletionAutomagic(for: task, previousColumn: previousColumn, currentColumn: destination, timestamp: timestamp)
            task.modifiedAt = timestamp
            project.modifiedAt = timestamp
            return WorkspaceTaskValue(task)
        }
    }

    public func setTaskCompleted(id: UUID, isCompleted: Bool) throws -> TaskCompletionChange {
        try mutate { context in
            let task = try requireTask(id: id, in: context)
            let needsHint = try applyCompletion(isCompleted, to: task)
            return TaskCompletionChange(task: WorkspaceTaskValue(task), needsDefaultColumnsHint: needsHint)
        }
    }

    /// Completes an open task and returns a receipt for an exact, conflict-checked undo.
    /// A task already completed elsewhere throws `taskAlreadyCompleted` and stays untouched,
    /// so no caller can claim (and later undo) a completion it did not make.
    public func completeTask(id: UUID) throws -> BoardTaskCompletionReceipt {
        try mutate { context in
            let task = try requireTask(id: id, in: context)
            guard task.completedAt == nil else {
                throw BoardRepositoryError.taskAlreadyCompleted(id)
            }
            let previousColumnID = task.column?.id
            let previousSortOrder = task.sortOrder
            _ = try applyCompletion(true, to: task)
            return BoardTaskCompletionReceipt(
                taskID: task.id,
                title: task.title,
                previousColumnID: previousColumnID,
                previousSortOrder: previousSortOrder,
                completedAt: task.completedAt,
                completedColumnID: task.column?.id,
                completedSortOrder: task.sortOrder
            )
        }
    }

    /// Reverts a completion to the state captured in `receipt`: open again, in its original
    /// column and position (first open column if that column is gone). Throws
    /// `completionUndoConflict` without changing anything when the task was edited since.
    @discardableResult
    public func undoTaskCompletion(_ receipt: BoardTaskCompletionReceipt) throws -> WorkspaceTaskValue {
        try mutate { context in
            let task = try requireTask(id: receipt.taskID, in: context)
            guard let project = task.project else {
                throw BoardRepositoryError.taskNotFound(receipt.taskID)
            }
            guard task.completedAt != nil,
                  task.completedAt == receipt.completedAt,
                  task.column?.id == receipt.completedColumnID,
                  task.sortOrder == receipt.completedSortOrder
            else {
                throw BoardRepositoryError.completionUndoConflict(receipt.taskID)
            }
            let timestamp = now()
            let columns = (project.columns ?? []).stableSorted(order: \.sortOrder, id: \.id)
            let original = columns.first { $0.id == receipt.previousColumnID && $0.resolvedRole != .completion }
            let firstOpen = columns.first { $0.resolvedRole != .completion }

            task.completedAt = nil
            if let original {
                task.column = original
                task.sortOrder = receipt.previousSortOrder
            } else if task.column?.resolvedRole == .completion, let firstOpen {
                task.column = firstOpen
                assignSortOrder(to: task, among: firstOpen.tasks ?? [task], beforeTaskID: nil)
            }
            task.modifiedAt = timestamp
            project.modifiedAt = timestamp
            return WorkspaceTaskValue(task)
        }
    }

    /// Shared completion rule: completing moves into the completion column, reopening
    /// out of it into the first open column. Returns whether the default-columns hint applies.
    private func applyCompletion(_ isCompleted: Bool, to task: BoardTask) throws -> Bool {
        guard let project = task.project else {
            throw BoardRepositoryError.taskNotFound(task.id)
        }
        try repairDuplicateCompletionColumns(in: project)
        let timestamp = now()
        let columns = (project.columns ?? []).stableSorted(order: \.sortOrder, id: \.id)
        let completion = columns.first { $0.resolvedRole == .completion }
        let firstOpen = columns.first { $0.resolvedRole != .completion }
        var needsHint = false

        if isCompleted {
            if task.completedAt == nil {
                task.completedAt = timestamp
            }
            if let completion, task.column?.id != completion.id {
                task.column = completion
                assignSortOrder(to: task, among: completion.tasks ?? [task], beforeTaskID: nil)
            } else if completion == nil {
                needsHint = true
            }
        } else {
            task.completedAt = nil
            if task.column?.resolvedRole == .completion, let firstOpen {
                task.column = firstOpen
                assignSortOrder(to: task, among: firstOpen.tasks ?? [task], beforeTaskID: nil)
            }
        }

        task.modifiedAt = timestamp
        project.modifiedAt = timestamp
        return needsHint
    }

    public func deleteTask(id: UUID) throws {
        try mutate { context in
            let task = try requireTask(id: id, in: context)
            if let project = task.project {
                try repairDuplicateCompletionColumns(in: project)
                project.modifiedAt = now()
            }
            deleteTaskGraph(task, in: context)
        }
    }

    public func deleteProject(id: UUID) throws {
        try mutate { context in
            let project = try requireProject(id: id, in: context)
            var deletedAttachmentIDs = Set<UUID>()
            for task in project.tasks ?? [] {
                deleteTaskGraph(task, in: context, deletedAttachmentIDs: &deletedAttachmentIDs)
            }
            for attachment in project.attachments ?? [] where deletedAttachmentIDs.insert(attachment.id).inserted {
                context.delete(attachment)
            }
            for note in project.notes ?? [] {
                for attachment in note.attachments ?? [] where deletedAttachmentIDs.insert(attachment.id).inserted {
                    context.delete(attachment)
                }
                (note.noteTags ?? []).forEach(context.delete)
                context.delete(note)
            }
            (project.calendarEvents ?? []).forEach(context.delete)
            (project.columns ?? []).forEach(context.delete)
            context.delete(project)
        }
    }

    public func createColumn(
        projectID: UUID,
        title: String,
        role: BoardColumnRole
    ) throws -> BoardColumnValue {
        let columnTitle = try requireTitle(title, invalid: .invalidColumnTitle)
        return try mutate { context in
            let project = try requireProject(id: projectID, in: context)
            try repairDuplicateCompletionColumns(in: project)
            let timestamp = now()
            let column = BoardColumn(
                title: columnTitle,
                sortOrder: 0,
                role: BoardColumnRole.none.rawValue,
                project: project,
                createdAt: timestamp,
                modifiedAt: timestamp
            )
            context.insert(column)
            assignColumnSortOrder(to: column, among: project.columns ?? [column], beforeColumnID: nil)
            if role == .completion {
                promoteCompletionColumn(column, in: project, timestamp: timestamp)
            }
            project.modifiedAt = timestamp
            return BoardColumnValue(column)
        }
    }

    public func renameColumn(id: UUID, title: String) throws -> BoardColumnValue {
        let columnTitle = try requireTitle(title, invalid: .invalidColumnTitle)
        return try mutate { context in
            let column = try requireColumn(id: id, in: context)
            guard let project = column.project else {
                throw BoardRepositoryError.columnNotFound(id)
            }
            try repairDuplicateCompletionColumns(in: project)
            let timestamp = now()
            column.title = columnTitle
            column.modifiedAt = timestamp
            project.modifiedAt = timestamp
            return BoardColumnValue(column)
        }
    }

    public func setColumnRole(id: UUID, role: BoardColumnRole) throws -> BoardColumnValue {
        try mutate { context in
            let column = try requireColumn(id: id, in: context)
            guard let project = column.project else {
                throw BoardRepositoryError.columnNotFound(id)
            }
            try repairDuplicateCompletionColumns(in: project)
            let timestamp = now()
            if role == .completion {
                promoteCompletionColumn(column, in: project, timestamp: timestamp)
            } else {
                column.role = BoardColumnRole.none.rawValue
                column.modifiedAt = timestamp
                project.modifiedAt = timestamp
            }
            return BoardColumnValue(column)
        }
    }

    public func moveColumn(id: UUID, beforeColumnID: UUID?) throws -> BoardColumnValue {
        try mutate { context in
            let column = try requireColumn(id: id, in: context)
            guard let project = column.project else {
                throw BoardRepositoryError.columnNotFound(id)
            }
            try repairDuplicateCompletionColumns(in: project)
            if let beforeColumnID {
                let sibling = try requireColumn(id: beforeColumnID, in: context)
                guard sibling.project?.id == project.id else {
                    throw BoardRepositoryError.columnProjectMismatch(columnID: beforeColumnID)
                }
            }
            let timestamp = now()
            assignColumnSortOrder(to: column, among: project.columns ?? [column], beforeColumnID: beforeColumnID)
            column.modifiedAt = timestamp
            project.modifiedAt = timestamp
            return BoardColumnValue(column)
        }
    }

    public func deleteColumn(id: UUID, reassignTasksTo destinationColumnID: UUID?) throws {
        try mutate { context in
            let column = try requireColumn(id: id, in: context)
            guard let project = column.project else {
                throw BoardRepositoryError.columnNotFound(id)
            }
            try repairDuplicateCompletionColumns(in: project)
            let tasksInColumn = (project.tasks ?? []).filter { $0.column?.id == column.id }
            if tasksInColumn.isEmpty == false {
                guard let destinationColumnID, destinationColumnID != column.id else {
                    throw BoardRepositoryError.columnDestinationRequired
                }
                let destination = try requireColumn(id: destinationColumnID, in: context)
                guard destination.project?.id == project.id else {
                    throw BoardRepositoryError.columnProjectMismatch(columnID: destinationColumnID)
                }
                let timestamp = now()
                for task in tasksInColumn.stableSorted(order: \.sortOrder, id: \.id) {
                    let previousColumn = task.column
                    task.column = destination
                    assignSortOrder(to: task, among: destination.tasks ?? [task], beforeTaskID: nil)
                    applyCompletionAutomagic(
                        for: task,
                        previousColumn: previousColumn,
                        currentColumn: destination,
                        timestamp: timestamp
                    )
                    task.modifiedAt = timestamp
                }
            }
            let timestamp = now()
            context.delete(column)
            project.modifiedAt = timestamp
        }
    }

    func mutate<Result>(_ body: (ModelContext) throws -> Result) throws -> Result {
        try ensureWritable()
        let context = ModelContext(container)
        let result: Result
        do {
            result = try body(context)
            try contextSaver(context)
        } catch {
            context.rollback()
            throw error
        }
        changeObserver?()
        return result
    }

    private func ensureWritable() throws {
        switch availability.availability() {
        case .writable:
            return
        case .transferInProgress:
            throw BoardRepositoryError.transferInProgress
        case .backupInProgress:
            throw BoardRepositoryError.backupInProgress
        case .readOnly:
            throw BoardRepositoryError.readOnlySession
        }
    }

    private func loadBoard(
        projectID: UUID,
        in context: ModelContext,
        repairingOrphans: Bool
    ) throws -> BoardGraphValue? {
        guard let project = try fetchProject(id: projectID, in: context) else {
            return nil
        }
        if repairingOrphans {
            _ = try repairColumnOrphans(in: project)
        }
        return try boardGraph(from: project, in: context)
    }

    private func boardGraph(from project: Project, in context: ModelContext) throws -> BoardGraphValue {
        let columns = (project.columns ?? []).stableSorted(order: \.sortOrder, id: \.id)
        let tasks = (project.tasks ?? []).stableSorted(order: \.sortOrder, id: \.id)
        let taskIDs = Set(tasks.map(\.id))
        let tags = try context.fetch(FetchDescriptor<Tag>())
            .sorted { lhs, rhs in
                if lhs.name == rhs.name {
                    return lhs.id.uuidString < rhs.id.uuidString
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        let taskTags = try context.fetch(FetchDescriptor<TaskTag>())
            .filter { taskTag in
                guard let taskID = taskTag.task?.id else { return false }
                return taskIDs.contains(taskID)
            }
            .sorted { lhs, rhs in
                if lhs.createdAt == rhs.createdAt {
                    return lhs.id.uuidString < rhs.id.uuidString
                }
                return lhs.createdAt < rhs.createdAt
            }
        let subtasks = tasks
            .flatMap { $0.subtasks ?? [] }
            .stableSorted(order: \.sortOrder, id: \.id)
        return BoardGraphValue(
            project: ProjectValue(project),
            columns: columns.map(BoardColumnValue.init),
            tasks: tasks.map(WorkspaceTaskValue.init),
            tags: tags.map(TagValue.init),
            taskTags: taskTags.map(TaskTagValue.init),
            subtasks: subtasks.map(SubtaskValue.init)
        )
    }

    private func insertDefaultColumns(
        _ titles: BoardDefaultColumnTitles,
        into project: Project,
        at timestamp: Date,
        context: ModelContext
    ) {
        let values: [(String, Double, BoardColumnRole)] = [
            (titles.first, 1, .none),
            (titles.second, 2, .none),
            (titles.completion, 3, .completion),
        ]
        for (title, sortOrder, role) in values {
            context.insert(BoardColumn(
                title: title,
                sortOrder: sortOrder,
                role: role.rawValue,
                project: project,
                createdAt: timestamp,
                modifiedAt: timestamp
            ))
        }
    }

    private func repairColumnOrphans(in project: Project) throws -> Bool {
        let columns = (project.columns ?? []).stableSorted(order: \.sortOrder, id: \.id)
        guard let firstColumn = columns.first else { return false }
        let orphans = (project.tasks ?? []).filter { $0.column == nil }
        guard orphans.isEmpty == false else { return false }
        for task in orphans.stableSorted(order: \.sortOrder, id: \.id) {
            task.column = firstColumn
            assignSortOrder(to: task, among: firstColumn.tasks ?? [task], beforeTaskID: nil)
            task.modifiedAt = now()
            project.modifiedAt = now()
        }
        return true
    }

    private func repairDuplicateCompletionColumns(in project: Project) throws {
        let completions = (project.columns ?? []).stableSorted(order: \.sortOrder, id: \.id)
            .filter { $0.resolvedRole == .completion }
        guard completions.count > 1 else { return }
        for column in completions.dropFirst() {
            column.role = BoardColumnRole.none.rawValue
            column.modifiedAt = now()
        }
        project.modifiedAt = now()
    }

    private func promoteCompletionColumn(_ column: BoardColumn, in project: Project, timestamp: Date) {
        for sibling in project.columns ?? [] {
            if sibling.id == column.id {
                sibling.role = BoardColumnRole.completion.rawValue
                sibling.modifiedAt = timestamp
            } else if sibling.resolvedRole == .completion {
                sibling.role = BoardColumnRole.none.rawValue
                sibling.modifiedAt = timestamp
            }
        }
        project.modifiedAt = timestamp
    }

    private func applyCompletionAutomagic(
        for task: BoardTask,
        previousColumn: BoardColumn?,
        currentColumn: BoardColumn,
        timestamp: Date
    ) {
        let previousRole = previousColumn?.resolvedRole ?? .none
        let currentRole = currentColumn.resolvedRole
        if currentRole == .completion, previousRole != .completion, task.completedAt == nil {
            task.completedAt = timestamp
        } else if currentRole != .completion, previousRole == .completion {
            task.completedAt = nil
        }
    }

    private func deleteTaskGraph(
        _ task: BoardTask,
        in context: ModelContext,
        deletedAttachmentIDs: inout Set<UUID>
    ) {
        (task.subtasks ?? []).forEach(context.delete)
        (task.taskTags ?? []).forEach(context.delete)
        for attachment in task.attachments ?? [] where deletedAttachmentIDs.insert(attachment.id).inserted {
            context.delete(attachment)
        }
        context.delete(task)
    }

    private func deleteTaskGraph(_ task: BoardTask, in context: ModelContext) {
        var deletedAttachmentIDs = Set<UUID>()
        deleteTaskGraph(task, in: context, deletedAttachmentIDs: &deletedAttachmentIDs)
    }

    func requireTitle(_ value: String, invalid: BoardRepositoryError) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard containsVisibleContent(trimmed) else { throw invalid }
        guard trimmed.count <= Self.maxTitleLength else { throw BoardRepositoryError.titleTooLong }
        return trimmed
    }

    private func containsVisibleContent(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !CharacterSet.controlCharacters.contains(scalar)
                && !scalar.properties.isDefaultIgnorableCodePoint
        }
    }

    func requireProject(id: UUID, in context: ModelContext) throws -> Project {
        guard let project = try fetchProject(id: id, in: context) else {
            throw BoardRepositoryError.projectNotFound(id)
        }
        return project
    }

    private func requireColumn(id: UUID, in context: ModelContext) throws -> BoardColumn {
        var descriptor = FetchDescriptor<BoardColumn>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let column = try context.fetch(descriptor).first else {
            throw BoardRepositoryError.columnNotFound(id)
        }
        return column
    }

    /// Changes a single field of a task, so an edit never writes back fields it did not touch.
    private func updateTask(id: UUID, _ change: (BoardTask) -> Void) throws -> WorkspaceTaskValue {
        try mutate { context in
            let task = try requireTask(id: id, in: context)
            let timestamp = now()
            change(task)
            task.modifiedAt = timestamp
            task.project?.modifiedAt = timestamp
            return WorkspaceTaskValue(task)
        }
    }

    func requireTask(id: UUID, in context: ModelContext) throws -> BoardTask {
        var descriptor = FetchDescriptor<BoardTask>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let task = try context.fetch(descriptor).first else {
            throw BoardRepositoryError.taskNotFound(id)
        }
        return task
    }

    func requireTag(id: UUID, in context: ModelContext) throws -> Tag {
        var descriptor = FetchDescriptor<Tag>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let tag = try context.fetch(descriptor).first else {
            throw BoardRepositoryError.tagNotFound(id)
        }
        return tag
    }

    func requireSubtask(id: UUID, in context: ModelContext) throws -> Subtask {
        var descriptor = FetchDescriptor<Subtask>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let subtask = try context.fetch(descriptor).first else {
            throw BoardRepositoryError.subtaskNotFound(id)
        }
        return subtask
    }

    func requireTagColor(_ value: String) throws -> BoardTagColor {
        guard let color = BoardTagColor(rawValue: value) else {
            throw BoardRepositoryError.invalidTagColor
        }
        return color
    }

    func fetchProject(id: UUID, in context: ModelContext) throws -> Project? {
        var descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
}

extension BoardRepository {
    func nextSortOrder<Model>(
        in models: [Model],
        order: KeyPath<Model, Double>,
        id: KeyPath<Model, UUID>
    ) -> Double {
        let sorted = models.stableSorted(order: order, id: id)
        return (sorted.last.map { $0[keyPath: order] } ?? 0) + 1
    }
}

extension Array {
    func stableSorted(order: KeyPath<Element, Double>, id: KeyPath<Element, UUID>) -> [Element] {
        sorted { lhs, rhs in
            let left = lhs[keyPath: order]
            let right = rhs[keyPath: order]
            if left == right {
                return lhs[keyPath: id].uuidString < rhs[keyPath: id].uuidString
            }
            return left < right
        }
    }
}

extension ProjectValue {
    init(_ project: Project) {
        self.init(
            id: project.id,
            title: project.title,
            details: project.details,
            sortOrder: project.sortOrder,
            isArchived: project.isArchived,
            createdAt: project.createdAt,
            modifiedAt: project.modifiedAt
        )
    }
}

private extension BoardColumnValue {
    init(_ column: BoardColumn) {
        self.init(
            id: column.id,
            title: column.title,
            sortOrder: column.sortOrder,
            createdAt: column.createdAt,
            modifiedAt: column.modifiedAt,
            projectID: column.project?.id,
            role: column.resolvedRole
        )
    }
}

extension WorkspaceTaskValue {
    init(_ task: BoardTask) {
        self.init(
            id: task.id,
            title: task.title,
            details: task.details,
            priority: task.priority,
            dueAt: task.dueAt,
            completedAt: task.completedAt,
            sortOrder: task.sortOrder,
            createdAt: task.createdAt,
            modifiedAt: task.modifiedAt,
            projectID: task.project?.id,
            columnID: task.column?.id
        )
    }
}

private extension TagValue {
    init(_ tag: Tag) {
        self.init(
            id: tag.id,
            name: tag.name,
            colorValue: tag.colorValue,
            createdAt: tag.createdAt,
            modifiedAt: tag.modifiedAt
        )
    }
}

private extension TaskTagValue {
    init(_ taskTag: TaskTag) {
        self.init(
            id: taskTag.id,
            createdAt: taskTag.createdAt,
            modifiedAt: taskTag.modifiedAt,
            taskID: taskTag.task?.id,
            tagID: taskTag.tag?.id
        )
    }
}

private extension SubtaskValue {
    init(_ subtask: Subtask) {
        self.init(
            id: subtask.id,
            title: subtask.title,
            isCompleted: subtask.isCompleted,
            sortOrder: subtask.sortOrder,
            createdAt: subtask.createdAt,
            modifiedAt: subtask.modifiedAt,
            taskID: subtask.task?.id
        )
    }
}
