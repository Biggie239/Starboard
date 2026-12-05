import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

@MainActor
struct M2AppleWorkspaceSurfaceCompositionTests {
    @Test("appleReady without a canonical workspace asks the surface to create one")
    func evaluateOffersCreateWhenCanonicalMissing() async throws {
        let harness = try await SurfaceHarness(profile: nil, seedLocalProject: false)

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let prompt = try await harness.composition.evaluateWorkspaceSurfacePrompt()
        #expect(prompt == .createWorkspace)
        #expect(harness.composition.profileSession.activeKind == .local)
    }

    @Test("create stays available when cloud open would fail before a workspace exists")
    func evaluateOffersCreateWithoutOpeningCloud() async throws {
        let harness = try await SurfaceHarness(
            profile: nil,
            seedLocalProject: false,
            cloudFailuresBeforeSuccess: 1
        )

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let prompt = try await harness.composition.evaluateWorkspaceSurfacePrompt()
        #expect(prompt == .createWorkspace)
        #expect(harness.cloudOpenAttempts == 0)
        #expect(harness.remainingCloudFailures == 1)
    }

    @Test("creating an Apple workspace with empty local content opens cloud without a transfer dialog")
    func createEmptyLocalOpensCloudAutomatically() async throws {
        let harness = try await SurfaceHarness(profile: nil, seedLocalProject: false)

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let prompt = try await harness.composition.createAppleWorkspace(displayName: "Apple-Profil")

        #expect(prompt == .none)
        #expect(harness.composition.profileSession.activeKind == .cloud)
        let profile = try await harness.composition.canonicalWorkspaceStore.fetchExistingWorkspace()
        #expect(profile?.transferStatus == .startedWithoutCopy)
        #expect(profile?.displayName == "Apple-Profil")
    }

    @Test("create keeps a retry when cloud fails before the empty workspace can be adopted")
    func createWithCloudFailureOffersEmptyWorkspaceRetry() async throws {
        let harness = try await SurfaceHarness(
            profile: nil,
            seedLocalProject: false,
            cloudFailuresBeforeSuccess: 1
        )

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let prompt = try await harness.composition.createAppleWorkspace(displayName: "Apple-Profil")
        #expect(prompt == .retryInitialEmptyWorkspace)
        #expect(harness.composition.profileSession.activeKind == .local)
        let undecided = try await harness.composition.canonicalWorkspaceStore.fetchExistingWorkspace()
        #expect(undecided?.transferStatus == .undecided)

        let adopted = try await harness.composition.retryInitialEmptyAppleWorkspace()
        #expect(adopted.transferStatus == .startedWithoutCopy)
        #expect(harness.composition.profileSession.activeKind == .cloud)
        #expect(try await harness.composition.evaluateWorkspaceSurfacePrompt() == .none)
    }

    @Test("create with local content keeps a preflight retry when cloud fails")
    func createWithLocalContentCloudFailureOffersPreflightRetry() async throws {
        let harness = try await SurfaceHarness(
            profile: nil,
            seedLocalProject: true,
            cloudFailuresBeforeSuccess: 1
        )

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let prompt = try await harness.composition.createAppleWorkspace(displayName: "Apple-Profil")
        #expect(prompt == .retryTransferPreflight(localItemCount: 1))
        #expect(harness.composition.profileSession.activeKind == .local)
        let undecided = try await harness.composition.canonicalWorkspaceStore.fetchExistingWorkspace()
        #expect(undecided?.transferStatus == .undecided)
        #expect(try harness.localProjectCount() == 1)

        let recovered = try await harness.composition.retryTransferPreflight()
        #expect(recovered == .offerFirstTransfer(localItemCount: 1))
        #expect(harness.composition.profileSession.activeKind == .local)
        let stillUndecided = try await harness.composition.canonicalWorkspaceStore.fetchExistingWorkspace()
        #expect(stillUndecided?.id == undecided?.id)
        #expect(stillUndecided?.transferStatus == .undecided)
        #expect(try harness.localProjectCount() == 1)
    }

