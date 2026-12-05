import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct ProjectTaskRepositoryTests {
    @Test("a graph round-trips through the repository with stable IDs and relationships")
    @MainActor
    func graphRoundTrip() throws {
        let container = try makeRepositoryContainer()
        let repository = ProjectTaskRepository(container: container)
        let project = ProjectValue(
            id: UUID(),
            title: "Boardify",
            details: "M2",
            sortOrder: 1,
            isArchived: false,
            createdAt: Date(timeIntervalSince1970: 100),
            modifiedAt: Date(timeIntervalSince1970: 200)
        )
        let firstTask = BoardTaskValue(
            id: UUID(),
            projectID: project.id,
            title: "Repository bauen",
            details: nil,
            priority: .high,
            dueAt: nil,
            completedAt: nil,
            sortOrder: 2,
            createdAt: Date(timeIntervalSince1970: 100),
            modifiedAt: Date(timeIntervalSince1970: 200)
        )
        let secondTask = BoardTaskValue(
            id: UUID(),
            projectID: project.id,
            title: "Tests schreiben",
            details: "Zuerst rot",
            priority: .medium,
            dueAt: Date(timeIntervalSince1970: 500),
            completedAt: nil,
            sortOrder: 1,
            createdAt: Date(timeIntervalSince1970: 100),
            modifiedAt: Date(timeIntervalSince1970: 200)
        )
        let graph = ProjectTaskGraphValue(project: project, tasks: [firstTask, secondTask])

        try repository.insert(graph)

        let optionalGraph = try repository.fetchGraph(projectID: project.id)
        let fetchedGraph = try #require(optionalGraph)
        #expect(fetchedGraph == ProjectTaskGraphValue(
            project: project,
            tasks: [secondTask, firstTask]
        ))
        let storedTasks = try container.mainContext.fetch(FetchDescriptor<BoardTask>())
        #expect(storedTasks.count == 2)
        #expect(storedTasks.allSatisfy { $0.project?.id == project.id })
    }

    @Test("invalid input graphs are rejected before any mutation")
    @MainActor
    func invalidGraphsAreRejectedBeforeMutation() throws {
        let emptyProjectTitle = makeGraph(projectTitle: "   ")
        let invisibleProjectTitle = makeGraph(projectTitle: "\u{2060}")
        let emptyTaskTitle = makeGraph(taskTitle: "\n\t ")
        let invisibleTaskTitle = makeGraph(taskTitle: "\u{2060}")
        let invalidProjectSortOrder = makeGraph(projectSortOrder: .infinity)
        let invalidTaskSortOrder = makeGraph(taskSortOrder: .nan)
        let nonFiniteProjectDate = makeGraph(projectCreatedAt: Date(timeIntervalSince1970: .infinity))
        let nonFiniteTaskDate = makeGraph(taskCreatedAt: Date(timeIntervalSince1970: .nan))
        let reversedProjectDates = makeGraph(projectModifiedAt: Date(timeIntervalSince1970: 99))
        let reversedTaskDates = makeGraph(taskModifiedAt: Date(timeIntervalSince1970: 99))
        let mismatchedProject = makeGraph(taskProjectID: UUID())
        let duplicateTask = makeGraph(duplicateTaskID: true)
        let cases: [(ProjectTaskGraphValue, ProjectTaskRepositoryError)] = [
            (emptyProjectTitle, .invalidProjectTitle),
            (invisibleProjectTitle, .invalidProjectTitle),
            (emptyTaskTitle, .invalidTaskTitle(taskID: emptyTaskTitle.tasks[0].id)),
            (invisibleTaskTitle, .invalidTaskTitle(taskID: invisibleTaskTitle.tasks[0].id)),
            (invalidProjectSortOrder, .nonFiniteProjectSortOrder),
            (invalidTaskSortOrder, .nonFiniteTaskSortOrder(taskID: invalidTaskSortOrder.tasks[0].id)),
            (nonFiniteProjectDate, .invalidProjectTimestamps),
            (nonFiniteTaskDate, .invalidTaskTimestamps(taskID: nonFiniteTaskDate.tasks[0].id)),
            (reversedProjectDates, .invalidProjectTimestamps),
            (reversedTaskDates, .invalidTaskTimestamps(taskID: reversedTaskDates.tasks[0].id)),
            (mismatchedProject, .taskProjectMismatch(taskID: mismatchedProject.tasks[0].id)),
            (duplicateTask, .duplicateTaskID(duplicateTask.tasks[0].id)),
        ]

        for (graph, expectedError) in cases {
            let container = try makeRepositoryContainer()
            var saveCount = 0
            let repository = ProjectTaskRepository(container: container) { context in
                saveCount += 1
                try context.save()
            }

            #expect(throws: expectedError) {
                try repository.insert(graph)
            }
            #expect(saveCount == 0)
            #expect(try container.mainContext.fetch(FetchDescriptor<Project>()).isEmpty)
            #expect(try container.mainContext.fetch(FetchDescriptor<BoardTask>()).isEmpty)
        }
    }

    @Test("tasks with equal sort order use their stable IDs as a deterministic tie-breaker")
    @MainActor
    func equalSortOrdersAreDeterministic() throws {
        let container = try makeRepositoryContainer()
        let projectID = UUID()
        let lowerID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let higherID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let project = makeGraph().project
        let firstTask = makeTask(id: higherID, projectID: projectID, title: "Später")
        let secondTask = makeTask(id: lowerID, projectID: projectID, title: "Früher")
        let graph = ProjectTaskGraphValue(
            project: ProjectValue(
                id: projectID,
                title: project.title,
                details: project.details,
                sortOrder: project.sortOrder,
                isArchived: project.isArchived,
                createdAt: project.createdAt,
                modifiedAt: project.modifiedAt
            ),
            tasks: [firstTask, secondTask]
        )

        let repository = ProjectTaskRepository(container: container)
        try repository.insert(graph)

        #expect(try repository.fetchGraph(projectID: projectID)?.tasks == [secondTask, firstTask])
    }

    @Test("existing project and task IDs are rejected without changing stored data")
    @MainActor
    func existingIDsAreRejectedWithoutMutation() throws {
        let container = try makeRepositoryContainer()
        let repository = ProjectTaskRepository(container: container)
        let existingGraph = makeGraph()
        try repository.insert(existingGraph)

        #expect(throws: ProjectTaskRepositoryError.existingProjectID(existingGraph.project.id)) {
            try repository.insert(existingGraph)
        }
        #expect(try repository.fetchGraph(projectID: existingGraph.project.id) == existingGraph)

        let differentProject = makeGraph(taskID: existingGraph.tasks[0].id)
        #expect(throws: ProjectTaskRepositoryError.existingTaskID(existingGraph.tasks[0].id)) {
            try repository.insert(differentProject)
        }
        #expect(try container.mainContext.fetch(FetchDescriptor<Project>()).count == 1)
        #expect(try container.mainContext.fetch(FetchDescriptor<BoardTask>()).count == 1)
    }

    @Test("a successful insertion uses exactly one explicit save")
    @MainActor
    func successfulInsertionSavesExactlyOnce() throws {
        let container = try makeRepositoryContainer()
        var saveCount = 0
        let repository = ProjectTaskRepository(container: container) { context in
            saveCount += 1
            try context.save()
        }

        try repository.insert(makeGraph())

        #expect(saveCount == 1)
    }

    @Test("a save failure rolls back only its graph and preserves other data")
    @MainActor
    func saveFailureRollsBackAndPreservesOtherData() throws {
        let container = try makeRepositoryContainer()
        let existingGraph = makeGraph()
        try ProjectTaskRepository(container: container).insert(existingGraph)
        let failingGraph = makeGraph()
        var failedContext: ModelContext?
        let failingRepository = ProjectTaskRepository(container: container) { context in
            failedContext = context
            throw RepositoryTestError.saveFailed
        }

        #expect(throws: RepositoryTestError.saveFailed) {
            try failingRepository.insert(failingGraph)
        }
        let rolledBackContext = try #require(failedContext)
        #expect(try rolledBackContext.fetch(FetchDescriptor<Project>()).count == 1)
        #expect(try rolledBackContext.fetch(FetchDescriptor<BoardTask>()).count == 1)
        #expect(try ProjectTaskRepository(container: container).fetchGraph(projectID: existingGraph.project.id) == existingGraph)
        #expect(try ProjectTaskRepository(container: container).fetchGraph(projectID: failingGraph.project.id) == nil)

        try ProjectTaskRepository(container: container).insert(failingGraph)
        #expect(try ProjectTaskRepository(container: container).fetchGraph(projectID: failingGraph.project.id) == failingGraph)
    }

    @Test("an empty task graph round-trips and an unknown project returns nil")
    @MainActor
    func emptyGraphAndMissingProject() throws {
        let container = try makeRepositoryContainer()
        let repository = ProjectTaskRepository(container: container)
        let graphWithTask = makeGraph()
        let emptyGraph = ProjectTaskGraphValue(project: graphWithTask.project, tasks: [])

        #expect(try repository.fetchGraph(projectID: UUID()) == nil)
        try repository.insert(emptyGraph)
        #expect(try repository.fetchGraph(projectID: emptyGraph.project.id) == emptyGraph)
    }

    @Test("a persistent store reopens the same project task graph")
    @MainActor
    func persistentStoreRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyCoreTests-\(UUID().uuidString)", isDirectory: true)
        let storeURL = directory.appendingPathComponent("Workspace.store")
        defer { try? FileManager.default.removeItem(at: directory) }
        let graph = makeGraph()

        try writePersistentGraph(graph, to: storeURL)

        let reopenedContainer = try makePersistentRepositoryContainer(at: storeURL)
        #expect(try ProjectTaskRepository(container: reopenedContainer).fetchGraph(projectID: graph.project.id) == graph)
    }

    @Test("workspace repositories expose the shared project task repository")
    @MainActor
    func workspaceRepositoriesExposeProjectTaskRepository() throws {
        let container = try makeRepositoryContainer()
        let repositories = WorkspaceRepositories(container: container)
        let graph = makeGraph()

        try repositories.projectTasks.insert(graph)

        #expect(try repositories.projectTasks.fetchGraph(projectID: graph.project.id) == graph)
    }
}

