import Combine
import CoreData
import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

@Suite("Apple profile gate")
struct IdentityGateTests {
    @Test("the complete profile, Apple session, and device iCloud matrix is explicit", arguments: identityGateMatrix)
    fileprivate func fullStateMatrix(matrix: IdentityGateMatrixCase) {
        #expect(
            AppleProfileGate.evaluate(
                selection: matrix.selection,
                session: matrix.session,
                iCloud: matrix.iCloud
            ) == matrix.expected
        )
    }
    @Test("the local profile never opens the cloud workspace")
    func localProfileStaysLocal() {
        #expect(
            AppleProfileGate.evaluate(
                selection: .local,
                session: .valid,
                iCloud: .available
            ) == .local
        )
    }

    @Test("an Apple profile without an Apple session needs sign in")
    func missingAppleSessionNeedsSignIn() {
        #expect(
            AppleProfileGate.evaluate(
                selection: .apple,
                session: .missing,
                iCloud: .available
            ) == .appleNeedsSignIn
        )
    }

    @Test("an Apple session without device iCloud needs iCloud")
    func missingICloudNeedsICloud() {
        #expect(
            AppleProfileGate.evaluate(
                selection: .apple,
                session: .valid,
                iCloud: .unavailable
            ) == .appleNeedsICloud
        )
    }

    @Test("only both prerequisites open the Apple workspace")
    func bothPrerequisitesOpenAppleWorkspace() {
        #expect(
            AppleProfileGate.evaluate(
                selection: .apple,
                session: .valid,
                iCloud: .available
            ) == .appleReady
        )
    }

    @Test("without device iCloud the Apple workspace closes even while the session cannot be checked")
    func missingICloudWinsOverUncheckedSession() {
        #expect(
            AppleProfileGate.evaluate(
                selection: .apple,
                session: .temporarilyUnavailable,
                iCloud: .unavailable
            ) == .appleNeedsICloud
        )
    }

    @Test("temporary service failures preserve the Apple workspace decision")
    func temporaryFailureIsNotLogout() {
        #expect(
            AppleProfileGate.evaluate(
                selection: .apple,
                session: .valid,
                iCloud: .temporarilyUnavailable
            ) == .temporarilyUnavailable
        )
    }

    @Test("an account change requests a fresh evaluation")
    @MainActor
    func accountChangeRequestsRefresh() {
        let notifier = TestAccountChangeNotifier()
        var refreshes = 0
        let monitor = IdentityGateAccountMonitor(notifier: notifier) {
            refreshes += 1
        }

        notifier.sendChange()

        #expect(refreshes == 1)
        withExtendedLifetime(monitor) {}
    }
}

private struct IdentityGateMatrixCase: CustomTestStringConvertible {
    let selection: ProfileSelection
    let session: AppleSessionAvailability
    let iCloud: DeviceICloudAvailability
    let expected: AppleProfileGateState

    var testDescription: String { "\(selection)-\(session)-\(iCloud)" }
}

private let identityGateMatrix: [IdentityGateMatrixCase] = [
    .init(selection: .local, session: .valid, iCloud: .available, expected: .local),
    .init(selection: .local, session: .valid, iCloud: .unavailable, expected: .local),
    .init(selection: .local, session: .valid, iCloud: .temporarilyUnavailable, expected: .local),
    .init(selection: .local, session: .missing, iCloud: .available, expected: .local),
    .init(selection: .local, session: .missing, iCloud: .unavailable, expected: .local),
    .init(selection: .local, session: .missing, iCloud: .temporarilyUnavailable, expected: .local),
    .init(selection: .local, session: .temporarilyUnavailable, iCloud: .available, expected: .local),
    .init(selection: .local, session: .temporarilyUnavailable, iCloud: .unavailable, expected: .local),
    .init(selection: .local, session: .temporarilyUnavailable, iCloud: .temporarilyUnavailable, expected: .local),
    .init(selection: .apple, session: .valid, iCloud: .available, expected: .appleReady),
    .init(selection: .apple, session: .valid, iCloud: .unavailable, expected: .appleNeedsICloud),
    .init(selection: .apple, session: .valid, iCloud: .temporarilyUnavailable, expected: .temporarilyUnavailable),
    .init(selection: .apple, session: .missing, iCloud: .available, expected: .appleNeedsSignIn),
    .init(selection: .apple, session: .missing, iCloud: .unavailable, expected: .appleNeedsSignIn),
    .init(selection: .apple, session: .missing, iCloud: .temporarilyUnavailable, expected: .appleNeedsSignIn),
    .init(selection: .apple, session: .temporarilyUnavailable, iCloud: .available, expected: .temporarilyUnavailable),
    .init(selection: .apple, session: .temporarilyUnavailable, iCloud: .unavailable, expected: .appleNeedsICloud),
    .init(selection: .apple, session: .temporarilyUnavailable, iCloud: .temporarilyUnavailable, expected: .temporarilyUnavailable),
]

@MainActor
@Suite("Apple credential validation")
struct AppleCredentialValidationTests {
    @Test("revocation closes the workspace before clearing only its saved session")
    func revocationInvalidatesSessionWithoutCloudCacheCleanup() async throws {
        let store = RecordingSessionStore()
        try store.save(AppleSession(userIdentifier: "apple-user"))
        let source = LiveIdentityGateSource(
            sessionStore: store,
            credentialChecker: StaticCredentialChecker(state: .revoked),
            iCloudChecker: StaticICloudChecker()
        )
        let profileSession = InMemoryProfileSession(initialKind: .cloud)
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            invalidSessionCleaner: { try store.removeSession() },
            notifier: TestAccountChangeNotifier()
        )

        while controller.state != .appleNeedsSignIn { await Task.yield() }

