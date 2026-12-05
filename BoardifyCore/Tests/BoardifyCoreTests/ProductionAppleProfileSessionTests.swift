import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

@MainActor
struct ProductionAppleProfileSessionTests {
    @Test("appleReady opens cloud only for startedWithoutCopy")
    func appleReadyOpensExistingStartedWithoutCopyWorkspace() async throws {
        let harness = try ProductionSessionHarness(
            profile: AppleWorkspaceProfile(
                displayName: "Apple",
                transferStatus: .startedWithoutCopy
            )
        )

        let result = try await harness.session.apply(.appleReady)

        #expect(result == .openedCloud)
        #expect(harness.profileSession.activeKind == .cloud)
        #expect(harness.provider.openedKinds == [.local, .cloud])
    }

    @Test("appleReady opens cloud only for copiedLocalWorkspace")
    func appleReadyOpensCopiedWorkspace() async throws {
        let fingerprint = WorkspaceSnapshotFingerprint(
            rawValue: "v1:" + String(repeating: "a", count: 64)
        )!
        let claimID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let harness = try ProductionSessionHarness(
            profile: AppleWorkspaceProfile(
                displayName: "Apple",
                transferStatus: .copiedLocalWorkspace,
                transferSourceFingerprint: fingerprint,
                transferClaimID: claimID
            )
        )

        let result = try await harness.session.apply(.appleReady)

        #expect(result == .openedCloud)
        #expect(harness.profileSession.activeKind == .cloud)
        #expect(harness.provider.openedKinds == [.local, .cloud])
    }

    @Test("appleReady keeps local when the canonical workspace is undecided")
    func appleReadyDoesNotCreateOrOpenUndecidedWorkspace() async throws {
        let harness = try ProductionSessionHarness(
            profile: AppleWorkspaceProfile(
                displayName: "Apple",
                transferStatus: .undecided
            )
        )

        let result = try await harness.session.apply(.appleReady)

        #expect(result == .keptLocal)
        #expect(harness.profileSession.activeKind == .local)
        #expect(harness.provider.openedKinds == [.local])
    }

    @Test("appleReady keeps local when no canonical workspace exists")
    func appleReadyDoesNotOpenMissingCanonicalWorkspace() async throws {
        let harness = try ProductionSessionHarness(profile: nil)

        let result = try await harness.session.apply(.appleReady)

        #expect(result == .keptLocal)
        #expect(harness.profileSession.activeKind == .local)
        #expect(harness.provider.openedKinds == [.local])
    }

