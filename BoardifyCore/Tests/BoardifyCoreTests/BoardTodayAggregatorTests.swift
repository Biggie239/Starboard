import Foundation
import Testing
@testable import BoardifyCore

struct BoardTodayAggregatorTests {
    @Test("empty workspace yields empty sections")
    func emptyWorkspace() {
        let calendar = makeTodayCalendar()
        let today = makeTodayDate(calendar: calendar)
        let result = BoardTodayAggregator.aggregate(
            input: BoardTodayAggregationInput(projects: [], tasks: [], events: []),
            referenceDay: today,
            calendar: calendar
        )
        #expect(result.overdue.isEmpty)
        #expect(result.eventsToday.isEmpty)
        #expect(result.dueToday.isEmpty)
    }

    @Test("overdue tasks are sorted by due date, priority, project, title, and id")
    func overdueSorting() {
        let calendar = makeTodayCalendar()
        let today = makeTodayDate(calendar: calendar)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: today)!

        let alpha = makeProject(id: testID(1), title: "Alpha")
        let beta = makeProject(id: testID(2), title: "Beta")

        let tasks = [
            makeTask(id: testID(10), title: "Zulu", projectID: alpha.id, dueAt: yesterday, priority: .high),
            makeTask(id: testID(11), title: "Alpha", projectID: alpha.id, dueAt: yesterday, priority: .high),
            makeTask(id: testID(12), title: "Later", projectID: beta.id, dueAt: twoDaysAgo, priority: .medium),
            makeTask(id: testID(13), title: "Earlier", projectID: beta.id, dueAt: twoDaysAgo, priority: .high),
        ]

        let result = BoardTodayAggregator.aggregate(
            input: BoardTodayAggregationInput(projects: [alpha, beta], tasks: tasks, events: []),
            referenceDay: today,
            calendar: calendar
        )

