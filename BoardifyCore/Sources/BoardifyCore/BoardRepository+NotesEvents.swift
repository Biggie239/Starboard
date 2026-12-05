import Foundation
import SwiftData

extension BoardRepository {
    public func fetchNotes(projectID: UUID) throws -> [NoteValue] {
        let context = ModelContext(container)
        guard let project = try fetchProject(id: projectID, in: context) else {
            return []
        }
        return (project.notes ?? [])
            .sorted { lhs, rhs in
                if lhs.modifiedAt == rhs.modifiedAt {
                    return lhs.id.uuidString < rhs.id.uuidString
                }
                return lhs.modifiedAt > rhs.modifiedAt
            }
            .map(NoteValue.init)
    }

    /// Every note of the projects that are not archived.
    public func fetchAllNotes() throws -> [NoteValue] {
        let context = ModelContext(container)
        return try context.fetch(FetchDescriptor<Note>())
            .filter { $0.project.map { $0.isArchived == false } ?? false }
            .map(NoteValue.init)
    }

    public func fetchNote(id: UUID) throws -> NoteValue? {
        let context = ModelContext(container)
        guard let note = try fetchNote(id: id, in: context) else {
            return nil
        }
        return NoteValue(note)
    }

    public func fetchEvents(projectID: UUID) throws -> [CalendarEventValue] {
        let context = ModelContext(container)
        guard let project = try fetchProject(id: projectID, in: context) else {
            return []
        }
        return (project.calendarEvents ?? [])
            .sorted { lhs, rhs in
                if lhs.startsAt == rhs.startsAt {
                    return lhs.id.uuidString < rhs.id.uuidString
                }
                return lhs.startsAt < rhs.startsAt
            }
            .map(CalendarEventValue.init)
    }

    public func fetchTodayInput() throws -> BoardTodayAggregationInput {
        let context = ModelContext(container)
        let projects = try context.fetch(FetchDescriptor<Project>())
            .filter { $0.isArchived == false }
            .stableSorted(order: \.sortOrder, id: \.id)
            .map(ProjectValue.init)
        let activeProjectIDs = Set(projects.map(\.id))

        let tasks = try context.fetch(FetchDescriptor<BoardTask>())
            .filter { task in
                guard task.completedAt == nil, task.dueAt != nil, let projectID = task.project?.id else {
                    return false
                }
                return activeProjectIDs.contains(projectID)
            }
            .map(WorkspaceTaskValue.init)

        let events = try context.fetch(FetchDescriptor<CalendarEvent>())
            .filter { event in
                guard let projectID = event.project?.id else { return true }
                return activeProjectIDs.contains(projectID)
            }
            .map(CalendarEventValue.init)

        return BoardTodayAggregationInput(projects: projects, tasks: tasks, events: events)
    }

    public func createNote(
        projectID: UUID,
        title: String,
        markdown: String
    ) throws -> NoteValue {
        let noteTitle = try requireTitle(title, invalid: .invalidNoteTitle)
        let body = try requireBody(markdown)
        return try mutate { context in
            let project = try requireProject(id: projectID, in: context)
            let timestamp = now()
            let note = Note(
                title: noteTitle,
                markdown: body,
                project: project,
                createdAt: timestamp,
                modifiedAt: timestamp
            )
            context.insert(note)
            project.modifiedAt = timestamp
            return NoteValue(note)
        }
    }

    public func updateNote(
        id: UUID,
        title: String,
        markdown: String
    ) throws -> NoteValue {
        let noteTitle = try requireTitle(title, invalid: .invalidNoteTitle)
        let body = try requireBody(markdown)
        return try mutate { context in
            let note = try requireNote(id: id, in: context)
            let timestamp = now()
            note.title = noteTitle
            note.markdown = body
            note.modifiedAt = timestamp
            note.project?.modifiedAt = timestamp
            return NoteValue(note)
        }
    }

    public func deleteNote(id: UUID) throws {
        try mutate { context in
            let note = try requireNote(id: id, in: context)
            let project = note.project
            for attachment in note.attachments ?? [] {
                context.delete(attachment)
            }
            (note.noteTags ?? []).forEach(context.delete)
            context.delete(note)
            project?.modifiedAt = now()
        }
    }

    public func createEvent(
        projectID: UUID,
        title: String,
        details: String?,
        startsAt: Date,
        endsAt: Date,
        isAllDay: Bool,
        recurrence: BoardRecurrence = .none
    ) throws -> CalendarEventValue {
        let eventTitle = try requireTitle(title, invalid: .invalidEventTitle)
        let normalizedDetails = try normalizedOptionalBody(details)
        let normalizedRange = try normalizedEventRange(
            startsAt: startsAt,
            endsAt: endsAt,
            isAllDay: isAllDay
        )
        let recurrenceValue = try persistenceValue(for: recurrence)
        return try mutate { context in
            let project = try requireProject(id: projectID, in: context)
            let timestamp = now()
            let event = CalendarEvent(
                title: eventTitle,
                details: normalizedDetails,
                startsAt: normalizedRange.startsAt,
                endsAt: normalizedRange.endsAt,
                isAllDay: isAllDay,
                recurrenceValue: recurrenceValue,
                project: project,
                createdAt: timestamp,
                modifiedAt: timestamp
            )
            context.insert(event)
            project.modifiedAt = timestamp
            return CalendarEventValue(event)
        }
    }

