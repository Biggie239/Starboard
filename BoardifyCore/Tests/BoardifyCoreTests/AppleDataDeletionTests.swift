import Foundation
import Testing

@testable import BoardifyCore

@MainActor
struct AppleCloudDataDeleterTests {
    private let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .startedWithoutCopy)

    @Test("the mark is written, the workspace closes, then the content goes")
    func deletesInTheSafeOrder() async throws {
        let harness = DeleterHarness(profile: profile)

        try await harness.deleter.deleteCloudData(of: profile.id)

        #expect(harness.trace.events == ["mark", "close", "delete", "check"])
        #expect(await harness.content.exists == false)
        #expect(try await harness.store.fetchWorkspaceState() == .deleted(
            AppleWorkspaceDeletionMark(workspaceID: profile.id, deletedAt: harness.now)
        ))
    }

    @Test("content that came back is deleted once more")
    func deletesContentThatCameBack() async throws {
        let harness = DeleterHarness(profile: profile, contentReturnsAfterDeletions: 1)

        try await harness.deleter.deleteCloudData(of: profile.id)

        #expect(harness.trace.events == ["mark", "close", "delete", "check", "delete", "check"])
        #expect(await harness.content.exists == false)
    }

    @Test("content that keeps coming back is a failure")
    func reportsContentThatKeepsComingBack() async throws {
        let harness = DeleterHarness(profile: profile, contentReturnsAfterDeletions: 2)

        await #expect(throws: AppleDataDeletionError.failed) {
            try await harness.deleter.deleteCloudData(of: profile.id)
        }
    }

    @Test("a repeated deletion skips the mark that already stands")
    func repeatsAfterTheMark() async throws {
        let harness = DeleterHarness(profile: profile)
        try await harness.deleter.deleteCloudData(of: profile.id)
        harness.trace.clear()
        await harness.content.restore()

        try await harness.deleter.deleteCloudData(of: profile.id)

        #expect(harness.trace.events == ["close", "delete", "check"])
    }

    @Test("without a connection nothing closes and nothing is deleted")
    func stopsBeforeClosingWithoutConnection() async throws {
        let harness = DeleterHarness(profile: profile, markError: .networkUnavailable)

        await #expect(throws: AppleDataDeletionError.temporarilyUnavailable) {
            try await harness.deleter.deleteCloudData(of: profile.id)
        }
        #expect(harness.trace.events == ["mark"])
        #expect(await harness.content.exists)
    }

    @Test("a workspace that cannot close keeps its content")
    func keepsContentWhenClosingFails() async throws {
        let harness = DeleterHarness(profile: profile, closeFails: true)

        await #expect(throws: AppleDataDeletionError.failed) {
            try await harness.deleter.deleteCloudData(of: profile.id)
        }
        #expect(await harness.content.exists)
    }

    @Test("a failed content deletion can be repeated")
    func reportsFailedContentDeletion() async throws {
        let harness = DeleterHarness(profile: profile, contentError: .serviceUnavailable)

        await #expect(throws: AppleDataDeletionError.temporarilyUnavailable) {
            try await harness.deleter.deleteCloudData(of: profile.id)
        }
    }

    @Test("leftover content goes while the mark of this workspace stands")
    func deletesLeftoversUnderTheMark() async throws {
        let harness = DeleterHarness(profile: profile)
        try await harness.deleter.deleteCloudData(of: profile.id)
        await harness.content.restore()

        try await harness.deleter.deleteLeftoverContent(
            of: AppleWorkspaceDeletionMark(workspaceID: profile.id, deletedAt: harness.now)
        )

        #expect(await harness.content.exists == false)
    }

    @Test("a new workspace's content is never taken for leftovers")
    func keepsContentOfANewWorkspace() async throws {
        let harness = DeleterHarness(profile: profile)
        let oldMark = AppleWorkspaceDeletionMark(workspaceID: UUID(), deletedAt: harness.now)

        try await harness.deleter.deleteLeftoverContent(of: oldMark)
        #expect(await harness.content.exists)

        try await harness.deleter.deleteCloudData(of: profile.id)
        await harness.content.restore()
        try await harness.deleter.deleteLeftoverContent(of: oldMark)
        #expect(await harness.content.exists)
    }

    @Test("only the workspace the user confirmed is deleted")
    func refusesAnotherWorkspaceThanConfirmed() async throws {
        let harness = DeleterHarness(profile: profile)

        await #expect(throws: AppleDataDeletionError.workspaceChanged) {
            try await harness.deleter.deleteCloudData(of: UUID())
        }

        #expect(harness.trace.events.isEmpty)
        #expect(await harness.content.exists)
        #expect(try await harness.store.fetchWorkspaceState() == .active(profile))
    }

    @Test("a mark of another workspace or no workspace at all deletes nothing")
    func refusesForeignMarkAndMissingWorkspace() async throws {
        let marked = DeleterHarness(profile: profile)
        try await marked.deleter.deleteCloudData(of: profile.id)
        await marked.content.restore()
        marked.trace.clear()
        await #expect(throws: AppleDataDeletionError.workspaceChanged) {
            try await marked.deleter.deleteCloudData(of: UUID())
        }
        #expect(marked.trace.events.isEmpty)
        #expect(await marked.content.exists)

        let missing = DeleterHarness(profile: nil)
        await #expect(throws: AppleDataDeletionError.workspaceChanged) {
            try await missing.deleter.deleteCloudData(of: profile.id)
        }
        #expect(await missing.content.exists)
    }

    @Test("content that came back with a new workspace is not deleted again")
    func keepsContentOfAWorkspaceCreatedMeanwhile() async throws {
        let harness = DeleterHarness(profile: profile, contentReturnsAfterDeletions: 1)
        let successor = AppleWorkspaceProfile(displayName: "Neu")
        await harness.content.afterFirstDeletion { [gateway = harness.gateway] in
            await gateway.replace(with: .from(successor))
        }

        try await harness.deleter.deleteCloudData(of: profile.id)

        #expect(harness.trace.events == ["mark", "close", "delete", "check"])
        #expect(await harness.content.exists)
    }

    @Test("leftovers stay once a new workspace replaced the mark before the deletion")
    func leftoversStayUnderANewWorkspace() async throws {
        let harness = DeleterHarness(profile: profile)
        try await harness.deleter.deleteCloudData(of: profile.id)
        await harness.content.restore()
        await harness.gateway.replace(with: .from(AppleWorkspaceProfile(displayName: "Neu")))
        harness.trace.clear()

        try await harness.deleter.deleteLeftoverContent(
            of: AppleWorkspaceDeletionMark(workspaceID: profile.id, deletedAt: harness.now)
        )

        #expect(harness.trace.events.isEmpty)
        #expect(await harness.content.exists)
    }

    @Test("failures map to what the user can do about them")
    func mapsFailures() {
        #expect(AppleCloudDataDeleter.deletionError(for: CanonicalAppleWorkspaceStoreError.gateway(.rateLimited)) == .temporarilyUnavailable)
        #expect(AppleCloudDataDeleter.deletionError(for: CanonicalAppleWorkspaceGatewayError.accountUnavailable) == .notReady)
        #expect(AppleCloudDataDeleter.deletionError(for: CanonicalAppleWorkspaceStoreError.workspaceDeletionOutcomeUnknown) == .failed)
    }
}

