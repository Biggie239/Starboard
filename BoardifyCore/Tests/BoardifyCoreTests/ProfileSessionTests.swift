import Foundation
import Observation
import SwiftData
import Testing
@testable import BoardifyCore

private let sessionFingerprint = WorkspaceSnapshotFingerprint(
    rawValue: "v1:" + String(repeating: "0", count: 64)
)!

struct ProfileSessionTests {
    @Test("the production initializer opens the local store by default")
    @MainActor
    func productionInitializerDefaultsToLocal() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyProfileSessionProduction-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: directory)
        )

        let session = try ProfileSession(factory: factory)

        #expect(session.activeKind == .local)
        #expect(FileManager.default.fileExists(atPath: factory.locations.url(for: .local).path))
    }

    @Test("a session starts locally and exposes a repository bundle")
    @MainActor
    func startsWithLocalWorkspace() throws {
        let provider = SessionStoreProvider()

        let session = try ProfileSession(provider: provider.open)

        #expect(session.activeKind == .local)
        #expect(provider.openedKinds == [.local])
        try session.repositories.projectTasks.insert(makeSessionGraph(title: "Lokal"))
    }

    @Test("the selected initial workspace is opened exactly once")
    @MainActor
    func startsWithRequestedWorkspace() throws {
        let provider = SessionStoreProvider()

        let session = try ProfileSession(initialKind: .cloud, provider: provider.open)

        #expect(session.activeKind == .cloud)
        #expect(provider.openedKinds == [.cloud])
    }

    @Test("activating the already active workspace does not reopen or replace repositories")
    @MainActor
    func activationOfActiveWorkspaceIsIdempotent() throws {
        let provider = SessionStoreProvider()
        let session = try ProfileSession(provider: provider.open)
        let originalRepositories = session.repositories

        let didChange = try session.activateLocalWorkspace()

        #expect(didChange == false)
        #expect(provider.openedKinds == [.local])
        #expect(session.repositories === originalRepositories)
    }

    @Test("switching workspaces opens a new repository bundle")
    @MainActor
    func switchBuildsAndPublishesNewRepositories() async throws {
        let provider = SessionStoreProvider()
        let session = try ProfileSession(provider: provider.open)
        let localRepositories = session.repositories
        let profile = AppleWorkspaceProfile(displayName: "Apple")

        let didChange = try await session.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                gateway: SessionCanonicalGateway(profile: profile)
            )
        )

        #expect(didChange)
        #expect(session.activeKind == .cloud)
        #expect(provider.openedKinds == [.local, .cloud])
        #expect(session.repositories !== localRepositories)
    }

    @Test("a transfer lock blocks board writes through session repositories after a store switch")
    @MainActor
    func transferLockBlocksBoardWritesThroughSession() async throws {
        let provider = SessionStoreProvider()
        let availability = DynamicBoardMutationAvailability(current: .transferInProgress)
        let session = try ProfileSession(
            provider: provider.open,
            boardMutationAvailability: availability
        )
        let titles = BoardDefaultColumnTitles(first: "Offen", second: "In Arbeit", completion: "Erledigt")

        #expect(throws: BoardRepositoryError.transferInProgress) {
            try session.repositories.board.createProject(title: "Projekt", details: nil, columnTitles: titles)
        }

        let profile = AppleWorkspaceProfile(displayName: "Apple")
        _ = try await session.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                gateway: SessionCanonicalGateway(profile: profile)
            )
        )

        #expect(throws: BoardRepositoryError.transferInProgress) {
            try session.repositories.board.createProject(title: "Projekt", details: nil, columnTitles: titles)
        }
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try session.repositories.board.bootstrapDefaultColumns(
                projectID: UUID(),
                titles: titles
            )
        }
    }

    @Test("switching workspaces invalidates observers of the published session state")
    @MainActor
    func switchNotifiesObservers() async throws {
        let provider = SessionStoreProvider()
        let session = try ProfileSession(provider: provider.open)
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let didObserveChange = ObservationFlag()
        withObservationTracking {
            _ = session.activeKind
            _ = session.repositories
        } onChange: {
            didObserveChange.recordChange()
        }

        try await session.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                gateway: SessionCanonicalGateway(profile: profile)
            )
        )

        #expect(didObserveChange.value)
    }

    @Test("a failed switch preserves the active workspace and error identity")
    @MainActor
    func failedSwitchPreservesStateAndError() async throws {
        let provider = SessionStoreProvider()
        let session = try ProfileSession(provider: provider.open)
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let originalRepositories = session.repositories
        let failure = SessionOpenFailure()
        provider.failureForCloud = failure

        var receivedError: Error?
        do {
            try await session.activateCloudWorkspaceWithoutCopy(
                forProfileID: profile.id,
                canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                    gateway: SessionCanonicalGateway(profile: profile)
                )
            )
            Issue.record("Expected the cloud store opening to fail")
        } catch {
            receivedError = error
        }

        #expect(session.activeKind == .local)
        #expect(session.repositories === originalRepositories)
        #expect((receivedError as? SessionOpenFailure) === failure)
    }

    @Test("cloud activation without a copy wins the canonical lease before publishing writers")
    @MainActor
    func cloudActivationWithoutCopyRequiresCanonicalLease() async throws {
        let provider = SessionStoreProvider()
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gateway = SessionCanonicalGateway(profile: profile)
        let session = try ProfileSession(provider: provider.open)

        let didChange = try await session.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway)
        )

        #expect(didChange)
        #expect(session.activeKind == .cloud)
        #expect(provider.openedKinds == [.local, .cloud])
        #expect(await gateway.currentStatus() == .startedWithoutCopy)
    }

    @Test("an active copy lease blocks cloud writers from being published")
    @MainActor
    func copyingLeaseBlocksOrdinaryCloudActivation() async throws {
        let provider = SessionStoreProvider()
        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .copyingLocalWorkspace,
            transferSourceFingerprint: sessionFingerprint,
            transferClaimID: UUID()
        )
        let session = try ProfileSession(provider: provider.open)
        let originalRepositories = session.repositories

        await #expect(throws: CanonicalAppleWorkspaceStoreError.transferDecisionConflict(
            existing: .copyingLocalWorkspace,
            requested: .startedWithoutCopy
        )) {
            _ = try await session.activateCloudWorkspaceWithoutCopy(
                forProfileID: profile.id,
                canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                    gateway: SessionCanonicalGateway(profile: profile)
                )
            )
        }

        #expect(session.activeKind == .local)
        #expect(session.repositories === originalRepositories)
        #expect(provider.openedKinds == [.local])
    }

    @Test("a completed copy authorizes publishing the cloud repositories")
    @MainActor
    func completedCopyAuthorizesCloudActivation() async throws {
        let provider = SessionStoreProvider()
        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .copiedLocalWorkspace,
            transferSourceFingerprint: sessionFingerprint
        )
        let session = try ProfileSession(provider: provider.open)

        let didChange = try await session.activateCloudWorkspaceAfterCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                gateway: SessionCanonicalGateway(profile: profile)
            )
        )

        #expect(didChange)
        #expect(session.activeKind == .cloud)
        #expect(provider.openedKinds == [.local, .cloud])
    }

    @Test("an incomplete copy never publishes cloud writers")
    @MainActor
    func incompleteCopyCannotActivateCloudWorkspace() async throws {
        let provider = SessionStoreProvider()
        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .copyingLocalWorkspace,
            transferSourceFingerprint: sessionFingerprint,
            transferClaimID: UUID()
        )
        let session = try ProfileSession(provider: provider.open)

        await #expect(throws: CanonicalAppleWorkspaceStoreError.transferDecisionConflict(
            existing: .copyingLocalWorkspace,
            requested: .copiedLocalWorkspace
        )) {
            _ = try await session.activateCloudWorkspaceAfterCopy(
                forProfileID: profile.id,
                canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                    gateway: SessionCanonicalGateway(profile: profile)
                )
            )
        }

        #expect(session.activeKind == .local)
        #expect(provider.openedKinds == [.local])
    }

    @Test("a newer local activation invalidates an in-flight cloud lease")
    @MainActor
    func localActivationSupersedesPendingCloudActivation() async throws {
        let provider = SessionStoreProvider()
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let gate = SessionUpdateGate()
        let gateway = SessionCanonicalGateway(
            profile: profile,
            updateGate: gate
        )
        let session = try ProfileSession(provider: provider.open)
        let originalRepositories = session.repositories

        let activation = Task { @MainActor in
            try await session.activateCloudWorkspaceWithoutCopy(
                forProfileID: profile.id,
                canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                    gateway: gateway
                )
            )
        }
        await gate.waitUntilEntered()
        #expect(try session.activateLocalWorkspace() == false)
        await gate.release()

        await #expect(throws: ProfileSessionError.cloudActivationSuperseded) {
            _ = try await activation.value
        }
        #expect(session.activeKind == .local)
        #expect(session.repositories === originalRepositories)
        #expect(provider.openedKinds == [.local])
    }

    @Test("local and cloud data remain isolated through switches and a session restart")
    @MainActor
    func persistentStoresRemainIsolatedAfterRestart() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyProfileSessionTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: directory)
        )
        let local = makeSessionGraph(title: "Nur lokal")
        let cloud = makeSessionGraph(title: "Nur Cloud")
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let canonicalWorkspaceStore = CanonicalAppleWorkspaceStore(
            gateway: SessionCanonicalGateway(profile: profile)
        )

        try await populateAndVerifyPersistentStores(
            factory: factory,
            localGraph: local,
            cloudGraph: cloud,
            profileID: profile.id,
            canonicalWorkspaceStore: canonicalWorkspaceStore
        )

        let restartedProvider = PersistentSessionStoreProvider(factory: factory)
        let restartedSession = try ProfileSession(provider: restartedProvider.open)
        #expect(restartedSession.activeKind == .local)
        #expect(try restartedSession.repositories.projectTasks.fetchGraph(projectID: local.project.id) == local)
        #expect(try restartedSession.repositories.projectTasks.fetchGraph(projectID: cloud.project.id) == nil)
        #expect(try await restartedSession.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: canonicalWorkspaceStore
        ))
        #expect(try restartedSession.repositories.projectTasks.fetchGraph(projectID: cloud.project.id) == cloud)
        #expect(try restartedSession.repositories.projectTasks.fetchGraph(projectID: local.project.id) == nil)
    }
}

