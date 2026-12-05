import Foundation
import Security
import SwiftData
import Testing
@testable import BoardifyCore

private let transferClaimID = UUID(
    uuidString: "00000000-0000-0000-0000-000000000014"
)!
private let emptySnapshot = WorkspaceSnapshot(
    projects: [],
    boardColumns: [],
    tasks: [],
    subtasks: [],
    tags: [],
    taskTags: [],
    noteTags: [],
    notes: [],
    calendarEvents: [],
    attachments: []
)
private struct PausedTransferError: Error {}

struct WorkspaceTransferCoordinatorTests {
    @Test("copies a complete local workspace once and preserves attachment bytes")
    @MainActor
    func copiesCompleteWorkspace() async throws {
        let localContainer = try makeContainer()
        let cloudContainer = try makeContainer()
        let local = WorkspaceRepositories(container: localContainer)
        let cloud = WorkspaceRepositories(container: cloudContainer)
        let snapshot = makeCompleteSnapshot()
        try local.snapshotWriter.writeToEmptyWorkspace(snapshot)
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: TestWorkspaceTransferClaimStore()
        )

        let result = try await coordinator.copyLocalWorkspace(
            forExpectedProfileID: profile.id
        )

        #expect(result == .copiedNewLocalWorkspace(profile: try await gateway.profile()))
        #expect(try local.snapshots.read() == snapshot)
        let copiedCloudSnapshot = try cloud.snapshots.read()
        #expect(copiedCloudSnapshot == snapshot)
        #expect(try #require(cloud.snapshots.read().attachments.first).data == Data([1, 2, 3]))
    }

    @Test("rejects an empty local workspace before reserving a copy")
    @MainActor
    func rejectsEmptyLocalWorkspace() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        let coordinator = WorkspaceTransferCoordinator(localRepositories: local, cloudRepositories: cloud, canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway), transferClaimStore: TestWorkspaceTransferClaimStore())

        await #expect(throws: WorkspaceTransferCoordinatorError.emptyLocalWorkspace) {
            _ = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)
        }
        #expect(await gateway.updateCount == 0)
        #expect(try cloud.snapshots.read().projects.isEmpty)
    }

    @Test("propagates a failed copy claim and keeps the cloud workspace empty")
    @MainActor
    func propagatesClaimFailureWithoutWritingCloudData() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let snapshot = makeCompleteSnapshot()
        try local.snapshotWriter.writeToEmptyWorkspace(snapshot)
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        await gateway.failNextUpdate(with: .networkUnavailable)
        let coordinator = WorkspaceTransferCoordinator(localRepositories: local, cloudRepositories: cloud, canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway), transferClaimStore: TestWorkspaceTransferClaimStore())

        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.networkUnavailable)) {
            _ = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)
        }
        #expect(try cloud.snapshots.read().projects.isEmpty)
        #expect(await gateway.updateCount == 1)
    }

    @Test("a failed unreserved claim does not poison a changed local source")
    @MainActor
    func changedSourceCanRetryAfterDefiniteReservationFailure() async throws {
        let localContainer = try makeContainer()
        let local = WorkspaceRepositories(container: localContainer)
        let cloud = WorkspaceRepositories(container: try makeContainer())
        try local.snapshotWriter.writeToEmptyWorkspace(makeCompleteSnapshot())
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        await gateway.failNextUpdate(with: .networkUnavailable)
        let operations = CoordinatorTransferClaimKeychainOperations()
        let firstClaimID = UUID()
        let secondClaimID = UUID()
        var nextClaimID = firstClaimID
        let claimStore = KeychainWorkspaceTransferClaimStore(
            service: "test-transfer",
            operations: operations,
            makeClaimID: {
                defer { nextClaimID = secondClaimID }
                return nextClaimID
            }
        )
        let firstAttempt = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: claimStore,
            cloudOccupancyChecker: TestWorkspaceCloudOccupancyChecker()
        )

        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.networkUnavailable)) {
            _ = try await firstAttempt.copyLocalWorkspace(
                forExpectedProfileID: profile.id
            )
        }

        let context = ModelContext(localContainer)
        let project = try #require(try context.fetch(FetchDescriptor<Project>()).first)
        project.title = "Nach dem fehlgeschlagenen Versuch geändert"
        try context.save()

        let retry = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: claimStore,
            cloudOccupancyChecker: TestWorkspaceCloudOccupancyChecker()
        )
        _ = try await retry.copyLocalWorkspace(forExpectedProfileID: profile.id)

        #expect(try cloud.snapshots.read() == local.snapshots.read())
        #expect(try await gateway.profile().transferStatus == .copiedLocalWorkspace)
    }

    @Test("only the owner can write when two device caches are empty for the same claim")
    @MainActor
    func secondDeviceCannotWriteTheSameClaim() async throws {
        let snapshot = makeCompleteSnapshot()
        let ownerLocal = WorkspaceRepositories(container: try makeContainer())
        let ownerCloud = WorkspaceRepositories(container: try makeContainer())
        let otherLocal = WorkspaceRepositories(container: try makeContainer())
        let otherCloud = WorkspaceRepositories(container: try makeContainer())
        try ownerLocal.snapshotWriter.writeToEmptyWorkspace(snapshot)
        try otherLocal.snapshotWriter.writeToEmptyWorkspace(snapshot)
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        let ownerClaimID = UUID()
        let ownerClaimStore = TestWorkspaceTransferClaimStore(
            generatedClaimID: ownerClaimID
        )
        let interruptedOwner = WorkspaceTransferCoordinator(
            localRepositories: ownerLocal,
            cloudRepositories: ownerCloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: ownerClaimStore,
            fingerprint: WorkspaceSnapshotFingerprint.init(for:),
            beforeCloudWrite: { throw PausedTransferError() }
        )

        await #expect(throws: PausedTransferError.self) {
            _ = try await interruptedOwner.copyLocalWorkspace(
                forExpectedProfileID: profile.id
            )
        }

        let otherClaimStore = TestWorkspaceTransferClaimStore(
            generatedClaimID: ownerClaimID
        )
        let otherDevice = WorkspaceTransferCoordinator(
            localRepositories: otherLocal,
            cloudRepositories: otherCloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: otherClaimStore
        )
        await #expect(throws: WorkspaceTransferCoordinatorError.copyClaimedByAnotherTransfer(
            existing: ownerClaimID,
            requested: nil
        )) {
            _ = try await otherDevice.copyLocalWorkspace(
                forExpectedProfileID: profile.id
            )
        }
        #expect(try ownerCloud.snapshots.read() == emptySnapshot)
        #expect(try otherCloud.snapshots.read() == emptySnapshot)

        let ownerRetry = WorkspaceTransferCoordinator(
            localRepositories: ownerLocal,
            cloudRepositories: ownerCloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: ownerClaimStore
        )
        _ = try await ownerRetry.copyLocalWorkspace(
            forExpectedProfileID: profile.id
        )
        #expect(try ownerCloud.snapshots.read() == snapshot)
        #expect(try otherCloud.snapshots.read() == emptySnapshot)
    }

    @Test("a concurrent claim race is reported as another transfer owner")
    @MainActor
    func concurrentClaimRaceUsesCoordinatorError() async throws {
        let snapshot = makeCompleteSnapshot()
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        try local.snapshotWriter.writeToEmptyWorkspace(snapshot)
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        let ownerClaimID = UUID()
        let competingClaimID = UUID()
        let fingerprint = try WorkspaceSnapshotFingerprint(for: snapshot)
        await gateway.claimDuringUpdate(
            number: 1,
            fingerprint: fingerprint,
            claimID: ownerClaimID
        )
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: TestWorkspaceTransferClaimStore(
                generatedClaimID: competingClaimID
            )
        )

        await #expect(throws: WorkspaceTransferCoordinatorError.copyClaimedByAnotherTransfer(
            existing: ownerClaimID,
            requested: competingClaimID
        )) {
            _ = try await coordinator.copyLocalWorkspace(
                forExpectedProfileID: profile.id
            )
        }
        #expect(try cloud.snapshots.read() == emptySnapshot)
    }

    @Test("converges when another device writes the claimed cloud snapshot during reservation")
    @MainActor
    func concurrentClaimWriteCompletesWithoutASecondWriterAttempt() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let snapshot = makeCompleteSnapshot()
        try local.snapshotWriter.writeToEmptyWorkspace(snapshot)
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        await gateway.setUpdateHook { updateNumber in
            guard updateNumber == 1 else { return }
            try cloud.snapshotWriter.writeToEmptyWorkspace(snapshot)
        }
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: TestWorkspaceTransferClaimStore()
        )

        let result = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)

        #expect(result == .completedExistingCopy(profile: try await gateway.profile()))
        #expect(try cloud.snapshots.read() == snapshot)
        #expect(await gateway.updateCount == 2)
    }

    @Test("converges after target-not-empty when the concurrent target exactly matches the claim")
    @MainActor
    func concurrentWriteAfterFreshCloudReadCompletesWithoutWriterError() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let snapshot = makeCompleteSnapshot()
        try local.snapshotWriter.writeToEmptyWorkspace(snapshot)
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: TestWorkspaceTransferClaimStore(),
            fingerprint: WorkspaceSnapshotFingerprint.init(for:),
            beforeCloudWrite: {
                try cloud.snapshotWriter.writeToEmptyWorkspace(snapshot)
            }
        )

        let result = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)

        #expect(result == .completedExistingCopy(profile: try await gateway.profile()))
        #expect(try cloud.snapshots.read() == snapshot)
        #expect(await gateway.updateCount == 2)
    }

    @Test("does not complete a different cloud snapshot when fingerprints collide")
    @MainActor
    func fingerprintCollisionStillRequiresExactCloudSnapshot() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let localSnapshot = makeCompleteSnapshot()
        let cloudSnapshot = makeDifferentSnapshot()
        try local.snapshotWriter.writeToEmptyWorkspace(localSnapshot)
        try cloud.snapshotWriter.writeToEmptyWorkspace(cloudSnapshot)
        let collision = try #require(WorkspaceSnapshotFingerprint(
            rawValue: "v1:0000000000000000000000000000000000000000000000000000000000000000"
        ))
        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .copyingLocalWorkspace,
            transferSourceFingerprint: collision,
            transferClaimID: transferClaimID
        )
        let gateway = TransferGateway(profile: profile)
        let claimStore = TestWorkspaceTransferClaimStore(
            preownedClaim: WorkspaceTransferClaim(
                profileID: profile.id,
                sourceFingerprint: collision,
                claimID: transferClaimID
            )
        )
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: claimStore,
            fingerprint: { _ in collision }
        )

        await #expect(throws: WorkspaceTransferCoordinatorError.cloudWorkspaceRequiresRepair(WorkspaceContentSummary(snapshot: cloudSnapshot))) {
            _ = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)
        }
        #expect(await gateway.updateCount == 0)
        #expect(try cloud.snapshots.read() == cloudSnapshot)
    }

    @Test("a stored v1 fingerprint still resumes an unchanged local source")
    @MainActor
    func legacyV1FingerprintResumesUnchangedSource() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let snapshot = makeCompleteSnapshot()
        try local.snapshotWriter.writeToEmptyWorkspace(snapshot)
        let fingerprint = try WorkspaceSnapshotFingerprint.hash(
            snapshot,
            formatVersion: WorkspaceSnapshotFingerprint.legacyFormatVersion
        )
        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .copyingLocalWorkspace,
            transferSourceFingerprint: fingerprint,
            transferClaimID: transferClaimID
        )
        let gateway = TransferGateway(profile: profile)
        let claimStore = TestWorkspaceTransferClaimStore(
            preownedClaim: WorkspaceTransferClaim(
                profileID: profile.id,
                sourceFingerprint: fingerprint,
                claimID: transferClaimID
            )
        )
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: claimStore
        )

        let result = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)

        #expect(result == .copiedNewLocalWorkspace(profile: try await gateway.profile()))
        #expect(try cloud.snapshots.read() == snapshot)
        #expect(fingerprint.rawValue.hasPrefix("v1:"))
    }

    @Test("treats a concurrent terminal completion during reservation as already completed")
    @MainActor
    func concurrentTerminalCompletionDuringReservationIsIdempotent() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        try local.snapshotWriter.writeToEmptyWorkspace(makeCompleteSnapshot())
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        await gateway.completeDuringUpdate(number: 1)
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: TestWorkspaceTransferClaimStore()
        )

        let result = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)

        #expect(result == .alreadyCompleted(profile: try await gateway.profile()))
        #expect(try cloud.snapshots.read().projects.isEmpty)
        #expect(await gateway.updateCount == 1)
    }

    @Test("preserves a copied-terminal reservation conflict when its recovery read fails")
    @MainActor
    func terminalReservationConflictSurvivesFailedRecoveryRead() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        try local.snapshotWriter.writeToEmptyWorkspace(makeCompleteSnapshot())
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        await gateway.completeDuringUpdate(number: 1)
        await gateway.failFetch(number: 4, with: .networkUnavailable)
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: TestWorkspaceTransferClaimStore()
        )

        await #expect(throws: CanonicalAppleWorkspaceStoreError.transferDecisionConflict(
            existing: .copiedLocalWorkspace,
            requested: .copyingLocalWorkspace
        )) {
            _ = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)
        }
        #expect(await gateway.updateCount == 1)
    }

    @Test("rejects a populated cloud workspace without mutation")
    @MainActor
    func rejectsPopulatedCloudWorkspace() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let localSnapshot = makeCompleteSnapshot()
        let cloudSnapshot = makeDifferentSnapshot()
        try local.snapshotWriter.writeToEmptyWorkspace(localSnapshot)
        try cloud.snapshotWriter.writeToEmptyWorkspace(cloudSnapshot)
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        let coordinator = WorkspaceTransferCoordinator(localRepositories: local, cloudRepositories: cloud, canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway), transferClaimStore: TestWorkspaceTransferClaimStore())

        await #expect(throws: WorkspaceTransferCoordinatorError.cloudWorkspaceAlreadyExists(WorkspaceContentSummary(snapshot: cloudSnapshot))) {
            _ = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)
        }
        #expect(await gateway.updateCount == 0)
        #expect(try cloud.snapshots.read() == cloudSnapshot)
    }

    @Test("a stale-empty SwiftData cache cannot authorize a cloud write")
    @MainActor
    func authoritativeRemoteOccupancyBlocksStaleEmptyCache() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let localSnapshot = makeCompleteSnapshot()
        try local.snapshotWriter.writeToEmptyWorkspace(localSnapshot)
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        let occupancyChecker = TestWorkspaceCloudOccupancyChecker(
            results: [.occupied]
        )
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: TestWorkspaceTransferClaimStore(),
            cloudOccupancyChecker: occupancyChecker
        )

        await #expect(throws: WorkspaceTransferCoordinatorError.cloudWorkspaceExistsRemotely) {
            _ = try await coordinator.copyLocalWorkspace(
                forExpectedProfileID: profile.id
            )
        }

        #expect(await occupancyChecker.checkCount == 1)
        #expect(await gateway.updateCount == 0)
        #expect(try cloud.snapshots.read() == emptySnapshot)
    }

    @Test("a failed authoritative occupancy check fails closed")
    @MainActor
    func failedRemoteOccupancyCheckCannotClaimOrWrite() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        try local.snapshotWriter.writeToEmptyWorkspace(makeCompleteSnapshot())
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: TestWorkspaceTransferClaimStore(),
            cloudOccupancyChecker: TestWorkspaceCloudOccupancyChecker(
                error: .networkUnavailable
            )
        )

        await #expect(throws: CanonicalAppleWorkspaceGatewayError.networkUnavailable) {
            _ = try await coordinator.copyLocalWorkspace(
                forExpectedProfileID: profile.id
            )
        }

        #expect(await gateway.updateCount == 0)
        #expect(try cloud.snapshots.read() == emptySnapshot)
    }

    @Test("remote occupancy is checked again after reserving and before writing")
    @MainActor
    func remoteOccupancyRaceAfterReservationCannotWrite() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        try local.snapshotWriter.writeToEmptyWorkspace(makeCompleteSnapshot())
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        let occupancyChecker = TestWorkspaceCloudOccupancyChecker(
            results: [.empty, .occupied]
        )
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: TestWorkspaceTransferClaimStore(),
            cloudOccupancyChecker: occupancyChecker
        )

        await #expect(throws: WorkspaceTransferCoordinatorError.cloudWorkspaceExistsRemotely) {
            _ = try await coordinator.copyLocalWorkspace(
                forExpectedProfileID: profile.id
            )
        }

        #expect(await occupancyChecker.checkCount == 2)
        #expect(await gateway.updateCount == 1)
        #expect(try cloud.snapshots.read() == emptySnapshot)
    }

    @Test("the canonical copy lease fences an ordinary cloud adoption before writing")
    @MainActor
    func canonicalCopyLeaseBlocksCompetingCloudAdoption() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        try local.snapshotWriter.writeToEmptyWorkspace(makeCompleteSnapshot())
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        let competingStore = CanonicalAppleWorkspaceStore(gateway: gateway)
        var competingWriterWasFenced = false
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: TestWorkspaceTransferClaimStore(),
            cloudOccupancyChecker: TestWorkspaceCloudOccupancyChecker(),
            fingerprint: WorkspaceSnapshotFingerprint.init(for:),
            beforeCloudWrite: {
                do {
                    _ = try await competingStore.adoptExistingCloudWorkspace(
                        forProfileID: profile.id
                    )
                } catch CanonicalAppleWorkspaceStoreError.transferDecisionConflict(
                    existing: .copyingLocalWorkspace,
                    requested: .startedWithoutCopy
                ) {
                    competingWriterWasFenced = true
                }
            }
        )

        _ = try await coordinator.copyLocalWorkspace(
            forExpectedProfileID: profile.id
        )

        #expect(competingWriterWasFenced)
        #expect(try cloud.snapshots.read() == local.snapshots.read())
    }

    @Test("a legacy ownerless copy remains readable but can never write")
    @MainActor
    func legacyOwnerlessCopyRequiresRepair() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let snapshot = makeCompleteSnapshot()
        try local.snapshotWriter.writeToEmptyWorkspace(snapshot)
        let fingerprint = try WorkspaceSnapshotFingerprint(for: snapshot)
        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .copyingLocalWorkspace,
            transferSourceFingerprint: fingerprint
        )
        let gateway = TransferGateway(profile: profile)
        await gateway.setContractVersion(
            CanonicalAppleWorkspaceRecordCodec.legacyContractVersion
        )
        let coordinator = WorkspaceTransferCoordinator(
            localRepositories: local,
            cloudRepositories: cloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: TestWorkspaceTransferClaimStore()
        )

        await #expect(throws: WorkspaceTransferCoordinatorError.copyOwnershipRequiresRepair) {
            _ = try await coordinator.copyLocalWorkspace(
                forExpectedProfileID: profile.id
            )
        }
        #expect(try cloud.snapshots.read() == emptySnapshot)
        #expect(await gateway.updateCount == 0)
    }

    @Test("does not read a corrupted local workspace after the user started without copying")
    @MainActor
    func startedWithoutCopyIsTerminalBeforeSnapshotReads() async throws {
        let localContainer = try makeContainer()
        let localContext = ModelContext(localContainer)
        let duplicateID = UUID()
        localContext.insert(Project(id: duplicateID, title: "A"))
        localContext.insert(Project(id: duplicateID, title: "B"))
        try localContext.save()
        let local = WorkspaceRepositories(container: localContainer)
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let gateway = TransferGateway(profile: profile)
        let coordinator = WorkspaceTransferCoordinator(localRepositories: local, cloudRepositories: cloud, canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway), transferClaimStore: TestWorkspaceTransferClaimStore())

        await #expect(throws: WorkspaceTransferCoordinatorError.startedWithoutCopy) {
            _ = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)
        }
        #expect(await gateway.updateCount == 0)
    }

    @Test("rejects a local source changed after its copy claim without writing cloud data")
    @MainActor
    func rejectsChangedClaimedSource() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let claimed = makeCompleteSnapshot()
        let changed = makeDifferentSnapshot()
        try local.snapshotWriter.writeToEmptyWorkspace(changed)
        let fingerprint = try WorkspaceSnapshotFingerprint(for: claimed)
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .copyingLocalWorkspace, transferSourceFingerprint: fingerprint, transferClaimID: transferClaimID)
        let gateway = TransferGateway(profile: profile)
        let claimStore = TestWorkspaceTransferClaimStore(
            preownedClaim: WorkspaceTransferClaim(
                profileID: profile.id,
                sourceFingerprint: fingerprint,
                claimID: transferClaimID
            )
        )
        let coordinator = WorkspaceTransferCoordinator(localRepositories: local, cloudRepositories: cloud, canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway), transferClaimStore: claimStore)

        await #expect(throws: WorkspaceTransferCoordinatorError.copySourceChanged) {
            _ = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)
        }
        #expect(try cloud.snapshots.read().projects.isEmpty)
        #expect(await gateway.updateCount == 0)
    }

    @Test("keeps a mismatching occupied cloud workspace unchanged during a claimed copy")
    @MainActor
    func rejectsMismatchingCloudDuringClaimedCopy() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let localSnapshot = makeCompleteSnapshot()
        let cloudSnapshot = makeDifferentSnapshot()
        try local.snapshotWriter.writeToEmptyWorkspace(localSnapshot)
        try cloud.snapshotWriter.writeToEmptyWorkspace(cloudSnapshot)
        let fingerprint = try WorkspaceSnapshotFingerprint(for: localSnapshot)
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .copyingLocalWorkspace, transferSourceFingerprint: fingerprint, transferClaimID: transferClaimID)
        let gateway = TransferGateway(profile: profile)
        let claimStore = TestWorkspaceTransferClaimStore(
            preownedClaim: WorkspaceTransferClaim(
                profileID: profile.id,
                sourceFingerprint: fingerprint,
                claimID: transferClaimID
            )
        )
        let coordinator = WorkspaceTransferCoordinator(localRepositories: local, cloudRepositories: cloud, canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway), transferClaimStore: claimStore)

        await #expect(throws: WorkspaceTransferCoordinatorError.cloudWorkspaceRequiresRepair(WorkspaceContentSummary(snapshot: cloudSnapshot))) {
            _ = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)
        }
        #expect(try cloud.snapshots.read() == cloudSnapshot)
        #expect(await gateway.updateCount == 0)
    }

    @Test("a persistent restart completes a copied target without duplicating it")
    @MainActor
    func persistentRestartCompletesCopiedTargetWithoutDuplicates() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "WorkspaceTransferCoordinator-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let localURL = directory.appendingPathComponent("Local.store")
        let cloudURL = directory.appendingPathComponent("Cloud.store")
        let snapshot = makeCompleteSnapshot()
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = TransferGateway(profile: profile)
        let claimStore = TestWorkspaceTransferClaimStore()
        await gateway.failUpdate(number: 2, with: .networkUnavailable)

        try await performPersistentCopyWithFailedCompletion(
            snapshot: snapshot,
            profileID: profile.id,
            localURL: localURL,
            cloudURL: cloudURL,
            gateway: gateway,
            claimStore: claimStore
        )

        let reopenedLocal = WorkspaceRepositories(
            container: try makePersistentContainer(at: localURL)
        )
        let reopenedCloud = WorkspaceRepositories(
            container: try makePersistentContainer(at: cloudURL)
        )
        let retry = WorkspaceTransferCoordinator(
            localRepositories: reopenedLocal,
            cloudRepositories: reopenedCloud,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            transferClaimStore: claimStore
        )
        let result = try await retry.copyLocalWorkspace(forExpectedProfileID: profile.id)
        let completedProfile = try await gateway.profile()
        #expect(result == .completedExistingCopy(profile: completedProfile))
        #expect(await gateway.updateCount == 3)
        #expect(try reopenedLocal.snapshots.read() == snapshot)
        #expect(try reopenedCloud.snapshots.read() == snapshot)
    }

    @Test("returns an already-completed terminal result without modifying either store")
    @MainActor
    func completedTransferIsIdempotent() async throws {
        let local = WorkspaceRepositories(container: try makeContainer())
        let cloud = WorkspaceRepositories(container: try makeContainer())
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .copiedLocalWorkspace)
        let gateway = TransferGateway(profile: profile)
        let coordinator = WorkspaceTransferCoordinator(localRepositories: local, cloudRepositories: cloud, canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway), transferClaimStore: TestWorkspaceTransferClaimStore())

        let result = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profile.id)

        #expect(result == .alreadyCompleted(profile: profile))
        #expect(await gateway.updateCount == 0)
    }
}

