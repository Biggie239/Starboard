import Foundation
import SwiftData
@testable import BoardifyCore

/// In-memory local/cloud session shared by calendar and today model tests.
@MainActor
final class BoardSessionTestHarness {
    let session: ProfileSession

    init(initialKind: WorkspaceStoreKind = .local) throws {
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: FileManager.default.temporaryDirectory)
        )
        let local = try factory.makeInMemoryContainer()
        let cloud = try factory.makeInMemoryContainer()
        session = try ProfileSession(initialKind: initialKind) { kind in
            switch kind {
            case .local: local
            case .cloud: cloud
            }
        }
    }

    var board: BoardRepository { session.repositories.board }

    func createProject(title: String) throws -> BoardGraphValue {
        try board.createProject(
            title: title,
            details: nil,
            columnTitles: BoardDefaultColumnTitles(
                first: "Offen",
                second: "In Arbeit",
                completion: "Erledigt"
            )
        )
    }
}

/// Fixed Europe/Berlin gregorian calendar plus a date helper for model tests.
enum BoardTestCalendar {
    static var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        return calendar
    }

    static func date(
        _ calendar: Calendar,
        _ year: Int,
        _ month: Int,
        _ day: Int,
        hour: Int = 0,
        minute: Int = 0
    ) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )) ?? .distantPast
    }
}


extension BoardSessionTestHarness {
    /// Simulates a raw recurrence written by a newer app version or another device.
    func forceRecurrenceValue(_ raw: String?, eventID: UUID) throws {
        let context = ModelContext(board.container)
        let descriptor = FetchDescriptor<CalendarEvent>(predicate: #Predicate { $0.id == eventID })
        guard let stored = try context.fetch(descriptor).first else { return }
        stored.recurrenceValue = raw
        try context.save()
    }
}
