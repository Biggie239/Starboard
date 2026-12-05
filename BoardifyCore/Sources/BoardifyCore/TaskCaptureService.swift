import Foundation

/// Remembers, per workspace, the project the last quick capture went to.
@MainActor
public protocol TaskCaptureProjectMemory: AnyObject {
    func lastProjectID(in scope: WorkspaceScope) -> UUID?
    func remember(_ projectID: UUID, in scope: WorkspaceScope)
}

/// Keeps the last capture project in this device's app preferences.
@MainActor
public final class UserDefaultsTaskCaptureProjectMemory: TaskCaptureProjectMemory {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func lastProjectID(in scope: WorkspaceScope) -> UUID? {
        defaults.string(forKey: Self.key(for: scope)).flatMap(UUID.init(uuidString:))
    }

    public func remember(_ projectID: UUID, in scope: WorkspaceScope) {
        defaults.set(projectID.uuidString, forKey: Self.key(for: scope))
    }

    nonisolated static func key(for scope: WorkspaceScope) -> String {
        "boardify.capture.lastProjectID.\(scope.stringValue)"
    }

    /// The common start of every key for workspaces of `kind`.
    nonisolated static func keyPrefix(for kind: WorkspaceStoreKind) -> String {
        "boardify.capture.lastProjectID.\(WorkspaceScope.textPrefix(for: kind))"
    }
}

/// Keeps the last capture project only while the process runs, as the sample workspace does.
@MainActor
public final class MemoryTaskCaptureProjectMemory: TaskCaptureProjectMemory {
    private var projectIDs: [WorkspaceScope: UUID] = [:]

    public init() {}

    public func lastProjectID(in scope: WorkspaceScope) -> UUID? {
        projectIDs[scope]
    }

    public func remember(_ projectID: UUID, in scope: WorkspaceScope) {
        projectIDs[scope] = projectID
    }
}

public enum TaskCaptureDue: Equatable, Sendable {
    case none
    case today
    case tomorrow
}

public enum TaskCaptureError: Error, Equatable, Sendable {
    /// The workspace has no project yet.
    case noProject
    /// The chosen project no longer exists.
    case projectNotFound(UUID)
    /// Every column of the project is a done column.
    case noOpenColumn(projectID: UUID)
}

public struct TaskCaptureResult: Equatable, Sendable {
    public let task: WorkspaceTaskValue
    public let project: ProjectValue
}

/// Adds a task from the menu bar, Siri or Shortcuts: to the chosen project, otherwise to the
/// last captured one, the one open in the main window, or the first project, always into the
/// first column without the done role.
@MainActor
public final class TaskCaptureService {
    private let session: ProfileSession
    private let projectMemory: any TaskCaptureProjectMemory
    private let windowSelection: any BoardProjectSelectionStoring
    private let now: () -> Date
    private let calendar: Calendar

    public init(
        session: ProfileSession,
        projectMemory: any TaskCaptureProjectMemory,
        windowSelection: any BoardProjectSelectionStoring,
        now: @escaping () -> Date = Date.init,
        // Follows a changed time zone while the app keeps running.
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.session = session
        self.projectMemory = projectMemory
        self.windowSelection = windowSelection
        self.now = now
        self.calendar = calendar
    }

    /// The project a capture without an explicit choice goes to; `nil` without projects.
    public func defaultProject() throws -> ProjectValue? {
        let projects = try session.repositories.board.fetchProjects()
        let candidates = [
            session.activeScope.flatMap { projectMemory.lastProjectID(in: $0) },
            windowSelection.load(kind: session.activeKind),
        ]
        for case let id? in candidates {
            if let project = projects.first(where: { $0.id == id }) {
                return project
            }
        }
        return projects.first
    }

    public func capture(
        title: String,
        projectID: UUID?,
        due: TaskCaptureDue,
        priority: TaskPriority = .none
    ) throws -> TaskCaptureResult {
        let board = session.repositories.board
        let project: ProjectValue
        if let projectID {
            guard let chosen = try board.fetchProjects().first(where: { $0.id == projectID }) else {
                throw TaskCaptureError.projectNotFound(projectID)
            }
            project = chosen
        } else {
            guard let fallback = try defaultProject() else {
                throw TaskCaptureError.noProject
            }
            project = fallback
        }
        guard let graph = try board.fetchBoard(projectID: project.id) else {
            throw TaskCaptureError.projectNotFound(project.id)
        }
        guard let column = graph.columns.first(where: { $0.role != .completion }) else {
            throw TaskCaptureError.noOpenColumn(projectID: project.id)
        }
        let task = try session.changeFeed.performing(as: .integration) {
            try board.createTask(
                projectID: project.id,
                columnID: column.id,
                title: title,
                details: nil,
                priority: priority,
                dueOn: dueDay(for: due)
            )
        }
        if let scope = session.activeScope {
            projectMemory.remember(project.id, in: scope)
        }
        return TaskCaptureResult(task: task, project: project)
    }

    private func dueDay(for due: TaskCaptureDue) -> Date? {
        switch due {
        case .none: nil
        case .today: now()
        case .tomorrow: calendar.date(byAdding: .day, value: 1, to: now())
        }
    }
}
