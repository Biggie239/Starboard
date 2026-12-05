import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct BoardifySchemaV1Tests {
    @Test("schema version 1 registers exactly the ten approved domain models")
    func registersApprovedModels() {
        #expect(BoardifySchemaV1.versionIdentifier == Schema.Version(1, 0, 0))
        #expect(BoardifySchemaV1.models.count == 10)
        #expect(BoardifySchemaV1.models.contains { ObjectIdentifier($0) == ObjectIdentifier(BoardifySchemaV1.Profile.self) })
        #expect(BoardifySchemaV1.models.contains { ObjectIdentifier($0) == ObjectIdentifier(BoardifySchemaV1.BoardColumn.self) })
        #expect(BoardifySchemaV1.models.contains { ObjectIdentifier($0) == ObjectIdentifier(BoardifySchemaV1.BoardTask.self) })
    }

    @Test("schema version 1 opens and persists every approved model")
    @MainActor
    func opensAndPersistsEveryModel() throws {
        let configuration = ModelConfiguration(
            schema: BoardifySchemaV1.schema,
            isStoredInMemoryOnly: true
        )
        let container = try ModelContainer(
            for: BoardifySchemaV1.schema,
            configurations: [configuration]
        )
        let context = container.mainContext

        context.insert(BoardifySchemaV1.Profile(kind: .local, displayName: "Lokal"))
        context.insert(BoardifySchemaV1.Project(title: "Projekt"))
        context.insert(BoardifySchemaV1.BoardColumn(title: "Offen"))
        context.insert(BoardifySchemaV1.BoardTask(title: "Aufgabe"))
        context.insert(BoardifySchemaV1.Subtask(title: "Schritt"))
        context.insert(BoardifySchemaV1.Tag(name: "Wichtig", colorValue: "orange"))
        context.insert(BoardifySchemaV1.TaskTag())
        context.insert(BoardifySchemaV1.Note(title: "Notiz"))
        context.insert(BoardifySchemaV1.CalendarEvent(title: "Termin", startsAt: .now, endsAt: .now))
        context.insert(BoardifySchemaV1.Attachment(fileName: "datei.txt"))
        try context.save()

        #expect(try context.fetchCount(FetchDescriptor<BoardifySchemaV1.Profile>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<BoardifySchemaV1.Project>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<BoardifySchemaV1.BoardColumn>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<BoardifySchemaV1.BoardTask>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<BoardifySchemaV1.Subtask>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<BoardifySchemaV1.Tag>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<BoardifySchemaV1.TaskTag>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<BoardifySchemaV1.Note>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<BoardifySchemaV1.CalendarEvent>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<BoardifySchemaV1.Attachment>()) == 1)
    }
}
