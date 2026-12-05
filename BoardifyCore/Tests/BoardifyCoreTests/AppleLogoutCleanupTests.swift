import Foundation
import Testing
@testable import BoardifyCore

@MainActor
struct AppleLogoutCleanupTests {
    @Test("sign-out marks the cleanup as open, runs every artifact cleaner after the cache and then clears the mark")
    func signOutRunsAllCleaners() throws {
        let trace = CleanupTrace()
        let marker = MarkerDouble(trace: trace)
        let coordinator = makeCoordinator(trace: trace, marker: marker, cleaners: [
            CleanerDouble(name: "snapshot", trace: trace),
            CleanerDouble(name: "preferences", trace: trace),
        ])

        try coordinator.logout()

        #expect(trace.events == ["close", "session", "pending", "cache", "snapshot", "preferences", "cleared"])
        #expect(marker.isPending == false)
    }

    @Test("a failing cleaner keeps the cleanup open, the other cleaners still run and sign-out reports it")
    func failingCleanerKeepsCleanupOpen() {
        let trace = CleanupTrace()
        let marker = MarkerDouble(trace: trace)
        let coordinator = makeCoordinator(trace: trace, marker: marker, cleaners: [
            CleanerDouble(name: "snapshot", trace: trace, fails: true),
            CleanerDouble(name: "preferences", trace: trace),
        ])

        #expect(throws: AppleLogoutError.cacheCleanupFailed) { try coordinator.logout() }

        #expect(trace.events.contains("preferences"))
        #expect(marker.isPending)
    }

    @Test("discarding the cloud store removes it and every artifact, keeps the Apple session and leaves no sign-out open")
    func discardKeepsSession() throws {
        let trace = CleanupTrace()
        let marker = MarkerDouble(trace: trace)
        let coordinator = makeCoordinator(trace: trace, marker: marker, cleaners: [
            CleanerDouble(name: "snapshot", trace: trace),
            CleanerDouble(name: "preferences", trace: trace),
        ])

        try coordinator.discardCloudStore()

        #expect(trace.events == ["close", "cache", "snapshot", "preferences"])
        #expect(marker.isPending == false)
    }

    @Test("a discard with a failing cleaner reports it and still runs the other cleaners")
    func failingDiscardReportsIt() {
        let trace = CleanupTrace()
        let coordinator = makeCoordinator(trace: trace, marker: MarkerDouble(trace: trace), cleaners: [
            CleanerDouble(name: "snapshot", trace: trace, fails: true),
            CleanerDouble(name: "preferences", trace: trace),
        ])

        #expect(throws: AppleLogoutError.cacheCleanupFailed) { try coordinator.discardCloudStore() }

        #expect(trace.events.contains("preferences"))
        #expect(trace.events.contains("session") == false)
    }

    @Test("sign-out also runs the cleaners that belong to a sign-out only, a discard does not")
    func signOutOnlyCleanersSkipTheDiscard() throws {
        let trace = CleanupTrace()
        let coordinator = makeCoordinator(
            trace: trace,
            marker: MarkerDouble(trace: trace),
            cleaners: [CleanerDouble(name: "snapshot", trace: trace)],
            signOutCleaners: [CleanerDouble(name: "safetyBackups", trace: trace)]
        )

        try coordinator.discardCloudStore()
        #expect(trace.events == ["close", "cache", "snapshot"])

        trace.events = []
        try coordinator.logout()
        #expect(trace.events == ["close", "session", "pending", "cache", "snapshot", "safetyBackups", "cleared"])
    }

    @Test("a sign-out cleaner that fails keeps the cleanup open, and a retry runs it again")
    func failingSignOutCleanerKeepsCleanupOpen() throws {
        let trace = CleanupTrace()
        let marker = MarkerDouble(trace: trace)
        let safetyBackups = CleanerDouble(name: "safetyBackups", trace: trace, fails: true)
        let coordinator = makeCoordinator(trace: trace, marker: marker, cleaners: [], signOutCleaners: [safetyBackups])

        #expect(throws: AppleLogoutError.cacheCleanupFailed) { try coordinator.logout() }
        #expect(marker.isPending)

        safetyBackups.fails = false
        try coordinator.retryCacheCleanup()
        #expect(marker.isPending == false)
        #expect(trace.events.filter { $0 == "safetyBackups" }.count == 2)
    }