        #expect(profileSession.activeKind == .local)
        #expect(store.savedSession == nil)
    }

    @Test("revocation marks the saved session for ordered controller cleanup")
    func revocationDefersKeychainRemovalToController() async {
        let store = RemovalFailingSessionStore()
        let source = LiveIdentityGateSource(
            sessionStore: store,
            credentialChecker: StaticCredentialChecker(state: .revoked),
            iCloudChecker: StaticICloudChecker()
        )

        let snapshot = await source.refresh()

        #expect(snapshot.session == .missing)
        #expect(snapshot.shouldInvalidateStoredSession)
        #expect((try? store.loadSession()) != nil)
    }

    @Test("revocation keeps the saved session when closing the cloud workspace fails")
    func revocationDoesNotRemoveSessionBeforeWorkspaceCloses() async throws {
        let store = RecordingSessionStore()
        try store.save(AppleSession(userIdentifier: "apple-user"))
        let source = LiveIdentityGateSource(
            sessionStore: store,
            credentialChecker: StaticCredentialChecker(state: .revoked),
            iCloudChecker: StaticICloudChecker()
        )
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: FailingProfileSession(),
            invalidSessionCleaner: { try store.removeSession() },
            notifier: TestAccountChangeNotifier()
        )

        while controller.state == .temporarilyUnavailable && controller.appleSession == .temporarilyUnavailable {
            await Task.yield()
        }

        #expect(controller.state == .temporarilyUnavailable)
        #expect(store.savedSession != nil)
    }
    @Test("revoked and missing credentials invalidate the saved Apple session")
    func revokedOrMissingCredentialsAreNotValidSessions() async {
        let validator = AppleSessionValidator(
            credentialChecker: StaticCredentialChecker(state: .revoked)
        )
        let session = AppleSession(userIdentifier: "apple-user")

        #expect(await validator.availability(for: session) == .missing)
        #expect(await AppleSessionValidator(
            credentialChecker: StaticCredentialChecker(state: .notFound)
        ).availability(for: session) == .missing)
    }

    @Test("temporary credential validation failure preserves the workspace")
    func temporaryCredentialFailureIsNotLogout() async {
        let validator = AppleSessionValidator(
            credentialChecker: StaticCredentialChecker(state: .temporarilyUnavailable)
        )

        #expect(
            await validator.availability(for: AppleSession(userIdentifier: "apple-user"))
                == .temporarilyUnavailable
        )
    }
}

@MainActor
@Suite("Live identity gate controller")
struct IdentityGateControllerTests {
    @Test("a temporary identity outage keeps explicit Apple-profile logout available")
    func temporaryIdentityOutageKeepsLogoutAvailable() async throws {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: InMemoryProfileSession(),
            logoutCoordinator: RetryableLogoutCoordinator(),
            notifier: TestAccountChangeNotifier(),
            maximumAutomaticRetries: 0
        )
        while controller.state != .appleReady { await Task.yield() }

        source.snapshot = .init(session: .temporarilyUnavailable, iCloud: .available)
        controller.refresh()
        while controller.appleSession != .temporarilyUnavailable { await Task.yield() }

        #expect(controller.isAppleProfileLogoutAvailable)

