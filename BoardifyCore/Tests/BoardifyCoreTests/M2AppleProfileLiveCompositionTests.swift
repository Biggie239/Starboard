import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

@MainActor
struct M2AppleProfileLiveCompositionTests {
    @Test("a sample launch never opens the stored workspace and gives the system integrations nothing")
    func sampleLaunchStaysApartFromTheSystem() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifySampleLaunch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var storedOpenings = 0

        let launch = WorkspaceLaunch.open(
            sampleWorkspace: { try M2AppleProfileLiveComposition.makePreview(rootDirectory: root) },
            stored: {
                storedOpenings += 1
                throw LaunchOpenFailure()
            }
        )

        let sample = try launch.composition.get()
        #expect(storedOpenings == 0)
        #expect(launch.integrated == nil)
        #expect(sample.integratesWithSystem == false)
        // What the window and the quick capture remember stays with the sample, away from the
        // settings the stored workspace shares with the widget and Siri.
        #expect(sample.projectSelectionStore is MemoryBoardProjectSelectionStore)
        #expect(sample.taskCaptureProjectMemory is MemoryTaskCaptureProjectMemory)
    }

    @Test("a launch hands the stored workspace to the system integrations")
    func storedLaunchIntegrates() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyStoredLaunch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let launch = WorkspaceLaunch.open(sampleWorkspace: nil) {
            try makeInMemoryComposition(
                root: root,
                sessionStore: RecordingCompositionSessionStore(),
                iCloud: .available,
                profile: nil
            )
        }

        let stored = try launch.composition.get()
        #expect(launch.integrated === stored)
        #expect(stored.integratesWithSystem)
        #expect(stored.projectSelectionStore is AppGroupBoardProjectSelectionStore)
        #expect(stored.taskCaptureProjectMemory is UserDefaultsTaskCaptureProjectMemory)
    }

    @Test("a stored workspace that does not open leaves the system integrations without one")
    func failedLaunchIntegratesNothing() {
        let launch = WorkspaceLaunch.open(sampleWorkspace: nil) {
            throw LaunchOpenFailure()
        }

        #expect(launch.integrated == nil)
        #expect(throws: LaunchOpenFailure.self) { try launch.composition.get() }
    }

    @Test("logout closes cloud, clears the Apple session, and removes only Cloud.store artifacts")
    func logoutRemovesOnlyProductionCloudCache() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2Composition-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let local = root.appendingPathComponent("Local.store")
        let cloud = root.appendingPathComponent("Cloud.store")
        let cloudWAL = root.appendingPathComponent("Cloud.store-wal")
        let binding = root.appendingPathComponent("Cloud.store-binding")
        let unrelated = root.appendingPathComponent("Cloud-backup.store")
        for file in [local, cloud, cloudWAL, unrelated] {
            try Data("m2".utf8).write(to: file)
        }

        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .startedWithoutCopy
        )
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user"))
        let snapshotStore = TodaySnapshotStore(
            rootDirectory: root.appendingPathComponent("Widget", isDirectory: true)
        )
        // The store files belong to this workspace, as after an opening with a connection.
        try bindCloudStore(in: root, to: profile.id)
        var appleSnapshot = TodaySnapshot.notReady(at: Date(timeIntervalSince1970: 100))
        appleSnapshot.scope = WorkspaceScope(kind: .cloud, workspaceID: UUID())
        try snapshotStore.write(appleSnapshot)
        let composition = try M2AppleProfileLiveComposition(
            rootDirectory: root,
            todaySnapshotStore: snapshotStore,
            sessionStore: sessionStore,
            credentialChecker: StaticCompositionCredentialChecker(state: .authorized),
            iCloudChecker: StaticCompositionICloudChecker(availability: .available),
            notifier: CompositionAccountChangeNotifier(),
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                gateway: CompositionCanonicalGateway(profile: profile)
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

        while composition.profileSession.activeKind != .cloud {
            await Task.yield()
        }
        try composition.logoutCoordinator.logout()

        #expect(composition.profileSession.activeKind == .local)
        #expect(try sessionStore.loadSession() == nil)
        #expect(FileManager.default.fileExists(atPath: local.path))
        #expect(!FileManager.default.fileExists(atPath: cloud.path))
        #expect(!FileManager.default.fileExists(atPath: cloudWAL.path))
        #expect(!FileManager.default.fileExists(atPath: binding.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        #expect(composition.todaySnapshotStore.read()?.scope == nil)
    }

    @Test("signing out during a backup step removes nothing and leaves the Apple workspace open; a copy does not start either")
    func signOutWaitsForBackup() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifySignOutDuringBackup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cloud = root.appendingPathComponent("Cloud.store")
        try Data("m2".utf8).write(to: cloud)
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user"))
        try bindCloudStore(in: root, to: profile.id)
        let composition = try M2AppleProfileLiveComposition(
            rootDirectory: root,
            todaySnapshotStore: TodaySnapshotStore(rootDirectory: root.appendingPathComponent("Widget", isDirectory: true)),
            sessionStore: sessionStore,
            credentialChecker: StaticCompositionCredentialChecker(state: .authorized),
            iCloudChecker: StaticCompositionICloudChecker(availability: .available),
            notifier: CompositionAccountChangeNotifier(),
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                gateway: CompositionCanonicalGateway(profile: profile)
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
        while composition.profileSession.activeKind != .cloud {
            await Task.yield()
        }
        #expect(composition.profileSession.beginBackup())

        composition.controller.logout()

        #expect(composition.controller.logoutStatus == .closeFailed)
        #expect(composition.profileSession.activeKind == .cloud)
        #expect(try sessionStore.loadSession() != nil)
        #expect(FileManager.default.fileExists(atPath: cloud.path))
        await #expect(throws: AppleWorkspaceSurfaceError.operationInProgress) {
            try await composition.copyLocalWorkspaceIntoAppleWorkspace()
        }

        composition.profileSession.endBackup()
        composition.controller.logout()
        #expect(composition.profileSession.activeKind == .local)
        #expect(FileManager.default.fileExists(atPath: cloud.path) == false)
    }

    @Test("appleReady without a canonical workspace keeps the production session local")
    func appleReadyWithoutCanonicalStaysLocal() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionReady-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let composition = try M2AppleProfileLiveComposition(
            rootDirectory: root,
            todaySnapshotStore: TodaySnapshotStore(
                rootDirectory: root.appendingPathComponent("Widget", isDirectory: true)
            ),
            sessionStore: RecordingCompositionSessionStore(),
            credentialChecker: StaticCompositionCredentialChecker(state: .notFound),
            iCloudChecker: StaticCompositionICloudChecker(availability: .available),
            notifier: CompositionAccountChangeNotifier(),
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                gateway: CompositionCanonicalGateway(profile: nil)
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

        while composition.controller.state != .appleNeedsSignIn {
            await Task.yield()
        }
        #expect(try await composition.appleProfileSession.apply(.appleReady) == .keptLocal)

        #expect(composition.profileSession.activeKind == .local)
    }

    @Test("a start without any window reaches the Apple workspace through the integration gate")
    func headlessStartReachesAppleWorkspace() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionGate-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user"))
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: profile
        )

        // Generous: under a full parallel test run the identity check can take a while.
        let scope = try await composition.makeIntegrationGate(timeout: .seconds(60)).readyScope()

        #expect(scope == WorkspaceScope(kind: .cloud, workspaceID: profile.id))
        #expect(composition.profileSession.activeKind == .cloud)
    }

    @Test("opening the Apple workspace with a connection remembers it with the saved session")
    func onlineStartRemembersAppleWorkspace() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionRemember-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user"))
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: profile
        )

        _ = try await composition.makeIntegrationGate(timeout: .seconds(60)).readyScope()

        #expect(sessionStore.savedSession == AppleSession(userIdentifier: "apple-user", openedWorkspaceID: profile.id))
        // The new store is bound to the workspace it opened for.
        #expect(try cloudStoreBinding(in: root).state() == .bound(profile.id))
    }

    @Test("a start without a connection opens the remembered Apple workspace, also for integrations")
    func offlineStartOpensRememberedAppleWorkspace() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionOffline-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspaceID = UUID()
        try bindCloudStore(in: root, to: workspaceID)
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user", openedWorkspaceID: workspaceID))
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: nil,
            gateway: CompositionCanonicalGateway(profile: nil, failure: .networkUnavailable)
        )

        let scope = try await composition.makeIntegrationGate(timeout: .seconds(60)).readyScope()

        #expect(scope == WorkspaceScope(kind: .cloud, workspaceID: workspaceID))
        #expect(composition.controller.state == .temporarilyUnavailable)
        #expect(composition.controller.isAppleWorkspaceAccessGranted)
    }

    @Test("a definite answer after an offline start closes the Apple workspace for integrations too")
    func definiteAnswerClosesOfflineWorkspace() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionOfflineClose-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspaceID = UUID()
        try bindCloudStore(in: root, to: workspaceID)
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user", openedWorkspaceID: workspaceID))
        let gateway = CompositionCanonicalGateway(profile: nil, failure: .networkUnavailable)
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: nil,
            gateway: gateway
        )
        _ = try await composition.makeIntegrationGate(timeout: .seconds(60)).readyScope()

        await gateway.fail(with: .accountUnavailable)
        composition.controller.refresh()
        while composition.profileSession.activeKind != .local { await Task.yield() }

        #expect(!composition.controller.isAppleWorkspaceAccessGranted)
        await #expect(throws: IntegrationGateRefusal.iCloudUnavailable) {
            try await composition.makeIntegrationGate(timeout: .seconds(60)).readyScope()
        }
    }

    @Test(
        "a start without a connection stays local when the device's Apple account no longer confirms the session",
        arguments: [AppleCredentialState.notFound, .revoked]
    )
    func offlineStartAfterAccountChangeStaysLocal(credential: AppleCredentialState) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionOfflineAccount-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user", openedWorkspaceID: UUID()))
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: nil,
            credential: credential,
            gateway: CompositionCanonicalGateway(profile: nil, failure: .networkUnavailable)
        )

        // The session and its remembered workspace are removed; only the local profile remains.
        let scope = try await composition.makeIntegrationGate(timeout: .seconds(60)).readyScope()

        #expect(scope.kind == .local)
        #expect(sessionStore.savedSession == nil)
        #expect(composition.profileSession.activeKind == .local)
        #expect(!composition.controller.isAppleWorkspaceAccessGranted)
    }

    @Test("a start that cannot check the Apple session opens nothing without a connection")
    func offlineStartWithUncheckedSessionOpensNothing() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionOfflineUnchecked-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user", openedWorkspaceID: UUID()))
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: nil,
            credential: .temporarilyUnavailable,
            gateway: CompositionCanonicalGateway(profile: nil, failure: .networkUnavailable)
        )

        await #expect(throws: IntegrationGateRefusal.iCloudUnavailable) {
            try await composition.makeIntegrationGate(timeout: .seconds(60)).readyScope()
        }
        #expect(composition.profileSession.activeKind == .local)
        #expect(!composition.controller.isAppleWorkspaceAccessGranted)
    }

    @Test("a start without a connection opens nothing from a cloud store bound to another workspace")
    func offlineStartWithForeignStoreOpensNothing() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionOfflineForeign-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try bindCloudStore(in: root, to: UUID())
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user", openedWorkspaceID: UUID()))
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: nil,
            gateway: CompositionCanonicalGateway(profile: nil, failure: .networkUnavailable)
        )

        await #expect(throws: IntegrationGateRefusal.iCloudUnavailable) {
            try await composition.makeIntegrationGate(timeout: .seconds(60)).readyScope()
        }
        #expect(composition.profileSession.activeKind == .local)
        #expect(!composition.controller.isAppleWorkspaceAccessGranted)
    }

    @Test("a cloud store bound to another workspace stays closed and asks to sign out and in again")
    func foreignStoreAsksForReset() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionForeign-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let foreignWorkspaceID = UUID()
        try bindCloudStore(in: root, to: foreignWorkspaceID)
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user"))
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: profile
        )

        while !composition.controller.needsCloudStoreReset { await Task.yield() }

        #expect(composition.profileSession.activeKind == .local)
        #expect(!composition.controller.isAppleWorkspaceAccessGranted)
        // Siri, Shortcuts, widgets and the menu bar are refused instead of using either store.
        await #expect(throws: IntegrationGateRefusal.appleWorkspaceNotReady) {
            try await composition.makeIntegrationGate(timeout: .seconds(60)).readyScope()
        }
        await #expect(throws: ProfileSessionError.foreignCloudStore) {
            try await composition.openConfirmedAppleWorkspace()
        }
        #expect(composition.profileSession.activeKind == .local)
        // Nothing was deleted or rebound.
        #expect(try cloudStoreBinding(in: root).state() == .bound(foreignWorkspaceID))
    }

    @Test("after an update, store files without a binding stay closed until a confirmed reload loads the workspace fresh")
    func updatedStoreWithoutBindingAsksForReset() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionUpgrade-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cloud = root.appendingPathComponent("Cloud.store")
        try Data("earlier version".utf8).write(to: cloud)
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user", openedWorkspaceID: profile.id))
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: profile
        )

        while !composition.controller.needsCloudStoreReset { await Task.yield() }

        #expect(composition.profileSession.activeKind == .local)
        #expect(!composition.controller.isAppleWorkspaceAccessGranted)
        #expect(composition.controller.isAppleProfileLogoutAvailable)

        // The files may hold changes that never reached iCloud: without the user's
        // confirmation neither signing out nor a reload removes them.
        composition.controller.logout()
        composition.controller.reloadCloudStore(confirmingLossOfUnsyncedChanges: false)
        #expect(try Data(contentsOf: cloud) == Data("earlier version".utf8))
        #expect(try cloudStoreBinding(in: root).state() == .unboundExistingStore)
        #expect(sessionStore.savedSession != nil)

        // Confirmed, the reload removes them, keeps the sign-in and binds a new store.
        composition.controller.reloadCloudStore(confirmingLossOfUnsyncedChanges: true)
        while composition.profileSession.activeKind != .cloud { await Task.yield() }

        #expect(!FileManager.default.fileExists(atPath: cloud.path))
        #expect(try cloudStoreBinding(in: root).state() == .bound(profile.id))
        #expect(sessionStore.savedSession?.userIdentifier == "apple-user")
        #expect(!composition.controller.needsCloudStoreReset)
        #expect(composition.controller.isAppleWorkspaceAccessGranted)
    }

    @Test("no transfer is offered or copied into a cloud store bound to another workspace")
    func foreignStoreRefusesTransfer() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionForeignCopy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try bindCloudStore(in: root, to: UUID())
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user"))
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .undecided)
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: profile
        )
        while composition.controller.state != .appleReady { await Task.yield() }
        _ = try composition.profileSession.repositories.board.createProject(
            title: "Lokal",
            details: nil,
            columnTitles: BoardDefaultColumnTitles(first: "Offen", second: "In Arbeit", completion: "Erledigt")
        )

        await #expect(throws: ProfileSessionError.foreignCloudStore) {
            try await composition.evaluateWorkspaceSurfacePrompt()
        }
        // The surface found it, so the profile offers the confirmed reload as after a check.
        #expect(composition.controller.needsCloudStoreReset)
        await #expect(throws: ProfileSessionError.foreignCloudStore) {
            try await composition.copyLocalWorkspaceIntoAppleWorkspace()
        }
        #expect(composition.profileSession.activeKind == .local)
    }

    @Test("a launch after an unfinished sign-out finishes the cleanup before anything else")
    func launchFinishesUnfinishedSignOutCleanup() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionCleanup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cleanup = LaunchCleanupDouble(isPending: true)

        _ = try makeInMemoryComposition(
            root: root,
            sessionStore: RecordingCompositionSessionStore(),
            iCloud: .available,
            profile: nil,
            appleArtifactCleaners: [cleanup],
            logoutCleanupMarker: cleanup
        )

        #expect(cleanup.cleanedCount == 1)
        #expect(cleanup.isPending == false)
    }

    @Test("the sign-out cleanup also drops the Spotlight manifest, so Spotlight is cleared next")
    func signOutCleanupDropsSpotlightManifest() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionSpotlight-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let manifestStore = SpotlightManifestStore(fileURL: root.appendingPathComponent("SpotlightIndex-v1.json"))
        try manifestStore.write(SpotlightIndexManifest(scope: WorkspaceScope(kind: .cloud, workspaceID: UUID()), entries: []))
        let cleanup = LaunchCleanupDouble(isPending: true)

        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: RecordingCompositionSessionStore(),
            iCloud: .available,
            profile: nil,
            appleArtifactCleaners: [cleanup],
            logoutCleanupMarker: cleanup
        )

        #expect(composition.spotlightManifestStore.fileURL == manifestStore.fileURL)
        #expect(manifestStore.read() == nil)
    }

    @Test("signing in again ends an open sign-out: its marks are dropped, the retry is gone, and a failed save leaves them")
    func signInEndsAnOpenSignOut() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifySignInAfterSignOut-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessionStore = FailableCompositionSessionStore()
        sessionStore.savedSession = AppleSession(userIdentifier: "apple-user")
        let cleanup = LaunchCleanupDouble(isPending: false)
        let safetyBackups = LaunchCleanupDouble(isPending: false, fails: true)
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: nil,
            signOutScope: AppleSignOutScope(cleaners: [safetyBackups], marker: safetyBackups),
            logoutCleanupMarker: cleanup
        )
        composition.controller.logout()
        #expect(composition.controller.logoutStatus == .cacheCleanupFailed)
        #expect(cleanup.isPending && safetyBackups.isPending)

        sessionStore.failsOnSave = true
        #expect(throws: (any Error).self) { try composition.completeSignIn(userIdentifier: "apple-user") }
        #expect(cleanup.isPending && safetyBackups.isPending)

        sessionStore.failsOnSave = false
        try composition.completeSignIn(userIdentifier: "apple-user")

        #expect(cleanup.isPending == false)
        #expect(safetyBackups.isPending == false)
        #expect(composition.controller.logoutStatus == .idle)
        // Later the session goes and the app starts without one: nothing is left to remove.
        safetyBackups.fails = false
        #expect(composition.logoutCoordinator.resumePendingCleanup(hasStoredAppleSession: false) == false)
        #expect(safetyBackups.cleanedCount == 0)
    }

    @Test("a launch whose cleanup fails again offers the retry in the profile surface")
    func launchOffersRetryAfterFailedCleanup() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionCleanupFails-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cleanup = LaunchCleanupDouble(isPending: true, fails: true)

        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: RecordingCompositionSessionStore(),
            iCloud: .available,
            profile: nil,
            appleArtifactCleaners: [cleanup],
            logoutCleanupMarker: cleanup
        )

        #expect(cleanup.isPending)
        #expect(composition.controller.logoutStatus == .cacheCleanupFailed)

        cleanup.fails = false
        composition.controller.retryCacheCleanup()

        #expect(cleanup.isPending == false)
        #expect(composition.controller.logoutStatus == .idle)
    }

    @Test("a launch after signing in again drops the unfinished cleanup without deleting anything")
    func launchAfterNewSignInKeepsAppleArtifacts() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionCleanupSignedIn-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user"))
        let cleanup = LaunchCleanupDouble(isPending: true)

        _ = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .available,
            profile: AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy),
            appleArtifactCleaners: [cleanup],
            logoutCleanupMarker: cleanup
        )

        #expect(cleanup.cleanedCount == 0)
        #expect(cleanup.isPending == false)
    }

    @Test("without the device iCloud account the gate refuses instead of using the local workspace")
    func missingICloudIsRefusedByGate() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyM2CompositionGateICloud-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessionStore = RecordingCompositionSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user"))
        let composition = try makeInMemoryComposition(
            root: root,
            sessionStore: sessionStore,
            iCloud: .unavailable,
            profile: AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)
        )

        await #expect(throws: IntegrationGateRefusal.iCloudMissing) {
            _ = try await composition.makeIntegrationGate(timeout: .seconds(60)).readyScope()
        }
        #expect(composition.profileSession.activeKind == .local)
    }
}