    @Test("a cleanup left open before sign-out removed safety backups finishes without touching them")
    func olderOpenCleanupKeepsSafetyBackups() throws {
        let trace = CleanupTrace()
        // What an earlier app version left behind: the cleanup is open, the sign-out scope is not.
        let marker = MarkerDouble(trace: trace, isPending: true)
        let signOutMarker = MarkerDouble(trace: CleanupTrace())
        let coordinator = makeCoordinator(
            trace: trace,
            marker: marker,
            cleaners: [CleanerDouble(name: "snapshot", trace: trace)],
            signOutCleaners: [CleanerDouble(name: "safetyBackups", trace: trace)],
            signOutMarker: signOutMarker
        )

        #expect(coordinator.resumePendingCleanup(hasStoredAppleSession: false) == false)
        #expect(trace.events.contains("safetyBackups") == false)

        trace.events = []
        try coordinator.retryCacheCleanup()
        #expect(trace.events.contains("safetyBackups") == false)
    }

    @Test("at launch a sign-out that could not remove the safety backups removes them then")
    func confirmedSignOutScopeResumesAtLaunch() {
        let trace = CleanupTrace()
        let coordinator = makeCoordinator(
            trace: trace,
            marker: MarkerDouble(trace: trace, isPending: true),
            cleaners: [],
            signOutCleaners: [CleanerDouble(name: "safetyBackups", trace: trace)],
            signOutMarker: MarkerDouble(trace: CleanupTrace(), isPending: true)
        )

        #expect(coordinator.resumePendingCleanup(hasStoredAppleSession: false) == false)
        #expect(trace.events.contains("safetyBackups"))
    }

    @Test("a new sign-in in the same run ends an open sign-out, so a later launch without a session removes nothing")
    func newSignInInTheSameRunEndsTheOpenSignOut() {
        let trace = CleanupTrace()
        let marker = MarkerDouble(trace: trace)
        let signOutMarker = MarkerDouble(trace: CleanupTrace())
        let safetyBackups = CleanerDouble(name: "safetyBackups", trace: trace, fails: true)
        let coordinator = makeCoordinator(
            trace: trace,
            marker: marker,
            cleaners: [],
            signOutCleaners: [safetyBackups],
            signOutMarker: signOutMarker
        )
        #expect(throws: AppleLogoutError.cacheCleanupFailed) { try coordinator.logout() }
        #expect(marker.isPending && signOutMarker.isPending)

        // The user signs in again; later the session is revoked and the app starts without one.
        coordinator.dropPendingCleanup()
        safetyBackups.fails = false
        trace.events = []

        #expect(coordinator.resumePendingCleanup(hasStoredAppleSession: false) == false)
        #expect(trace.events.isEmpty)
        #expect(marker.isPending == false && signOutMarker.isPending == false)
    }

    @Test("a new sign-in drops the open sign-out scope as well")
    func newSignInDropsSignOutScope() {
        let trace = CleanupTrace()
        let signOutMarker = MarkerDouble(trace: CleanupTrace(), isPending: true)
        let coordinator = makeCoordinator(
            trace: trace,
            marker: MarkerDouble(trace: trace, isPending: true),
            cleaners: [],
            signOutCleaners: [CleanerDouble(name: "safetyBackups", trace: trace)],
            signOutMarker: signOutMarker
        )

        #expect(coordinator.resumePendingCleanup(hasStoredAppleSession: true) == false)
        #expect(trace.events.contains("safetyBackups") == false)
        #expect(signOutMarker.isPending == false)
    }

    @Test("the cleaner removes only safety backups; other files and folders in the place stay, and are no reason to warn")
    func safetyBackupCleanerLeavesOtherContent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SafetyBackups-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let apple = try WorkspaceSafetyBackups.directory(for: .apple, root: root)
        let subfolder = apple.appendingPathComponent("Ablage", isDirectory: true)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        let renamed = apple.appendingPathComponent("Vor-Wiederherstellung.zip")
        try Data("zip".utf8).write(to: renamed)

        #expect(WorkspaceSafetyBackups.hasBackups(for: .apple, root: root) == false)
        try AppleSafetyBackupCleaner(root: root).removeAppleArtifacts()