        controller.logout()
        #expect(!controller.isAppleProfileLogoutAvailable)
    }

    @Test("the controller opens cloud only for both gates and preserves it during a temporary failure")
    func controllerDrivesProfileSession() async throws {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let profileSession = InMemoryProfileSession()
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            notifier: TestAccountChangeNotifier()
        )
        while controller.state != .appleReady { await Task.yield() }
        #expect(profileSession.activeKind == .cloud)
        #expect(controller.isAppleWorkspaceAccessGranted)

        source.snapshot = .init(session: .valid, iCloud: .temporarilyUnavailable)
        controller.refresh()
        while controller.iCloud != .temporarilyUnavailable { await Task.yield() }
        #expect(controller.state == .temporarilyUnavailable)
        #expect(profileSession.activeKind == .cloud)
        #expect(controller.isAppleWorkspaceAccessGranted)

        source.snapshot = .init(session: .missing, iCloud: .available)
        controller.refresh()
        while controller.state != .appleNeedsSignIn { await Task.yield() }
        #expect(profileSession.activeKind == .local)
        #expect(!controller.isAppleWorkspaceAccessGranted)
    }

    @Test("the first identity check settles only after its result is applied")
    func firstCheckSettlesAfterApplying() async {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let profileSession = InMemoryProfileSession()
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            notifier: TestAccountChangeNotifier()
        )
        #expect(controller.hasSettledFirstCheck == false)

        while controller.hasSettledFirstCheck == false { await Task.yield() }

        #expect(profileSession.activeKind == .cloud)
        #expect(controller.state == .appleReady)
    }

    @Test("a temporary failure also settles the first identity check")
    func temporaryFailureSettlesFirstCheck() async {
        let source = MutableIdentityGateSource(snapshot: .init(session: .temporarilyUnavailable, iCloud: .available))
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: InMemoryProfileSession(),
            notifier: TestAccountChangeNotifier(),
            retryScheduler: TestIdentityGateRetryScheduler()
        )

        while controller.hasSettledFirstCheck == false { await Task.yield() }

        #expect(controller.state == .temporarilyUnavailable)
    }

    @Test("the workspace shows at once without a saved Apple session, otherwise once the check settles or the wait is over", arguments: [
        (ProfileSelection.local, true, false, false, true),
        (ProfileSelection.apple, false, false, false, true),
        (ProfileSelection.apple, true, false, false, false),
        (ProfileSelection.apple, true, true, false, true),
        (ProfileSelection.apple, true, false, true, true),
    ])
    func launchReadiness(selection: ProfileSelection, storedSession: Bool, settled: Bool, waitExpired: Bool, expected: Bool) {
        let ready = WorkspaceLaunchReadiness.isReady(
            selection: selection,
            hasStoredAppleSession: storedSession,
            firstCheckSettled: settled,
            waitExpired: waitExpired
        )
        #expect(ready == expected)
    }

    @Test("only a saved or unreadable Apple session counts as possibly opening the Apple workspace")
    func storedAppleSessionAtLaunch() {
        let store = RecordingSessionStore()
        #expect(WorkspaceLaunchReadiness.hasStoredAppleSession(in: store) == false)

        store.savedSession = AppleSession(userIdentifier: "apple-user")
        #expect(WorkspaceLaunchReadiness.hasStoredAppleSession(in: store))

        #expect(WorkspaceLaunchReadiness.hasStoredAppleSession(in: UnreadableSessionStore()))
    }

    @Test("only finished iCloud imports count as incoming changes")
    func unrelatedNotificationsAreNoImports() {
        #expect(WorkspaceSyncEvents.isFinishedImport(Notification(name: .init("Beliebig"))) == false)
        #expect(WorkspaceSyncEvents.isFinishedImport(Notification(name: .init("Beliebig"), userInfo: ["event": "import"])) == false)
    }

    @Test("remote store changes match only the active store URL")
    func remoteChangeMatchesActiveStoreURLOnly() {
        let cloudURL = URL(fileURLWithPath: "/tmp/Boardify/Cloud.store")
        let unstandardizedCloudURL = URL(fileURLWithPath: "/tmp/Boardify/sub/../Cloud.store")
        let localURL = URL(fileURLWithPath: "/tmp/Boardify/Local.store")

        let matching = Notification(
            name: .NSPersistentStoreRemoteChange,
            userInfo: [NSPersistentStoreURLKey: unstandardizedCloudURL]
        )
        let otherStore = Notification(
            name: .NSPersistentStoreRemoteChange,
            userInfo: [NSPersistentStoreURLKey: localURL]
        )
        let withoutURL = Notification(name: .NSPersistentStoreRemoteChange)

        #expect(WorkspaceSyncEvents.isRemoteChange(matching, forStoreURL: cloudURL))
        #expect(WorkspaceSyncEvents.isRemoteChange(otherStore, forStoreURL: cloudURL) == false)
        #expect(WorkspaceSyncEvents.isRemoteChange(withoutURL, forStoreURL: cloudURL) == false)
        #expect(WorkspaceSyncEvents.isRemoteChange(matching, forStoreURL: nil) == false)
    }

    @Test("remote store changes posted off the main thread deliver on MainActor and drop stale profile switches")
    @MainActor
    func incomingReloadPublisherDeliversOnMainActorAndRespectsProfileSwitch() async throws {
        @MainActor
        final class SessionBox {
            var isCloudActive = true
            var activeStoreURL: URL?
            var deliveredOnMain: [Bool] = []
        }

        let center = NotificationCenter()
        let cloudURL = URL(fileURLWithPath: "/tmp/Boardify/Cloud.store")
        let otherURL = URL(fileURLWithPath: "/tmp/Boardify/Local.store")
        let state = SessionBox()
        state.activeStoreURL = cloudURL

        let cancellable = WorkspaceSyncEvents.incomingReloadPublisher(
            center: center,
            debounce: .milliseconds(40),
            isCloudActive: { state.isCloudActive },
            activeStoreURL: { state.activeStoreURL }
        ).sink { _ in
            state.deliveredOnMain.append(Thread.isMainThread)
        }
        defer { cancellable.cancel() }

        // 1. Matching store posted from a background thread delivers on main thread.
        await Task.detached {
            center.post(name: .NSPersistentStoreRemoteChange, object: nil, userInfo: [NSPersistentStoreURLKey: cloudURL])
        }.value
        try await Task.sleep(for: .milliseconds(120))
        #expect(state.deliveredOnMain == [true])

        // 2. Foreign store URL posted from background does not deliver.
        await Task.detached {
            center.post(name: .NSPersistentStoreRemoteChange, object: nil, userInfo: [NSPersistentStoreURLKey: otherURL])
        }.value
        try await Task.sleep(for: .milliseconds(120))
        #expect(state.deliveredOnMain.count == 1)

        // 3. Local profile active does not deliver.
        state.isCloudActive = false
        await Task.detached {
            center.post(name: .NSPersistentStoreRemoteChange, object: nil, userInfo: [NSPersistentStoreURLKey: cloudURL])
        }.value
        try await Task.sleep(for: .milliseconds(120))
        #expect(state.deliveredOnMain.count == 1)

        // 4. Switching away from cloud during the debounce window drops the delayed reload.
        state.isCloudActive = true
        state.activeStoreURL = cloudURL
        await Task.detached {
            center.post(name: .NSPersistentStoreRemoteChange, object: nil, userInfo: [NSPersistentStoreURLKey: cloudURL])
        }.value
        try await Task.sleep(for: .milliseconds(10))
        state.isCloudActive = false
        try await Task.sleep(for: .milliseconds(120))
        #expect(state.deliveredOnMain.count == 1)
    }

    @Test("a failed revocation fallback immediately revokes access and retries cleanup")
    func revocationFallbackFailureRevokesAccessBeforeWorkspaceSwitch() async throws {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let profileSession = OneTimeFailingProfileSession(
            session: InMemoryProfileSession(),
            failingState: .appleNeedsSignIn
        )
        let sessionStore = RecordingSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user"))
        let retryScheduler = TestIdentityGateRetryScheduler()
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            invalidSessionCleaner: { try sessionStore.removeSession() },
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler
        )
        while !controller.isAppleWorkspaceAccessGranted { await Task.yield() }

        source.snapshot = .init(
            session: .missing,
            iCloud: .available,
            shouldInvalidateStoredSession: true
        )
        controller.refresh()
        while retryScheduler.pendingCount != 1 { await Task.yield() }

        #expect(!controller.isAppleWorkspaceAccessGranted)
        #expect(profileSession.activeKind == .cloud)
        #expect(sessionStore.savedSession != nil)

        retryScheduler.runNext()
        while controller.state != .appleNeedsSignIn { await Task.yield() }

        #expect(!controller.isAppleWorkspaceAccessGranted)
        #expect(profileSession.activeKind == .local)
        #expect(sessionStore.savedSession == nil)
    }

    @Test("an iCloud fallback failure immediately revokes access and retries")
    func iCloudFallbackFailureRevokesAccessBeforeWorkspaceSwitch() async throws {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let profileSession = OneTimeFailingProfileSession(
            session: InMemoryProfileSession(),
            failingState: .appleNeedsICloud
        )
        let retryScheduler = TestIdentityGateRetryScheduler()
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler
        )
        while !controller.isAppleWorkspaceAccessGranted { await Task.yield() }

        source.snapshot = .init(session: .valid, iCloud: .unavailable)
        controller.refresh()
        while retryScheduler.pendingCount != 1 { await Task.yield() }

        #expect(!controller.isAppleWorkspaceAccessGranted)
        #expect(profileSession.activeKind == .cloud)

        retryScheduler.runNext()
        while controller.state != .appleNeedsICloud { await Task.yield() }

        #expect(profileSession.activeKind == .local)
        #expect(!controller.isAppleWorkspaceAccessGranted)
    }
    @Test("only the newest concurrent refresh publishes its result")
    func newestRefreshWins() async {
        let source = DeferredIdentityGateSource()
        let controller = AppleProfileIdentityController(
            source: source,
            notifier: TestAccountChangeNotifier()
        )

        let initial = controller.currentRefreshTask
        controller.refresh()
        let second = controller.currentRefreshTask
        controller.refresh()
        let newest = controller.currentRefreshTask
        while source.pendingCount < 3 {
            await Task.yield()
        }
        source.resolve(index: 2, with: .init(session: .valid, iCloud: .available))
        source.resolve(index: 0, with: .init(session: .missing, iCloud: .unavailable))
        source.resolve(index: 1, with: .init(session: .missing, iCloud: .unavailable))
        // Wait for every refresh, the superseded ones included, so a late older result
        // would have had its chance to overwrite the newest one.
        for task in [newest, initial, second] {
            await task?.value
        }

        #expect(controller.state == .appleReady)
    }

    @Test("an account notification causes a fresh evaluation")
    func accountNotificationRefreshesLiveController() async {
        let notifier = TestAccountChangeNotifier()
        let source = CountingIdentityGateSource()
        let controller = AppleProfileIdentityController(source: source, notifier: notifier)
        while source.count < 1 {
            await Task.yield()
        }
        let baseline = source.count

        notifier.sendChange()
        while source.count < baseline + 1 {
            await Task.yield()
        }

        #expect(source.count == baseline + 1)
        withExtendedLifetime(controller) {}
    }

    @Test("a temporary identity failure retries through an injected scheduler and publishes recovery")
    func temporaryIdentityFailureRetriesAndPublishesRecovery() async {
        let source = SequencedIdentityGateSource(snapshots: [
            .init(session: .temporarilyUnavailable, iCloud: .available),
            .init(session: .valid, iCloud: .available),
        ])
        let retryScheduler = TestIdentityGateRetryScheduler()
        let controller = AppleProfileIdentityController(
            source: source,
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler
        )

        while retryScheduler.pendingCount != 1 { await Task.yield() }
        #expect(controller.state == .temporarilyUnavailable)
        #expect(retryScheduler.delays == [.seconds(5)])

        retryScheduler.runNext()
        while source.refreshCount < 2 { await Task.yield() }

        #expect(controller.state == .appleReady)
        #expect(retryScheduler.pendingCount == 0)
    }

    @Test("a failed cloud opening retries and grants access only after a successful apply")
    func cloudOpeningFailureRetriesBeforeGrantingAccess() async throws {
        let source = SequencedIdentityGateSource(snapshots: [
            .init(session: .valid, iCloud: .available),
            .init(session: .valid, iCloud: .available),
        ])
        let profileSession = OneTimeFailingProfileSession(
            session: InMemoryProfileSession(),
            failingState: .appleReady
        )
        let retryScheduler = TestIdentityGateRetryScheduler()
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler
        )

        while retryScheduler.pendingCount != 1 { await Task.yield() }
        #expect(controller.state == .temporarilyUnavailable)
        #expect(!controller.isAppleWorkspaceAccessGranted)
        #expect(profileSession.activeKind == .local)

        retryScheduler.runNext()
        while controller.state != .appleReady { await Task.yield() }

        #expect(controller.isAppleWorkspaceAccessGranted)
        #expect(profileSession.activeKind == .cloud)
    }

    @Test(
        "a workspace opened from the local cloud store grants access, waits for sync and retries",
        arguments: [
            IdentityGateSnapshot(session: .valid, iCloud: .available),
            IdentityGateSnapshot(session: .temporarilyUnavailable, iCloud: .available),
            IdentityGateSnapshot(session: .valid, iCloud: .temporarilyUnavailable),
        ]
    )
    func workspaceOpenedFromCacheWaitsForSync(snapshot: IdentityGateSnapshot) async {
        let source = MutableIdentityGateSource(snapshot: snapshot)
        let profileSession = ResultProfileSession(
            resultForReady: .openedCloudFromCache,
            resultWhileUnavailable: .openedCloudFromCache
        )
        let retryScheduler = TestIdentityGateRetryScheduler()
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler
        )

        while retryScheduler.pendingCount != 1 { await Task.yield() }

        #expect(controller.state == .temporarilyUnavailable)
        #expect(controller.isAppleWorkspaceAccessGranted)
        #expect(controller.hasSettledFirstCheck)
    }

    @Test("a workspace that closes unconfirmed revokes access, waits for sync and retries")
    func unconfirmedWorkspaceCloseRevokesAccess() async {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let profileSession = ResultProfileSession(resultForReady: .closedUnconfirmedWorkspace)
        let retryScheduler = TestIdentityGateRetryScheduler()
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler
        )

        while retryScheduler.pendingCount != 1 { await Task.yield() }

        #expect(controller.state == .temporarilyUnavailable)
        #expect(!controller.isAppleWorkspaceAccessGranted)
        #expect(controller.hasSettledFirstCheck)
    }

    @Test("a cloud store bound to another workspace keeps access closed and asks for a reset once")
    func foreignCloudStoreAsksForReset() async {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let profileSession = ResultProfileSession(resultForReady: .refusedForeignCloudStore)
        let retryScheduler = TestIdentityGateRetryScheduler()
        let coordinator = RetryableLogoutCoordinator()
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            logoutCoordinator: coordinator,
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler
        )

        while !controller.hasSettledFirstCheck { await Task.yield() }

        // An answer, not an outage: no automatic retry, and signing out stays available.
        #expect(controller.state == .appleReady)
        #expect(!controller.isAppleWorkspaceAccessGranted)
        #expect(controller.needsCloudStoreReset)
        #expect(retryScheduler.pendingCount == 0)
        #expect(controller.isAppleProfileLogoutAvailable)

        controller.logout(confirmingLossOfUnsyncedChanges: true)

        #expect(coordinator.logoutCount == 1)
        #expect(!controller.needsCloudStoreReset)
    }

    @Test("an unverified cloud store is never removed without the user's confirmation")
    func unverifiedCloudStoreNeedsConfirmedRemoval() async {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let coordinator = RetryableLogoutCoordinator()
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: ResultProfileSession(resultForReady: .refusedForeignCloudStore),
            logoutCoordinator: coordinator,
            notifier: TestAccountChangeNotifier(),
            maximumAutomaticRetries: 0
        )
        while !controller.needsCloudStoreReset { await Task.yield() }

        controller.logout()
        controller.reloadCloudStore(confirmingLossOfUnsyncedChanges: false)

        // It may hold changes that never reached iCloud: nothing ran, the profile stays Apple.
        #expect(coordinator.logoutCount == 0)
        #expect(coordinator.discardCount == 0)
        #expect(controller.selection == .apple)
        #expect(controller.needsCloudStoreReset)
    }

    @Test("a confirmed reload removes the unverified store, keeps the sign-in and opens the workspace fresh")
    func confirmedReloadOpensWorkspaceFresh() async {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let profileSession = ResultProfileSession(resultForReady: .refusedForeignCloudStore)
        let coordinator = RetryableLogoutCoordinator()
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            logoutCoordinator: coordinator,
            notifier: TestAccountChangeNotifier(),
            maximumAutomaticRetries: 0
        )
        while !controller.needsCloudStoreReset { await Task.yield() }

        // After the removal the next check finds a new store and opens the workspace.
        profileSession.resultForReady = .openedCloud
        controller.reloadCloudStore(confirmingLossOfUnsyncedChanges: true)
        while !controller.isAppleWorkspaceAccessGranted { await Task.yield() }

        #expect(coordinator.discardCount == 1)
        #expect(coordinator.logoutCount == 0)
        #expect(controller.selection == .apple)
        #expect(!controller.needsCloudStoreReset)
        #expect(!controller.cloudStoreReloadFailed)
    }

    @Test("a reload that cannot remove the store keeps it closed and can run again")
    func failedReloadKeepsStoreClosed() async {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let coordinator = RetryableLogoutCoordinator()
        coordinator.discardError = AppleLogoutError.cacheCleanupFailed
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: ResultProfileSession(resultForReady: .refusedForeignCloudStore),
            logoutCoordinator: coordinator,
            notifier: TestAccountChangeNotifier(),
            maximumAutomaticRetries: 0
        )
        while !controller.needsCloudStoreReset { await Task.yield() }

        controller.reloadCloudStore(confirmingLossOfUnsyncedChanges: true)

        #expect(controller.cloudStoreReloadFailed)
        #expect(controller.needsCloudStoreReset)
        #expect(!controller.isAppleWorkspaceAccessGranted)

        coordinator.discardError = nil
        controller.reloadCloudStore(confirmingLossOfUnsyncedChanges: true)

        #expect(coordinator.discardCount == 2)
        #expect(!controller.cloudStoreReloadFailed)
    }

    @Test("a cloud store that opens again clears the reset request")
    func openedCloudStoreClearsResetRequest() async {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let profileSession = ResultProfileSession(resultForReady: .refusedForeignCloudStore)
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            notifier: TestAccountChangeNotifier(),
            maximumAutomaticRetries: 0
        )
        while !controller.needsCloudStoreReset { await Task.yield() }

        profileSession.resultForReady = .openedCloud
        controller.refresh()
        while !controller.isAppleWorkspaceAccessGranted { await Task.yield() }

        #expect(!controller.needsCloudStoreReset)
    }

    @Test("appleReady without an opened cloud workspace does not grant Apple access")
    func appleReadyWithoutOpenedCloudDoesNotGrantAccess() async throws {
        let source = MutableIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available))
        let profileSession = ResultProfileSession(resultForReady: .keptLocal)
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: profileSession,
            notifier: TestAccountChangeNotifier(),
            maximumAutomaticRetries: 0
        )

        while controller.state != .appleReady { await Task.yield() }

        #expect(controller.state == .appleReady)
        #expect(!controller.isAppleWorkspaceAccessGranted)
        #expect(profileSession.lastApplied == .appleReady)
    }

    @Test("logout invalidates an in-flight production activation before cloud can reopen")
    func logoutInvalidatesInFlightProductionActivation() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyIdentityLease-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cloud = root.appendingPathComponent("Cloud.store")
        try Data("cloud".utf8).write(to: cloud)

        let profile = AppleWorkspaceProfile(
            displayName: "Apple",
            transferStatus: .startedWithoutCopy
        )
        let gateway = DeferredIdentityCanonicalGateway(profile: profile)
        let provider = IdentityLeaseStoreProvider()
        let profileSession = try ProfileSession(provider: provider.open)
        let appleSession = ProductionAppleProfileSession(
            profileSession: profileSession,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: gateway)
        )
        let sessionStore = RecordingSessionStore()
        try sessionStore.save(AppleSession(userIdentifier: "apple-user"))
        let source = DeferredIdentityGateSource()
        let controller = AppleProfileIdentityController(
            source: source,
            profileSession: appleSession,
            logoutCoordinator: AppleLogoutCoordinator(
                closeAppleWorkspace: { try appleSession.closeAppleWorkspace() },
                sessionStore: sessionStore,
                cacheCleaner: ScopedCloudStoreCacheCleaner(
                    rootDirectory: root,
                    cloudStoreFileName: "Cloud.store"
                )
            ),
            notifier: TestAccountChangeNotifier(),
            maximumAutomaticRetries: 0
        )

        while source.pendingCount < 1 {
            await Task.yield()
        }
        source.resolve(index: 0, with: .init(session: .valid, iCloud: .available))
        while await gateway.waitingCount == 0 {
            await Task.yield()
        }

        controller.logout()
        await gateway.releaseFetch()
        await Task.yield()
        await Task.yield()

        #expect(controller.state == .local)
        #expect(!controller.isAppleWorkspaceAccessGranted)
        #expect(profileSession.activeKind == .local)
        #expect(provider.openedKinds == [.local])
        #expect(!FileManager.default.fileExists(atPath: cloud.path))
    }

    @Test("a failed invalid-session cleanup retries without restoring cloud access")
    func invalidSessionCleanupFailureRetriesWithoutRestoringAccess() async {
        let source = SequencedIdentityGateSource(snapshots: [
            .init(session: .missing, iCloud: .available, shouldInvalidateStoredSession: true),
            .init(session: .missing, iCloud: .available, shouldInvalidateStoredSession: true),
        ])
        let cleaner = OneTimeFailingSessionCleaner()
        let retryScheduler = TestIdentityGateRetryScheduler()
        let controller = AppleProfileIdentityController(
            source: source,
            invalidSessionCleaner: { try cleaner.removeSession() },
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler
        )

        while retryScheduler.pendingCount != 1 { await Task.yield() }
        #expect(controller.state == .temporarilyUnavailable)
        #expect(!controller.isAppleWorkspaceAccessGranted)

        retryScheduler.runNext()
        while controller.state != .appleNeedsSignIn { await Task.yield() }

        #expect(cleaner.attempts == 2)
        #expect(!controller.isAppleWorkspaceAccessGranted)
    }

    @Test("a missing invalid-session cleaner schedules the bounded retry")
    func missingInvalidSessionCleanerSchedulesRetry() async {
        let source = StaticIdentityGateSource(
            snapshot: .init(session: .missing, iCloud: .available, shouldInvalidateStoredSession: true)
        )
        let retryScheduler = TestIdentityGateRetryScheduler()
        let controller = AppleProfileIdentityController(
            source: source,
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler
        )

        while controller.appleSession != .missing { await Task.yield() }

        #expect(controller.state == .temporarilyUnavailable)
        #expect(retryScheduler.pendingCount == 1)
        #expect(!controller.isAppleWorkspaceAccessGranted)
    }

    @Test("a newer refresh invalidates a pending automatic retry")
    func newerRefreshInvalidatesPendingAutomaticRetry() async {
        let source = SequencedIdentityGateSource(snapshots: [
            .init(session: .temporarilyUnavailable, iCloud: .available),
            .init(session: .valid, iCloud: .available),
            .init(session: .missing, iCloud: .unavailable),
        ])
        let retryScheduler = TestIdentityGateRetryScheduler()
        let controller = AppleProfileIdentityController(
            source: source,
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler
        )

        while retryScheduler.pendingCount != 1 { await Task.yield() }

        controller.refresh()
        while source.refreshCount < 2 { await Task.yield() }

        retryScheduler.runNext()
        await Task.yield()

        #expect(source.refreshCount == 2)
        #expect(controller.state == .appleReady)
    }

    @Test("logout invalidates a pending automatic retry")
    func logoutInvalidatesPendingAutomaticRetry() async {
        let source = SequencedIdentityGateSource(snapshots: [
            .init(session: .temporarilyUnavailable, iCloud: .available),
        ])
        let retryScheduler = TestIdentityGateRetryScheduler()
        let controller = AppleProfileIdentityController(
            source: source,
            logoutCoordinator: RetryableLogoutCoordinator(),
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler
        )

        while retryScheduler.pendingCount != 1 { await Task.yield() }
        controller.logout()
        retryScheduler.runNext()
        await Task.yield()

        #expect(source.refreshCount == 1)
        #expect(controller.state == .local)
        #expect(!controller.isAppleWorkspaceAccessGranted)
    }

    @Test("persistent temporary failures stop after the configured automatic retry limit")
    func persistentTemporaryFailuresStopAtAutomaticRetryLimit() async {
        let source = TemporarilyUnavailableIdentityGateSource()
        let retryScheduler = TestIdentityGateRetryScheduler()
        let controller = AppleProfileIdentityController(
            source: source,
            notifier: TestAccountChangeNotifier(),
            retryScheduler: retryScheduler,
            maximumAutomaticRetries: 2
        )

        while retryScheduler.pendingCount != 1 { await Task.yield() }
        retryScheduler.runNext()
        while source.refreshCount < 2 || retryScheduler.pendingCount != 1 { await Task.yield() }
        retryScheduler.runNext()
        while source.refreshCount < 3 { await Task.yield() }
        await Task.yield()

        #expect(source.refreshCount == 3)
        #expect(retryScheduler.pendingCount == 0)
        withExtendedLifetime(controller) {}
    }
}

