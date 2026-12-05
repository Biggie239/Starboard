import Foundation
import Testing
@testable import BoardifyCore

@MainActor
struct TodayTaskCompletionServiceTests {
    @Test("a task of the shown workspace is completed and the widget snapshot catches up")
    func completesTaskAndRepublishes() async throws {
        let fixture = try CompletionFixture()
        let task = try fixture.addTaskDueToday("Angebot senden")
        _ = await fixture.publisher.publish()
        let scope = try #require(fixture.harness.session.activeScope)

        let outcome = await fixture.service.complete(taskID: task.id, in: scope)

        #expect(outcome == .completed)
        #expect(try fixture.harness.board.fetchTask(id: task.id)?.completedAt != nil)
        #expect(fixture.store.read()?.dueToday.items.isEmpty == true)
        #expect(fixture.harness.session.changeFeed.lastEvent?.source == .integration)
    }

    @Test("a task completed elsewhere before counts as done")
    func alreadyCompletedCountsAsDone() async throws {
        let fixture = try CompletionFixture()
        let task = try fixture.addTaskDueToday("Schon erledigt")
        _ = try fixture.harness.board.completeTask(id: task.id)
        let scope = try #require(fixture.harness.session.activeScope)

        #expect(await fixture.service.complete(taskID: task.id, in: scope) == .alreadyCompleted)
    }

    @Test("a task that no longer exists changes nothing")
    func missingTaskChangesNothing() async throws {
        let fixture = try CompletionFixture()
        let scope = try #require(fixture.harness.session.activeScope)

        #expect(await fixture.service.complete(taskID: UUID(), in: scope) == .taskNotFound)
    }

    @Test("a widget showing another workspace completes nothing and gets the current snapshot")
    func otherWorkspaceCompletesNothing() async throws {
        let fixture = try CompletionFixture()
        let task = try fixture.addTaskDueToday("Gleiche ID")
        let otherScope = WorkspaceScope(kind: .cloud, workspaceID: UUID())

        let outcome = await fixture.service.complete(taskID: task.id, in: otherScope)

        #expect(outcome == .scopeMismatch)
        #expect(try fixture.harness.board.fetchTask(id: task.id)?.completedAt == nil)
        #expect(fixture.store.read()?.dueToday.items.map(\.id) == [task.id])
    }

    @Test("a refused gate completes nothing and leaves the neutral snapshot")
    func refusedGateCompletesNothing() async throws {
        let fixture = try CompletionFixture()
        let task = try fixture.addTaskDueToday("Lokal")
        let scope = try #require(fixture.harness.session.activeScope)
        fixture.gateSource.hasStoredAppleSession = true
        fixture.gateSource.identityState = .temporarilyUnavailable

        let outcome = await fixture.service.complete(taskID: task.id, in: scope)

        #expect(outcome == .refused(.iCloudUnavailable))
        #expect(try fixture.harness.board.fetchTask(id: task.id)?.completedAt == nil)
        #expect(fixture.store.read()?.scope == nil)
    }

    @Test("only a completed or already completed task counts as done for the widget")
    func onlyCompletionCountsAsDone() {
        let done: [TodayTaskCompletionOutcome] = [.completed, .alreadyCompleted]
        let notDone: [TodayTaskCompletionOutcome] = [
            .taskNotFound, .scopeMismatch, .refused(.iCloudUnavailable), .notWritable, .failed,
        ]

        #expect(done.allSatisfy { $0.countsAsDone })
        #expect(notDone.allSatisfy { $0.countsAsDone == false })
    }

    @Test("a read-only workspace completes nothing")
    func readOnlyWorkspaceCompletesNothing() async throws {
        let fixture = try CompletionFixture()
        let task = try fixture.addTaskDueToday("Gesperrt")
        let scope = try #require(fixture.harness.session.activeScope)
        fixture.harness.session.boardMutationAvailability.current = .readOnly

        #expect(await fixture.service.complete(taskID: task.id, in: scope) == .notWritable)
        #expect(try fixture.harness.board.fetchTask(id: task.id)?.completedAt == nil)
    }

    @Test("during a backup step nothing is completed, and the widget keeps its check-off for afterwards")
    func backupStepCompletesNothing() async throws {
        let fixture = try CompletionFixture()
        let task = try fixture.addTaskDueToday("Während des Backups")
        let scope = try #require(fixture.harness.session.activeScope)
        #expect(fixture.harness.session.beginBackup())

        #expect(await fixture.service.complete(taskID: task.id, in: scope) == .notWritable)
        #expect(try fixture.harness.board.fetchTask(id: task.id)?.completedAt == nil)
        // Nothing reports the end of the lock to the widget, so its snapshot never shows it.
        _ = await fixture.publisher.publish()
        #expect(fixture.store.read()?.isWritable == true)

        fixture.harness.session.endBackup()
        #expect(await fixture.service.complete(taskID: task.id, in: scope) == .completed)
    }
}

@MainActor
private struct CompletionFixture {
    let harness: BoardSessionTestHarness
    let gateSource: CompletionGateSource
    let store: TodaySnapshotStore
    let publisher: TodaySnapshotPublisher
    let service: TodayTaskCompletionService

    init() throws {
        harness = try BoardSessionTestHarness()
        gateSource = CompletionGateSource(session: harness.session)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TodayCompletion-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = TodaySnapshotStore(rootDirectory: directory)
        let gate = IntegrationWorkspaceGate(source: gateSource, timeout: .zero)
        publisher = TodaySnapshotPublisher(session: harness.session, gate: gate, store: store)
        service = TodayTaskCompletionService(session: harness.session, gate: gate, publisher: publisher)
    }

    func addTaskDueToday(_ title: String) throws -> WorkspaceTaskValue {
        let project = try harness.createProject(title: "Projekt \(title)")
        let column = try #require(project.columns.first { $0.role != .completion })
        return try harness.board.createTask(
            projectID: project.project.id,
            columnID: column.id,
            title: title,
            details: nil,
            priority: .none,
            dueOn: .now
        )
    }
}

/// Answers like a settled local profile without Apple session unless a test says otherwise.
@MainActor
private final class CompletionGateSource: IntegrationGateSource {
    private let session: ProfileSession
    var selection = ProfileSelection.apple
    var hasStoredAppleSession = false
    var hasSettledFirstCheck = true
    var identityState = AppleProfileGateState.local

    init(session: ProfileSession) {
        self.session = session
    }

    var activeScope: WorkspaceScope? {
        session.activeScope
    }
}
