import Foundation
import Security

struct WorkspaceTransferClaim: Codable, Equatable, Sendable {
    private static let contractVersion = 1

    let profileID: UUID
    let sourceFingerprint: WorkspaceSnapshotFingerprint
    let claimID: UUID

    init(
        profileID: UUID,
        sourceFingerprint: WorkspaceSnapshotFingerprint,
        claimID: UUID
    ) {
        self.profileID = profileID
        self.sourceFingerprint = sourceFingerprint
        self.claimID = claimID
    }

    private enum CodingKeys: String, CodingKey {
        case contractVersion
        case profileID
        case sourceFingerprint
        case claimID
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard try values.decode(Int.self, forKey: .contractVersion) == Self.contractVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .contractVersion,
                in: values,
                debugDescription: "Unsupported transfer-claim contract version."
            )
        }
        profileID = try values.decode(UUID.self, forKey: .profileID)
        claimID = try values.decode(UUID.self, forKey: .claimID)
        let rawFingerprint = try values.decode(String.self, forKey: .sourceFingerprint)
        guard let sourceFingerprint = WorkspaceSnapshotFingerprint(
            rawValue: rawFingerprint
        ) else {
            throw DecodingError.dataCorruptedError(
                forKey: .sourceFingerprint,
                in: values,
                debugDescription: "Invalid workspace snapshot fingerprint."
            )
        }
        self.sourceFingerprint = sourceFingerprint
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(Self.contractVersion, forKey: .contractVersion)
        try values.encode(profileID, forKey: .profileID)
        try values.encode(sourceFingerprint.rawValue, forKey: .sourceFingerprint)
        try values.encode(claimID, forKey: .claimID)
    }
}

@MainActor
protocol WorkspaceTransferClaimStoring {
    func claim(
        forProfileID profileID: UUID,
        sourceFingerprint: WorkspaceSnapshotFingerprint
    ) throws -> WorkspaceTransferClaim
    func existingClaim(
        forProfileID profileID: UUID,
        sourceFingerprint: WorkspaceSnapshotFingerprint
    ) throws -> WorkspaceTransferClaim?
}

enum KeychainWorkspaceTransferClaimStoreError: Error, Equatable {
    case unexpectedStatus(OSStatus)
    case invalidData
    case sourceFingerprintConflict(
        existing: WorkspaceSnapshotFingerprint,
        requested: WorkspaceSnapshotFingerprint
    )
}

@MainActor
struct KeychainWorkspaceTransferClaimStore: WorkspaceTransferClaimStoring {
    private let service: String
    private let operations: any KeychainSecurityOperating
    private let makeClaimID: () -> UUID

    init(
        service: String = BuildIdentity.current.keychainService("workspace-transfer-claim"),
        operations: any KeychainSecurityOperating = SystemKeychainSecurityOperations(),
        makeClaimID: @escaping () -> UUID = UUID.init
    ) {
        self.service = service
        self.operations = operations
        self.makeClaimID = makeClaimID
    }

    func claim(
        forProfileID profileID: UUID,
        sourceFingerprint: WorkspaceSnapshotFingerprint
    ) throws -> WorkspaceTransferClaim {
        if let existing = try loadScopedClaim(
            forProfileID: profileID,
            sourceFingerprint: sourceFingerprint
        ) {
            return existing
        }
        if let legacy = try loadLegacyClaim(forProfileID: profileID),
           legacy.sourceFingerprint == sourceFingerprint {
            return legacy
        }

        let claim = WorkspaceTransferClaim(
            profileID: profileID,
            sourceFingerprint: sourceFingerprint,
            claimID: makeClaimID()
        )
        let data = try JSONEncoder().encode(claim)
        var attributes = scopedItemQuery(
            forProfileID: profileID,
            sourceFingerprint: sourceFingerprint
        )
        attributes.merge([
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData: data,
        ]) { _, new in new }
        let status = operations.add(attributes)
        if status == errSecSuccess { return claim }
        if status == errSecDuplicateItem {
            guard let concurrent = try loadScopedClaim(
                forProfileID: profileID,
                sourceFingerprint: sourceFingerprint
            ) else {
                throw KeychainWorkspaceTransferClaimStoreError.unexpectedStatus(status)
            }
            return concurrent
        }
        throw KeychainWorkspaceTransferClaimStoreError.unexpectedStatus(status)
    }

