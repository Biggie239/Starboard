import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

@MainActor
struct ActiveWorkspaceProfileTests {
    @Test("opening a local ProfileSession bootstraps a typed system default name")
    func localSessionBootstrapsProfile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyActiveProfileBootstrap-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: directory)
        )

        let session = try ProfileSession(factory: factory)
        let profile = try session.repositories.loadActiveLocalProfile()

        #expect(session.activeKind == .local)
        #expect(profile.kind == .local)
        #expect(profile.name == .systemDefaultLocal)
        #expect(
            profile.presentedDisplayName(localizedSystemDefault: "Local profile") == "Local profile"
        )
        #expect(
            profile.presentedDisplayName(localizedSystemDefault: "Lokales Profil") == "Lokales Profil"
        )
        #expect(profile.imageData == nil)
    }

    @Test("repeating local activation keeps the bootstrapped profile")
    func repeatedLocalActivationKeepsProfile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyActiveProfileRepeat-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: directory)
        )
        let session = try ProfileSession(factory: factory)
        let first = try session.repositories.loadActiveLocalProfile()

        _ = try session.activateLocalWorkspace()
        let second = try session.repositories.loadActiveLocalProfile()

        #expect(first.id == second.id)
        #expect(second.name == .systemDefaultLocal)
    }

    @Test("a personalized local display name survives bootstrap and English presentation")
    func personalizedLocalDisplayNameIsPreserved() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyActiveProfileCustom-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: directory)
        )

        do {
            let session = try ProfileSession(factory: factory)
            #expect(try session.repositories.loadActiveLocalProfile().name == .systemDefaultLocal)
        }

        let container = try factory.makePersistentContainer(kind: .local)
        let context = ModelContext(container)
        let stored = try #require(context.fetch(FetchDescriptor<Profile>()).first)
        stored.displayName = "Mein eigener Workspace"
        stored.usesSystemDefaultDisplayName = false
        try context.save()

        let restarted = try ProfileSession(factory: factory)
        let profile = try restarted.repositories.loadActiveLocalProfile()

        #expect(profile.name == .custom("Mein eigener Workspace"))
        #expect(
            profile.presentedDisplayName(localizedSystemDefault: "Local profile")
                == "Mein eigener Workspace"
        )
    }

    @Test("an intentional custom name matching the German label stays custom in English")
    func intentionalGermanLabelCustomNameStaysCustom() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyActiveProfileIntentional-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: directory)
        )

        do {
            _ = try ProfileSession(factory: factory)
        }

        let container = try factory.makePersistentContainer(kind: .local)
        let context = ModelContext(container)
        let stored = try #require(context.fetch(FetchDescriptor<Profile>()).first)
        stored.displayName = "Lokales Profil"
        stored.usesSystemDefaultDisplayName = false
        try context.save()

        let restarted = try ProfileSession(factory: factory)
        let profile = try restarted.repositories.loadActiveLocalProfile()

        #expect(profile.name == .custom("Lokales Profil"))
        #expect(
            profile.presentedDisplayName(localizedSystemDefault: "Local profile")
                == "Lokales Profil"
        )
    }

    @Test("legacy stores with German bootstrap text adopt the typed system default")
    func legacyGermanBootstrapIsAdoptedAsSystemDefault() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyActiveProfileLegacy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: directory)
        )
        let container = try factory.makePersistentContainer(kind: .local)
        let context = ModelContext(container)
        context.insert(
            Profile(
                kind: .local,
                displayName: "Lokales Profil",
                usesSystemDefaultDisplayName: nil
            )
        )
        try context.save()

        let session = try ProfileSession(factory: factory)
        let profile = try session.repositories.loadActiveLocalProfile()

        #expect(profile.name == .systemDefaultLocal)
        #expect(
            profile.presentedDisplayName(localizedSystemDefault: "Local profile") == "Local profile"
        )
    }

    @Test("the public local profile projection never exposes a technical sentinel")
    func publicProjectionNeverExposesSentinel() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyActiveProfileNoSentinel-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: directory)
        )
        let session = try ProfileSession(factory: factory)
        let profile = try session.repositories.loadActiveLocalProfile()

        #expect(profile.name == .systemDefaultLocal)
        let mirrored = String(describing: profile)
        #expect(!mirrored.contains("boardify.system.localProfile"))
    }

    @Test("M2 composition exposes the local active profile and publishes its Today snapshot")
    func m2CompositionExposesLocalProfileAndSnapshot() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2ActiveProfile-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let composition = try M2AppleProfileLiveComposition(
            rootDirectory: root,
            todaySnapshotStore: TodaySnapshotStore(
                rootDirectory: root.appendingPathComponent("Widget", isDirectory: true)
            ),
            sessionStore: RecordingActiveProfileSessionStore(),
            credentialChecker: StaticActiveProfileCredentialChecker(state: .notFound),
            iCloudChecker: StaticActiveProfileICloudChecker(availability: .available),
            notifier: ActiveProfileAccountChangeNotifier(),
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                gateway: ActiveProfileCanonicalGateway(profile: nil)
            ),
            profileSessionProvider: nil
        )

        let profile = try await composition.loadActiveProfile()
        await composition.todaySnapshotPublisher.publish()

        #expect(profile.kind == .local)
        #expect(profile.name == .systemDefaultLocal)
        #expect(
            profile.presentedDisplayName(localizedSystemDefault: "Local profile") == "Local profile"
        )
        #expect(composition.todaySnapshotStore.read()?.scope == WorkspaceScope(kind: .local, workspaceID: profile.id))
    }

    @Test("M2 composition exposes the Apple profile and its Today snapshot while the cloud workspace is active")
    func m2CompositionExposesAppleProfileWhenCloudActive() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2AppleProfile-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let apple = AppleWorkspaceProfile(
            displayName: "Mein Apple-Workspace",
            imageData: Data([0x01, 0x02]),
            transferStatus: .startedWithoutCopy
        )
        let composition = try M2AppleProfileLiveComposition(
            rootDirectory: root,
            todaySnapshotStore: TodaySnapshotStore(
                rootDirectory: root.appendingPathComponent("Widget", isDirectory: true)
            ),
            sessionStore: RecordingActiveProfileSessionStore(),
            credentialChecker: StaticActiveProfileCredentialChecker(state: .authorized),
            iCloudChecker: StaticActiveProfileICloudChecker(availability: .available),
            notifier: ActiveProfileAccountChangeNotifier(),
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                gateway: ActiveProfileCanonicalGateway(profile: apple)
            ),
            profileSessionProvider: { kind in
                try ModelContainer(
                    for: BoardifySchemaV1_2.schema,
                    configurations: [
                        ModelConfiguration(
                            kind == .local ? "Local" : "Cloud",
                            schema: BoardifySchemaV1_2.schema,
                            isStoredInMemoryOnly: true
                        ),
                    ]
                )
            }
        )

        try composition.sessionStore.save(AppleSession(userIdentifier: "apple-user"))
        composition.controller.selectAppleProfile()
        while composition.profileSession.activeKind != .cloud {
            await Task.yield()
        }

        let profile = try await composition.loadActiveProfile()
        await composition.todaySnapshotPublisher.publish()

        #expect(profile.kind == .apple)
        #expect(profile.id == apple.id)
        #expect(profile.name == .custom("Mein Apple-Workspace"))
        #expect(profile.imageData == Data([0x01, 0x02]))
        #expect(composition.todaySnapshotStore.read()?.scope == WorkspaceScope(kind: .cloud, workspaceID: apple.id))
    }
}