@MainActor
private struct DeleterHarness {
    let now = Date(timeIntervalSinceReferenceDate: 5_000)
    let trace = DeletionTrace()
    let content: FakeWorkspaceContent
    let gateway: MarkingGateway
    let store: CanonicalAppleWorkspaceStore
    let deleter: AppleCloudDataDeleter

    init(
        profile: AppleWorkspaceProfile?,
        markError: CanonicalAppleWorkspaceGatewayError? = nil,
        closeFails: Bool = false,
        contentError: CanonicalAppleWorkspaceGatewayError? = nil,
        contentReturnsAfterDeletions: Int = 0
    ) {
        let trace = trace
        content = FakeWorkspaceContent(trace: trace, error: contentError, returnsAfterDeletions: contentReturnsAfterDeletions)
        gateway = MarkingGateway(record: profile.map(CanonicalAppleWorkspaceRecord.from), trace: trace, markError: markError)
        store = CanonicalAppleWorkspaceStore(gateway: gateway, now: { [now] in now })
        deleter = AppleCloudDataDeleter(canonicalWorkspaceStore: store, content: content) {
            trace.record("close")
            if closeFails { throw ProfileSessionError.backupInProgress }
        }
    }
}

@MainActor
private final class DeletionTrace {
    private(set) var events: [String] = []
    func record(_ event: String) { events.append(event) }
    func clear() { events = [] }
}