@Suite("Apple sign-in session handoff")
struct AppleSignInSessionHandlerTests {
    @Test("a successful Apple sign-in stores only the stable user identifier")
    func successfulSignInStoresSession() throws {
        let store = RecordingSessionStore()
        let handler = AppleSignInSessionHandler(sessionStore: store)

        try handler.completeSignIn(userIdentifier: "stable-apple-user")

        #expect(store.savedSession == AppleSession(userIdentifier: "stable-apple-user"))
    }
}

@Suite("Apple logout")
struct AppleLogoutTests {
    @Test("logout removes only the local cloud cache")
    func logoutRemovesOnlyCloudCache() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let local = root.appendingPathComponent("Local.store")
        let cloud = root.appendingPathComponent("Cloud.store")
        try Data("local".utf8).write(to: local)
        try Data("cloud".utf8).write(to: cloud)

        let cleaner = ScopedCloudStoreCacheCleaner(rootDirectory: root)
        try cleaner.removeCloudCache()

        #expect(FileManager.default.fileExists(atPath: local.path))
        #expect(!FileManager.default.fileExists(atPath: cloud.path))
    }

    @Test("logout switches to local and removes only cloud store sidecars")
    @MainActor
    func logoutLeavesLocalStoreAndRemovesBoundedCloudArtifacts() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let local = root.appendingPathComponent("Local.store")
        let cloud = root.appendingPathComponent("Cloud.store")
        let cloudWAL = root.appendingPathComponent("Cloud.store-wal")
        let unrelated = root.appendingPathComponent("Cloud-backup.store")
        for file in [local, cloud, cloudWAL, unrelated] {
            try Data("workspace".utf8).write(to: file)
        }
        let profileSession = InMemoryProfileSession()
        #expect(try await profileSession.apply(.appleReady) == .openedCloud)
        let coordinator = AppleLogoutCoordinator(
            closeAppleWorkspace: { try profileSession.closeAppleWorkspace() },
            sessionStore: RecordingSessionStore(),
            cacheCleaner: ScopedCloudStoreCacheCleaner(rootDirectory: root)
        )

        try coordinator.logout()

        #expect(profileSession.activeKind == .local)
        #expect(FileManager.default.fileExists(atPath: local.path))
        #expect(!FileManager.default.fileExists(atPath: cloud.path))
        #expect(!FileManager.default.fileExists(atPath: cloudWAL.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
    }

    @Test("logout removes only the cloud store's external-storage support artifact")
    func logoutRemovesCloudExternalStorageSupportArtifactOnly() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent(".Cloud.store_SUPPORT", isDirectory: true)
        let unrelatedSupport = root.appendingPathComponent(".Other.store_SUPPORT", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelatedSupport, withIntermediateDirectories: true)

        let cleaner = ScopedCloudStoreCacheCleaner(rootDirectory: root)
        try cleaner.removeCloudCache()

        #expect(!FileManager.default.fileExists(atPath: support.path))
        #expect(FileManager.default.fileExists(atPath: unrelatedSupport.path))
    }

    @Test("logout closes the Apple workspace before clearing session and cache")
    @MainActor
    func logoutOrdersBoundedCleanup() throws {
        let trace = LogoutTrace()
        let coordinator = AppleLogoutCoordinator(
            closeAppleWorkspace: { trace.events.append("close") },
            sessionStore: TraceSessionStore(trace: trace),
            cacheCleaner: TraceCacheCleaner(trace: trace)
        )

        try coordinator.logout()

        #expect(trace.events == ["close", "session", "cache"])
    }

    @Test("logout replaces the Today snapshot after closing the Apple workspace")
    @MainActor
    func logoutSanitizesWidgetSnapshot() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshotStore = TodaySnapshotStore(
            rootDirectory: root.appendingPathComponent("Widget", isDirectory: true)
        )
        var appleSnapshot = TodaySnapshot.notReady(at: Date(timeIntervalSince1970: 100))
        appleSnapshot.scope = WorkspaceScope(kind: .cloud, workspaceID: UUID())
        appleSnapshot.dueToday = TodaySnapshotTaskList(
            items: [TodaySnapshotTask(id: UUID(), title: "Private cloud value", projectTitle: "Apple", priority: .none, dueDay: .distantPast)],
            totalCount: 1
        )
        try snapshotStore.write(appleSnapshot)
        let trace = LogoutTrace()
        let coordinator = AppleLogoutCoordinator(
            closeAppleWorkspace: { trace.events.append("close") },
            sessionStore: TraceSessionStore(trace: trace),
            cacheCleaner: TraceCacheCleaner(trace: trace),
            artifactCleaners: [snapshotStore]
        )

        try coordinator.logout()

        let sanitized = snapshotStore.read()
        #expect(trace.events == ["close", "session", "cache"])
        #expect(sanitized?.scope == nil)
        #expect(sanitized?.dueToday.items.isEmpty == true)
    }

    @Test("a session cleanup failure still attempts cloud-cache cleanup")
    @MainActor
    func logoutAttemptsBothCleanupStepsAfterClose() {
        let trace = LogoutTrace()
        let coordinator = AppleLogoutCoordinator(
            closeAppleWorkspace: { trace.events.append("close") },
            sessionStore: FailingSessionStore(trace: trace),
            cacheCleaner: TraceCacheCleaner(trace: trace)
        )

        #expect(throws: AppleLogoutError.self) { try coordinator.logout() }
        #expect(trace.events == ["close", "session", "cache"])
    }

    @Test("a workspace close failure starts no deletion")
    @MainActor
    func logoutDoesNotCleanAfterWorkspaceCloseFailure() {
        let trace = LogoutTrace()
        let coordinator = AppleLogoutCoordinator(
            closeAppleWorkspace: { trace.events.append("close"); throw LogoutFailure.failed },
            sessionStore: TraceSessionStore(trace: trace),
            cacheCleaner: TraceCacheCleaner(trace: trace)
        )

        #expect(throws: AppleLogoutError.workspaceCloseFailed) { try coordinator.logout() }
        #expect(trace.events == ["close"])
    }

    @Test("logout returns the controller to local while preserving local data when cache cleanup fails")
    @MainActor
    func logoutCleanupFailureIsVisibleAndLeavesLocalWorkspaceActive() async throws {
        let profileSession = InMemoryProfileSession()
        #expect(try await profileSession.apply(.appleReady) == .openedCloud)
        let coordinator = AppleLogoutCoordinator(
            closeAppleWorkspace: { try profileSession.closeAppleWorkspace() },
            sessionStore: RecordingSessionStore(),
            cacheCleaner: FailingCacheCleaner()
        )
        let controller = AppleProfileIdentityController(
            source: StaticIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available)),
            profileSession: profileSession,
            logoutCoordinator: coordinator,
            notifier: TestAccountChangeNotifier()
        )

        controller.logout()

        #expect(profileSession.activeKind == .local)
        #expect(controller.state == .local)
        #expect(controller.appleSession == .missing)
        #expect(controller.logoutStatus == .cacheCleanupFailed)
    }

    @Test("a Keychain cleanup failure remains visible as an incomplete sign-out")
    @MainActor
    func logoutSessionFailureDoesNotPretendSignOutSucceeded() async throws {
        let profileSession = InMemoryProfileSession()
        #expect(try await profileSession.apply(.appleReady) == .openedCloud)
        let coordinator = AppleLogoutCoordinator(
            closeAppleWorkspace: { try profileSession.closeAppleWorkspace() },
            sessionStore: RemovalFailingSessionStore(),
            cacheCleaner: TraceCacheCleaner(trace: LogoutTrace())
        )
        let controller = AppleProfileIdentityController(
            source: StaticIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available)),
            profileSession: profileSession,
            logoutCoordinator: coordinator,
            notifier: TestAccountChangeNotifier()
        )
        while controller.appleSession != .valid { await Task.yield() }

        controller.logout()

        #expect(profileSession.activeKind == .local)
        #expect(controller.appleSession == .valid)
        #expect(controller.logoutStatus == .sessionCleanupFailed)
    }

    @Test("a failed cloud-cache cleanup can be retried")
    @MainActor
    func retryCloudCacheCleanupClearsTheVisibleFailure() {
        let coordinator = RetryableLogoutCoordinator()
        let controller = AppleProfileIdentityController(
            source: StaticIdentityGateSource(snapshot: .init(session: .valid, iCloud: .available)),
            logoutCoordinator: coordinator,
            notifier: TestAccountChangeNotifier()
        )
        coordinator.logoutError = AppleLogoutError.cacheCleanupFailed
        controller.logout()
        #expect(controller.logoutStatus == .cacheCleanupFailed)

        coordinator.logoutError = nil
        controller.retryCacheCleanup()

        #expect(coordinator.cacheRetryCount == 1)
        #expect(controller.logoutStatus == .idle)
    }
}