    @Test("invalidating a pending activation during canonical fetch leaves the session local")
    func invalidatedActivationDuringFetchDoesNotOpenCloud() async throws {
        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .startedWithoutCopy
        )
        let gateway = DeferredProductionCanonicalGateway(profile: profile)
        let provider = ProductionSessionStoreProvider()
        let profileSession = try ProfileSession(provider: provider.open)
        let session = ProductionAppleProfileSession(
            profileSession: profileSession,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway)
        )

        async let applyResult = session.apply(.appleReady)
        while await gateway.waitingCount == 0 {
            await Task.yield()
        }

        session.invalidatePendingActivations()
        try session.closeAppleWorkspace()
        await gateway.releaseFetch()

        #expect(try await applyResult == .keptLocal)
        #expect(profileSession.activeKind == .local)
        #expect(provider.openedKinds == [.local])
    }

    @Test("revoke states return to the local workspace")
    func revokeStatesActivateLocalWorkspace() async throws {
        let harness = try ProductionSessionHarness(
            profile: AppleWorkspaceProfile(
                displayName: "Apple",
                transferStatus: .startedWithoutCopy
            )
        )
        #expect(try await harness.session.apply(.appleReady) == .openedCloud)
        #expect(harness.profileSession.activeKind == .cloud)

        let result = try await harness.session.apply(.appleNeedsICloud)

        #expect(result == .keptLocal)
        #expect(harness.profileSession.activeKind == .local)
    }

    @Test("temporary unavailability leaves the active workspace unchanged")
    func temporaryUnavailabilityDoesNotSwitchStores() async throws {
        let harness = try ProductionSessionHarness(
            profile: AppleWorkspaceProfile(
                displayName: "Apple",
                transferStatus: .startedWithoutCopy
            )
        )
        #expect(try await harness.session.apply(.appleReady) == .openedCloud)
        let openedBefore = harness.provider.openedKinds

        let result = try await harness.session.apply(.temporarilyUnavailable)

        #expect(result == .unchanged)
        #expect(harness.profileSession.activeKind == .cloud)
        #expect(harness.provider.openedKinds == openedBefore)
    }

    @Test("closeAppleWorkspace returns to local")
    func closeReturnsToLocal() async throws {
        let harness = try ProductionSessionHarness(
            profile: AppleWorkspaceProfile(
                displayName: "Apple",
                transferStatus: .startedWithoutCopy
            )
        )
        #expect(try await harness.session.apply(.appleReady) == .openedCloud)

        try harness.session.closeAppleWorkspace()

        #expect(harness.profileSession.activeKind == .local)
    }

    // MARK: Offline start (B-005)

    @Test("an identity that cannot be checked never opens the remembered workspace")
    func uncheckedIdentityKeepsLocal() async throws {
        let harness = try ProductionSessionHarness(profile: nil, rememberedWorkspaceID: UUID())

        #expect(try await harness.session.apply(.temporarilyUnavailable) == .unchanged)

        #expect(harness.profileSession.activeKind == .local)
        #expect(await harness.gateway.fetchCount == 0)
    }

    @Test(
        "a canonical fetch that fails for a passing reason opens the remembered workspace",
        arguments: [
            CanonicalAppleWorkspaceGatewayError.networkUnavailable,
            .serviceUnavailable,
            .rateLimited,
            .responseLost,
        ]
    )
    func temporaryFetchFailureOpensRememberedWorkspace(failure: CanonicalAppleWorkspaceGatewayError) async throws {
        let workspaceID = UUID()
        let harness = try ProductionSessionHarness(profile: nil, rememberedWorkspaceID: workspaceID)
        await harness.gateway.fail(with: failure)

        let result = try await harness.session.apply(.appleReady)

        #expect(result == .openedCloudFromCache)
        #expect(harness.profileSession.activeScope == WorkspaceScope(kind: .cloud, workspaceID: workspaceID))
    }

    @Test(
        "a definite canonical failure never opens the remembered workspace",
        arguments: [CanonicalAppleWorkspaceGatewayError.accountUnavailable, .other]
    )
    func definiteFetchFailureKeepsLocal(failure: CanonicalAppleWorkspaceGatewayError) async throws {
        let harness = try ProductionSessionHarness(profile: nil, rememberedWorkspaceID: UUID())
        await harness.gateway.fail(with: failure)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(failure)) {
            try await harness.session.apply(.appleReady)
        }
        #expect(harness.profileSession.activeKind == .local)
    }

    @Test("without a remembered workspace nothing opens offline")
    func nothingOpensOfflineWithoutMemory() async throws {
        let harness = try ProductionSessionHarness(profile: nil, rememberedWorkspaceID: nil)
        await harness.gateway.fail(with: .networkUnavailable)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.networkUnavailable)) {
            try await harness.session.apply(.appleReady)
        }
        #expect(harness.profileSession.activeKind == .local)
        #expect(harness.provider.openedKinds == [.local])
    }

    @Test("opening with a connection remembers the workspace for the next offline start")
    func onlineOpeningRemembersWorkspace() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let harness = try ProductionSessionHarness(profile: profile, rememberedWorkspaceID: nil)

        #expect(try await harness.session.apply(.appleReady) == .openedCloud)

        #expect(harness.memory.workspaceID == profile.id)
    }

    @Test("the same workspace confirmed with a connection stays open without reopening")
    func confirmationKeepsOfflineWorkspaceOpen() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let harness = try ProductionSessionHarness(profile: profile, rememberedWorkspaceID: profile.id)
        await harness.gateway.fail(with: .networkUnavailable)
        #expect(try await harness.session.apply(.appleReady) == .openedCloudFromCache)
        await harness.gateway.recover()

        #expect(try await harness.session.apply(.appleReady) == .openedCloud)

        #expect(harness.profileSession.activeScope == WorkspaceScope(kind: .cloud, workspaceID: profile.id))
        #expect(harness.provider.openedKinds == [.local, .cloud])
    }

    @Test("a store bound to the offline workspace never opens for the server's different workspace")
    func storeBoundToOfflineWorkspaceRefusesServerWorkspace() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let harness = try ProductionSessionHarness(profile: profile, rememberedWorkspaceID: UUID())
        await harness.gateway.fail(with: .networkUnavailable)
        #expect(try await harness.session.apply(.appleReady) == .openedCloudFromCache)
        await harness.gateway.recover()

        #expect(try await harness.session.apply(.appleReady) == .refusedForeignCloudStore)

        // The offline store is released and never opens for the server's workspace.
        #expect(harness.provider.openedKinds == [.local, .cloud, .local])
        #expect(harness.profileSession.activeKind == .local)
        #expect(harness.memory.workspaceID == nil)
    }

    @Test("a confirmed opening binds an unbound cloud store to its workspace")
    func confirmedOpeningBindsStore() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let harness = try ProductionSessionHarness(profile: profile, rememberedWorkspaceID: nil, binding: .newStore)

        #expect(try await harness.session.apply(.appleReady) == .openedCloud)

        #expect(try harness.binding.state() == .bound(profile.id))
    }

    @Test("store files an earlier version left without a binding never open, even for a confirmed workspace")
    func storeWithoutBindingNeverOpens() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let harness = try ProductionSessionHarness(profile: profile, rememberedWorkspaceID: profile.id, binding: .unboundExistingStore)

        #expect(try await harness.session.apply(.appleReady) == .refusedForeignCloudStore)

        #expect(harness.profileSession.activeKind == .local)
        #expect(harness.provider.openedKinds == [.local])
        #expect(try harness.binding.state() == .unboundExistingStore)
    }

    @Test("a cloud store bound to another workspace never opens for a confirmed one")
    func storeBoundElsewhereNeverOpens() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let harness = try ProductionSessionHarness(profile: profile, rememberedWorkspaceID: nil, binding: .bound(UUID()))

        #expect(try await harness.session.apply(.appleReady) == .refusedForeignCloudStore)

        #expect(harness.profileSession.activeKind == .local)
        #expect(harness.provider.openedKinds == [.local])
    }

    @Test(
        "the remembered workspace opens offline only from a store bound to it",
        arguments: [ProductionSessionHarness.BindingSetup.newStore, .unboundExistingStore, .bound(UUID())]
    )
    func offlineOpeningNeedsMatchingBinding(binding: ProductionSessionHarness.BindingSetup) async throws {
        let harness = try ProductionSessionHarness(profile: nil, rememberedWorkspaceID: UUID(), binding: binding)
        await harness.gateway.fail(with: .networkUnavailable)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.networkUnavailable)) {
            try await harness.session.apply(.appleReady)
        }
        #expect(harness.profileSession.activeKind == .local)
        #expect(harness.provider.openedKinds == [.local])
    }

    @Test("a store holding workspace A keeps A's data away from workspace B, on disk")
    func persistedStoreKeepsWorkspacesApart() async throws {
        let directory = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gateway = ProductionCanonicalGateway(
            profile: AppleWorkspaceProfile(displayName: "A", transferStatus: .startedWithoutCopy)
        )
        let launch = try PersistentSessionLaunch(directory: directory, gateway: gateway)
        #expect(try await launch.session.apply(.appleReady) == .openedCloud)
        try launch.createProject("Nur in A")
        try launch.session.closeAppleWorkspace()

        await gateway.setProfile(AppleWorkspaceProfile(displayName: "B", transferStatus: .startedWithoutCopy))
        #expect(try await launch.session.apply(.appleReady) == .refusedForeignCloudStore)

        // B reads nothing of A: the session stays in the local workspace.
        #expect(launch.profileSession.activeKind == .local)
        #expect(try launch.projectTitles().contains("Nur in A") == false)
        // And B wrote nothing into A's store: it holds exactly A's project, unchanged.
        #expect(try projectTitlesInCloudStore(in: directory) == ["Nur in A"])
    }

    @Test("after a start without a connection, workspace A's store stays apart from workspace B, on disk")
    func persistedStoreKeepsWorkspacesApartAfterOfflineStart() async throws {
        let directory = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let memory = TestOpenedWorkspaceMemory(workspaceID: nil)
        let gateway = ProductionCanonicalGateway(
            profile: AppleWorkspaceProfile(displayName: "A", transferStatus: .startedWithoutCopy)
        )
        // A launch with a connection opens A, binds the store and remembers A.
        let first = try PersistentSessionLaunch(directory: directory, gateway: gateway, memory: memory)
        #expect(try await first.session.apply(.appleReady) == .openedCloud)
        try first.createProject("Nur in A")
        try first.session.closeAppleWorkspace()

        // A cold start without a connection opens A from its bound store, which takes a change.
        await gateway.fail(with: .networkUnavailable)
        let second = try PersistentSessionLaunch(directory: directory, gateway: gateway, memory: memory)
        #expect(try await second.session.apply(.appleReady) == .openedCloudFromCache)
        try second.createProject("Offline in A")

        // The connection returns and the server names B, as after an iCloud account change.
        await gateway.setProfile(AppleWorkspaceProfile(displayName: "B", transferStatus: .startedWithoutCopy))
        await gateway.recover()
        #expect(try await second.session.apply(.appleReady) == .refusedForeignCloudStore)

        #expect(second.profileSession.activeKind == .local)
        #expect(memory.workspaceID == nil)
        #expect(try second.projectTitles().isDisjoint(with: ["Nur in A", "Offline in A"]))
        #expect(try projectTitlesInCloudStore(in: directory) == ["Nur in A", "Offline in A"])
    }

    @Test("a store an earlier version left without a binding keeps A's data away from workspace B, on disk")
    func storeWithoutBindingKeepsWorkspacesApart() async throws {
        let directory = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gateway = ProductionCanonicalGateway(
            profile: AppleWorkspaceProfile(displayName: "A", transferStatus: .startedWithoutCopy)
        )
        let earlierVersion = try PersistentSessionLaunch(directory: directory, gateway: gateway, bindsCloudStore: false)
        #expect(try await earlierVersion.session.apply(.appleReady) == .openedCloud)
        try earlierVersion.createProject("Nur in A")
        try earlierVersion.session.closeAppleWorkspace()
        #expect(try cloudStoreBinding(in: directory).state() == .unboundExistingStore)

        // The update starts while the server names B, as after an iCloud account change.
        await gateway.setProfile(AppleWorkspaceProfile(displayName: "B", transferStatus: .startedWithoutCopy))
        let update = try PersistentSessionLaunch(directory: directory, gateway: gateway)
        #expect(try await update.session.apply(.appleReady) == .refusedForeignCloudStore)

        #expect(update.profileSession.activeKind == .local)
        #expect(try update.projectTitles().contains("Nur in A") == false)
        #expect(try projectTitlesInCloudStore(in: directory) == ["Nur in A"])
        #expect(try cloudStoreBinding(in: directory).state() == .unboundExistingStore)
    }

    @Test("a store an earlier version left without a binding stays closed for its own workspace too, on disk")
    func storeWithoutBindingStaysClosedForItsWorkspace() async throws {
        let directory = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gateway = ProductionCanonicalGateway(
            profile: AppleWorkspaceProfile(displayName: "A", transferStatus: .startedWithoutCopy)
        )
        let earlierVersion = try PersistentSessionLaunch(directory: directory, gateway: gateway, bindsCloudStore: false)
        #expect(try await earlierVersion.session.apply(.appleReady) == .openedCloud)
        try earlierVersion.createProject("Nur in A")
        try earlierVersion.session.closeAppleWorkspace()

        // Nothing proves which workspace the files hold, so the server's answer cannot bind them.
        let update = try PersistentSessionLaunch(directory: directory, gateway: gateway)
        #expect(try await update.session.apply(.appleReady) == .refusedForeignCloudStore)

        #expect(update.profileSession.activeKind == .local)
        #expect(try projectTitlesInCloudStore(in: directory) == ["Nur in A"])
        #expect(try cloudStoreBinding(in: directory).state() == .unboundExistingStore)
    }

    @Test("a new store on disk is bound to the first confirmed workspace")
    func newStoreOnDiskIsBound() async throws {
        let directory = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = AppleWorkspaceProfile(displayName: "A", transferStatus: .startedWithoutCopy)
        let launch = try PersistentSessionLaunch(directory: directory, gateway: ProductionCanonicalGateway(profile: workspace))
        // The local store already exists on disk; it is no part of the cloud store.
        #expect(try cloudStoreBinding(in: directory).state() == .newStore)

        #expect(try await launch.session.apply(.appleReady) == .openedCloud)

        #expect(try cloudStoreBinding(in: directory).state() == .bound(workspace.id))
    }

    @Test("a workspace the server no longer has is forgotten and closed")
    func missingServerWorkspaceIsForgottenAndClosed() async throws {
        let harness = try ProductionSessionHarness(profile: nil, rememberedWorkspaceID: UUID())
        await harness.gateway.fail(with: .networkUnavailable)
        #expect(try await harness.session.apply(.appleReady) == .openedCloudFromCache)
        await harness.gateway.recover()

        let result = try await harness.session.apply(.appleReady)

        #expect(result == .keptLocal)
        #expect(harness.profileSession.activeKind == .local)
        #expect(harness.memory.workspaceID == nil)
    }

    @Test(
        "a definite failure closes a workspace opened from the local cloud store",
        arguments: [CanonicalAppleWorkspaceGatewayError.accountUnavailable, .other]
    )
    func definiteFailureClosesUnconfirmedWorkspace(failure: CanonicalAppleWorkspaceGatewayError) async throws {
        let harness = try ProductionSessionHarness(profile: nil, rememberedWorkspaceID: UUID())
        await harness.gateway.fail(with: .networkUnavailable)
        #expect(try await harness.session.apply(.appleReady) == .openedCloudFromCache)
        await harness.gateway.fail(with: failure)

        #expect(try await harness.session.apply(.appleReady) == .closedUnconfirmedWorkspace)

        #expect(harness.profileSession.activeKind == .local)
    }

    @Test("a confirmed workspace stays open on a definite failure, as before")
    func confirmedWorkspaceSurvivesDefiniteFailure() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let harness = try ProductionSessionHarness(profile: profile, rememberedWorkspaceID: nil)
        #expect(try await harness.session.apply(.appleReady) == .openedCloud)
        await harness.gateway.fail(with: .accountUnavailable)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.accountUnavailable)) {
            try await harness.session.apply(.appleReady)
        }
        #expect(harness.profileSession.activeKind == .cloud)
    }

    @Test("an open Apple workspace stays as it is while the connection is gone")
    func openCloudWorkspaceIsNotReopenedFromCache() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let harness = try ProductionSessionHarness(profile: profile, rememberedWorkspaceID: nil)
        #expect(try await harness.session.apply(.appleReady) == .openedCloud)
        let openedBefore = harness.provider.openedKinds

        #expect(try await harness.session.apply(.temporarilyUnavailable) == .unchanged)
        await harness.gateway.fail(with: .networkUnavailable)
        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.networkUnavailable)) {
            try await harness.session.apply(.appleReady)
        }

        #expect(harness.profileSession.activeScope == WorkspaceScope(kind: .cloud, workspaceID: profile.id))
        #expect(harness.provider.openedKinds == openedBefore)
    }
}

