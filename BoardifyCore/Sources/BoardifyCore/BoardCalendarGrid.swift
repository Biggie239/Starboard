import Foundation

/// How much the calendar shows above its list: one week or the whole month.
public enum BoardCalendarViewMode: String, Sendable, CaseIterable {
    case week
    case month
}

/// A short weekday as the calendar writes it: in capitals, without its dot.
public enum BoardCalendarWeekdayLabel {
    public static func capitals(_ symbol: String, locale: Locale) -> String {
        symbol.trimmingCharacters(in: .punctuationCharacters).uppercased(with: locale)
    }
}

/// One day in the calendar's grid: whether it belongs to the shown month, is today or is
/// selected, and how many events and due tasks it has.
public struct BoardCalendarGridDay: Equatable, Sendable, Identifiable {
    public let day: Date
    public let isInDisplayedMonth: Bool
    public let isToday: Bool
    public let isSelected: Bool
    public let eventCount: Int
    public let dueTaskCount: Int

    public var id: Date { day }
    public var hasItems: Bool { eventCount > 0 || dueTaskCount > 0 }

    public init(
        day: Date,
        isInDisplayedMonth: Bool,
        isToday: Bool,
        isSelected: Bool,
        eventCount: Int,
        dueTaskCount: Int
    ) {
        self.day = day
        self.isInDisplayedMonth = isInDisplayedMonth
        self.isToday = isToday
        self.isSelected = isSelected
        self.eventCount = eventCount
        self.dueTaskCount = dueTaskCount
    }
}

/// What the calendar shows at once: the grid's weeks and the days of its list.
public struct BoardCalendarPage: Equatable, Sendable {
    public let weeks: [[BoardCalendarGridDay]]
    public let days: [BoardAgendaDay]

    public init(weeks: [[BoardCalendarGridDay]], days: [BoardAgendaDay]) {
        self.weeks = weeks
        self.days = days
    }
}

/// Pure grid of whole weeks. The first weekday comes from the calendar, so the grid follows the
/// region: Monday first in Germany, Sunday first in the United States.
public enum BoardCalendarGrid {
    /// The seven days of the week that contains `day`.
    public static func weekWindow(containing day: Date, calendar: Calendar) -> BoardRecurrenceWindow? {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: day) else { return nil }
        return BoardRecurrenceWindow(start: week.start, endExclusive: week.end)
    }

    /// The whole weeks that cover the month of `date`, including the days of the neighbouring
    /// months that fill the first and the last week.
    public static func monthGridWindow(containing date: Date, calendar: Calendar) -> BoardRecurrenceWindow? {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let lastDay = calendar.date(byAdding: .day, value: -1, to: month.end),
              let firstWeek = calendar.dateInterval(of: .weekOfYear, for: month.start),
              let lastWeek = calendar.dateInterval(of: .weekOfYear, for: lastDay)
        else {
            return nil
        }
        return BoardRecurrenceWindow(start: firstWeek.start, endExclusive: lastWeek.end)
    }

    /// The days of `window` in rows of seven, with what `agenda` holds for each of them.
    public static func weeks(
        window: BoardRecurrenceWindow,
        displayedMonth: Date,
        today: Date,
        selectedDay: Date,
        agenda: [BoardAgendaDay],
        calendar: Calendar
    ) -> [[BoardCalendarGridDay]] {
        let agendaByDay = Dictionary(agenda.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        let todayStart = calendar.startOfDay(for: today)
        let selectedStart = calendar.startOfDay(for: selectedDay)

        var days: [BoardCalendarGridDay] = []
        var cursor = window.start
        while cursor < window.endExclusive {
            let agendaDay = agendaByDay[cursor]
            days.append(BoardCalendarGridDay(
                day: cursor,
                isInDisplayedMonth: calendar.isDate(cursor, equalTo: displayedMonth, toGranularity: .month),
                isToday: cursor == todayStart,
                isSelected: cursor == selectedStart,
                eventCount: agendaDay?.entries.count ?? 0,
                dueTaskCount: agendaDay?.tasks.count ?? 0
            ))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
    }
}

/// Whether the calendar grid stays above the agenda or is the agenda's first row and scrolls
/// with it (Design.md, Kalender). It stays above only while it leaves the list enough room,
/// decided by the space the surface has, not by the device.
public enum BoardCalendarGridPlacement {
    /// Below this height the grid always scrolls with the list (iPhone across, large text).
    public static let smallestHeightThatPins = 440.0
    /// The largest part of the height a pinned grid may take; the rest stays for the list.
    public static let largestGridShare = 0.55

    /// `gridHeight` is `nil` until the grid has been measured once. Until then the grid is the
    /// list's first row: taking it out of the list later leaves the list at its top, while
    /// putting it in later would push the list down and leave it scrolled.
    public static func pinsGrid(gridHeight: Double?, availableHeight: Double) -> Bool {
        guard availableHeight >= smallestHeightThatPins, let gridHeight else { return false }
        return gridHeight <= availableHeight * largestGridShare
    }
}