    @Test("copying with an emptied local source keeps a preflight retry when cloud fails")
    func copyingEmptyLocalCloudFailureOffersPreflightRetry() async throws {
        let fingerprint = WorkspaceSnapshotFingerprint(
            rawValue: "v1:" + String(repeating: "c", count: 64)
        )!
        let claimID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let profile = AppleWorkspaceProfile(
            displayName: "Apple-Profil",
            transferStatus: .copyingLocalWorkspace,
            transferSourceFingerprint: fingerprint,
            transferClaimID: claimID
        )
        let harness = try await SurfaceHarness(
            profile: profile,
            seedLocalProject: false,
            cloudFailuresBeforeSuccess: 1
        )

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let prompt = try await harness.composition.evaluateWorkspaceSurfacePrompt()
        #expect(prompt == .retryTransferPreflight(localItemCount: 0))
        #expect(harness.composition.profileSession.activeKind == .local)
        #expect(await harness.canonicalTransferUpdateCount() == 0)

        let recovered = try await harness.composition.retryTransferPreflight()
        #expect(recovered == .copySourceChanged)
        #expect(harness.composition.profileSession.activeKind == .local)

        let stillCopying = try await harness.composition.canonicalWorkspaceStore.fetchExistingWorkspace()
        #expect(stillCopying?.transferStatus == .copyingLocalWorkspace)
        #expect(stillCopying?.transferClaimID == claimID)
        #expect(stillCopying?.transferSourceFingerprint == fingerprint)
        #expect(await harness.canonicalTransferUpdateCount() == 0)
        #expect(try harness.localProjectCount() == 0)
    }

