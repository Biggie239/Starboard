import CloudKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import BoardifyCore

struct CanonicalAppleWorkspaceStoreTests {
    private let fingerprint = WorkspaceSnapshotFingerprint(rawValue: "v1:d3f44374267a287edd61f73ba96b9f889400fdb363f0c0e84cd1f3e202e5897d")!
    private let claimID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    @Test("a local workspace copy is claimed before it can be completed")
    func claimsThenCompletesCopy() async throws {
        let profile = makeProfile()
        let gateway = FakeCanonicalGateway(record: .from(profile))
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        let claimed = try await store.reserveLocalWorkspaceCopy(sourceFingerprint: fingerprint, claimID: claimID, forProfileID: profile.id)
        #expect(claimed.transferStatus == .copyingLocalWorkspace)
        #expect(claimed.transferSourceFingerprint == fingerprint)
        #expect(claimed.transferClaimID == claimID)
        let completed = try await store.completeReservedLocalWorkspaceCopy(sourceFingerprint: fingerprint, claimID: claimID, forProfileID: profile.id)
        #expect(completed.transferStatus == .copiedLocalWorkspace)
        #expect(completed.transferSourceFingerprint == fingerprint)
        #expect(completed.transferClaimID == claimID)
    }

    @Test("repeating a claim and completion is idempotent without another update")
    func repeatedClaimAndCompletionAreIdempotent() async throws {
        let profile = makeProfile(status: .copyingLocalWorkspace, fingerprint: fingerprint, claimID: claimID)
        let gateway = FakeCanonicalGateway(record: .from(profile))
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        _ = try await store.reserveLocalWorkspaceCopy(sourceFingerprint: fingerprint, claimID: claimID, forProfileID: profile.id)
        #expect(await gateway.updateCount == 0)
        let completed = try await store.completeReservedLocalWorkspaceCopy(sourceFingerprint: fingerprint, claimID: claimID, forProfileID: profile.id)
        _ = try await store.completeReservedLocalWorkspaceCopy(sourceFingerprint: fingerprint, claimID: claimID, forProfileID: profile.id)
        #expect(completed.transferStatus == .copiedLocalWorkspace)
        #expect(await gateway.updateCount == 1)
    }

    @Test("an uncertain claim converges only on the exact fingerprint")
    func uncertainClaimConvergesOnExactFingerprint() async throws {
        let profile = makeProfile()
        let claimed = makeProfile(id: profile.id, status: .copyingLocalWorkspace, fingerprint: fingerprint, claimID: claimID)
        let gateway = FakeCanonicalGateway(record: .from(profile), updateError: .responseLost, recordAfterUpdateError: .from(claimed))
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        #expect(try await store.reserveLocalWorkspaceCopy(sourceFingerprint: fingerprint, claimID: claimID, forProfileID: profile.id) == claimed)
    }

    @Test("an uncertain completion converges only on the exact fingerprint")
    func uncertainCompletionConvergesOnExactFingerprint() async throws {
        let profile = makeProfile(status: .copyingLocalWorkspace, fingerprint: fingerprint, claimID: claimID)
        let copied = makeProfile(id: profile.id, status: .copiedLocalWorkspace, fingerprint: fingerprint, claimID: claimID)
        let gateway = FakeCanonicalGateway(record: .from(profile), updateError: .serverRecordChanged, recordAfterUpdateError: .from(copied))
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        #expect(try await store.completeReservedLocalWorkspaceCopy(sourceFingerprint: fingerprint, claimID: claimID, forProfileID: profile.id) == copied)
    }

