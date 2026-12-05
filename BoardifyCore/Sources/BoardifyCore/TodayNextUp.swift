import Foundation

/// What the signal card "Als Nächstes" at the top of Today shows (Design.md, decision of
/// 28.09.2026): the event of today that runs now or starts next; without one the task at the
/// top of Overdue, then the one at the top of Due today. With nothing open there is no card.
public enum TodayNextUp: Equatable, Sendable {
    case event(BoardTodayEventItem, TodayEventTiming)
    case task(BoardTodayTaskItem, isOverdue: Bool)

    /// Only timed events that start today count, so an all-day event or one carried over from
    /// yesterday never covers the rest of the day. The event that starts first wins, which keeps
    /// a running event on the card until it ends. Start and end count to the second; only the
    /// minutes shown are rounded (`TodayEventTiming`).
    public static func resolve(
        in sections: BoardTodayAggregationResult,
        now: Date,
        calendar: Calendar
    ) -> TodayNextUp? {
        let event = sections.eventsToday
            .filter { item in
                let occurrence = item.occurrence
                return occurrence.isAllDay == false
                    && occurrence.endsAt > now
                    && calendar.isDate(occurrence.startsAt, inSameDayAs: now)
            }
            .min { $0.occurrence.startsAt < $1.occurrence.startsAt }
        if let event {
            let occurrence = event.occurrence
            let timing: TodayEventTiming = occurrence.startsAt > now
                ? .startsIn(minutes: clockMinutes(from: now, to: occurrence.startsAt, calendar: calendar))
                : .endsIn(minutes: clockMinutes(from: now, to: occurrence.endsAt, calendar: calendar))
            return .event(event, timing)
        }
        if let overdue = sections.overdue.first {
            return .task(overdue, isOverdue: true)
        }
        if let dueToday = sections.dueToday.first {
            return .task(dueToday, isOverdue: false)
        }
        return nil
    }

    /// The exact moments at which the card can change by itself: the start and the end of every
    /// timed event of today, sorted and without repeats.
    public static func boundaries(in sections: BoardTodayAggregationResult) -> [Date] {
        let moments = sections.eventsToday
            .filter { $0.occurrence.isAllDay == false }
            .flatMap { [$0.occurrence.startsAt, $0.occurrence.endsAt] }
        return Set(moments).sorted()
    }

    /// Whole minutes between the two times as the clock shows them: at 9:20 an event at 10:00 is
    /// 40 minutes away, whatever the seconds say. Never less than one while the moment is ahead.
    private static func clockMinutes(from now: Date, to moment: Date, calendar: Calendar) -> Int {
        let minutes = calendar.dateComponents(
            [.minute],
            from: startOfMinute(now, calendar: calendar),
            to: startOfMinute(moment, calendar: calendar)
        ).minute ?? 0
        return max(1, minutes)
    }

    private static func startOfMinute(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .minute, for: date)?.start ?? date
    }
}

/// The time left on the signal card in whole minutes on the clock, at least one.
public enum TodayEventTiming: Equatable, Sendable {
    case startsIn(minutes: Int)
    case endsIn(minutes: Int)
}

/// When the signal card refreshes from `start` on: `start` itself, then every full minute for the
/// time left and each boundary in between, so an event that starts or ends with seconds changes
/// the card on time. The sequence does not end.
public struct TodayRefreshDates: Sequence, IteratorProtocol, Sendable {
    private var upcoming: Date?
    private var boundaries: [Date]
    private let calendar: Calendar

    public init(from start: Date, boundaries: [Date], calendar: Calendar) {
        upcoming = start
        self.boundaries = boundaries.filter { $0 > start }.sorted()
        self.calendar = calendar
    }

    public mutating func next() -> Date? {
        guard let current = upcoming else { return nil }
        boundaries.removeAll { $0 <= current }
        let nextMinute = calendar.dateInterval(of: .minute, for: current)?.end ?? current.addingTimeInterval(60)
        if let boundary = boundaries.first, boundary < nextMinute {
            upcoming = boundary
        } else {
            upcoming = nextMinute
        }
        return current
    }
}

extension BoardTodayTaskItem {
    /// Whole local days past the due date, 1 for a task due yesterday; 0 when it is not overdue.
    public func daysOverdue(on day: Date, calendar: Calendar) -> Int {
        guard let dueAt = task.dueAt else { return 0 }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: dueAt),
            to: calendar.startOfDay(for: day)
        ).day ?? 0
        return max(0, days)
    }
}
