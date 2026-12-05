import Foundation
import OSLog

/// How a check-off from the Today widget ended. The widget cannot show a message; after
/// every outcome it shows the snapshot published again.
public enum TodayTaskCompletionOutcome: Equatable, Sendable {
    case completed
    /// Completed elsewhere before; the widget only had to catch up.
    case alreadyCompleted
    case taskNotFound
    /// The widget still showed the other workspace.
    case scopeMismatch
    case refused(IntegrationGateRefusal)
    /// The workspace may not change right now, for example during the copy to Apple.
    case notWritable
    case failed

    /// Whether the task is done now; every other outcome is a failed check-off.
    public var countsAsDone: Bool {
        switch self {
        case .completed, .alreadyCompleted:
            true
        case .taskNotFound, .scopeMismatch, .refused, .notWritable, .failed:
            false
        }
    }
}

/// Completes a task from the Today widget in the app process: only in the workspace the
/// widget showed and the integration gate allows. Publishes the snapshot again afterwards,
/// so the widget reloads with the current state whatever happened.
@MainActor
public final class TodayTaskCompletionService {
    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "TodayWidget")

    private let session: ProfileSession
    private let gate: IntegrationWorkspaceGate
    private let publisher: TodaySnapshotPublisher

    public init(session: ProfileSession, gate: IntegrationWorkspaceGate, publisher: TodaySnapshotPublisher) {
        self.session = session
        self.gate = gate
        self.publisher = publisher
    }

    public func complete(taskID: UUID, in scope: WorkspaceScope) async -> TodayTaskCompletionOutcome {
        let outcome = await completeIfAllowed(taskID: taskID, scope: scope)
        await publisher.publish()
        return outcome
    }

    private func completeIfAllowed(taskID: UUID, scope: WorkspaceScope) async -> TodayTaskCompletionOutcome {
        let readyScope: WorkspaceScope
        do throws(IntegrationGateRefusal) {
            readyScope = try await gate.readyScope()
        } catch {
            return .refused(error)
        }
        guard readyScope == scope, session.activeScope == scope else {
            return .scopeMismatch
        }
        do {
            _ = try session.changeFeed.performing(as: .integration) {
                try session.repositories.board.completeTask(id: taskID)
            }
            return .completed
        } catch BoardRepositoryError.taskAlreadyCompleted {
            return .alreadyCompleted
        } catch BoardRepositoryError.taskNotFound {
            return .taskNotFound
        } catch BoardRepositoryError.readOnlySession, BoardRepositoryError.transferInProgress, BoardRepositoryError.backupInProgress {
            return .notWritable
        } catch {
            Self.logger.error("Widget check-off failed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            return .failed
        }
    }
}