@MainActor
struct RemotelyDeletedAppleWorkspaceTests {
    private let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)

    @Test("a deleted workspace stays closed and this device's copy is reported")
    func deletedWorkspaceStaysClosedWithLocalCopy() async throws {
        let harness = try ProductionSessionHarness(profile: profile, rememberedWorkspaceID: profile.id)
        await harness.gateway.markDeleted()

        let result = try await harness.session.apply(.appleReady)

        guard case let .closedDeletedWorkspace(mark, holdsLocalCopy) = result else {
            Issue.record("expected a deleted workspace, got \(result)")
            return
        }
        #expect(mark.workspaceID == profile.id)
        #expect(holdsLocalCopy)
        #expect(harness.profileSession.activeKind == .local)
        #expect(harness.provider.openedKinds == [.local])
        #expect(harness.memory.workspaceID == nil)
    }

    @Test("a device without a cloud store has no copy of a deleted workspace")
    func deletedWorkspaceWithoutLocalCopy() async throws {
        let harness = try ProductionSessionHarness(profile: profile, binding: .newStore)
        await harness.gateway.markDeleted()

        let result = try await harness.session.apply(.appleReady)

        #expect(result == .closedDeletedWorkspace(
            AppleWorkspaceDeletionMark(workspaceID: profile.id, deletedAt: profile.modifiedAt),
            holdsLocalCopy: false
        ))
    }

    @Test("an open workspace closes at the next check after it was deleted elsewhere")
    func openWorkspaceClosesAtTheNextCheck() async throws {
        let harness = try ProductionSessionHarness(profile: profile, binding: .newStore)
        #expect(try await harness.session.apply(.appleReady) == .openedCloud)
        await harness.gateway.markDeleted()

        let result = try await harness.session.apply(.appleReady)

        #expect(result == .closedDeletedWorkspace(
            AppleWorkspaceDeletionMark(workspaceID: profile.id, deletedAt: profile.modifiedAt),
            holdsLocalCopy: true
        ))
        #expect(harness.profileSession.activeKind == .local)
    }

    @Test("the watch closes an open workspace that was deleted elsewhere")
    func watchClosesDeletedWorkspace() async throws {
        let harness = try ProductionSessionHarness(profile: profile, binding: .newStore)
        _ = try await harness.session.apply(.appleReady)
        await harness.gateway.markDeleted()

        let result = await harness.session.closeWorkspaceDeletedElsewhere()

        #expect(result == .closedDeletedWorkspace(
            AppleWorkspaceDeletionMark(workspaceID: profile.id, deletedAt: profile.modifiedAt),
            holdsLocalCopy: true
        ))
        #expect(harness.profileSession.activeKind == .local)
        #expect(harness.memory.workspaceID == nil)
    }

    @Test("the watch leaves a workspace open that still exists or cannot be checked")
    func watchLeavesExistingWorkspaceOpen() async throws {
        let harness = try ProductionSessionHarness(profile: profile, binding: .newStore)
        _ = try await harness.session.apply(.appleReady)

        #expect(await harness.session.closeWorkspaceDeletedElsewhere() == nil)
        await harness.gateway.markDeleted()
        await harness.gateway.fail(with: .networkUnavailable)
        #expect(await harness.session.closeWorkspaceDeletedElsewhere() == nil)

        #expect(harness.profileSession.activeKind == .cloud)
    }

    @Test("the watch asks nothing while the local workspace is open")
    func watchSkipsTheLocalWorkspace() async throws {
        let harness = try ProductionSessionHarness(profile: profile, binding: .newStore)
        await harness.gateway.markDeleted()

        #expect(await harness.session.closeWorkspaceDeletedElsewhere() == nil)
        #expect(await harness.gateway.fetchCount == 0)
    }
}

