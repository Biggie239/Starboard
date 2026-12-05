import CloudKit
import Foundation
import Testing

@testable import BoardifyCore

struct AppleWorkspaceDeletionMarkTests {
    private let fingerprint = WorkspaceSnapshotFingerprint(rawValue: "v1:d3f44374267a287edd61f73ba96b9f889400fdb363f0c0e84cd1f3e202e5897d")!
    private let createdAt = Date(timeIntervalSinceReferenceDate: 1_000)
    private let deletedAt = Date(timeIntervalSinceReferenceDate: 2_000)

    @Test("the canonical record reads as missing, active or deleted")
    func readsTheThreeStates() async throws {
        let profile = makeProfile()
        #expect(try await makeStore(DeletionGateway(record: nil)).fetchWorkspaceState() == .missing)
        #expect(try await makeStore(DeletionGateway(record: .from(profile))).fetchWorkspaceState() == .active(profile))
        let deleted = try await makeStore(DeletionGateway(record: deletedRecord(of: profile))).fetchWorkspaceState()
        #expect(deleted == .deleted(AppleWorkspaceDeletionMark(workspaceID: profile.id, deletedAt: deletedAt)))
    }

    @Test("a deleted workspace is no existing workspace")
    func deletedWorkspaceIsNotExisting() async throws {
        let store = makeStore(DeletionGateway(record: deletedRecord(of: makeProfile())))

        #expect(try await store.fetchExistingWorkspace() == nil)
    }

    @Test("marking keeps the workspace id and removes name, image and transfer details")
    func markingClearsPersonalFields() async throws {
        let profile = makeProfile(status: .copiedLocalWorkspace, fingerprint: fingerprint, imageData: Data([1, 2, 3]))
        let gateway = DeletionGateway(record: .from(profile))

        let mark = try await makeStore(gateway).markWorkspaceDeleted(forProfileID: profile.id)

        #expect(mark == AppleWorkspaceDeletionMark(workspaceID: profile.id, deletedAt: deletedAt))
        let record = try #require(await gateway.currentRecord())
        #expect(record.profileID == profile.id.uuidString)
        #expect(record.transferStatus == CanonicalAppleWorkspaceRecordCodec.deletedStatus)
        #expect(record.displayName.isEmpty)
        #expect(record.imageData == nil)
        #expect(record.transferSourceFingerprint == nil)
        #expect(record.transferClaimID == nil)
        #expect(record.createdAt == createdAt)
    }

    @Test("marking again changes nothing and writes nothing")
    func markingIsIdempotent() async throws {
        let profile = makeProfile()
        let gateway = DeletionGateway(record: deletedRecord(of: profile))

        let mark = try await makeStore(gateway).markWorkspaceDeleted(forProfileID: profile.id)

        #expect(mark.workspaceID == profile.id)
        #expect(mark.deletedAt == deletedAt)
        #expect(await gateway.markCount == 0)
    }