@MainActor
private final class TestAccountChangeNotifier: AccountChangeNotifying {
    private var callback: (@MainActor @Sendable () -> Void)?

    func observeAccountChanges(_ callback: @escaping @MainActor @Sendable () -> Void) -> any CancellableObservation {
        self.callback = callback
        return TestObservation()
    }

    func sendChange() { callback?() }
}

private final class TestObservation: CancellableObservation { func cancel() {} }

private final class LogoutTrace { var events: [String] = [] }

private struct TraceSessionStore: AppleSessionStoring {
    let trace: LogoutTrace
    func save(_ session: AppleSession) throws {}
    func loadSession() throws -> AppleSession? { nil }
    func removeSession() throws { trace.events.append("session") }
}

private struct TraceCacheCleaner: CloudWorkspaceCacheCleaning {
    let trace: LogoutTrace
    func removeCloudCache() throws { trace.events.append("cache") }
}

private struct FailingCacheCleaner: CloudWorkspaceCacheCleaning {
    func removeCloudCache() throws { throw LogoutFailure.failed }
}

@MainActor
private struct FailingProfileSession: AppleProfileSessionManaging {
    func apply(_ state: AppleProfileGateState) async throws -> AppleProfileSessionApplyResult {
        throw LogoutFailure.failed
    }
    func invalidatePendingActivations() {}
    func closeAppleWorkspace() throws { throw LogoutFailure.failed }
}