@MainActor private func makeContainer() throws -> ModelContainer {
    try WorkspaceStoreFactory(locations: .init(rootDirectory: FileManager.default.temporaryDirectory)).makeInMemoryContainer()
}

@MainActor private func makePersistentContainer(at storeURL: URL) throws -> ModelContainer {
    try WorkspaceStoreFactory(
        locations: .init(rootDirectory: storeURL.deletingLastPathComponent())
    ).makeTemporaryPersistentContainer(at: storeURL)
}

@MainActor private func performPersistentCopyWithFailedCompletion(
    snapshot: WorkspaceSnapshot,
    profileID: UUID,
    localURL: URL,
    cloudURL: URL,
    gateway: TransferGateway,
    claimStore: TestWorkspaceTransferClaimStore
) async throws {
    let local = WorkspaceRepositories(
        container: try makePersistentContainer(at: localURL)
    )
    let cloud = WorkspaceRepositories(
        container: try makePersistentContainer(at: cloudURL)
    )
    try local.snapshotWriter.writeToEmptyWorkspace(snapshot)
    let coordinator = WorkspaceTransferCoordinator(
        localRepositories: local,
        cloudRepositories: cloud,
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
        transferClaimStore: claimStore
    )

    await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.networkUnavailable)) {
        _ = try await coordinator.copyLocalWorkspace(forExpectedProfileID: profileID)
    }
    #expect(try local.snapshots.read() == snapshot)
    #expect(try cloud.snapshots.read() == snapshot)
    #expect(await gateway.updateCount == 2)
}

