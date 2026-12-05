import Foundation
import SwiftData

public enum ProjectTaskRepositoryError: Error, Equatable, Sendable {
    case invalidProjectTitle
    case invalidTaskTitle(taskID: UUID)
    case nonFiniteProjectSortOrder
    case nonFiniteTaskSortOrder(taskID: UUID)
    case invalidProjectTimestamps
    case invalidTaskTimestamps(taskID: UUID)
    case taskProjectMismatch(taskID: UUID)
    case duplicateTaskID(UUID)
    case existingProjectID(UUID)
    case existingTaskID(UUID)
}

public struct ProjectValue: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let details: String?
    public let sortOrder: Double
    public let isArchived: Bool
    public let createdAt: Date
    public let modifiedAt: Date

    public init(id: UUID, title: String, details: String?, sortOrder: Double, isArchived: Bool, createdAt: Date, modifiedAt: Date) {
        self.id = id
        self.title = title
        self.details = details
        self.sortOrder = sortOrder
        self.isArchived = isArchived
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

public struct BoardTaskValue: Equatable, Sendable {
    public let id: UUID
    public let projectID: UUID
    public let title: String
    public let details: String?
    public let priority: TaskPriority
    public let dueAt: Date?
    public let completedAt: Date?
    public let sortOrder: Double
    public let createdAt: Date
    public let modifiedAt: Date

    public init(id: UUID, projectID: UUID, title: String, details: String?, priority: TaskPriority, dueAt: Date?, completedAt: Date?, sortOrder: Double, createdAt: Date, modifiedAt: Date) {
        self.id = id
        self.projectID = projectID
        self.title = title
        self.details = details
        self.priority = priority
        self.dueAt = dueAt
        self.completedAt = completedAt
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

public struct ProjectTaskGraphValue: Equatable, Sendable {
    public let project: ProjectValue
    public let tasks: [BoardTaskValue]

    public init(project: ProjectValue, tasks: [BoardTaskValue]) {
        self.project = project
        self.tasks = tasks
    }
}

@MainActor
public final class ProjectTaskRepository {
    private let container: ModelContainer
    private let contextSaver: (ModelContext) throws -> Void

    init(container: ModelContainer) {
        self.container = container
        self.contextSaver = { try $0.save() }
    }

    init(container: ModelContainer, contextSaver: @escaping (ModelContext) throws -> Void) {
        self.container = container
        self.contextSaver = contextSaver
    }

    public func fetchGraph(projectID: UUID) throws -> ProjectTaskGraphValue? {
        let context = ModelContext(container)
        guard let project = try fetchProject(id: projectID, in: context) else {
            return nil
        }
        let tasks = (project.tasks ?? [])
            .sorted { lhs, rhs in
                lhs.sortOrder == rhs.sortOrder
                    ? lhs.id.uuidString < rhs.id.uuidString
                    : lhs.sortOrder < rhs.sortOrder
            }
            .map { BoardTaskValue($0, projectID: projectID) }
        return ProjectTaskGraphValue(project: ProjectValue(project), tasks: tasks)
    }

    func insert(_ graph: ProjectTaskGraphValue) throws {
        let context = ModelContext(container)
        try validate(graph, in: context)
        let project = Project(
            id: graph.project.id,
            title: graph.project.title,
            details: graph.project.details,
            sortOrder: graph.project.sortOrder,
            isArchived: graph.project.isArchived,
            createdAt: graph.project.createdAt,
            modifiedAt: graph.project.modifiedAt
        )
        context.insert(project)
        for taskValue in graph.tasks {
            context.insert(BoardTask(
                id: taskValue.id,
                title: taskValue.title,
                details: taskValue.details,
                priority: taskValue.priority,
                dueAt: taskValue.dueAt,
                completedAt: taskValue.completedAt,
                sortOrder: taskValue.sortOrder,
                project: project,
                createdAt: taskValue.createdAt,
                modifiedAt: taskValue.modifiedAt
            ))
        }
        do {
            try contextSaver(context)
        } catch {
            context.rollback()
            throw error
        }
    }

    private func validate(_ graph: ProjectTaskGraphValue, in context: ModelContext) throws {
        guard containsVisibleContent(graph.project.title) else {
            throw ProjectTaskRepositoryError.invalidProjectTitle
        }
        guard graph.project.sortOrder.isFinite else {
            throw ProjectTaskRepositoryError.nonFiniteProjectSortOrder
        }
        guard timestampsAreValid(createdAt: graph.project.createdAt, modifiedAt: graph.project.modifiedAt) else {
            throw ProjectTaskRepositoryError.invalidProjectTimestamps
        }

        var seenTaskIDs = Set<UUID>()
        for task in graph.tasks {
            guard containsVisibleContent(task.title) else {
                throw ProjectTaskRepositoryError.invalidTaskTitle(taskID: task.id)
            }
            guard task.sortOrder.isFinite else {
                throw ProjectTaskRepositoryError.nonFiniteTaskSortOrder(taskID: task.id)
            }
            guard timestampsAreValid(createdAt: task.createdAt, modifiedAt: task.modifiedAt) else {
                throw ProjectTaskRepositoryError.invalidTaskTimestamps(taskID: task.id)
            }
            guard task.projectID == graph.project.id else {
                throw ProjectTaskRepositoryError.taskProjectMismatch(taskID: task.id)
            }
            guard seenTaskIDs.insert(task.id).inserted else {
                throw ProjectTaskRepositoryError.duplicateTaskID(task.id)
            }
        }

        guard try fetchProject(id: graph.project.id, in: context) == nil else {
            throw ProjectTaskRepositoryError.existingProjectID(graph.project.id)
        }
        for taskID in graph.tasks.map(\.id).sorted(by: { $0.uuidString < $1.uuidString }) {
            if try taskExists(id: taskID, in: context) {
                throw ProjectTaskRepositoryError.existingTaskID(taskID)
            }
        }
    }

    private func fetchProject(id: UUID, in context: ModelContext) throws -> Project? {
        var descriptor = FetchDescriptor<Project>(predicate: #Predicate { project in
            project.id == id
        })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func taskExists(id: UUID, in context: ModelContext) throws -> Bool {
        var descriptor = FetchDescriptor<BoardTask>(predicate: #Predicate { task in
            task.id == id
        })
        descriptor.fetchLimit = 1
        return try context.fetchCount(descriptor) > 0
    }

    private func timestampsAreValid(createdAt: Date, modifiedAt: Date) -> Bool {
        let createdInterval = createdAt.timeIntervalSinceReferenceDate
        let modifiedInterval = modifiedAt.timeIntervalSinceReferenceDate
        return createdInterval.isFinite && modifiedInterval.isFinite && modifiedAt >= createdAt
    }

    private func containsVisibleContent(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !CharacterSet.controlCharacters.contains(scalar)
                && !scalar.properties.isDefaultIgnorableCodePoint
        }
    }
}

public enum LocalProfileUpdateError: Error, Equatable, Sendable {
    case profileMissing
    case multipleProfiles(count: Int)
    case emptyDisplayName
}

@MainActor
public final class WorkspaceRepositories {
    public let projectTasks: ProjectTaskRepository
    public let snapshots: WorkspaceSnapshotRepository
    public let snapshotWriter: WorkspaceSnapshotWriter
    public let board: BoardRepository
    let container: ModelContainer

    init(
        container: ModelContainer,
        availability: any BoardMutationAvailabilityProviding = AlwaysWritableBoardMutationAvailability(),
        changeObserver: (@MainActor () -> Void)? = nil
    ) {
        self.container = container
        projectTasks = ProjectTaskRepository(container: container)
        snapshots = WorkspaceSnapshotRepository(container: container)
        snapshotWriter = WorkspaceSnapshotWriter(container: container)
        board = BoardRepository(container: container, availability: availability, changeObserver: changeObserver)
    }

    public func loadActiveLocalProfile() throws -> ActiveWorkspaceProfile {
        let context = ModelContext(container)
        let profile = try fetchSoleLocalProfile(in: context)
        return projectActiveLocalProfile(from: profile)
    }

    /// Updates the active local profile's custom display name and image.
    ///
    /// - Parameter imageData: Raw image bytes to process and store, or `nil` to clear the image.
    public func updateActiveLocalProfile(
        displayName: String,
        imageData: Data?
    ) throws -> ActiveWorkspaceProfile {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            throw LocalProfileUpdateError.emptyDisplayName
        }

        let preparedImage: Data?
        if let imageData {
            preparedImage = try ProfileImageProcessor.preparedProfileImageData(from: imageData)
        } else {
            preparedImage = nil
        }

        let context = ModelContext(container)
        let profile = try fetchSoleLocalProfileForUpdate(in: context)
        profile.displayName = trimmed
        profile.usesSystemDefaultDisplayName = false
        profile.imageData = preparedImage
        profile.modifiedAt = .now
        try context.save()
        return projectActiveLocalProfile(from: profile)
    }

    /// Updates only the local profile image while keeping the typed system-default display name.
    ///
    /// - Parameter imageData: Raw image bytes to process and store, or `nil` to clear the image.
    public func updateActiveLocalProfileImageKeepingSystemDefaultDisplayName(
        imageData: Data?
    ) throws -> ActiveWorkspaceProfile {
        let preparedImage: Data?
        if let imageData {
            preparedImage = try ProfileImageProcessor.preparedProfileImageData(from: imageData)
        } else {
            preparedImage = nil
        }

        let context = ModelContext(container)
        let profile = try fetchSoleLocalProfileForUpdate(in: context)
        let isSystemDefault =
            profile.usesSystemDefaultDisplayName == true
            || LocalProfileDisplayNameCompatibility.shouldAdoptAsSystemDefault(profile)
        guard isSystemDefault else {
            throw LocalProfileUpdateError.emptyDisplayName
        }
        profile.displayName = ""
        profile.usesSystemDefaultDisplayName = true
        profile.imageData = preparedImage
        profile.modifiedAt = .now
        try context.save()
        return projectActiveLocalProfile(from: profile)
    }

    /// Restores the typed system-default display name while keeping any existing image.
    public func resetActiveLocalProfileDisplayNameToSystemDefault() throws -> ActiveWorkspaceProfile {
        let context = ModelContext(container)
        let profile = try fetchSoleLocalProfileForUpdate(in: context)
        profile.displayName = ""
        profile.usesSystemDefaultDisplayName = true
        profile.modifiedAt = .now
        try context.save()
        return projectActiveLocalProfile(from: profile)
    }

    private func fetchSoleLocalProfile(in context: ModelContext) throws -> Profile {
        let profiles = try context.fetch(FetchDescriptor<Profile>())
        switch profiles.count {
        case 0:
            throw ActiveWorkspaceProfileError.profileMissing
        case 1:
            return profiles[0]
        default:
            throw ActiveWorkspaceProfileError.multipleProfiles(count: profiles.count)
        }
    }

    private func fetchSoleLocalProfileForUpdate(in context: ModelContext) throws -> Profile {
        let profiles = try context.fetch(FetchDescriptor<Profile>())
        switch profiles.count {
        case 0:
            throw LocalProfileUpdateError.profileMissing
        case 1:
            return profiles[0]
        default:
            throw LocalProfileUpdateError.multipleProfiles(count: profiles.count)
        }
    }

    private func projectActiveLocalProfile(from profile: Profile) -> ActiveWorkspaceProfile {
        let name: ActiveWorkspaceProfileDisplayName
        if profile.usesSystemDefaultDisplayName == true
            || LocalProfileDisplayNameCompatibility.shouldAdoptAsSystemDefault(profile)
        {
            name = .systemDefaultLocal
        } else {
            name = .custom(profile.displayName)
        }
        return ActiveWorkspaceProfile(
            kind: .local,
            id: profile.id,
            name: name,
            imageData: profile.imageData
        )
    }
}

private extension BoardTaskValue {
    init(_ task: BoardTask, projectID: UUID) {
        self.init(id: task.id, projectID: projectID, title: task.title, details: task.details, priority: task.priority, dueAt: task.dueAt, completedAt: task.completedAt, sortOrder: task.sortOrder, createdAt: task.createdAt, modifiedAt: task.modifiedAt)
    }
}