        #expect(FileManager.default.fileExists(atPath: renamed.path))
        #expect(FileManager.default.fileExists(atPath: subfolder.path))
    }

    @Test("a place that cannot be read counts as holding backups, so the warning is not skipped")
    func unreadablePlaceCountsAsBackups() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SafetyBackups-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // A file where the folder should be: listing it fails for a reason other than "missing".
        try Data().write(to: root.appendingPathComponent(WorkspaceBackupProfileKind.apple.rawValue))

        #expect(WorkspaceSafetyBackups.hasBackups(for: .apple, root: root))
    }

    @Test("the safety backup cleaner removes the Apple profile's backups and keeps the local ones")
    func safetyBackupCleanerKeepsLocalBackups() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SafetyBackups-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let apple = try WorkspaceSafetyBackups.directory(for: .apple, root: root)
        let local = try WorkspaceSafetyBackups.directory(for: .local, root: root)
        for folder in [apple, local] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("zip".utf8).write(to: folder.appendingPathComponent("Boardify-Sicherheits-Backup-1.zip"))
        }
        #expect(WorkspaceSafetyBackups.hasBackups(for: .apple, root: root))

        try AppleSafetyBackupCleaner(root: root).removeAppleArtifacts()

        #expect(WorkspaceSafetyBackups.hasBackups(for: .apple, root: root) == false)
        #expect(WorkspaceSafetyBackups.hasBackups(for: .local, root: root))
    }

    @Test("the cleaner removes Apple safety backups under the current and the earlier name, nothing else")
    func safetyBackupCleanerKnowsBothNames() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SafetyBackups-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let apple = try WorkspaceSafetyBackups.directory(for: .apple, root: root)
        try FileManager.default.createDirectory(at: apple, withIntermediateDirectories: true)
        let earlier = apple.appendingPathComponent("Boardify-Sicherheits-Backup-1.zip")
        let current = apple.appendingPathComponent("Starboard-Sicherheits-Backup-2.zip")
        let foreign = apple.appendingPathComponent("Notizen.zip")
        for file in [earlier, current, foreign] {
            try Data("zip".utf8).write(to: file)
        }
        #expect(try WorkspaceSafetyBackups.backupFiles(for: .apple, root: root).count == 2)

        try AppleSafetyBackupCleaner(root: root).removeAppleArtifacts()

        #expect(WorkspaceSafetyBackups.hasBackups(for: .apple, root: root) == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: apple.path) == ["Notizen.zip"])
    }

    @Test("without any safety backup the cleaner has nothing to do and reports none")
    func safetyBackupCleanerWithoutBackups() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SafetyBackups-\(UUID().uuidString)")

        #expect(WorkspaceSafetyBackups.hasBackups(for: .apple, root: root) == false)
        try AppleSafetyBackupCleaner(root: root).removeAppleArtifacts()
    }

    @Test("a retry finishes an open cleanup and clears the mark")
    func retryFinishesOpenCleanup() throws {
        let trace = CleanupTrace()
        let marker = MarkerDouble(trace: trace)
        let cleaner = CleanerDouble(name: "snapshot", trace: trace, fails: true)
        let coordinator = makeCoordinator(trace: trace, marker: marker, cleaners: [cleaner])
        #expect(throws: AppleLogoutError.cacheCleanupFailed) { try coordinator.logout() }

        cleaner.fails = false
        try coordinator.retryCacheCleanup()

        #expect(marker.isPending == false)
    }

    @Test("at launch an open cleanup is finished while no Apple session is saved")
    func launchFinishesOpenCleanup() {
        let trace = CleanupTrace()
        let marker = MarkerDouble(trace: trace, isPending: true)
        let coordinator = makeCoordinator(trace: trace, marker: marker, cleaners: [CleanerDouble(name: "snapshot", trace: trace)])

        let stillPending = coordinator.resumePendingCleanup(hasStoredAppleSession: false)

        #expect(trace.events == ["pending", "cache", "snapshot", "cleared"])
        #expect(marker.isPending == false)
        #expect(stillPending == false)
    }

    @Test("at launch a cleanup that fails again stays open and says so")
    func launchReportsCleanupThatFailsAgain() {
        let trace = CleanupTrace()
        let marker = MarkerDouble(trace: trace, isPending: true)
        let coordinator = makeCoordinator(
            trace: trace,
            marker: marker,
            cleaners: [CleanerDouble(name: "snapshot", trace: trace, fails: true)]
        )

        let stillPending = coordinator.resumePendingCleanup(hasStoredAppleSession: false)

        #expect(stillPending)
        #expect(marker.isPending)
    }

    @Test("at launch an open cleanup is dropped without deleting anything once an Apple session is saved again")
    func launchAfterNewSignInDropsOpenCleanup() {
        let trace = CleanupTrace()
        let marker = MarkerDouble(trace: trace, isPending: true)
        let coordinator = makeCoordinator(trace: trace, marker: marker, cleaners: [CleanerDouble(name: "snapshot", trace: trace)])

        let stillPending = coordinator.resumePendingCleanup(hasStoredAppleSession: true)

        #expect(trace.events == ["cleared"])
        #expect(marker.isPending == false)
        #expect(stillPending == false)
    }

    @Test("without an open cleanup a launch deletes nothing")
    func launchWithoutOpenCleanupDoesNothing() {
        let trace = CleanupTrace()
        let coordinator = makeCoordinator(trace: trace, marker: MarkerDouble(trace: trace), cleaners: [CleanerDouble(name: "snapshot", trace: trace)])

        let stillPending = coordinator.resumePendingCleanup(hasStoredAppleSession: false)

        #expect(trace.events.isEmpty)
        #expect(stillPending == false)
    }

    @Test("the preference cleaner removes the Apple workspace choices and keeps the local ones")
    func preferenceCleanerRemovesOnlyAppleChoices() throws {
        let groupSuite = "BoardifyCleanupGroup-\(UUID().uuidString)"
        let appSuite = "BoardifyCleanupApp-\(UUID().uuidString)"
        let group = try #require(UserDefaults(suiteName: groupSuite))
        let app = try #require(UserDefaults(suiteName: appSuite))
        defer {
            group.removePersistentDomain(forName: groupSuite)
            app.removePersistentDomain(forName: appSuite)
        }
        let selection = AppGroupBoardProjectSelectionStore(defaults: group)
        selection.save(UUID(), kind: .local)
        selection.save(UUID(), kind: .cloud)
        let memory = UserDefaultsTaskCaptureProjectMemory(defaults: app)
        let localScope = WorkspaceScope(kind: .local, workspaceID: UUID())
        let appleScope = WorkspaceScope(kind: .cloud, workspaceID: UUID())
        memory.remember(UUID(), in: localScope)
        memory.remember(UUID(), in: appleScope)

        try AppleScopedPreferenceCleaner(appGroupDefaults: group, appDefaults: app).removeAppleArtifacts()

        #expect(selection.load(kind: .local) != nil)
        #expect(selection.load(kind: .cloud) == nil)
        #expect(memory.lastProjectID(in: localScope) != nil)
        #expect(memory.lastProjectID(in: appleScope) == nil)
    }

    @Test("the device marker keeps an open cleanup across launches")
    func deviceMarkerSurvivesLaunches() throws {
        let suite = "BoardifyCleanupMarker-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        UserDefaultsLogoutCleanupMarker(defaults: defaults).markPending()
        #expect(UserDefaultsLogoutCleanupMarker(defaults: defaults).isPending)

        UserDefaultsLogoutCleanupMarker(defaults: defaults).clear()
        #expect(UserDefaultsLogoutCleanupMarker(defaults: defaults).isPending == false)
    }

    private func makeCoordinator(
        trace: CleanupTrace,
        marker: MarkerDouble,
        cleaners: [CleanerDouble],
        signOutCleaners: [CleanerDouble] = [],
        signOutMarker: MarkerDouble? = nil
    ) -> AppleLogoutCoordinator {
        AppleLogoutCoordinator(
            closeAppleWorkspace: { trace.events.append("close") },
            sessionStore: SessionDouble(trace: trace),
            cacheCleaner: CacheDouble(trace: trace),
            artifactCleaners: cleaners,
            signOutScope: AppleSignOutScope(
                cleaners: signOutCleaners,
                marker: signOutMarker ?? MarkerDouble(trace: CleanupTrace())
            ),
            cleanupMarker: marker
        )
    }
}