    @Test("another workspace is never marked")
    func refusesAnotherWorkspace() async throws {
        let profile = makeProfile()
        let other = UUID()
        let gateway = DeletionGateway(record: .from(profile))

        await #expect(throws: CanonicalAppleWorkspaceStoreError.canonicalProfileMismatch(expected: other, actual: profile.id)) {
            try await makeStore(gateway).markWorkspaceDeleted(forProfileID: other)
        }
        #expect(await gateway.markCount == 0)
        #expect(await gateway.currentRecord() == .from(profile))
    }

    @Test("a mark for another workspace is not taken for this one")
    func refusesMarkOfAnotherWorkspace() async throws {
        let profile = makeProfile()
        let other = UUID()

        await #expect(throws: CanonicalAppleWorkspaceStoreError.canonicalProfileMismatch(expected: other, actual: profile.id)) {
            try await makeStore(DeletionGateway(record: deletedRecord(of: profile))).markWorkspaceDeleted(forProfileID: other)
        }
    }

    @Test("without a canonical record there is nothing to mark")
    func missingRecordCannotBeMarked() async throws {
        await #expect(throws: CanonicalAppleWorkspaceStoreError.canonicalWorkspaceMissing) {
            try await makeStore(DeletionGateway(record: nil)).markWorkspaceDeleted(forProfileID: UUID())
        }
    }

    @Test("a lost answer counts as marked once the record says so")
    func lostAnswerConvergesOnTheMark() async throws {
        let profile = makeProfile()
        let gateway = DeletionGateway(record: .from(profile), markError: .responseLost, appliesMarkBeforeError: true)

        let mark = try await makeStore(gateway).markWorkspaceDeleted(forProfileID: profile.id)

        #expect(mark.workspaceID == profile.id)
    }

    @Test("a lost answer without the mark stays unknown")
    func lostAnswerWithoutMarkIsUnknown() async throws {
        let profile = makeProfile()
        let gateway = DeletionGateway(record: .from(profile), markError: .responseLost)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.workspaceDeletionOutcomeUnknown) {
            try await makeStore(gateway).markWorkspaceDeleted(forProfileID: profile.id)
        }
    }

    @Test("a failure that passes with the connection is reported as such")
    func passingFailureIsReported() async throws {
        let profile = makeProfile()
        let gateway = DeletionGateway(record: .from(profile), markError: .networkUnavailable)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.networkUnavailable)) {
            try await makeStore(gateway).markWorkspaceDeleted(forProfileID: profile.id)
        }
    }

    @Test("a new workspace replaces the mark with a new id")
    func creationReplacesTheMark() async throws {
        let profile = makeProfile()
        let gateway = DeletionGateway(record: deletedRecord(of: profile))

        let created = try await makeStore(gateway).createConfirmedWorkspace(
            AppleWorkspaceProfileCreationProposal(displayName: "Neu")
        )

        #expect(created.id != profile.id)
        #expect(created.displayName == "Neu")
        #expect(created.transferStatus == .undecided)
        #expect(await gateway.replacedMarkOf == profile.id)
        #expect(try await makeStore(gateway).fetchWorkspaceState() == .active(created))
    }

    @Test("the mark is written into the existing CloudKit record")
    func preparesTheCloudKitMark() throws {
        let profile = makeProfile(status: .copiedLocalWorkspace, fingerprint: fingerprint)
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(.from(profile), imageFileURL: nil)

        let marked = try CloudKitCanonicalAppleWorkspaceGateway.prepareDeletionMark(
            record, expectedProfileID: profile.id, modifiedAt: deletedAt
        )

        let value = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(marked)
        #expect(value.transferStatus == CanonicalAppleWorkspaceRecordCodec.deletedStatus)
        #expect(value.profileID == profile.id.uuidString)
        #expect(value.displayName.isEmpty)
        #expect(value.transferSourceFingerprint == nil)
        #expect(value.modifiedAt == deletedAt)
        #expect(marked["image"] == nil)
    }

    @Test("the CloudKit mark is refused for another workspace")
    func cloudKitMarkRefusesAnotherWorkspace() throws {
        let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(.from(makeProfile()), imageFileURL: nil)

        #expect(throws: CanonicalAppleWorkspaceGatewayError.serverRecordChanged) {
            try CloudKitCanonicalAppleWorkspaceGateway.prepareDeletionMark(record, expectedProfileID: UUID(), modifiedAt: deletedAt)
        }
    }

    @Test("only a marked CloudKit record is replaced by a new workspace")
    func cloudKitReplacementNeedsTheMark() throws {
        let profile = makeProfile()
        let replacement = CanonicalAppleWorkspaceRecord.from(AppleWorkspaceProfile(displayName: "Neu", createdAt: deletedAt, modifiedAt: deletedAt))
        let active = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(.from(profile), imageFileURL: nil)

        #expect(throws: CanonicalAppleWorkspaceGatewayError.serverRecordChanged) {
            try CloudKitCanonicalAppleWorkspaceGateway.prepareReplacement(
                of: active, expectedDeletedProfileID: profile.id, with: replacement, imageFileURL: nil
            )
        }

        let marked = try CloudKitCanonicalAppleWorkspaceGateway.prepareDeletionMark(active, expectedProfileID: profile.id, modifiedAt: deletedAt)
        let replaced = try CloudKitCanonicalAppleWorkspaceGateway.prepareReplacement(
            of: marked, expectedDeletedProfileID: profile.id, with: replacement, imageFileURL: nil
        )
        #expect(try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(replaced) == replacement)
    }

    private func makeStore(_ gateway: DeletionGateway) -> CanonicalAppleWorkspaceStore {
        CanonicalAppleWorkspaceStore(gateway: gateway, now: { [deletedAt] in deletedAt })
    }

    private func makeProfile(
        status: ProfileTransferStatus = .startedWithoutCopy,
        fingerprint: WorkspaceSnapshotFingerprint? = nil,
        imageData: Data? = nil
    ) -> AppleWorkspaceProfile {
        AppleWorkspaceProfile(
            displayName: "Arbeit",
            imageData: imageData,
            transferStatus: status,
            transferSourceFingerprint: fingerprint,
            createdAt: createdAt,
            modifiedAt: createdAt
        )
    }

    private func deletedRecord(of profile: AppleWorkspaceProfile) -> CanonicalAppleWorkspaceRecord {
        var record = CanonicalAppleWorkspaceRecord.from(profile)
        record.transferStatus = CanonicalAppleWorkspaceRecordCodec.deletedStatus
        record.displayName = ""
        record.imageData = nil
        record.transferSourceFingerprint = nil
        record.transferClaimID = nil
        record.modifiedAt = deletedAt
        return record
    }
}