        #expect(result.overdue.map(\.task.id) == [testID(13), testID(12), testID(11), testID(10)])
        #expect(result.dueToday.isEmpty)
        #expect(result.eventsToday.isEmpty)
    }

    @Test("due-today tasks are sorted by priority, project, title, and id")
    func dueTodaySorting() {
        let calendar = makeTodayCalendar()
        let today = makeTodayDate(calendar: calendar)

        let alpha = makeProject(id: testID(1), title: "Alpha")
        let beta = makeProject(id: testID(2), title: "Beta")

        let tasks = [
            makeTask(id: testID(20), title: "Zulu", projectID: alpha.id, dueAt: today, priority: .high),
            makeTask(id: testID(21), title: "Alpha", projectID: alpha.id, dueAt: today, priority: .high),
            makeTask(id: testID(22), title: "Later", projectID: beta.id, dueAt: today, priority: .medium),
            makeTask(id: testID(23), title: "Earlier", projectID: beta.id, dueAt: today, priority: .high),
        ]

        let result = BoardTodayAggregator.aggregate(
            input: BoardTodayAggregationInput(projects: [alpha, beta], tasks: tasks, events: []),
            referenceDay: today,
            calendar: calendar
        )

        #expect(result.dueToday.map(\.task.id) == [testID(21), testID(20), testID(23), testID(22)])
        #expect(result.overdue.isEmpty)
    }

    @Test("events today prefer all-day items and sort by start, title, and id")
    func eventsTodaySorting() throws {
        let calendar = makeTodayCalendar()
        let today = makeTodayDate(calendar: calendar)
        let project = makeProject(id: testID(1), title: "Projekt")
        let morning = try #require(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: today))
        let afternoon = try #require(calendar.date(bySettingHour: 15, minute: 0, second: 0, of: today))

        let events = [
            makeEvent(id: testID(20), title: "Zulu", projectID: project.id, start: afternoon, end: afternoon.addingTimeInterval(3_600)),
            makeEvent(id: testID(21), title: "Alpha", projectID: project.id, start: morning, end: morning.addingTimeInterval(3_600)),
            makeEvent(id: testID(22), title: "Ganztags", projectID: project.id, start: today, end: today, isAllDay: true),
        ]

        let result = BoardTodayAggregator.aggregate(
            input: BoardTodayAggregationInput(projects: [project], tasks: [], events: events),
            referenceDay: today,
            calendar: calendar
        )

        #expect(result.eventsToday.map(\.occurrence.eventID) == [testID(22), testID(21), testID(20)])
    }

    @Test("mixed workspace fills overdue, events, and due-today sections")
    func mixedWorkspace() throws {
        let calendar = makeTodayCalendar()
        let today = makeTodayDate(calendar: calendar)
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let project = makeProject(id: testID(1), title: "Projekt")
        let morning = try #require(calendar.date(bySettingHour: 10, minute: 0, second: 0, of: today))

        let result = BoardTodayAggregator.aggregate(
            input: BoardTodayAggregationInput(
                projects: [project],
                tasks: [
                    makeTask(id: testID(2), title: "Überfällig", projectID: project.id, dueAt: yesterday, priority: .high),
                    makeTask(id: testID(3), title: "Heute", projectID: project.id, dueAt: today, priority: .medium),
                ],
                events: [
                    makeEvent(id: testID(4), title: "Termin", projectID: project.id, start: morning, end: morning.addingTimeInterval(1_800)),
                ]
            ),
            referenceDay: today,
            calendar: calendar
        )

        #expect(result.overdue.count == 1)
        #expect(result.dueToday.count == 1)
        #expect(result.eventsToday.count == 1)
    }

    @Test("completed tasks and archived projects are excluded")
    func completedAndArchivedExcluded() {
        let calendar = makeTodayCalendar()
        let today = makeTodayDate(calendar: calendar)
        let active = makeProject(id: testID(1), title: "Aktiv")
        let archived = makeProject(id: testID(2), title: "Archiv", isArchived: true)

        let result = BoardTodayAggregator.aggregate(
            input: BoardTodayAggregationInput(
                projects: [active, archived],
                tasks: [
                    makeTask(id: testID(3), title: "Erledigt", projectID: active.id, dueAt: today, priority: .high, completedAt: today),
                    makeTask(id: testID(4), title: "Archiv", projectID: archived.id, dueAt: today, priority: .high),
                ],
                events: [
                    makeEvent(id: testID(5), title: "Archiv-Termin", projectID: archived.id, start: today, end: today, isAllDay: true),
                ]
            ),
            referenceDay: today,
            calendar: calendar
        )

        #expect(result.overdue.isEmpty)
        #expect(result.dueToday.isEmpty)
        #expect(result.eventsToday.isEmpty)
    }

    @Test("projectless events appear in today")
    func projectlessEventIncluded() {
        let calendar = makeTodayCalendar()
        let today = makeTodayDate(calendar: calendar)
        let project = makeProject(id: testID(1), title: "Projekt")

        let result = BoardTodayAggregator.aggregate(
            input: BoardTodayAggregationInput(
                projects: [project],
                tasks: [],
                events: [
                    makeEvent(id: testID(2), title: "Frei", projectID: nil, start: today, end: today, isAllDay: true),
                ]
            ),
            referenceDay: today,
            calendar: calendar
        )

        #expect(result.eventsToday.count == 1)
        #expect(result.eventsToday[0].projectTitle == nil)
    }
}

private func makeTodayCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
    return calendar
}

private func makeTodayDate(calendar: Calendar) -> Date {
    calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 9, day: 16))!
}

private func testID(_ value: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", value))!
}

private func makeProject(id: UUID, title: String, isArchived: Bool = false) -> ProjectValue {
    ProjectValue(
        id: id,
        title: title,
        details: nil,
        sortOrder: 1,
        isArchived: isArchived,
        createdAt: .distantPast,
        modifiedAt: .distantPast
    )
}

private func makeTask(
    id: UUID,
    title: String,
    projectID: UUID,
    dueAt: Date?,
    priority: TaskPriority,
    completedAt: Date? = nil
) -> WorkspaceTaskValue {
    WorkspaceTaskValue(
        id: id,
        title: title,
        details: nil,
        priority: priority,
        dueAt: dueAt,
        completedAt: completedAt,
        sortOrder: 1,
        createdAt: .distantPast,
        modifiedAt: .distantPast,
        projectID: projectID,
        columnID: nil
    )
}

private func makeEvent(
    id: UUID,
    title: String,
    projectID: UUID?,
    start: Date,
    end: Date,
    isAllDay: Bool = false,
    recurrence: String? = nil
) -> CalendarEventValue {
    CalendarEventValue(
        id: id,
        title: title,
        details: nil,
        startsAt: start,
        endsAt: end,
        isAllDay: isAllDay,
        recurrenceValue: recurrence,
        createdAt: start,
        modifiedAt: start,
        projectID: projectID
    )
}
