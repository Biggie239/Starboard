import CloudKit
import Foundation

public struct AppleWorkspaceProfile: Equatable, Sendable {
    public static let contractVersion = 2

    public let id: UUID
    public let displayName: String
    public let imageData: Data?
    public let transferStatus: ProfileTransferStatus
    public let transferSourceFingerprint: WorkspaceSnapshotFingerprint?
    public let transferClaimID: UUID?
    public let createdAt: Date
    public let modifiedAt: Date

    public init(
        id: UUID = UUID(),
        displayName: String,
        imageData: Data? = nil,
        transferStatus: ProfileTransferStatus = .undecided,
        transferSourceFingerprint: WorkspaceSnapshotFingerprint? = nil,
        transferClaimID: UUID? = nil,
        createdAt: Date = .now,
        modifiedAt: Date = .now
    ) {
        self.id = id
        self.displayName = displayName
        self.imageData = imageData
        self.transferStatus = transferStatus
        self.transferSourceFingerprint = transferSourceFingerprint
        self.transferClaimID = transferClaimID
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

public struct AppleWorkspaceProfileCreationProposal: Equatable, Sendable {
    public let displayName: String
    public let imageData: Data?

    public init(displayName: String, imageData: Data? = nil) {
        self.displayName = displayName
        self.imageData = imageData
    }
}

/// What is left of an Apple workspace the user deleted: its id and when it was deleted. The
/// canonical record stays as this mark, so every device can tell a deletion from a workspace
/// that never existed, also one that was offline when it happened.
public struct AppleWorkspaceDeletionMark: Equatable, Sendable {
    public let workspaceID: UUID
    public let deletedAt: Date

    public init(workspaceID: UUID, deletedAt: Date) {
        self.workspaceID = workspaceID
        self.deletedAt = deletedAt
    }
}

public enum CanonicalAppleWorkspaceState: Equatable, Sendable {
    case missing
    case deleted(AppleWorkspaceDeletionMark)
    case active(AppleWorkspaceProfile)
}

struct CanonicalAppleWorkspaceRecord: Equatable, Sendable {
    public var recordType: String
    public var recordName: String
    public var contractVersion: Int
    public var profileID: String
    public var displayName: String
    public var imageData: Data?
    public var transferStatus: String
    public var transferSourceFingerprint: String?
    public var transferClaimID: String?
    public var createdAt: Date
    public var modifiedAt: Date

    public static func from(_ profile: AppleWorkspaceProfile) -> Self {
        .init(
            recordType: CanonicalAppleWorkspaceRecordCodec.recordType,
            recordName: CanonicalAppleWorkspaceRecordCodec.recordName,
            contractVersion: AppleWorkspaceProfile.contractVersion,
            profileID: profile.id.uuidString,
            displayName: profile.displayName,
            imageData: profile.imageData,
            transferStatus: profile.transferStatus.rawValue,
            transferSourceFingerprint: profile.transferSourceFingerprint?.rawValue,
            transferClaimID: profile.transferClaimID?.uuidString,
            createdAt: profile.createdAt,
            modifiedAt: profile.modifiedAt
        )
    }
}

public enum CanonicalAppleWorkspaceRecordCodecError: Error, Equatable, Sendable {
    case invalidRecordType
    case invalidRecordName
    case unsupportedContractVersion
    case invalidProfileID
    case missingDisplayName
    case invalidTransferStatus
    case missingTransferSourceFingerprint
    case invalidTransferSourceFingerprint
    case unexpectedTransferSourceFingerprint
    case missingTransferClaimID
    case invalidTransferClaimID
    case unexpectedTransferClaimID
    case invalidDates
    case missingCloudKitField(String)
    case invalidCloudKitField(String)
    case missingImageAssetFile
    case unreadableImageAsset
}

enum CanonicalAppleWorkspaceRecordCodec {
    public static let legacyContractVersion = 1
    public static let recordType = "BoardifyCloudWorkspaceProfileV1"
    public static let recordName = "boardify.workspace-profile.v1"
    /// Stored in the transfer status field, so the mark needs no field of its own.
    static let deletedStatus = "deleted"

    static func decodeState(
        _ record: CanonicalAppleWorkspaceRecord
    ) throws -> CanonicalAppleWorkspaceState {
        guard record.transferStatus == deletedStatus else {
            return .active(try decode(record))
        }
        guard record.recordType == recordType else {
            throw CanonicalAppleWorkspaceRecordCodecError.invalidRecordType
        }
        guard record.recordName == recordName else {
            throw CanonicalAppleWorkspaceRecordCodecError.invalidRecordName
        }
        guard let id = UUID(uuidString: record.profileID) else {
            throw CanonicalAppleWorkspaceRecordCodecError.invalidProfileID
        }
        guard record.modifiedAt.timeIntervalSinceReferenceDate.isFinite else {
            throw CanonicalAppleWorkspaceRecordCodecError.invalidDates
        }
        return .deleted(AppleWorkspaceDeletionMark(workspaceID: id, deletedAt: record.modifiedAt))
    }

    public static func decode(
        _ record: CanonicalAppleWorkspaceRecord
    ) throws -> AppleWorkspaceProfile {
        guard record.recordType == recordType else {
            throw CanonicalAppleWorkspaceRecordCodecError.invalidRecordType
        }
        guard record.recordName == recordName else {
            throw CanonicalAppleWorkspaceRecordCodecError.invalidRecordName
        }
        guard record.contractVersion == legacyContractVersion
                || record.contractVersion == AppleWorkspaceProfile.contractVersion
        else {
            throw CanonicalAppleWorkspaceRecordCodecError.unsupportedContractVersion
        }
        guard let id = UUID(uuidString: record.profileID) else {
            throw CanonicalAppleWorkspaceRecordCodecError.invalidProfileID
        }
        guard !record.displayName.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty else {
            throw CanonicalAppleWorkspaceRecordCodecError.missingDisplayName
        }
        guard let transferStatus = ProfileTransferStatus(rawValue: record.transferStatus) else {
            throw CanonicalAppleWorkspaceRecordCodecError.invalidTransferStatus
        }
        guard record.createdAt.timeIntervalSinceReferenceDate.isFinite,
            record.modifiedAt.timeIntervalSinceReferenceDate.isFinite,
            record.modifiedAt >= record.createdAt
        else {
            throw CanonicalAppleWorkspaceRecordCodecError.invalidDates
        }
        switch transferStatus {
        case .copyingLocalWorkspace:
            guard let fingerprint = record.transferSourceFingerprint else {
                throw CanonicalAppleWorkspaceRecordCodecError.missingTransferSourceFingerprint
            }
            guard WorkspaceSnapshotFingerprint(rawValue: fingerprint) != nil else {
                throw CanonicalAppleWorkspaceRecordCodecError.invalidTransferSourceFingerprint
            }
            if record.contractVersion == AppleWorkspaceProfile.contractVersion {
                guard let claimID = record.transferClaimID else {
                    throw CanonicalAppleWorkspaceRecordCodecError.missingTransferClaimID
                }
                guard UUID(uuidString: claimID) != nil else {
                    throw CanonicalAppleWorkspaceRecordCodecError.invalidTransferClaimID
                }
            } else if let claimID = record.transferClaimID,
                      UUID(uuidString: claimID) == nil {
                throw CanonicalAppleWorkspaceRecordCodecError.invalidTransferClaimID
            }
        case .undecided, .startedWithoutCopy:
            guard record.transferSourceFingerprint == nil else {
                throw CanonicalAppleWorkspaceRecordCodecError.unexpectedTransferSourceFingerprint
            }
            guard record.transferClaimID == nil else {
                throw CanonicalAppleWorkspaceRecordCodecError.unexpectedTransferClaimID
            }
        case .copiedLocalWorkspace:
            if let fingerprint = record.transferSourceFingerprint,
               WorkspaceSnapshotFingerprint(rawValue: fingerprint) == nil {
                throw CanonicalAppleWorkspaceRecordCodecError.invalidTransferSourceFingerprint
            }
            if let claimID = record.transferClaimID,
               UUID(uuidString: claimID) == nil {
                throw CanonicalAppleWorkspaceRecordCodecError.invalidTransferClaimID
            }
            if record.transferSourceFingerprint == nil,
               record.transferClaimID != nil {
                throw CanonicalAppleWorkspaceRecordCodecError.unexpectedTransferClaimID
            }
        }
        return AppleWorkspaceProfile(
            id: id,
            displayName: record.displayName,
            imageData: record.imageData,
            transferStatus: transferStatus,
            transferSourceFingerprint: record.transferSourceFingerprint.flatMap(WorkspaceSnapshotFingerprint.init(rawValue:)),
            transferClaimID: record.transferClaimID.flatMap(UUID.init(uuidString:)),
            createdAt: record.createdAt,
            modifiedAt: record.modifiedAt
        )
    }
}

enum CanonicalAppleWorkspaceSavePolicy: Equatable, Sendable {
    case ifServerRecordUnchanged
}

public enum CanonicalAppleWorkspaceGatewayError: Error, Equatable, Sendable {
    case networkUnavailable
    case accountUnavailable
    case rateLimited
    case serviceUnavailable
    case serverRecordChanged
    case responseLost
    case other
}

protocol CanonicalAppleWorkspaceGateway: Sendable {
    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord?
    func saveCanonicalRecord(
        _ record: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) async throws -> CanonicalAppleWorkspaceRecord
    func updateCanonicalTransferStatus(
        expectedProfileID: UUID,
        expectedStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        to newStatus: ProfileTransferStatus,
        transferSourceFingerprint: WorkspaceSnapshotFingerprint?,
        transferClaimID: UUID?,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord
    func updateCanonicalProfileMetadata(
        expectedProfileID: UUID,
        expectedTransferStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        displayName: String,
        imageData: Data?,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord
    /// Turns the record of this workspace into a deletion mark: the id stays, name, image and
    /// transfer details go.
    func markCanonicalRecordDeleted(
        expectedProfileID: UUID,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord
    /// Writes a new workspace over the deletion mark of this workspace, and over nothing else.
    func replaceDeletedCanonicalRecord(
        expectedDeletedProfileID: UUID,
        with replacement: CanonicalAppleWorkspaceRecord
    ) async throws -> CanonicalAppleWorkspaceRecord
}

extension CanonicalAppleWorkspaceGateway {
    func markCanonicalRecordDeleted(
        expectedProfileID: UUID,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord {
        throw CanonicalAppleWorkspaceGatewayError.other
    }

    func replaceDeletedCanonicalRecord(
        expectedDeletedProfileID: UUID,
        with replacement: CanonicalAppleWorkspaceRecord
    ) async throws -> CanonicalAppleWorkspaceRecord {
        throw CanonicalAppleWorkspaceGatewayError.other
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
        throw CanonicalAppleWorkspaceGatewayError.other
    }
}

public enum CanonicalAppleWorkspaceStoreError: Error, Equatable, Sendable {
    case gateway(CanonicalAppleWorkspaceGatewayError)
    case integrity(CanonicalAppleWorkspaceRecordCodecError)
    case creationOutcomeUnknown
    case canonicalWorkspaceMissing
    case invalidTransferDecision
    case canonicalProfileMismatch(expected: UUID, actual: UUID)
    case transferDecisionConflict(existing: ProfileTransferStatus, requested: ProfileTransferStatus)
    case transferSourceFingerprintConflict(existing: WorkspaceSnapshotFingerprint?, requested: WorkspaceSnapshotFingerprint)
    case transferClaimConflict(existing: UUID?, requested: UUID)
    case transferDecisionOutcomeUnknown
    case profileMetadataUpdateOutcomeUnknown
    case invalidProfileImage
    /// The answer to writing the deletion mark was lost and the record does not carry it.
    case workspaceDeletionOutcomeUnknown
}

public actor CanonicalAppleWorkspaceStore {
    private let gateway: any CanonicalAppleWorkspaceGateway
    private let now: @Sendable () -> Date
    private var creationTask: Task<AppleWorkspaceProfile, Error>?

    public init() {
        gateway = CloudKitCanonicalAppleWorkspaceGateway()
        now = { .now }
    }

    init(gateway: any CanonicalAppleWorkspaceGateway) {
        self.gateway = gateway
        now = { .now }
    }

    init(
        gateway: any CanonicalAppleWorkspaceGateway,
        now: @escaping @Sendable () -> Date
    ) {
        self.gateway = gateway
        self.now = now
    }

    public func fetchExistingWorkspace() async throws -> AppleWorkspaceProfile? {
        try await readCanonical()
    }

    public func fetchWorkspaceState() async throws -> CanonicalAppleWorkspaceState {
        try await readState()
    }

    /// Marks this workspace as deleted for every device. Repeating it writes nothing; another
    /// workspace is never marked.
    public func markWorkspaceDeleted(
        forProfileID profileID: UUID
    ) async throws -> AppleWorkspaceDeletionMark {
        switch try await readState() {
        case .missing:
            throw CanonicalAppleWorkspaceStoreError.canonicalWorkspaceMissing
        case let .deleted(mark):
            return try Self.validateMark(mark, expected: profileID)
        case let .active(profile):
            try Self.validateProfileID(profile, expected: profileID)
        }
        do {
            let record = try await gateway.markCanonicalRecordDeleted(
                expectedProfileID: profileID,
                modifiedAt: now()
            )
            guard case let .deleted(mark) = try Self.decodeState(record) else {
                throw CanonicalAppleWorkspaceStoreError.workspaceDeletionOutcomeUnknown
            }
            return try Self.validateMark(mark, expected: profileID)
        } catch let error as CanonicalAppleWorkspaceGatewayError {
            guard error == .serverRecordChanged || error == .responseLost else {
                throw CanonicalAppleWorkspaceStoreError.gateway(error)
            }
            guard case let .deleted(mark) = try await readState(), mark.workspaceID == profileID else {
                throw CanonicalAppleWorkspaceStoreError.workspaceDeletionOutcomeUnknown
            }
            return mark
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw CanonicalAppleWorkspaceStoreError.integrity(error)
        }
    }

    public func updateWorkspaceProfile(
        displayName: String,
        imageData: Data?,
        forProfileID profileID: UUID
    ) async throws -> AppleWorkspaceProfile {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            throw CanonicalAppleWorkspaceStoreError.integrity(.missingDisplayName)
        }

        let preparedImage: Data?
        if let imageData {
            do {
                preparedImage = try ProfileImageProcessor.preparedProfileImageData(from: imageData)
            } catch {
                throw CanonicalAppleWorkspaceStoreError.invalidProfileImage
            }
        } else {
            preparedImage = nil
        }

        guard let previous = try await readCanonical() else {
            throw CanonicalAppleWorkspaceStoreError.canonicalWorkspaceMissing
        }
        try Self.validateProfileID(previous, expected: profileID)
        if previous.transferStatus == .copyingLocalWorkspace {
            throw CanonicalAppleWorkspaceStoreError.gateway(.serverRecordChanged)
        }

        do {
            let record = try await gateway.updateCanonicalProfileMetadata(
                expectedProfileID: profileID,
                expectedTransferStatus: previous.transferStatus,
                expectedFingerprint: previous.transferSourceFingerprint,
                expectedClaimID: previous.transferClaimID,
                displayName: trimmed,
                imageData: preparedImage,
                modifiedAt: now()
            )
            return try Self.validateMetadataUpdate(
                try Self.decode(record),
                expectedProfileID: profileID,
                expectedTransferStatus: previous.transferStatus,
                expectedFingerprint: previous.transferSourceFingerprint,
                expectedClaimID: previous.transferClaimID,
                expectedCreatedAt: previous.createdAt,
                displayName: trimmed,
                imageData: preparedImage
            )
        } catch let error as CanonicalAppleWorkspaceGatewayError {
            if error == .serverRecordChanged || error == .responseLost {
                return try await resolveMetadataAfterUncertainUpdate(
                    expectedProfileID: profileID,
                    expectedTransferStatus: previous.transferStatus,
                    expectedFingerprint: previous.transferSourceFingerprint,
                    expectedClaimID: previous.transferClaimID,
                    expectedCreatedAt: previous.createdAt,
                    displayName: trimmed,
                    imageData: preparedImage
                )
            }
            throw CanonicalAppleWorkspaceStoreError.gateway(error)
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw CanonicalAppleWorkspaceStoreError.integrity(error)
        } catch let error as CanonicalAppleWorkspaceStoreError {
            throw error
        }
    }

    private func resolveMetadataAfterUncertainUpdate(
        expectedProfileID: UUID,
        expectedTransferStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        expectedCreatedAt: Date,
        displayName: String,
        imageData: Data?
    ) async throws -> AppleWorkspaceProfile {
        guard let canonical = try await readCanonical() else {
            throw CanonicalAppleWorkspaceStoreError.profileMetadataUpdateOutcomeUnknown
        }
        do {
            return try Self.validateMetadataUpdate(
                canonical,
                expectedProfileID: expectedProfileID,
                expectedTransferStatus: expectedTransferStatus,
                expectedFingerprint: expectedFingerprint,
                expectedClaimID: expectedClaimID,
                expectedCreatedAt: expectedCreatedAt,
                displayName: displayName,
                imageData: imageData
            )
        } catch CanonicalAppleWorkspaceStoreError.gateway(.serverRecordChanged) {
            throw CanonicalAppleWorkspaceStoreError.gateway(.serverRecordChanged)
        } catch {
            throw CanonicalAppleWorkspaceStoreError.profileMetadataUpdateOutcomeUnknown
        }
    }

    public func createConfirmedWorkspace(
        _ proposal: AppleWorkspaceProfileCreationProposal
    ) async throws -> AppleWorkspaceProfile {
        if let creationTask {
            return try await creationTask.value
        }
        let gateway = gateway
        let task = Task {
            try await Self.create(proposal, using: gateway)
        }
        creationTask = task
        do {
            let profile = try await task.value
            creationTask = nil
            return profile
        } catch {
            creationTask = nil
            throw error
        }
    }

    func setTransferDecision(
        _ decision: ProfileTransferStatus,
        forProfileID profileID: UUID
    ) async throws -> AppleWorkspaceProfile {
        guard decision == .startedWithoutCopy else {
            throw CanonicalAppleWorkspaceStoreError.invalidTransferDecision
        }
        guard let current = try await readCanonical() else {
            throw CanonicalAppleWorkspaceStoreError.canonicalWorkspaceMissing
        }
        try Self.validateProfileID(current, expected: profileID)

        if current.transferStatus == decision {
            return current
        }
        guard current.transferStatus == .undecided else {
            throw CanonicalAppleWorkspaceStoreError.transferDecisionConflict(
                existing: current.transferStatus,
                requested: decision
            )
        }

        return try await transition(
            from: current,
            to: decision,
            fingerprint: nil,
            claimID: nil,
            profileID: profileID
        )
    }

    public func adoptExistingCloudWorkspace(
        forProfileID profileID: UUID
    ) async throws -> AppleWorkspaceProfile {
        try await setTransferDecision(
            .startedWithoutCopy,
            forProfileID: profileID
        )
    }

    func reserveLocalWorkspaceCopy(
        sourceFingerprint: WorkspaceSnapshotFingerprint,
        claimID: UUID,
        forProfileID profileID: UUID
    ) async throws -> AppleWorkspaceProfile {
        guard let current = try await readCanonical() else {
            throw CanonicalAppleWorkspaceStoreError.canonicalWorkspaceMissing
        }
        try Self.validateProfileID(current, expected: profileID)
        if current.transferStatus == .copyingLocalWorkspace {
            guard current.transferSourceFingerprint == sourceFingerprint else {
                throw CanonicalAppleWorkspaceStoreError.transferSourceFingerprintConflict(
                    existing: current.transferSourceFingerprint,
                    requested: sourceFingerprint
                )
            }
            guard current.transferClaimID == claimID else {
                throw CanonicalAppleWorkspaceStoreError.transferClaimConflict(
                    existing: current.transferClaimID,
                    requested: claimID
                )
            }
            return current
        }
        guard current.transferStatus == .undecided else {
            throw CanonicalAppleWorkspaceStoreError.transferDecisionConflict(existing: current.transferStatus, requested: .copyingLocalWorkspace)
        }
        return try await transition(
            from: current,
            to: .copyingLocalWorkspace,
            fingerprint: sourceFingerprint,
            claimID: claimID,
            profileID: profileID
        )
    }

    func completeReservedLocalWorkspaceCopy(
        sourceFingerprint: WorkspaceSnapshotFingerprint,
        claimID: UUID,
        forProfileID profileID: UUID
    ) async throws -> AppleWorkspaceProfile {
        guard let current = try await readCanonical() else {
            throw CanonicalAppleWorkspaceStoreError.canonicalWorkspaceMissing
        }
        try Self.validateProfileID(current, expected: profileID)
        if current.transferStatus == .copiedLocalWorkspace,
           current.transferSourceFingerprint == sourceFingerprint,
           current.transferClaimID == nil || current.transferClaimID == claimID { return current }
        guard current.transferStatus == .copyingLocalWorkspace else {
            throw CanonicalAppleWorkspaceStoreError.transferDecisionConflict(existing: current.transferStatus, requested: .copiedLocalWorkspace)
        }
        guard current.transferSourceFingerprint == sourceFingerprint else {
            throw CanonicalAppleWorkspaceStoreError.transferSourceFingerprintConflict(existing: current.transferSourceFingerprint, requested: sourceFingerprint)
        }
        guard current.transferClaimID == claimID else {
            throw CanonicalAppleWorkspaceStoreError.transferClaimConflict(
                existing: current.transferClaimID,
                requested: claimID
            )
        }
        return try await transition(
            from: current,
            to: .copiedLocalWorkspace,
            fingerprint: sourceFingerprint,
            claimID: claimID,
            profileID: profileID
        )
    }

    private func transition(
        from current: AppleWorkspaceProfile,
        to status: ProfileTransferStatus,
        fingerprint: WorkspaceSnapshotFingerprint?,
        claimID: UUID?,
        profileID: UUID
    ) async throws -> AppleWorkspaceProfile {
        do {
            let record = try await gateway.updateCanonicalTransferStatus(
                expectedProfileID: profileID,
                expectedStatus: current.transferStatus,
                expectedFingerprint: current.transferSourceFingerprint,
                expectedClaimID: current.transferClaimID,
                to: status,
                transferSourceFingerprint: fingerprint,
                transferClaimID: claimID,
                modifiedAt: now()
            )
            let updated = try Self.decode(record)
            try Self.validateProfileID(updated, expected: profileID)
            return try Self.validateTransition(
                updated,
                status: status,
                fingerprint: fingerprint,
                claimID: claimID
            )
        } catch let error as CanonicalAppleWorkspaceGatewayError {
            if error == .serverRecordChanged || error == .responseLost {
                return try await resolveTransitionAfterUncertainUpdate(
                    status: status,
                    fingerprint: fingerprint,
                    claimID: claimID,
                    profileID: profileID
                )
            }
            throw CanonicalAppleWorkspaceStoreError.gateway(error)
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw CanonicalAppleWorkspaceStoreError.integrity(error)
        }
    }

    private func resolveTransitionAfterUncertainUpdate(
        status: ProfileTransferStatus,
        fingerprint: WorkspaceSnapshotFingerprint?,
        claimID: UUID?,
        profileID: UUID
    ) async throws -> AppleWorkspaceProfile {
        guard let canonical = try await readCanonical() else {
            throw CanonicalAppleWorkspaceStoreError.transferDecisionOutcomeUnknown
        }
        try Self.validateProfileID(canonical, expected: profileID)
        guard canonical.transferStatus != .undecided else {
            throw CanonicalAppleWorkspaceStoreError.transferDecisionOutcomeUnknown
        }
        return try Self.validateTransition(
            canonical,
            status: status,
            fingerprint: fingerprint,
            claimID: claimID
        )
    }

    /// A deleted workspace is no workspace: it cannot be opened, edited or copied into.
    private func readCanonical() async throws -> AppleWorkspaceProfile? {
        guard case let .active(profile) = try await readState() else { return nil }
        return profile
    }

    private func readState() async throws -> CanonicalAppleWorkspaceState {
        do {
            guard let record = try await gateway.fetchCanonicalRecord() else {
                return .missing
            }
            return try Self.decodeState(record)
        } catch let error as CanonicalAppleWorkspaceGatewayError {
            throw CanonicalAppleWorkspaceStoreError.gateway(error)
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw CanonicalAppleWorkspaceStoreError.integrity(error)
        }
    }

    private static func create(
        _ proposal: AppleWorkspaceProfileCreationProposal,
        using gateway: any CanonicalAppleWorkspaceGateway
    ) async throws -> AppleWorkspaceProfile {
        // A deletion mark is replaced by the new workspace; anything else that exists is kept.
        var replacedMark: AppleWorkspaceDeletionMark?
        do {
            if let existing = try await gateway.fetchCanonicalRecord() {
                switch try decodeState(existing) {
                case let .active(profile): return profile
                case let .deleted(mark): replacedMark = mark
                case .missing: break
                }
            }
        } catch let error as CanonicalAppleWorkspaceGatewayError {
            throw CanonicalAppleWorkspaceStoreError.gateway(error)
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw CanonicalAppleWorkspaceStoreError.integrity(error)
        }

        guard !proposal.displayName.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty else {
            throw CanonicalAppleWorkspaceStoreError.integrity(
                .missingDisplayName
            )
        }

        let profile = AppleWorkspaceProfile(
            displayName: proposal.displayName,
            imageData: proposal.imageData
        )
        let record = CanonicalAppleWorkspaceRecord.from(profile)
        do {
            let saved = if let replacedMark {
                try await gateway.replaceDeletedCanonicalRecord(
                    expectedDeletedProfileID: replacedMark.workspaceID,
                    with: record
                )
            } else {
                try await gateway.saveCanonicalRecord(
                    record,
                    savePolicy: .ifServerRecordUnchanged
                )
            }
            return try decode(saved)
        } catch let error as CanonicalAppleWorkspaceGatewayError {
            do {
                if let canonical = try await gateway.fetchCanonicalRecord(),
                   case let .active(profile) = try decodeState(canonical) {
                    return profile
                }
            } catch let readError as CanonicalAppleWorkspaceGatewayError {
                throw CanonicalAppleWorkspaceStoreError.gateway(readError)
            } catch let readError as CanonicalAppleWorkspaceRecordCodecError {
                throw CanonicalAppleWorkspaceStoreError.integrity(readError)
            }
            if error == .serverRecordChanged || error == .responseLost {
                throw CanonicalAppleWorkspaceStoreError.creationOutcomeUnknown
            }
            throw CanonicalAppleWorkspaceStoreError.gateway(error)
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw CanonicalAppleWorkspaceStoreError.integrity(error)
        }
    }

    private static func decode(
        _ record: CanonicalAppleWorkspaceRecord
    ) throws -> AppleWorkspaceProfile {
        do {
            return try CanonicalAppleWorkspaceRecordCodec.decode(record)
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw CanonicalAppleWorkspaceStoreError.integrity(error)
        }
    }

    private static func decodeState(
        _ record: CanonicalAppleWorkspaceRecord
    ) throws -> CanonicalAppleWorkspaceState {
        do {
            return try CanonicalAppleWorkspaceRecordCodec.decodeState(record)
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw CanonicalAppleWorkspaceStoreError.integrity(error)
        }
    }

    private static func validateMark(
        _ mark: AppleWorkspaceDeletionMark,
        expected expectedProfileID: UUID
    ) throws -> AppleWorkspaceDeletionMark {
        guard mark.workspaceID == expectedProfileID else {
            throw CanonicalAppleWorkspaceStoreError.canonicalProfileMismatch(
                expected: expectedProfileID,
                actual: mark.workspaceID
            )
        }
        return mark
    }

    private static func validateProfileID(
        _ profile: AppleWorkspaceProfile,
        expected expectedProfileID: UUID
    ) throws {
        guard profile.id == expectedProfileID else {
            throw CanonicalAppleWorkspaceStoreError.canonicalProfileMismatch(
                expected: expectedProfileID,
                actual: profile.id
            )
        }
    }

    private static func validateMetadataUpdate(
        _ profile: AppleWorkspaceProfile,
        expectedProfileID: UUID,
        expectedTransferStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        expectedCreatedAt: Date,
        displayName: String,
        imageData: Data?
    ) throws -> AppleWorkspaceProfile {
        try validateProfileID(profile, expected: expectedProfileID)
        guard profile.transferStatus == expectedTransferStatus,
              profile.transferSourceFingerprint == expectedFingerprint,
              profile.transferClaimID == expectedClaimID,
              profile.createdAt == expectedCreatedAt
        else {
            throw CanonicalAppleWorkspaceStoreError.gateway(.serverRecordChanged)
        }
        guard profile.displayName == displayName,
              profile.imageData == imageData
        else {
            throw CanonicalAppleWorkspaceStoreError.profileMetadataUpdateOutcomeUnknown
        }
        return profile
    }

    private static func validateTransition(
        _ profile: AppleWorkspaceProfile,
        status: ProfileTransferStatus,
        fingerprint: WorkspaceSnapshotFingerprint?,
        claimID: UUID?
    ) throws -> AppleWorkspaceProfile {
        guard profile.transferStatus == status else {
            throw CanonicalAppleWorkspaceStoreError.transferDecisionConflict(
                existing: profile.transferStatus,
                requested: status
            )
        }
        guard profile.transferSourceFingerprint == fingerprint else {
            guard let fingerprint else {
                throw CanonicalAppleWorkspaceStoreError.transferDecisionConflict(existing: profile.transferStatus, requested: status)
            }
            throw CanonicalAppleWorkspaceStoreError.transferSourceFingerprintConflict(existing: profile.transferSourceFingerprint, requested: fingerprint)
        }
        guard profile.transferClaimID == claimID else {
            guard let claimID else {
                throw CanonicalAppleWorkspaceStoreError.transferDecisionConflict(
                    existing: profile.transferStatus,
                    requested: status
                )
            }
            throw CanonicalAppleWorkspaceStoreError.transferClaimConflict(
                existing: profile.transferClaimID,
                requested: claimID
            )
        }
        return profile
    }
}

actor CloudKitCanonicalAppleWorkspaceGateway: CanonicalAppleWorkspaceGateway {
    static let defaultContainerIdentifier = BuildInfo.cloudKitContainerIdentifier
    static let databaseScope = "private"
    let containerIdentifier: String
    private let database: CKDatabase

    init() {
        containerIdentifier = Self.defaultContainerIdentifier
        database = CKContainer(
            identifier: Self.defaultContainerIdentifier
        ).privateCloudDatabase
    }

    init(containerIdentifier: String) {
        self.containerIdentifier = containerIdentifier
        database = CKContainer(identifier: containerIdentifier).privateCloudDatabase
    }

    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord? {
        do {
            let record = try await database.record(
                for: CKRecord.ID(
                    recordName: CanonicalAppleWorkspaceRecordCodec.recordName
                )
            )
            return try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw error
        } catch {
            throw map(error)
        }
    }

    func saveCanonicalRecord(
        _ value: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) async throws -> CanonicalAppleWorkspaceRecord {
        guard savePolicy == .ifServerRecordUnchanged else {
            throw CanonicalAppleWorkspaceGatewayError.other
        }
        let temporaryFile: URL?
        do {
            temporaryFile = try makeTemporaryImageFile(data: value.imageData)
        } catch {
            throw CanonicalAppleWorkspaceGatewayError.other
        }
        defer {
            if let temporaryFile {
                try? FileManager.default.removeItem(at: temporaryFile)
            }
        }
        do {
            let record = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
                value,
                imageFileURL: temporaryFile
            )
            let result = try await database.modifyRecords(
                saving: [record],
                deleting: [],
                savePolicy: .ifServerRecordUnchanged,
                atomically: true
            )
            guard let saved = try result.saveResults[record.recordID]?.get() else {
                throw CanonicalAppleWorkspaceGatewayError.responseLost
            }
            return try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(saved)
        } catch let error as CanonicalAppleWorkspaceGatewayError {
            throw error
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw error
        } catch {
            throw map(error)
        }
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
        do {
            let record = try await database.record(
                for: CKRecord.ID(
                    recordName: CanonicalAppleWorkspaceRecordCodec.recordName
                )
            )
            let updated = try Self.prepareTransferStatusUpdate(
                record,
                expectedProfileID: expectedProfileID,
                expectedStatus: expectedStatus,
                expectedFingerprint: expectedFingerprint,
                expectedClaimID: expectedClaimID,
                to: newStatus,
                transferSourceFingerprint: transferSourceFingerprint,
                transferClaimID: transferClaimID,
                modifiedAt: modifiedAt
            )
            let result = try await database.modifyRecords(
                saving: [updated],
                deleting: [],
                savePolicy: .ifServerRecordUnchanged,
                atomically: true
            )
            guard let saved = try result.saveResults[updated.recordID]?.get() else {
                throw CanonicalAppleWorkspaceGatewayError.responseLost
            }
            return try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(saved)
        } catch let error as CanonicalAppleWorkspaceGatewayError {
            throw error
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw error
        } catch let error as CKError where error.code == .unknownItem {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        } catch {
            throw map(error)
        }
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
        let temporaryFile: URL?
        do {
            temporaryFile = try makeTemporaryImageFile(data: imageData)
        } catch {
            throw CanonicalAppleWorkspaceGatewayError.other
        }
        defer {
            if let temporaryFile {
                try? FileManager.default.removeItem(at: temporaryFile)
            }
        }
        do {
            let record = try await database.record(
                for: CKRecord.ID(
                    recordName: CanonicalAppleWorkspaceRecordCodec.recordName
                )
            )
            let updated = try Self.prepareProfileMetadataUpdate(
                record,
                expectedProfileID: expectedProfileID,
                expectedTransferStatus: expectedTransferStatus,
                expectedFingerprint: expectedFingerprint,
                expectedClaimID: expectedClaimID,
                displayName: displayName,
                imageFileURL: temporaryFile,
                modifiedAt: modifiedAt
            )
            let result = try await database.modifyRecords(
                saving: [updated],
                deleting: [],
                savePolicy: .ifServerRecordUnchanged,
                atomically: true
            )
            guard let saved = try result.saveResults[updated.recordID]?.get() else {
                throw CanonicalAppleWorkspaceGatewayError.responseLost
            }
            return try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(saved)
        } catch let error as CanonicalAppleWorkspaceGatewayError {
            throw error
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw error
        } catch let error as CKError where error.code == .unknownItem {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        } catch {
            throw map(error)
        }
    }

    func markCanonicalRecordDeleted(
        expectedProfileID: UUID,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord {
        try await modifyExistingRecord { record in
            try Self.prepareDeletionMark(record, expectedProfileID: expectedProfileID, modifiedAt: modifiedAt)
        }
    }

    func replaceDeletedCanonicalRecord(
        expectedDeletedProfileID: UUID,
        with replacement: CanonicalAppleWorkspaceRecord
    ) async throws -> CanonicalAppleWorkspaceRecord {
        let temporaryFile: URL?
        do {
            temporaryFile = try makeTemporaryImageFile(data: replacement.imageData)
        } catch {
            throw CanonicalAppleWorkspaceGatewayError.other
        }
        defer {
            if let temporaryFile {
                try? FileManager.default.removeItem(at: temporaryFile)
            }
        }
        return try await modifyExistingRecord { record in
            try Self.prepareReplacement(
                of: record,
                expectedDeletedProfileID: expectedDeletedProfileID,
                with: replacement,
                imageFileURL: temporaryFile
            )
        }
    }

    /// Reads the canonical record, changes it and saves it only if nobody else changed it.
    private func modifyExistingRecord(
        _ change: (CKRecord) throws -> CKRecord
    ) async throws -> CanonicalAppleWorkspaceRecord {
        do {
            let record = try await database.record(
                for: CKRecord.ID(
                    recordName: CanonicalAppleWorkspaceRecordCodec.recordName
                )
            )
            let updated = try change(record)
            let result = try await database.modifyRecords(
                saving: [updated],
                deleting: [],
                savePolicy: .ifServerRecordUnchanged,
                atomically: true
            )
            guard let saved = try result.saveResults[updated.recordID]?.get() else {
                throw CanonicalAppleWorkspaceGatewayError.responseLost
            }
            return try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(saved)
        } catch let error as CanonicalAppleWorkspaceGatewayError {
            throw error
        } catch let error as CanonicalAppleWorkspaceRecordCodecError {
            throw error
        } catch let error as CKError where error.code == .unknownItem {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        } catch {
            throw map(error)
        }
    }

    static func prepareDeletionMark(
        _ record: CKRecord,
        expectedProfileID: UUID,
        modifiedAt: Date
    ) throws -> CKRecord {
        let value = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)
        guard value.profileID == expectedProfileID.uuidString else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        record["transferStatus"] = CanonicalAppleWorkspaceRecordCodec.deletedStatus as NSString
        record["contractVersion"] = AppleWorkspaceProfile.contractVersion as NSNumber
        record["displayName"] = "" as NSString
        record["image"] = nil
        record["transferSourceFingerprint"] = nil
        record["transferClaimID"] = nil
        record["modifiedAt"] = modifiedAt as NSDate
        return record
    }

    static func prepareReplacement(
        of record: CKRecord,
        expectedDeletedProfileID: UUID,
        with replacement: CanonicalAppleWorkspaceRecord,
        imageFileURL: URL?
    ) throws -> CKRecord {
        let value = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)
        guard value.transferStatus == CanonicalAppleWorkspaceRecordCodec.deletedStatus,
              value.profileID == expectedDeletedProfileID.uuidString
        else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        let fresh = CanonicalAppleWorkspaceCloudKitRecordCodec.encode(replacement, imageFileURL: imageFileURL)
        for key in Set(record.allKeys()).union(fresh.allKeys()) {
            record[key] = fresh[key]
        }
        return record
    }

    static func prepareTransferStatusUpdate(
        _ record: CKRecord,
        expectedProfileID: UUID,
        expectedStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        to newStatus: ProfileTransferStatus,
        transferSourceFingerprint: WorkspaceSnapshotFingerprint?,
        transferClaimID: UUID?,
        modifiedAt: Date
    ) throws -> CKRecord {
        guard newStatus != .undecided else {
            throw CanonicalAppleWorkspaceGatewayError.other
        }
        let value = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)
        let profile = try CanonicalAppleWorkspaceRecordCodec.decode(value)
        guard profile.id == expectedProfileID,
            profile.transferStatus == expectedStatus,
            profile.transferSourceFingerprint == expectedFingerprint,
            profile.transferClaimID == expectedClaimID
        else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        guard Self.isAllowedTransfer(
            from: profile.transferStatus,
            fingerprint: profile.transferSourceFingerprint,
            claimID: profile.transferClaimID,
            to: newStatus,
            newFingerprint: transferSourceFingerprint,
            newClaimID: transferClaimID
        ) else {
            throw CanonicalAppleWorkspaceGatewayError.other
        }
        record["transferStatus"] = newStatus.rawValue as NSString
        record["contractVersion"] = AppleWorkspaceProfile.contractVersion as NSNumber
        if let transferSourceFingerprint {
            record["transferSourceFingerprint"] = transferSourceFingerprint.rawValue as NSString
        } else {
            record["transferSourceFingerprint"] = nil
        }
        if let transferClaimID {
            record["transferClaimID"] = transferClaimID.uuidString as NSString
        } else {
            record["transferClaimID"] = nil
        }
        record["modifiedAt"] = max(modifiedAt, profile.modifiedAt) as NSDate
        return record
    }

    static func prepareProfileMetadataUpdate(
        _ record: CKRecord,
        expectedProfileID: UUID,
        expectedTransferStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        displayName: String,
        imageFileURL: URL?,
        modifiedAt: Date
    ) throws -> CKRecord {
        let value = try CanonicalAppleWorkspaceCloudKitRecordCodec.decode(record)
        let profile = try CanonicalAppleWorkspaceRecordCodec.decode(value)
        guard profile.id == expectedProfileID,
              profile.transferStatus == expectedTransferStatus,
              profile.transferSourceFingerprint == expectedFingerprint,
              profile.transferClaimID == expectedClaimID
        else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        guard profile.transferStatus != .copyingLocalWorkspace else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        guard displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            throw CanonicalAppleWorkspaceRecordCodecError.missingDisplayName
        }
        record["displayName"] = displayName as NSString
        if let imageFileURL {
            record["image"] = CKAsset(fileURL: imageFileURL)
        } else {
            record["image"] = nil
        }
        record["modifiedAt"] = max(modifiedAt, profile.modifiedAt) as NSDate
        return record
    }

    private static func isAllowedTransfer(
        from status: ProfileTransferStatus,
        fingerprint: WorkspaceSnapshotFingerprint?,
        claimID: UUID?,
        to newStatus: ProfileTransferStatus,
        newFingerprint: WorkspaceSnapshotFingerprint?,
        newClaimID: UUID?
    ) -> Bool {
        switch (status, fingerprint, claimID, newStatus, newFingerprint, newClaimID) {
        case (.undecided, nil, nil, .copyingLocalWorkspace, _?, _?):
            true
        case (.undecided, nil, nil, .startedWithoutCopy, nil, nil):
            true
        case (
            .copyingLocalWorkspace,
            let fingerprint?,
            let claimID?,
            .copiedLocalWorkspace,
            let newFingerprint?,
            let newClaimID?
        ):
            fingerprint == newFingerprint && claimID == newClaimID
        default:
            false
        }
    }

    private func makeTemporaryImageFile(data: Data?) throws -> URL? {
        guard let data else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func map(_ error: Error) -> CanonicalAppleWorkspaceGatewayError {
        guard let error = error as? CKError else { return .other }
        return Self.classify(error.code)
    }

    static func classify(_ code: CKError.Code) -> CanonicalAppleWorkspaceGatewayError {
        switch code {
        case .networkUnavailable, .networkFailure: return .networkUnavailable
        case .notAuthenticated, .permissionFailure, .accountTemporarilyUnavailable:
            return .accountUnavailable
        case .requestRateLimited: return .rateLimited
        case .serviceUnavailable, .zoneBusy: return .serviceUnavailable
        case .serverRecordChanged: return .serverRecordChanged
        case .serverResponseLost: return .responseLost
        default: return .other
        }
    }
}

enum CanonicalAppleWorkspaceCloudKitRecordCodec {
    static func encode(_ value: CanonicalAppleWorkspaceRecord, imageFileURL: URL?) -> CKRecord {
        let record = CKRecord(
            recordType: value.recordType,
            recordID: CKRecord.ID(recordName: value.recordName)
        )
        record["contractVersion"] = value.contractVersion as NSNumber
        record["profileID"] = value.profileID as NSString
        record["displayName"] = value.displayName as NSString
        record["transferStatus"] = value.transferStatus as NSString
        if let transferSourceFingerprint = value.transferSourceFingerprint {
            record["transferSourceFingerprint"] = transferSourceFingerprint as NSString
        }
        if let transferClaimID = value.transferClaimID {
            record["transferClaimID"] = transferClaimID as NSString
        }
        record["createdAt"] = value.createdAt as NSDate
        record["modifiedAt"] = value.modifiedAt as NSDate
        if let imageFileURL {
            record["image"] = CKAsset(fileURL: imageFileURL)
        }
        return record
    }

    static func decode(_ record: CKRecord) throws -> CanonicalAppleWorkspaceRecord {
        guard let contractVersion = record["contractVersion"] as? NSNumber else {
            throw CanonicalAppleWorkspaceRecordCodecError.missingCloudKitField("contractVersion")
        }
        guard let integralContractVersion = Int(exactly: contractVersion.doubleValue) else {
            throw CanonicalAppleWorkspaceRecordCodecError.invalidCloudKitField("contractVersion")
        }
        guard let profileID = record["profileID"] as? String else {
            throw CanonicalAppleWorkspaceRecordCodecError.missingCloudKitField("profileID")
        }
        guard let displayName = record["displayName"] as? String else {
            throw CanonicalAppleWorkspaceRecordCodecError.missingCloudKitField("displayName")
        }
        guard let transferStatus = record["transferStatus"] as? String else {
            throw CanonicalAppleWorkspaceRecordCodecError.missingCloudKitField("transferStatus")
        }
        let transferSourceFingerprint: String?
        if let value = record["transferSourceFingerprint"] {
            guard let fingerprint = value as? String else {
                throw CanonicalAppleWorkspaceRecordCodecError.invalidCloudKitField("transferSourceFingerprint")
            }
            transferSourceFingerprint = fingerprint
        } else {
            transferSourceFingerprint = nil
        }
        let transferClaimID: String?
        if let value = record["transferClaimID"] {
            guard let claimID = value as? String else {
                throw CanonicalAppleWorkspaceRecordCodecError.invalidCloudKitField(
                    "transferClaimID"
                )
            }
            transferClaimID = claimID
        } else {
            transferClaimID = nil
        }
        guard let createdAt = record["createdAt"] as? Date else {
            throw CanonicalAppleWorkspaceRecordCodecError.missingCloudKitField("createdAt")
        }
        guard let modifiedAt = record["modifiedAt"] as? Date else {
            throw CanonicalAppleWorkspaceRecordCodecError.missingCloudKitField("modifiedAt")
        }
        let imageData: Data?
        if let value = record["image"] {
            guard let asset = value as? CKAsset else {
                throw CanonicalAppleWorkspaceRecordCodecError.invalidCloudKitField("image")
            }
            guard let url = asset.fileURL else {
                throw CanonicalAppleWorkspaceRecordCodecError.missingImageAssetFile
            }
            do {
                imageData = try Data(contentsOf: url)
            } catch {
                throw CanonicalAppleWorkspaceRecordCodecError.unreadableImageAsset
            }
        } else {
            imageData = nil
        }
        return .init(
            recordType: record.recordType,
            recordName: record.recordID.recordName,
            contractVersion: integralContractVersion,
            profileID: profileID,
            displayName: displayName,
            imageData: imageData,
            transferStatus: transferStatus,
            transferSourceFingerprint: transferSourceFingerprint,
            transferClaimID: transferClaimID,
            createdAt: createdAt,
            modifiedAt: modifiedAt
        )
    }
}