private final class RecordingActiveProfileSessionStore: AppleSessionStoring {
    var savedSession: AppleSession?
    func save(_ session: AppleSession) throws { savedSession = session }
    func loadSession() throws -> AppleSession? { savedSession }
    func removeSession() throws { savedSession = nil }
}

private struct StaticActiveProfileCredentialChecker: AppleCredentialStateChecking {
    let state: AppleCredentialState
    func credentialState(for userIdentifier: String) async -> AppleCredentialState { state }
}

private struct StaticActiveProfileICloudChecker: CloudAccountStatusChecking {
    let availability: DeviceICloudAvailability
    func accountAvailability() async -> DeviceICloudAvailability { availability }
}

@MainActor
private final class ActiveProfileAccountChangeNotifier: AccountChangeNotifying {
    func observeAccountChanges(
        _ callback: @escaping @MainActor @Sendable () -> Void
    ) -> any CancellableObservation {
        ActiveProfileObservation()
    }
}

private final class ActiveProfileObservation: CancellableObservation {
    func cancel() {}
}

private actor ActiveProfileCanonicalGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord?

    init(profile: AppleWorkspaceProfile?) {
        record = profile.map(CanonicalAppleWorkspaceRecord.from)
    }

    func fetchCanonicalRecord() -> CanonicalAppleWorkspaceRecord? {
        record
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
        throw CanonicalAppleWorkspaceGatewayError.other
    }
}
