import Foundation

/// Why a Siri or Shortcuts action changed nothing. Every case has its own message in the app.
public enum IntegrationCommandError: Error, Equatable, Sendable {
    case refused(IntegrationGateRefusal)
    /// The item no longer exists or belongs to the other workspace.
    case notFound
    case noProject
    case noOpenColumn
    case emptyTitle
    case titleTooLong
    /// The workspace may not change right now, for example during the copy to Apple.
    case notWritable
    case failed
}

public enum IntegrationCompletion: Equatable, Sendable {
    case completed
    /// Completed before; completing again changes nothing and counts as success.
    case alreadyCompleted
}

/// The actions Siri and Shortcuts run in the app process: they wait for the integration gate
/// and act only in the workspace an item came from.
@MainActor
public final class IntegrationCommands {
    private let session: ProfileSession
    private let gate: IntegrationWorkspaceGate
    private let capture: TaskCaptureService
    private let completion: TodayTaskCompletionService

    public init(
        session: ProfileSession,
        gate: IntegrationWorkspaceGate,
        capture: TaskCaptureService,
        completion: TodayTaskCompletionService
    ) {
        self.session = session
        self.gate = gate
        self.capture = capture
        self.completion = completion
    }

    /// Adds a task by the capture rule: the chosen project, otherwise the last used one, the
    /// one open in the window or the first; always into the first column without done role.
    public func addTask(
        title: String,
        project: ScopedEntityID?,
        due: TaskCaptureDue,
        priority: TaskPriority
    ) async throws(IntegrationCommandError) -> TaskCaptureResult {
        let scope: WorkspaceScope
        do throws(IntegrationGateRefusal) {
            scope = try await gate.readyScope()
        } catch {
            throw .refused(error)
        }
        guard session.activeScope == scope else {
            throw .refused(.appleWorkspaceNotReady)
        }
        if let project, project.scope != scope {
            throw .notFound
        }
        do {
            return try capture.capture(title: title, projectID: project?.id, due: due, priority: priority)
        } catch let error as TaskCaptureError {
            switch error {
            case .noProject: throw .noProject
            case .projectNotFound: throw .notFound
            case .noOpenColumn: throw .noOpenColumn
            }
        } catch BoardRepositoryError.invalidTaskTitle {
            throw .emptyTitle
        } catch BoardRepositoryError.titleTooLong {
            throw .titleTooLong
        } catch BoardRepositoryError.readOnlySession, BoardRepositoryError.transferInProgress, BoardRepositoryError.backupInProgress {
            throw .notWritable
        } catch {
            throw .failed
        }
    }

    public func completeTask(_ id: ScopedEntityID) async throws(IntegrationCommandError) -> IntegrationCompletion {
        switch await completion.complete(taskID: id.id, in: id.scope) {
        case .completed:
            return .completed
        case .alreadyCompleted:
            return .alreadyCompleted
        case .taskNotFound, .scopeMismatch:
            throw .notFound
        case let .refused(refusal):
            throw .refused(refusal)
        case .notWritable:
            throw .notWritable
        case .failed:
            throw .failed
        }
    }
}