@MainActor
private final class InMemoryProfileSession: AppleProfileSessionManaging {
    private(set) var activeKind: InMemoryWorkspaceKind

    init(initialKind: InMemoryWorkspaceKind = .local) {
        self.activeKind = initialKind
    }

    func apply(_ state: AppleProfileGateState) async throws -> AppleProfileSessionApplyResult {
        switch state {
        case .appleReady:
            activeKind = .cloud
            return .openedCloud
        case .appleNeedsSignIn, .appleNeedsICloud, .local:
            try closeAppleWorkspace()
            return .keptLocal
        case .temporarilyUnavailable:
            return .unchanged
        }
    }

    func invalidatePendingActivations() {}

    func closeAppleWorkspace() throws {
        activeKind = .local
    }
}

private enum InMemoryWorkspaceKind: Equatable {
    case local
    case cloud
}

@MainActor
private final class OneTimeFailingProfileSession: AppleProfileSessionManaging {
    private let session: InMemoryProfileSession
    private let failingState: AppleProfileGateState
    private var failuresRemaining = 1

    var activeKind: InMemoryWorkspaceKind { session.activeKind }

    init(session: InMemoryProfileSession, failingState: AppleProfileGateState) {
        self.session = session
        self.failingState = failingState
    }

    func apply(_ state: AppleProfileGateState) async throws -> AppleProfileSessionApplyResult {
        if state == failingState, failuresRemaining > 0 {
            failuresRemaining -= 1
            throw LogoutFailure.failed
        }
        return try await session.apply(state)
    }

