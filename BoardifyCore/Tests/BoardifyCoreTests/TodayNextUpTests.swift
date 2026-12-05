import Foundation
import Testing
@testable import BoardifyCore

struct TodayNextUpTests {
    private let calendar = makeNextUpCalendar()

    @Test("an event coming up today wins over tasks and shows the minutes until it starts")
    func upcomingEventWins() {
        let call = eventItem(id: 1, start: time(10, 0), end: time(10, 45))
        let sections = BoardTodayAggregationResult(overdue: [taskItem(id: 2)], eventsToday: [call], dueToday: [taskItem(id: 3)])

        let nextUp = TodayNextUp.resolve(in: sections, now: time(9, 20), calendar: calendar)

        #expect(nextUp == .event(call, .startsIn(minutes: 40)))
    }

    @Test("a running event shows the minutes until it ends")
    func runningEventShowsRemainingTime() {
        let call = eventItem(id: 1, start: time(9, 0), end: time(9, 45))
        let sections = BoardTodayAggregationResult(overdue: [], eventsToday: [call], dueToday: [])

        let nextUp = TodayNextUp.resolve(in: sections, now: time(9, 25), calendar: calendar)

        #expect(nextUp == .event(call, .endsIn(minutes: 20)))
    }

    @Test("an event that starts right now counts as running")
    func eventStartingNowIsRunning() {
        let call = eventItem(id: 1, start: time(9, 0), end: time(9, 30))
        let sections = BoardTodayAggregationResult(overdue: [], eventsToday: [call], dueToday: [])

        let nextUp = TodayNextUp.resolve(in: sections, now: time(9, 0), calendar: calendar)

        #expect(nextUp == .event(call, .endsIn(minutes: 30)))
    }

    @Test("the event that starts first wins, so a running event stays until it ends")
    func earliestStartWins() {
        let workshop = eventItem(id: 1, start: time(9, 0), end: time(11, 0))
        let call = eventItem(id: 2, start: time(9, 30), end: time(10, 0))
        let sections = BoardTodayAggregationResult(overdue: [], eventsToday: [workshop, call], dueToday: [])

        let nextUp = TodayNextUp.resolve(in: sections, now: time(9, 20), calendar: calendar)

        #expect(nextUp == .event(workshop, .endsIn(minutes: 100)))
    }

    @Test("half a minute before the start the card reads one minute, never zero")
    func neverZeroBeforeTheStart() {
        let call = eventItem(id: 1, start: time(10, 0), end: time(10, 30))
        let sections = BoardTodayAggregationResult(overdue: [], eventsToday: [call], dueToday: [])

        let halfMinuteBefore = time(9, 59).addingTimeInterval(30)
        let fortyAndAHalfBefore = time(9, 19).addingTimeInterval(30)

        #expect(TodayNextUp.resolve(in: sections, now: halfMinuteBefore, calendar: calendar) == .event(call, .startsIn(minutes: 1)))
        #expect(TodayNextUp.resolve(in: sections, now: fortyAndAHalfBefore, calendar: calendar) == .event(call, .startsIn(minutes: 41)))
    }

    @Test("the card turns to JETZT at the exact start, even when the start carries seconds")
    func phaseChangesAtTheExactStart() {
        let call = eventItem(id: 1, start: time(10, 0).addingTimeInterval(37), end: time(10, 45).addingTimeInterval(37))
        let sections = BoardTodayAggregationResult(overdue: [], eventsToday: [call], dueToday: [])

        let justBefore = time(10, 0).addingTimeInterval(36)
        let atStart = time(10, 0).addingTimeInterval(37)

        #expect(TodayNextUp.resolve(in: sections, now: justBefore, calendar: calendar) == .event(call, .startsIn(minutes: 1)))
        #expect(TodayNextUp.resolve(in: sections, now: atStart, calendar: calendar) == .event(call, .endsIn(minutes: 45)))
    }

    @Test("a running event stays on the card until its exact end")
    func eventLeavesAtTheExactEnd() {
        let call = eventItem(id: 1, start: time(10, 0).addingTimeInterval(37), end: time(10, 45).addingTimeInterval(37))
        let sections = BoardTodayAggregationResult(overdue: [], eventsToday: [call], dueToday: [])

        let justBefore = time(10, 45).addingTimeInterval(36)
        let atEnd = time(10, 45).addingTimeInterval(37)

        #expect(TodayNextUp.resolve(in: sections, now: justBefore, calendar: calendar) == .event(call, .endsIn(minutes: 1)))
        #expect(TodayNextUp.resolve(in: sections, now: atEnd, calendar: calendar) == nil)
    }

    @Test("the minutes shown follow the clock, whatever the seconds say")
    func minutesFollowTheClock() {
        let call = eventItem(id: 1, start: time(10, 0).addingTimeInterval(37), end: time(10, 45).addingTimeInterval(37))
        let sections = BoardTodayAggregationResult(overdue: [], eventsToday: [call], dueToday: [])

        let beforeStart = time(9, 20).addingTimeInterval(5)
        let whileRunning = time(10, 30).addingTimeInterval(50)

        #expect(TodayNextUp.resolve(in: sections, now: beforeStart, calendar: calendar) == .event(call, .startsIn(minutes: 40)))
        #expect(TodayNextUp.resolve(in: sections, now: whileRunning, calendar: calendar) == .event(call, .endsIn(minutes: 15)))
    }

