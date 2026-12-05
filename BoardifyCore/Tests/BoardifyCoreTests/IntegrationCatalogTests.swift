import Foundation
import Testing
@testable import BoardifyCore

@MainActor
struct IntegrationCatalogTests {
    @Test("the workspace hands out all tasks and notes of its active projects")
    func repositoryListsTasksAndNotes() throws {
        let fixture = try CatalogFixture()
        let project = try fixture.harness.createProject(title: "Kunden")
        let open = try fixture.addTask("Angebot", in: project)
        let done = try fixture.addTask("Rechnung", in: project)
        _ = try fixture.harness.board.completeTask(id: done.id)
        let note = try fixture.harness.board.createNote(projectID: project.project.id, title: "Protokoll", markdown: "Text")

        #expect(Set(try fixture.harness.board.fetchAllTasks().map(\.id)) == [open.id, done.id])
        #expect(try fixture.harness.board.fetchAllNotes().map(\.id) == [note.id])
    }

    @Test("lookups by id return items of the active workspace only, in one pass")
    func lookupsKeepToTheActiveWorkspace() async throws {
        let fixture = try CatalogFixture()
        let project = try fixture.harness.createProject(title: "Kunden")
        let task = try fixture.addTask("Angebot", in: project)
        let scope = try #require(fixture.harness.session.activeScope)
        let foreign = WorkspaceScope(kind: .cloud, workspaceID: UUID())

        let tasks = try await fixture.catalog.tasks(withIDs: [
            ScopedEntityID(scope: scope, id: task.id).stringValue,
            ScopedEntityID(scope: foreign, id: task.id).stringValue,
            "kein-gültiger-schlüssel",
        ])
        let projects = try await fixture.catalog.projects(withIDs: [ScopedEntityID(scope: foreign, id: project.project.id).stringValue])

        #expect(tasks.map(\.id) == [ScopedEntityID(scope: scope, id: task.id)])
        #expect(tasks.first?.projectTitle == "Kunden")
        #expect(projects.isEmpty)
    }

    @Test("suggested tasks list open ones by due date and leave out completed ones")
    func suggestedTasksAreOpenAndSorted() async throws {
        let fixture = try CatalogFixture()
        let project = try fixture.harness.createProject(title: "Kunden")
        let later = try fixture.addTask("Später", in: project, dueInDays: 3)
        let soon = try fixture.addTask("Bald", in: project, dueInDays: 1)
        let undated = try fixture.addTask("Irgendwann", in: project)
        let done = try fixture.addTask("Erledigt", in: project, dueInDays: 0)
        _ = try fixture.harness.board.completeTask(id: done.id)

        let suggested = try await fixture.catalog.suggestedTasks()

        #expect(suggested.map(\.id.id) == [soon.id, later.id, undated.id])
    }

    @Test("text search finds titles regardless of case and accents")
    func searchIgnoresCaseAndAccents() async throws {
        let fixture = try CatalogFixture()
        let project = try fixture.harness.createProject(title: "Büro")
        _ = try fixture.addTask("Steuererklärung abgeben", in: project)
        _ = try fixture.addTask("Einkauf", in: project)
        _ = try fixture.harness.createProject(title: "Garten")

        #expect(try await fixture.catalog.tasks(matching: "STEUERERKLARUNG").map(\.title) == ["Steuererklärung abgeben"])
        #expect(try await fixture.catalog.projects(matching: "buro").map(\.title) == ["Büro"])
    }

    @Test("suggestions stop at the limit")
    func suggestionsAreLimited() async throws {
        let fixture = try CatalogFixture()
        for index in 0...IntegrationCatalog.suggestionLimit {
            _ = try fixture.harness.createProject(title: "Projekt \(index)")
        }

        #expect(try await fixture.catalog.suggestedProjects().count == IntegrationCatalog.suggestionLimit)
    }

    @Test("notes carry their project and are found by title")
    func notesCarryTheirProject() async throws {
        let fixture = try CatalogFixture()
        let project = try fixture.harness.createProject(title: "Kunden")
        let note = try fixture.harness.board.createNote(projectID: project.project.id, title: "Kickoff", markdown: "")
        let scope = try #require(fixture.harness.session.activeScope)

        let found = try await fixture.catalog.notes(matching: "kick")

        #expect(found.map(\.id) == [ScopedEntityID(scope: scope, id: note.id)])
        #expect(found.first?.projectTitle == "Kunden")
    }

    @Test("a refused gate is reported instead of listing the local workspace")
    func refusedGateIsReported() async throws {
        let fixture = try CatalogFixture()
        _ = try fixture.harness.createProject(title: "Lokal")
        fixture.gateSource.hasStoredAppleSession = true
        fixture.gateSource.identityState = .appleNeedsICloud

        await #expect(throws: IntegrationLookupError.refused(.iCloudMissing)) {
            try await fixture.catalog.suggestedProjects()
        }
    }
}

@MainActor
struct IntegrationCommandsTests {
    @Test("adding a task goes to the chosen project of the active workspace")
    func addTaskUsesChosenProject() async throws {
        let fixture = try CatalogFixture()
        _ = try fixture.harness.createProject(title: "Andere")
        let chosen = try fixture.harness.createProject(title: "Kunden")
        let scope = try #require(fixture.harness.session.activeScope)

        let result = try await fixture.commands.addTask(
            title: "Angebot senden",
            project: ScopedEntityID(scope: scope, id: chosen.project.id),
            due: .tomorrow,
            priority: .high
        )

        #expect(result.project.id == chosen.project.id)
        #expect(result.task.priority == .high)
        #expect(result.task.dueAt != nil)
    }

