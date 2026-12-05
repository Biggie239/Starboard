import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import BoardifyCore

@MainActor
struct ProfileEditCompositionTests {
    @Test("local composition update renames the active profile")
    func localRename() async throws {
        let harness = try await ProfileEditHarness(gateway: ProfileEditCanonicalGateway(profile: nil))

        let updated = try await harness.composition.updateActiveProfile(
            displayName: "  Lokal Neu  ",
            imageData: nil
        )

        #expect(updated.kind == .local)
        #expect(updated.name == .custom("Lokal Neu"))
        #expect(try await harness.composition.loadActiveProfile() == updated)
    }

    @Test("local composition reset restores the system default name")
    func localResetToSystemDefault() async throws {
        let harness = try await ProfileEditHarness(gateway: ProfileEditCanonicalGateway(profile: nil))
        _ = try await harness.composition.updateActiveProfile(
            displayName: "Custom",
            imageData: try makeSolidJPEGForProfileEdit(dimension: 24)
        )

        let reset = try await harness.composition.resetActiveLocalDisplayNameToSystemDefault()
        #expect(reset.name == .systemDefaultLocal)
        #expect(reset.imageData != nil)
    }

    @Test("local composition rejects an empty display name for a custom-named profile")
    func localEmptyNameRejectedForCustomName() async throws {
        let harness = try await ProfileEditHarness(gateway: ProfileEditCanonicalGateway(profile: nil))
        _ = try await harness.composition.updateActiveProfile(
            displayName: "Custom",
            imageData: nil
        )

        await #expect(throws: ProfileEditError.emptyDisplayName) {
            _ = try await harness.composition.updateActiveProfile(
                displayName: "\n\t",
                imageData: nil
            )
        }
    }

    @Test("local composition allows image-only update while using the system default name")
    func localImageOnlyWithSystemDefault() async throws {
        let harness = try await ProfileEditHarness(gateway: ProfileEditCanonicalGateway(profile: nil))
        let image = try makeSolidJPEGForProfileEdit(dimension: 24)

        let updated = try await harness.composition.updateActiveProfile(
            displayName: "   ",
            imageData: image
        )

        #expect(updated.name == .systemDefaultLocal)
        #expect(updated.imageData != nil)
    }

    @Test("apple composition update renames when ready and cloud-active")
    func appleRename() async throws {
        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .startedWithoutCopy
        )
        let gateway = ProfileEditCanonicalGateway(profile: profile)
        let harness = try await ProfileEditHarness(gateway: gateway, hasAppleSession: true)

        while harness.composition.profileSession.activeKind != .cloud {
            await Task.yield()
        }
        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let updated = try await harness.composition.updateActiveProfile(
            displayName: "  Apple Neu  ",
            imageData: nil
        )
        #expect(updated.kind == .apple)
        #expect(updated.name == .custom("Apple Neu"))
        #expect(updated.id == profile.id)
    }

    @Test("apple composition blocks edits while a local copy is in progress")
    func appleBlocksDuringCopy() async throws {
        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .startedWithoutCopy
        )
        let gateway = ProfileEditCanonicalGateway(profile: profile)
        let harness = try await ProfileEditHarness(gateway: gateway, hasAppleSession: true)

        while harness.composition.profileSession.activeKind != .cloud {
            await Task.yield()
        }
        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let fingerprint = WorkspaceSnapshotFingerprint(
            rawValue: "v1:" + String(repeating: "a", count: 64)
        )!
        await gateway.forceTransferStatus(
            .copyingLocalWorkspace,
            fingerprint: fingerprint,
            claimID: UUID()
        )

        await #expect(throws: ProfileEditError.transferInProgress) {
            _ = try await harness.composition.updateActiveProfile(
                displayName: "Während Kopie",
                imageData: nil
            )
        }
    }

    @Test("apple composition maps a conditional-save conflict without accepting the draft write")
    func appleMapsServerRecordChanged() async throws {
        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .startedWithoutCopy
        )
        let gateway = ProfileEditCanonicalGateway(profile: profile, metadataUpdateError: .serverRecordChanged)
        let harness = try await ProfileEditHarness(gateway: gateway, hasAppleSession: true)

        while harness.composition.profileSession.activeKind != .cloud {
            await Task.yield()
        }
        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        await #expect(throws: ProfileEditError.updateOutcomeUnknown) {
            _ = try await harness.composition.updateActiveProfile(
                displayName: "Entwurf behalten",
                imageData: nil
            )
        }

        let still = try await harness.composition.canonicalWorkspaceStore.fetchExistingWorkspace()
        #expect(still?.displayName == "Apple")
    }

    @Test("apple composition converges after responseLost when the edit persisted")
    func appleConvergesAfterResponseLost() async throws {
        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .startedWithoutCopy
        )
        let gateway = ProfileEditCanonicalGateway(
            profile: profile,
            metadataUpdateError: .responseLost,
            recordAfterMetadataError: CanonicalAppleWorkspaceRecord.from(
                AppleWorkspaceProfile(
                    id: profile.id,
                    displayName: "Gespeichert",
                    transferStatus: .startedWithoutCopy,
                    createdAt: profile.createdAt,
                    modifiedAt: profile.modifiedAt.addingTimeInterval(60)
                )
            )
        )
        let harness = try await ProfileEditHarness(gateway: gateway, hasAppleSession: true)

        while harness.composition.profileSession.activeKind != .cloud {
            await Task.yield()
        }
        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let updated = try await harness.composition.updateActiveProfile(
            displayName: "Gespeichert",
            imageData: nil
        )
        #expect(updated.name == .custom("Gespeichert"))
    }
}

