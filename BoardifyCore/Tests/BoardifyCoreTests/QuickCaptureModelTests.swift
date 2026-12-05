import Foundation
import Observation
import Testing
@testable import BoardifyCore

@MainActor
struct QuickCaptureModelTests {
    @Test("opening lists the projects of the ready workspace and preselects the last captured one")
    func openingPreselectsTheLastCapturedProject() async throws {
        let fixture = try QuickCaptureFixture()
        let first = try fixture.harness.createProject(title: "Kunden")
        let last = try fixture.harness.createProject(title: "Privat")
        let scope = try #require(fixture.harness.session.activeScope)
        fixture.memory.remember(last.project.id, in: scope)

        await fixture.model.prepare()

        #expect(fixture.model.availability == .ready)
        #expect(fixture.model.projects.map(\.title) == ["Kunden", "Privat"])
        #expect(fixture.model.projects.first?.id == ScopedEntityID(scope: scope, id: first.project.id))
        #expect(fixture.model.selectedProjectID == ScopedEntityID(scope: scope, id: last.project.id))
    }

    @Test("adding reports what was added, keeps the project and starts the next capture empty")
    func addingReportsAndResets() async throws {
        let fixture = try QuickCaptureFixture()
        _ = try fixture.harness.createProject(title: "Kunden")
        let chosen = try fixture.harness.createProject(title: "Privat")
        let scope = try #require(fixture.harness.session.activeScope)
        await fixture.model.prepare()
        fixture.model.selectedProjectID = ScopedEntityID(scope: scope, id: chosen.project.id)
        fixture.model.title = "  Angebot senden "
        fixture.model.due = .today

        await fixture.model.add()

        #expect(fixture.model.outcome == .added(task: "Angebot senden", project: "Privat"))
        #expect(fixture.model.title.isEmpty)
        #expect(fixture.model.due == .none)
        #expect(fixture.model.selectedProjectID == ScopedEntityID(scope: scope, id: chosen.project.id))
        #expect(fixture.captured == [.today])
        let task = try #require(try fixture.harness.board.fetchAllTasks().first)
        #expect(task.projectID == chosen.project.id)
        #expect(task.dueAt != nil)
    }

    @Test("an empty title cannot be added")
    func emptyTitleIsNotAdded() async throws {
        let fixture = try QuickCaptureFixture()
        _ = try fixture.harness.createProject(title: "Kunden")
        await fixture.model.prepare()
        fixture.model.title = "   "

        #expect(fixture.model.canAdd == false)
        await fixture.model.add()

        #expect(fixture.model.outcome == nil)
        #expect(try fixture.harness.board.fetchAllTasks().isEmpty)
    }

    @Test("a refused gate is explained instead of listing the local workspace")
    func refusedGateIsExplained() async throws {
        let fixture = try QuickCaptureFixture()
        _ = try fixture.harness.createProject(title: "Lokal")
        fixture.gateSource.hasStoredAppleSession = true
        fixture.gateSource.identityState = .appleNeedsICloud

        await fixture.model.prepare()

        #expect(fixture.model.availability == .unavailable(.refused(.iCloudMissing)))
        #expect(fixture.model.projects.isEmpty)
        #expect(fixture.model.canAdd == false)
    }

    @Test("without projects the capture asks for one first")
    func noProjectAsksForOne() async throws {
        let fixture = try QuickCaptureFixture()
        fixture.model.title = "Aufgabe"

        await fixture.model.prepare()

        #expect(fixture.model.availability == .noProject)
        #expect(fixture.model.canAdd == false)
    }

    @Test("a failed add keeps the title and says why")
    func failedAddKeepsTheTitle() async throws {
        let fixture = try QuickCaptureFixture()
        _ = try fixture.harness.createProject(title: "Kunden")
        await fixture.model.prepare()
        fixture.harness.session.boardMutationAvailability.current = .readOnly
        fixture.model.title = "Angebot"

        await fixture.model.add()

        #expect(fixture.model.outcome == .failed(.notWritable))
        #expect(fixture.model.title == "Angebot")
        #expect(fixture.captured.isEmpty)
    }

