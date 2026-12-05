import Foundation
import SwiftData
import Testing

@testable import BoardifyCore

@MainActor
struct AppleDataDeletionCompositionTests {
    private let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)

    @Test("deleting leaves a mark in iCloud, no content, and nothing of the Apple profile on the device")
    func deletesEverywhere() async throws {
        let device = try DeletionDevice(cloud: DeletionCloud(profile: profile))
        try await device.waitForCloudWorkspace()
        _ = try device.createCloudProject("Geheim")

        let failure = await device.composition.deleteAppleData(of: profile.id)

        #expect(failure == nil)
        #expect(await device.cloud.gateway.isMarkedDeleted)
        #expect(await device.cloud.gateway.displayName == "")
        #expect(await device.cloud.content.exists == false)
        #expect(device.composition.profileSession.activeKind == .local)
        #expect(device.composition.controller.selection == .local)
        #expect(device.sessionStore.savedSession == nil)
        #expect(device.hasCloudStoreBinding == false)
    }

    @Test("a workspace another device created meanwhile is not deleted in place of the confirmed one")
    func confirmedWorkspaceIsTheOnlyTarget() async throws {
        let cloud = DeletionCloud(profile: profile)
        let device = try DeletionDevice(cloud: cloud)
        try await device.waitForCloudWorkspace()
        let target = try #require(await device.composition.appleDataDeletionTarget())
        #expect(target == profile.id)

        // Another device deletes the workspace and creates a new one before this one confirms.
        let successor = AppleWorkspaceProfile(displayName: "Neu", transferStatus: .startedWithoutCopy)
        await cloud.gateway.replace(with: .from(successor))

        #expect(await device.composition.deleteAppleData(of: target) == .workspaceChanged)
        #expect(await cloud.gateway.profileID == successor.id.uuidString)
        #expect(await cloud.gateway.isMarkedDeleted == false)
        #expect(await cloud.content.exists)
    }

    @Test("a finished sync closes a workspace that was deleted elsewhere")
    func finishedSyncFindsTheDeletion() async throws {
        let cloud = DeletionCloud(profile: profile)
        let device = try DeletionDevice(cloud: cloud)
        try await device.waitForCloudWorkspace()
        await cloud.gateway.markDeleted()

        device.composition.controller.checkForWorkspaceDeletedElsewhere(afterSync: true)
        await device.composition.controller.currentDeletionWatch?.value

        #expect(device.composition.profileSession.activeKind == .local)
        #expect(device.composition.controller.deletedWorkspaceCopy?.workspaceID == profile.id)
    }

    @Test("a running backup keeps the Apple data from being deleted")
    func backupBlocksDeletion() async throws {
        let device = try DeletionDevice(cloud: DeletionCloud(profile: profile))
        try await device.waitForCloudWorkspace()
        #expect(device.composition.profileSession.beginBackup())

        #expect(await device.composition.deleteAppleData(of: profile.id) == .busy)
        #expect(await device.cloud.gateway.isMarkedDeleted == false)
        #expect(await device.cloud.content.exists)
    }

    @Test("a second device closes the deleted workspace, saves its copy and removes it")
    func secondDeviceSavesAndRemovesItsCopy() async throws {
        let cloud = DeletionCloud(profile: profile)
        let second = try DeletionDevice(cloud: cloud)
        try await second.waitForCloudWorkspace()
        _ = try second.createCloudProject("Alter Stand")

        // Another device deletes the Apple data; this one uploads its copy again before it
        // learns of it, as the two-device probe showed.
        await cloud.gateway.markDeleted()
        await cloud.content.restore()
        second.composition.controller.checkForWorkspaceDeletedElsewhere()
        await second.composition.controller.currentDeletionWatch?.value
        await second.composition.controller.currentLeftoverCleanup?.value

        #expect(second.composition.profileSession.activeKind == .local)
        #expect(second.composition.controller.deletedWorkspaceCopy?.workspaceID == profile.id)
        #expect(await cloud.content.exists == false)

        let url = try await second.composition.prepareDeletedWorkspaceCopyExport(appVersion: "1.0")
        let backup = try WorkspaceBackupReader.read(from: url)
        #expect(backup.snapshot.projects.map(\.title) == ["Alter Stand"])
        #expect(backup.manifest.sourceProfileKind == .apple)

        await cloud.content.restore()
        #expect(await second.composition.removeDeletedWorkspaceCopy())
        await second.composition.controller.currentRefreshTask?.value

        #expect(FileManager.default.fileExists(atPath: url.path) == false)
        #expect(second.hasCloudStoreBinding == false)
        #expect(second.composition.controller.deletedWorkspaceCopy == nil)
        #expect(await cloud.content.exists == false)
        #expect(second.sessionStore.savedSession != nil)
        #expect(second.composition.controller.selection == .apple)
    }

    @Test("a copy is offered again after a restart, and nothing of it opens")
    func copyIsFoundAgainAfterRestart() async throws {
        let cloud = DeletionCloud(profile: profile)
        let root = try makeDeletionRoot()
        let first = try DeletionDevice(cloud: cloud, root: root)
        try await first.waitForCloudWorkspace()
        await cloud.gateway.markDeleted()

        let restarted = try DeletionDevice(cloud: cloud, root: root, sessionStore: first.sessionStore)
        await restarted.composition.controller.currentRefreshTask?.value

        #expect(restarted.composition.controller.deletedWorkspaceCopy?.workspaceID == profile.id)
        #expect(restarted.composition.profileSession.activeKind == .local)
        #expect(restarted.composition.controller.isAppleWorkspaceAccessGranted == false)
    }

    @Test("no new workspace is created over a copy that was not saved or removed yet")
    func copyBlocksANewWorkspace() async throws {
        let cloud = DeletionCloud(profile: profile)
        let device = try DeletionDevice(cloud: cloud)
        try await device.waitForCloudWorkspace()
        await cloud.gateway.markDeleted()
        device.composition.controller.refresh()
        await device.composition.controller.currentRefreshTask?.value

        await #expect(throws: AppleWorkspaceSurfaceError.deletedWorkspaceCopyPending) {
            try await device.composition.createAppleWorkspace(displayName: "Neu")
        }
        #expect(await cloud.gateway.isMarkedDeleted)
    }

    @Test("without a copy of deleted data there is nothing to save")
    func exportNeedsACopy() async throws {
        let device = try DeletionDevice(cloud: DeletionCloud(profile: profile))
        try await device.waitForCloudWorkspace()

        await #expect(throws: AppleWorkspaceSurfaceError.deletedWorkspaceCopyMissing) {
            try await device.composition.prepareDeletedWorkspaceCopyExport(appVersion: "1.0")
        }
    }

    @Test("a new workspace after a deletion gets a new id and replaces the mark")
    func newWorkspaceReplacesTheMark() async throws {
        let cloud = DeletionCloud(profile: profile)
        let device = try DeletionDevice(cloud: cloud)
        try await device.waitForCloudWorkspace()
        #expect(await device.composition.deleteAppleData(of: profile.id) == nil)

        try device.composition.completeSignIn(userIdentifier: "apple-user")
        await device.composition.controller.currentRefreshTask?.value
        #expect(device.composition.controller.deletedWorkspaceCopy == nil)
        _ = try await device.composition.createAppleWorkspace(displayName: "Neu")

        #expect(await cloud.gateway.isMarkedDeleted == false)
        #expect(await cloud.gateway.profileID != profile.id.uuidString)
    }

    @Test("the cloud store opens beside iCloud for reading only")
    func detachedCloudStoreIsReadOnly() throws {
        let root = try makeDeletionRoot()
        let factory = WorkspaceStoreFactory(locations: WorkspaceStoreLocations(rootDirectory: root))
        do {
            let writable = try factory.makeTemporaryPersistentContainer(at: factory.locations.url(for: .cloud))
            _ = try BoardRepository(container: writable).createProject(
                title: "Im Speicher",
                details: nil,
                columnTitles: BoardDefaultColumnTitles(first: "Offen", second: "In Arbeit", completion: "Erledigt")
            )
        }

        let detached = try factory.makeDetachedCloudContainer()

        #expect(try WorkspaceSnapshotRepository(container: detached).read().projects.map(\.title) == ["Im Speicher"])
        #expect(detached.configurations.allSatisfy { $0.allowsSave == false && $0.cloudKitContainerIdentifier == nil })
    }
}

