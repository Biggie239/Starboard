import AppIntents
import BoardifyCore
import Foundation

// Intent type names, parameters and enum raw values are stored in saved shortcuts; keep them.

/// Adds a task by the capture rule; runs without opening Boardify.
struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Aufgabe hinzufügen"
    static var description: IntentDescription {
        IntentDescription("Legt eine Aufgabe im gewählten Projekt an, sonst im zuletzt benutzten, immer in der ersten offenen Spalte.")
    }
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Titel", requestValueDialog: "Wie heißt die Aufgabe?")
    var taskTitle: String

    @Parameter(title: "Projekt")
    var project: ProjectEntity?

    @Parameter(title: "Fällig", default: TaskDueOption.none)
    var due: TaskDueOption

    @Parameter(title: "Priorität", default: TaskPriorityOption.none)
    var priority: TaskPriorityOption

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$taskTitle) in \(\.$project) hinzufügen") {
            \.$due
            \.$priority
        }
    }

    @Dependency private var services: IntegrationServices

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = try await services.addTask(title: taskTitle, project: project, due: due, priority: priority)
        return .result(dialog: "„\(result.task.title)“ in „\(result.project.title)“ angelegt.")
    }
}

/// Completes a task; a task completed before stays as it is and counts as done.
struct CompleteTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Aufgabe erledigen"
    static var description: IntentDescription {
        IntentDescription("Markiert eine Aufgabe als erledigt.")
    }
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Aufgabe")
    var task: TaskEntity

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$task) erledigen")
    }

    @Dependency private var services: IntegrationServices

    func perform() async throws -> some IntentResult & ProvidesDialog {
        switch try await services.completeTask(task) {
        case .completed:
            return .result(dialog: "„\(task.title)“ erledigt")
        case .alreadyCompleted:
            return .result(dialog: "„\(task.title)“ war schon erledigt.")
        }
    }
}

struct OpenTaskIntent: OpenIntent {
    static let title: LocalizedStringResource = "Aufgabe öffnen"
    static var description: IntentDescription {
        IntentDescription("Öffnet die Aufgabe in Starboard.")
    }
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Aufgabe")
    var target: TaskEntity

    @Dependency private var services: IntegrationServices

    func perform() async throws -> some IntentResult {
        guard let id = ScopedEntityID(target.id) else { throw IntegrationIntentError.command(.notFound) }
        await services.open(.task(id))
        return .result()
    }
}

struct OpenProjectIntent: OpenIntent {
    static let title: LocalizedStringResource = "Projekt öffnen"
    static var description: IntentDescription {
        IntentDescription("Öffnet das Board des Projekts in Starboard.")
    }
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Projekt")
    var target: ProjectEntity

    @Dependency private var services: IntegrationServices

    func perform() async throws -> some IntentResult {
        guard let id = ScopedEntityID(target.id) else { throw IntegrationIntentError.command(.notFound) }
        await services.open(.project(id))
        return .result()
    }
}

struct OpenNoteIntent: OpenIntent {
    static let title: LocalizedStringResource = "Notiz öffnen"
    static var description: IntentDescription {
        IntentDescription("Öffnet die Notiz in Starboard.")
    }
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Notiz")
    var target: NoteEntity

    @Dependency private var services: IntegrationServices

    func perform() async throws -> some IntentResult {
        guard let id = ScopedEntityID(target.id) else { throw IntegrationIntentError.command(.notFound) }
        await services.open(.note(id))
        return .result()
    }
}

struct OpenTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Heute öffnen"
    static var description: IntentDescription {
        IntentDescription("Öffnet „Heute“ in Starboard.")
    }
    static var supportedModes: IntentModes { .foreground }

    @Dependency private var services: IntegrationServices

    func perform() async throws -> some IntentResult {
        await services.open(.today)
        return .result()
    }
}