private func makeCompleteSnapshot() -> WorkspaceSnapshot {
    let created = Date(timeIntervalSinceReferenceDate: 1)
    let projectID = UUID()
    let columnID = UUID()
    let taskID = UUID()
    let tagID = UUID()
    let noteID = UUID()
    return WorkspaceSnapshot(
        projects: [.init(id: projectID, title: "Projekt", details: "Details", sortOrder: 1, isArchived: false, createdAt: created, modifiedAt: created)],
        boardColumns: [.init(id: columnID, title: "Spalte", sortOrder: 1, createdAt: created, modifiedAt: created, projectID: projectID)],
        tasks: [.init(id: taskID, title: "Aufgabe", details: "Details", priority: .high, dueAt: created, completedAt: nil, sortOrder: 1, createdAt: created, modifiedAt: created, projectID: projectID, columnID: columnID)],
        subtasks: [.init(id: UUID(), title: "Teilaufgabe", isCompleted: false, sortOrder: 1, createdAt: created, modifiedAt: created, taskID: taskID)],
        tags: [.init(id: tagID, name: "Tag", colorValue: "#000000", createdAt: created, modifiedAt: created)],
        taskTags: [.init(id: UUID(), createdAt: created, modifiedAt: created, taskID: taskID, tagID: tagID)],
        noteTags: [.init(id: UUID(), createdAt: created, modifiedAt: created, noteID: noteID, tagID: tagID)],
        notes: [.init(id: noteID, title: "Notiz", markdown: "Text", createdAt: created, modifiedAt: created, projectID: projectID)],
        calendarEvents: [.init(id: UUID(), title: "Termin", details: nil, startsAt: created, endsAt: created, isAllDay: false, recurrenceValue: nil, createdAt: created, modifiedAt: created, projectID: projectID)],
        attachments: [.init(id: UUID(), fileName: "datei", mediaType: "application/octet-stream", byteCount: 3, checksum: "abc", data: Data([1, 2, 3]), createdAt: created, modifiedAt: created, projectID: projectID, taskID: taskID, noteID: noteID)]
    )
}