/// What every device of one iCloud account sees.
private struct DeletionCloud {
    let gateway: DeletionCloudGateway
    let content = DeletionCloudContent()

    init(profile: AppleWorkspaceProfile) {
        gateway = DeletionCloudGateway(record: .from(profile))
    }
}

@MainActor
private struct DeletionDevice {
    let cloud: DeletionCloud
    let root: URL
    let sessionStore: DeletionSessionStore
    let composition: M2AppleProfileLiveComposition
    private let containers = DeletionContainers()

    init(cloud: DeletionCloud, root: URL? = nil, sessionStore: DeletionSessionStore? = nil) throws {
        self.cloud = cloud
        let root = try root ?? makeDeletionRoot()
        self.root = root
        let sessionStore = sessionStore ?? DeletionSessionStore(savedSession: AppleSession(userIdentifier: "apple-user"))
        self.sessionStore = sessionStore
        composition = try M2AppleProfileLiveComposition(
            rootDirectory: root,
            todaySnapshotStore: TodaySnapshotStore(rootDirectory: root.appendingPathComponent("Widget", isDirectory: true)),
            sessionStore: sessionStore,
            credentialChecker: DeletionCredentialChecker(),
            iCloudChecker: DeletionICloudChecker(),
            notifier: DeletionAccountChangeNotifier(),
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: cloud.gateway),
            profileSessionProvider: containers.open,
            workspaceContent: cloud.content
        )
    }

    var hasCloudStoreBinding: Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("Cloud.store-binding").path)
    }

    func waitForCloudWorkspace() async throws {
        await composition.controller.currentRefreshTask?.value
        try #require(composition.profileSession.activeKind == .cloud)
    }

    func createCloudProject(_ title: String) throws -> BoardGraphValue {
        try composition.profileSession.repositories.board.createProject(
            title: title,
            details: nil,
            columnTitles: BoardDefaultColumnTitles(first: "Offen", second: "In Arbeit", completion: "Erledigt")
        )
    }
}