@MainActor
private func makeRepositoryContainer() throws -> ModelContainer {
    let factory = WorkspaceStoreFactory(
        locations: WorkspaceStoreLocations(
            rootDirectory: FileManager.default.temporaryDirectory
        )
    )
    return try factory.makeInMemoryContainer()
}

@MainActor
private func makePersistentRepositoryContainer(at storeURL: URL) throws -> ModelContainer {
    let factory = WorkspaceStoreFactory(
        locations: WorkspaceStoreLocations(
            rootDirectory: storeURL.deletingLastPathComponent()
        )
    )
    return try factory.makeTemporaryPersistentContainer(at: storeURL)
}

@MainActor
private func writePersistentGraph(_ graph: ProjectTaskGraphValue, to storeURL: URL) throws {
    let container = try makePersistentRepositoryContainer(at: storeURL)
    try ProjectTaskRepository(container: container).insert(graph)
}

private func makeTask(id: UUID, projectID: UUID, title: String) -> BoardTaskValue {
    BoardTaskValue(
        id: id,
        projectID: projectID,
        title: title,
        details: nil,
        priority: .none,
        dueAt: nil,
        completedAt: nil,
        sortOrder: 1,
        createdAt: Date(timeIntervalSince1970: 100),
        modifiedAt: Date(timeIntervalSince1970: 200)
    )
}