    public func updateEvent(
        id: UUID,
        title: String,
        details: String?,
        startsAt: Date,
        endsAt: Date,
        isAllDay: Bool,
        recurrence: BoardRecurrenceUpdate = .unchanged
    ) throws -> CalendarEventValue {
        let eventTitle = try requireTitle(title, invalid: .invalidEventTitle)
        let normalizedDetails = try normalizedOptionalBody(details)
        let normalizedRange = try normalizedEventRange(
            startsAt: startsAt,
            endsAt: endsAt,
            isAllDay: isAllDay
        )
        return try mutate { context in
            let event = try requireEvent(id: id, in: context)
            let timestamp = now()
            event.title = eventTitle
            event.details = normalizedDetails
            event.startsAt = normalizedRange.startsAt
            event.endsAt = normalizedRange.endsAt
            event.isAllDay = isAllDay
            switch recurrence {
            case .unchanged:
                break
            case .clear:
                event.recurrenceValue = nil
            case .set(let value):
                event.recurrenceValue = try persistenceValue(for: value)
            }
            event.modifiedAt = timestamp
            event.project?.modifiedAt = timestamp
            return CalendarEventValue(event)
        }
    }

    public func deleteEvent(id: UUID) throws {
        try mutate { context in
            let event = try requireEvent(id: id, in: context)
            let project = event.project
            context.delete(event)
            project?.modifiedAt = now()
        }
    }

    func requireBody(_ value: String) throws -> String {
        guard value.count <= Self.maxBodyLength else {
            throw BoardRepositoryError.bodyTooLong
        }
        return value
    }

    func requireNote(id: UUID, in context: ModelContext) throws -> Note {
        guard let note = try fetchNote(id: id, in: context) else {
            throw BoardRepositoryError.noteNotFound(id)
        }
        return note
    }

    func requireEvent(id: UUID, in context: ModelContext) throws -> CalendarEvent {
        guard let event = try fetchEvent(id: id, in: context) else {
            throw BoardRepositoryError.eventNotFound(id)
        }
        return event
    }

    private func normalizedOptionalBody(_ value: String?) throws -> String? {
        guard let value else { return nil }
        let trimmed = value
        guard trimmed.count <= Self.maxBodyLength else {
            throw BoardRepositoryError.bodyTooLong
        }
        return trimmed.isEmpty ? nil : trimmed
    }

    private func normalizedEventRange(
        startsAt: Date,
        endsAt: Date,
        isAllDay: Bool
    ) throws -> (startsAt: Date, endsAt: Date) {
        if isAllDay {
            let normalizedStart = calendar.startOfDay(for: startsAt)
            let normalizedEnd = calendar.startOfDay(for: endsAt)
            guard normalizedEnd >= normalizedStart else {
                throw BoardRepositoryError.invalidEventTimeRange
            }
            return (normalizedStart, normalizedEnd)
        }
        guard endsAt >= startsAt else {
            throw BoardRepositoryError.invalidEventTimeRange
        }
        return (startsAt, endsAt)
    }

    private func persistenceValue(for recurrence: BoardRecurrence) throws -> String? {
        switch recurrence {
        case .unknown:
            throw BoardRepositoryError.invalidRecurrence
        case .none, .daily, .weekly, .monthly, .yearly:
            return recurrence.persistenceValue
        }
    }

    private func fetchNote(id: UUID, in context: ModelContext) throws -> Note? {
        var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func fetchEvent(id: UUID, in context: ModelContext) throws -> CalendarEvent? {
        var descriptor = FetchDescriptor<CalendarEvent>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
}

private extension NoteValue {
    init(_ note: Note) {
        self.init(
            id: note.id,
            title: note.title,
            markdown: note.markdown,
            createdAt: note.createdAt,
            modifiedAt: note.modifiedAt,
            projectID: note.project?.id
        )
    }
}

private extension CalendarEventValue {
    init(_ event: CalendarEvent) {
        self.init(
            id: event.id,
            title: event.title,
            details: event.details,
            startsAt: event.startsAt,
            endsAt: event.endsAt,
            isAllDay: event.isAllDay,
            recurrenceValue: event.recurrenceValue,
            createdAt: event.createdAt,
            modifiedAt: event.modifiedAt,
            projectID: event.project?.id
        )
    }
}