@MainActor
final class ProductionSessionHarness {
    /// Which workspace the local cloud store is bound to when the test starts.
    enum BindingSetup: Sendable {
        /// Bound to the remembered workspace, as after an opening with a connection; a new
        /// store without one.
        case sameAsMemory
        case newStore
        /// Store files an earlier version left without a binding.
        case unboundExistingStore
        case bound(UUID)
    }

    fileprivate let provider: ProductionSessionStoreProvider
    let profileSession: ProfileSession
    fileprivate let gateway: ProductionCanonicalGateway
    fileprivate let memory: TestOpenedWorkspaceMemory
    let binding: MemoryCloudStoreBinding
    let session: ProductionAppleProfileSession

    init(
        profile: AppleWorkspaceProfile?,
        rememberedWorkspaceID: UUID? = nil,
        binding bindingSetup: BindingSetup = .sameAsMemory
    ) throws {
        let provider = ProductionSessionStoreProvider()
        self.provider = provider
        let bindingState: CloudStoreBindingState = switch bindingSetup {
        case .sameAsMemory: rememberedWorkspaceID.map(CloudStoreBindingState.bound) ?? .newStore
        case .newStore: .newStore
        case .unboundExistingStore: .unboundExistingStore
        case let .bound(workspaceID): .bound(workspaceID)
        }
        binding = MemoryCloudStoreBinding(state: bindingState)
        profileSession = try ProfileSession(provider: provider.open, cloudStoreBinding: binding)
        gateway = ProductionCanonicalGateway(profile: profile)
        let memory = TestOpenedWorkspaceMemory(workspaceID: rememberedWorkspaceID)
        self.memory = memory
        // As in the live composition: confirmed cloud workspaces are remembered.
        profileSession.onConfirmedCloudWorkspace = { memory.remember($0) }
        let canonical = CanonicalAppleWorkspaceStore(gateway: gateway)
        session = ProductionAppleProfileSession(
            profileSession: profileSession,
            canonicalWorkspaceStore: canonical,
            openedWorkspace: memory
        )
    }
}