private func makeDifferentSnapshot() -> WorkspaceSnapshot {
    let date = Date(timeIntervalSinceReferenceDate: 2)
    return WorkspaceSnapshot(
        projects: [.init(id: UUID(), title: "Anderes Projekt", details: nil, sortOrder: 1, isArchived: false, createdAt: date, modifiedAt: date)],
        boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: []
    )
}

private actor TransferGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord
    private var fetchErrors: [Int: CanonicalAppleWorkspaceGatewayError] = [:]
    private var updateErrors: [Int: CanonicalAppleWorkspaceGatewayError] = [:]
    private var updateHook: (@MainActor @Sendable (Int) async throws -> Void)?
    private var completionUpdates: Set<Int> = []
    private var claimUpdates: [Int: (WorkspaceSnapshotFingerprint, UUID)] = [:]
    private(set) var fetchCount = 0
    private(set) var updateCount = 0

    init(profile: AppleWorkspaceProfile) { record = .from(profile) }

    func profile() throws -> AppleWorkspaceProfile { try CanonicalAppleWorkspaceRecordCodec.decode(record) }
    func failNextUpdate(with error: CanonicalAppleWorkspaceGatewayError) {
        updateErrors[updateCount + 1] = error
    }
    func failFetch(number: Int, with error: CanonicalAppleWorkspaceGatewayError) {
        fetchErrors[number] = error
    }
    func failUpdate(number: Int, with error: CanonicalAppleWorkspaceGatewayError) {
        updateErrors[number] = error
    }
    func setUpdateHook(
        _ hook: @escaping @MainActor @Sendable (Int) async throws -> Void
    ) {
        updateHook = hook
    }
    func completeDuringUpdate(number: Int) { completionUpdates.insert(number) }
    func setContractVersion(_ contractVersion: Int) {
        record.contractVersion = contractVersion
    }
    func claimDuringUpdate(
        number: Int,
        fingerprint: WorkspaceSnapshotFingerprint,
        claimID: UUID
    ) {
        claimUpdates[number] = (fingerprint, claimID)
    }
    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord? {
        fetchCount += 1
        if let error = fetchErrors.removeValue(forKey: fetchCount) {
            throw error
        }
        return record
    }
    func saveCanonicalRecord(_ record: CanonicalAppleWorkspaceRecord, savePolicy: CanonicalAppleWorkspaceSavePolicy) async throws -> CanonicalAppleWorkspaceRecord { self.record }
    func updateCanonicalTransferStatus(expectedProfileID: UUID, expectedStatus: ProfileTransferStatus, expectedFingerprint: WorkspaceSnapshotFingerprint?, expectedClaimID: UUID?, to newStatus: ProfileTransferStatus, transferSourceFingerprint: WorkspaceSnapshotFingerprint?, transferClaimID: UUID?, modifiedAt: Date) async throws -> CanonicalAppleWorkspaceRecord {
        updateCount += 1
        if let updateHook {
            try await updateHook(updateCount)
        }
        if let error = updateErrors.removeValue(forKey: updateCount) {
            throw error
        }
        if let (fingerprint, claimID) = claimUpdates.removeValue(forKey: updateCount) {
            record.transferStatus = ProfileTransferStatus.copyingLocalWorkspace.rawValue
            record.transferSourceFingerprint = fingerprint.rawValue
            record.transferClaimID = claimID.uuidString
        }
        if completionUpdates.contains(updateCount) {
            record.transferStatus = ProfileTransferStatus.copiedLocalWorkspace.rawValue
            record.transferSourceFingerprint = transferSourceFingerprint?.rawValue
            record.transferClaimID = transferClaimID?.uuidString
        }
        guard record.profileID == expectedProfileID.uuidString, record.transferStatus == expectedStatus.rawValue, record.transferSourceFingerprint == expectedFingerprint?.rawValue, record.transferClaimID == expectedClaimID?.uuidString else { throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged }
        record.contractVersion = AppleWorkspaceProfile.contractVersion
        record.transferStatus = newStatus.rawValue
        record.transferSourceFingerprint = transferSourceFingerprint?.rawValue
        record.transferClaimID = transferClaimID?.uuidString
        record.modifiedAt = modifiedAt
        return record
    }
}

