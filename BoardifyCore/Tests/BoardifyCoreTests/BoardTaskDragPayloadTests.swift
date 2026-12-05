import Foundation
import Testing

@testable import BoardifyCore

struct BoardTaskDragPayloadTests {
    @Test("board drag JSON contains only the task ID")
    func boardDragJSONContainsOnlyTheTaskID() throws {
        let id = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
        let task = WorkspaceTaskValue(
            id: id,
            title: "Geheimprojekt",
            details: "Nicht nach draußen",
            priority: .high,
            dueAt: Date(timeIntervalSince1970: 1_700_000_000),
            completedAt: Date(timeIntervalSince1970: 1_700_000_100),
            sortOrder: 3,
            createdAt: Date(timeIntervalSince1970: 1),
            modifiedAt: Date(timeIntervalSince1970: 2),
            projectID: UUID(uuidString: "11111111-1111-1111-1111-111111111111"),
            columnID: UUID(uuidString: "22222222-2222-2222-2222-222222222222")
        )

        let data = try WorkspaceTaskValue.dragPayloadData(for: task)
        let raw = String(decoding: data, as: UTF8.self)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let imported = try WorkspaceTaskValue.value(fromDragPayload: data)

        #expect(object?.keys.sorted() == ["id"])
        #expect(raw.contains(id.uuidString) || raw.contains(id.uuidString.lowercased()))
        #expect(!raw.contains("Geheimprojekt"))
        #expect(!raw.contains("Nicht nach draußen"))
        #expect(!raw.contains("11111111-1111-1111-1111-111111111111"))
        #expect(!raw.contains("22222222-2222-2222-2222-222222222222"))
        #expect(imported.id == id)
        #expect(imported.title.isEmpty)
    }
}
