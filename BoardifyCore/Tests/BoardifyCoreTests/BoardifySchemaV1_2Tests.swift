import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct BoardifySchemaV1_2Tests {
    @Test("schema version 1.2 adds the note tag as the eleventh model and is the current schema")
    func registersNoteTag() {
        #expect(BoardifySchemaV1_2.versionIdentifier == Schema.Version(1, 2, 0))
        #expect(BoardifySchemaV1_2.models.count == 11)
        #expect(BoardifySchemaV1_1.models.count == 10)
        #expect(BoardifyMigrationPlan.schemas.count == 3)
        #expect(BoardifyMigrationPlan.stages.count == 2)
        #expect(WorkspaceStoreFactory.schema.entities.contains { $0.name == "NoteTag" })
    }

    @Test("a file store written with schema 1.1 opens under 1.2 with every record and takes note tags")
    @MainActor
    func fileStoreMigratesFromV1_1() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Boardify-schema-v1_1-migration-\(UUID().uuidString)", isDirectory: true)
        let storeURL = directory.appendingPathComponent("Legacy.store")
        defer { try? FileManager.default.removeItem(at: directory) }
        let ids = try writeV1_1Store(at: storeURL)

        let factory = WorkspaceStoreFactory(locations: WorkspaceStoreLocations(rootDirectory: directory))
        let migrated = try factory.makeTemporaryPersistentContainer(at: storeURL)
        let context = migrated.mainContext

        let snapshot = try WorkspaceSnapshotRepository(container: migrated).read()
        #expect(snapshot.projects.map(\.id) == [ids.project])
        #expect(snapshot.boardColumns.map(\.role) == [.completion])
        #expect(snapshot.tasks.map(\.id) == [ids.task])
        #expect(snapshot.subtasks.count == 1)
        #expect(snapshot.tags.map(\.name) == ["launch"])
        #expect(snapshot.taskTags.map(\.tagID) == [ids.tag])
        #expect(snapshot.notes.map(\.markdown) == ["# Inhalt"])
        #expect(snapshot.calendarEvents.count == 1)
        #expect(snapshot.attachments.map(\.data) == [Data([1, 2, 3])])
        #expect(snapshot.noteTags.isEmpty)

        let note = try #require(try context.fetch(FetchDescriptor<Note>()).first)
        let tag = try #require(try context.fetch(FetchDescriptor<BoardifySchemaV1_2.Tag>()).first)
        context.insert(NoteTag(note: note, tag: tag))
        try context.save()
        let reread = try WorkspaceSnapshotRepository(container: migrated).read()
        #expect(reread.noteTags.map(\.noteID) == [ids.note])
        #expect(reread.noteTags.map(\.tagID) == [ids.tag])
    }

    @Test("a file store written with schema 1 opens under 1.2 through both steps")
    @MainActor
    func fileStoreMigratesFromV1() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Boardify-schema-v1-to-v1_2-\(UUID().uuidString)", isDirectory: true)
        let storeURL = directory.appendingPathComponent("Legacy.store")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let noteID = UUID()
        try autoreleasepool {
            let configuration = ModelConfiguration("LegacyV1", schema: BoardifySchemaV1.schema, url: storeURL, allowsSave: true, cloudKitDatabase: .none)
            let container = try ModelContainer(for: BoardifySchemaV1.schema, configurations: [configuration])
            let context = ModelContext(container)
            let project = BoardifySchemaV1.Project(title: "Altes Projekt")
            context.insert(project)
            context.insert(BoardifySchemaV1.Note(id: noteID, title: "Alte Notiz", markdown: "Text", project: project))
            context.insert(BoardifySchemaV1.Tag(name: "alt", colorValue: "orange"))
            try context.save()
        }

        let factory = WorkspaceStoreFactory(locations: WorkspaceStoreLocations(rootDirectory: directory))
        let migrated = try factory.makeTemporaryPersistentContainer(at: storeURL)
        let snapshot = try WorkspaceSnapshotRepository(container: migrated).read()

        #expect(snapshot.notes.map(\.id) == [noteID])
        #expect(snapshot.tags.map(\.name) == ["alt"])
        #expect(snapshot.noteTags.isEmpty)
    }
}

private struct V1_1StoreIDs {
    let project: UUID
    let task: UUID
    let tag: UUID
    let note: UUID
}

@MainActor
private func writeV1_1Store(at storeURL: URL) throws -> V1_1StoreIDs {
    try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    return try autoreleasepool {
        let configuration = ModelConfiguration("LegacyV1_1", schema: BoardifySchemaV1_1.schema, url: storeURL, allowsSave: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: BoardifySchemaV1_1.schema, configurations: [configuration])
        let context = ModelContext(container)
        let project = BoardifySchemaV1_1.Project(title: "Projekt")
        let column = BoardifySchemaV1_1.BoardColumn(title: "Erledigt", sortOrder: 1, role: BoardColumnRole.completion.rawValue, project: project)
        let task = BoardifySchemaV1_1.BoardTask(title: "Aufgabe", project: project, column: column)
        let subtask = BoardifySchemaV1_1.Subtask(title: "Schritt", sortOrder: 1, task: task)
        let tag = BoardifySchemaV1_1.Tag(name: "launch", colorValue: "orange")
        let taskTag = BoardifySchemaV1_1.TaskTag(task: task, tag: tag)
        let note = BoardifySchemaV1_1.Note(title: "Notiz", markdown: "# Inhalt", project: project)
        let event = BoardifySchemaV1_1.CalendarEvent(title: "Termin", startsAt: .now, endsAt: .now, project: project)
        let attachment = BoardifySchemaV1_1.Attachment(fileName: "a.bin", mediaType: "application/octet-stream", byteCount: 3, checksum: "c", data: Data([1, 2, 3]), note: note)
        for model in [project, column, task, subtask, tag, taskTag, note, event, attachment] as [any PersistentModel] {
            context.insert(model)
        }
        try context.save()
        return V1_1StoreIDs(project: project.id, task: task.id, tag: tag.id, note: note.id)
    }
}
