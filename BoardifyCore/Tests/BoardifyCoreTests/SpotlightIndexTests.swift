import Foundation
import Testing
@testable import BoardifyCore

struct SpotlightIndexPlannerTests {
    private let scope = WorkspaceScope(kind: .local, workspaceID: UUID())

    @Test("without a manifest, with another workspace or an older index version everything is rebuilt")
    func rebuildsWhenTheManifestDoesNotFit() {
        let current = [entry("a", "Titel")]
        let other = WorkspaceScope(kind: .cloud, workspaceID: UUID())

        #expect(SpotlightIndexPlanner.plan(manifest: nil, scope: scope, current: current, forceRebuild: false) == .rebuild(current))
        #expect(SpotlightIndexPlanner.plan(
            manifest: SpotlightIndexManifest(scope: other, entries: current),
            scope: scope, current: current, forceRebuild: false
        ) == .rebuild(current))
        var old = SpotlightIndexManifest(scope: scope, entries: current)
        old.version = SpotlightIndexManifest.currentVersion - 1
        #expect(SpotlightIndexPlanner.plan(manifest: old, scope: scope, current: current, forceRebuild: false) == .rebuild(current))
        #expect(SpotlightIndexPlanner.plan(
            manifest: SpotlightIndexManifest(scope: scope, entries: current),
            scope: scope, current: current, forceRebuild: true
        ) == .rebuild(current))
    }

    @Test("an index that fits gets only what was added, changed or removed")
    func updatesOnlyTheDifference() {
        let kept = entry("kept", "Bleibt")
        let changedBefore = entry("changed", "Alt")
        let changedNow = entry("changed", "Neu")
        let removed = entry("removed", "Weg")
        let added = entry("added", "Neu dabei")
        let manifest = SpotlightIndexManifest(scope: scope, entries: [kept, changedBefore, removed])

        let plan = SpotlightIndexPlanner.plan(
            manifest: manifest,
            scope: scope,
            current: [kept, changedNow, added],
            forceRebuild: false
        )

        #expect(plan == .update(index: [changedNow, added], remove: [removed]))
        #expect(SpotlightIndexPlanner.plan(manifest: manifest, scope: scope, current: [kept, changedBefore, removed], forceRebuild: false) == .upToDate)
    }

    private func entry(_ id: String, _ fingerprint: String) -> SpotlightIndexEntry {
        SpotlightIndexEntry(id: "\(scope.stringValue):\(id)", kind: .task, fingerprint: fingerprint)
    }
}

@MainActor
struct SpotlightIndexCoordinatorTests {
    @Test("the first run clears everything Boardify indexed and indexes the active workspace")
    func firstRunRebuilds() async throws {
        let fixture = try SpotlightFixture()
        let project = try fixture.harness.createProject(title: "Kunden")
        let column = try #require(project.columns.first)
        _ = try fixture.harness.board.createTask(projectID: project.project.id, columnID: column.id, title: "Angebot", details: nil, priority: .none, dueOn: nil)
        _ = try fixture.harness.board.createNote(projectID: project.project.id, title: "Kickoff", markdown: "Erste Zeile\nZweite Zeile")

        await fixture.coordinator.refresh(forceRebuild: false)

        #expect(fixture.indexer.calls.first == "removeAll")
        #expect(fixture.indexer.indexedTitles == ["Kunden", "Angebot", "Kickoff"])
        #expect(fixture.indexer.indexedNotes.first?.textStart == "Erste Zeile Zweite Zeile")
        #expect(fixture.store.read()?.entries.count == 3)
    }

    @Test("a later run changes only what differs and keeps the rest")
    func laterRunUpdatesTheDifference() async throws {
        let fixture = try SpotlightFixture()
        let project = try fixture.harness.createProject(title: "Kunden")
        let column = try #require(project.columns.first)
        let task = try fixture.harness.board.createTask(projectID: project.project.id, columnID: column.id, title: "Angebot", details: nil, priority: .none, dueOn: nil)
        await fixture.coordinator.refresh(forceRebuild: false)
        fixture.indexer.reset()

        _ = try fixture.harness.board.renameTask(id: task.id, title: "Angebot senden")
        await fixture.coordinator.refresh(forceRebuild: false)

        #expect(fixture.indexer.calls == ["index"])
        #expect(fixture.indexer.indexedTitles == ["Angebot senden"])
    }

    @Test("deleted items leave the index")
    func deletedItemsLeave() async throws {
        let fixture = try SpotlightFixture()
        let project = try fixture.harness.createProject(title: "Kunden")
        await fixture.coordinator.refresh(forceRebuild: false)
        fixture.indexer.reset()

        try fixture.harness.board.deleteProject(id: project.project.id)
        await fixture.coordinator.refresh(forceRebuild: false)

        #expect(fixture.indexer.calls == ["remove"])
        #expect(fixture.indexer.removedIDs.count == 1)
    }

    @Test("while the gate refuses, an index with its manifest stays as it is")
    func refusedGateLeavesTheIndex() async throws {
        let fixture = try SpotlightFixture()
        _ = try fixture.harness.createProject(title: "Apple")
        await fixture.coordinator.refresh(forceRebuild: false)
        let manifest = fixture.store.read()
        fixture.indexer.reset()
        fixture.gateSource.hasStoredAppleSession = true
        fixture.gateSource.identityState = .temporarilyUnavailable

        await fixture.coordinator.refresh(forceRebuild: false)

        #expect(fixture.indexer.calls.isEmpty)
        #expect(fixture.store.read() == manifest)
    }