private final class CleanupTrace {
    var events: [String] = []
}

private final class MarkerDouble: LogoutCleanupMarking {
    private let trace: CleanupTrace
    private(set) var isPending: Bool

    init(trace: CleanupTrace, isPending: Bool = false) {
        self.trace = trace
        self.isPending = isPending
    }

    func markPending() {
        isPending = true
        trace.events.append("pending")
    }

    func clear() {
        isPending = false
        trace.events.append("cleared")
    }
}

private final class CleanerDouble: AppleWorkspaceArtifactCleaning {
    private struct CleanerFailure: Error {}
    let name: String
    private let trace: CleanupTrace
    var fails: Bool

    init(name: String, trace: CleanupTrace, fails: Bool = false) {
        self.name = name
        self.trace = trace
        self.fails = fails
    }

    func removeAppleArtifacts() throws {
        trace.events.append(name)
        if fails { throw CleanerFailure() }
    }
}

private struct SessionDouble: AppleSessionStoring {
    let trace: CleanupTrace
    func save(_ session: AppleSession) throws {}
    func loadSession() throws -> AppleSession? { nil }
    func removeSession() throws { trace.events.append("session") }
}

private struct CacheDouble: CloudWorkspaceCacheCleaning {
    let trace: CleanupTrace
    func removeCloudCache() throws { trace.events.append("cache") }
}
