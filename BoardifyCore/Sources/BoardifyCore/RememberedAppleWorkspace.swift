import Foundation
import OSLog

/// Which Apple workspace this device opened last with a connection. A start without one may
/// open only that workspace, from the local cloud store (Architecture.md, B-005).
@MainActor
public protocol OpenedAppleWorkspaceRemembering {
    func rememberedWorkspaceID() -> UUID?
    /// `nil` forgets the workspace, for example when the server no longer has it.
    func remember(_ workspaceID: UUID?)
}

/// Keeps the opened workspace with the saved Apple session in the Keychain. A new sign-in
/// replaces the session without it; sign-out and revocation remove it with the session.
public struct SessionOpenedWorkspaceMemory: OpenedAppleWorkspaceRemembering {
    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "AppleProfile")
    private let sessionStore: any AppleSessionStoring

    public init(sessionStore: any AppleSessionStoring) {
        self.sessionStore = sessionStore
    }

    /// An unreadable session remembers nothing, so nothing opens without a connection.
    public func rememberedWorkspaceID() -> UUID? {
        do {
            return try sessionStore.loadSession()?.openedWorkspaceID
        } catch {
            Self.logger.error("The saved Apple session could not be read: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            return nil
        }
    }

    public func remember(_ workspaceID: UUID?) {
        do {
            guard var session = try sessionStore.loadSession(), session.openedWorkspaceID != workspaceID else { return }
            session.openedWorkspaceID = workspaceID
            try sessionStore.save(session)
        } catch {
            // The next start with a connection tries again; until then an offline start stays local.
            Self.logger.error("The opened Apple workspace could not be remembered: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
        }
    }
}
