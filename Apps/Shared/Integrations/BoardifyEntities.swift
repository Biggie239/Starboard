import AppIntents
import BoardifyCore
import CoreSpotlight
import Foundation

/// A project as Siri and Shortcuts see it. The id carries its workspace (`<scope>:<UUID>`),
/// so a shortcut keeps to the profile it was made in.
struct ProjectEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Projekt")
    static let defaultQuery = ProjectEntityQuery()

    let id: String
    let title: String

    init(_ item: IntegrationProjectItem) {
        id = item.id.stringValue
        title = item.title
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", image: DisplayRepresentation.Image(systemName: "folder"))
    }
}

struct TaskEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Aufgabe")
    static let defaultQuery = TaskEntityQuery()

    let id: String
    let title: String
    let projectTitle: String
    let isCompleted: Bool

    init(_ item: IntegrationTaskItem) {
        id = item.id.stringValue
        title = item.title
        projectTitle = item.projectTitle
        isCompleted = item.isCompleted
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: isCompleted ? "Erledigt · \(projectTitle)" : "\(projectTitle)",
            image: DisplayRepresentation.Image(systemName: isCompleted ? "checkmark.circle" : "circle")
        )
    }
}

struct NoteEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Notiz")
    static let defaultQuery = NoteEntityQuery()

    let id: String
    let title: String
    let projectTitle: String
    let textStart: String

    init(_ item: IntegrationNoteItem) {
        id = item.id.stringValue
        title = item.title
        projectTitle = item.projectTitle
        textStart = item.textStart
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(projectTitle)",
            image: DisplayRepresentation.Image(systemName: "note.text")
        )
    }
}

// Spotlight finds projects, tasks (open and done) and notes by title; notes also by their
// text start. A hit opens through the entity's open action.
extension ProjectEntity: IndexedEntity {}

extension TaskEntity: IndexedEntity {}

extension NoteEntity: IndexedEntity {
    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.contentDescription = textStart
        return attributes
    }
}

struct ProjectEntityQuery: EntityStringQuery {
    @Dependency private var services: IntegrationServices

    func entities(for identifiers: [ProjectEntity.ID]) async throws -> [ProjectEntity] {
        try await services.projects(withIDs: identifiers)
    }

    func suggestedEntities() async throws -> [ProjectEntity] {
        try await services.suggestedProjects()
    }

    func entities(matching string: String) async throws -> [ProjectEntity] {
        try await services.projects(matching: string)
    }
}

struct TaskEntityQuery: EntityStringQuery {
    @Dependency private var services: IntegrationServices

    func entities(for identifiers: [TaskEntity.ID]) async throws -> [TaskEntity] {
        try await services.tasks(withIDs: identifiers)
    }

    /// Open tasks, the soonest due first.
    func suggestedEntities() async throws -> [TaskEntity] {
        try await services.suggestedTasks()
    }

    func entities(matching string: String) async throws -> [TaskEntity] {
        try await services.tasks(matching: string)
    }
}

struct NoteEntityQuery: EntityStringQuery {
    @Dependency private var services: IntegrationServices

    func entities(for identifiers: [NoteEntity.ID]) async throws -> [NoteEntity] {
        try await services.notes(withIDs: identifiers)
    }

    func suggestedEntities() async throws -> [NoteEntity] {
        try await services.suggestedNotes()
    }

    func entities(matching string: String) async throws -> [NoteEntity] {
        try await services.notes(matching: string)
    }
}

/// Raw values are stored in saved shortcuts; keep them.
enum TaskDueOption: String, AppEnum {
    case none
    case today
    case tomorrow

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Fälligkeit")
    static let caseDisplayRepresentations: [TaskDueOption: DisplayRepresentation] = [
        .none: "Ohne Fälligkeit",
        .today: "Heute",
        .tomorrow: "Morgen",
    ]

    var captureDue: TaskCaptureDue {
        switch self {
        case .none: .none
        case .today: .today
        case .tomorrow: .tomorrow
        }
    }
}

/// Raw values match `TaskPriority` and are stored in saved shortcuts; keep them.
enum TaskPriorityOption: String, AppEnum {
    case none
    case low
    case medium
    case high

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Priorität")
    static let caseDisplayRepresentations: [TaskPriorityOption: DisplayRepresentation] = [
        .none: "Keine",
        .low: "Niedrig",
        .medium: "Mittel",
        .high: "Hoch",
    ]

    var taskPriority: TaskPriority {
        switch self {
        case .none: .none
        case .low: .low
        case .medium: .medium
        case .high: .high
        }
    }
}