/// One in-memory store per kind, as the files of one device.
@MainActor
private final class DeletionContainers {
    private var containers: [WorkspaceStoreKind: ModelContainer] = [:]

    func open(kind: WorkspaceStoreKind) throws -> ModelContainer {
        if let existing = containers[kind] { return existing }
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

private func makeDeletionRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

private final class DeletionSessionStore: AppleSessionStoring {
    var savedSession: AppleSession?
    init(savedSession: AppleSession?) { self.savedSession = savedSession }
    func save(_ session: AppleSession) throws { savedSession = session }
    func loadSession() throws -> AppleSession? { savedSession }
    func removeSession() throws { savedSession = nil }
}

private struct DeletionCredentialChecker: AppleCredentialStateChecking {
    func credentialState(for userIdentifier: String) async -> AppleCredentialState { .authorized }
}

private struct DeletionICloudChecker: CloudAccountStatusChecking {
    func accountAvailability() async -> DeviceICloudAvailability { .available }
}

@MainActor
private final class DeletionAccountChangeNotifier: AccountChangeNotifying {
    func observeAccountChanges(_ callback: @escaping @MainActor @Sendable () -> Void) -> any CancellableObservation {
        DeletionObservation()
    }
}

private final class DeletionObservation: CancellableObservation { func cancel() {} }

private actor DeletionCloudContent: AppleWorkspaceContentDeleting {
    private(set) var exists = true
    func restore() { exists = true }
    func deleteContent() async throws { exists = false }
    func hasContent() async throws -> Bool { exists }
}

private actor DeletionCloudGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord?

    init(record: CanonicalAppleWorkspaceRecord?) { self.record = record }

    var isMarkedDeleted: Bool { record?.transferStatus == CanonicalAppleWorkspaceRecordCodec.deletedStatus }
    var displayName: String? { record?.displayName }
    var profileID: String? { record?.profileID }

    func markDeleted() {
        record?.transferStatus = CanonicalAppleWorkspaceRecordCodec.deletedStatus
        record?.displayName = ""
    }

    func replace(with record: CanonicalAppleWorkspaceRecord) { self.record = record }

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
        guard var current = record,
              current.profileID == expectedProfileID.uuidString,
              current.transferStatus == expectedStatus.rawValue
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

    func markCanonicalRecordDeleted(expectedProfileID: UUID, modifiedAt: Date) async throws -> CanonicalAppleWorkspaceRecord {
        guard var current = record, current.profileID == expectedProfileID.uuidString else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        current.transferStatus = CanonicalAppleWorkspaceRecordCodec.deletedStatus
        current.displayName = ""
        current.imageData = nil
        current.transferSourceFingerprint = nil
        current.transferClaimID = nil
        current.modifiedAt = modifiedAt
        record = current
        return current
    }

    func replaceDeletedCanonicalRecord(
        expectedDeletedProfileID: UUID,
        with replacement: CanonicalAppleWorkspaceRecord
    ) async throws -> CanonicalAppleWorkspaceRecord {
        guard isMarkedDeleted, record?.profileID == expectedDeletedProfileID.uuidString else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        record = replacement
        return replacement
    }
}