@MainActor
private func populateAndVerifyPersistentStores(
    factory: WorkspaceStoreFactory,
    localGraph: ProjectTaskGraphValue,
    cloudGraph: ProjectTaskGraphValue,
    profileID: UUID,
    canonicalWorkspaceStore: CanonicalAppleWorkspaceStore
) async throws {
    let provider = PersistentSessionStoreProvider(factory: factory)
    let session = try ProfileSession(provider: provider.open)
    try session.repositories.projectTasks.insert(localGraph)
    #expect(try await session.activateCloudWorkspaceWithoutCopy(
        forProfileID: profileID,
        canonicalWorkspaceStore: canonicalWorkspaceStore
    ))
    try session.repositories.projectTasks.insert(cloudGraph)
    #expect(try session.activateLocalWorkspace())
    #expect(try session.repositories.projectTasks.fetchGraph(projectID: localGraph.project.id) == localGraph)
    #expect(try session.repositories.projectTasks.fetchGraph(projectID: cloudGraph.project.id) == nil)
}

@MainActor
private final class SessionStoreProvider {
    private let factory: WorkspaceStoreFactory
    var openedKinds: [WorkspaceStoreKind] = []
    var failureForCloud: SessionOpenFailure?

    init() {
        factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: FileManager.default.temporaryDirectory)
        )
    }

    func open(kind: WorkspaceStoreKind) throws -> ModelContainer {
        openedKinds.append(kind)
        if kind == .cloud, let failureForCloud {
            throw failureForCloud
        }
        return try factory.makeInMemoryContainer()
    }
}