    @Test("a second attempt that fails the same way still reports a change")
    func repeatedFailureReportsAgain() async throws {
        let fixture = try QuickCaptureFixture()
        _ = try fixture.harness.createProject(title: "Kunden")
        await fixture.model.prepare()
        fixture.harness.session.boardMutationAvailability.current = .readOnly
        fixture.model.title = "Angebot"
        await fixture.model.add()
        let reported = ReportCounter()

        withObservationTracking {
            _ = fixture.model.outcome
        } onChange: {
            Task { @MainActor in reported.count += 1 }
        }
        await fixture.model.add()
        await Task.yield()

        #expect(fixture.model.outcome == .failed(.notWritable))
        #expect(reported.count == 1)
    }

    @Test("a project deleted meanwhile is reported and leaves the list")
    func deletedProjectLeavesTheList() async throws {
        let fixture = try QuickCaptureFixture()
        let kept = try fixture.harness.createProject(title: "Kunden")
        let deleted = try fixture.harness.createProject(title: "Alt")
        let scope = try #require(fixture.harness.session.activeScope)
        await fixture.model.prepare()
        fixture.model.selectedProjectID = ScopedEntityID(scope: scope, id: deleted.project.id)
        try fixture.harness.board.deleteProject(id: deleted.project.id)
        fixture.model.title = "Aufgabe"

        await fixture.model.add()

        #expect(fixture.model.outcome == .failed(.notFound))
        #expect(fixture.model.projects.map(\.title) == ["Kunden"])
        #expect(fixture.model.selectedProjectID == ScopedEntityID(scope: scope, id: kept.project.id))
        #expect(fixture.model.title == "Aufgabe")
    }

    @Test("opening again keeps a chosen project and drops the last confirmation")
    func reopeningKeepsTheChoice() async throws {
        let fixture = try QuickCaptureFixture()
        let chosen = try fixture.harness.createProject(title: "Kunden")
        _ = try fixture.harness.createProject(title: "Privat")
        let scope = try #require(fixture.harness.session.activeScope)
        await fixture.model.prepare()
        fixture.model.title = "Erste"
        await fixture.model.add()
        fixture.model.selectedProjectID = ScopedEntityID(scope: scope, id: chosen.project.id)

        await fixture.model.prepare()

        #expect(fixture.model.outcome == nil)
        #expect(fixture.model.selectedProjectID == ScopedEntityID(scope: scope, id: chosen.project.id))
    }
}

@MainActor
private final class QuickCaptureFixture {
    let harness: BoardSessionTestHarness
    let gateSource: QuickCaptureGateSource
    let memory = QuickCaptureProjectMemory()
    let model: QuickCaptureModel
    private(set) var captured: [TaskCaptureDue] = []

    init() throws {
        harness = try BoardSessionTestHarness()
        gateSource = QuickCaptureGateSource(session: harness.session)
        let gate = IntegrationWorkspaceGate(source: gateSource, timeout: .zero)
        let capture = TaskCaptureService(
            session: harness.session,
            projectMemory: memory,
            windowSelection: MemoryBoardProjectSelectionStore()
        )
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuickCapture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let publisher = TodaySnapshotPublisher(
            session: harness.session,
            gate: gate,
            store: TodaySnapshotStore(rootDirectory: directory)
        )
        model = QuickCaptureModel(
            catalog: IntegrationCatalog(session: harness.session, gate: gate),
            capture: capture,
            commands: IntegrationCommands(
                session: harness.session,
                gate: gate,
                capture: capture,
                completion: TodayTaskCompletionService(session: harness.session, gate: gate, publisher: publisher)
            )
        )
        model.onCaptured = { [weak self] due in
            self?.captured.append(due)
        }
    }
}

@MainActor
private final class ReportCounter {
    var count = 0
}

@MainActor
private final class QuickCaptureProjectMemory: TaskCaptureProjectMemory {
    private var remembered: [WorkspaceScope: UUID] = [:]

    func lastProjectID(in scope: WorkspaceScope) -> UUID? {
        remembered[scope]
    }

    func remember(_ projectID: UUID, in scope: WorkspaceScope) {
        remembered[scope] = projectID
    }
}

/// Answers like a settled local profile without Apple session unless a test says otherwise.
@MainActor
private final class QuickCaptureGateSource: IntegrationGateSource {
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