@MainActor
private final class TestOpenedWorkspaceMemory: OpenedAppleWorkspaceRemembering {
    private(set) var workspaceID: UUID?

    init(workspaceID: UUID?) {
        self.workspaceID = workspaceID
    }

    func rememberedWorkspaceID() -> UUID? {
        workspaceID
    }

    func remember(_ workspaceID: UUID?) {
        self.workspaceID = workspaceID
    }
}

@MainActor
private final class ProductionSessionStoreProvider {
    private(set) var openedKinds: [WorkspaceStoreKind] = []
    private var containers: [WorkspaceStoreKind: ModelContainer] = [:]

    func open(kind: WorkspaceStoreKind) throws -> ModelContainer {
        openedKinds.append(kind)
        if let existing = containers[kind] {
            return existing
        }
        let container = try ModelContainer(
            for: BoardifySchemaV1_2.schema,
            configurations: [
                ModelConfiguration(
                    kind == .local ? "Local" : "Cloud",
                    schema: BoardifySchemaV1_2.schema,
                    isStoredInMemoryOnly: true
                ),
            ]
        )
        containers[kind] = container
        return container
    }
}

private actor ProductionCanonicalGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord?
    private var failure: CanonicalAppleWorkspaceGatewayError?
    private(set) var fetchCount = 0

    init(profile: AppleWorkspaceProfile?) {
        record = profile.map(CanonicalAppleWorkspaceRecord.from)
    }

    func fail(with failure: CanonicalAppleWorkspaceGatewayError) {
        self.failure = failure
    }

    func recover() {
        failure = nil
    }

    func setProfile(_ profile: AppleWorkspaceProfile?) {
        record = profile.map(CanonicalAppleWorkspaceRecord.from)
    }

    /// As after another device deleted the Apple data: the record stays as a mark.
    func markDeleted() {
        record?.transferStatus = CanonicalAppleWorkspaceRecordCodec.deletedStatus
        record?.displayName = ""
        record?.transferSourceFingerprint = nil
        record?.transferClaimID = nil
    }

    func fetchCanonicalRecord() throws -> CanonicalAppleWorkspaceRecord? {
        fetchCount += 1
        if let failure { throw failure }
        return record
    }

    func saveCanonicalRecord(
        _ record: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) throws -> CanonicalAppleWorkspaceRecord {
        throw CanonicalAppleWorkspaceGatewayError.other
    }

    func updateCanonicalTransferStatus(
        expectedProfileID: UUID,
        expectedStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        to newStatus: ProfileTransferStatus,
        transferSourceFingerprint: WorkspaceSnapshotFingerprint?,
        transferClaimID: UUID?,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord {
        guard var current = record,
              current.profileID == expectedProfileID.uuidString,
              current.transferStatus == expectedStatus.rawValue,
              current.transferSourceFingerprint == expectedFingerprint?.rawValue,
              current.transferClaimID == expectedClaimID?.uuidString
        else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        current.transferStatus = newStatus.rawValue
        current.transferSourceFingerprint = transferSourceFingerprint?.rawValue
        current.transferClaimID = transferClaimID?.uuidString
        current.modifiedAt = modifiedAt
        record = current
        return current
    }
}

private actor DeferredProductionCanonicalGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord?
    private(set) var waitingCount = 0
    private var continuation: CheckedContinuation<Void, Never>?

    init(profile: AppleWorkspaceProfile?) {
        record = profile.map(CanonicalAppleWorkspaceRecord.from)
    }

    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord? {
        waitingCount += 1
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
        return record
    }

    func releaseFetch() {
        continuation?.resume()
        continuation = nil
    }

    func saveCanonicalRecord(
        _ record: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) async throws -> CanonicalAppleWorkspaceRecord {
        throw CanonicalAppleWorkspaceGatewayError.other
    }

    func updateCanonicalTransferStatus(
        expectedProfileID: UUID,
        expectedStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        to newStatus: ProfileTransferStatus,
        transferSourceFingerprint: WorkspaceSnapshotFingerprint?,
        transferClaimID: UUID?,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord {
        throw CanonicalAppleWorkspaceGatewayError.other
    }
}

/// The cloud store's binding in memory, as the file binding keeps it next to `Cloud.store`.
@MainActor
final class MemoryCloudStoreBinding: CloudStoreBinding {
    private var currentState: CloudStoreBindingState

    init(state: CloudStoreBindingState) {
        currentState = state
    }

    func state() throws -> CloudStoreBindingState {
        currentState
    }