private actor FakeWorkspaceContent: AppleWorkspaceContentDeleting {
    private(set) var exists = true
    private let trace: DeletionTrace
    private let error: CanonicalAppleWorkspaceGatewayError?
    private var returnsAfterDeletions: Int

    init(trace: DeletionTrace, error: CanonicalAppleWorkspaceGatewayError?, returnsAfterDeletions: Int) {
        self.trace = trace
        self.error = error
        self.returnsAfterDeletions = returnsAfterDeletions
    }

    private var afterFirstDeletion: (@Sendable () async -> Void)?

    func restore() { exists = true }
    func afterFirstDeletion(_ action: @escaping @Sendable () async -> Void) { afterFirstDeletion = action }

    func deleteContent() async throws {
        await trace.record("delete")
        if let error { throw error }
        if returnsAfterDeletions > 0 {
            returnsAfterDeletions -= 1
        } else {
            exists = false
        }
        if let action = afterFirstDeletion {
            afterFirstDeletion = nil
            await action()
        }
    }

    func hasContent() async throws -> Bool {
        await trace.record("check")
        return exists
    }
}

private actor MarkingGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord?
    private let trace: DeletionTrace
    private let markError: CanonicalAppleWorkspaceGatewayError?

    init(record: CanonicalAppleWorkspaceRecord?, trace: DeletionTrace, markError: CanonicalAppleWorkspaceGatewayError?) {
        self.record = record
        self.trace = trace
        self.markError = markError
    }

    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord? { record }

    /// As when another device creates a new workspace over the mark.
    func replace(with record: CanonicalAppleWorkspaceRecord) { self.record = record }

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
        throw CanonicalAppleWorkspaceGatewayError.other
    }

    func markCanonicalRecordDeleted(expectedProfileID: UUID, modifiedAt: Date) async throws -> CanonicalAppleWorkspaceRecord {
        await trace.record("mark")
        if let markError { throw markError }
        guard var record, record.profileID == expectedProfileID.uuidString else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        record.transferStatus = CanonicalAppleWorkspaceRecordCodec.deletedStatus
        record.displayName = ""
        record.modifiedAt = modifiedAt
        self.record = record
        return record
    }
}

@MainActor
struct AppleDataDeletionControllerTests {
    private let mark = AppleWorkspaceDeletionMark(workspaceID: UUID(), deletedAt: Date(timeIntervalSinceReferenceDate: 9_000))

    @Test("deleting removes the cloud data, then signs out on this device")
    func deletesAndSignsOut() async throws {
        let harness = await ControllerHarness(applyResult: .openedCloud)

        let failure = await harness.controller.deleteAppleData(of: mark.workspaceID)

        #expect(failure == nil)
        #expect(harness.deleter.events == ["cloud"])
        #expect(harness.logout.events == ["logout"])
        #expect(harness.controller.selection == .local)
        #expect(harness.controller.state == .local)
        #expect(harness.controller.isAppleWorkspaceAccessGranted == false)
        #expect(harness.controller.isDeletingAppleData == false)
    }