    @Test("the card may change at the exact start and end of every timed event of today")
    func boundariesAreExactStartsAndEnds() {
        let call = eventItem(id: 1, start: time(10, 0).addingTimeInterval(37), end: time(10, 45).addingTimeInterval(37))
        let review = eventItem(id: 2, start: time(14, 0), end: time(15, 0))
        let backToBack = eventItem(id: 3, start: time(15, 0), end: time(15, 30))
        let holiday = eventItem(id: 4, start: calendar.startOfDay(for: time(9, 0)), end: time(23, 59), isAllDay: true)
        let sections = BoardTodayAggregationResult(overdue: [], eventsToday: [holiday, review, call, backToBack], dueToday: [])

        #expect(
            TodayNextUp.boundaries(in: sections) == [
                time(10, 0).addingTimeInterval(37), time(10, 45).addingTimeInterval(37),
                time(14, 0), time(15, 0), time(15, 30),
            ]
        )
    }

    @Test("the card refreshes every full minute and at each boundary, in order and without repeats")
    func refreshDatesMergeMinutesAndBoundaries() {
        let boundaries = [time(9, 0), time(10, 0).addingTimeInterval(37), time(10, 2), time(10, 45).addingTimeInterval(37)]
        let start = time(9, 59).addingTimeInterval(30)

        let dates = Array(TodayRefreshDates(from: start, boundaries: boundaries, calendar: calendar).prefix(6))

        #expect(dates == [start, time(10, 0), time(10, 0).addingTimeInterval(37), time(10, 1), time(10, 2), time(10, 3)])
    }

    @Test("all-day events, ended events and events from an earlier day never become next")
    func skipsEventsWithoutATimeToday() {
        let holiday = eventItem(id: 1, start: calendar.startOfDay(for: time(9, 0)), end: time(23, 59), isAllDay: true)
        let standup = eventItem(id: 2, start: time(8, 0), end: time(8, 15))
        let overnight = eventItem(
            id: 3,
            start: time(22, 0).addingTimeInterval(-24 * 60 * 60),
            end: time(10, 0)
        )
        let overdue = taskItem(id: 4)
        let sections = BoardTodayAggregationResult(overdue: [overdue], eventsToday: [holiday, overnight, standup], dueToday: [])

        let nextUp = TodayNextUp.resolve(in: sections, now: time(9, 20), calendar: calendar)

        #expect(nextUp == .task(overdue, isOverdue: true))
    }

    @Test("without an event the top overdue task comes first")
    func overdueTaskBeforeDueToday() {
        let oldest = taskItem(id: 1)
        let sections = BoardTodayAggregationResult(overdue: [oldest, taskItem(id: 2)], eventsToday: [], dueToday: [taskItem(id: 3)])

        let nextUp = TodayNextUp.resolve(in: sections, now: time(9, 20), calendar: calendar)

        #expect(nextUp == .task(oldest, isOverdue: true))
    }

    @Test("without an event or an overdue task the top task due today is next")
    func dueTodayWhenNothingIsOverdue() {
        let first = taskItem(id: 1)
        let sections = BoardTodayAggregationResult(overdue: [], eventsToday: [], dueToday: [first, taskItem(id: 2)])

        let nextUp = TodayNextUp.resolve(in: sections, now: time(9, 20), calendar: calendar)

        #expect(nextUp == .task(first, isOverdue: false))
    }

    @Test("with nothing open there is no card")
    func nothingOpen() {
        let standup = eventItem(id: 1, start: time(8, 0), end: time(8, 15))
        let sections = BoardTodayAggregationResult(overdue: [], eventsToday: [standup], dueToday: [])

        #expect(TodayNextUp.resolve(in: sections, now: time(9, 20), calendar: calendar) == nil)
    }

    @Test("overdue days count local days, also across the switch to winter time")
    func daysOverdue() {
        let day = date(2026, 10, 26)
        #expect(taskItem(id: 1, dueAt: date(2026, 10, 25)).daysOverdue(on: day, calendar: calendar) == 1)
        #expect(taskItem(id: 2, dueAt: date(2026, 10, 24)).daysOverdue(on: day, calendar: calendar) == 2)
        #expect(taskItem(id: 3, dueAt: date(2026, 10, 1)).daysOverdue(on: day, calendar: calendar) == 25)
        #expect(taskItem(id: 4, dueAt: date(2026, 10, 26)).daysOverdue(on: day, calendar: calendar) == 0)
        #expect(taskItem(id: 5, dueAt: date(2026, 10, 27)).daysOverdue(on: day, calendar: calendar) == 0)
        #expect(taskItem(id: 6, dueAt: nil).daysOverdue(on: day, calendar: calendar) == 0)
    }

    // MARK: - Helpers

    private func time(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 9, day: 16, hour: hour, minute: minute))!
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: year, month: month, day: day))!
    }

    private func eventItem(id: Int, start: Date, end: Date, isAllDay: Bool = false) -> BoardTodayEventItem {
        BoardTodayEventItem(
            occurrence: BoardEventOccurrence(
                eventID: nextUpID(id),
                title: "Termin \(id)",
                details: nil,
                startsAt: start,
                endsAt: end,
                isAllDay: isAllDay,
                recurrenceValue: nil,
                projectID: nil
            ),
            projectTitle: nil
        )
    }

    private func taskItem(id: Int, dueAt: Date? = nil) -> BoardTodayTaskItem {
        BoardTodayTaskItem(
            task: WorkspaceTaskValue(
                id: nextUpID(id),
                title: "Aufgabe \(id)",
                details: nil,
                priority: .none,
                dueAt: dueAt,
                completedAt: nil,
                sortOrder: 1,
                createdAt: .distantPast,
                modifiedAt: .distantPast,
                projectID: nextUpID(100),
                columnID: nil
            ),
            projectTitle: "Projekt"
        )
    }
}

private func makeNextUpCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
    return calendar
}

private func nextUpID(_ value: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", value))!
}
