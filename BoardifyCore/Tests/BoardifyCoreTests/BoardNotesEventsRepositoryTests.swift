import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct BoardNotesEventsRepositoryTests {
    @Test("note CRUD validates titles, body length, and project binding")
    @MainActor
    func noteCRUDAndValidation() throws {
        let repository = try makeNotesEventsRepository()
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: notesEventsDefaultColumns
        )

        let note = try repository.createNote(projectID: board.project.id, title: "  Idee ", markdown: "# Text")
        #expect(note.title == "Idee")
        #expect(note.markdown == "# Text")

        let notes = try repository.fetchNotes(projectID: board.project.id)
        #expect(notes.map(\.id) == [note.id])

        let fetched = try #require(try repository.fetchNote(id: note.id))
        #expect(fetched.title == "Idee")

        let updated = try repository.updateNote(id: note.id, title: "Neu", markdown: "Inhalt")
        #expect(updated.title == "Neu")

        try repository.deleteNote(id: note.id)
        #expect(try repository.fetchNotes(projectID: board.project.id).isEmpty)

        #expect(throws: BoardRepositoryError.invalidNoteTitle) {
            try repository.createNote(projectID: board.project.id, title: "  ", markdown: "")
        }
        #expect(throws: BoardRepositoryError.bodyTooLong) {
            try repository.createNote(
                projectID: board.project.id,
                title: "Lang",
                markdown: String(repeating: "a", count: BoardRepository.maxBodyLength + 1)
            )
        }
    }

    @Test("notes sort by modifiedAt descending with id tie-break")
    @MainActor
    func noteSorting() throws {
        var current = Date(timeIntervalSince1970: 1_700_000_000)
        let repository = try makeNotesEventsRepository(now: { current })
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: notesEventsDefaultColumns
        )

        let first = try repository.createNote(projectID: board.project.id, title: "Erste", markdown: "")
        current = current.addingTimeInterval(60)
        let second = try repository.createNote(projectID: board.project.id, title: "Zweite", markdown: "")

        #expect(try repository.fetchNotes(projectID: board.project.id).map(\.id) == [second.id, first.id])
    }

    @Test("deleting a note removes its attachments")
    @MainActor
    func deleteNoteRemovesAttachments() throws {
        let repository = try makeNotesEventsRepository()
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: notesEventsDefaultColumns
        )
        let note = try repository.createNote(projectID: board.project.id, title: "Notiz", markdown: "")
        let container = repository.container
        let context = ModelContext(container)
        let stored = try #require(try fetchNote(id: note.id, in: context))
        context.insert(BoardifyCore.Attachment(fileName: "notiz.txt", note: stored))
        try context.save()

        try repository.deleteNote(id: note.id)

        #expect(try container.mainContext.fetch(FetchDescriptor<Note>()).isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<BoardifyCore.Attachment>()).isEmpty)
    }

    @Test("event CRUD normalizes all-day ranges and validates time spans")
    @MainActor
    func eventCRUDAndAllDayNormalization() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        let repository = try makeNotesEventsRepository(calendar: calendar)
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: notesEventsDefaultColumns
        )

        let start = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 9, day: 16, hour: 14)))
        let end = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 9, day: 18, hour: 9)))
        let event = try repository.createEvent(
            projectID: board.project.id,
            title: "Retreat",
            details: "Details",
            startsAt: start,
            endsAt: end,
            isAllDay: true,
            recurrence: .weekly
        )

        #expect(event.isAllDay)
        #expect(event.startsAt == calendar.startOfDay(for: start))
        #expect(event.endsAt == calendar.startOfDay(for: end))
        #expect(event.recurrenceValue == "weekly")

        let events = try repository.fetchEvents(projectID: board.project.id)
        #expect(events.map(\.id) == [event.id])

        let updated = try repository.updateEvent(
            id: event.id,
            title: "Retreat",
            details: "Neu",
            startsAt: start,
            endsAt: end,
            isAllDay: true,
            recurrence: .unchanged
        )
        #expect(updated.details == "Neu")
        #expect(updated.recurrenceValue == "weekly")

        try repository.deleteEvent(id: event.id)
        #expect(try repository.fetchEvents(projectID: board.project.id).isEmpty)

        #expect(throws: BoardRepositoryError.invalidEventTimeRange) {
            try repository.createEvent(
                projectID: board.project.id,
                title: "Kaputt",
                details: nil,
                startsAt: start,
                endsAt: start.addingTimeInterval(-60),
                isAllDay: false
            )
        }
        #expect(throws: BoardRepositoryError.bodyTooLong) {
            try repository.createEvent(
                projectID: board.project.id,
                title: "Lang",
                details: String(repeating: "b", count: BoardRepository.maxBodyLength + 1),
                startsAt: start,
                endsAt: start.addingTimeInterval(3_600),
                isAllDay: false
            )
        }
    }

    @Test("unknown recurrence raw value is preserved when other fields update")
    @MainActor
    func unknownRecurrencePreservedOnUpdate() throws {
        let repository = try makeNotesEventsRepository()
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: notesEventsDefaultColumns
        )
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let event = try repository.createEvent(
            projectID: board.project.id,
            title: "Serie",
            details: nil,
            startsAt: start,
            endsAt: start.addingTimeInterval(3_600),
            isAllDay: false
        )

        let context = ModelContext(repository.container)
        let stored = try #require(try fetchEvent(id: event.id, in: context))
        stored.recurrenceValue = "biweekly"
        try context.save()

        let updated = try repository.updateEvent(
            id: event.id,
            title: "Serie geändert",
            details: "Neu",
            startsAt: start,
            endsAt: start.addingTimeInterval(3_600),
            isAllDay: false,
            recurrence: .unchanged
        )
        #expect(updated.recurrenceValue == "biweekly")
        #expect(updated.title == "Serie geändert")

        let cleared = try repository.updateEvent(
            id: event.id,
            title: "Serie geändert",
            details: "Neu",
            startsAt: start,
            endsAt: start.addingTimeInterval(3_600),
            isAllDay: false,
            recurrence: .clear
        )
        #expect(cleared.recurrenceValue == nil)
    }

    @Test("unknown recurrence cannot be written through create or update")
    @MainActor
    func invalidRecurrenceRejected() throws {
        let repository = try makeNotesEventsRepository()
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: notesEventsDefaultColumns
        )
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        #expect(throws: BoardRepositoryError.invalidRecurrence) {
            try repository.createEvent(
                projectID: board.project.id,
                title: "Serie",
                details: nil,
                startsAt: start,
                endsAt: start.addingTimeInterval(3_600),
                isAllDay: false,
                recurrence: .unknown(raw: "biweekly")
            )
        }

        let event = try repository.createEvent(
            projectID: board.project.id,
            title: "Serie",
            details: nil,
            startsAt: start,
            endsAt: start.addingTimeInterval(3_600),
            isAllDay: false,
            recurrence: .weekly
        )

        #expect(throws: BoardRepositoryError.invalidRecurrence) {
            try repository.updateEvent(
                id: event.id,
                title: "Serie",
                details: nil,
                startsAt: start,
                endsAt: start.addingTimeInterval(3_600),
                isAllDay: false,
                recurrence: .set(.unknown(raw: "biweekly"))
            )
        }
        #expect(try repository.fetchEvents(projectID: board.project.id).first?.recurrenceValue == "weekly")
    }

    @Test("today input excludes archived projects and completed tasks")
    @MainActor
    func fetchTodayInputFiltersWorkspace() throws {
        let repository = try makeNotesEventsRepository()
        let board = try repository.createProject(
            title: "Aktiv",
            details: nil,
            columnTitles: notesEventsDefaultColumns
        )
        let archivedBoard = try repository.createProject(
            title: "Archiv",
            details: nil,
            columnTitles: notesEventsDefaultColumns
        )
        let context = ModelContext(repository.container)
        let archivedProject = try #require(try fetchProject(id: archivedBoard.project.id, in: context))
        archivedProject.isArchived = true
        try context.save()

        let dueToday = calendarStartOfDay(
            calendar: Calendar(identifier: .gregorian),
            year: 2026,
            month: 9,
            day: 16
        )
        _ = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Offen",
            details: nil,
            priority: .high,
            dueOn: dueToday
        )
        let completed = try repository.createTask(
            projectID: board.project.id,
            columnID: board.columns[0].id,
            title: "Erledigt",
            details: nil,
            priority: .medium,
            dueOn: dueToday
        )
        _ = try repository.setTaskCompleted(id: completed.id, isCompleted: true)

        _ = try repository.createEvent(
            projectID: board.project.id,
            title: "Heute",
            details: nil,
            startsAt: dueToday,
            endsAt: dueToday,
            isAllDay: true
        )
        _ = try repository.createEvent(
            projectID: archivedBoard.project.id,
            title: "Archiv",
            details: nil,
            startsAt: dueToday,
            endsAt: dueToday,
            isAllDay: true
        )

        let input = try repository.fetchTodayInput()
        #expect(input.projects.map(\.title) == ["Aktiv"])
        #expect(input.tasks.count == 1)
        #expect(input.tasks[0].title == "Offen")
        #expect(input.events.count == 1)
        #expect(input.events[0].title == "Heute")
    }

    @Test("transfer lock and read-only session block note and event mutations")
    @MainActor
    func transferLockBlocksNotesAndEvents() throws {
        let transfer = DynamicBoardMutationAvailability(current: .transferInProgress)
        let readOnly = DynamicBoardMutationAvailability(current: .readOnly)
        let transferRepository = BoardRepository(
            container: try makeNotesEventsContainer(),
            availability: transfer
        )
        let readOnlyRepository = BoardRepository(
            container: try makeNotesEventsContainer(),
            availability: readOnly
        )
        let projectID = UUID()
        let noteID = UUID()
        let eventID = UUID()

        #expect(throws: BoardRepositoryError.transferInProgress) {
            try transferRepository.createNote(projectID: projectID, title: "Notiz", markdown: "")
        }
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try transferRepository.updateNote(id: noteID, title: "Notiz", markdown: "")
        }
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try transferRepository.deleteNote(id: noteID)
        }
        #expect(throws: BoardRepositoryError.transferInProgress) {
            try transferRepository.createEvent(
                projectID: projectID,
                title: "Termin",
                details: nil,
                startsAt: .now,
                endsAt: .now,
                isAllDay: false
            )
        }
        #expect(throws: BoardRepositoryError.readOnlySession) {
            try readOnlyRepository.deleteEvent(id: eventID)
        }
    }

    @Test("deleting a project still cascades notes, attachments, and events")
    @MainActor
    func deleteProjectCascadeRegression() throws {
        let repository = try makeNotesEventsRepository()
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: notesEventsDefaultColumns
        )
        let note = try repository.createNote(projectID: board.project.id, title: "Notiz", markdown: "")
        let context = ModelContext(repository.container)
        let storedNote = try #require(try fetchNote(id: note.id, in: context))
        context.insert(BoardifyCore.Attachment(fileName: "notiz.txt", note: storedNote))
        _ = try repository.createEvent(
            projectID: board.project.id,
            title: "Termin",
            details: nil,
            startsAt: Date(timeIntervalSince1970: 1_700_000_000),
            endsAt: Date(timeIntervalSince1970: 1_700_003_600),
            isAllDay: false
        )
        try context.save()

        try repository.deleteProject(id: board.project.id)

        #expect(try repository.container.mainContext.fetch(FetchDescriptor<Note>()).isEmpty)
        #expect(try repository.container.mainContext.fetch(FetchDescriptor<CalendarEvent>()).isEmpty)
        #expect(try repository.container.mainContext.fetch(FetchDescriptor<BoardifyCore.Attachment>()).isEmpty)
    }
}