    @Test("a deletion that stops keeps the sign-in and checks what was reached")
    func stoppedDeletionKeepsTheSignIn() async throws {
        let harness = await ControllerHarness(applyResult: .openedCloud)
        harness.deleter.cloudError = .temporarilyUnavailable

        let failure = await harness.controller.deleteAppleData(of: mark.workspaceID)
        await harness.controller.currentRefreshTask?.value

        #expect(failure == .temporarilyUnavailable)
        #expect(harness.logout.events.isEmpty)
        #expect(harness.controller.selection == .apple)
        #expect(harness.controller.isDeletingAppleData == false)
        #expect(harness.session.applyCount == 2)
    }

    @Test("nothing is deleted without a confirmed Apple profile")
    func refusesWithoutReadyProfile() async throws {
        let harness = await ControllerHarness(applyResult: .unchanged, iCloud: .unavailable)

        #expect(await harness.controller.deleteAppleData(of: mark.workspaceID) == .notReady)
        #expect(harness.deleter.events.isEmpty)
    }

    @Test("no check opens the workspace while the data is being deleted")
    func checksWaitForTheDeletion() async throws {
        let harness = await ControllerHarness(applyResult: .openedCloud)
        harness.deleter.onCloud = { [controller = harness.controller] in
            controller.refresh()
            controller.checkForWorkspaceDeletedElsewhere()
        }

        _ = await harness.controller.deleteAppleData(of: mark.workspaceID)

        #expect(harness.session.applyCount == 1)
        #expect(harness.session.watchCount == 0)
    }

    @Test("a cleanup that fails on the device still counts as deleted in iCloud")
    func reportsLocalLeftoversSeparately() async throws {
        let harness = await ControllerHarness(applyResult: .openedCloud)
        harness.logout.logoutError = AppleLogoutError.cacheCleanupFailed

        #expect(await harness.controller.deleteAppleData(of: mark.workspaceID) == nil)
        #expect(harness.controller.logoutStatus == .cacheCleanupFailed)
    }

    @Test("a device with a copy of deleted data keeps it closed and deletes what it uploaded")
    func publishesTheCopyOfDeletedData() async throws {
        let harness = await ControllerHarness(applyResult: .closedDeletedWorkspace(mark, holdsLocalCopy: true))
        await harness.controller.currentLeftoverCleanup?.value

        #expect(harness.controller.deletedWorkspaceCopy == mark)
        #expect(harness.controller.isAppleWorkspaceAccessGranted == false)
        #expect(harness.controller.state == .appleReady)
        #expect(harness.deleter.events == ["leftover"])
    }

    @Test("the copy is reported once, however often it is found")
    func reportsTheCopyOnce() async throws {
        let harness = await ControllerHarness(applyResult: .closedDeletedWorkspace(mark, holdsLocalCopy: true))
        await harness.controller.currentLeftoverCleanup?.value

        harness.controller.refresh()
        await harness.controller.currentRefreshTask?.value
        await harness.controller.currentLeftoverCleanup?.value

        #expect(harness.deleter.events == ["leftover"])
    }

    @Test("a device without a copy has nothing to offer")
    func deletedDataWithoutCopy() async throws {
        let harness = await ControllerHarness(applyResult: .closedDeletedWorkspace(mark, holdsLocalCopy: false))

        #expect(harness.controller.deletedWorkspaceCopy == nil)
        #expect(harness.deleter.events.isEmpty)
    }

    @Test("the watch closes an open workspace that was deleted elsewhere")
    func watchPublishesTheDeletion() async throws {
        let harness = await ControllerHarness(applyResult: .openedCloud)
        harness.session.watchResult = .closedDeletedWorkspace(mark, holdsLocalCopy: true)

        harness.controller.checkForWorkspaceDeletedElsewhere()
        await harness.controller.currentDeletionWatch?.value

        #expect(harness.controller.deletedWorkspaceCopy == mark)
        #expect(harness.controller.isAppleWorkspaceAccessGranted == false)
    }

