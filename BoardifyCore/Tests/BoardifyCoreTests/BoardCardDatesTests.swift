import Foundation
import Testing
@testable import BoardifyCore

struct BoardCardDatesTests {
    private let calendar = makeCardCalendar()

    @Test("a task due on an earlier day is overdue by whole days")
    func overdueCountsWholeDays() throws {
        let now = try date(2026, 9, 28, 0, 5)

        #expect(BoardCardDue(dueAt: try date(2026, 9, 27), now: now, calendar: calendar) == .overdue(days: 1))
        #expect(BoardCardDue(dueAt: try date(2026, 9, 25), now: now, calendar: calendar) == .overdue(days: 3))
    }

    @Test("today and tomorrow are named, later days show their date")
    func todayTomorrowAndLaterDays() throws {
        let now = try date(2026, 9, 28, 23, 59)
        let later = try date(2026, 10, 3)

        #expect(BoardCardDue(dueAt: try date(2026, 9, 28), now: now, calendar: calendar) == .today)
        #expect(BoardCardDue(dueAt: try date(2026, 9, 29), now: now, calendar: calendar) == .tomorrow)
        #expect(BoardCardDue(dueAt: later, now: now, calendar: calendar) == .day(later, showsYear: false))
    }

    @Test("a date in another year shows its year")
    func otherYearShowsYear() throws {
        let now = try date(2026, 12, 30, 9, 0)
        let nextYear = try date(2027, 1, 5)

        #expect(BoardCardDue(dueAt: nextYear, now: now, calendar: calendar) == .day(nextYear, showsYear: true))
    }

    @Test("a task without a due date shows none")
    func noDueDate() throws {
        #expect(BoardCardDue(dueAt: nil, now: try date(2026, 9, 28, 9, 0), calendar: calendar) == nil)
    }

    @Test("days are counted on the calendar across a daylight saving change")
    func overdueAcrossDaylightSavingChange() throws {
        // Berlin starts summer time on 29 March and leaves it on 25 October 2026, so these two
        // days last 47 and 49 hours.
        #expect(BoardCardDue(dueAt: try date(2026, 3, 28), now: try date(2026, 3, 30, 9, 0), calendar: calendar) == .overdue(days: 2))
        #expect(BoardCardDue(dueAt: try date(2026, 10, 24), now: try date(2026, 10, 26, 9, 0), calendar: calendar) == .overdue(days: 2))
    }

    @Test("a task done today shows the time, yesterday its name, earlier its date")
    func completionDays() throws {
        let now = try date(2026, 9, 28, 0, 5)
        let thisMorning = try date(2026, 9, 28, 0, 1)
        let earlier = try date(2026, 9, 20, 17, 30)

        #expect(BoardCardCompletion(completedAt: thisMorning, now: now, calendar: calendar) == .today(thisMorning))
        #expect(BoardCardCompletion(completedAt: try date(2026, 9, 27, 23, 58), now: now, calendar: calendar) == .yesterday)
        #expect(BoardCardCompletion(completedAt: earlier, now: now, calendar: calendar) == .day(earlier, showsYear: false))
    }

    @Test("a completion in another year shows its year, and an open task shows none")
    func completionOtherYearAndOpenTask() throws {
        let now = try date(2027, 1, 2, 9, 0)
        let lastYear = try date(2026, 12, 20, 12, 0)

        #expect(BoardCardCompletion(completedAt: lastYear, now: now, calendar: calendar) == .day(lastYear, showsYear: true))
        #expect(BoardCardCompletion(completedAt: nil, now: now, calendar: calendar) == nil)
    }

    @Test("a completion stamped a little ahead by another device's clock still counts as today")
    func completionSlightlyAheadIsToday() throws {
        let now = try date(2026, 9, 28, 9, 0)
        let ahead = try date(2026, 9, 28, 9, 2)

        #expect(BoardCardCompletion(completedAt: ahead, now: now, calendar: calendar) == .today(ahead))
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: year, month: month, day: day, hour: hour, minute: minute)))
    }
}

private func makeCardCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
    return calendar
}