    func existingClaim(
        forProfileID profileID: UUID,
        sourceFingerprint: WorkspaceSnapshotFingerprint
    ) throws -> WorkspaceTransferClaim? {
        if let scoped = try loadScopedClaim(
            forProfileID: profileID,
            sourceFingerprint: sourceFingerprint
        ) {
            return scoped
        }
        guard let legacy = try loadLegacyClaim(forProfileID: profileID) else {
            return nil
        }
        guard legacy.sourceFingerprint == sourceFingerprint else {
            throw KeychainWorkspaceTransferClaimStoreError.sourceFingerprintConflict(
                existing: legacy.sourceFingerprint,
                requested: sourceFingerprint
            )
        }
        return legacy
    }

    private func loadScopedClaim(
        forProfileID profileID: UUID,
        sourceFingerprint: WorkspaceSnapshotFingerprint
    ) throws -> WorkspaceTransferClaim? {
        try loadClaim(
            query: scopedItemQuery(
                forProfileID: profileID,
                sourceFingerprint: sourceFingerprint
            ),
            profileID: profileID,
            sourceFingerprint: sourceFingerprint
        )
    }

    private func loadLegacyClaim(
        forProfileID profileID: UUID
    ) throws -> WorkspaceTransferClaim? {
        try loadClaim(
            query: legacyItemQuery(forProfileID: profileID),
            profileID: profileID,
            sourceFingerprint: nil
        )
    }

    private func loadClaim(
        query baseQuery: [CFString: Any],
        profileID: UUID,
        sourceFingerprint: WorkspaceSnapshotFingerprint?
    ) throws -> WorkspaceTransferClaim? {
        var query = baseQuery
        query.merge([
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]) { _, new in new }
        var result: CFTypeRef?
        let status = operations.copyMatching(query, result: &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainWorkspaceTransferClaimStoreError.unexpectedStatus(status)
        }
        guard let claim = try? JSONDecoder().decode(
            WorkspaceTransferClaim.self,
            from: data
        ), claim.profileID == profileID,
        sourceFingerprint == nil || claim.sourceFingerprint == sourceFingerprint
        else {
            throw KeychainWorkspaceTransferClaimStoreError.invalidData
        }
        return claim
    }

    private func scopedItemQuery(
        forProfileID profileID: UUID,
        sourceFingerprint: WorkspaceSnapshotFingerprint
    ) -> [CFString: Any] {
        itemQuery(
            account: "v2.\(profileID.uuidString).\(sourceFingerprint.rawValue)"
        )
    }

    private func legacyItemQuery(
        forProfileID profileID: UUID
    ) -> [CFString: Any] {
        itemQuery(account: profileID.uuidString)
    }

    private func itemQuery(account: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }
}

public enum WorkspaceTransferCoordinatorResult: Equatable, Sendable {
    case copiedNewLocalWorkspace(profile: AppleWorkspaceProfile)
    case completedExistingCopy(profile: AppleWorkspaceProfile)
    case alreadyCompleted(profile: AppleWorkspaceProfile)
}

public enum WorkspaceTransferCoordinatorError: Error, Equatable, Sendable {
    case emptyLocalWorkspace
    case startedWithoutCopy
    case copySourceChanged
    case copyClaimedByAnotherTransfer(existing: UUID?, requested: UUID?)
    case copyOwnershipRequiresRepair
    case localOwnershipUnavailable
    case cloudWorkspaceAlreadyExists(WorkspaceContentSummary)
    case cloudWorkspaceExistsRemotely
    case cloudWorkspaceRequiresRepair(WorkspaceContentSummary)
}