    @Test("the watch asks nothing without an open Apple workspace")
    func watchNeedsAnOpenWorkspace() async throws {
        let harness = await ControllerHarness(applyResult: .keptLocal)

        harness.controller.checkForWorkspaceDeletedElsewhere()

        #expect(harness.controller.currentDeletionWatch == nil)
        #expect(harness.session.watchCount == 0)
    }

    @Test("removing the copy deletes its uploads first, then the device's content")
    func removesTheCopy() async throws {
        let harness = await ControllerHarness(applyResult: .closedDeletedWorkspace(mark, holdsLocalCopy: true))
        await harness.controller.currentLeftoverCleanup?.value
        harness.deleter.events = []
        harness.session.applyResult = .keptLocal

        let removed = await harness.controller.removeDeletedWorkspaceCopy()
        await harness.controller.currentRefreshTask?.value

        #expect(removed)
        #expect(harness.deleter.events == ["leftover"])
        #expect(harness.logout.events == ["discardDeleted"])
        #expect(harness.controller.deletedWorkspaceCopy == nil)
        #expect(harness.controller.selection == .apple)
    }

    @Test("the copy stays while its uploads cannot be deleted")
    func keepsTheCopyWhileUploadsRemain() async throws {
        let harness = await ControllerHarness(applyResult: .closedDeletedWorkspace(mark, holdsLocalCopy: true))
        await harness.controller.currentLeftoverCleanup?.value
        harness.deleter.leftoverError = .temporarilyUnavailable

        #expect(await harness.controller.removeDeletedWorkspaceCopy() == false)
        #expect(harness.logout.events.isEmpty)
        #expect(harness.controller.deletedWorkspaceCopy == mark)
        #expect(harness.controller.deletedWorkspaceCopyRemovalFailed)
    }

    @Test("a removal that fails on the device can be repeated")
    func repeatsAFailedRemoval() async throws {
        let harness = await ControllerHarness(applyResult: .closedDeletedWorkspace(mark, holdsLocalCopy: true))
        await harness.controller.currentLeftoverCleanup?.value
        harness.logout.discardError = AppleLogoutError.cacheCleanupFailed

        #expect(await harness.controller.removeDeletedWorkspaceCopy() == false)
        #expect(harness.controller.deletedWorkspaceCopyRemovalFailed)

        harness.logout.discardError = nil
        harness.session.applyResult = .keptLocal
        #expect(await harness.controller.removeDeletedWorkspaceCopy())
        #expect(harness.controller.deletedWorkspaceCopyRemovalFailed == false)
    }

    @Test("the copy outlasts a check that keeps the local workspace, and still needs the confirmation")
    func copyOutlastsALostGate() async throws {
        let harness = await ControllerHarness(applyResult: .closedDeletedWorkspace(mark, holdsLocalCopy: true))
        harness.session.applyResult = .keptLocal

        harness.controller.refresh()
        await harness.controller.currentRefreshTask?.value

        #expect(harness.controller.deletedWorkspaceCopy == mark)
        harness.controller.logout()
        #expect(harness.logout.events.isEmpty)
    }

