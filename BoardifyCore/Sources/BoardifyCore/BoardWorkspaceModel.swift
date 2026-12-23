import Foundation
import OSLog
import Observation

@MainActor
@Observable
public final class BoardWorkspaceModel {
    public private(set) var projects: [ProjectValue] = []
    /// Open tasks per project for the sidebar, refreshed with every reload.
    private var openTaskCounts: [UUID: Int] = [:]
    private var attachmentCounts: [UUID: Int] = [:]
    public private(set) var selectedProjectID: UUID?
    /// Scene navigation (overview + which project is revealed). Slice 2 only —
    /// Today / Notes / Calendar *content* belongs in dedicated models later.
    /// Every workspace model starts at Today, the fixed place the app opens to.
    public private(set) var rootDestination: BoardRootDestination? = .today
    /// In-project segment; resets to `.board` on project / profile change.
    public private(set) var projectSurface: BoardProjectSurface = .board
    public private(set) var board: BoardGraphValue?
    public private(set) var columns: [BoardColumnPresentation] = []
    public private(set) var availability: BoardMutationAvailability = .writable
    public private(set) var banner: BoardWorkspaceBanner = .none
    public private(set) var loadState: BoardWorkspaceLoadState = .ready
    public internal(set) var lastMutationError: BoardRepositoryError?
    public private(set) var workspaceEpoch = 0
    private var hasLoadedProjects = false
    public private(set) var needsDefaultColumnsHint = false
    public var presentsCreateProject = false
    public var presentsCreateTask = false
    public var presentsCreateColumn = false
    public var columnBeingEdited: BoardColumnValue?
    /// The task whose detail is open. It changes only through `showTask(_:)`, `openTask(id:)`
    /// or when the task disappears, so no typed text is dropped on the way.
    public internal(set) var taskBeingEdited: WorkspaceTaskValue?
    /// The typed title and description of the open task, kept here and not in the view, so
    /// switching tasks or projects can save them first and keep them when that is refused.
    public var taskDrafts: TaskTextDrafts?
    /// What the user typed into the search of the shown project; board, notes and calendar
    /// filter by it. It ends when another project or workspace shows.
    public var searchText = ""

    public var projectSearch: ProjectSearch { ProjectSearch(searchText) }

    /// The columns the board shows: all cards, or those the search finds.
    public var visibleColumns: [BoardColumnPresentation] {
        projectSearch.columns(columns, in: board)
    }
    /// Called after a due date was saved in the app; the daily digest asks for permission then.
    @ObservationIgnored public var onDueDateSaved: (@MainActor () -> Void)?
    /// Called after the user completed an open task in the app: checked off or moved into the
    /// completion column. The rating request counts these.
    @ObservationIgnored public var onTaskCompleted: (@MainActor () -> Void)?

    public var canMutate: Bool { availability == .writable }

    public var presentsMutationError: Bool {
        get { lastMutationError != nil }
        set {
            if newValue == false {
                lastMutationError = nil
            }
        }
    }

    public var selectedProjectBinding: UUID? {
        get { selectedProjectID }
        set { selectProject(newValue) }
    }

    public var rootDestinationBinding: BoardRootDestination? {
        get { rootDestination }
        set { selectRootDestination(newValue) }
    }

    public var projectSurfaceBinding: BoardProjectSurface {
        get { projectSurface }
        set { selectProjectSurface(newValue) }
    }

    public var selectedProject: ProjectValue? {
        guard let selectedProjectID else { return nil }
        return projects.first { $0.id == selectedProjectID }
    }

    public var hasNoProjects: Bool { projects.isEmpty }

    public func openTaskCount(forProject id: UUID) -> Int {
        openTaskCounts[id] ?? 0
    }

    /// The attachments of a task on the shown board, for its card.
    public func attachmentCount(forTask id: UUID) -> Int {
        attachmentCounts[id] ?? 0
    }

