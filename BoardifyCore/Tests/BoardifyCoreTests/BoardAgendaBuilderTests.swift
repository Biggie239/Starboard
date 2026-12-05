import Foundation
import Testing
@testable import BoardifyCore

struct BoardAgendaBuilderTests {
    @Test("month window spans the first local day of the month to the first day of the next")
    func monthWindowCoversLocalMonth() throws {
        let calendar = makeAgendaCalendar()
        let reference = try agendaDate(calendar, 2026, 2, 17, hour: 15)

        let window = try #require(BoardAgendaBuilder.monthWindow(containing: reference, calendar: calendar))

        #expect(window.start == (try agendaDate(calendar, 2026, 2, 1)))
        #expect(window.endExclusive == (try agendaDate(calendar, 2026, 3, 1)))
    }

    @Test("a single timed event appears once on its local day")
    func singleTimedEventAppearsOnItsDay() throws {
        let calendar = makeAgendaCalendar()
        let start = try agendaDate(calendar, 2026, 4, 14, hour: 9)
        let event = makeAgendaEvent(title: "Review", start: start, end: start.addingTimeInterval(3_600))

        let days = BoardAgendaBuilder.build(
            events: [event],
            month: start,
            today: try agendaDate(calendar, 2026, 4, 1),
            calendar: calendar
        )

        #expect(days.map(\.day) == [try agendaDate(calendar, 2026, 4, 14)])
        let entry = try #require(days.first?.entries.first)
        #expect(entry.occurrence.eventID == event.id)
        #expect(entry.dayIndex == 1)
        #expect(entry.dayCount == 1)
        #expect(entry.isMultiDay == false)
    }