    @Test("a copying Apple workspace locks board mutations on the active session")
    func copyingWorkspaceLocksBoardMutations() async throws {
        let fingerprint = WorkspaceSnapshotFingerprint(
            rawValue: "v1:" + String(repeating: "d", count: 64)
        )!
        let claimID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
        let profile = AppleWorkspaceProfile(
            displayName: "Apple-Profil",
            transferStatus: .copyingLocalWorkspace,
            transferSourceFingerprint: fingerprint,
            transferClaimID: claimID
        )
        let harness = try await SurfaceHarness(profile: profile, seedLocalProject: true)

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        _ = try await harness.composition.evaluateWorkspaceSurfacePrompt()
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try harness.composition.profileSession.repositories.board.createProject(
                title: "Projekt",
                details: nil,
                columnTitles: BoardDefaultColumnTitles(
                    first: "Offen",
                    second: "In Arbeit",
                    completion: "Erledigt"
                )
            )
        }
        #expect(try harness.localProjectCount() == 1)
    }

    @Test("creating an Apple workspace with local content offers the first-transfer choice")
    func createWithLocalContentOffersTransfer() async throws {
        let harness = try await SurfaceHarness(profile: nil, seedLocalProject: true)

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let prompt = try await harness.composition.createAppleWorkspace(displayName: "Apple-Profil")

        #expect(prompt == .offerFirstTransfer(localItemCount: 1))
        #expect(harness.composition.profileSession.activeKind == .local)
        let profile = try await harness.composition.canonicalWorkspaceStore.fetchExistingWorkspace()
        #expect(profile?.transferStatus == .undecided)
    }

    @Test("starting without copy activates the Apple workspace and keeps the local original")
    func startWithoutCopyOpensCloud() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple-Profil", transferStatus: .undecided)
        let harness = try await SurfaceHarness(profile: profile, seedLocalProject: true)

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let adopted = try await harness.composition.startAppleWorkspaceWithoutCopy()

        #expect(adopted.transferStatus == .startedWithoutCopy)
        #expect(harness.composition.profileSession.activeKind == .cloud)
        #expect(try harness.localProjectCount() == 1)
    }

    @Test("starting without copy remembers the Apple workspace for a start without a connection")
    func startWithoutCopyRemembersWorkspace() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple-Profil", transferStatus: .undecided)
        let harness = try await SurfaceHarness(profile: profile, seedLocalProject: true)

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let adopted = try await harness.composition.startAppleWorkspaceWithoutCopy()

        #expect(try harness.composition.sessionStore.loadSession()?.openedWorkspaceID == adopted.id)
    }

    @Test("a failed cloud open after startedWithoutCopy keeps a reopen action")
    func failedOpenAfterStartedWithoutCopyOffersReopen() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple-Profil", transferStatus: .undecided)
        let harness = try await SurfaceHarness(
            profile: profile,
            seedLocalProject: true,
            cloudFailuresBeforeSuccess: 1
        )

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        await #expect(throws: SurfaceCloudActivationError.self) {
            _ = try await harness.composition.startAppleWorkspaceWithoutCopy()
        }

        #expect(harness.composition.profileSession.activeKind == .local)
        let status = try await harness.composition.canonicalWorkspaceStore.fetchExistingWorkspace()
        #expect(status?.transferStatus == .startedWithoutCopy)
        #expect(try await harness.composition.evaluateWorkspaceSurfacePrompt() == .openConfirmedAppleWorkspace)

        let reopened = try await harness.composition.openConfirmedAppleWorkspace()
        #expect(reopened.transferStatus == .startedWithoutCopy)
        #expect(harness.composition.profileSession.activeKind == .cloud)
        #expect(try await harness.composition.evaluateWorkspaceSurfacePrompt() == .none)
        #expect(try harness.localProjectCount() == 1)
    }

    @Test("reopening a confirmed copied workspace does not require another copy")
    func reopenCopiedWorkspaceWithoutRecopy() async throws {
        let fingerprint = WorkspaceSnapshotFingerprint(
            rawValue: "v1:" + String(repeating: "b", count: 64)
        )!
        let claimID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let profile = AppleWorkspaceProfile(
            displayName: "Apple-Profil",
            transferStatus: .copiedLocalWorkspace,
            transferSourceFingerprint: fingerprint,
            transferClaimID: claimID
        )
        let harness = try await SurfaceHarness(profile: profile, seedLocalProject: true)

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }
        while harness.composition.profileSession.activeKind != .cloud {
            await Task.yield()
        }

        _ = try harness.composition.profileSession.activateLocalWorkspace()
        #expect(harness.composition.profileSession.activeKind == .local)
        #expect(try await harness.composition.evaluateWorkspaceSurfacePrompt() == .openConfirmedAppleWorkspace)

        let reopened = try await harness.composition.openConfirmedAppleWorkspace()
        #expect(reopened.transferStatus == .copiedLocalWorkspace)
        #expect(harness.composition.profileSession.activeKind == .cloud)
        #expect(try await harness.composition.evaluateWorkspaceSurfacePrompt() == .none)
        #expect(try harness.localProjectCount() == 1)
    }

    @Test("a surface refresh during copy cannot reopen board writes before the remote lease exists")
    func surfaceRefreshDuringCopyKeepsBoardLocked() async throws {
        let occupancy = PausableSurfaceOccupancyChecker()
        let profile = AppleWorkspaceProfile(displayName: "Apple-Profil", transferStatus: .undecided)
        let harness = try await SurfaceHarness(
            profile: profile,
            seedLocalProject: true,
            transferClaimStore: SurfaceTransferClaimStore(),
            cloudOccupancyChecker: occupancy
        )

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let copyTask = Task { @MainActor in
            try await harness.composition.copyLocalWorkspaceIntoAppleWorkspace()
        }
        await occupancy.waitUntilPaused()

        _ = try await harness.composition.evaluateWorkspaceSurfacePrompt()
        try assertBoardWritesAreLocked(on: harness.composition.profileSession.repositories.board)
        #expect(harness.composition.profileSession.boardMutationAvailability.current == .transferInProgress)
        #expect(try await harness.composition.canonicalWorkspaceStore.fetchExistingWorkspace()?.transferStatus == .undecided)

        await occupancy.resume()
        let result = try await copyTask.value
        guard case .copiedNewLocalWorkspace = result else {
            Issue.record("Expected a newly copied workspace")
            return
        }
        #expect(harness.composition.profileSession.boardMutationAvailability.current == .writable)
        #expect(harness.composition.profileSession.activeKind == .cloud)
        let created = try harness.composition.profileSession.repositories.board.createProject(
            title: "Nach Copy",
            details: nil,
            columnTitles: surfaceDefaultColumns
        )
        #expect(created.project.title == "Nach Copy")
    }

    @Test("a failed copy before reservation restores the canonical board lock")
    func failedCopyBeforeReservationRestoresCanonicalLock() async throws {
        let occupancy = PausableSurfaceOccupancyChecker(errorAfterPause: .networkUnavailable)
        let profile = AppleWorkspaceProfile(displayName: "Apple-Profil", transferStatus: .undecided)
        let harness = try await SurfaceHarness(
            profile: profile,
            seedLocalProject: true,
            transferClaimStore: SurfaceTransferClaimStore(),
            cloudOccupancyChecker: occupancy
        )

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let copyTask = Task { @MainActor in
            try await harness.composition.copyLocalWorkspaceIntoAppleWorkspace()
        }
        await occupancy.waitUntilPaused()
        try assertBoardWritesAreLocked(on: harness.composition.profileSession.repositories.board)

        await occupancy.resume()
        await #expect(throws: CanonicalAppleWorkspaceGatewayError.networkUnavailable) {
            _ = try await copyTask.value
        }
        #expect(try await harness.composition.canonicalWorkspaceStore.fetchExistingWorkspace()?.transferStatus == .undecided)
        #expect(harness.composition.profileSession.boardMutationAvailability.current == .writable)
        let created = try harness.composition.profileSession.repositories.board.createProject(
            title: "Nach Fehler",
            details: nil,
            columnTitles: surfaceDefaultColumns
        )
        #expect(created.project.title == "Nach Fehler")
    }

    @Test("board writes stay locked until the copied cloud workspace is active")
    func activationAfterCopyKeepsBoardLockedUntilCloudIsActive() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple-Profil", transferStatus: .undecided)
        let harness = try await SurfaceHarness(
            profile: profile,
            seedLocalProject: true,
            transferClaimStore: SurfaceTransferClaimStore(),
            cloudOccupancyChecker: EmptySurfaceOccupancyChecker(),
            pauseCopiedFetches: true
        )

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let copyTask = Task { @MainActor in
            try await harness.composition.copyLocalWorkspaceIntoAppleWorkspace()
        }
        await harness.waitUntilCopiedFetchPaused()

        #expect(harness.composition.profileSession.activeKind == .local)
        try assertBoardWritesAreLocked(on: harness.composition.profileSession.repositories.board)
        _ = try await harness.composition.evaluateWorkspaceSurfacePrompt()
        try assertBoardWritesAreLocked(on: harness.composition.profileSession.repositories.board)

        await harness.resumeCopiedFetch()
        _ = try await copyTask.value
        #expect(harness.composition.profileSession.activeKind == .cloud)
        #expect(harness.composition.profileSession.boardMutationAvailability.current == .writable)
        let created = try harness.composition.profileSession.repositories.board.createProject(
            title: "Nach Aktivierung",
            details: nil,
            columnTitles: surfaceDefaultColumns
        )
        #expect(created.project.title == "Nach Aktivierung")
        #expect(try harness.localProjectCount() == 1)
    }

    @Test("the profile summary changes no write availability and drops an Apple answer after the switch to local")
    func lateProfileSummaryAfterSwitchChangesNothing() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple-Profil", transferStatus: .copiedLocalWorkspace)
        let harness = try await SurfaceHarness(profile: profile, seedLocalProject: true)
        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }
        _ = try await harness.composition.openConfirmedAppleWorkspace()
        #expect(harness.composition.profileSession.activeKind == .cloud)

        await harness.pauseNextFetch()
        let late = Task { @MainActor in
            try await harness.composition.loadActiveProfileSummary()
        }
        await harness.waitUntilFetchPaused()
        // Signing out closes the Apple workspace while the answer is still on its way.
        try harness.composition.appleProfileSession.closeAppleWorkspace()
        await harness.resumePausedFetch()

        await #expect(throws: ActiveProfileSummaryError.workspaceChanged) {
            _ = try await late.value
        }
        #expect(harness.composition.profileSession.boardMutationAvailability.current == .writable)
        let created = try harness.composition.profileSession.repositories.board.createProject(
            title: "Nach Abmeldung",
            details: nil,
            columnTitles: surfaceDefaultColumns
        )
        #expect(created.project.title == "Nach Abmeldung")
    }

    @Test("the sidebar keeps the local profile when an older Apple answer arrives late")
    func sidebarProfileKeepsNewestAnswer() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple-Profil", transferStatus: .copiedLocalWorkspace)
        let harness = try await SurfaceHarness(profile: profile, seedLocalProject: true)
        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }
        _ = try await harness.composition.openConfirmedAppleWorkspace()
        let sidebar = SidebarProfileModel(composition: harness.composition)
        await sidebar.refresh()
        #expect(sidebar.profile?.name == .custom("Apple-Profil"))

        await harness.pauseNextFetch()
        let late = Task { @MainActor in
            await sidebar.refresh()
        }
        await harness.waitUntilFetchPaused()
        try harness.composition.appleProfileSession.closeAppleWorkspace()
        await sidebar.refresh()
        await harness.resumePausedFetch()
        await late.value

        #expect(sidebar.kind == .local)
        #expect(sidebar.profile?.kind == .local)
        #expect(harness.composition.profileSession.boardMutationAvailability.current == .writable)
    }

    @Test("a failed cloud activation after copy does not reopen the local board")
    func failedActivationAfterCopyKeepsLocalBoardLocked() async throws {
        let profile = AppleWorkspaceProfile(displayName: "Apple-Profil", transferStatus: .undecided)
        let harness = try await SurfaceHarness(
            profile: profile,
            seedLocalProject: true,
            transferClaimStore: SurfaceTransferClaimStore(),
            cloudOccupancyChecker: EmptySurfaceOccupancyChecker(),
            pauseCopiedFetches: true
        )

        while harness.composition.controller.state != .appleReady {
            await Task.yield()
        }

        let copyTask = Task { @MainActor in
            try await harness.composition.copyLocalWorkspaceIntoAppleWorkspace()
        }
        await harness.waitUntilCopiedFetchPaused()
        try assertBoardWritesAreLocked(on: harness.composition.profileSession.repositories.board)

        await harness.failNextCopiedFetch()
        await #expect(throws: CanonicalAppleWorkspaceStoreError.gateway(.networkUnavailable)) {
            _ = try await copyTask.value
        }
        #expect(harness.composition.profileSession.activeKind == .local)
        try assertBoardWritesAreLocked(on: harness.composition.profileSession.repositories.board)
        #expect(try harness.localProjectCount() == 1)

        let reopened = try await harness.composition.openConfirmedAppleWorkspace()
        #expect(reopened.transferStatus == .copiedLocalWorkspace)
        #expect(harness.composition.profileSession.activeKind == .cloud)
        let created = try harness.composition.profileSession.repositories.board.createProject(
            title: "Nach Recovery",
            details: nil,
            columnTitles: surfaceDefaultColumns
        )
        #expect(created.project.title == "Nach Recovery")
        #expect(try harness.localProjectCount() == 1)
    }
}