/// Binds the cloud store as an earlier opening with a connection did.
@MainActor
private func bindCloudStore(in root: URL, to workspaceID: UUID) throws {
    try cloudStoreBinding(in: root).bind(to: workspaceID)
}

@MainActor
private func cloudStoreBinding(in root: URL) -> FileCloudStoreBinding {
    FileCloudStoreBinding(storeURL: WorkspaceStoreLocations(rootDirectory: root).url(for: .cloud))
}

@MainActor
private func makeInMemoryComposition(
    root: URL,
    sessionStore: any AppleSessionStoring,
    iCloud: DeviceICloudAvailability,
    profile: AppleWorkspaceProfile?,
    credential: AppleCredentialState = .authorized,
    gateway: CompositionCanonicalGateway? = nil,
    appleArtifactCleaners: [any AppleWorkspaceArtifactCleaning] = [],
    signOutScope: AppleSignOutScope? = nil,
    logoutCleanupMarker: (any LogoutCleanupMarking)? = nil
) throws -> M2AppleProfileLiveComposition {
    try M2AppleProfileLiveComposition(
        rootDirectory: root,
        todaySnapshotStore: TodaySnapshotStore(
            rootDirectory: root.appendingPathComponent("Widget", isDirectory: true)
        ),
        sessionStore: sessionStore,
        credentialChecker: StaticCompositionCredentialChecker(state: credential),
        iCloudChecker: StaticCompositionICloudChecker(availability: iCloud),
        notifier: CompositionAccountChangeNotifier(),
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
            gateway: gateway ?? CompositionCanonicalGateway(profile: profile)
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
        },
        appleArtifactCleaners: appleArtifactCleaners,
        signOutScope: signOutScope,
        logoutCleanupMarker: logoutCleanupMarker
    )
}

