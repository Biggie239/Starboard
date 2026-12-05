import Foundation
import Testing
@testable import BoardifyCore

@MainActor
struct TodaySnapshotPublisherTests {
    @Test("publishing writes the snapshot of the workspace the gate allows")
    func publishesAllowedWorkspace() async throws {
        let fixture = try PublisherFixture()
        let project = try fixture.harness.createProject(title: "Projekt")
        let column = try #require(project.columns.first)
        let task = try fixture.harness.board.createTask(
            projectID: project.project.id,
            columnID: column.id,
            title: "Heute fällig",
            details: nil,
            priority: .high,
            dueOn: fixture.now()
        )

        let changed = await fixture.publisher.publish()

        #expect(changed)
        let snapshot = try #require(fixture.store.read())
        #expect(snapshot.scope == fixture.harness.session.activeScope)
        #expect(snapshot.dueToday.items.map(\.id) == [task.id])
    }

    @Test("a refused gate publishes the neutral snapshot instead of local content")
    func refusedGatePublishesNeutralSnapshot() async throws {
        let fixture = try PublisherFixture()
        _ = try fixture.harness.createProject(title: "Lokal")
        fixture.gateSource.hasStoredAppleSession = true
        fixture.gateSource.hasSettledFirstCheck = true
        fixture.gateSource.identityState = .temporarilyUnavailable

        _ = await fixture.publisher.publish()

        let snapshot = try #require(fixture.store.read())
        #expect(snapshot.scope == nil)
        #expect(snapshot.dueToday.items.isEmpty)
    }

    @Test("an unchanged workspace is not written again on the same day")
    func unchangedWorkspaceIsNotRewritten() async throws {
        let fixture = try PublisherFixture()

        #expect(await fixture.publisher.publish())
        #expect(await fixture.publisher.publish() == false)
    }

    @Test("a new day writes again even when nothing else changed")
    func newDayRewrites() async throws {
        let fixture = try PublisherFixture()
        #expect(await fixture.publisher.publish())

        fixture.clock.now = Calendar.current.date(byAdding: .day, value: 1, to: fixture.clock.now) ?? fixture.clock.now

        #expect(await fixture.publisher.publish())
        #expect(fixture.store.read()?.generatedAt == fixture.clock.now)
    }

    @Test("saved changes are published after a short pause")
    func savedChangesArePublished() async throws {
        let fixture = try PublisherFixture()
        let counter = PublishCounter()
        let events = fixture.harness.session.changeFeed.events()
        let run = Task { @MainActor in
            await fixture.publisher.run(events: events, pause: { _ in await Task.yield() }) {
                counter.count += 1
            }
        }
        defer { run.cancel() }
        let project = try fixture.harness.createProject(title: "Projekt")
        let column = try #require(project.columns.first)
        _ = try fixture.harness.board.createTask(
            projectID: project.project.id,
            columnID: column.id,
            title: "Heute fällig",
            details: nil,
            priority: .none,
            dueOn: fixture.now()
        )

        var attempts = 0
        while counter.count == 0, attempts < 10_000 {
            attempts += 1
            await Task.yield()
        }

        #expect(counter.count >= 1)
        #expect(fixture.store.read()?.dueToday.items.map(\.title) == ["Heute fällig"])
    }
}

@MainActor
private final class PublishCounter {
    var count = 0
}

@MainActor
private final class MutableClock {
    var now: Date

    init(now: Date) {
        self.now = now
    }
}

@MainActor
private struct PublisherFixture {
    let harness: BoardSessionTestHarness
    let gateSource: PublisherGateSource
    let store: TodaySnapshotStore
    let clock: MutableClock
    let publisher: TodaySnapshotPublisher

    init() throws {
        harness = try BoardSessionTestHarness()
        gateSource = PublisherGateSource(session: harness.session)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TodayPublisher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = TodaySnapshotStore(rootDirectory: directory)
        let clock = MutableClock(
            now: Calendar.current.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 11)) ?? .distantPast
        )
        self.clock = clock
        publisher = TodaySnapshotPublisher(
            session: harness.session,
            gate: IntegrationWorkspaceGate(source: gateSource, timeout: .zero),
            store: store,
            now: { clock.now },
            calendar: .current
        )
    }

    func now() -> Date {
        clock.now
    }
}

/// Answers like a local profile without Apple session unless a test says otherwise.
@MainActor
private final class PublisherGateSource: IntegrationGateSource {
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
