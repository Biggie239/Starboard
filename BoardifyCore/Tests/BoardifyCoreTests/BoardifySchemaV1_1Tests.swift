import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct BoardifySchemaV1_1Tests {
    @Test("schema version 1.1 keeps the ten domain models and versions the additive step")
    func registersApprovedModels() {
        #expect(BoardifySchemaV1_1.versionIdentifier == Schema.Version(1, 1, 0))
        #expect(BoardifySchemaV1_1.models.count == 10)
        #expect(BoardifySchemaV1.versionIdentifier == Schema.Version(1, 0, 0))
        #expect(BoardifyMigrationPlan.schemas.count == 3)
        #expect(BoardifyMigrationPlan.stages.count == 2)
    }

    @Test("new columns persist the none role by default and map unknown raw values")
    @MainActor
    func columnRoleDefaultsAndUnknownValuesMapToNone() throws {
        let container = try makeCurrentSchemaContainer()
        let context = container.mainContext
        let noneColumn = BoardColumn(title: "Offen")
        let completionColumn = BoardColumn(title: "Erledigt", role: BoardColumnRole.completion.rawValue)
        let unknownColumn = BoardColumn(title: "Später", role: "archive")
        context.insert(noneColumn)
        context.insert(completionColumn)
        context.insert(unknownColumn)
        try context.save()

        #expect(noneColumn.role == BoardColumnRole.none.rawValue)
        #expect(noneColumn.resolvedRole == .none)
        #expect(completionColumn.resolvedRole == .completion)
        #expect(unknownColumn.resolvedRole == .none)
    }

    @Test("a file store created with schema v1 migrates missing column roles to none")
    @MainActor
    func fileStoreMigratesV1ColumnsToNoneRole() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Boardify-schema-v1-migration-\(UUID().uuidString)", isDirectory: true)
        let storeURL = directory.appendingPathComponent("Legacy.store")
        defer { try? FileManager.default.removeItem(at: directory) }

        let columnID = UUID()
        try writeLegacyV1Store(at: storeURL, columnID: columnID, title: "Offen")

        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: directory)
        )
        let migrated = try factory.makeTemporaryPersistentContainer(at: storeURL)
        let columns = try migrated.mainContext.fetch(FetchDescriptor<BoardColumn>())
        let column = try #require(columns.first { $0.id == columnID })

        #expect(columns.count == 1)
        #expect(column.title == "Offen")
        #expect(column.role == BoardColumnRole.none.rawValue)
        #expect(column.resolvedRole == .none)
    }
}

@MainActor
private func makeCurrentSchemaContainer() throws -> ModelContainer {
    try WorkspaceStoreFactory(
        locations: WorkspaceStoreLocations(rootDirectory: FileManager.default.temporaryDirectory)
    ).makeInMemoryContainer()
}

@MainActor
private func writeLegacyV1Store(at storeURL: URL, columnID: UUID, title: String) throws {
    try FileManager.default.createDirectory(
        at: storeURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try autoreleasepool {
        let configuration = ModelConfiguration(
            "LegacyV1",
            schema: BoardifySchemaV1.schema,
            url: storeURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(
            for: BoardifySchemaV1.schema,
            configurations: [configuration]
        )
        let context = ModelContext(container)
        let project = BoardifySchemaV1.Project(title: "Altes Projekt")
        let column = BoardifySchemaV1.BoardColumn(
            id: columnID,
            title: title,
            sortOrder: 1,
            project: project
        )
        context.insert(project)
        context.insert(column)
        try context.save()
    }
}