    @Test("claims keep temporary gateway failures actionable")
    func claimPreservesTemporaryGatewayError() async {
        let profile = makeProfile()
        let store = CanonicalAppleWorkspaceStore(gateway: FakeCanonicalGateway(record: .from(profile), updateError: .networkUnavailable))
        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.networkUnavailable)) {
            _ = try await store.reserveLocalWorkspaceCopy(sourceFingerprint: fingerprint, claimID: claimID, forProfileID: profile.id)
        }
    }

    @Test("claims reject a different canonical profile")
    func claimRejectsDifferentProfile() async {
        let profile = makeProfile()
        let store = CanonicalAppleWorkspaceStore(gateway: FakeCanonicalGateway(record: .from(profile)))
        let expectedID = UUID()
        await #expect(throws: CanonicalAppleWorkspaceStoreError.canonicalProfileMismatch(expected: expectedID, actual: profile.id)) {
            _ = try await store.reserveLocalWorkspaceCopy(sourceFingerprint: fingerprint, claimID: claimID, forProfileID: expectedID)
        }
    }

    @Test("a different copy fingerprint cannot take over an existing claim")
    func rejectsForeignClaim() async {
        let profile = makeProfile(status: .copyingLocalWorkspace, fingerprint: fingerprint, claimID: claimID)
        let store = CanonicalAppleWorkspaceStore(gateway: FakeCanonicalGateway(record: .from(profile)))
        let other = WorkspaceSnapshotFingerprint(rawValue: "v1:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")!
        await #expect(throws: CanonicalAppleWorkspaceStoreError.transferSourceFingerprintConflict(existing: fingerprint, requested: other)) {
            _ = try await store.reserveLocalWorkspaceCopy(sourceFingerprint: other, claimID: claimID, forProfileID: profile.id)
        }
    }

    @Test("the same fingerprint cannot be written by a different transfer claim")
    func rejectsASecondWriterForTheSameFingerprint() async {
        let owningClaimID = UUID()
        let competingClaimID = UUID()
        let profile = makeProfile(
            status: .copyingLocalWorkspace,
            fingerprint: fingerprint,
            claimID: owningClaimID
        )
        let store = CanonicalAppleWorkspaceStore(
            gateway: FakeCanonicalGateway(record: .from(profile))
        )

        await #expect(throws: CanonicalAppleWorkspaceStoreError.transferClaimConflict(
            existing: owningClaimID,
            requested: competingClaimID
        )) {
            _ = try await store.reserveLocalWorkspaceCopy(
                sourceFingerprint: fingerprint,
                claimID: competingClaimID,
                forProfileID: profile.id
            )
        }
    }

    @Test("the record codec accepts legacy completed records without a fingerprint")
    func acceptsLegacyCompletedRecord() throws {
        let profile = makeProfile(status: .copiedLocalWorkspace)
        #expect(try CanonicalAppleWorkspaceRecordCodec.decode(.from(profile)) == profile)
    }

    @Test("the record codec requires a fingerprint for a copy in progress")
    func requiresFingerprintForCopyingRecord() {
        let profile = makeProfile(status: .copyingLocalWorkspace)
        #expect(throws: CanonicalAppleWorkspaceRecordCodecError.missingTransferSourceFingerprint) {
            _ = try CanonicalAppleWorkspaceRecordCodec.decode(.from(profile))
        }
    }

    @Test("the record codec keeps a legacy ownerless copy readable for repair")
    func acceptsLegacyOwnerlessCopyingRecord() throws {
        let profile = makeProfile(
            status: .copyingLocalWorkspace,
            fingerprint: fingerprint
        )
        var record = CanonicalAppleWorkspaceRecord.from(profile)
        record.contractVersion = CanonicalAppleWorkspaceRecordCodec.legacyContractVersion

        #expect(try CanonicalAppleWorkspaceRecordCodec.decode(record) == profile)
    }

    @Test("the current record contract requires a claim owner for a copy in progress")
    func currentCopyingRecordRequiresClaimOwner() {
        let profile = makeProfile(
            status: .copyingLocalWorkspace,
            fingerprint: fingerprint
        )

        #expect(throws: CanonicalAppleWorkspaceRecordCodecError.missingTransferClaimID) {
            _ = try CanonicalAppleWorkspaceRecordCodec.decode(.from(profile))
        }
    }

    @Test("the record codec enforces fingerprints for every transfer state")
    func codecEnforcesFingerprintStateInvariants() {
        var undecided = CanonicalAppleWorkspaceRecord.from(makeProfile())
        undecided.transferSourceFingerprint = fingerprint.rawValue
        #expect(throws: CanonicalAppleWorkspaceRecordCodecError.unexpectedTransferSourceFingerprint) {
            _ = try CanonicalAppleWorkspaceRecordCodec.decode(undecided)
        }
        var started = CanonicalAppleWorkspaceRecord.from(makeProfile(status: .startedWithoutCopy))
        started.transferSourceFingerprint = fingerprint.rawValue
        #expect(throws: CanonicalAppleWorkspaceRecordCodecError.unexpectedTransferSourceFingerprint) {
            _ = try CanonicalAppleWorkspaceRecordCodec.decode(started)
        }
        var copied = CanonicalAppleWorkspaceRecord.from(makeProfile(status: .copiedLocalWorkspace))
        copied.transferSourceFingerprint = "invalid"
        #expect(throws: CanonicalAppleWorkspaceRecordCodecError.invalidTransferSourceFingerprint) {
            _ = try CanonicalAppleWorkspaceRecordCodec.decode(copied)
        }
        var copying = CanonicalAppleWorkspaceRecord.from(makeProfile(status: .copyingLocalWorkspace, fingerprint: fingerprint, claimID: claimID))
        copying.transferSourceFingerprint = "invalid"
        #expect(throws: CanonicalAppleWorkspaceRecordCodecError.invalidTransferSourceFingerprint) {
            _ = try CanonicalAppleWorkspaceRecordCodec.decode(copying)
        }
    }
    @Test("an existing canonical workspace is read without a save")
    func readsExistingCanonicalWorkspaceWithoutSaving() async throws {
        let canonical = makeProfile(displayName: "Synchronisierter Workspace")
        let gateway = FakeCanonicalGateway(record: .from(canonical))
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        let result = try await store.fetchExistingWorkspace()

        #expect(result == canonical)
        #expect(await gateway.saveCount == 0)
    }

    @Test("a confirmed creation saves the fixed canonical record once")
    func createsAbsentCanonicalWorkspace() async throws {
        let gateway = FakeCanonicalGateway(record: nil)
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)
        let proposal = AppleWorkspaceProfileCreationProposal(displayName: "Mein Apple-Workspace")

        let result = try await store.createConfirmedWorkspace(proposal)

        #expect(result.displayName == "Mein Apple-Workspace")
        #expect(await gateway.saveCount == 1)
        #expect(
            await gateway.lastSavedRecord?.recordType
                == CanonicalAppleWorkspaceRecordCodec.recordType)
        #expect(
            await gateway.lastSavedRecord?.recordName
                == CanonicalAppleWorkspaceRecordCodec.recordName)
        #expect(await gateway.lastSavePolicy == .ifServerRecordUnchanged)
    }

    @Test(
        "an undecided canonical workspace records the start-without-copy decision",
        arguments: [ProfileTransferStatus.startedWithoutCopy]
    )
    func recordsTerminalDecision(decision: ProfileTransferStatus) async throws {
        let profile = makeProfile(status: .undecided)
        let gateway = FakeCanonicalGateway(record: .from(profile))
        let changed = Date(timeIntervalSinceReferenceDate: 3_000)
        let store = CanonicalAppleWorkspaceStore(gateway: gateway, now: { changed })

        let result = try await store.setTransferDecision(
            decision,
            forProfileID: profile.id
        )

        #expect(result.id == profile.id)
        #expect(result.displayName == profile.displayName)
        #expect(result.imageData == profile.imageData)
        #expect(result.createdAt == profile.createdAt)
        #expect(result.modifiedAt == changed)
        #expect(result.transferStatus == decision)
        #expect(await gateway.updateCount == 1)
    }

    @Test(
        "an uncertain transfer-decision save converges only when the server contains the requested decision",
        arguments: [
            CanonicalAppleWorkspaceGatewayError.serverRecordChanged,
            .responseLost,
        ]
    )
    func uncertainDecisionSaveConvergesOnRequestedCanonical(
        error: CanonicalAppleWorkspaceGatewayError
    ) async throws {
        let profile = makeProfile(status: .undecided)
        let canonical = makeProfile(
            id: profile.id,
            status: .startedWithoutCopy,
            modifiedAt: Date(timeIntervalSinceReferenceDate: 3_000)
        )
        let gateway = FakeCanonicalGateway(
            record: .from(profile),
            updateError: error,
            recordAfterUpdateError: .from(canonical)
        )
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        let result = try await store.setTransferDecision(
            .startedWithoutCopy,
            forProfileID: profile.id
        )

        #expect(result == canonical)
        #expect(await gateway.updateCount == 1)
    }

    @Test("an uncertain transfer-decision save remains unknown while the canonical is undecided")
    func uncertainDecisionSaveFailsClosedWhileUndecided() async {
        let profile = makeProfile(status: .undecided)
        let gateway = FakeCanonicalGateway(
            record: .from(profile),
            updateError: .responseLost,
            recordAfterUpdateError: .from(profile)
        )
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.transferDecisionOutcomeUnknown) {
            _ = try await store.setTransferDecision(
                .startedWithoutCopy,
                forProfileID: profile.id
            )
        }
    }

    @Test(
        "repeating the start-without-copy decision is idempotent without another update",
        arguments: [ProfileTransferStatus.startedWithoutCopy]
    )
    func repeatedTerminalDecisionIsIdempotent(
        decision: ProfileTransferStatus
    ) async throws {
        let profile = makeProfile(status: decision)
        let gateway = FakeCanonicalGateway(record: .from(profile))
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        let result = try await store.setTransferDecision(
            decision,
            forProfileID: profile.id
        )

        #expect(result == profile)
        #expect(await gateway.updateCount == 0)
    }

    @Test("a terminal transfer decision cannot be replaced by the opposite decision")
    func oppositeTerminalDecisionConflictsWithoutUpdate() async {
        let profile = makeProfile(status: .copiedLocalWorkspace)
        let gateway = FakeCanonicalGateway(record: .from(profile))
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.transferDecisionConflict(
            existing: .copiedLocalWorkspace,
            requested: .startedWithoutCopy
        )) {
            _ = try await store.setTransferDecision(
                .startedWithoutCopy,
                forProfileID: profile.id
            )
        }
        #expect(await gateway.updateCount == 0)
    }

    @Test("undecided is not a writable transfer decision")
    func undecidedDecisionIsRejectedWithoutUpdate() async {
        let profile = makeProfile(status: .undecided)
        let gateway = FakeCanonicalGateway(record: .from(profile))
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.invalidTransferDecision) {
            _ = try await store.setTransferDecision(
                .undecided,
                forProfileID: profile.id
            )
        }
        #expect(await gateway.updateCount == 0)
    }

    @Test("a transfer decision requires the expected canonical profile identity")
    func transferDecisionRejectsDifferentCanonicalProfile() async {
        let profile = makeProfile(status: .undecided)
        let expectedID = UUID()
        let gateway = FakeCanonicalGateway(record: .from(profile))
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.canonicalProfileMismatch(
            expected: expectedID,
            actual: profile.id
        )) {
            _ = try await store.setTransferDecision(
                .startedWithoutCopy,
                forProfileID: expectedID
            )
        }
        #expect(await gateway.updateCount == 0)
    }

    @Test("a transfer decision requires an existing canonical workspace")
    func transferDecisionRejectsMissingCanonicalWorkspace() async {
        let gateway = FakeCanonicalGateway(record: nil)
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.canonicalWorkspaceMissing) {
            _ = try await store.setTransferDecision(
                .startedWithoutCopy,
                forProfileID: UUID()
            )
        }
        #expect(await gateway.updateCount == 0)
    }

    @Test("a concurrent opposite server decision is reported without being overwritten")
    func concurrentOppositeDecisionIsReported() async {
        let profile = makeProfile(status: .undecided)
        let canonical = makeProfile(
            id: profile.id,
            status: .copiedLocalWorkspace,
            modifiedAt: Date(timeIntervalSinceReferenceDate: 3_000)
        )
        let gateway = FakeCanonicalGateway(
            record: .from(profile),
            updateError: .serverRecordChanged,
            recordAfterUpdateError: .from(canonical)
        )
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.transferDecisionConflict(
            existing: .copiedLocalWorkspace,
            requested: .startedWithoutCopy
        )) {
            _ = try await store.setTransferDecision(
                .startedWithoutCopy,
                forProfileID: profile.id
            )
        }
    }

    @Test(
        "temporary transfer-decision update failures preserve their actionable category",
        arguments: [
            CanonicalAppleWorkspaceGatewayError.networkUnavailable,
            .accountUnavailable,
            .rateLimited,
            .serviceUnavailable,
        ]
    )
    func temporaryDecisionUpdateFailuresPreserveCategory(
        error: CanonicalAppleWorkspaceGatewayError
    ) async {
        let profile = makeProfile(status: .undecided)
        let gateway = FakeCanonicalGateway(
            record: .from(profile),
            updateError: error
        )
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(error)) {
            _ = try await store.setTransferDecision(
                .startedWithoutCopy,
                forProfileID: profile.id
            )
        }
    }

    @Test("the CloudKit transfer update reuses the server record and changes only status metadata")
    func cloudKitTransferUpdatePreservesServerRecord() throws {
        let profile = makeProfile(status: .undecided)
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            .from(profile),
            imageFileURL: nil
        )
        record["contractVersion"] = CanonicalAppleWorkspaceRecordCodec.legacyContractVersion as NSNumber
        record["futureField"] = "preserve-me" as NSString
        let changed = Date(timeIntervalSinceReferenceDate: 3_000)

        let updated = try CloudKitCanonicalAppleWorkspaceGateway.prepareTransferStatusUpdate(
            record,
            expectedProfileID: profile.id,
            expectedStatus: .undecided,
            expectedFingerprint: nil,
            expectedClaimID: nil,
            to: .copyingLocalWorkspace,
            transferSourceFingerprint: fingerprint,
            transferClaimID: claimID,
            modifiedAt: changed
        )
        let decoded = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(updated)

        #expect(updated === record)
        #expect(updated.recordID == record.recordID)
        #expect(updated["futureField"] as? String == "preserve-me")
        #expect(decoded.profileID == profile.id.uuidString)
        #expect(decoded.displayName == profile.displayName)
        #expect(decoded.createdAt == profile.createdAt)
        #expect(decoded.modifiedAt == changed)
        #expect(decoded.contractVersion == AppleWorkspaceProfile.contractVersion)
        #expect(decoded.transferStatus == ProfileTransferStatus.copyingLocalWorkspace.rawValue)
        #expect(decoded.transferClaimID == claimID.uuidString)
    }

    @Test("the CloudKit gateway rejects a direct completion without a claim")
    func cloudKitGatewayRejectsDirectCompletion() throws {
        let profile = makeProfile(status: .undecided)
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(.from(profile), imageFileURL: nil)

        #expect(throws: CanonicalAppleWorkspaceGatewayError.other) {
            _ = try CloudKitCanonicalAppleWorkspaceGateway.prepareTransferStatusUpdate(
                record,
                expectedProfileID: profile.id,
                expectedStatus: .undecided,
                expectedFingerprint: nil,
                expectedClaimID: nil,
                to: .copiedLocalWorkspace,
                transferSourceFingerprint: fingerprint,
                transferClaimID: claimID,
                modifiedAt: Date(timeIntervalSinceReferenceDate: 3_000)
            )
        }
        #expect(try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record).transferStatus == ProfileTransferStatus.undecided.rawValue)
    }

    @Test("the CloudKit gateway rejects an invalid copying fingerprint without mutating the record")
    func cloudKitGatewayRejectsInvalidCopyingFingerprint() throws {
        let profile = makeProfile(status: .undecided)
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(.from(profile), imageFileURL: nil)

        #expect(throws: CanonicalAppleWorkspaceGatewayError.other) {
            _ = try CloudKitCanonicalAppleWorkspaceGateway.prepareTransferStatusUpdate(
                record,
                expectedProfileID: profile.id,
                expectedStatus: .undecided,
                expectedFingerprint: nil,
                expectedClaimID: nil,
                to: .copyingLocalWorkspace,
                transferSourceFingerprint: nil,
                transferClaimID: claimID,
                modifiedAt: Date(timeIntervalSinceReferenceDate: 3_000)
            )
        }
        #expect(try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record).transferStatus == ProfileTransferStatus.undecided.rawValue)
    }

    @Test("the CloudKit transfer update compares profile UUIDs by value")
    func cloudKitTransferUpdateAcceptsEquivalentLowercaseProfileID() throws {
        let profile = makeProfile(status: .undecided)
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            .from(profile),
            imageFileURL: nil
        )
        record["profileID"] = profile.id.uuidString.lowercased() as NSString

        let updated = try CloudKitCanonicalAppleWorkspaceGateway.prepareTransferStatusUpdate(
            record,
            expectedProfileID: profile.id,
            expectedStatus: .undecided,
            expectedFingerprint: nil,
            expectedClaimID: nil,
            to: .startedWithoutCopy,
            transferSourceFingerprint: nil,
            transferClaimID: nil,
            modifiedAt: Date(timeIntervalSinceReferenceDate: 3_000)
        )
        let decoded = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(updated)

        #expect(decoded.transferStatus == ProfileTransferStatus.startedWithoutCopy.rawValue)
    }

    @Test("the CloudKit transfer update never moves the canonical modification date backwards")
    func cloudKitTransferUpdateKeepsMonotonicModificationDate() throws {
        let profile = makeProfile(status: .undecided)
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            .from(profile),
            imageFileURL: nil
        )

        let updated = try CloudKitCanonicalAppleWorkspaceGateway.prepareTransferStatusUpdate(
            record,
            expectedProfileID: profile.id,
            expectedStatus: .undecided,
            expectedFingerprint: nil,
            expectedClaimID: nil,
            to: .startedWithoutCopy,
            transferSourceFingerprint: nil,
            transferClaimID: nil,
            modifiedAt: Date(timeIntervalSinceReferenceDate: 1_500)
        )
        let decoded = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(updated)

        #expect(decoded.modifiedAt == profile.modifiedAt)
    }

    @Test("the CloudKit gateway refuses to write undecided as a terminal decision")
    func cloudKitTransferUpdateRejectsUndecidedTarget() throws {
        let profile = makeProfile(status: .undecided)
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            .from(profile),
            imageFileURL: nil
        )

        #expect(throws: CanonicalAppleWorkspaceGatewayError.other) {
            _ = try CloudKitCanonicalAppleWorkspaceGateway.prepareTransferStatusUpdate(
                record,
                expectedProfileID: profile.id,
                expectedStatus: .undecided,
                expectedFingerprint: nil,
                expectedClaimID: nil,
                to: .undecided,
                transferSourceFingerprint: nil,
                transferClaimID: nil,
                modifiedAt: Date(timeIntervalSinceReferenceDate: 3_000)
            )
        }

        let unchanged = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)
        #expect(unchanged.transferStatus == ProfileTransferStatus.undecided.rawValue)
        #expect(unchanged.modifiedAt == profile.modifiedAt)
    }

    @Test("profile metadata rename succeeds without touching transfer fields or contract version")
    func profileMetadataRenameSucceeds() async throws {
        let jpeg = try makeSolidJPEGForCanonicalTests(dimension: 32)
        let profile = makeProfile(
            status: .copiedLocalWorkspace,
            fingerprint: fingerprint,
            claimID: claimID,
            imageData: jpeg
        )
        var seed = CanonicalAppleWorkspaceRecord.from(profile)
        seed.contractVersion = CanonicalAppleWorkspaceRecordCodec.legacyContractVersion
        let gateway = FakeCanonicalGateway(record: seed)
        let changed = Date(timeIntervalSinceReferenceDate: 4_000)
        let store = CanonicalAppleWorkspaceStore(gateway: gateway, now: { changed })

        let updated = try await store.updateWorkspaceProfile(
            displayName: "  Neuer Name  ",
            imageData: jpeg,
            forProfileID: profile.id
        )

        #expect(updated.displayName == "Neuer Name")
        #expect(updated.id == profile.id)
        #expect(updated.imageData != nil)
        #expect(updated.transferStatus == .copiedLocalWorkspace)
        #expect(updated.transferSourceFingerprint == fingerprint)
        #expect(updated.transferClaimID == claimID)
        #expect(updated.createdAt == profile.createdAt)
        #expect(updated.modifiedAt == changed)
        #expect(await gateway.recordContractVersion() == CanonicalAppleWorkspaceRecordCodec.legacyContractVersion)
    }

    @Test("profile metadata can clear and set the image")
    func profileMetadataImageSetAndClear() async throws {
        let profile = makeProfile(imageData: Data([0x01]))
        let gateway = FakeCanonicalGateway(record: .from(profile))
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)
        let jpeg = try makeSolidJPEGForCanonicalTests(dimension: 48)

        let cleared = try await store.updateWorkspaceProfile(
            displayName: profile.displayName,
            imageData: nil,
            forProfileID: profile.id
        )
        #expect(cleared.imageData == nil)

        let withImage = try await store.updateWorkspaceProfile(
            displayName: profile.displayName,
            imageData: jpeg,
            forProfileID: profile.id
        )
        #expect(withImage.imageData != nil)
        #expect(withImage.imageData!.count <= ProfileImageProcessor.maxEncodedByteCount)
        #expect(withImage.transferStatus == profile.transferStatus)
    }

    @Test("profile metadata rejects an empty display name")
    func profileMetadataRejectsEmptyName() async throws {
        let profile = makeProfile()
        let gateway = FakeCanonicalGateway(record: .from(profile))
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.integrity(.missingDisplayName)) {
            _ = try await store.updateWorkspaceProfile(
                displayName: "  ",
                imageData: nil,
                forProfileID: profile.id
            )
        }
    }

    @Test("profile metadata profile-id mismatch surfaces as serverRecordChanged")
    func profileMetadataProfileIDMismatch() async throws {
        let profile = makeProfile()
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            .from(profile),
            imageFileURL: nil
        )

        #expect(throws: CanonicalAppleWorkspaceGatewayError.serverRecordChanged) {
            _ = try CloudKitCanonicalAppleWorkspaceGateway.prepareProfileMetadataUpdate(
                record,
                expectedProfileID: UUID(),
                expectedTransferStatus: profile.transferStatus,
                expectedFingerprint: profile.transferSourceFingerprint,
                expectedClaimID: profile.transferClaimID,
                displayName: "Andere ID",
                imageFileURL: nil,
                modifiedAt: Date(timeIntervalSinceReferenceDate: 4_000)
            )
        }

        let gateway = FakeCanonicalGateway(record: .from(profile))
        await #expect(throws: CanonicalAppleWorkspaceGatewayError.serverRecordChanged) {
            _ = try await gateway.updateCanonicalProfileMetadata(
                expectedProfileID: UUID(),
                expectedTransferStatus: profile.transferStatus,
                expectedFingerprint: profile.transferSourceFingerprint,
                expectedClaimID: profile.transferClaimID,
                displayName: "Andere ID",
                imageData: nil,
                modifiedAt: .now
            )
        }
    }

    @Test("the CloudKit profile metadata update changes only name, image, and modifiedAt")
    func cloudKitProfileMetadataUpdatePreservesOtherFields() throws {
        let profile = makeProfile(
            status: .copiedLocalWorkspace,
            fingerprint: fingerprint,
            claimID: claimID
        )
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            .from(profile),
            imageFileURL: nil
        )
        record["contractVersion"] = CanonicalAppleWorkspaceRecordCodec.legacyContractVersion as NSNumber
        record["futureField"] = "keep" as NSString
        let imageURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0x11, 0x22]).write(to: imageURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: imageURL) }
        let changed = Date(timeIntervalSinceReferenceDate: 5_000)

        let updated = try CloudKitCanonicalAppleWorkspaceGateway.prepareProfileMetadataUpdate(
            record,
            expectedProfileID: profile.id,
            expectedTransferStatus: profile.transferStatus,
            expectedFingerprint: profile.transferSourceFingerprint,
            expectedClaimID: profile.transferClaimID,
            displayName: "Aktualisiert",
            imageFileURL: imageURL,
            modifiedAt: changed
        )
        let decoded = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(updated)

        #expect(updated === record)
        #expect(updated["futureField"] as? String == "keep")
        #expect(decoded.displayName == "Aktualisiert")
        #expect(decoded.imageData == Data([0x11, 0x22]))
        #expect(decoded.modifiedAt == changed)
        #expect(decoded.contractVersion == CanonicalAppleWorkspaceRecordCodec.legacyContractVersion)
        #expect(decoded.transferStatus == ProfileTransferStatus.copiedLocalWorkspace.rawValue)
        #expect(decoded.transferSourceFingerprint == fingerprint.rawValue)
        #expect(decoded.transferClaimID == claimID.uuidString)
        #expect(decoded.profileID == profile.id.uuidString)
        #expect(decoded.createdAt == profile.createdAt)
    }

    @Test("the CloudKit profile metadata update rejects an in-progress copy")
    func cloudKitProfileMetadataUpdateRejectsCopying() throws {
        let profile = makeProfile(
            status: .copyingLocalWorkspace,
            fingerprint: fingerprint,
            claimID: claimID
        )
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            .from(profile),
            imageFileURL: nil
        )

        #expect(throws: CanonicalAppleWorkspaceGatewayError.serverRecordChanged) {
            _ = try CloudKitCanonicalAppleWorkspaceGateway.prepareProfileMetadataUpdate(
                record,
                expectedProfileID: profile.id,
                expectedTransferStatus: .copyingLocalWorkspace,
                expectedFingerprint: fingerprint,
                expectedClaimID: claimID,
                displayName: "Während Kopie",
                imageFileURL: nil,
                modifiedAt: Date(timeIntervalSinceReferenceDate: 5_000)
            )
        }
        let unchanged = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)
        #expect(unchanged.displayName == profile.displayName)
        #expect(unchanged.transferStatus == ProfileTransferStatus.copyingLocalWorkspace.rawValue)
    }

    @Test("profile metadata update is rejected when copy starts between read and save")
    func profileMetadataRaceRejectsCopyStartedAfterRead() async throws {
        let undecided = makeProfile(status: .undecided)
        let copying = makeProfile(
            id: undecided.id,
            displayName: undecided.displayName,
            status: .copyingLocalWorkspace,
            fingerprint: fingerprint,
            claimID: claimID,
            modifiedAt: undecided.modifiedAt
        )
        let gateway = FakeCanonicalGateway(
            record: .from(undecided),
            recordAtMetadataUpdate: .from(copying)
        )
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.serverRecordChanged)) {
            _ = try await store.updateWorkspaceProfile(
                displayName: "Sollte nicht speichern",
                imageData: nil,
                forProfileID: undecided.id
            )
        }

        let persisted = await gateway.currentRecord()
        #expect(persisted?.displayName == undecided.displayName)
        #expect(persisted?.transferStatus == ProfileTransferStatus.copyingLocalWorkspace.rawValue)
        #expect(await gateway.metadataUpdateCount == 1)
    }

    @Test("profile metadata conditional-save conflict surfaces without mutating the local expectation")
    func profileMetadataConditionalSaveConflict() async throws {
        let profile = makeProfile(displayName: "Original", status: .startedWithoutCopy)
        let conflicting = makeProfile(
            id: profile.id,
            displayName: "Anderes Gerät",
            status: .startedWithoutCopy,
            modifiedAt: Date(timeIntervalSinceReferenceDate: 9_000)
        )
        let gateway = FakeCanonicalGateway(
            record: .from(profile),
            updateError: .serverRecordChanged,
            recordAfterUpdateError: .from(conflicting)
        )
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.profileMetadataUpdateOutcomeUnknown) {
            _ = try await store.updateWorkspaceProfile(
                displayName: "Lokaler Entwurf",
                imageData: nil,
                forProfileID: profile.id
            )
        }

        let persisted = await gateway.currentRecord()
        #expect(persisted?.displayName == "Anderes Gerät")
        #expect(await gateway.metadataUpdateCount == 1)
    }

    @Test("profile metadata responseLost converges when the requested edit persisted")
    func profileMetadataResponseLostConvergesOnPersistedEdit() async throws {
        let profile = makeProfile(displayName: "Original", status: .startedWithoutCopy)
        let persisted = makeProfile(
            id: profile.id,
            displayName: "Gespeichert",
            status: .startedWithoutCopy,
            modifiedAt: Date(timeIntervalSinceReferenceDate: 9_500)
        )
        let gateway = FakeCanonicalGateway(
            record: .from(profile),
            updateError: .responseLost,
            recordAfterUpdateError: .from(persisted)
        )
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        let updated = try await store.updateWorkspaceProfile(
            displayName: "Gespeichert",
            imageData: nil,
            forProfileID: profile.id
        )

        #expect(updated.displayName == "Gespeichert")
        #expect(updated.id == profile.id)
        #expect(updated.transferStatus == .startedWithoutCopy)
        #expect(await gateway.currentRecord()?.displayName == "Gespeichert")
    }

    @Test("profile metadata responseLost stays unresolved when the server differs")
    func profileMetadataResponseLostUncertainWhenServerDiffers() async throws {
        let profile = makeProfile(displayName: "Original", status: .startedWithoutCopy)
        let other = makeProfile(
            id: profile.id,
            displayName: "Anderes Gerät",
            status: .startedWithoutCopy,
            modifiedAt: Date(timeIntervalSinceReferenceDate: 9_500)
        )
        let gateway = FakeCanonicalGateway(
            record: .from(profile),
            updateError: .responseLost,
            recordAfterUpdateError: .from(other)
        )
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.profileMetadataUpdateOutcomeUnknown) {
            _ = try await store.updateWorkspaceProfile(
                displayName: "Lokaler Entwurf",
                imageData: nil,
                forProfileID: profile.id
            )
        }
        #expect(await gateway.currentRecord()?.displayName == "Anderes Gerät")
    }

    @Test("the CloudKit profile metadata update clears the image asset")
    func cloudKitProfileMetadataUpdateClearsImage() throws {
        let imageData = Data([0x01, 0x02])
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try imageData.write(to: fileURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let profile = makeProfile(imageData: imageData)
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            .from(profile),
            imageFileURL: fileURL
        )

        let updated = try CloudKitCanonicalAppleWorkspaceGateway.prepareProfileMetadataUpdate(
            record,
            expectedProfileID: profile.id,
            expectedTransferStatus: profile.transferStatus,
            expectedFingerprint: profile.transferSourceFingerprint,
            expectedClaimID: profile.transferClaimID,
            displayName: profile.displayName,
            imageFileURL: nil,
            modifiedAt: Date(timeIntervalSinceReferenceDate: 4_000)
        )
        let decoded = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(updated)
        #expect(decoded.imageData == nil)
    }

    @Test("concurrent confirmed creations converge on one server canonical")
    func concurrentCreationsConvergeOnOneCanonical() async throws {
        let gateway = FakeCanonicalGateway(record: nil, yieldsBeforeSave: true)
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        async let first = store.createConfirmedWorkspace(.init(displayName: "Mac"))
        async let second = store.createConfirmedWorkspace(.init(displayName: "iPhone"))
        let profiles = try await [first, second]

        #expect(profiles[0] == profiles[1])
        #expect(await gateway.saveCount == 1)
    }

    @Test("separate stores converge through the fixed server record")
    func separateStoresConvergeThroughFixedServerRecord() async throws {
        let gateway = FakeCanonicalGateway(record: nil, yieldsBeforeSave: true)
        let macStore = CanonicalAppleWorkspaceStore(gateway: gateway)
        let phoneStore = CanonicalAppleWorkspaceStore(gateway: gateway)

        async let mac = macStore.createConfirmedWorkspace(.init(displayName: "Mac"))
        async let phone = phoneStore.createConfirmedWorkspace(.init(displayName: "iPhone"))
        let profiles = try await [mac, phone]

        #expect(profiles[0] == profiles[1])
        #expect(await gateway.saveCount == 2)
    }

    @Test("a save conflict reads and returns the server canonical")
    func saveConflictReadsServerCanonical() async throws {
        let canonical = makeProfile(displayName: "Vom anderen Gerät")
        let gateway = FakeCanonicalGateway(
            record: nil,
            saveError: .serverRecordChanged,
            recordAfterSaveError: .from(canonical)
        )
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        let result = try await store.createConfirmedWorkspace(
            .init(displayName: "Lokaler Vorschlag"))

        #expect(result == canonical)
        #expect(await gateway.saveCount == 1)
    }

    @Test("a lost save response reads and returns the server canonical")
    func lostSaveResponseReadsServerCanonical() async throws {
        let canonical = makeProfile(displayName: "Vom Server bestätigt")
        let gateway = FakeCanonicalGateway(
            record: nil,
            saveError: .responseLost,
            recordAfterSaveError: .from(canonical)
        )
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        let result = try await store.createConfirmedWorkspace(
            .init(displayName: "Lokaler Vorschlag"))

        #expect(result == canonical)
    }

    @Test("an unknown save outcome without a canonical record does not publish a local profile")
    func unknownSaveOutcomeWithoutCanonicalFailsClosed() async throws {
        let gateway = FakeCanonicalGateway(record: nil, saveError: .responseLost)
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.creationOutcomeUnknown) {
            _ = try await store.createConfirmedWorkspace(.init(displayName: "Lokaler Vorschlag"))
        }
    }

    @Test("a fetch gateway error is not treated as an absent canonical record")
    func fetchErrorIsNotAbsence() async {
        let gateway = FakeCanonicalGateway(record: nil, fetchError: .networkUnavailable)
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.networkUnavailable)) {
            _ = try await store.fetchExistingWorkspace()
        }
        #expect(await gateway.saveCount == 0)
    }

    @Test(
        "temporary save failures never publish an Apple workspace",
        arguments: [
            CanonicalAppleWorkspaceGatewayError.networkUnavailable,
            .accountUnavailable,
            .rateLimited,
            .serviceUnavailable,
        ]
    )
    func temporarySaveFailuresFailClosed(
        error: CanonicalAppleWorkspaceGatewayError
    ) async {
        let gateway = FakeCanonicalGateway(record: nil, saveError: error)
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(error)) {
            _ = try await store.createConfirmedWorkspace(
                .init(displayName: "Apple-Workspace")
            )
        }
    }

    @Test("a CloudKit record decode error reaches callers as structured integrity error")
    func cloudKitRecordDecodeErrorIsStructuredIntegrityError() async {
        let store = CanonicalAppleWorkspaceStore(gateway: IntegrityFailingGateway())

        await #expect(
            throws: CanonicalAppleWorkspaceStoreError.integrity(
                .missingCloudKitField("profileID")
            )
        ) {
            _ = try await store.fetchExistingWorkspace()
        }
    }

    @Test("the CloudKit codec identifies a missing required field")
    func cloudKitCodecIdentifiesMissingRequiredField() {
        let record = CKRecord(
            recordType: CanonicalAppleWorkspaceRecordCodec.recordType,
            recordID: CKRecord.ID(
                recordName: CanonicalAppleWorkspaceRecordCodec.recordName
            )
        )

        #expect(
            throws: CanonicalAppleWorkspaceRecordCodecError.missingCloudKitField(
                "contractVersion"
            )
        ) {
            _ = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)
        }
    }

    @Test("the CloudKit codec rejects a fractional contract version")
    func cloudKitCodecRejectsFractionalContractVersion() {
        let profile = makeProfile()
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            .from(profile),
            imageFileURL: nil
        )
        record["contractVersion"] = NSNumber(value: 1.5)

        #expect(
            throws: CanonicalAppleWorkspaceRecordCodecError.invalidCloudKitField(
                "contractVersion"
            )
        ) {
            _ = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)
        }
    }

    @Test("an empty display name is rejected before the canonical save")
    func emptyDisplayNameIsRejectedBeforeSaving() async {
        let gateway = FakeCanonicalGateway(record: nil)
        let store = CanonicalAppleWorkspaceStore(gateway: gateway)

        await #expect(
            throws: CanonicalAppleWorkspaceStoreError.integrity(
                .missingDisplayName
            )
        ) {
            _ = try await store.createConfirmedWorkspace(
                .init(displayName: "   ")
            )
        }
        #expect(await gateway.saveCount == 0)
    }

    @Test("the codec rejects a record with incorrect fixed metadata")
    func codecRejectsIncorrectFixedMetadata() throws {
        var record = CanonicalAppleWorkspaceRecord.from(makeProfile())
        record.recordName = "unexpected"

        #expect(throws: CanonicalAppleWorkspaceRecordCodecError.invalidRecordName) {
            _ = try CanonicalAppleWorkspaceRecordCodec.decode(record)
        }
    }

    @Test("the codec rejects an invalid transfer status")
    func codecRejectsInvalidTransferStatus() throws {
        var record = CanonicalAppleWorkspaceRecord.from(makeProfile())
        record.transferStatus = "invalid"

        #expect(throws: CanonicalAppleWorkspaceRecordCodecError.invalidTransferStatus) {
            _ = try CanonicalAppleWorkspaceRecordCodec.decode(record)
        }
    }

    @Test("the CloudKit record codec preserves the fixed metadata and image asset")
    func cloudKitRecordCodecRoundTripsImageAsset() throws {
        let imageData = Data([0x01, 0x02, 0x03])
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try imageData.write(to: fileURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let profile = AppleWorkspaceProfile(displayName: "Mit Bild", imageData: imageData)

        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            .from(profile),
            imageFileURL: fileURL
        )
        let decoded = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)

        #expect(record.recordType == CanonicalAppleWorkspaceRecordCodec.recordType)
        #expect(record.recordID.recordName == CanonicalAppleWorkspaceRecordCodec.recordName)
        #expect(decoded.imageData == imageData)
    }

    @Test("the CloudKit record codec round-trips a transfer fingerprint")
    func cloudKitRecordCodecRoundTripsTransferFingerprint() throws {
        let profile = makeProfile(status: .copyingLocalWorkspace, fingerprint: fingerprint)
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(.from(profile), imageFileURL: nil)
        let decoded = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)
        #expect(decoded.transferSourceFingerprint == fingerprint.rawValue)
    }

    @Test("the CloudKit record codec rejects an asset without a readable file")
    func cloudKitRecordCodecRejectsUnreadableImageAsset() throws {
        let profile = AppleWorkspaceProfile(displayName: "Mit Bild")
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            .from(profile),
            imageFileURL: FileManager.default.temporaryDirectory.appendingPathComponent(
                UUID().uuidString)
        )

        #expect(
            throws: CanonicalAppleWorkspaceRecordCodecError.unreadableImageAsset
        ) {
            _ = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)
        }
    }

    @Test("the production gateway is bound to Boardify's private CloudKit database")
    func productionGatewayUsesBoardifyPrivateDatabase() {
        #expect(
            CloudKitCanonicalAppleWorkspaceGateway.defaultContainerIdentifier
                == BuildInfo.cloudKitContainerIdentifier)
        #expect(CloudKitCanonicalAppleWorkspaceGateway.databaseScope == "private")
    }

    @Test("transient CloudKit codes preserve actionable error categories")
    func transientCloudKitCodesPreserveCategories() {
        #expect(
            CloudKitCanonicalAppleWorkspaceGateway.classify(
                .networkFailure
            ) == .networkUnavailable
        )
        #expect(
            CloudKitCanonicalAppleWorkspaceGateway.classify(
                .accountTemporarilyUnavailable
            ) == .accountUnavailable
        )
    }
}

