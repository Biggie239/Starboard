import Foundation
import Observation
import OSLog
import SwiftData

public enum ProfileSessionError: Error, Equatable, Sendable {
    case cloudActivationSuperseded
    /// The device's cloud store is bound to another Apple workspace, or it was left without a
    /// binding by an earlier version, so whose workspace it holds is unknown. It never opens;
    /// signing out removes it, and signing in again loads the current workspace fresh.
    case foreignCloudStore
    /// The cloud store is not bound to the remembered workspace, so it does not open without
    /// CloudKit.
    case cloudStoreNotBoundToRememberedWorkspace
    /// A backup is being written or restored; the active workspace stays until it is done.
    case backupInProgress
}

@MainActor
@Observable
public final class ProfileSession {
    public private(set) var activeKind: WorkspaceStoreKind
    public private(set) var repositories: WorkspaceRepositories
    /// The workspace the repositories write to. `nil` only for a session that starts in the
    /// cloud store without a known canonical workspace.
    public private(set) var activeScope: WorkspaceScope?
    /// The file URL of the currently open persistent store, or `nil` for in-memory stores.
    public var activeStoreURL: URL? {
        guard let configuration = repositories.container.configurations.first,
              configuration.isStoredInMemoryOnly == false
        else {
            return nil
        }
        return configuration.url
    }
    /// Saved changes and workspace switches of this session.
    public let changeFeed: WorkspaceChangeFeed

    public let boardMutationAvailability: DynamicBoardMutationAvailability
    /// Whether a backup step holds the workspace lock, so surfaces can show it and reload.
    public private(set) var isBackupRunning = false

    /// Reports a cloud workspace confirmed with CloudKit once its store is open, so the saved
    /// Apple session can remember it for a start without a connection (B-005). A workspace
    /// opened from that memory is not reported again.
    @ObservationIgnored public var onConfirmedCloudWorkspace: ((UUID) -> Void)?