@MainActor
public final class WorkspaceTransferCoordinator {
    private let localRepositories: WorkspaceRepositories
    private let cloudRepositories: WorkspaceRepositories
    private let canonicalWorkspaceStore: CanonicalAppleWorkspaceStore
    private let transferClaimStore: any WorkspaceTransferClaimStoring
    private let cloudOccupancyChecker: any WorkspaceCloudOccupancyChecking
    private let fingerprintForSnapshot: (WorkspaceSnapshot) throws -> WorkspaceSnapshotFingerprint
    private let beforeCloudWrite: (() async throws -> Void)?

    init(
        localRepositories: WorkspaceRepositories,
        cloudRepositories: WorkspaceRepositories,
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore
    ) {
        self.localRepositories = localRepositories
        self.cloudRepositories = cloudRepositories
        self.canonicalWorkspaceStore = canonicalWorkspaceStore
        transferClaimStore = KeychainWorkspaceTransferClaimStore()
        cloudOccupancyChecker = CloudKitWorkspaceOccupancyChecker()
        fingerprintForSnapshot = WorkspaceSnapshotFingerprint.init(for:)
        beforeCloudWrite = nil
    }

    public convenience init(
        rootDirectory: URL,
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore =
            CanonicalAppleWorkspaceStore()
    ) throws {
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: rootDirectory)
        )
        try self.init(
            factory: factory,
            canonicalWorkspaceStore: canonicalWorkspaceStore
        )
    }

    convenience init(
        factory: WorkspaceStoreFactory,
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore
    ) throws {
        let localRepositories = WorkspaceRepositories(
            container: try factory.makePersistentContainer(kind: .local)
        )
        let cloudRepositories = WorkspaceRepositories(
            container: try factory.makePersistentContainer(kind: .cloud)
        )
        self.init(
            localRepositories: localRepositories,
            cloudRepositories: cloudRepositories,
            canonicalWorkspaceStore: canonicalWorkspaceStore
        )
    }

    init(
        localRepositories: WorkspaceRepositories,
        cloudRepositories: WorkspaceRepositories,
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore,
        transferClaimStore: any WorkspaceTransferClaimStoring,
        cloudOccupancyChecker: any WorkspaceCloudOccupancyChecking,
        fingerprint: @escaping (WorkspaceSnapshot) throws -> WorkspaceSnapshotFingerprint = WorkspaceSnapshotFingerprint.init(for:),
        beforeCloudWrite: (() async throws -> Void)? = nil
    ) {
        self.localRepositories = localRepositories
        self.cloudRepositories = cloudRepositories
        self.canonicalWorkspaceStore = canonicalWorkspaceStore
        self.transferClaimStore = transferClaimStore
        self.cloudOccupancyChecker = cloudOccupancyChecker
        fingerprintForSnapshot = fingerprint
        self.beforeCloudWrite = beforeCloudWrite
    }

    public func copyLocalWorkspace(
        forExpectedProfileID profileID: UUID
    ) async throws -> WorkspaceTransferCoordinatorResult {
        guard let profile = try await canonicalWorkspaceStore.fetchExistingWorkspace() else {
            throw CanonicalAppleWorkspaceStoreError.canonicalWorkspaceMissing
        }
        guard profile.id == profileID else {
            throw CanonicalAppleWorkspaceStoreError.canonicalProfileMismatch(
                expected: profileID,
                actual: profile.id
            )
        }

        switch profile.transferStatus {
        case .copiedLocalWorkspace:
            return .alreadyCompleted(profile: profile)
        case .startedWithoutCopy:
            throw WorkspaceTransferCoordinatorError.startedWithoutCopy
        case .undecided:
            break
        case .copyingLocalWorkspace:
            guard let canonicalClaimID = profile.transferClaimID else {
                throw WorkspaceTransferCoordinatorError.copyOwnershipRequiresRepair
            }
            guard let canonicalFingerprint = profile.transferSourceFingerprint else {
                throw WorkspaceTransferCoordinatorError.copyOwnershipRequiresRepair
            }
            let localClaim: WorkspaceTransferClaim?
            do {
                localClaim = try transferClaimStore.existingClaim(
                    forProfileID: profileID,
                    sourceFingerprint: canonicalFingerprint
                )
            } catch KeychainWorkspaceTransferClaimStoreError.sourceFingerprintConflict {
                throw WorkspaceTransferCoordinatorError.copyOwnershipRequiresRepair
            } catch KeychainWorkspaceTransferClaimStoreError.invalidData {
                throw WorkspaceTransferCoordinatorError.copyOwnershipRequiresRepair
            } catch {
                throw WorkspaceTransferCoordinatorError.localOwnershipUnavailable
            }
            guard localClaim?.claimID == canonicalClaimID else {
                throw WorkspaceTransferCoordinatorError.copyClaimedByAnotherTransfer(
                    existing: profile.transferClaimID,
                    requested: localClaim?.claimID
                )
            }
        }

        let localSnapshot = try localRepositories.snapshots.read()
        let cloudSnapshot = try cloudRepositories.snapshots.read()
        let localSummary = WorkspaceContentSummary(snapshot: localSnapshot)
        let cloudSummary = WorkspaceContentSummary(snapshot: cloudSnapshot)

        let fingerprint: WorkspaceSnapshotFingerprint
        switch profile.transferStatus {
        case .undecided:
            guard !localSummary.isEmpty else {
                throw WorkspaceTransferCoordinatorError.emptyLocalWorkspace
            }
            guard cloudSummary.isEmpty else {
                throw WorkspaceTransferCoordinatorError.cloudWorkspaceAlreadyExists(cloudSummary)
            }
            try await requireAuthoritativelyEmptyCloudWorkspace()
            fingerprint = try fingerprintForSnapshot(localSnapshot)
            let localClaim: WorkspaceTransferClaim
            do {
                localClaim = try transferClaimStore.claim(
                    forProfileID: profileID,
                    sourceFingerprint: fingerprint
                )
            } catch KeychainWorkspaceTransferClaimStoreError.sourceFingerprintConflict {
                throw WorkspaceTransferCoordinatorError.copySourceChanged
            } catch {
                throw WorkspaceTransferCoordinatorError.localOwnershipUnavailable
            }
            if let completed = try await reserveCopyOrReturnTerminalCompletion(
                sourceFingerprint: fingerprint,
                claimID: localClaim.claimID,
                profileID: profileID
            ) {
                return .alreadyCompleted(profile: completed)
            }
        case .copyingLocalWorkspace:
            guard let claimedFingerprint = profile.transferSourceFingerprint,
                  try sourceMatchesClaim(localSnapshot, stored: claimedFingerprint)
            else {
                throw WorkspaceTransferCoordinatorError.copySourceChanged
            }
            fingerprint = claimedFingerprint
        case .copiedLocalWorkspace, .startedWithoutCopy:
            preconditionFailure("Terminal transfer states are handled before snapshot reads.")
        }

        let claimedSource = try localRepositories.snapshots.read()
        guard try sourceMatchesClaim(claimedSource, stored: fingerprint) else {
            throw WorkspaceTransferCoordinatorError.copySourceChanged
        }

        let claimedCloud = try cloudRepositories.snapshots.read()
        let wroteNewTarget: Bool
        if claimedCloud == claimedSource {
            // A previous process on this owning device completed the target write.
            wroteNewTarget = false
        } else if WorkspaceContentSummary(snapshot: claimedCloud).isEmpty {
            // The canonical `.copyingLocalWorkspace` state is the server-side
            // lease. Ordinary cloud activation must first adopt
            // `.startedWithoutCopy`, so no supported writer can start while
            // this final, full-zone occupancy check is running.
            try await requireAuthoritativelyEmptyCloudWorkspace()
            try await beforeCloudWrite?()
            wroteNewTarget = try writeOrConvergeOnConcurrentClaimedTarget(claimedSource)
        } else {
            throw WorkspaceTransferCoordinatorError.cloudWorkspaceRequiresRepair(
                WorkspaceContentSummary(snapshot: claimedCloud)
            )
        }

        let verifiedCloud = try cloudRepositories.snapshots.read()
        guard verifiedCloud == claimedSource else {
            throw WorkspaceTransferCoordinatorError.cloudWorkspaceRequiresRepair(
                WorkspaceContentSummary(snapshot: verifiedCloud)
            )
        }

        let completed = try await canonicalWorkspaceStore.completeReservedLocalWorkspaceCopy(
            sourceFingerprint: fingerprint,
            claimID: try ownedClaimID(
                forProfileID: profileID,
                sourceFingerprint: fingerprint
            ),
            forProfileID: profileID
        )
        return wroteNewTarget
            ? .copiedNewLocalWorkspace(profile: completed)
            : .completedExistingCopy(profile: completed)
    }

    private func reserveCopyOrReturnTerminalCompletion(
        sourceFingerprint: WorkspaceSnapshotFingerprint,
        claimID: UUID,
        profileID: UUID
    ) async throws -> AppleWorkspaceProfile? {
        do {
            _ = try await canonicalWorkspaceStore.reserveLocalWorkspaceCopy(
                sourceFingerprint: sourceFingerprint,
                claimID: claimID,
                forProfileID: profileID
            )
            return nil
        } catch let originalError as CanonicalAppleWorkspaceStoreError {
            if case let .transferClaimConflict(existing, requested) = originalError {
                throw WorkspaceTransferCoordinatorError.copyClaimedByAnotherTransfer(
                    existing: existing,
                    requested: requested
                )
            }
            guard case .transferDecisionConflict(
                existing: .copiedLocalWorkspace,
                requested: .copyingLocalWorkspace
            ) = originalError else {
                throw originalError
            }
            do {
                guard let current = try await canonicalWorkspaceStore.fetchExistingWorkspace(),
                      current.id == profileID,
                      current.transferStatus == .copiedLocalWorkspace
                else { throw originalError }
                return current
            } catch {
                throw originalError
            }
        }
    }

    private func ownedClaimID(
        forProfileID profileID: UUID,
        sourceFingerprint: WorkspaceSnapshotFingerprint
    ) throws -> UUID {
        let claim: WorkspaceTransferClaim?
        do {
            claim = try transferClaimStore.existingClaim(
                forProfileID: profileID,
                sourceFingerprint: sourceFingerprint
            )
        } catch KeychainWorkspaceTransferClaimStoreError.sourceFingerprintConflict {
            throw WorkspaceTransferCoordinatorError.copyOwnershipRequiresRepair
        } catch KeychainWorkspaceTransferClaimStoreError.invalidData {
            throw WorkspaceTransferCoordinatorError.copyOwnershipRequiresRepair
        } catch {
            throw WorkspaceTransferCoordinatorError.localOwnershipUnavailable
        }
        guard let claimID = claim?.claimID
        else {
            throw WorkspaceTransferCoordinatorError.copyOwnershipRequiresRepair
        }
        return claimID
    }

    private func sourceMatchesClaim(
        _ snapshot: WorkspaceSnapshot,
        stored: WorkspaceSnapshotFingerprint
    ) throws -> Bool {
        if try fingerprintForSnapshot(snapshot) == stored {
            return true
        }
        return try stored.matches(snapshot)
    }

    private func writeOrConvergeOnConcurrentClaimedTarget(
        _ claimedSource: WorkspaceSnapshot
    ) throws -> Bool {
        do {
            try cloudRepositories.snapshotWriter.writeToEmptyWorkspace(claimedSource)
            return true
        } catch let error as WorkspaceSnapshotWriterError {
            let currentCloud = try cloudRepositories.snapshots.read()
            if currentCloud == claimedSource {
                return false
            }
            switch error {
            case .targetNotEmpty:
                throw WorkspaceTransferCoordinatorError.cloudWorkspaceRequiresRepair(
                    WorkspaceContentSummary(snapshot: currentCloud)
                )
            case .targetChangedDuringWrite:
                throw error
            }
        }
    }

    private func requireAuthoritativelyEmptyCloudWorkspace() async throws {
        guard try await cloudOccupancyChecker.currentOccupancy() == .empty else {
            throw WorkspaceTransferCoordinatorError.cloudWorkspaceExistsRemotely
        }
    }
}