private actor DeletionGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord?
    private let markError: CanonicalAppleWorkspaceGatewayError?
    private let appliesMarkBeforeError: Bool
    private(set) var markCount = 0
    private(set) var replacedMarkOf: UUID?

    init(
        record: CanonicalAppleWorkspaceRecord?,
        markError: CanonicalAppleWorkspaceGatewayError? = nil,
        appliesMarkBeforeError: Bool = false
    ) {
        self.record = record
        self.markError = markError
        self.appliesMarkBeforeError = appliesMarkBeforeError
    }

    func currentRecord() -> CanonicalAppleWorkspaceRecord? { record }

    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord? { record }

    func saveCanonicalRecord(
        _ record: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) async throws -> CanonicalAppleWorkspaceRecord {
        guard self.record == nil else { throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged }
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
    ) async throws -> CanonicalAppleWorkspaceRecord {
        throw CanonicalAppleWorkspaceGatewayError.other
    }

    func markCanonicalRecordDeleted(expectedProfileID: UUID, modifiedAt: Date) async throws -> CanonicalAppleWorkspaceRecord {
        markCount += 1
        if let markError {
            if appliesMarkBeforeError { applyMark(modifiedAt: modifiedAt) }
            throw markError
        }
        guard record?.profileID == expectedProfileID.uuidString else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        applyMark(modifiedAt: modifiedAt)
        guard let record else { throw CanonicalAppleWorkspaceGatewayError.other }
        return record
    }

    func replaceDeletedCanonicalRecord(
        expectedDeletedProfileID: UUID,
        with replacement: CanonicalAppleWorkspaceRecord
    ) async throws -> CanonicalAppleWorkspaceRecord {
        guard let record,
              record.profileID == expectedDeletedProfileID.uuidString,
              record.transferStatus == CanonicalAppleWorkspaceRecordCodec.deletedStatus
        else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        replacedMarkOf = expectedDeletedProfileID
        self.record = replacement
        return replacement
    }

    private func applyMark(modifiedAt: Date) {
        record?.transferStatus = CanonicalAppleWorkspaceRecordCodec.deletedStatus
        record?.displayName = ""
        record?.imageData = nil
        record?.transferSourceFingerprint = nil
        record?.transferClaimID = nil
        record?.modifiedAt = modifiedAt
    }
}