private actor TestWorkspaceCloudOccupancyChecker: WorkspaceCloudOccupancyChecking {
    private var results: [WorkspaceCloudOccupancy]
    private let error: CanonicalAppleWorkspaceGatewayError?
    private(set) var checkCount = 0

    init(
        results: [WorkspaceCloudOccupancy] = [.empty, .empty],
        error: CanonicalAppleWorkspaceGatewayError? = nil
    ) {
        self.results = results
        self.error = error
    }

    func currentOccupancy() async throws -> WorkspaceCloudOccupancy {
        checkCount += 1
        if let error { throw error }
        guard results.isEmpty == false else { return .empty }
        return results.removeFirst()
    }
}

@MainActor
private extension WorkspaceTransferCoordinator {
    convenience init(
        localRepositories: WorkspaceRepositories,
        cloudRepositories: WorkspaceRepositories,
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore,
        transferClaimStore: any WorkspaceTransferClaimStoring,
        fingerprint: @escaping (WorkspaceSnapshot) throws -> WorkspaceSnapshotFingerprint = WorkspaceSnapshotFingerprint.init(for:),
        beforeCloudWrite: (() async throws -> Void)? = nil
    ) {
        self.init(
            localRepositories: localRepositories,
            cloudRepositories: cloudRepositories,
            canonicalWorkspaceStore: canonicalWorkspaceStore,
            transferClaimStore: transferClaimStore,
            cloudOccupancyChecker: TestWorkspaceCloudOccupancyChecker(),
            fingerprint: fingerprint,
            beforeCloudWrite: beforeCloudWrite
        )
    }
}