    public var selectedProjectHasNoColumns: Bool {
        board != nil && columns.isEmpty
    }

    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "BoardWorkspaceModel")
    let session: ProfileSession
    private let selectionStore: any BoardProjectSelectionStoring
    private let openTaskCounter: @MainActor (BoardRepository, [UUID]) throws -> [UUID: Int]
    private let attachmentCounter: @MainActor (BoardRepository, UUID) throws -> [UUID: Int]
    private var lastActiveKind: WorkspaceStoreKind

    public init(
        session: ProfileSession,
        selectionStore: any BoardProjectSelectionStoring = AppGroupBoardProjectSelectionStore(),
        openTaskCounter: @escaping @MainActor (BoardRepository, [UUID]) throws -> [UUID: Int] = { board, projectIDs in
            try board.countOpenTasks(inProjects: projectIDs)
        },
        attachmentCounter: @escaping @MainActor (BoardRepository, UUID) throws -> [UUID: Int] = { board, projectID in
            try board.countTaskAttachments(inProject: projectID)
        }
    ) {
        self.session = session
        self.selectionStore = selectionStore
        self.openTaskCounter = openTaskCounter
        self.attachmentCounter = attachmentCounter
        lastActiveKind = session.activeKind
    }

    public func reload() {
        lastMutationError = nil
        syncAvailability()
        if session.activeKind != lastActiveKind {
            lastActiveKind = session.activeKind
            workspaceEpoch += 1
            selectedProjectID = nil
            searchText = ""
            needsDefaultColumnsHint = false
            rootDestination = .today
            projectSurface = .board
        }

        do {
            projects = try session.repositories.board.fetchProjects()
            refreshOpenTaskCounts()
            hasLoadedProjects = true
            loadState = .ready
            restoreOrRepairSelection()
            try loadSelectedBoard()
            refreshTaskBeingEdited()
        } catch {
            projects = []
            openTaskCounts = [:]
            attachmentCounts = [:]
            board = nil
            columns = []
            loadState = .failed
        }
        refreshBanner()
    }

    /// The sidebar's counts are extra: when they cannot be read, the projects stay usable
    /// without numbers.
    private func refreshOpenTaskCounts() {
        do {
            openTaskCounts = try openTaskCounter(session.repositories.board, projects.map(\.id))
        } catch {
            openTaskCounts = [:]
            Self.logger.error("Open task counts could not be read: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
        }
    }

    /// Recounts the attachments of the shown board's tasks, for example after one was added in
    /// the task detail. Like the sidebar's counts they are extra: when they cannot be read, the
    /// cards stay usable without numbers.
    public func refreshAttachmentCounts() {
        guard let projectID = board?.project.id else {
            attachmentCounts = [:]
            return
        }
        do {
            attachmentCounts = try attachmentCounter(session.repositories.board, projectID)
        } catch {
            attachmentCounts = [:]
            Self.logger.error("Attachment counts could not be read: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
        }
    }

    public func selectProject(_ id: UUID?) {
        // Another project closes the open task; its texts are saved first or it stays open.
        if id != selectedProjectID, showTask(nil) == false {
            return
        }
        if id != selectedProjectID {
            searchText = ""
        }
        if id == selectedProjectID {
            if let id {
                rootDestination = .project(id)
            } else if case .project = rootDestination {
                rootDestination = nil
                projectSurface = .board
            }
            return
        }
        selectedProjectID = id
        if let id {
            projectSurface = .board
            rootDestination = .project(id)
        } else if case .project = rootDestination {
            rootDestination = nil
            projectSurface = .board
        }
        selectionStore.save(id, kind: session.activeKind)
        lastMutationError = nil
        needsDefaultColumnsHint = false
        do {
            try loadSelectedBoard()
            loadState = .ready
        } catch {
            board = nil
            columns = []
            attachmentCounts = [:]
            loadState = .failed
        }
        refreshBanner()
    }

    public func selectRootDestination(_ destination: BoardRootDestination?) {
        guard let destination else {
            rootDestination = nil
            return
        }
        switch destination {
        case .today:
            rootDestination = .today
        case .project(let id):
            // A project of another workspace, e.g. from navigation left over after a
            // profile switch, opens Today instead of an empty board.
            guard hasLoadedProjects == false || projects.contains(where: { $0.id == id }) else {
                rootDestination = .today
                return
            }
            selectProject(id)
        }
    }

    /// Shows the task's board with its details open, as a widget link asks for. A task that
    /// no longer exists in this workspace opens Today. Returns whether the task opened.
    @discardableResult
    public func openTask(id: UUID) -> Bool {
        let task: WorkspaceTaskValue?
        do {
            task = try session.repositories.board.fetchTask(id: id)
        } catch {
            task = nil
        }
        guard let projectID = task?.projectID, projects.contains(where: { $0.id == projectID }) else {
            rootDestination = .today
            return false
        }
        // The open task's texts are saved first; a refused one keeps it open.
        guard commitTaskDrafts() else { return false }
        selectProject(projectID)
        projectSurface = .board
        return showTask(id)
    }

    /// Shows the notes of the note's project, as Siri or a shortcut asks for; the notes
    /// model then selects the note. A note that no longer exists opens Today.
    @discardableResult
    public func openNote(id: UUID) -> Bool {
        let note: NoteValue?
        do {
            note = try session.repositories.board.fetchNote(id: id)
        } catch {
            note = nil
        }
        guard let projectID = note?.projectID, projects.contains(where: { $0.id == projectID }) else {
            rootDestination = .today
            return false
        }
        // As in `selectProjectSurface`: the open task closes, a refused draft keeps it open.
        guard showTask(nil) else { return false }
        selectProject(projectID)
        projectSurface = .notes
        return true
    }

    public func selectProjectSurface(_ surface: BoardProjectSurface) {
        // An open task belongs to the board: leaving for notes or the calendar closes it and
        // saves its texts first; a refused one keeps it open with the board in front.
        if surface != .board, showTask(nil) == false {
            return
        }
        if case .project = rootDestination {
            projectSurface = surface
            return
        }
        guard let projectID = selectedProjectID ?? projects.first?.id else { return }
        if selectedProjectID != projectID {
            selectProject(projectID)
        } else {
            rootDestination = .project(projectID)
        }
        projectSurface = surface
    }

    public func createProject(title: String, columnTitles: BoardDefaultColumnTitles) {
        guard canMutate else { return }
        do {
            let graph = try session.repositories.board.createProject(
                title: title,
                details: nil,
                columnTitles: columnTitles
            )
            applySuccessfulMutation(selecting: graph.project.id)
            rootDestination = .project(graph.project.id)
            projectSurface = .board
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidProjectTitle
        }
    }

    /// Names the project together with the workspace that is open now, so a later rename or
    /// deletion cannot reach another workspace.
    public func editRequest(for project: ProjectValue) -> ProjectEditRequest {
        ProjectEditRequest(project: project, kind: session.activeKind, scope: session.activeScope)
    }

    /// Whether the workspace the request was made in is still the open one.
    public func isCurrent(_ request: ProjectEditRequest) -> Bool {
        request.kind == session.activeKind && request.scope == session.activeScope
    }

    public func renameProject(_ request: ProjectEditRequest, title: String) {
        guard isCurrent(request) else {
            lastMutationError = .projectNotFound(request.project.id)
            return
        }
        renameProject(id: request.project.id, title: title)
    }

    public func deleteProject(_ request: ProjectEditRequest) {
        guard isCurrent(request) else {
            lastMutationError = .projectNotFound(request.project.id)
            return
        }
        deleteProject(id: request.project.id)
    }

    public func renameProject(id: UUID, title: String) {
        guard canMutate else { return }
        do {
            _ = try session.repositories.board.renameProject(id: id, title: title)
            applySuccessfulMutation(selecting: selectedProjectID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidProjectTitle
        }
    }

    public func bootstrapDefaultColumns(titles: BoardDefaultColumnTitles) {
        guard canMutate, let selectedProjectID else { return }
        do {
            _ = try session.repositories.board.bootstrapDefaultColumns(
                projectID: selectedProjectID,
                titles: titles
            )
            needsDefaultColumnsHint = false
            applySuccessfulMutation(selecting: selectedProjectID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidColumnTitle
        }
    }

    public func createTask(
        title: String,
        columnID: UUID?,
        priority: TaskPriority,
        dueOn: Date?
    ) {
        guard canMutate, let projectID = selectedProjectID else { return }
        let targetColumnID = columnID ?? columns.first(where: { $0.column.role != .completion })?.id ?? columns.first?.id
        guard let targetColumnID else { return }
        do {
            _ = try session.repositories.board.createTask(
                projectID: projectID,
                columnID: targetColumnID,
                title: title,
                details: nil,
                priority: priority,
                dueOn: dueOn
            )
            applySuccessfulMutation(selecting: projectID)
            if dueOn != nil {
                onDueDateSaved?()
            }
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidTaskTitle
        }
    }

    /// Saves a title edited in the open task detail. An empty draft returns to the stored
    /// title; a refused one stays as typed and its reason is returned instead of being
    /// shown on the board, so the detail can keep the draft and explain the refusal.
    public func commitTaskTitle(_ draft: inout String, taskID: UUID) -> TaskTextCommit {
        guard let stored = board?.tasks.first(where: { $0.id == taskID })?.title else {
            return .refused(.taskNotFound(taskID))
        }
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false, trimmed != stored else {
            draft = stored
            return .unchanged
        }
        guard canMutate else {
            return .refused(.readOnlySession)
        }
        do {
            let renamed = try session.repositories.board.renameTask(id: taskID, title: trimmed)
            applySuccessfulMutation(selecting: selectedProjectID)
            refreshTaskBeingEdited(taskID: taskID)
            draft = renamed.title
            return .saved
        } catch let error as BoardRepositoryError {
            return .refused(error)
        } catch {
            return .refused(.invalidTaskTitle)
        }
    }

    /// Saves an edited description once editing ends. A draft without visible text removes
    /// the description; a refused draft stays as typed.
    public func commitTaskDetails(_ draft: inout String, taskID: UUID) -> TaskTextCommit {
        guard let task = board?.tasks.first(where: { $0.id == taskID }) else {
            return .refused(.taskNotFound(taskID))
        }
        let stored = task.details ?? ""
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != stored else {
            draft = stored
            return .unchanged
        }
        guard canMutate else {
            return .refused(.readOnlySession)
        }
        do {
            let saved = try session.repositories.board.setTaskDetails(id: taskID, details: trimmed)
            applySuccessfulMutation(selecting: selectedProjectID)
            refreshTaskBeingEdited(taskID: taskID)
            draft = saved.details ?? ""
            return .saved
        } catch let error as BoardRepositoryError {
            return .refused(error)
        } catch {
            return .refused(.bodyTooLong)
        }
    }

    public func setTaskPriority(id: UUID, priority: TaskPriority) {
        editTask(id: id) { try $0.setTaskPriority(id: id, priority: priority) }
    }

    public func setTaskDueDate(id: UUID, dueOn: Date?) {
        let saved = editTask(id: id) { try $0.setTaskDueDate(id: id, dueOn: dueOn) }
        if saved, dueOn != nil {
            onDueDateSaved?()
        }
    }

    public func moveTaskToColumn(id: UUID, columnID: UUID) {
        moveTasks(sources: [id], destinationColumnID: columnID, position: .end)
    }

    public func moveTasks(
        sources: [UUID],
        destinationColumnID: UUID,
        position: BoardReorderPosition
    ) {
        guard canMutate else { return }
        let tasks = board?.tasks ?? []
        // While the search hides cards, the end of a column is the end of what it shows.
        let position = ProjectSearch.storedPosition(
            position, inColumn: destinationColumnID, shown: visibleColumns, stored: columns, moving: sources
        )
        guard let planned = BoardTaskMovePlanner.plannedMove(
            sources: sources,
            destinationColumnID: destinationColumnID,
            position: position,
            tasks: tasks
        ) else {
            return
        }
        let wasOpen = tasks.first { $0.id == planned.taskID }?.completedAt == nil
        do {
            let moved = try session.repositories.board.moveTask(
                id: planned.taskID,
                toColumnID: planned.toColumnID,
                beforeTaskID: planned.beforeTaskID
            )
            applySuccessfulMutation(selecting: selectedProjectID)
            if wasOpen, moved.completedAt != nil {
                onTaskCompleted?()
            }
        } catch let error as BoardRepositoryError {
            lastMutationError = error
            reload()
        } catch {
            lastMutationError = .taskNotFound(planned.taskID)
            reload()
        }
    }

    public func setTaskCompleted(id: UUID, isCompleted: Bool) {
        guard canMutate else { return }
        let wasCompleted = (board?.tasks.first { $0.id == id } ?? taskBeingEdited.flatMap { $0.id == id ? $0 : nil })?.completedAt != nil
        do {
            let change = try session.repositories.board.setTaskCompleted(id: id, isCompleted: isCompleted)
            needsDefaultColumnsHint = change.needsDefaultColumnsHint
            applySuccessfulMutation(selecting: selectedProjectID)
            if isCompleted, wasCompleted == false, change.task.completedAt != nil {
                onTaskCompleted?()
            }
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .taskNotFound(id)
        }
    }

    /// Returns whether the task is gone; a failure is kept in `lastMutationError`.
    @discardableResult
    public func deleteTask(id: UUID) -> Bool {
        guard canMutate else { return false }
        do {
            try session.repositories.board.deleteTask(id: id)
            applySuccessfulMutation(selecting: selectedProjectID)
            return true
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .taskNotFound(id)
        }
        return false
    }

    public func createColumn(title: String, role: BoardColumnRole) {
        guard canMutate, let projectID = selectedProjectID else { return }
        do {
            _ = try session.repositories.board.createColumn(projectID: projectID, title: title, role: role)
            applySuccessfulMutation(selecting: projectID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidColumnTitle
        }
    }

    public func saveColumn(id: UUID, title: String, role: BoardColumnRole) {
        guard canMutate else { return }
        do {
            _ = try session.repositories.board.renameColumn(id: id, title: title)
            _ = try session.repositories.board.setColumnRole(id: id, role: role)
            applySuccessfulMutation(selecting: selectedProjectID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidColumnTitle
        }
    }

    public func deleteColumn(id: UUID, reassignTasksTo destinationColumnID: UUID?) {
        guard canMutate else { return }
        do {
            try session.repositories.board.deleteColumn(id: id, reassignTasksTo: destinationColumnID)
            applySuccessfulMutation(selecting: selectedProjectID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .columnNotFound(id)
        }
    }

    public func moveColumn(id: UUID, beforeColumnID: UUID?) {
        moveColumns(sources: [id], position: beforeColumnID.map(BoardReorderPosition.before) ?? .end)
    }

    public func moveColumns(sources: [UUID], position: BoardReorderPosition) {
        guard canMutate else { return }
        guard let planned = BoardColumnMovePlanner.plannedMove(
            sources: sources,
            position: position,
            columns: columns.map(\.column)
        ) else {
            return
        }
        do {
            _ = try session.repositories.board.moveColumn(
                id: planned.columnID,
                beforeColumnID: planned.beforeColumnID
            )
            applySuccessfulMutation(selecting: selectedProjectID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
            reload()
        } catch {
            lastMutationError = .columnNotFound(planned.columnID)
            reload()
        }
    }

    public func shiftColumn(id: UUID, direction: BoardColumnShiftDirection) {
        guard let planned = BoardColumnMovePlanner.plannedShift(
            columnID: id,
            direction: direction,
            columns: columns.map(\.column)
        ) else {
            return
        }
        moveColumn(id: planned.columnID, beforeColumnID: planned.beforeColumnID)
    }

    public func tags(for taskID: UUID) -> [BoardTaskTagPresentation] {
        guard let board else { return [] }
        let assignedIDs = Set(
            board.taskTags
                .filter { $0.taskID == taskID }
                .compactMap(\.tagID)
        )
        return board.tags
            .filter { assignedIDs.contains($0.id) }
            .map(BoardTaskTagPresentation.init)
    }

    public func availableTags(for taskID: UUID) -> [TagValue] {
        guard let board else { return [] }
        let assignedIDs = Set(
            board.taskTags
                .filter { $0.taskID == taskID }
                .compactMap(\.tagID)
        )
        return board.tags.filter { assignedIDs.contains($0.id) == false }
    }

    public func subtasks(for taskID: UUID) -> [SubtaskValue] {
        guard let board else { return [] }
        return board.subtasks.filter { $0.taskID == taskID }
    }

    public func subtaskProgress(for taskID: UUID) -> BoardSubtaskProgress {
        let items = subtasks(for: taskID)
        return BoardSubtaskProgress(
            completed: items.filter(\.isCompleted).count,
            total: items.count
        )
    }

    public func createTag(name: String, colorValue: String) {
        guard canMutate else { return }
        do {
            _ = try session.repositories.board.createTag(name: name, colorValue: colorValue)
            applySuccessfulMutation(selecting: selectedProjectID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidTagName
        }
    }

    /// Creates a tag and assigns exactly that tag to the task in one save, also when another
    /// tag has the same name. Returns the new tag, or `nil` if neither was stored.
    @discardableResult
    public func createAndAssignTag(taskID: UUID, name: String, colorValue: String) -> TagValue? {
        guard canMutate else { return nil }
        do {
            let created = try session.repositories.board.createTag(name: name, colorValue: colorValue, assigningTo: taskID)
            applySuccessfulMutation(selecting: selectedProjectID)
            refreshTaskBeingEdited(taskID: taskID)
            return created
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidTagName
        }
        return nil
    }

    public func updateTag(id: UUID, name: String, colorValue: String) {
        guard canMutate else { return }
        do {
            _ = try session.repositories.board.updateTag(id: id, name: name, colorValue: colorValue)
            applySuccessfulMutation(selecting: selectedProjectID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidTagName
        }
    }

    public func deleteTag(id: UUID) {
        guard canMutate else { return }
        do {
            try session.repositories.board.deleteTag(id: id)
            applySuccessfulMutation(selecting: selectedProjectID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .tagNotFound(id)
        }
    }

    public func assignTag(taskID: UUID, tagID: UUID) {
        guard canMutate else { return }
        do {
            _ = try session.repositories.board.assignTag(taskID: taskID, tagID: tagID)
            applySuccessfulMutation(selecting: selectedProjectID)
            refreshTaskBeingEdited(taskID: taskID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .tagNotFound(tagID)
        }
    }

    public func unassignTag(taskID: UUID, tagID: UUID) {
        guard canMutate else { return }
        do {
            try session.repositories.board.unassignTag(taskID: taskID, tagID: tagID)
            applySuccessfulMutation(selecting: selectedProjectID)
            refreshTaskBeingEdited(taskID: taskID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .tagNotFound(tagID)
        }
    }

    public func createSubtask(taskID: UUID, title: String) {
        guard canMutate else { return }
        do {
            _ = try session.repositories.board.createSubtask(taskID: taskID, title: title)
            applySuccessfulMutation(selecting: selectedProjectID)
            refreshTaskBeingEdited(taskID: taskID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidSubtaskTitle
        }
    }

    public func setSubtaskCompleted(id: UUID, isCompleted: Bool) {
        guard canMutate else { return }
        do {
            let subtask = try session.repositories.board.setSubtaskCompleted(id: id, isCompleted: isCompleted)
            applySuccessfulMutation(selecting: selectedProjectID)
            if let taskID = subtask.taskID {
                refreshTaskBeingEdited(taskID: taskID)
            }
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .subtaskNotFound(id)
        }
    }

    public func renameSubtask(id: UUID, title: String) {
        guard canMutate else { return }
        do {
            let subtask = try session.repositories.board.renameSubtask(id: id, title: title)
            applySuccessfulMutation(selecting: selectedProjectID)
            if let taskID = subtask.taskID {
                refreshTaskBeingEdited(taskID: taskID)
            }
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidSubtaskTitle
        }
    }

    public func moveSubtask(id: UUID, beforeSubtaskID: UUID?) {
        guard canMutate else { return }
        do {
            let subtask = try session.repositories.board.moveSubtask(id: id, beforeSubtaskID: beforeSubtaskID)
            applySuccessfulMutation(selecting: selectedProjectID)
            if let taskID = subtask.taskID {
                refreshTaskBeingEdited(taskID: taskID)
            }
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .subtaskNotFound(id)
        }
    }

    public func shiftSubtask(id: UUID, direction: BoardColumnShiftDirection) {
        guard let taskID = board?.subtasks.first(where: { $0.id == id })?.taskID else { return }
        let siblings = subtasks(for: taskID)
        guard let index = siblings.firstIndex(where: { $0.id == id }) else { return }
        switch direction {
        case .left:
            guard index > 0 else { return }
            moveSubtask(id: id, beforeSubtaskID: siblings[index - 1].id)
        case .right:
            guard index < siblings.count - 1 else { return }
            let beforeID = index + 2 < siblings.count ? siblings[index + 2].id : nil
            moveSubtask(id: id, beforeSubtaskID: beforeID)
        }
    }

    public func deleteSubtask(id: UUID) {
        guard canMutate else { return }
        let taskID = board?.subtasks.first(where: { $0.id == id })?.taskID
        do {
            try session.repositories.board.deleteSubtask(id: id)
            applySuccessfulMutation(selecting: selectedProjectID)
            if let taskID {
                refreshTaskBeingEdited(taskID: taskID)
            }
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .subtaskNotFound(id)
        }
    }

    public func deleteProject(id: UUID) {
        guard canMutate else { return }
        do {
            try session.repositories.board.deleteProject(id: id)
            if selectedProjectID == id {
                selectedProjectID = nil
            }
            applySuccessfulMutation(selecting: selectedProjectID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .projectNotFound(id)
        }
    }

    public func dismissNeedsDefaultColumnsHint() {
        needsDefaultColumnsHint = false
        refreshBanner()
    }

    func applySuccessfulMutation(selecting id: UUID?) {
        lastMutationError = nil
        selectedProjectID = id
        selectionStore.save(id, kind: session.activeKind)
        reload()
    }

    /// Applies one field edit of a task and keeps the open task detail current.
    @discardableResult
    private func editTask(id: UUID, _ edit: (BoardRepository) throws -> WorkspaceTaskValue) -> Bool {
        guard canMutate else { return false }
        do {
            _ = try edit(session.repositories.board)
            applySuccessfulMutation(selecting: selectedProjectID)
            refreshTaskBeingEdited(taskID: id)
            return true
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .taskNotFound(id)
        }
        return false
    }

    private func refreshTaskBeingEdited(taskID: UUID) {
        guard taskBeingEdited?.id == taskID else { return }
        updateOpenTask(to: board?.tasks.first(where: { $0.id == taskID }))
    }

    /// Keeps an open task detail current after a reload; a task deleted meanwhile closes it.
    private func refreshTaskBeingEdited() {
        guard let taskID = taskBeingEdited?.id else { return }
        updateOpenTask(to: board?.tasks.first(where: { $0.id == taskID }))
    }

    /// Follows the open task after a reload: its drafts take over text changed elsewhere unless
    /// they hold an edit of their own; a task that is gone closes with them.
    private func updateOpenTask(to task: WorkspaceTaskValue?) {
        if let old = taskBeingEdited, let task {
            taskDrafts?.follow(from: old, to: task)
        } else if task == nil {
            taskDrafts = nil
        }
        taskBeingEdited = task
    }

    private func restoreOrRepairSelection() {
        let hasValidCurrentSelection = selectedProjectID.map { current in
            projects.contains(where: { $0.id == current })
        } ?? false
        if hasValidCurrentSelection == false {
            if let stored = selectionStore.load(kind: session.activeKind),
               projects.contains(where: { $0.id == stored }) {
                selectedProjectID = stored
            } else {
                selectedProjectID = projects.first?.id
                selectionStore.save(selectedProjectID, kind: session.activeKind)
            }
        }

        switch rootDestination {
        case .today:
            break
        case .project(let id):
            if projects.contains(where: { $0.id == id }) {
                rootDestination = .project(id)
            } else if let selectedProjectID {
                rootDestination = .project(selectedProjectID)
                projectSurface = .board
            } else {
                rootDestination = nil
                projectSurface = .board
            }
        case nil:
            // No destination means the project list is showing; a reload keeps it there.
            break
        }
    }

    private func loadSelectedBoard() throws {
        guard let selectedProjectID else {
            board = nil
            columns = []
            attachmentCounts = [:]
            return
        }
        board = try session.repositories.board.fetchBoard(projectID: selectedProjectID)
        rebuildColumns()
        refreshAttachmentCounts()
    }

    private func rebuildColumns() {
        guard let board else {
            columns = []
            return
        }
        columns = board.columns.map { column in
            BoardColumnPresentation(
                column: column,
                tasks: board.tasks.filter { $0.columnID == column.id }
            )
        }
    }

    private func syncAvailability() {
        availability = session.boardMutationAvailability.availability()
    }

    private func refreshBanner() {
        if availability == .transferInProgress {
            banner = .transferInProgress
        } else if availability == .backupInProgress {
            banner = .backupInProgress
        } else if availability == .readOnly {
            banner = .readOnly
        } else if needsDefaultColumnsHint || selectedProjectHasNoColumns {
            banner = .needsDefaultColumns
        } else {
            banner = .none
        }
    }
}