@MainActor
private final class SurfaceHarness {
    let composition: M2AppleProfileLiveComposition
    private let localContainer: ModelContainer
    private let cloudGate: SurfaceCloudActivationGate
    private let gateway: SurfaceCanonicalGateway

    var cloudOpenAttempts: Int { cloudGate.openAttempts }
    var remainingCloudFailures: Int { cloudGate.remainingFailures }

    func canonicalTransferUpdateCount() async -> Int {
        await gateway.transferUpdateCount
    }

    func waitUntilCopiedFetchPaused() async {
        await gateway.waitUntilCopiedFetchPaused()
    }

    func resumeCopiedFetch() async {
        await gateway.resumeCopiedFetch()
    }

    func failNextCopiedFetch() async {
        await gateway.failNextCopiedFetch()
    }

    func pauseNextFetch() async {
        await gateway.pauseNextFetch()
    }

    func waitUntilFetchPaused() async {
        await gateway.waitUntilArmedFetchPaused()
    }

    func resumePausedFetch() async {
        await gateway.resumeArmedFetch()
    }

    init(
        profile: AppleWorkspaceProfile?,
        seedLocalProject: Bool,
        cloudFailuresBeforeSuccess: Int = 0,
        transferClaimStore: (any WorkspaceTransferClaimStoring)? = nil,
        cloudOccupancyChecker: (any WorkspaceCloudOccupancyChecking)? = nil,
        pauseCopiedFetches: Bool = false
    ) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2Surface-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let localContainer = try ModelContainer(
            for: BoardifySchemaV1_2.schema,
            configurations: [
                ModelConfiguration(
                    "Local",
                    schema: BoardifySchemaV1_2.schema,
                    isStoredInMemoryOnly: true
                )
            ]
        )
        self.localContainer = localContainer
        if seedLocalProject {
            let context = ModelContext(localContainer)
            context.insert(
                Project(
                    id: UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!,
                    title: "Lokal",
                    details: nil,
                    sortOrder: 0,
                    isArchived: false,
                    createdAt: .now,
                    modifiedAt: .now
                )
            )
            try context.save()
        }