@MainActor
private final class PersistentSessionStoreProvider {
    private let factory: WorkspaceStoreFactory

    init(factory: WorkspaceStoreFactory) {
        self.factory = factory
    }

    func open(kind: WorkspaceStoreKind) throws -> ModelContainer {
        try factory.makeTemporaryPersistentContainer(at: factory.locations.url(for: kind))
    }
}

private final class SessionOpenFailure: Error {}

private actor SessionCanonicalGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord
    private let updateGate: SessionUpdateGate?

    init(
        profile: AppleWorkspaceProfile,
        updateGate: SessionUpdateGate? = nil
    ) {
        record = .from(profile)
        self.updateGate = updateGate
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
        if let updateGate {
            await updateGate.pause()
        }
        guard record.profileID == expectedProfileID.uuidString,
              record.transferStatus == expectedStatus.rawValue,
              record.transferSourceFingerprint == expectedFingerprint?.rawValue,
              record.transferClaimID == expectedClaimID?.uuidString
        else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        record.transferStatus = newStatus.rawValue
        record.transferSourceFingerprint = transferSourceFingerprint?.rawValue
        record.transferClaimID = transferClaimID?.uuidString
        record.modifiedAt = modifiedAt
        return record
    }

    func currentStatus() -> ProfileTransferStatus? {
        ProfileTransferStatus(rawValue: record.transferStatus)
    }
}

private actor SessionUpdateGate {
    private var entered = false
    private var continuation: CheckedContinuation<Void, Never>?

    func pause() async {
        entered = true
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilEntered() async {
        while !entered {
            await Task.yield()
        }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

private final class ObservationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var didChange = false

    var value: Bool {
        lock.withLock { didChange }
    }

    func recordChange() {
        lock.withLock { didChange = true }
    }
}

private func makeSessionGraph(title: String) -> ProjectTaskGraphValue {
    let project = ProjectValue(
        id: UUID(), title: title, details: nil, sortOrder: 1, isArchived: false,
        createdAt: Date(timeIntervalSince1970: 100),
        modifiedAt: Date(timeIntervalSince1970: 200)
    )
    return ProjectTaskGraphValue(project: project, tasks: [])
}
