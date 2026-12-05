import Foundation
import OSLog

@MainActor
public final class ProductionAppleProfileSession: AppleProfileSessionManaging {
    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "AppleProfile")
    private let profileSession: ProfileSession
    private let canonicalWorkspaceStore: CanonicalAppleWorkspaceStore
    private let openedWorkspace: (any OpenedAppleWorkspaceRemembering)?
    private var activationLease = 0
    /// The workspace opened from the local cloud store and not yet confirmed with CloudKit.
    private var unconfirmedWorkspaceID: UUID?

    public init(
        profileSession: ProfileSession,
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore,
        openedWorkspace: (any OpenedAppleWorkspaceRemembering)? = nil
    ) {
        self.profileSession = profileSession
        self.canonicalWorkspaceStore = canonicalWorkspaceStore
        self.openedWorkspace = openedWorkspace
    }

    public func invalidatePendingActivations() {
        activationLease += 1
    }

    public func apply(_ state: AppleProfileGateState) async throws -> AppleProfileSessionApplyResult {
        let lease = activationLease
        switch state {
        case .appleReady:
            do {
                return try await openAuthorizedCloudWorkspaceIfPresent(lease: lease)
            } catch let error as CanonicalAppleWorkspaceStoreError {
                if error.isPassing, let opened = try openRememberedWorkspace(lease: lease) {
                    return opened
                }
                // A workspace opened from the local cloud store never stays open against a
                // definite answer; a confirmed one keeps the earlier behavior.
                if error.isPassing == false, unconfirmedWorkspaceID != nil, lease == activationLease {
                    Self.logger.error("The unconfirmed Apple workspace closes after a definite answer: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
                    try closeAppleWorkspace()
                    return .closedUnconfirmedWorkspace
                }
                throw error
            }
        case .appleNeedsSignIn, .appleNeedsICloud, .local:
            try closeAppleWorkspace()
            return .keptLocal
        case .temporarilyUnavailable:
            // Without a confirmed Apple session and iCloud account nothing opens offline:
            // the local cloud store could belong to another account.
            return .unchanged
        }
    }

    /// Asks the server whether the open Apple workspace was deleted on another device, and
    /// closes it if so. A device learns of a deletion only this way: sync itself reports nothing
    /// and would upload this device's copy again. Without an open Apple workspace nothing is
    /// asked, and a check that fails leaves everything as it is.
    public func closeWorkspaceDeletedElsewhere() async -> AppleProfileSessionApplyResult? {
        guard profileSession.activeKind == .cloud else { return nil }
        let lease = activationLease
        guard case let .deleted(mark)? = try? await canonicalWorkspaceStore.fetchWorkspaceState(),
              lease == activationLease,
              profileSession.activeKind == .cloud
        else {
            return nil
        }
        do {
            return try closeDeletedWorkspace(mark)
        } catch {
            // The workspace is still open and syncing; the next check tries again.
            Self.logger.error("The deleted Apple workspace could not be closed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            return nil
        }
    }

    /// Nothing remembered may open a deleted workspace offline, and an open one closes before
    /// it can upload again.
    private func closeDeletedWorkspace(_ mark: AppleWorkspaceDeletionMark) throws -> AppleProfileSessionApplyResult {
        Self.logger.notice("The Apple workspace was deleted and stays closed")
        openedWorkspace?.remember(nil)
        try closeAppleWorkspace()
        return .closedDeletedWorkspace(mark, holdsLocalCopy: profileSession.holdsCloudStoreCopy)
    }

    public func closeAppleWorkspace() throws {
        _ = try profileSession.activateLocalWorkspace()
        unconfirmedWorkspaceID = nil
    }

    /// Without a connection the canonical workspace cannot be read. When the Apple session and
    /// the iCloud account are confirmed on the device (`appleReady`), the workspace this device
    /// last opened with a connection is still in the local cloud store and stays usable
    /// (Architecture.md). Only a session that is still local opens it; an open workspace stays
    /// as it is.
    private func openRememberedWorkspace(lease: Int) throws -> AppleProfileSessionApplyResult? {
        guard lease == activationLease,
              profileSession.activeKind == .local,
              let workspaceID = openedWorkspace?.rememberedWorkspaceID()
        else {
            return nil
        }
        do {
            try profileSession.activateRememberedCloudWorkspace(forProfileID: workspaceID)
        } catch let error as ProfileSessionError {
            // The store is not bound to the remembered workspace: it waits for a check with
            // a connection instead of opening in another workspace's context.
            Self.logger.error("The remembered Apple workspace stays closed offline: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            return nil
        }
        unconfirmedWorkspaceID = workspaceID
        return .openedCloudFromCache
    }

    /// A store open for another workspace is released before the server's workspace opens,
    /// so it is never relabeled in place; its binding then keeps it closed for the server's
    /// workspace.
    private func closeCloudWorkspaceOpenForAnother(_ profileID: UUID) throws {
        guard profileSession.activeKind == .cloud,
              profileSession.activeScope?.workspaceID != profileID
        else {
            return
        }
        try closeAppleWorkspace()
    }

    /// The device's cloud store is bound to another workspace than the server names, or its
    /// workspace is unknown, so it stays closed. Signing out removes it, and signing in again
    /// loads the current workspace fresh; nothing is deleted here.
    private func refuseForeignCloudStore() throws -> AppleProfileSessionApplyResult {
        Self.logger.error("The local cloud store is not bound to the server's Apple workspace and stays closed")
        openedWorkspace?.remember(nil)
        try closeAppleWorkspace()
        return .refusedForeignCloudStore
    }

    /// The server has no usable canonical workspace: nothing remembered may open it offline,
    /// and one opened from the local cloud store closes.
    private func keepLocalForMissingWorkspace() throws -> AppleProfileSessionApplyResult {
        openedWorkspace?.remember(nil)
        try closeAppleWorkspace()
        return .keptLocal
    }

    private func openAuthorizedCloudWorkspaceIfPresent(
        lease: Int
    ) async throws -> AppleProfileSessionApplyResult {
        guard lease == activationLease else {
            return .keptLocal
        }

        let state = try await canonicalWorkspaceStore.fetchWorkspaceState()
        guard lease == activationLease else {
            return .keptLocal
        }
        let profile: AppleWorkspaceProfile
        switch state {
        case .missing:
            return try keepLocalForMissingWorkspace()
        case let .deleted(mark):
            return try closeDeletedWorkspace(mark)
        case let .active(active):
            profile = active
        }
        // The server names another workspace: the remembered one must not open offline again,
        // even if opening the server's workspace fails for a passing reason below.
        if let remembered = openedWorkspace?.rememberedWorkspaceID(), remembered != profile.id {
            openedWorkspace?.remember(nil)
        }

        switch profile.transferStatus {
        case .startedWithoutCopy:
            guard lease == activationLease else {
                return .keptLocal
            }
            try closeCloudWorkspaceOpenForAnother(profile.id)
            do {
                _ = try await profileSession.activateCloudWorkspaceWithoutCopy(
                    forProfileID: profile.id,
                    canonicalWorkspaceStore: canonicalWorkspaceStore
                )
            } catch ProfileSessionError.foreignCloudStore {
                return try refuseForeignCloudStore()
            }
            guard lease == activationLease else {
                _ = try? profileSession.activateLocalWorkspace()
                unconfirmedWorkspaceID = nil
                return .keptLocal
            }
            unconfirmedWorkspaceID = nil
            return .openedCloud
        case .copiedLocalWorkspace:
            guard lease == activationLease else {
                return .keptLocal
            }
            try closeCloudWorkspaceOpenForAnother(profile.id)
            do {
                _ = try await profileSession.activateCloudWorkspaceAfterCopy(
                    forProfileID: profile.id,
                    canonicalWorkspaceStore: canonicalWorkspaceStore
                )
            } catch ProfileSessionError.foreignCloudStore {
                return try refuseForeignCloudStore()
            }
            guard lease == activationLease else {
                _ = try? profileSession.activateLocalWorkspace()
                unconfirmedWorkspaceID = nil
                return .keptLocal
            }
            unconfirmedWorkspaceID = nil
            return .openedCloud
        case .undecided, .copyingLocalWorkspace:
            // Only a workspace opened from the local cloud store closes here; the transfer
            // flow keeps its session as before.
            guard unconfirmedWorkspaceID != nil else { return .keptLocal }
            return try keepLocalForMissingWorkspace()
        }
    }
}

private extension CanonicalAppleWorkspaceStoreError {
    /// Failures that pass with the connection. Missing accounts, refused permissions and
    /// damaged records are answers, not outages, and never open the cached workspace.
    var isPassing: Bool {
        switch self {
        case .gateway(.networkUnavailable), .gateway(.serviceUnavailable),
             .gateway(.rateLimited), .gateway(.responseLost):
            true
        default:
            false
        }
    }
}