        let cloudGate = SurfaceCloudActivationGate(failuresBeforeSuccess: cloudFailuresBeforeSuccess)
        self.cloudGate = cloudGate
        let sessionStore = RecordingSurfaceSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "surface-user"))
        let gateway = SurfaceCanonicalGateway(
            profile: profile,
            pauseCopiedFetches: pauseCopiedFetches
        )
        self.gateway = gateway
        composition = try M2AppleProfileLiveComposition(
            rootDirectory: root,
            todaySnapshotStore: TodaySnapshotStore(
                rootDirectory: root.appendingPathComponent("Widget", isDirectory: true)
            ),
            sessionStore: sessionStore,
            credentialChecker: StaticSurfaceCredentialChecker(state: .authorized),
            iCloudChecker: StaticSurfaceICloudChecker(availability: .available),
            notifier: SurfaceAccountChangeNotifier(),
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway),
            profileSessionProvider: { kind in
                if kind == .local {
                    return localContainer
                }
                try cloudGate.consumeCloudOpen()
                return try ModelContainer(
                    for: BoardifySchemaV1_2.schema,
                    configurations: [
                        ModelConfiguration(
                            "Cloud-\(UUID().uuidString)",
                            schema: BoardifySchemaV1_2.schema,
                            isStoredInMemoryOnly: true
                        )
                    ]
                )
            },
            transferClaimStore: transferClaimStore,
            cloudOccupancyChecker: cloudOccupancyChecker
        )
    }

    func localProjectCount() throws -> Int {
        try ModelContext(localContainer).fetch(FetchDescriptor<Project>()).count
    }
}