private func makeGraph(
    projectTitle: String = "Projekt",
    taskTitle: String = "Aufgabe",
    projectSortOrder: Double = 1,
    taskSortOrder: Double = 1,
    projectCreatedAt: Date = Date(timeIntervalSince1970: 100),
    taskCreatedAt: Date = Date(timeIntervalSince1970: 100),
    projectModifiedAt: Date = Date(timeIntervalSince1970: 200),
    taskModifiedAt: Date = Date(timeIntervalSince1970: 200),
    taskProjectID: UUID? = nil,
    taskID: UUID = UUID(),
    duplicateTaskID: Bool = false
) -> ProjectTaskGraphValue {
    let project = ProjectValue(
        id: UUID(), title: projectTitle, details: nil, sortOrder: projectSortOrder,
        isArchived: false, createdAt: projectCreatedAt, modifiedAt: projectModifiedAt
    )
    let task = BoardTaskValue(
        id: taskID, projectID: taskProjectID ?? project.id, title: taskTitle, details: nil,
        priority: .none, dueAt: nil, completedAt: nil, sortOrder: taskSortOrder,
        createdAt: taskCreatedAt, modifiedAt: taskModifiedAt
    )
    return ProjectTaskGraphValue(project: project, tasks: duplicateTaskID ? [task, task] : [task])
}

private enum RepositoryTestError: Error, Equatable {
    case saveFailed
}
