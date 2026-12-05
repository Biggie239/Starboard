import CloudKit
import Foundation
import Observation
import OSLog
import Security
import AuthenticationServices

public enum ProfileSelection: Equatable, Sendable {
    case local
    case apple
}

public enum AppleProfileGateState: Equatable, Sendable {
    case local
    case appleNeedsSignIn
    case appleNeedsICloud
    case appleReady
    case temporarilyUnavailable
}

public enum AppleSessionAvailability: Equatable, Sendable {
    case valid
    case missing
    case temporarilyUnavailable
}

public enum DeviceICloudAvailability: Equatable, Sendable {
    case available
    case unavailable
    case temporarilyUnavailable
}

public enum AppleProfileGate {
    public static func evaluate(
        selection: ProfileSelection,
        session: AppleSessionAvailability,
        iCloud: DeviceICloudAvailability
    ) -> AppleProfileGateState {
        guard selection == .apple else { return .local }

        switch session {
        case .missing:
            return .appleNeedsSignIn
        case .temporarilyUnavailable:
            // Without device iCloud the Apple workspace closes, even offline (Architecture.md).
            return iCloud == .unavailable ? .appleNeedsICloud : .temporarilyUnavailable
        case .valid:
            switch iCloud {
            case .available: return .appleReady
            case .unavailable: return .appleNeedsICloud
            case .temporarilyUnavailable: return .temporarilyUnavailable
            }
        }
    }
}

public protocol CloudAccountStatusChecking: Sendable {
    func accountAvailability() async -> DeviceICloudAvailability
}

public struct CKAccountStatusProvider: CloudAccountStatusChecking {
    private let container: CKContainer

    public init() {
        container = CKContainer(
            identifier: BuildInfo.cloudKitContainerIdentifier
        )
    }

    init(containerIdentifier: String) {
        container = CKContainer(identifier: containerIdentifier)
    }

    public func accountAvailability() async -> DeviceICloudAvailability {
        do {
            switch try await container.accountStatus() {
            case .available: return .available
            case .couldNotDetermine, .temporarilyUnavailable: return .temporarilyUnavailable
            case .noAccount, .restricted: return .unavailable
            @unknown default: return .temporarilyUnavailable
            }
        } catch {
            return .temporarilyUnavailable
        }
    }
}

public protocol CancellableObservation: AnyObject {
    func cancel()
}

@MainActor
public protocol IdentityGateRetryScheduling {
    func schedule(
        after delay: Duration,
        action: @escaping @MainActor @Sendable () -> Void
    ) -> any CancellableObservation
}

@MainActor
public final class TaskIdentityGateRetryScheduler: IdentityGateRetryScheduling {
    public init() {}

    public func schedule(
        after delay: Duration,
        action: @escaping @MainActor @Sendable () -> Void
    ) -> any CancellableObservation {
        TaskIdentityGateRetryObservation(
            task: Task { @MainActor in
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                action()
            }
        )
    }
}

private final class TaskIdentityGateRetryObservation: CancellableObservation {
    private let task: Task<Void, Never>

    init(task: Task<Void, Never>) {
        self.task = task
    }

    func cancel() {
        task.cancel()
    }
}

public protocol AccountChangeNotifying {
    @MainActor
    func observeAccountChanges(
        _ callback: @escaping @MainActor @Sendable () -> Void
    ) -> any CancellableObservation
}

public final class CloudKitAccountChangeNotifier: AccountChangeNotifying {
    public init() {}

    @MainActor
    public func observeAccountChanges(
        _ callback: @escaping @MainActor @Sendable () -> Void
    ) -> any CancellableObservation {
        let observer = NotificationCenter.default.addObserver(
            forName: .CKAccountChanged,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in callback() }
        }
        return NotificationObservation(observer: observer)
    }
}

private final class NotificationObservation: CancellableObservation {
    private let observer: NSObjectProtocol

    init(observer: NSObjectProtocol) {
        self.observer = observer
    }