    @Test("imports in quick succession are answered by one check now and one at the end of the interval")
    func syncAsksWithinLimitsAndCatchesUp() async throws {
        let harness = await ControllerHarness(applyResult: .openedCloud, minimumSyncCheckInterval: .seconds(3_600))

        harness.controller.checkForWorkspaceDeletedElsewhere(afterSync: true)
        await harness.controller.currentDeletionWatch?.value
        #expect(harness.session.watchCount == 1)

        // Deleted elsewhere right after that check; two more imports follow at once.
        harness.session.watchResult = .closedDeletedWorkspace(mark, holdsLocalCopy: true)
        harness.controller.checkForWorkspaceDeletedElsewhere(afterSync: true)
        harness.controller.checkForWorkspaceDeletedElsewhere(afterSync: true)
        #expect(harness.session.watchCount == 1)
        #expect(harness.scheduler.pendingCount == 1)

        // No further import and no activation: the waiting check still runs.
        harness.scheduler.runNext()
        await harness.controller.currentDeletionWatch?.value
        #expect(harness.session.watchCount == 2)
        #expect(harness.controller.deletedWorkspaceCopy == mark)
        #expect(harness.controller.isAppleWorkspaceAccessGranted == false)
    }

    @Test("an import during a running check is answered after it")
    func importDuringACheckIsNotLost() async throws {
        let harness = await ControllerHarness(applyResult: .openedCloud)

        harness.controller.checkForWorkspaceDeletedElsewhere()
        harness.controller.checkForWorkspaceDeletedElsewhere(afterSync: true)
        await harness.controller.currentDeletionWatch?.value
        await harness.controller.currentDeletionWatch?.value

        #expect(harness.session.watchCount == 2)
    }

    @Test("an activation asks at once, whatever the interval")
    func activationIsNotThrottled() async throws {
        let harness = await ControllerHarness(applyResult: .openedCloud, minimumSyncCheckInterval: .seconds(3_600))

        harness.controller.checkForWorkspaceDeletedElsewhere(afterSync: true)
        await harness.controller.currentDeletionWatch?.value
        harness.controller.checkForWorkspaceDeletedElsewhere()
        await harness.controller.currentDeletionWatch?.value

        #expect(harness.session.watchCount == 2)
    }

    @Test("a waiting check does not outlive a sign-out")
    func signOutDropsTheWaitingCheck() async throws {
        let harness = await ControllerHarness(applyResult: .openedCloud, minimumSyncCheckInterval: .seconds(3_600))
        harness.controller.checkForWorkspaceDeletedElsewhere(afterSync: true)
        await harness.controller.currentDeletionWatch?.value
        harness.controller.checkForWorkspaceDeletedElsewhere(afterSync: true)
        #expect(harness.scheduler.pendingCount == 1)

        harness.controller.logout()
        harness.scheduler.runAll()

        #expect(harness.scheduler.cancelledCount == 1)
        #expect(harness.session.watchCount == 1)
    }

    @Test("signing out removes the copy only after the user accepted losing it")
    func signingOutNeedsConfirmationForTheCopy() async throws {
        let harness = await ControllerHarness(applyResult: .closedDeletedWorkspace(mark, holdsLocalCopy: true))

        harness.controller.logout()
        #expect(harness.logout.events.isEmpty)
        #expect(harness.controller.deletedWorkspaceCopy == mark)

        harness.controller.logout(confirmingLossOfUnsyncedChanges: true)
        #expect(harness.logout.events == ["logout"])
        #expect(harness.controller.deletedWorkspaceCopy == nil)
    }
}

@MainActor
private struct ControllerHarness {
    let session: ScriptedProfileSession
    let deleter = RecordingDataDeleter()
    let logout = RecordingLogoutCoordinator()
    let scheduler = ManualScheduler()
    let controller: AppleProfileIdentityController

    init(
        applyResult: AppleProfileSessionApplyResult,
        iCloud: DeviceICloudAvailability = .available,
        minimumSyncCheckInterval: Duration = .zero
    ) async {
        session = ScriptedProfileSession(applyResult: applyResult)
        controller = AppleProfileIdentityController(
            source: FixedIdentityGateSource(snapshot: .init(session: .valid, iCloud: iCloud)),
            profileSession: session,
            logoutCoordinator: logout,
            dataDeleter: deleter,
            notifier: SilentAccountChangeNotifier(),
            retryScheduler: scheduler,
            minimumSyncCheckInterval: minimumSyncCheckInterval
        )
        await controller.currentRefreshTask?.value
    }
}

