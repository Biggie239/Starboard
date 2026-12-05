import Foundation
import Testing
@testable import BoardifyCore

struct BoardRecurrenceExpanderTests {
    @Test("daily recurrence expands with preserved duration inside the window")
    func dailyPreservesTimedDuration() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "Europe/Berlin")
        let start = try #require(calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: 2026,
            month: 3,
            day: 10,
            hour: 9
        )))
        let end = start.addingTimeInterval(3_600)
        let event = makeEvent(start: start, end: end, recurrence: "daily")
        let window = makeWindow(
            calendar: calendar,
            start: start,
            end: try #require(calendar.date(byAdding: .day, value: 4, to: start))
        )

        let occurrences = BoardRecurrenceExpander.expand(event: event, window: window, calendar: calendar)

        #expect(occurrences.count == 4)
        #expect(occurrences.allSatisfy { $0.endsAt.timeIntervalSince($0.startsAt) == 3_600 })
        #expect(occurrences.map(\.startsAt) == [
            start,
            calendar.date(byAdding: .day, value: 1, to: start),
            calendar.date(byAdding: .day, value: 2, to: start),
            calendar.date(byAdding: .day, value: 3, to: start),
        ].compactMap { $0 })
    }

    @Test("weekly and monthly recurrence follow calendar units")
    func weeklyAndMonthlyExpansion() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "Europe/Berlin")
        let weeklyStart = try #require(calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: 2026,
            month: 1,
            day: 5,
            hour: 10
        )))
        let weeklyEvent = makeEvent(start: weeklyStart, end: weeklyStart.addingTimeInterval(1_800), recurrence: "weekly")
        let weeklyWindow = makeWindow(
            calendar: calendar,
            start: weeklyStart,
            end: try #require(calendar.date(byAdding: .day, value: 21, to: weeklyStart))
        )
        let weekly = BoardRecurrenceExpander.expand(
            event: weeklyEvent,
            window: weeklyWindow,
            calendar: calendar
        )
        #expect(weekly.map(\.startsAt) == [
            weeklyStart,
            calendar.date(byAdding: .weekOfYear, value: 1, to: weeklyStart),
            calendar.date(byAdding: .weekOfYear, value: 2, to: weeklyStart),
        ].compactMap { $0 })

        let monthlyStart = try #require(calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: 2026,
            month: 1,
            day: 15,
            hour: 8
        )))
        let monthlyEvent = makeEvent(start: monthlyStart, end: monthlyStart, recurrence: "monthly", isAllDay: true)
        let monthlyWindow = makeWindow(
            calendar: calendar,
            start: monthlyStart,
            end: try #require(calendar.date(from: DateComponents(
                timeZone: calendar.timeZone,
                year: 2026,
                month: 5,
                day: 1
            )))
        )
        let monthly = BoardRecurrenceExpander.expand(
            event: monthlyEvent,
            window: monthlyWindow,
            calendar: calendar
        )
        #expect(monthly.map(\.startsAt) == [
            monthlyStart,
            calendar.date(byAdding: .month, value: 1, to: monthlyStart),
            calendar.date(byAdding: .month, value: 2, to: monthlyStart),
            calendar.date(byAdding: .month, value: 3, to: monthlyStart),
        ].compactMap { $0 })
    }

    @Test("monthly recurrence on the 31st skips months without that day")
    func monthlyOn31stSkipsShortMonths() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "UTC")
        let start = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 1, day: 31)))
        let event = makeEvent(start: start, end: start, recurrence: "monthly", isAllDay: true)
        let window = makeWindow(
            calendar: calendar,
            start: start,
            end: try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2027, month: 1, day: 1)))
        )

        let occurrences = BoardRecurrenceExpander.expand(event: event, window: window, calendar: calendar)
        let months = occurrences.map { calendar.component(.month, from: $0.startsAt) }

        #expect(months == [1, 3, 5, 7, 8, 10, 12])
    }

    @Test("yearly recurrence on February 29 appears only in leap years")
    func yearlyOnLeapDaySkipsCommonYears() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "UTC")
        let start = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2024, month: 2, day: 29)))
        let event = makeEvent(start: start, end: start, recurrence: "yearly", isAllDay: true)

        let firstWindow = makeWindow(
            calendar: calendar,
            start: start,
            end: try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2025, month: 3, day: 1)))
        )
        let firstYears = BoardRecurrenceExpander.expand(event: event, window: firstWindow, calendar: calendar)
            .map { calendar.component(.year, from: $0.startsAt) }
        #expect(firstYears == [2024])

        let leapWindowStart = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2028, month: 2, day: 1)))
        let leapWindowEnd = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2028, month: 3, day: 15)))
        let leapYears = BoardRecurrenceExpander.expand(
            event: event,
            window: makeWindow(calendar: calendar, start: leapWindowStart, end: leapWindowEnd),
            calendar: calendar
        ).map { calendar.component(.year, from: $0.startsAt) }
        #expect(leapYears == [2028])
    }

    @Test("all-day recurrence preserves inclusive day span")
    func allDayPreservesInclusiveSpan() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "Europe/Berlin")
        let start = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 5, day: 1)))
        let end = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 5, day: 3)))
        let event = makeEvent(start: start, end: end, recurrence: "weekly", isAllDay: true)
        let window = makeWindow(
            calendar: calendar,
            start: start,
            end: try #require(calendar.date(byAdding: .day, value: 15, to: start))
        )

        let first = try #require(BoardRecurrenceExpander.expand(event: event, window: window, calendar: calendar).first)
        let secondStart = try #require(calendar.date(byAdding: .weekOfYear, value: 1, to: start))
        let secondEnd = try #require(calendar.date(byAdding: .weekOfYear, value: 1, to: end))

        #expect(first.startsAt == start)
        #expect(first.endsAt == end)
        #expect(BoardRecurrenceExpander.expand(event: event, window: window, calendar: calendar)[1].startsAt == secondStart)
        #expect(BoardRecurrenceExpander.expand(event: event, window: window, calendar: calendar)[1].endsAt == secondEnd)
    }

    @Test("no occurrences are emitted before the stored start")
    func noOccurrencesBeforeStart() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "UTC")
        let start = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 6, day: 10, hour: 12)))
        let event = makeEvent(start: start, end: start.addingTimeInterval(900), recurrence: "daily")
        let window = makeWindow(
            calendar: calendar,
            start: try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 6, day: 1))),
            end: try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 7, day: 1)))
        )

        let occurrences = BoardRecurrenceExpander.expand(event: event, window: window, calendar: calendar)
        #expect(occurrences.allSatisfy { $0.startsAt >= start })
        #expect(occurrences.first?.startsAt == start)
    }

    @Test("unknown recurrence yields at most the stored span")
    func unknownRecurrenceIsSingleOccurrence() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "UTC")
        let start = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 7, day: 1)))
        let event = makeEvent(start: start, end: start.addingTimeInterval(600), recurrence: "every-other-week")
        let window = makeWindow(
            calendar: calendar,
            start: start,
            end: try #require(calendar.date(byAdding: .day, value: 31, to: start))
        )

        let occurrences = BoardRecurrenceExpander.expand(event: event, window: window, calendar: calendar)
        #expect(occurrences.count == 1)
        #expect(occurrences[0].startsAt == start)
    }

    @Test("result list is deterministically capped by the window and occurrence limits")
    func resultCapIsDeterministic() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "UTC")
        let start = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 1, day: 1)))
        let event = makeEvent(start: start, end: start, recurrence: "daily", isAllDay: true)
        let window = makeWindow(
            calendar: calendar,
            start: start,
            end: try #require(calendar.date(byAdding: .day, value: 800, to: start))
        )

        let occurrences = BoardRecurrenceExpander.expand(event: event, window: window, calendar: calendar)
        #expect(occurrences.count == BoardRecurrenceExpander.maxWindowDays)
        #expect(occurrences == BoardRecurrenceExpander.expand(event: event, window: window, calendar: calendar))
        #expect(occurrences.first?.startsAt == start)
        #expect(occurrences.last?.startsAt == calendar.date(byAdding: .day, value: BoardRecurrenceExpander.maxWindowDays - 1, to: start))
    }

    @Test("expansion respects timezone and daylight saving boundaries")
    func dstAndTimezoneBoundaries() throws {
        let berlin = makeRecurrenceCalendar(timeZoneID: "Europe/Berlin")
        let newYork = makeRecurrenceCalendar(timeZoneID: "America/New_York")

        let springStart = try #require(berlin.date(from: DateComponents(
            timeZone: berlin.timeZone,
            year: 2026,
            month: 3,
            day: 28,
            hour: 10
        )))
        let springEvent = makeEvent(
            start: springStart,
            end: springStart.addingTimeInterval(3_600),
            recurrence: "daily"
        )
        let springWindow = makeWindow(
            calendar: berlin,
            start: springStart,
            end: try #require(berlin.date(byAdding: .day, value: 3, to: springStart))
        )
        let springOccurrences = BoardRecurrenceExpander.expand(
            event: springEvent,
            window: springWindow,
            calendar: berlin
        )
        #expect(springOccurrences.count == 3)
        #expect(springOccurrences[1].startsAt == berlin.date(byAdding: .day, value: 1, to: springStart))

        let nyStart = try #require(newYork.date(from: DateComponents(
            timeZone: newYork.timeZone,
            year: 2026,
            month: 3,
            day: 7
        )))
        let nyEvent = makeEvent(start: nyStart, end: nyStart, recurrence: "weekly", isAllDay: true)
        let nyWindow = makeWindow(
            calendar: newYork,
            start: nyStart,
            end: try #require(newYork.date(byAdding: .day, value: 22, to: nyStart))
        )
        let nyOccurrences = BoardRecurrenceExpander.expand(event: nyEvent, window: nyWindow, calendar: newYork)
        #expect(nyOccurrences.count == 4)
        #expect(nyOccurrences.map { newYork.component(.weekday, from: $0.startsAt) }.allSatisfy { $0 == 7 })
    }

    @Test("daily recurrence with an ancient anchor still reaches a near window")
    func dailySeekReachesDistantWindow() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "UTC")
        let start = try #require(calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: 1946,
            month: 9,
            day: 16,
            hour: 9
        )))
        let event = makeEvent(start: start, end: start.addingTimeInterval(1_800), recurrence: "daily")
        let windowStart = try #require(calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: 2026,
            month: 9,
            day: 16
        )))
        let windowEnd = try #require(calendar.date(byAdding: .day, value: 1, to: windowStart))
        let occurrences = BoardRecurrenceExpander.expand(
            event: event,
            window: makeWindow(calendar: calendar, start: windowStart, end: windowEnd),
            calendar: calendar
        )

        #expect(occurrences.count == 1)
        #expect(calendar.isDate(occurrences[0].startsAt, inSameDayAs: windowStart))
        #expect(calendar.component(.hour, from: occurrences[0].startsAt) == 9)
    }

    @Test("multi-day daily all-day occurrences that start before the window still overlap it")
    func multiDayDailySeekIncludesEarlierOverlappingStarts() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "UTC")
        let start = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 5, day: 1)))
        let end = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 5, day: 5)))
        let event = makeEvent(start: start, end: end, recurrence: "daily", isAllDay: true)
        let windowStart = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 5, day: 4)))
        let windowEnd = try #require(calendar.date(byAdding: .day, value: 1, to: windowStart))

        let occurrences = BoardRecurrenceExpander.expand(
            event: event,
            window: makeWindow(calendar: calendar, start: windowStart, end: windowEnd),
            calendar: calendar
        )

        #expect(occurrences.map(\.startsAt) == [
            start,
            calendar.date(byAdding: .day, value: 1, to: start),
            calendar.date(byAdding: .day, value: 2, to: start),
            calendar.date(byAdding: .day, value: 3, to: start),
        ].compactMap { $0 })
    }

    @Test("multi-day timed daily occurrences that start before the window still overlap it")
    func multiDayTimedDailySeekIncludesEarlierOverlappingStarts() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "UTC")
        let start = try #require(calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: 2026,
            month: 5,
            day: 1,
            hour: 12
        )))
        let end = start.addingTimeInterval(3 * 24 * 3_600)
        let event = makeEvent(start: start, end: end, recurrence: "daily")
        let windowStart = try #require(calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: 2026,
            month: 5,
            day: 4,
            hour: 0
        )))
        let windowEnd = try #require(calendar.date(byAdding: .day, value: 1, to: windowStart))

        let occurrences = BoardRecurrenceExpander.expand(
            event: event,
            window: makeWindow(calendar: calendar, start: windowStart, end: windowEnd),
            calendar: calendar
        )

        #expect(occurrences.map(\.startsAt) == [
            start,
            calendar.date(byAdding: .day, value: 1, to: start),
            calendar.date(byAdding: .day, value: 2, to: start),
            calendar.date(byAdding: .day, value: 3, to: start),
        ].compactMap { $0 })
    }

    @Test("multi-day monthly all-day occurrences that start before the window still overlap it")
    func multiDayMonthlySeekIncludesEarlierOverlappingStarts() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "UTC")
        let start = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 1, day: 10)))
        let spanEnd = try #require(calendar.date(byAdding: .day, value: 39, to: start))
        let event = makeEvent(start: start, end: spanEnd, recurrence: "monthly", isAllDay: true)
        let windowStart = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 2, day: 20)))
        let windowEnd = try #require(calendar.date(byAdding: .day, value: 1, to: windowStart))

        let occurrences = BoardRecurrenceExpander.expand(
            event: event,
            window: makeWindow(calendar: calendar, start: windowStart, end: windowEnd),
            calendar: calendar
        )

        let februaryStart = try #require(calendar.date(byAdding: .month, value: 1, to: start))
        #expect(occurrences.map(\.startsAt) == [februaryStart])
    }

    @Test("multi-day weekly all-day occurrences that start before the window still overlap it")
    func multiDayWeeklySeekIncludesEarlierOverlappingStarts() throws {
        let calendar = makeRecurrenceCalendar(timeZoneID: "UTC")
        let start = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 5, day: 4)))
        let end = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 5, day: 8)))
        let event = makeEvent(start: start, end: end, recurrence: "weekly", isAllDay: true)
        let windowStart = try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: 2026, month: 5, day: 14)))
        let windowEnd = try #require(calendar.date(byAdding: .day, value: 1, to: windowStart))

        let occurrences = BoardRecurrenceExpander.expand(
            event: event,
            window: makeWindow(calendar: calendar, start: windowStart, end: windowEnd),
            calendar: calendar
        )

        let weekTwo = try #require(calendar.date(byAdding: .weekOfYear, value: 1, to: start))
        #expect(occurrences.map(\.startsAt) == [weekTwo])
    }
}

private func makeRecurrenceCalendar(timeZoneID: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: timeZoneID) ?? .gmt
    return calendar
}

private func makeWindow(calendar: Calendar, start: Date, end: Date) -> BoardRecurrenceWindow {
    BoardRecurrenceWindow(start: start, endExclusive: end)
}

private func makeEvent(
    start: Date,
    end: Date,
    recurrence: String?,
    isAllDay: Bool = false
) -> CalendarEventValue {
    CalendarEventValue(
        id: UUID(),
        title: "Termin",
        details: nil,
        startsAt: start,
        endsAt: end,
        isAllDay: isAllDay,
        recurrenceValue: recurrence,
        createdAt: start,
        modifiedAt: start,
        projectID: UUID()
    )
}