private enum SurfaceCloudActivationError: Error {
    case forcedFailure
}

@MainActor
private final class SurfaceCloudActivationGate {
    private(set) var remainingFailures: Int
    private(set) var openAttempts = 0

    init(failuresBeforeSuccess: Int) {
        remainingFailures = failuresBeforeSuccess
    }

    func consumeCloudOpen() throws {
        openAttempts += 1
        guard remainingFailures > 0 else { return }
        remainingFailures -= 1
        throw SurfaceCloudActivationError.forcedFailure
    }
}

private final class RecordingSurfaceSessionStore: AppleSessionStoring {
    var savedSession: AppleSession?
    func save(_ session: AppleSession) throws { savedSession = session }
    func loadSession() throws -> AppleSession? { savedSession }
    func removeSession() throws { savedSession = nil }
}

private struct StaticSurfaceCredentialChecker: AppleCredentialStateChecking {
    let state: AppleCredentialState
    func credentialState(for userIdentifier: String) async -> AppleCredentialState { state }
}

private struct StaticSurfaceICloudChecker: CloudAccountStatusChecking {
    let availability: DeviceICloudAvailability
    func accountAvailability() async -> DeviceICloudAvailability { availability }
}

@MainActor
private final class SurfaceAccountChangeNotifier: AccountChangeNotifying {
    func observeAccountChanges(
        _ callback: @escaping @MainActor @Sendable () -> Void
    ) -> any CancellableObservation {
        SurfaceObservation()
    }
}

private final class SurfaceObservation: CancellableObservation {
    func cancel() {}
}

