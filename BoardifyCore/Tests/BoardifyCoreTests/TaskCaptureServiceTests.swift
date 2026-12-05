import Foundation
import Testing
@testable import BoardifyCore

@MainActor
struct TaskCaptureServiceTests {
    @Test("a chosen project gets the task in its first open column")
    func chosenProjectGetsTaskInFirstOpenColumn() throws {
        let fixture = try CaptureFixture()
        _ = try fixture.harness.createProject(title: "Andere")
        let chosen = try fixture.harness.createProject(title: "Gewählt")

        let result = try fixture.service.capture(title: "Angebot schreiben", projectID: chosen.project.id, due: .none)

        #expect(result.project.id == chosen.project.id)
        #expect(result.task.title == "Angebot schreiben")
        #expect(result.task.columnID == chosen.columns.first?.id)
        #expect(result.task.dueAt == nil)
    }

    @Test("the first column without the done role is used even when the done column comes first")
    func doneColumnIsSkipped() throws {
        let fixture = try CaptureFixture()
        let project = try fixture.harness.createProject(title: "Projekt")
        let done = try #require(project.columns.first { $0.role == .completion })
        let firstOpen = try #require(project.columns.first { $0.role != .completion })
        _ = try fixture.harness.board.moveColumn(id: done.id, beforeColumnID: firstOpen.id)

        let result = try fixture.service.capture(title: "Aufgabe", projectID: project.project.id, due: .none)

        #expect(result.task.columnID == firstOpen.id)
        #expect(result.task.completedAt == nil)
    }

    @Test("without a choice the project of the last capture in this workspace is used")
    func lastCaptureProjectIsReused() throws {
        let fixture = try CaptureFixture()
        _ = try fixture.harness.createProject(title: "Erstes")
        let last = try fixture.harness.createProject(title: "Zuletzt")
        _ = try fixture.service.capture(title: "Eins", projectID: last.project.id, due: .none)

        let result = try fixture.service.capture(title: "Zwei", projectID: nil, due: .none)

        #expect(result.project.id == last.project.id)
        #expect(try fixture.service.defaultProject()?.id == last.project.id)
    }

    @Test("a remembered project that is gone falls back to the project chosen in the main window")
    func goneRememberedProjectFallsBackToWindowChoice() throws {
        let fixture = try CaptureFixture()
        let gone = try fixture.harness.createProject(title: "Weg")
        let windowChoice = try fixture.harness.createProject(title: "Im Fenster")
        _ = try fixture.service.capture(title: "Eins", projectID: gone.project.id, due: .none)
        try fixture.harness.board.deleteProject(id: gone.project.id)
        fixture.windowSelection.save(windowChoice.project.id, kind: .local)

        let result = try fixture.service.capture(title: "Zwei", projectID: nil, due: .none)

        #expect(result.project.id == windowChoice.project.id)
    }

    @Test("without memory or window choice the first project is used")
    func firstProjectIsTheLastResort() throws {
        let fixture = try CaptureFixture()
        let first = try fixture.harness.createProject(title: "Erstes")
        _ = try fixture.harness.createProject(title: "Zweites")

        let result = try fixture.service.capture(title: "Aufgabe", projectID: nil, due: .none)

        #expect(result.project.id == first.project.id)
    }