@MainActor
private final class ScriptedProfileSession: AppleProfileSessionManaging {
    var applyResult: AppleProfileSessionApplyResult
    var watchResult: AppleProfileSessionApplyResult?
    private(set) var applyCount = 0
    private(set) var watchCount = 0

    init(applyResult: AppleProfileSessionApplyResult) {
        self.applyResult = applyResult
    }

    func apply(_ state: AppleProfileGateState) async throws -> AppleProfileSessionApplyResult {
        applyCount += 1
        return state == .appleReady ? applyResult : .keptLocal
    }

    func invalidatePendingActivations() {}
    func closeAppleWorkspace() throws {}

    func closeWorkspaceDeletedElsewhere() async -> AppleProfileSessionApplyResult? {
        watchCount += 1
        return watchResult
    }
}

@MainActor
private final class RecordingDataDeleter: AppleDataDeleting {
    var events: [String] = []
    var cloudError: AppleDataDeletionError?
    var leftoverError: AppleDataDeletionError?
    var onCloud: (() -> Void)?

    func deleteCloudData(of workspaceID: UUID) async throws {
        events.append("cloud")
        onCloud?()
        if let cloudError { throw cloudError }
    }

    func deleteLeftoverContent(of mark: AppleWorkspaceDeletionMark) async throws {
        events.append("leftover")
        if let leftoverError { throw leftoverError }
    }
}

@MainActor
private final class RecordingLogoutCoordinator: AppleLogoutCoordinating {
    var events: [String] = []
    var logoutError: (any Error)?
    var discardError: (any Error)?

    func logout() throws {
        events.append("logout")
        if let logoutError { throw logoutError }
    }

    func retryCacheCleanup() throws {}
    func discardCloudStore() throws { events.append("discard") }

    func discardDeletedWorkspaceCopy() throws {
        if let discardError { throw discardError }
        events.append("discardDeleted")
    }
}

@MainActor
private final class FixedIdentityGateSource: IdentityGateRefreshing {
    let snapshot: IdentityGateSnapshot
    init(snapshot: IdentityGateSnapshot) { self.snapshot = snapshot }
    func refresh() async -> IdentityGateSnapshot { snapshot }
}

@MainActor
private final class SilentAccountChangeNotifier: AccountChangeNotifying {
    func observeAccountChanges(_ callback: @escaping @MainActor @Sendable () -> Void) -> any CancellableObservation {
        SilentObservation()
    }
}

private final class SilentObservation: CancellableObservation { func cancel() {} }

/// Runs what was scheduled only when the test says so; a cancelled action never runs.
@MainActor
private final class ManualScheduler: IdentityGateRetryScheduling {
    private var scheduled: [ManualObservation] = []

    var pendingCount: Int { scheduled.filter { $0.isCancelled == false }.count }
    var cancelledCount: Int { scheduled.filter(\.isCancelled).count }

    func schedule(
        after delay: Duration,
        action: @escaping @MainActor @Sendable () -> Void
    ) -> any CancellableObservation {
        let observation = ManualObservation(action: action)
        scheduled.append(observation)
        return observation
    }

    func runNext() {
        guard let index = scheduled.firstIndex(where: { $0.isCancelled == false }) else { return }
        scheduled.remove(at: index).action()
    }

    func runAll() {
        let waiting = scheduled.filter { $0.isCancelled == false }
        scheduled.removeAll { $0.isCancelled == false }
        waiting.forEach { $0.action() }
    }
}

private final class ManualObservation: CancellableObservation, @unchecked Sendable {
    let action: @MainActor @Sendable () -> Void
    private(set) var isCancelled = false

    init(action: @escaping @MainActor @Sendable () -> Void) { self.action = action }
    func cancel() { isCancelled = true }
}