    @Test("an all-day event over three days appears on each day with its position")
    func multiDayAllDayAppearsOnEachDay() throws {
        let calendar = makeAgendaCalendar()
        let event = makeAgendaEvent(
            title: "Messe",
            start: try agendaDate(calendar, 2026, 5, 8),
            end: try agendaDate(calendar, 2026, 5, 10),
            isAllDay: true
        )

        let days = BoardAgendaBuilder.build(
            events: [event],
            month: try agendaDate(calendar, 2026, 5, 1),
            today: try agendaDate(calendar, 2026, 1, 1),
            calendar: calendar
        )

        #expect(days.map(\.day) == [
            try agendaDate(calendar, 2026, 5, 8),
            try agendaDate(calendar, 2026, 5, 9),
            try agendaDate(calendar, 2026, 5, 10),
        ])
        #expect(days.map { $0.entries.first?.dayIndex } == [1, 2, 3])
        #expect(days.allSatisfy { $0.entries.first?.dayCount == 3 })
        #expect(days.allSatisfy { $0.entries.first?.isMultiDay == true })
    }

    @Test("an event crossing into the month only lists days inside the month")
    func crossMonthEventIsClippedToMonth() throws {
        let calendar = makeAgendaCalendar()
        let event = makeAgendaEvent(
            title: "Reise",
            start: try agendaDate(calendar, 2026, 3, 30),
            end: try agendaDate(calendar, 2026, 4, 2),
            isAllDay: true
        )

        let days = BoardAgendaBuilder.build(
            events: [event],
            month: try agendaDate(calendar, 2026, 4, 10),
            today: try agendaDate(calendar, 2026, 1, 1),
            calendar: calendar
        )

        #expect(days.map(\.day) == [
            try agendaDate(calendar, 2026, 4, 1),
            try agendaDate(calendar, 2026, 4, 2),
        ])
        #expect(days.map { $0.entries.first?.dayIndex } == [3, 4])
        #expect(days.allSatisfy { $0.entries.first?.dayCount == 4 })
    }

    @Test("a timed event ending exactly at midnight stays on one day")
    func timedEventEndingAtMidnightStaysOnOneDay() throws {
        let calendar = makeAgendaCalendar()
        let event = makeAgendaEvent(
            title: "Abend",
            start: try agendaDate(calendar, 2026, 6, 3, hour: 20),
            end: try agendaDate(calendar, 2026, 6, 4)
        )

        let days = BoardAgendaBuilder.build(
            events: [event],
            month: try agendaDate(calendar, 2026, 6, 1),
            today: try agendaDate(calendar, 2026, 1, 1),
            calendar: calendar
        )

        #expect(days.map(\.day) == [try agendaDate(calendar, 2026, 6, 3)])
        #expect(days.first?.entries.first?.dayCount == 1)
    }

    @Test("a timed event past midnight appears on both days")
    func timedEventPastMidnightSpansTwoDays() throws {
        let calendar = makeAgendaCalendar()
        let event = makeAgendaEvent(
            title: "Nachtschicht",
            start: try agendaDate(calendar, 2026, 6, 3, hour: 22),
            end: try agendaDate(calendar, 2026, 6, 4, hour: 2)
        )

        let days = BoardAgendaBuilder.build(
            events: [event],
            month: try agendaDate(calendar, 2026, 6, 1),
            today: try agendaDate(calendar, 2026, 1, 1),
            calendar: calendar
        )

        #expect(days.map(\.day) == [
            try agendaDate(calendar, 2026, 6, 3),
            try agendaDate(calendar, 2026, 6, 4),
        ])
        #expect(days.map { $0.entries.first?.dayIndex } == [1, 2])
    }

    @Test("an all-day span across the daylight-saving switch keeps whole local days")
    func allDaySpanAcrossDaylightSavingSwitch() throws {
        let calendar = makeAgendaCalendar()
        let event = makeAgendaEvent(
            title: "Wochenende",
            start: try agendaDate(calendar, 2026, 3, 28),
            end: try agendaDate(calendar, 2026, 3, 30),
            isAllDay: true
        )

        let days = BoardAgendaBuilder.build(
            events: [event],
            month: try agendaDate(calendar, 2026, 3, 1),
            today: try agendaDate(calendar, 2026, 1, 1),
            calendar: calendar
        )

        #expect(days.map(\.day) == [
            try agendaDate(calendar, 2026, 3, 28),
            try agendaDate(calendar, 2026, 3, 29),
            try agendaDate(calendar, 2026, 3, 30),
        ])
    }

    @Test("a weekly series lists every occurrence of the month")
    func weeklySeriesExpandsInMonth() throws {
        let calendar = makeAgendaCalendar()
        let start = try agendaDate(calendar, 2026, 1, 5, hour: 10)
        let event = makeAgendaEvent(
            title: "Jour fixe",
            start: start,
            end: start.addingTimeInterval(1_800),
            recurrence: "weekly"
        )

        let days = BoardAgendaBuilder.build(
            events: [event],
            month: try agendaDate(calendar, 2026, 2, 1),
            today: try agendaDate(calendar, 2026, 1, 1),
            calendar: calendar
        )

        #expect(days.map(\.day) == [
            try agendaDate(calendar, 2026, 2, 2),
            try agendaDate(calendar, 2026, 2, 9),
            try agendaDate(calendar, 2026, 2, 16),
            try agendaDate(calendar, 2026, 2, 23),
        ])
    }

    @Test("entries on a day sort all-day first, then start, title and id")
    func entriesSortDeterministically() throws {
        let calendar = makeAgendaCalendar()
        let day = try agendaDate(calendar, 2026, 7, 1)
        let late = makeAgendaEvent(
            title: "B spät",
            start: try agendaDate(calendar, 2026, 7, 1, hour: 15),
            end: try agendaDate(calendar, 2026, 7, 1, hour: 16)
        )
        let earlyB = makeAgendaEvent(
            title: "b früh",
            start: try agendaDate(calendar, 2026, 7, 1, hour: 9),
            end: try agendaDate(calendar, 2026, 7, 1, hour: 10)
        )
        let earlyA = makeAgendaEvent(
            title: "A früh",
            start: try agendaDate(calendar, 2026, 7, 1, hour: 9),
            end: try agendaDate(calendar, 2026, 7, 1, hour: 10)
        )
        let allDay = makeAgendaEvent(title: "Z ganztags", start: day, end: day, isAllDay: true)

        let days = BoardAgendaBuilder.build(
            events: [late, earlyB, allDay, earlyA],
            month: day,
            today: try agendaDate(calendar, 2026, 1, 1),
            calendar: calendar
        )

        #expect(days.first?.entries.map(\.occurrence.eventID) == [allDay.id, earlyA.id, earlyB.id, late.id])
    }

    @Test("days are marked relative to today and tomorrow")
    func relativeDayMarkers() throws {
        let calendar = makeAgendaCalendar()
        let today = try agendaDate(calendar, 2026, 8, 10, hour: 13)
        let events = [
            makeAgendaEvent(title: "Heute", start: try agendaDate(calendar, 2026, 8, 10), end: try agendaDate(calendar, 2026, 8, 10), isAllDay: true),
            makeAgendaEvent(title: "Morgen", start: try agendaDate(calendar, 2026, 8, 11), end: try agendaDate(calendar, 2026, 8, 11), isAllDay: true),
            makeAgendaEvent(title: "Später", start: try agendaDate(calendar, 2026, 8, 20), end: try agendaDate(calendar, 2026, 8, 20), isAllDay: true),
        ]

        let days = BoardAgendaBuilder.build(events: events, month: today, today: today, calendar: calendar)

        #expect(days.map(\.relative) == [.today, .tomorrow, .other])
    }

    @Test("a stored all-day range that ends before it starts is listed once on its start day")
    func invertedStoredRangeShowsOnce() throws {
        let calendar = makeAgendaCalendar()
        let event = makeAgendaEvent(
            title: "Kaputt",
            start: try agendaDate(calendar, 2026, 9, 12),
            end: try agendaDate(calendar, 2026, 9, 10),
            isAllDay: true
        )

        let days = BoardAgendaBuilder.build(
            events: [event],
            month: try agendaDate(calendar, 2026, 9, 1),
            today: try agendaDate(calendar, 2026, 1, 1),
            calendar: calendar
        )

        #expect(days.map(\.day) == [try agendaDate(calendar, 2026, 9, 12)])
        #expect(days.first?.entries.first?.dayCount == 1)
    }

    @Test("entry identifiers stay unique for each day of a multi-day occurrence")
    func entryIdentifiersAreUniquePerDay() throws {
        let calendar = makeAgendaCalendar()
        let event = makeAgendaEvent(
            title: "Messe",
            start: try agendaDate(calendar, 2026, 5, 8),
            end: try agendaDate(calendar, 2026, 5, 9),
            isAllDay: true
        )

        let days = BoardAgendaBuilder.build(
            events: [event],
            month: try agendaDate(calendar, 2026, 5, 1),
            today: try agendaDate(calendar, 2026, 1, 1),
            calendar: calendar
        )

        let ids = days.flatMap { $0.entries.map(\.id) }
        #expect(Set(ids).count == ids.count)
    }
}