    @Test("without any project the capture asks for one")
    func noProjectIsRefused() throws {
        let fixture = try CaptureFixture()

        #expect(throws: TaskCaptureError.noProject) {
            _ = try fixture.service.capture(title: "Aufgabe", projectID: nil, due: .none)
        }
        #expect(try fixture.service.defaultProject() == nil)
    }

    @Test("a chosen project that is gone is refused, not replaced by another one")
    func goneChosenProjectIsRefused() throws {
        let fixture = try CaptureFixture()
        _ = try fixture.harness.createProject(title: "Bleibt")
        let gone = try fixture.harness.createProject(title: "Weg")
        try fixture.harness.board.deleteProject(id: gone.project.id)

        #expect(throws: TaskCaptureError.projectNotFound(gone.project.id)) {
            _ = try fixture.service.capture(title: "Aufgabe", projectID: gone.project.id, due: .none)
        }
    }

    @Test("a project with only a done column is refused")
    func projectWithoutOpenColumnIsRefused() throws {
        let fixture = try CaptureFixture()
        let project = try fixture.harness.createProject(title: "Nur Erledigt")
        let done = try #require(project.columns.first { $0.role == .completion })
        for column in project.columns where column.role != .completion {
            try fixture.harness.board.deleteColumn(id: column.id, reassignTasksTo: done.id)
        }

        #expect(throws: TaskCaptureError.noOpenColumn(projectID: project.project.id)) {
            _ = try fixture.service.capture(title: "Aufgabe", projectID: project.project.id, due: .none)
        }
    }

    @Test("today and tomorrow set the due day", arguments: [(TaskCaptureDue.today, 0), (.tomorrow, 1)])
    func dueChoiceSetsDueDay(due: TaskCaptureDue, dayOffset: Int) throws {
        let fixture = try CaptureFixture()
        let project = try fixture.harness.createProject(title: "Projekt")

        let result = try fixture.service.capture(title: "Aufgabe", projectID: project.project.id, due: due)

        let calendar = Calendar.current
        let expectedDay = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: fixture.now))
        #expect(result.task.dueAt == expectedDay)
    }

    @Test("a capture is reported as a change by an integration")
    func captureIsAnIntegrationChange() throws {
        let fixture = try CaptureFixture()
        let project = try fixture.harness.createProject(title: "Projekt")

        _ = try fixture.service.capture(title: "Aufgabe", projectID: project.project.id, due: .none)

        #expect(fixture.harness.session.changeFeed.lastEvent?.source == .integration)
    }

    @Test("a read-only workspace refuses the capture and remembers nothing")
    func readOnlyWorkspaceRefusesCapture() throws {
        let fixture = try CaptureFixture()
        let project = try fixture.harness.createProject(title: "Projekt")
        fixture.harness.session.boardMutationAvailability.current = .readOnly

        #expect(throws: BoardRepositoryError.readOnlySession) {
            _ = try fixture.service.capture(title: "Aufgabe", projectID: project.project.id, due: .none)
        }
        #expect(fixture.memory.remembered.isEmpty)
    }
}

@MainActor
private struct CaptureFixture {
    let harness: BoardSessionTestHarness
    let memory = CaptureMemoryDouble()
    let windowSelection = MemoryBoardProjectSelectionStore()
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    let service: TaskCaptureService

    init() throws {
        harness = try BoardSessionTestHarness()
        let now = now
        service = TaskCaptureService(
            session: harness.session,
            projectMemory: memory,
            windowSelection: windowSelection,
            now: { now }
        )
    }
}

@MainActor
private final class CaptureMemoryDouble: TaskCaptureProjectMemory {
    var remembered: [WorkspaceScope: UUID] = [:]

    func lastProjectID(in scope: WorkspaceScope) -> UUID? {
        remembered[scope]
    }

    func remember(_ projectID: UUID, in scope: WorkspaceScope) {
        remembered[scope] = projectID
    }
}

@MainActor
struct UserDefaultsTaskCaptureProjectMemoryTests {
    @Test("the device memory keeps one project per workspace")
    func memoryKeepsOneProjectPerWorkspace() throws {
        let suiteName = "BoardifyCaptureMemory-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let memory = UserDefaultsTaskCaptureProjectMemory(defaults: defaults)
        let local = WorkspaceScope(kind: .local, workspaceID: UUID())
        let apple = WorkspaceScope(kind: .cloud, workspaceID: UUID())
        let localProject = UUID()
        let appleProject = UUID()

        memory.remember(localProject, in: local)
        memory.remember(appleProject, in: apple)

        #expect(memory.lastProjectID(in: local) == localProject)
        #expect(memory.lastProjectID(in: apple) == appleProject)
        #expect(UserDefaultsTaskCaptureProjectMemory(defaults: defaults).lastProjectID(in: local) == localProject)
    }
}