private let notesEventsDefaultColumns = BoardDefaultColumnTitles(
    first: "Offen",
    second: "In Arbeit",
    completion: "Erledigt"
)

@MainActor
private func makeNotesEventsRepository(
    now: @escaping () -> Date = { Date(timeIntervalSince1970: 1_700_000_000) },
    calendar: Calendar = Calendar(identifier: .gregorian)
) throws -> BoardRepository {
    BoardRepository(container: try makeNotesEventsContainer(), now: now, calendar: calendar)
}

@MainActor
private func makeNotesEventsContainer() throws -> ModelContainer {
    try WorkspaceStoreFactory(
        locations: WorkspaceStoreLocations(rootDirectory: FileManager.default.temporaryDirectory)
    ).makeInMemoryContainer()
}

@MainActor
private func fetchProject(id: UUID, in context: ModelContext) throws -> Project? {
    var descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
}

@MainActor
private func fetchNote(id: UUID, in context: ModelContext) throws -> Note? {
    var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
}

@MainActor
private func fetchEvent(id: UUID, in context: ModelContext) throws -> CalendarEvent? {
    var descriptor = FetchDescriptor<CalendarEvent>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try context.fetch(descriptor).first
}

private func calendarStartOfDay(calendar: Calendar, year: Int, month: Int, day: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day))!
}