    func cancel() {
        NotificationCenter.default.removeObserver(observer)
    }

    deinit { cancel() }
}

@MainActor
public final class IdentityGateAccountMonitor {
    private let observation: any CancellableObservation

    public init(
        notifier: AccountChangeNotifying,
        refresh: @escaping @MainActor @Sendable () -> Void
    ) {
        observation = notifier.observeAccountChanges(refresh)
    }
}

public struct IdentityGateSnapshot: Equatable, Sendable {
    public let session: AppleSessionAvailability
    public let iCloud: DeviceICloudAvailability
    public let shouldInvalidateStoredSession: Bool

    public init(
        session: AppleSessionAvailability,
        iCloud: DeviceICloudAvailability,
        shouldInvalidateStoredSession: Bool = false
    ) {
        self.session = session
        self.iCloud = iCloud
        self.shouldInvalidateStoredSession = shouldInvalidateStoredSession
    }
}

@MainActor
public protocol IdentityGateRefreshing {
    func refresh() async -> IdentityGateSnapshot
}

@MainActor
public protocol AppleWorkspaceClosing {
    func closeAppleWorkspace() throws
}

public enum AppleProfileSessionApplyResult: Equatable, Sendable {
    case openedCloud
    /// Opened the remembered Apple workspace from the local cloud store because iCloud could
    /// not be reached; sync waits until a later check confirms it.
    case openedCloudFromCache
    /// Closed a workspace opened from the local cloud store because the check with a
    /// connection answered definitely instead of confirming it; access ends at once.
    case closedUnconfirmedWorkspace
    /// Kept the local workspace because the device's cloud store is not bound to the Apple
    /// workspace the server names. Signing out and in again loads it fresh.
    case refusedForeignCloudStore
    /// The Apple data was deleted, on another device or in an earlier step of this one, so the
    /// workspace stays closed. `holdsLocalCopy` says whether this device's cloud store still
    /// holds content from before the deletion.
    case closedDeletedWorkspace(AppleWorkspaceDeletionMark, holdsLocalCopy: Bool)
    case keptLocal
    case unchanged
}

@MainActor
public protocol AppleProfileSessionManaging: AppleWorkspaceClosing {
    func apply(_ state: AppleProfileGateState) async throws -> AppleProfileSessionApplyResult
    func invalidatePendingActivations()
    /// Closes the open Apple workspace if the server says it was deleted, and reports that;
    /// `nil` when nothing closed.
    func closeWorkspaceDeletedElsewhere() async -> AppleProfileSessionApplyResult?
}

public extension AppleProfileSessionManaging {
    func closeWorkspaceDeletedElsewhere() async -> AppleProfileSessionApplyResult? { nil }
}

@MainActor
public struct LiveIdentityGateSource: IdentityGateRefreshing {
    private let sessionStore: AppleSessionStoring
    private let credentialChecker: any AppleCredentialStateChecking
    private let iCloudChecker: any CloudAccountStatusChecking

    public init(
        sessionStore: AppleSessionStoring = KeychainAppleSessionStore(),
        credentialChecker: any AppleCredentialStateChecking = ASAuthorizationAppleIDCredentialChecker(),
        iCloudChecker: any CloudAccountStatusChecking = CKAccountStatusProvider()
    ) {
        self.sessionStore = sessionStore
        self.credentialChecker = credentialChecker
        self.iCloudChecker = iCloudChecker
    }

    public func refresh() async -> IdentityGateSnapshot {
        let iCloud = await iCloudChecker.accountAvailability()
        do {
            guard let session = try sessionStore.loadSession() else {
                return .init(session: .missing, iCloud: iCloud)
            }
            switch await credentialChecker.credentialState(for: session.userIdentifier) {
            case .authorized:
                return .init(session: .valid, iCloud: iCloud)
            case .revoked, .notFound:
                return .init(
                    session: .missing,
                    iCloud: iCloud,
                    shouldInvalidateStoredSession: true
                )
            case .temporarilyUnavailable:
                return .init(session: .temporarilyUnavailable, iCloud: iCloud)
            }
        } catch {
            return .init(session: .temporarilyUnavailable, iCloud: iCloud)
        }
    }
}

