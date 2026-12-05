import Foundation
import os

/// Half-open local window `[start, endExclusive)`.
public struct BoardRecurrenceWindow: Equatable, Sendable {
    public let start: Date
    public let endExclusive: Date

    public init(start: Date, endExclusive: Date) {
        self.start = start
        self.endExclusive = endExclusive
    }
}

public struct BoardEventOccurrence: Equatable, Sendable {
    public let eventID: UUID
    public let title: String
    public let details: String?
    public let startsAt: Date
    public let endsAt: Date
    public let isAllDay: Bool
    public let recurrenceValue: String?
    public let projectID: UUID?

    public init(
        eventID: UUID,
        title: String,
        details: String?,
        startsAt: Date,
        endsAt: Date,
        isAllDay: Bool,
        recurrenceValue: String?,
        projectID: UUID?
    ) {
        self.eventID = eventID
        self.title = title
        self.details = details
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.isAllDay = isAllDay
        self.recurrenceValue = recurrenceValue
        self.projectID = projectID
    }
}

public enum BoardRecurrenceExpander {
    public static let maxWindowDays = 366
    public static let maxOccurrenceCount = 500

    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "RecurrenceExpander")

    public static func expand(
        event: CalendarEventValue,
        window: BoardRecurrenceWindow,
        calendar: Calendar
    ) -> [BoardEventOccurrence] {
        let clampedWindow = clampWindow(window, calendar: calendar)
        let recurrence = BoardRecurrence.parse(event.recurrenceValue)

        let occurrences: [BoardEventOccurrence]
        switch recurrence {
        case .none, .unknown:
            occurrences = singleOccurrence(for: event)
                .filter { overlapsWindow($0, window: clampedWindow, calendar: calendar) }
        case .daily:
            occurrences = expandRepeating(
                event: event,
                window: clampedWindow,
                calendar: calendar,
                unit: .day
            )
        case .weekly:
            occurrences = expandRepeating(
                event: event,
                window: clampedWindow,
                calendar: calendar,
                unit: .weekOfYear
            )
        case .monthly:
            occurrences = expandRepeating(
                event: event,
                window: clampedWindow,
                calendar: calendar,
                unit: .month
            )
        case .yearly:
            occurrences = expandRepeating(
                event: event,
                window: clampedWindow,
                calendar: calendar,
                unit: .year
            )
        }

        return truncateIfNeeded(occurrences, calendar: calendar)
    }

    public static func overlapsLocalDay(
        occurrence: BoardEventOccurrence,
        day: Date,
        calendar: Calendar
    ) -> Bool {
        let dayStart = calendar.startOfDay(for: day)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
            return false
        }

        if occurrence.isAllDay {
            let firstDay = calendar.startOfDay(for: occurrence.startsAt)
            let lastDay = calendar.startOfDay(for: occurrence.endsAt)
            return dayStart >= firstDay && dayStart <= lastDay
        }

        let hasDuration = occurrence.endsAt > occurrence.startsAt
        if hasDuration {
            return occurrence.startsAt < dayEnd && occurrence.endsAt > dayStart
        }

        return occurrence.startsAt >= dayStart && occurrence.startsAt < dayEnd
    }

    private static func singleOccurrence(for event: CalendarEventValue) -> [BoardEventOccurrence] {
        [BoardEventOccurrence(
            eventID: event.id,
            title: event.title,
            details: event.details,
            startsAt: event.startsAt,
            endsAt: event.endsAt,
            isAllDay: event.isAllDay,
            recurrenceValue: event.recurrenceValue,
            projectID: event.projectID
        )]
    }

    private static func expandRepeating(
        event: CalendarEventValue,
        window: BoardRecurrenceWindow,
        calendar: Calendar,
        unit: Calendar.Component
    ) -> [BoardEventOccurrence] {
        let duration = eventDuration(for: event, calendar: calendar)
        let seekTarget = earliestOverlapStart(
            windowStart: window.start,
            duration: duration,
            calendar: calendar
        )
        var results: [BoardEventOccurrence] = []
        var index = max(0, estimatedUnitDistance(
            from: event.startsAt,
            to: seekTarget,
            unit: unit,
            calendar: calendar
        ))
        var iterations = 0
        let maxIterations = maxOccurrenceCount * 48
        var stillBeforeWindow = true

        while results.count < maxOccurrenceCount, iterations < maxIterations {
            iterations += 1
            guard let occurrenceStart = shiftedStart(
                from: event.startsAt,
                by: index,
                unit: unit,
                calendar: calendar
            ) else {
                index += 1
                continue
            }

            if occurrenceStart < event.startsAt {
                index += 1
                continue
            }

            if occurrenceStart >= window.endExclusive {
                break
            }

            if occurrenceStart >= window.start {
                stillBeforeWindow = false
            }

            let occurrenceEnd = endDate(from: occurrenceStart, duration: duration, calendar: calendar)
            let occurrence = BoardEventOccurrence(
                eventID: event.id,
                title: event.title,
                details: event.details,
                startsAt: occurrenceStart,
                endsAt: occurrenceEnd,
                isAllDay: event.isAllDay,
                recurrenceValue: event.recurrenceValue,
                projectID: event.projectID
            )
            if overlapsWindow(occurrence, window: window, calendar: calendar) {
                results.append(occurrence)
                stillBeforeWindow = false
            }
            index += 1
        }

        if iterations >= maxIterations, stillBeforeWindow, results.isEmpty {
            logger.error(
                "Recurrence seek failed before window start after \(maxIterations, privacy: .public) iterations."
            )
        }

        return results
    }

    /// Earliest occurrence start that can still overlap `windowStart` given the event duration.
    private static func earliestOverlapStart(
        windowStart: Date,
        duration: EventDuration,
        calendar: Calendar
    ) -> Date {
        if let spanDays = duration.allDaySpanDays {
            let daysBefore = max(0, spanDays - 1)
            return calendar.date(byAdding: .day, value: -daysBefore, to: windowStart) ?? windowStart
        }
        if let interval = duration.timedInterval, interval > 0 {
            return windowStart.addingTimeInterval(-interval)
        }
        return windowStart
    }

    private static func estimatedUnitDistance(
        from anchor: Date,
        to target: Date,
        unit: Calendar.Component,
        calendar: Calendar
    ) -> Int {
        guard target > anchor else { return 0 }
        let components = calendar.dateComponents([unit], from: anchor, to: target)
        switch unit {
        case .day:
            return max(0, components.day ?? 0)
        case .weekOfYear:
            return max(0, components.weekOfYear ?? 0)
        case .month:
            return max(0, components.month ?? 0)
        case .year:
            return max(0, components.year ?? 0)
        default:
            return 0
        }
    }

    private struct EventDuration: Equatable {
        let timedInterval: TimeInterval?
        let allDaySpanDays: Int?
    }

    private static func eventDuration(for event: CalendarEventValue, calendar: Calendar) -> EventDuration {
        if event.isAllDay {
            let startDay = calendar.startOfDay(for: event.startsAt)
            let endDay = calendar.startOfDay(for: event.endsAt)
            let dayCount = max(1, (calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0) + 1)
            return EventDuration(timedInterval: nil, allDaySpanDays: dayCount)
        }
        return EventDuration(timedInterval: event.endsAt.timeIntervalSince(event.startsAt), allDaySpanDays: nil)
    }

    private static func endDate(
        from start: Date,
        duration: EventDuration,
        calendar: Calendar
    ) -> Date {
        if let spanDays = duration.allDaySpanDays {
            let startDay = calendar.startOfDay(for: start)
            return calendar.date(byAdding: .day, value: spanDays - 1, to: startDay) ?? startDay
        }
        if let interval = duration.timedInterval {
            return start.addingTimeInterval(max(0, interval))
        }
        return start
    }

    private static func shiftedStart(
        from anchor: Date,
        by count: Int,
        unit: Calendar.Component,
        calendar: Calendar
    ) -> Date? {
        guard count >= 0 else { return nil }
        if count == 0 {
            return anchor
        }

        switch unit {
        case .day, .weekOfYear:
            return calendar.date(byAdding: unit, value: count, to: anchor)
        case .month, .year:
            guard let candidate = calendar.date(byAdding: unit, value: count, to: anchor) else {
                return nil
            }
            let anchorDay = calendar.component(.day, from: anchor)
            let candidateDay = calendar.component(.day, from: candidate)
            if unit == .month, anchorDay != candidateDay {
                return nil
            }
            if unit == .year {
                let anchorMonth = calendar.component(.month, from: anchor)
                let candidateMonth = calendar.component(.month, from: candidate)
                if anchorMonth != candidateMonth || anchorDay != candidateDay {
                    return nil
                }
            }
            return candidate
        default:
            return nil
        }
    }

    private static func clampWindow(_ window: BoardRecurrenceWindow, calendar: Calendar) -> BoardRecurrenceWindow {
        guard let maxEndExclusive = calendar.date(byAdding: .day, value: maxWindowDays, to: window.start) else {
            return window
        }
        if window.endExclusive <= maxEndExclusive {
            return window
        }
        logger.info("Recurrence window truncated to \(maxWindowDays, privacy: .public) days.")
        return BoardRecurrenceWindow(start: window.start, endExclusive: maxEndExclusive)
    }

    private static func overlapsWindow(
        _ occurrence: BoardEventOccurrence,
        window: BoardRecurrenceWindow,
        calendar: Calendar
    ) -> Bool {
        if occurrence.isAllDay {
            let firstDay = calendar.startOfDay(for: occurrence.startsAt)
            let lastDay = calendar.startOfDay(for: occurrence.endsAt)
            let windowStartDay = calendar.startOfDay(for: window.start)
            let windowEndDay = calendar.startOfDay(for: window.endExclusive)
            return firstDay < windowEndDay && lastDay >= windowStartDay
        }

        let hasDuration = occurrence.endsAt > occurrence.startsAt
        if hasDuration {
            return occurrence.startsAt < window.endExclusive && occurrence.endsAt > window.start
        }

        return occurrence.startsAt >= window.start && occurrence.startsAt < window.endExclusive
    }

    private static func truncateIfNeeded(
        _ occurrences: [BoardEventOccurrence],
        calendar: Calendar
    ) -> [BoardEventOccurrence] {
        guard occurrences.count > maxOccurrenceCount else { return occurrences }
        logger.info("Recurrence expansion truncated to \(maxOccurrenceCount, privacy: .public) occurrences.")
        return Array(
            occurrences
                .sorted { lhs, rhs in
                    if lhs.startsAt == rhs.startsAt {
                        if lhs.eventID == rhs.eventID {
                            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                        }
                        return lhs.eventID.uuidString < rhs.eventID.uuidString
                    }
                    return lhs.startsAt < rhs.startsAt
                }
                .prefix(maxOccurrenceCount)
        )
    }
}