    /// Reports a confirmed workspace whose cloud store may not open (B-005), from the identity
    /// check or the profile surface, so the surface can offer a confirmed reload.
    @ObservationIgnored var onRefusedCloudStore: (() -> Void)?

    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "ProfileSession")
    private let provider: (WorkspaceStoreKind) throws -> ModelContainer
    /// `nil` only for sessions whose cloud store is not a file on this device, as in tests.
    private let cloudStoreBinding: (any CloudStoreBinding)?
    private var activationRevision = 0

    public convenience init(rootDirectory: URL) throws {
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: rootDirectory)
        )
        try self.init(factory: factory)
    }

    convenience init(factory: WorkspaceStoreFactory) throws {
        try self.init(
            initialKind: .local,
            provider: { kind in try factory.makePersistentContainer(kind: kind) },
            cloudStoreBinding: FileCloudStoreBinding(storeURL: factory.locations.url(for: .cloud))
        )
    }

    init(
        initialKind: WorkspaceStoreKind = .local,
        provider: @escaping (WorkspaceStoreKind) throws -> ModelContainer,
        boardMutationAvailability: DynamicBoardMutationAvailability = DynamicBoardMutationAvailability(),
        cloudStoreBinding: (any CloudStoreBinding)? = nil
    ) throws {
        self.provider = provider
        self.boardMutationAvailability = boardMutationAvailability
        self.cloudStoreBinding = cloudStoreBinding
        let changeFeed = WorkspaceChangeFeed()
        self.changeFeed = changeFeed
        let container = try provider(initialKind)
        let localProfileID = try Self.bootstrapIfNeeded(kind: initialKind, container: container)
        let scope = localProfileID.map { WorkspaceScope(kind: .local, workspaceID: $0) }
        activeKind = initialKind
        activeScope = scope
        repositories = Self.makeRepositories(
            container: container,
            availability: boardMutationAvailability,
            changeFeed: changeFeed,
            scope: scope
        )
    }

    @discardableResult
    /// Locks the active workspace for one backup step: nothing can be changed and no other
    /// workspace can become active until `endBackup()`. Refused while another step or a
    /// transfer runs, and for a restore unless the workspace is writable.
    public func beginBackup(requiringWritable: Bool = true) -> Bool {
        guard boardMutationAvailability.beginBackup(requiringWritable: requiringWritable) else { return false }
        isBackupRunning = true
        return true
    }

    public func endBackup() {
        boardMutationAvailability.endBackup()
        isBackupRunning = false
    }

    public func activateLocalWorkspace() throws -> Bool {
        activationRevision += 1
        return try activateAuthorized(.local)
    }

    @discardableResult
    public func activateCloudWorkspaceWithoutCopy(
        forProfileID profileID: UUID,
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore
    ) async throws -> Bool {
        activationRevision += 1
        let revision = activationRevision
        _ = try await canonicalWorkspaceStore.adoptExistingCloudWorkspace(
            forProfileID: profileID
        )
        guard revision == activationRevision else {
            throw ProfileSessionError.cloudActivationSuperseded
        }
        let changed = try activateAuthorized(.cloud(profileID, .confirmed))
        reportConfirmedCloudWorkspace(profileID)
        return changed
    }

    @discardableResult
    public func activateCloudWorkspaceAfterCopy(
        forProfileID profileID: UUID,
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore
    ) async throws -> Bool {
        activationRevision += 1
        let revision = activationRevision
        guard let profile = try await canonicalWorkspaceStore
            .fetchExistingWorkspace()
        else {
            throw CanonicalAppleWorkspaceStoreError.canonicalWorkspaceMissing
        }
        guard profile.id == profileID else {
            throw CanonicalAppleWorkspaceStoreError.canonicalProfileMismatch(
                expected: profileID,
                actual: profile.id
            )
        }
        guard profile.transferStatus == .copiedLocalWorkspace else {
            throw CanonicalAppleWorkspaceStoreError.transferDecisionConflict(
                existing: profile.transferStatus,
                requested: .copiedLocalWorkspace
            )
        }
        guard revision == activationRevision else {
            throw ProfileSessionError.cloudActivationSuperseded
        }
        let changed = try activateAuthorized(.cloud(profileID, .confirmed))
        reportConfirmedCloudWorkspace(profileID)
        return changed
    }

    /// Only a store that is open for exactly this workspace is reported, never one still
    /// labeled for another.
    private func reportConfirmedCloudWorkspace(_ profileID: UUID) {
        guard activeScope == WorkspaceScope(kind: .cloud, workspaceID: profileID) else { return }
        onConfirmedCloudWorkspace?(profileID)
    }

    /// Opens the cloud store for a workspace this device opened before, without CloudKit:
    /// it stays readable and writable while iCloud cannot be reached (B-005).
    @discardableResult
    func activateRememberedCloudWorkspace(forProfileID profileID: UUID) throws -> Bool {
        activationRevision += 1
        return try activateAuthorized(.cloud(profileID, .remembered))
    }

    /// A container for the cloud store beside the session, to evaluate or copy into the Apple
    /// workspace the server confirmed. It follows the same binding as an activation.
    func makeCloudStoreContainer(forConfirmedProfileID profileID: UUID) throws -> ModelContainer {
        try requireCloudStoreBinding(to: profileID, opening: .confirmed)
        return try provider(.cloud)
    }

    /// Whether this device's cloud store holds anything, whatever workspace it belongs to. A
    /// binding that cannot be read counts as content: nothing proves the store empty.
    var holdsCloudStoreCopy: Bool {
        guard let cloudStoreBinding else { return false }
        do {
            return try cloudStoreBinding.state() != .newStore
        } catch {
            return true
        }
    }

    private func activateAuthorized(_ target: ActivationTarget) throws -> Bool {
        let kind: WorkspaceStoreKind = switch target {
        case .local: .local
        case .cloud: .cloud
        }
        guard kind != activeKind else {
            return false
        }
        // A restore replaces the active workspace off the main actor; no other workspace
        // may become active under it, and signing out may not remove its store meanwhile.
        guard boardMutationAvailability.isBackupRunning == false else {
            throw ProfileSessionError.backupInProgress
        }
        if case let .cloud(profileID, opening) = target {
            try requireCloudStoreBinding(to: profileID, opening: opening)
        }

        let candidateContainer = try provider(kind)
        let localProfileID = try Self.bootstrapIfNeeded(kind: kind, container: candidateContainer)
        let scope: WorkspaceScope? = switch target {
        case .local: localProfileID.map { WorkspaceScope(kind: .local, workspaceID: $0) }
        case let .cloud(profileID, _): WorkspaceScope(kind: .cloud, workspaceID: profileID)
        }
        let candidateRepositories = Self.makeRepositories(
            container: candidateContainer,
            availability: boardMutationAvailability,
            changeFeed: changeFeed,
            scope: scope
        )

        activeKind = kind
        activeScope = scope
        repositories = candidateRepositories
        changeFeed.publish(scope: scope, kind: .rebuilt)
        return true
    }

    /// Checked before any container for the cloud store exists, so the store is never read or
    /// written in another workspace's context. Only a new store is bound, by a confirmed
    /// opening. Store files without a binding and an unreadable binding prove no workspace, so
    /// they stay closed like a store bound to another one. Nothing is deleted here.
    private func requireCloudStoreBinding(to profileID: UUID, opening: CloudStoreOpening) throws {
        guard let cloudStoreBinding else { return }
        let state: CloudStoreBindingState
        do {
            state = try cloudStoreBinding.state()
        } catch {
            Self.logger.error("The cloud store binding cannot be read: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            throw refuseCloudStore(opening: opening)
        }
        switch state {
        case let .bound(workspaceID) where workspaceID == profileID:
            return
        case .bound, .unboundExistingStore:
            throw refuseCloudStore(opening: opening)
        case .newStore:
            guard opening == .confirmed else {
                throw ProfileSessionError.cloudStoreNotBoundToRememberedWorkspace
            }
            try cloudStoreBinding.bind(to: profileID)
        }
    }

    /// Without CloudKit the refusal only means waiting for the check; a confirmed workspace
    /// learns that the store has to be reloaded first.
    private func refuseCloudStore(opening: CloudStoreOpening) -> ProfileSessionError {
        if opening == .confirmed {
            onRefusedCloudStore?()
        }
        return .foreignCloudStore
    }

    /// A finished iCloud import changed the cloud workspace, so widgets, Spotlight and the
    /// digest follow changes from other devices like local ones. The local store never imports.
    public func reportFinishedCloudImport() {
        guard activeKind == .cloud else { return }
        changeFeed.performing(as: .cloudImport) {
            changeFeed.publish(scope: activeScope, kind: .contentChanged)
        }
    }

    /// Returns the local profile's id; the cloud store has no profile of its own.
    private static func bootstrapIfNeeded(
        kind: WorkspaceStoreKind,
        container: ModelContainer
    ) throws -> UUID? {
        guard kind == .local else { return nil }
        return try WorkspaceProfileBootstrapper().bootstrapLocalProfile(in: container)
    }

    private enum ActivationTarget {
        case local
        case cloud(UUID, CloudStoreOpening)
    }

    private enum CloudStoreOpening {
        /// CloudKit confirmed the workspace; a new store is bound to it.
        case confirmed
        /// Without CloudKit only a store bound to the remembered workspace opens.
        case remembered
    }

    /// Repositories report their saved changes in the scope they were opened for, so a
    /// late write through a replaced bundle is never attributed to the new workspace.
    private static func makeRepositories(
        container: ModelContainer,
        availability: DynamicBoardMutationAvailability,
        changeFeed: WorkspaceChangeFeed,
        scope: WorkspaceScope?
    ) -> WorkspaceRepositories {
        WorkspaceRepositories(container: container, availability: availability) {
            changeFeed.publish(scope: scope, kind: .contentChanged)
        }
    }
}