@MainActor
@Observable
public final class AppleProfileIdentityController {
    public private(set) var appleSession: AppleSessionAvailability = .temporarilyUnavailable
    public private(set) var iCloud: DeviceICloudAvailability = .temporarilyUnavailable
    public private(set) var state: AppleProfileGateState = .temporarilyUnavailable
    public private(set) var isAppleWorkspaceAccessGranted = false
    public private(set) var selection: ProfileSelection
    public private(set) var logoutStatus: AppleProfileLogoutStatus = .idle
    /// Whether an identity check has finished and applied its result since launch, so the
    /// app knows which workspace to show instead of switching after the first frame.
    public private(set) var hasSettledFirstCheck = false
    /// The device's cloud store is not bound to the Apple workspace the server names, so the
    /// Apple workspace stays closed until the store is reloaded or the user signs out (B-005).
    public private(set) var needsCloudStoreReset = false
    /// Removing a cloud store that may not open failed; the reload can be tried again.
    public private(set) var cloudStoreReloadFailed = false
    /// The Apple data was deleted, and this device's cloud store still holds content from
    /// before. The workspace stays closed; the content can be saved as a backup and removed.
    public private(set) var deletedWorkspaceCopy: AppleWorkspaceDeletionMark?
    /// Removing that content failed; it can be tried again.
    public private(set) var deletedWorkspaceCopyRemovalFailed = false
    /// The Apple data is being deleted; no check may open the workspace meanwhile.
    public private(set) var isDeletingAppleData = false