    @Test("a project of the other workspace is not found instead of written into this one")
    func addTaskRefusesForeignProject() async throws {
        let fixture = try CatalogFixture()
        let project = try fixture.harness.createProject(title: "Kunden")
        let foreign = ScopedEntityID(scope: WorkspaceScope(kind: .cloud, workspaceID: UUID()), id: project.project.id)

        await #expect(throws: IntegrationCommandError.notFound) {
            try await fixture.commands.addTask(title: "Aufgabe", project: foreign, due: .none, priority: .none)
        }
        #expect(try fixture.harness.board.fetchAllTasks().isEmpty)
    }

    @Test("adding without projects, with an empty title or while read-only reports why")
    func addTaskReportsFailures() async throws {
        let fixture = try CatalogFixture()

        await #expect(throws: IntegrationCommandError.noProject) {
            try await fixture.commands.addTask(title: "Aufgabe", project: nil, due: .none, priority: .none)
        }
        _ = try fixture.harness.createProject(title: "Kunden")
        await #expect(throws: IntegrationCommandError.emptyTitle) {
            try await fixture.commands.addTask(title: "   ", project: nil, due: .none, priority: .none)
        }
        fixture.harness.session.boardMutationAvailability.current = .readOnly
        await #expect(throws: IntegrationCommandError.notWritable) {
            try await fixture.commands.addTask(title: "Aufgabe", project: nil, due: .none, priority: .none)
        }
        fixture.harness.session.boardMutationAvailability.current = .writable
        #expect(fixture.harness.session.beginBackup())
        await #expect(throws: IntegrationCommandError.notWritable) {
            try await fixture.commands.addTask(title: "Aufgabe", project: nil, due: .none, priority: .none)
        }
    }

    @Test("adding while the gate refuses writes nothing")
    func addTaskWaitsForTheGate() async throws {
        let fixture = try CatalogFixture()
        _ = try fixture.harness.createProject(title: "Lokal")
        fixture.gateSource.hasStoredAppleSession = true
        fixture.gateSource.identityState = .temporarilyUnavailable

        await #expect(throws: IntegrationCommandError.refused(.iCloudUnavailable)) {
            try await fixture.commands.addTask(title: "Aufgabe", project: nil, due: .none, priority: .none)
        }
        #expect(try fixture.harness.board.fetchAllTasks().isEmpty)
    }

    @Test("completing reports done, already done and not found")
    func completeTaskReportsOutcomes() async throws {
        let fixture = try CatalogFixture()
        let project = try fixture.harness.createProject(title: "Kunden")
        let task = try fixture.addTask("Angebot", in: project)
        let scope = try #require(fixture.harness.session.activeScope)
        let id = ScopedEntityID(scope: scope, id: task.id)

        #expect(try await fixture.commands.completeTask(id) == .completed)
        #expect(try await fixture.commands.completeTask(id) == .alreadyCompleted)
        await #expect(throws: IntegrationCommandError.notFound) {
            try await fixture.commands.completeTask(ScopedEntityID(scope: scope, id: UUID()))
        }
        await #expect(throws: IntegrationCommandError.notFound) {
            try await fixture.commands.completeTask(
                ScopedEntityID(scope: WorkspaceScope(kind: .cloud, workspaceID: UUID()), id: task.id)
            )
        }
    }
}

struct IntegrationTargetTests {
    @Test("targets lead to their item only in the workspace they came from")
    func targetsKeepToTheirWorkspace() {
        let scope = WorkspaceScope(kind: .local, workspaceID: UUID())
        let other = WorkspaceScope(kind: .cloud, workspaceID: UUID())
        let id = UUID()

        #expect(IntegrationTarget.project(ScopedEntityID(scope: scope, id: id)).destination(in: scope) == .project(id))
        #expect(IntegrationTarget.note(ScopedEntityID(scope: scope, id: id)).destination(in: scope) == .note(id))
        #expect(IntegrationTarget.task(ScopedEntityID(scope: scope, id: id)).destination(in: other) == .today)
        #expect(IntegrationTarget.today.destination(in: nil) == .today)
        #expect(BoardifyLink.task(id: id, scope: scope).target == .task(ScopedEntityID(scope: scope, id: id)))
    }
}

@MainActor
private struct CatalogFixture {
    let harness: BoardSessionTestHarness
    let gateSource: CatalogGateSource
    let catalog: IntegrationCatalog
    let commands: IntegrationCommands

    init() throws {
        harness = try BoardSessionTestHarness()
        gateSource = CatalogGateSource(session: harness.session)
        let gate = IntegrationWorkspaceGate(source: gateSource, timeout: .zero)
        catalog = IntegrationCatalog(session: harness.session, gate: gate)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("IntegrationCommands-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let publisher = TodaySnapshotPublisher(
            session: harness.session,
            gate: gate,
            store: TodaySnapshotStore(rootDirectory: directory)
        )
        commands = IntegrationCommands(
            session: harness.session,
            gate: gate,
            capture: TaskCaptureService(
                session: harness.session,
                projectMemory: CatalogProjectMemory(),
                windowSelection: MemoryBoardProjectSelectionStore()
            ),
            completion: TodayTaskCompletionService(session: harness.session, gate: gate, publisher: publisher)
        )
    }

    func addTask(_ title: String, in project: BoardGraphValue, dueInDays: Int? = nil) throws -> WorkspaceTaskValue {
        let column = try #require(project.columns.first { $0.role != .completion })
        return try harness.board.createTask(
            projectID: project.project.id,
            columnID: column.id,
            title: title,
            details: nil,
            priority: .none,
            dueOn: dueInDays.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: .now) }
        )
    }
}

@MainActor
private final class CatalogProjectMemory: TaskCaptureProjectMemory {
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
private final class CatalogGateSource: IntegrationGateSource {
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
