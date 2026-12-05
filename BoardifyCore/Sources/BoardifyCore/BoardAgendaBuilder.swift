import Foundation

public enum BoardAgendaRelativeDay: Equatable, Sendable {
    case today
    case tomorrow
    case other
}

/// One occurrence as listed on one local day of the agenda.
public struct BoardAgendaEntry: Equatable, Sendable, Identifiable {
    public let occurrence: BoardEventOccurrence
    /// 1-based position of this day within the occurrence ("Tag n von m").
    public let dayIndex: Int
    public let dayCount: Int
    public let day: Date

    public var isMultiDay: Bool { dayCount > 1 }

    public var id: String {
        "\(occurrence.eventID.uuidString)|\(occurrence.startsAt.timeIntervalSinceReferenceDate)|\(day.timeIntervalSinceReferenceDate)"
    }

    public init(occurrence: BoardEventOccurrence, dayIndex: Int, dayCount: Int, day: Date) {
        self.occurrence = occurrence
        self.dayIndex = dayIndex
        self.dayCount = dayCount
        self.day = day
    }
}

public struct BoardAgendaDay: Equatable, Sendable, Identifiable {
    public let day: Date
    public let relative: BoardAgendaRelativeDay
    public let entries: [BoardAgendaEntry]
    /// The open tasks due on this day, most important first.
    public let tasks: [WorkspaceTaskValue]

    public var id: Date { day }

    public init(
        day: Date,
        relative: BoardAgendaRelativeDay,
        entries: [BoardAgendaEntry],
        tasks: [WorkspaceTaskValue] = []
    ) {
        self.day = day
        self.relative = relative
        self.entries = entries
        self.tasks = tasks
    }
}

/// Pure month agenda: expands series inside the month and lists every
/// occurrence on each local day it covers (multi-day spans appear on each day).
public enum BoardAgendaBuilder {
    public static func monthWindow(containing date: Date, calendar: Calendar) -> BoardRecurrenceWindow? {
        guard let month = calendar.dateInterval(of: .month, for: date) else { return nil }
        return BoardRecurrenceWindow(start: month.start, endExclusive: month.end)
    }

    public static func build(
        events: [CalendarEventValue],
        month: Date,
        today: Date,
        calendar: Calendar
    ) -> [BoardAgendaDay] {
        guard let window = monthWindow(containing: month, calendar: calendar) else { return [] }
        return build(events: events, window: window, today: today, calendar: calendar)
    }

    /// The agenda of any span of whole days, such as a week or the weeks a month grid shows.
    public static func build(
        events: [CalendarEventValue],
        window: BoardRecurrenceWindow,
        today: Date,
        calendar: Calendar
    ) -> [BoardAgendaDay] {
        var entriesByDay: [Date: [BoardAgendaEntry]] = [:]
        for event in events {
            let occurrences = BoardRecurrenceExpander.expand(event: event, window: window, calendar: calendar)
            for occurrence in occurrences {
                let days = coveredDays(of: occurrence, calendar: calendar)
                for (offset, day) in days.enumerated()
                where day >= window.start && day < window.endExclusive {
                    entriesByDay[day, default: []].append(BoardAgendaEntry(
                        occurrence: occurrence,
                        dayIndex: offset + 1,
                        dayCount: days.count,
                        day: day
                    ))
                }
            }
        }

        return entriesByDay.keys.sorted().map { day in
            BoardAgendaDay(
                day: day,
                relative: relativeDay(day, today: today, calendar: calendar),
                entries: (entriesByDay[day] ?? []).sorted(by: isOrderedBefore)
            )
        }
    }