private struct LaunchOpenFailure: Error {}

/// Records what the composition cleaned when it starts after an unfinished sign-out.
private final class LaunchCleanupDouble: AppleWorkspaceArtifactCleaning, LogoutCleanupMarking {
    private struct CleanupFailure: Error {}
    private(set) var cleanedCount = 0
    private(set) var isPending: Bool
    var fails: Bool

    init(isPending: Bool, fails: Bool = false) {
        self.isPending = isPending
        self.fails = fails
    }

    func removeAppleArtifacts() throws {
        if fails { throw CleanupFailure() }
        cleanedCount += 1
    }
    func markPending() { isPending = true }
    func clear() { isPending = false }
}

private final class FailableCompositionSessionStore: AppleSessionStoring {
    private struct SaveFailure: Error {}
    var savedSession: AppleSession?
    var failsOnSave = false
    func save(_ session: AppleSession) throws {
        if failsOnSave { throw SaveFailure() }
        savedSession = session
    }
    func loadSession() throws -> AppleSession? { savedSession }
    func removeSession() throws { savedSession = nil }
}

private final class RecordingCompositionSessionStore: AppleSessionStoring {
    var savedSession: AppleSession?
    func save(_ session: AppleSession) throws { savedSession = session }
    func loadSession() throws -> AppleSession? { savedSession }
    func removeSession() throws { savedSession = nil }
}