private func makeProfile(
    id: UUID = UUID(),
    displayName: String = "Apple-Workspace",
    status: ProfileTransferStatus = .undecided,
    fingerprint: WorkspaceSnapshotFingerprint? = nil,
    claimID: UUID? = nil,
    imageData: Data? = nil,
    modifiedAt: Date = Date(timeIntervalSinceReferenceDate: 2_000)
) -> AppleWorkspaceProfile {
    AppleWorkspaceProfile(
        id: id,
        displayName: displayName,
        imageData: imageData,
        transferStatus: status,
        transferSourceFingerprint: fingerprint,
        transferClaimID: claimID,
        createdAt: Date(timeIntervalSinceReferenceDate: 1_000),
        modifiedAt: modifiedAt
    )
}

private func makeSolidJPEGForCanonicalTests(dimension: Int) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: dimension,
        height: dimension,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    context.setFillColor(red: 0.1, green: 0.5, blue: 0.3, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: dimension, height: dimension))
    guard let image = context.makeImage() else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data,
        UTType.jpeg.identifier as CFString,
        1,
        nil
    ) else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw ProfileImageProcessor.Error.unableToEncode
    }
    return data as Data
}

private actor FakeCanonicalGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord?
    private let fetchError: CanonicalAppleWorkspaceGatewayError?
    private let saveError: CanonicalAppleWorkspaceGatewayError?
    private let recordAfterSaveError: CanonicalAppleWorkspaceRecord?
    private let updateError: CanonicalAppleWorkspaceGatewayError?
    private let recordAfterUpdateError: CanonicalAppleWorkspaceRecord?
    private let recordAtMetadataUpdate: CanonicalAppleWorkspaceRecord?
    private let yieldsBeforeSave: Bool
    private(set) var saveCount = 0
    private(set) var updateCount = 0
    private(set) var metadataUpdateCount = 0
    private(set) var lastSavedRecord: CanonicalAppleWorkspaceRecord?
    private(set) var lastSavePolicy: CanonicalAppleWorkspaceSavePolicy?

    init(
        record: CanonicalAppleWorkspaceRecord?,
        fetchError: CanonicalAppleWorkspaceGatewayError? = nil,
        saveError: CanonicalAppleWorkspaceGatewayError? = nil,
        recordAfterSaveError: CanonicalAppleWorkspaceRecord? = nil,
        updateError: CanonicalAppleWorkspaceGatewayError? = nil,
        recordAfterUpdateError: CanonicalAppleWorkspaceRecord? = nil,
        recordAtMetadataUpdate: CanonicalAppleWorkspaceRecord? = nil,
        yieldsBeforeSave: Bool = false
    ) {
        self.record = record
        self.fetchError = fetchError
        self.saveError = saveError
        self.recordAfterSaveError = recordAfterSaveError
        self.updateError = updateError
        self.recordAfterUpdateError = recordAfterUpdateError
        self.recordAtMetadataUpdate = recordAtMetadataUpdate
        self.yieldsBeforeSave = yieldsBeforeSave
    }

    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord? {
        if let fetchError { throw fetchError }
        return record
    }

    func recordContractVersion() -> Int? {
        record?.contractVersion
    }

    func currentRecord() -> CanonicalAppleWorkspaceRecord? {
        record
    }

    func saveCanonicalRecord(
        _ record: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) async throws -> CanonicalAppleWorkspaceRecord {
        if yieldsBeforeSave { await Task.yield() }
        saveCount += 1
        lastSavedRecord = record
        lastSavePolicy = savePolicy
        if let saveError {
            self.record = recordAfterSaveError
            throw saveError
        }
        if self.record != nil {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        self.record = record
        return record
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
    ) throws -> CanonicalAppleWorkspaceRecord {
        updateCount += 1
        if let updateError {
            record = recordAfterUpdateError
            throw updateError
        }
        guard var record,
            record.profileID == expectedProfileID.uuidString,
            record.transferStatus == expectedStatus.rawValue,
            record.transferSourceFingerprint == expectedFingerprint?.rawValue,
            record.transferClaimID == expectedClaimID?.uuidString
        else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        record.contractVersion = AppleWorkspaceProfile.contractVersion
        record.transferStatus = newStatus.rawValue
        record.transferSourceFingerprint = transferSourceFingerprint?.rawValue
        record.transferClaimID = transferClaimID?.uuidString
        record.modifiedAt = modifiedAt
        self.record = record
        return record
    }

    func updateCanonicalProfileMetadata(
        expectedProfileID: UUID,
        expectedTransferStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        displayName: String,
        imageData: Data?,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord {
        metadataUpdateCount += 1
        if let recordAtMetadataUpdate {
            record = recordAtMetadataUpdate
        }
        if let updateError {
            record = recordAfterUpdateError ?? record
            throw updateError
        }
        guard var record,
              record.profileID == expectedProfileID.uuidString,
              record.transferStatus == expectedTransferStatus.rawValue,
              record.transferSourceFingerprint == expectedFingerprint?.rawValue,
              record.transferClaimID == expectedClaimID?.uuidString,
              expectedTransferStatus != .copyingLocalWorkspace
        else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        record.displayName = displayName
        record.imageData = imageData
        record.modifiedAt = max(modifiedAt, record.modifiedAt)
        self.record = record
        return record
    }
}

private actor IntegrityFailingGateway: CanonicalAppleWorkspaceGateway {
    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord? {
        throw CanonicalAppleWorkspaceRecordCodecError.missingCloudKitField("profileID")
    }

    func saveCanonicalRecord(
        _ record: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) async throws -> CanonicalAppleWorkspaceRecord {
        record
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
        throw CanonicalAppleWorkspaceRecordCodecError.missingCloudKitField("profileID")
    }
}