    func invalidatePendingActivations() {
        session.invalidatePendingActivations()
    }

    func closeAppleWorkspace() throws {
        try session.closeAppleWorkspace()
    }
}

@MainActor
private final class ResultProfileSession: AppleProfileSessionManaging {
    var resultForReady: AppleProfileSessionApplyResult
    private let resultWhileUnavailable: AppleProfileSessionApplyResult
    private(set) var lastApplied: AppleProfileGateState?

    init(
        resultForReady: AppleProfileSessionApplyResult,
        resultWhileUnavailable: AppleProfileSessionApplyResult = .unchanged
    ) {
        self.resultForReady = resultForReady
        self.resultWhileUnavailable = resultWhileUnavailable
    }

    func apply(_ state: AppleProfileGateState) async throws -> AppleProfileSessionApplyResult {
        lastApplied = state
        switch state {
        case .appleReady:
            return resultForReady
        case .appleNeedsSignIn, .appleNeedsICloud, .local:
            return .keptLocal
        case .temporarilyUnavailable:
            return resultWhileUnavailable
        }
    }

    func invalidatePendingActivations() {}
    func closeAppleWorkspace() throws {}
}

@MainActor
private final class IdentityLeaseStoreProvider {
    private(set) var openedKinds: [WorkspaceStoreKind] = []
    private var containers: [WorkspaceStoreKind: ModelContainer] = [:]