private actor SurfaceCanonicalGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord?
    private(set) var transferUpdateCount = 0
    private let pauseCopiedFetches: Bool
    private var copiedFetchPausedWaiter: CheckedContinuation<Void, Never>?
    private var copiedFetchResumeWaiter: CheckedContinuation<Void, Never>?
    private var copiedFetchIsPaused = false
    private var copiedFetchDidPause = false
    private var copiedFetchError: CanonicalAppleWorkspaceGatewayError?
    private var nextFetchPauses = false
    private var armedFetchIsPaused = false
    private var armedFetchPausedWaiter: CheckedContinuation<Void, Never>?
    private var armedFetchResumeWaiter: CheckedContinuation<Void, Never>?

    init(profile: AppleWorkspaceProfile?, pauseCopiedFetches: Bool = false) {
        record = profile.map(CanonicalAppleWorkspaceRecord.from)
        self.pauseCopiedFetches = pauseCopiedFetches
    }

    func waitUntilCopiedFetchPaused() async {
        if copiedFetchIsPaused { return }
        await withCheckedContinuation { continuation in
            copiedFetchPausedWaiter = continuation
        }
    }

    func resumeCopiedFetch() {
        copiedFetchIsPaused = false
        copiedFetchResumeWaiter?.resume()
        copiedFetchResumeWaiter = nil
    }

    func failNextCopiedFetch() {
        copiedFetchError = .networkUnavailable
        resumeCopiedFetch()
    }

    /// Holds the next fetch, whatever its record, until `resumeArmedFetch()`.
    func pauseNextFetch() {
        nextFetchPauses = true
    }

    func waitUntilArmedFetchPaused() async {
        if armedFetchIsPaused { return }
        await withCheckedContinuation { continuation in
            armedFetchPausedWaiter = continuation
        }
    }

    func resumeArmedFetch() {
        armedFetchIsPaused = false
        armedFetchResumeWaiter?.resume()
        armedFetchResumeWaiter = nil
    }

    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord? {
        if nextFetchPauses {
            nextFetchPauses = false
            armedFetchIsPaused = true
            armedFetchPausedWaiter?.resume()
            armedFetchPausedWaiter = nil
            await withCheckedContinuation { continuation in
                armedFetchResumeWaiter = continuation
            }
        }
        if pauseCopiedFetches,
           record?.transferStatus == ProfileTransferStatus.copiedLocalWorkspace.rawValue {
            if copiedFetchDidPause == false {
                copiedFetchDidPause = true
                copiedFetchIsPaused = true
                copiedFetchPausedWaiter?.resume()
                copiedFetchPausedWaiter = nil
                await withCheckedContinuation { continuation in
                    copiedFetchResumeWaiter = continuation
                }
            }
            if let copiedFetchError {
                let error = copiedFetchError
                self.copiedFetchError = nil
                throw error
            }
        }
        return record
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
        transferUpdateCount += 1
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

private let surfaceDefaultColumns = BoardDefaultColumnTitles(
    first: "Offen",
    second: "In Arbeit",
    completion: "Erledigt"
)

@MainActor
private func assertBoardWritesAreLocked(on board: BoardRepository) throws {
    let unknown = UUID()
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.createProject(title: "Projekt", details: nil, columnTitles: surfaceDefaultColumns)
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.bootstrapDefaultColumns(projectID: unknown, titles: surfaceDefaultColumns)
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.createTask(
            projectID: unknown,
            columnID: unknown,
            title: "Karte",
            details: nil,
            priority: .none,
            dueOn: nil
        )
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.moveTask(id: unknown, toColumnID: unknown, beforeTaskID: nil)
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.setTaskCompleted(id: unknown, isCompleted: true)
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.deleteTask(id: unknown)
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.deleteProject(id: unknown)
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.renameProject(id: unknown, title: "Relaunch")
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.createColumn(projectID: unknown, title: "Review", role: .none)
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.renameColumn(id: unknown, title: "Review")
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.setColumnRole(id: unknown, role: .completion)
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.moveColumn(id: unknown, beforeColumnID: nil)
    }
    #expect(throws: BoardRepositoryError.transferInProgress) {
        try board.deleteColumn(id: unknown, reassignTasksTo: nil)
    }
}

private actor EmptySurfaceOccupancyChecker: WorkspaceCloudOccupancyChecking {
    func currentOccupancy() async throws -> WorkspaceCloudOccupancy { .empty }
}

private actor PausableSurfaceOccupancyChecker: WorkspaceCloudOccupancyChecking {
    private let errorAfterPause: CanonicalAppleWorkspaceGatewayError?
    private var pausedWaiter: CheckedContinuation<Void, Never>?
    private var resumeWaiter: CheckedContinuation<Void, Never>?
    private var didPause = false
    private var isPaused = false

    init(errorAfterPause: CanonicalAppleWorkspaceGatewayError? = nil) {
        self.errorAfterPause = errorAfterPause
    }

    func waitUntilPaused() async {
        if isPaused { return }
        await withCheckedContinuation { continuation in
            pausedWaiter = continuation
        }
    }

    func resume() {
        isPaused = false
        resumeWaiter?.resume()
        resumeWaiter = nil
    }

    func currentOccupancy() async throws -> WorkspaceCloudOccupancy {
        if didPause == false {
            didPause = true
            isPaused = true
            pausedWaiter?.resume()
            pausedWaiter = nil
            await withCheckedContinuation { continuation in
                resumeWaiter = continuation
            }
            if let errorAfterPause {
                throw errorAfterPause
            }
        }
        return .empty
    }
}

@MainActor
private final class SurfaceTransferClaimStore: WorkspaceTransferClaimStoring {
    private var claims: [UUID: WorkspaceTransferClaim] = [:]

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
            claimID: UUID()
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