    public var isAppleProfileLogoutAvailable: Bool {
        if logoutStatus == .sessionCleanupFailed { return true }
        return selection == .apple
            && (appleSession != .missing || isAppleWorkspaceAccessGranted)
    }

    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "AppleProfile")
    @ObservationIgnored private let source: any IdentityGateRefreshing
    @ObservationIgnored private let profileSession: (any AppleProfileSessionManaging)?
    @ObservationIgnored private let logoutCoordinator: (any AppleLogoutCoordinating)?
    @ObservationIgnored private let dataDeleter: (any AppleDataDeleting)?
    @ObservationIgnored private var deletionWatch: Task<Void, Never>?
    @ObservationIgnored private var leftoverCleanup: Task<Void, Never>?
    @ObservationIgnored private var lastDeletionWatchStart: ContinuousClock.Instant?
    @ObservationIgnored private var trailingDeletionWatch: (any CancellableObservation)?
    @ObservationIgnored private var deletionWatchRequestedMeanwhile = false
    @ObservationIgnored private let minimumSyncCheckInterval: Duration
    @ObservationIgnored private let invalidSessionCleaner: (() throws -> Void)?
    @ObservationIgnored private let retryScheduler: any IdentityGateRetryScheduling
    @ObservationIgnored private let retryDelay: Duration
    @ObservationIgnored private let maximumAutomaticRetries: Int
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: (any CancellableObservation)?
    @ObservationIgnored private var automaticRetryCount = 0
    @ObservationIgnored private var accountMonitor: IdentityGateAccountMonitor?
    private let notifier: AccountChangeNotifying

    public init(
        source: any IdentityGateRefreshing,
        profileSession: (any AppleProfileSessionManaging)? = nil,
        logoutCoordinator: (any AppleLogoutCoordinating)? = nil,
        dataDeleter: (any AppleDataDeleting)? = nil,
        invalidSessionCleaner: (() throws -> Void)? = nil,
        initialSelection: ProfileSelection = .apple,
        notifier: AccountChangeNotifying = CloudKitAccountChangeNotifier(),
        retryScheduler: any IdentityGateRetryScheduling = TaskIdentityGateRetryScheduler(),
        retryDelay: Duration = .seconds(5),
        maximumAutomaticRetries: Int = 3,
        minimumSyncCheckInterval: Duration = .seconds(20)
    ) {
        self.source = source
        self.profileSession = profileSession
        self.logoutCoordinator = logoutCoordinator
        self.dataDeleter = dataDeleter
        self.invalidSessionCleaner = invalidSessionCleaner
        self.selection = initialSelection
        self.notifier = notifier
        self.retryScheduler = retryScheduler
        self.retryDelay = retryDelay
        self.maximumAutomaticRetries = max(0, maximumAutomaticRetries)
        self.minimumSyncCheckInterval = minimumSyncCheckInterval
        accountMonitor = IdentityGateAccountMonitor(notifier: notifier) { [weak self] in
            self?.refresh()
        }
        refresh()
    }

    public func refresh() {
        guard isDeletingAppleData == false else { return }
        startRefresh(resetAutomaticRetryCount: true)
    }

    /// The refresh started last, so tests can wait for it instead of guessing scheduling.
    var currentRefreshTask: Task<Void, Never>? { refreshTask }

    private func startRefresh(resetAutomaticRetryCount: Bool) {
        retryTask?.cancel()
        retryTask = nil
        if resetAutomaticRetryCount {
            automaticRetryCount = 0
        }
        refreshTask?.cancel()
        profileSession?.invalidatePendingActivations()
        generation += 1
        let currentGeneration = generation
        refreshTask = Task { [weak self, source] in
            let snapshot = await source.refresh()
            guard !Task.isCancelled else { return }
            guard let self, currentGeneration == self.generation else { return }
            appleSession = snapshot.session
            iCloud = snapshot.iCloud
            let nextState = AppleProfileGate.evaluate(selection: selection, session: snapshot.session, iCloud: snapshot.iCloud)
            if nextState.revokesAppleWorkspaceAccess {
                isAppleWorkspaceAccessGranted = false
            }
            do {
                let applyResult = try await profileSession?.apply(nextState) ?? .unchanged
                guard !Task.isCancelled else { return }
                guard currentGeneration == self.generation else { return }
                if snapshot.shouldInvalidateStoredSession {
                    guard let invalidSessionCleaner else {
                        publishTemporaryUnavailability(for: currentGeneration)
                        return
                    }
                    try invalidSessionCleaner()
                }
                // A workspace opened from the local cloud store is unconfirmed until a check
                // with a connection succeeds, and one closed for a definite answer waits for
                // the next check: both show that sync waits, and the check is retried.
                // A cloud store not bound to this workspace is an answer, not an outage: the
                // check is not retried, and the profile surface asks to sign out and in again.
                let publishedState: AppleProfileGateState = switch applyResult {
                case .openedCloudFromCache, .closedUnconfirmedWorkspace: .temporarilyUnavailable
                case .openedCloud, .refusedForeignCloudStore, .closedDeletedWorkspace, .keptLocal, .unchanged: nextState
                }
                state = publishedState
                hasSettledFirstCheck = true
                switch applyResult {
                case .openedCloud, .openedCloudFromCache:
                    isAppleWorkspaceAccessGranted = true
                    needsCloudStoreReset = false
                    forgetDeletedWorkspaceCopy()
                case .refusedForeignCloudStore:
                    isAppleWorkspaceAccessGranted = false
                    needsCloudStoreReset = true
                case let .closedDeletedWorkspace(mark, holdsLocalCopy):
                    needsCloudStoreReset = false
                    publishDeletedWorkspace(mark, holdsLocalCopy: holdsLocalCopy)
                // A copy of deleted data is on the device until it was removed: a check that
                // keeps the local workspace, as without iCloud, says nothing about it.
                case .keptLocal, .closedUnconfirmedWorkspace:
                    isAppleWorkspaceAccessGranted = false
                case .unchanged:
                    break
                }
                if publishedState == .temporarilyUnavailable {
                    scheduleAutomaticRetry(for: currentGeneration)
                } else {
                    automaticRetryCount = 0
                }
            } catch {
                guard !Task.isCancelled else { return }
                guard currentGeneration == self.generation else { return }
                publishTemporaryUnavailability(for: currentGeneration)
            }
        }
    }

    private func publishTemporaryUnavailability(for currentGeneration: Int) {
        state = .temporarilyUnavailable
        hasSettledFirstCheck = true
        scheduleAutomaticRetry(for: currentGeneration)
    }

    private func scheduleAutomaticRetry(for scheduledGeneration: Int) {
        guard automaticRetryCount < maximumAutomaticRetries else { return }
        automaticRetryCount += 1
        let scheduledRetryCount = automaticRetryCount
        retryTask = retryScheduler.schedule(after: retryDelay) { [weak self] in
            guard let self,
                  self.generation == scheduledGeneration,
                  self.automaticRetryCount == scheduledRetryCount
            else { return }
            self.startRefresh(resetAutomaticRetryCount: false)
        }
    }

    /// Sync never tells a device that the Apple data was deleted elsewhere; it would upload this
    /// device's copy again. So the app asks the server whenever it becomes active, and closes
    /// the workspace if it carries the deletion mark.
    /// A finished sync asks too, but not more often than `minimumSyncCheckInterval`: imports
    /// follow each other within seconds while another device is working. An import that comes
    /// too early, or while a check is running, is not dropped: one check follows at the end of
    /// the interval, so the last import of a burst is always answered.
    public func checkForWorkspaceDeletedElsewhere(afterSync: Bool = false) {
        guard isAppleWorkspaceAccessGranted,
              isDeletingAppleData == false,
              let profileSession
        else { return }
        if afterSync, let lastDeletionWatchStart {
            let remaining = minimumSyncCheckInterval - (ContinuousClock.now - lastDeletionWatchStart)
            if remaining > .zero {
                scheduleTrailingDeletionWatch(after: remaining)
                return
            }
        }
        guard deletionWatch == nil else {
            deletionWatchRequestedMeanwhile = true
            return
        }
        lastDeletionWatchStart = .now
        deletionWatch = Task { [weak self] in
            let result = await profileSession.closeWorkspaceDeletedElsewhere()
            guard let self else { return }
            self.deletionWatch = nil
            if case let .closedDeletedWorkspace(mark, holdsLocalCopy)? = result {
                self.publishDeletedWorkspace(mark, holdsLocalCopy: holdsLocalCopy)
            }
            if self.deletionWatchRequestedMeanwhile {
                self.deletionWatchRequestedMeanwhile = false
                self.checkForWorkspaceDeletedElsewhere(afterSync: true)
            }
        }
    }

    private func scheduleTrailingDeletionWatch(after delay: Duration) {
        guard trailingDeletionWatch == nil else { return }
        trailingDeletionWatch = retryScheduler.schedule(after: delay) { [weak self] in
            guard let self else { return }
            self.trailingDeletionWatch = nil
            self.checkForWorkspaceDeletedElsewhere()
        }
    }

    /// The watch started last, so tests can wait for it.
    var currentDeletionWatch: Task<Void, Never>? { deletionWatch }
    var currentLeftoverCleanup: Task<Void, Never>? { leftoverCleanup }

    /// This device may have uploaded its copy again before it learned of the deletion, so that
    /// content is deleted in iCloud once it is found, without waiting for the user. The copy
    /// on the device stays until the user removed it.
    private func publishDeletedWorkspace(_ mark: AppleWorkspaceDeletionMark, holdsLocalCopy: Bool) {
        isAppleWorkspaceAccessGranted = false
        guard holdsLocalCopy else {
            forgetDeletedWorkspaceCopy()
            return
        }
        guard deletedWorkspaceCopy != mark else { return }
        deletedWorkspaceCopy = mark
        deletedWorkspaceCopyRemovalFailed = false
        guard let dataDeleter else { return }
        leftoverCleanup?.cancel()
        leftoverCleanup = Task {
            do {
                try await dataDeleter.deleteLeftoverContent(of: mark)
            } catch {
                // Removing the copy deletes the content again and reports a failure then.
                Self.logger.error("Content uploaded after the deletion could not be removed yet: \(error.logSummary, privacy: .public)")
            }
        }
    }

    private func forgetDeletedWorkspaceCopy() {
        deletedWorkspaceCopy = nil
        deletedWorkspaceCopyRemovalFailed = false
    }

    /// Deletes the Apple workspace for every device: its content and identity in iCloud, then
    /// everything of it on this device, as a sign-out does. Returns why it stopped, or `nil`
    /// once the data in iCloud is gone; a cleanup on the device that failed then shows as
    /// `logoutStatus`. Stopping early loses nothing: the next check shows what was reached.
    /// `workspaceID` is the workspace the user confirmed; another one is never deleted.
    public func deleteAppleData(of workspaceID: UUID) async -> AppleDataDeletionError? {
        guard let dataDeleter, logoutCoordinator != nil else { return .failed }
        guard isDeletingAppleData == false else { return .busy }
        guard selection == .apple, state == .appleReady else { return .notReady }
        isDeletingAppleData = true
        stopPendingChecks()
        do {
            try await dataDeleter.deleteCloudData(of: workspaceID)
        } catch {
            isDeletingAppleData = false
            refresh()
            return (error as? AppleDataDeletionError) ?? .failed
        }
        isDeletingAppleData = false
        forgetDeletedWorkspaceCopy()
        logout(confirmingLossOfUnsyncedChanges: true)
        return nil
    }

    /// Removes the content a device still holds of deleted Apple data, after the user saved it
    /// or chose not to. What this device uploaded after the deletion goes first: once the
    /// device's copy is gone, nothing would remember to delete it.
    @discardableResult
    public func removeDeletedWorkspaceCopy() async -> Bool {
        guard let mark = deletedWorkspaceCopy,
              let logoutCoordinator,
              let dataDeleter,
              isDeletingAppleData == false
        else { return false }
        isDeletingAppleData = true
        stopPendingChecks()
        leftoverCleanup?.cancel()
        do {
            try await dataDeleter.deleteLeftoverContent(of: mark)
            try logoutCoordinator.discardDeletedWorkspaceCopy()
        } catch {
            Self.logger.error("The copy of the deleted Apple data could not be removed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            isDeletingAppleData = false
            deletedWorkspaceCopyRemovalFailed = true
            return false
        }
        isDeletingAppleData = false
        forgetDeletedWorkspaceCopy()
        refresh()
        return true
    }

    public func selectAppleProfile() {
        selection = .apple
        logoutStatus = .idle
        refresh()
    }

    /// Signing out removes the device's cloud store. While it may not open
    /// (`needsCloudStoreReset`), it can hold changes that never reached iCloud, so it is removed
    /// only after the user accepted that loss.
    /// The same holds for a copy of deleted Apple data, which exists nowhere else.
    public func logout(confirmingLossOfUnsyncedChanges: Bool = false) {
        guard (needsCloudStoreReset == false && deletedWorkspaceCopy == nil) || confirmingLossOfUnsyncedChanges else {
            Self.logger.error("Signing out without confirmation would remove an unverified cloud store; nothing was removed")
            return
        }
        stopPendingChecks()
        isAppleWorkspaceAccessGranted = false
        guard let logoutCoordinator else {
            logoutStatus = .closeFailed
            return
        }
        do {
            try logoutCoordinator.logout()
            selection = .local
            appleSession = .missing
            state = .local
            logoutStatus = .idle
        } catch AppleLogoutError.cacheCleanupFailed {
            selection = .local
            appleSession = .missing
            state = .local
            logoutStatus = .cacheCleanupFailed
        } catch AppleLogoutError.sessionCleanupFailed {
            selection = .local
            state = .local
            logoutStatus = .sessionCleanupFailed
        } catch {
            logoutStatus = .closeFailed
            return
        }
        // The Apple profile is closed; a store still bound elsewhere is found again by the
        // next check after signing in.
        needsCloudStoreReset = false
        cloudStoreReloadFailed = false
        forgetDeletedWorkspaceCopy()
    }

    /// The cloud store was refused for a confirmed workspace outside the check, as when the
    /// profile surface evaluates or copies into the Apple workspace.
    func reportRefusedCloudStore() {
        isAppleWorkspaceAccessGranted = false
        needsCloudStoreReset = true
    }

    /// Removes a cloud store that may not open and loads the Apple workspace fresh, without
    /// signing out. The store can hold changes that never reached iCloud, so this runs only
    /// after the user accepted that loss.
    public func reloadCloudStore(confirmingLossOfUnsyncedChanges: Bool) {
        guard needsCloudStoreReset, confirmingLossOfUnsyncedChanges, let logoutCoordinator else {
            Self.logger.error("A cloud store reload without a confirmed reset request was refused")
            return
        }
        stopPendingChecks()
        do {
            try logoutCoordinator.discardCloudStore()
        } catch {
            Self.logger.error("The unverified cloud store could not be removed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            cloudStoreReloadFailed = true
            return
        }
        cloudStoreReloadFailed = false
        needsCloudStoreReset = false
        refresh()
    }

    /// No check started before this point may apply its result afterwards.
    private func stopPendingChecks() {
        // A check for a deletion that was still waiting belongs to the session that ends here.
        trailingDeletionWatch?.cancel()
        trailingDeletionWatch = nil
        deletionWatchRequestedMeanwhile = false
        retryTask?.cancel()
        retryTask = nil
        automaticRetryCount = 0
        refreshTask?.cancel()
        profileSession?.invalidatePendingActivations()
        generation += 1
    }

    /// A cleanup left open by an earlier sign-out failed again at launch: the profile surface
    /// says so and offers to try again.
    public func reportUnfinishedCleanup() {
        logoutStatus = .cacheCleanupFailed
    }

    public func retryCacheCleanup() {
        guard logoutStatus == .cacheCleanupFailed, let logoutCoordinator else { return }
        do {
            try logoutCoordinator.retryCacheCleanup()
            logoutStatus = .idle
        } catch {
            logoutStatus = .cacheCleanupFailed
        }
    }

    isolated deinit {
        refreshTask?.cancel()
        retryTask?.cancel()
        deletionWatch?.cancel()
        trailingDeletionWatch?.cancel()
        leftoverCleanup?.cancel()
    }
}

private extension AppleProfileGateState {
    var revokesAppleWorkspaceAccess: Bool {
        switch self {
        case .local, .appleNeedsSignIn, .appleNeedsICloud:
            true
        case .appleReady, .temporarilyUnavailable:
            false
        }
    }
}

public struct AppleSession: Codable, Equatable, Sendable {
    public let userIdentifier: String
    /// The Apple workspace this device last opened with a connection. Without one, Boardify
    /// opens only this workspace, from the local cloud store. Sessions saved before B-005
    /// decode without it.
    public var openedWorkspaceID: UUID?

    public init(userIdentifier: String, openedWorkspaceID: UUID? = nil) {
        self.userIdentifier = userIdentifier
        self.openedWorkspaceID = openedWorkspaceID
    }
}

public enum AppleCredentialState: Equatable, Sendable {
    case authorized
    case revoked
    case notFound
    case temporarilyUnavailable
}

public protocol AppleCredentialStateChecking: Sendable {
    func credentialState(for userIdentifier: String) async -> AppleCredentialState
}

public struct ASAuthorizationAppleIDCredentialChecker: AppleCredentialStateChecking {
    private let provider = ASAuthorizationAppleIDProvider()

    public init() {}

    public func credentialState(for userIdentifier: String) async -> AppleCredentialState {
        do {
            switch try await provider.credentialState(forUserID: userIdentifier) {
            case .authorized: return .authorized
            case .revoked: return .revoked
            case .notFound: return .notFound
            case .transferred: return .temporarilyUnavailable
            @unknown default: return .temporarilyUnavailable
            }
        } catch {
            return .temporarilyUnavailable
        }
    }
}

public struct AppleSessionValidator: Sendable {
    private let credentialChecker: any AppleCredentialStateChecking

    public init(credentialChecker: any AppleCredentialStateChecking = ASAuthorizationAppleIDCredentialChecker()) {
        self.credentialChecker = credentialChecker
    }

    public func availability(for session: AppleSession?) async -> AppleSessionAvailability {
        guard let session else { return .missing }
        switch await credentialChecker.credentialState(for: session.userIdentifier) {
        case .authorized: return .valid
        case .revoked, .notFound: return .missing
        case .temporarilyUnavailable: return .temporarilyUnavailable
        }
    }
}

public protocol AppleSessionStoring {
    func save(_ session: AppleSession) throws
    func loadSession() throws -> AppleSession?
    func removeSession() throws
}

public struct AppleSignInSessionHandler {
    private let sessionStore: AppleSessionStoring

    public init(sessionStore: AppleSessionStoring) {
        self.sessionStore = sessionStore
    }

    public func completeSignIn(userIdentifier: String) throws {
        try sessionStore.save(AppleSession(userIdentifier: userIdentifier))
    }
}

public enum KeychainAppleSessionStoreError: Error, Equatable {
    case unexpectedStatus(OSStatus)
    case invalidData
}

protocol KeychainSecurityOperating {
    func add(_ attributes: [CFString: Any]) -> OSStatus
    func update(_ query: [CFString: Any], attributes: [CFString: Any]) -> OSStatus
    func copyMatching(_ query: [CFString: Any], result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    func delete(_ query: [CFString: Any]) -> OSStatus
}

struct SystemKeychainSecurityOperations: KeychainSecurityOperating {
    func add(_ attributes: [CFString: Any]) -> OSStatus {
        SecItemAdd(attributes as CFDictionary, nil)
    }

    func update(_ query: [CFString: Any], attributes: [CFString: Any]) -> OSStatus {
        SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    }

    func copyMatching(_ query: [CFString: Any], result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
        SecItemCopyMatching(query as CFDictionary, result)
    }

    func delete(_ query: [CFString: Any]) -> OSStatus {
        SecItemDelete(query as CFDictionary)
    }
}

public struct KeychainAppleSessionStore: AppleSessionStoring {
    private let service: String
    private let account = "apple-session"
    private let operations: any KeychainSecurityOperating

    public init(service: String = BuildIdentity.current.keychainService("apple-session")) {
        self.init(service: service, operations: SystemKeychainSecurityOperations())
    }

    init(service: String, operations: any KeychainSecurityOperating) {
        self.service = service
        self.operations = operations
    }

    public func save(_ session: AppleSession) throws {
        let data = try JSONEncoder().encode(session)
        let query = itemQuery
        let updateAttributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = operations.update(query, attributes: updateAttributes)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainAppleSessionStoreError.unexpectedStatus(updateStatus)
        }
        let addAttributes: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData: data,
        ]
        let status = operations.add(addAttributes)
        guard status == errSecSuccess else {
            throw KeychainAppleSessionStoreError.unexpectedStatus(status)
        }
    }

    public func loadSession() throws -> AppleSession? {
        var query = itemQuery
        query.merge([
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]) { _, new in new }
        var result: CFTypeRef?
        let status = operations.copyMatching(query, result: &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainAppleSessionStoreError.unexpectedStatus(status)
        }
        do {
            return try JSONDecoder().decode(AppleSession.self, from: data)
        } catch {
            throw KeychainAppleSessionStoreError.invalidData
        }
    }

    public func removeSession() throws {
        let status = operations.delete(itemQuery)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainAppleSessionStoreError.unexpectedStatus(status)
        }
    }

    private var itemQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }
}