@MainActor
private final class ProfileEditHarness {
    let composition: M2AppleProfileLiveComposition

    init(
        gateway: ProfileEditCanonicalGateway,
        hasAppleSession: Bool = false
    ) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyProfileEdit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let sessionStore = RecordingProfileEditSessionStore()
        if hasAppleSession {
            try sessionStore.save(AppleSession(userIdentifier: "profile-edit-user"))
        }

        composition = try M2AppleProfileLiveComposition(
            rootDirectory: root,
            todaySnapshotStore: TodaySnapshotStore(
                rootDirectory: root.appendingPathComponent("Widget", isDirectory: true)
            ),
            sessionStore: sessionStore,
            credentialChecker: StaticProfileEditCredentialChecker(
                state: hasAppleSession ? .authorized : .notFound
            ),
            iCloudChecker: StaticProfileEditICloudChecker(availability: .available),
            notifier: ProfileEditAccountChangeNotifier(),
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            profileSessionProvider: { kind in
                try ModelContainer(
                    for: BoardifySchemaV1_2.schema,
                    configurations: [
                        ModelConfiguration(
                            kind == .local ? "Local-\(UUID().uuidString)" : "Cloud-\(UUID().uuidString)",
                            schema: BoardifySchemaV1_2.schema,
                            isStoredInMemoryOnly: true
                        ),
                    ]
                )
            }
        )
    }
}

private final class RecordingProfileEditSessionStore: AppleSessionStoring {
    var savedSession: AppleSession?
    func save(_ session: AppleSession) throws { savedSession = session }
    func loadSession() throws -> AppleSession? { savedSession }
    func removeSession() throws { savedSession = nil }
}

private struct StaticProfileEditCredentialChecker: AppleCredentialStateChecking {
    let state: AppleCredentialState
    func credentialState(for userIdentifier: String) async -> AppleCredentialState { state }
}

private struct StaticProfileEditICloudChecker: CloudAccountStatusChecking {
    let availability: DeviceICloudAvailability
    func accountAvailability() async -> DeviceICloudAvailability { availability }
}

@MainActor
private final class ProfileEditAccountChangeNotifier: AccountChangeNotifying {
    func observeAccountChanges(
        _ callback: @escaping @MainActor @Sendable () -> Void
    ) -> any CancellableObservation {
        ProfileEditObservation()
    }
}

private final class ProfileEditObservation: CancellableObservation {
    func cancel() {}
}

private actor ProfileEditCanonicalGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord?
    private let metadataUpdateError: CanonicalAppleWorkspaceGatewayError?
    private let recordAfterMetadataError: CanonicalAppleWorkspaceRecord?

    init(
        profile: AppleWorkspaceProfile?,
        metadataUpdateError: CanonicalAppleWorkspaceGatewayError? = nil,
        recordAfterMetadataError: CanonicalAppleWorkspaceRecord? = nil
    ) {
        record = profile.map(CanonicalAppleWorkspaceRecord.from)
        self.metadataUpdateError = metadataUpdateError
        self.recordAfterMetadataError = recordAfterMetadataError
    }

    func forceTransferStatus(
        _ status: ProfileTransferStatus,
        fingerprint: WorkspaceSnapshotFingerprint?,
        claimID: UUID?
    ) {
        guard var current = record else { return }
        current.transferStatus = status.rawValue
        current.transferSourceFingerprint = fingerprint?.rawValue
        current.transferClaimID = claimID?.uuidString
        record = current
    }

    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord? {
        record
    }

    func saveCanonicalRecord(
        _ record: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) async throws -> CanonicalAppleWorkspaceRecord {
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

    func updateCanonicalProfileMetadata(
        expectedProfileID: UUID,
        expectedTransferStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        displayName: String,
        imageData: Data?,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord {
        if let metadataUpdateError {
            if let recordAfterMetadataError {
                record = recordAfterMetadataError
            }
            throw metadataUpdateError
        }
        guard var current = record,
              current.profileID == expectedProfileID.uuidString,
              current.transferStatus == expectedTransferStatus.rawValue,
              current.transferSourceFingerprint == expectedFingerprint?.rawValue,
              current.transferClaimID == expectedClaimID?.uuidString,
              expectedTransferStatus != .copyingLocalWorkspace
        else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        current.displayName = displayName
        current.imageData = imageData
        current.modifiedAt = max(modifiedAt, current.modifiedAt)
        record = current
        return current
    }
}

private func makeSolidJPEGForProfileEdit(dimension: Int) throws -> Data {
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
    context.setFillColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1)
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