    func open(kind: WorkspaceStoreKind) throws -> ModelContainer {
        openedKinds.append(kind)
        if let existing = containers[kind] {
            return existing
        }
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

private actor DeferredIdentityCanonicalGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord?
    private(set) var waitingCount = 0
    private var continuation: CheckedContinuation<Void, Never>?

    init(profile: AppleWorkspaceProfile?) {
        record = profile.map(CanonicalAppleWorkspaceRecord.from)
    }

    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord? {
        waitingCount += 1
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
        return record
    }

    func releaseFetch() {
        continuation?.resume()
        continuation = nil
    }

    func saveCanonicalRecord(
        _ record: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) async throws -> CanonicalAppleWorkspaceRecord {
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
}

private final class OneTimeFailingSessionCleaner {
    private(set) var attempts = 0

    func removeSession() throws {
        attempts += 1
        if attempts == 1 {
            throw LogoutFailure.failed
        }
    }
}

@MainActor
private final class RetryableLogoutCoordinator: AppleLogoutCoordinating {
    var logoutError: Error?
    var discardError: Error?
    var cacheRetryCount = 0
    private(set) var logoutCount = 0
    private(set) var discardCount = 0

    func logout() throws {
        logoutCount += 1
        if let logoutError { throw logoutError }
    }

    func retryCacheCleanup() throws {
        cacheRetryCount += 1
        if let logoutError { throw logoutError }
    }

    func discardCloudStore() throws {
        discardCount += 1
        if let discardError { throw discardError }
    }

    func discardDeletedWorkspaceCopy() throws {
        discardCount += 1
        if let discardError { throw discardError }
    }
}

private enum LogoutFailure: Error { case failed }
private struct FailingSessionStore: AppleSessionStoring {
    let trace: LogoutTrace
    func save(_ session: AppleSession) throws {}
    func loadSession() throws -> AppleSession? { nil }
    func removeSession() throws { trace.events.append("session"); throw LogoutFailure.failed }
}

private struct RemovalFailingSessionStore: AppleSessionStoring {
    func save(_ session: AppleSession) throws {}
    func loadSession() throws -> AppleSession? { AppleSession(userIdentifier: "apple-user") }
    func removeSession() throws { throw LogoutFailure.failed }
}

private struct StaticCredentialChecker: AppleCredentialStateChecking {
    let state: AppleCredentialState
    func credentialState(for userIdentifier: String) async -> AppleCredentialState { state }
}

private struct StaticICloudChecker: CloudAccountStatusChecking {
    func accountAvailability() async -> DeviceICloudAvailability { .available }
}

private struct UnreadableSessionStore: AppleSessionStoring {
    func save(_ session: AppleSession) throws {}
    func loadSession() throws -> AppleSession? { throw LogoutFailure.failed }
    func removeSession() throws {}
}

private final class RecordingSessionStore: AppleSessionStoring {
    var savedSession: AppleSession?
    func save(_ session: AppleSession) throws { savedSession = session }
    func loadSession() throws -> AppleSession? { savedSession }
    func removeSession() throws { savedSession = nil }
}

@MainActor
private final class StaticIdentityGateSource: IdentityGateRefreshing {
    let snapshot: IdentityGateSnapshot
    init(snapshot: IdentityGateSnapshot) { self.snapshot = snapshot }
    func refresh() async -> IdentityGateSnapshot { snapshot }
}

@MainActor
private final class MutableIdentityGateSource: IdentityGateRefreshing {
    var snapshot: IdentityGateSnapshot
    init(snapshot: IdentityGateSnapshot) { self.snapshot = snapshot }
    func refresh() async -> IdentityGateSnapshot { snapshot }
}

@MainActor
private final class DeferredIdentityGateSource: IdentityGateRefreshing {
    private var continuations: [CheckedContinuation<IdentityGateSnapshot, Never>] = []

    func refresh() async -> IdentityGateSnapshot {
        await withCheckedContinuation { continuations.append($0) }
    }

    func resolve(index: Int, with snapshot: IdentityGateSnapshot) {
        continuations[index].resume(returning: snapshot)
    }

    var pendingCount: Int { continuations.count }
}

@MainActor
private final class CountingIdentityGateSource: IdentityGateRefreshing {
    var count = 0
    func refresh() async -> IdentityGateSnapshot {
        count += 1
        return .init(session: .missing, iCloud: .unavailable)
    }
}

@MainActor
private final class SequencedIdentityGateSource: IdentityGateRefreshing {
    private var snapshots: [IdentityGateSnapshot]
    private(set) var refreshCount = 0

    init(snapshots: [IdentityGateSnapshot]) {
        self.snapshots = snapshots
    }

    func refresh() async -> IdentityGateSnapshot {
        refreshCount += 1
        return snapshots.removeFirst()
    }
}

@MainActor
private final class TemporarilyUnavailableIdentityGateSource: IdentityGateRefreshing {
    private(set) var refreshCount = 0

    func refresh() async -> IdentityGateSnapshot {
        refreshCount += 1
        return .init(session: .temporarilyUnavailable, iCloud: .temporarilyUnavailable)
    }
}

@MainActor
private final class TestIdentityGateRetryScheduler: IdentityGateRetryScheduling {
    private var actions: [@MainActor @Sendable () -> Void] = []
    private(set) var delays: [Duration] = []

    var pendingCount: Int { actions.count }

    func schedule(
        after delay: Duration,
        action: @escaping @MainActor @Sendable () -> Void
    ) -> any CancellableObservation {
        delays.append(delay)
        actions.append(action)
        return TestObservation()
    }

    func runNext() {
        actions.removeFirst()()
    }
}

private func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}
