import Foundation
import Observation

/// The quick capture in the Mac menu bar: a title, the project (the last captured one unless
/// changed) and an optional due day. It adds by the capture rule, in the workspace the
/// integration gate allows, like Siri.
@MainActor
@Observable
public final class QuickCaptureModel {
    public enum Availability: Equatable, Sendable {
        case loading
        case ready
        /// The workspace has no project to capture into yet.
        case noProject
        /// The gate refused or the projects could not be read.
        case unavailable(IntegrationLookupError)
    }

    public enum Outcome: Equatable, Sendable {
        case added(task: String, project: String)
        case failed(IntegrationCommandError)
    }

    public var title = ""
    public var selectedProjectID: ScopedEntityID?
    public var due = TaskCaptureDue.none
    public private(set) var projects: [IntegrationProjectItem] = []
    public private(set) var availability = Availability.loading
    /// What the last capture did; cleared when the capture opens again.
    public private(set) var outcome: Outcome?
    public private(set) var isAdding = false

    /// Called after a task was added, with its due option.
    @ObservationIgnored public var onCaptured: (@MainActor (TaskCaptureDue) -> Void)?

    @ObservationIgnored private let catalog: IntegrationCatalog
    @ObservationIgnored private let capture: TaskCaptureService
    @ObservationIgnored private let commands: IntegrationCommands

    public init(catalog: IntegrationCatalog, capture: TaskCaptureService, commands: IntegrationCommands) {
        self.catalog = catalog
        self.capture = capture
        self.commands = commands
    }

    public var canAdd: Bool {
        availability == .ready
            && isAdding == false
            && selectedProjectID != nil
            && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    /// Call when the capture opens: reads the projects again and forgets the last confirmation.
    /// A title being typed and a project still there stay as they are.
    public func prepare() async {
        outcome = nil
        await loadProjects()
    }

    public func add() async {
        guard canAdd, let project = selectedProjectID else { return }
        isAdding = true
        defer { isAdding = false }
        // A new attempt always reports anew, even when it ends like the last one.
        outcome = nil
        let captureDue = due
        do throws(IntegrationCommandError) {
            let result = try await commands.addTask(
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                project: project,
                due: captureDue,
                priority: .none
            )
            outcome = .added(task: result.task.title, project: result.project.title)
            title = ""
            due = .none
            onCaptured?(captureDue)
        } catch {
            outcome = .failed(error)
            if error == .notFound {
                // The project went away meanwhile; offer the ones that are left.
                await loadProjects()
            }
        }
    }

    private func loadProjects() async {
        do throws(IntegrationLookupError) {
            let listed = try await catalog.projects()
            projects = listed
            guard listed.isEmpty == false else {
                selectedProjectID = nil
                availability = .noProject
                return
            }
            if selectedProjectID.map({ selected in listed.contains { $0.id == selected } }) != true {
                selectedProjectID = defaultProjectID(in: listed)
            }
            availability = .ready
        } catch {
            projects = []
            selectedProjectID = nil
            availability = .unavailable(error)
        }
    }

    /// The project the capture rule picks without a choice: the last captured one, the one open
    /// in the window, otherwise the first. If that cannot be read, the first is offered.
    private func defaultProjectID(in listed: [IntegrationProjectItem]) -> ScopedEntityID? {
        let preferred = try? capture.defaultProject()?.id
        return listed.first { $0.id.id == preferred }?.id ?? listed.first?.id
    }
}