    /// Adds the open tasks due inside `window` to the days of an agenda. A day that only has
    /// tasks gets its own entry; done tasks and tasks without a date stay out.
    public static func days(
        _ days: [BoardAgendaDay],
        addingDueTasks tasks: [WorkspaceTaskValue],
        window: BoardRecurrenceWindow,
        today: Date,
        calendar: Calendar
    ) -> [BoardAgendaDay] {
        var tasksByDay: [Date: [WorkspaceTaskValue]] = [:]
        for task in tasks where task.completedAt == nil {
            guard let dueAt = task.dueAt else { continue }
            let day = calendar.startOfDay(for: dueAt)
            if day >= window.start, day < window.endExclusive {
                tasksByDay[day, default: []].append(task)
            }
        }
        guard tasksByDay.isEmpty == false else { return days }

        let entriesByDay = Dictionary(days.map { ($0.day, $0.entries) }, uniquingKeysWith: { first, _ in first })
        return Set(entriesByDay.keys).union(tasksByDay.keys).sorted().map { day in
            BoardAgendaDay(
                day: day,
                relative: relativeDay(day, today: today, calendar: calendar),
                entries: entriesByDay[day] ?? [],
                tasks: (tasksByDay[day] ?? []).sorted(by: isOrderedBefore)
            )
        }
    }

    private static func relativeDay(_ day: Date, today: Date, calendar: Calendar) -> BoardAgendaRelativeDay {
        let todayStart = calendar.startOfDay(for: today)
        if day == todayStart {
            return .today
        }
        if day == calendar.date(byAdding: .day, value: 1, to: todayStart) {
            return .tomorrow
        }
        return .other
    }

    /// As in Today: the most important task first, then by title.
    private static func isOrderedBefore(_ lhs: WorkspaceTaskValue, _ rhs: WorkspaceTaskValue) -> Bool {
        if lhs.priority.sortRank != rhs.priority.sortRank {
            return lhs.priority.sortRank > rhs.priority.sortRank
        }
        let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
        if titleOrder != .orderedSame {
            return titleOrder == .orderedAscending
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    /// The entry for one occurrence on one local day (e.g. for Today rows), with its
    /// "Tag n von m" position. Days outside the occurrence clamp to the nearest end.
    public static func entry(for occurrence: BoardEventOccurrence, on day: Date, calendar: Calendar) -> BoardAgendaEntry {
        let dayStart = calendar.startOfDay(for: day)
        let days = coveredDays(of: occurrence, calendar: calendar)
        let index = days.firstIndex(of: dayStart) ?? (dayStart < (days.first ?? dayStart) ? 0 : max(0, days.count - 1))
        return BoardAgendaEntry(occurrence: occurrence, dayIndex: index + 1, dayCount: max(1, days.count), day: dayStart)
    }

    /// Local days an occurrence covers. Timed spans ending exactly at midnight do not
    /// reach the next day; stored ranges that end before they start count as one day.
    static func coveredDays(of occurrence: BoardEventOccurrence, calendar: Calendar) -> [Date] {
        let firstDay = calendar.startOfDay(for: occurrence.startsAt)
        let lastDay: Date
        if occurrence.isAllDay {
            lastDay = max(firstDay, calendar.startOfDay(for: occurrence.endsAt))
        } else if occurrence.endsAt > occurrence.startsAt {
            let endDay = calendar.startOfDay(for: occurrence.endsAt)
            if endDay == occurrence.endsAt, let previous = calendar.date(byAdding: .day, value: -1, to: endDay) {
                lastDay = max(firstDay, previous)
            } else {
                lastDay = endDay
            }
        } else {
            lastDay = firstDay
        }

        var days: [Date] = []
        var cursor = firstDay
        while cursor <= lastDay {
            days.append(cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return days
    }

    private static func isOrderedBefore(_ lhs: BoardAgendaEntry, _ rhs: BoardAgendaEntry) -> Bool {
        let left = lhs.occurrence
        let right = rhs.occurrence
        if left.isAllDay != right.isAllDay {
            return left.isAllDay
        }
        if left.startsAt != right.startsAt {
            return left.startsAt < right.startsAt
        }
        let titleOrder = left.title.localizedStandardCompare(right.title)
        if titleOrder != .orderedSame {
            return titleOrder == .orderedAscending
        }
        return left.eventID.uuidString < right.eventID.uuidString
    }
}