private struct StaticCompositionCredentialChecker: AppleCredentialStateChecking {
    let state: AppleCredentialState
    func credentialState(for userIdentifier: String) async -> AppleCredentialState { state }
}

private struct StaticCompositionICloudChecker: CloudAccountStatusChecking {
    let availability: DeviceICloudAvailability
    func accountAvailability() async -> DeviceICloudAvailability { availability }
}

@MainActor
private final class CompositionAccountChangeNotifier: AccountChangeNotifying {
    func observeAccountChanges(
        _ callback: @escaping @MainActor @Sendable () -> Void
    ) -> any CancellableObservation {
        CompositionObservation()
    }
}

private final class CompositionObservation: CancellableObservation {
    func cancel() {}
}

private actor CompositionCanonicalGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord?
    private var failure: CanonicalAppleWorkspaceGatewayError?

    init(profile: AppleWorkspaceProfile?, failure: CanonicalAppleWorkspaceGatewayError? = nil) {
        record = profile.map(CanonicalAppleWorkspaceRecord.from)
        self.failure = failure
    }

    func fail(with failure: CanonicalAppleWorkspaceGatewayError) {
        self.failure = failure
    }

    func fetchCanonicalRecord() throws -> CanonicalAppleWorkspaceRecord? {
        if let failure { throw failure }
        return record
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