    @Test("without a manifest a refused gate still clears what Boardify indexed")
    func refusedGateClearsWithoutManifest() async throws {
        let fixture = try SpotlightFixture()
        _ = try fixture.harness.createProject(title: "Apple")
        await fixture.coordinator.refresh(forceRebuild: false)
        fixture.indexer.reset()
        // Sign-out removed the manifest, but the Apple session could not be removed yet.
        try fixture.store.removeAppleArtifacts()
        fixture.gateSource.hasStoredAppleSession = true
        fixture.gateSource.identityState = .temporarilyUnavailable

        await fixture.coordinator.refresh(forceRebuild: false)

        #expect(fixture.indexer.calls == ["removeAll"])
        #expect(fixture.store.read() == nil)
    }

    @Test("a workspace switch is indexed right away, other changes after the pause")
    func workspaceSwitchSkipsThePause() async throws {
        let fixture = try SpotlightFixture()
        _ = try fixture.harness.createProject(title: "Kunden")
        let scope = fixture.harness.session.activeScope
        let (events, continuation) = AsyncStream.makeStream(of: WorkspaceChangeEvent.self)
        let pauses = SpotlightPauseCounter()
        let indexer = fixture.indexer
        let run = Task { @MainActor in
            await fixture.coordinator.run(events: events) { _ in
                if pauses.count == 0 {
                    pauses.callsBeforeFirstPause = indexer.calls.count
                }
                pauses.count += 1
            }
        }
        defer { run.cancel() }

        continuation.yield(WorkspaceChangeEvent(scope: scope, kind: .rebuilt, source: .app))
        continuation.yield(WorkspaceChangeEvent(scope: scope, kind: .contentChanged, source: .app))
        var attempts = 0
        while fixture.indexer.calls.isEmpty || pauses.count == 0, attempts < 2_000 {
            attempts += 1
            await Task.yield()
        }

        #expect(fixture.indexer.calls.first == "removeAll")
        #expect(pauses.callsBeforeFirstPause > 0, "The switch was indexed before any pause")
        #expect(pauses.count == 1)
    }

    @Test("a failed run keeps the old manifest, so the next run tries again")
    func failedRunIsRetried() async throws {
        let fixture = try SpotlightFixture()
        _ = try fixture.harness.createProject(title: "Kunden")
        fixture.indexer.fails = true

        await fixture.coordinator.refresh(forceRebuild: false)
        #expect(fixture.store.read() == nil)

        fixture.indexer.fails = false
        await fixture.coordinator.refresh(forceRebuild: false)
        #expect(fixture.store.read()?.entries.count == 1)
    }

    @Test("sign-out removes the manifest, so the next run clears the Apple entries first")
    func signOutForcesAClearingRebuild() async throws {
        let fixture = try SpotlightFixture()
        _ = try fixture.harness.createProject(title: "Kunden")
        await fixture.coordinator.refresh(forceRebuild: false)
        fixture.indexer.reset()

        try fixture.store.removeAppleArtifacts()
        await fixture.coordinator.refresh(forceRebuild: false)

        #expect(fixture.store.read() != nil)
        #expect(fixture.indexer.calls.first == "removeAll")
    }
}

@MainActor
private final class SpotlightPauseCounter {
    var count = 0
    var callsBeforeFirstPause = 0
}

@MainActor
private struct SpotlightFixture {
    let harness: BoardSessionTestHarness
    let gateSource: SpotlightGateSource
    let store: SpotlightManifestStore
    let indexer: SpotlightIndexerDouble
    let coordinator: SpotlightIndexCoordinator

    init() throws {
        harness = try BoardSessionTestHarness()
        gateSource = SpotlightGateSource(session: harness.session)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Spotlight-\(UUID().uuidString)", isDirectory: true)
        store = SpotlightManifestStore(fileURL: directory.appendingPathComponent("SpotlightIndex.json"))
        indexer = SpotlightIndexerDouble()
        coordinator = SpotlightIndexCoordinator(
            catalog: IntegrationCatalog(
                session: harness.session,
                gate: IntegrationWorkspaceGate(source: gateSource, timeout: .zero)
            ),
            indexer: indexer,
            store: store
        )
    }
}

@MainActor
private final class SpotlightIndexerDouble: SpotlightIndexing {
    private struct IndexFailure: Error {}
    var calls: [String] = []
    var indexedTitles: [String] = []
    var indexedNotes: [IntegrationNoteItem] = []
    var removedIDs: [String] = []
    var fails = false

    func removeAll() async throws {
        calls.append("removeAll")
        if fails { throw IndexFailure() }
    }

    func index(_ batch: SpotlightIndexBatch) async throws {
        calls.append("index")
        if fails { throw IndexFailure() }
        indexedTitles += batch.projects.map(\.title) + batch.tasks.map(\.title) + batch.notes.map(\.title)
        indexedNotes += batch.notes
    }

    func remove(_ entries: [SpotlightIndexEntry]) async throws {
        calls.append("remove")
        if fails { throw IndexFailure() }
        removedIDs += entries.map(\.id)
    }

    func reset() {
        calls = []
        indexedTitles = []
        indexedNotes = []
        removedIDs = []
    }
}

/// Answers like a settled local profile without Apple session unless a test says otherwise.
@MainActor
private final class SpotlightGateSource: IntegrationGateSource {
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