extension BoardAgendaBuilderTests {
    @Test("a single-day entry for Today reports its position within a multi-day occurrence")
    func entryForDayReportsPosition() throws {
        let calendar = makeAgendaCalendar()
        let event = makeAgendaEvent(
            title: "Messe",
            start: try agendaDate(calendar, 2026, 5, 8),
            end: try agendaDate(calendar, 2026, 5, 10),
            isAllDay: true
        )
        let occurrence = try #require(BoardRecurrenceExpander.expand(
            event: event,
            window: BoardRecurrenceWindow(start: try agendaDate(calendar, 2026, 5, 9), endExclusive: try agendaDate(calendar, 2026, 5, 10)),
            calendar: calendar
        ).first)

        let entry = BoardAgendaBuilder.entry(for: occurrence, on: try agendaDate(calendar, 2026, 5, 9, hour: 15), calendar: calendar)

        #expect(entry.dayIndex == 2)
        #expect(entry.dayCount == 3)
        #expect(entry.day == (try agendaDate(calendar, 2026, 5, 9)))
    }
}

private func makeAgendaCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
    return calendar
}

private func agendaDate(
    _ calendar: Calendar,
    _ year: Int,
    _ month: Int,
    _ day: Int,
    hour: Int = 0
) throws -> Date {
    try #require(calendar.date(from: DateComponents(
        timeZone: calendar.timeZone,
        year: year,
        month: month,
        day: day,
        hour: hour
    )))
}

private func makeAgendaEvent(
    title: String,
    start: Date,
    end: Date,
    isAllDay: Bool = false,
    recurrence: String? = nil
) -> CalendarEventValue {
    CalendarEventValue(
        id: UUID(),
        title: title,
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