    func bind(to workspaceID: UUID) throws {
        currentState = .bound(workspaceID)
    }
}

/// One app launch on a store directory: a fresh session over the same files, as after a restart.
@MainActor
private struct PersistentSessionLaunch {
    let profileSession: ProfileSession
    let session: ProductionAppleProfileSession

    /// `bindsCloudStore: false` launches a version from before the binding.
    init(
        directory: URL,
        gateway: ProductionCanonicalGateway,
        memory: TestOpenedWorkspaceMemory? = nil,
        bindsCloudStore: Bool = true
    ) throws {
        profileSession = try ProfileSession(
            provider: { kind in try persistentContainer(kind, in: directory) },
            cloudStoreBinding: bindsCloudStore ? cloudStoreBinding(in: directory) : nil
        )
        if let memory {
            profileSession.onConfirmedCloudWorkspace = { memory.remember($0) }
        }
        session = ProductionAppleProfileSession(
            profileSession: profileSession,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            openedWorkspace: memory
        )
    }

    func createProject(_ title: String) throws {
        _ = try profileSession.repositories.board.createProject(
            title: title,
            details: nil,
            columnTitles: BoardDefaultColumnTitles(first: "Offen", second: "In Arbeit", completion: "Erledigt")
        )
    }

    func projectTitles() throws -> Set<String> {
        Set(try profileSession.repositories.board.fetchProjects().map(\.title))
    }
}

@MainActor
private func cloudStoreBinding(in directory: URL) -> FileCloudStoreBinding {
    FileCloudStoreBinding(storeURL: WorkspaceStoreLocations(rootDirectory: directory).url(for: .cloud))
}

private func makeStoreDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("BoardifyStoreBinding-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

/// What the cloud store file holds, read through a container of its own.
@MainActor
private func projectTitlesInCloudStore(in directory: URL) throws -> Set<String> {
    let container = try persistentContainer(.cloud, in: directory)
    let repository = BoardRepository(container: container, availability: DynamicBoardMutationAvailability())
    return Set(try repository.fetchProjects().map(\.title))
}

/// A store on disk without CloudKit, reopened for every activation like the live factory.
private func persistentContainer(_ kind: WorkspaceStoreKind, in directory: URL) throws -> ModelContainer {
    try ModelContainer(
        for: BoardifySchemaV1_2.schema,
        configurations: [
            ModelConfiguration(
                kind == .local ? "Local" : "Cloud",
                schema: BoardifySchemaV1_2.schema,
                url: directory.appendingPathComponent(kind == .local ? "Local.store" : "Cloud.store"),
                cloudKitDatabase: .none
            ),
        ]
    )
}