private final class CoordinatorTransferClaimKeychainOperations: KeychainSecurityOperating {
    private var dataByAccount: [String: Data] = [:]

    func add(_ attributes: [CFString: Any]) -> OSStatus {
        guard let account = attributes[kSecAttrAccount] as? String else {
            return errSecParam
        }
        guard dataByAccount[account] == nil else { return errSecDuplicateItem }
        dataByAccount[account] = attributes[kSecValueData] as? Data
        return errSecSuccess
    }

    func update(
        _ query: [CFString: Any],
        attributes: [CFString: Any]
    ) -> OSStatus {
        errSecItemNotFound
    }

    func copyMatching(
        _ query: [CFString: Any],
        result: UnsafeMutablePointer<CFTypeRef?>?
    ) -> OSStatus {
        guard let account = query[kSecAttrAccount] as? String,
              let data = dataByAccount[account]
        else { return errSecItemNotFound }
        result?.pointee = data as CFData
        return errSecSuccess
    }

    func delete(_ query: [CFString: Any]) -> OSStatus {
        guard let account = query[kSecAttrAccount] as? String else {
            return errSecParam
        }
        dataByAccount[account] = nil
        return errSecSuccess
    }
}

@MainActor
private final class TestWorkspaceTransferClaimStore: WorkspaceTransferClaimStoring {
    private let generatedClaimID: UUID
    private var claims: [UUID: WorkspaceTransferClaim] = [:]

    init(
        generatedClaimID: UUID = transferClaimID,
        preownedClaim: WorkspaceTransferClaim? = nil
    ) {
        self.generatedClaimID = generatedClaimID
        if let preownedClaim {
            claims[preownedClaim.profileID] = preownedClaim
        }
    }

    func claim(
        forProfileID profileID: UUID,
        sourceFingerprint: WorkspaceSnapshotFingerprint
    ) -> WorkspaceTransferClaim {
        if let existing = claims[profileID] {
            return existing
        }
        let claim = WorkspaceTransferClaim(
            profileID: profileID,
            sourceFingerprint: sourceFingerprint,
            claimID: generatedClaimID
        )
        claims[profileID] = claim
        return claim
    }

    func existingClaim(
        forProfileID profileID: UUID,
        sourceFingerprint: WorkspaceSnapshotFingerprint
    ) -> WorkspaceTransferClaim? {
        guard let claim = claims[profileID],
              claim.sourceFingerprint == sourceFingerprint
        else { return nil }
        return claim
    }
}
