import Foundation

public struct BoardTodayAggregationInput: Equatable, Sendable {
    public let projects: [ProjectValue]
    public let tasks: [WorkspaceTaskValue]
    public let events: [CalendarEventValue]

    public init(projects: [ProjectValue], tasks: [WorkspaceTaskValue], events: [CalendarEventValue]) {
        self.projects = projects
        self.tasks = tasks
        self.events = events
    }
}

public struct BoardTodayTaskItem: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let task: WorkspaceTaskValue
    public let projectTitle: String

    public init(task: WorkspaceTaskValue, projectTitle: String) {
        self.id = task.id
        self.task = task
        self.projectTitle = projectTitle
    }
}

public struct BoardTodayEventItem: Equatable, Sendable, Identifiable {
    public let id: String
    public let occurrence: BoardEventOccurrence
    public let projectTitle: String?

    public init(occurrence: BoardEventOccurrence, projectTitle: String?) {
        self.id = "\(occurrence.eventID.uuidString)-\(occurrence.startsAt.timeIntervalSince1970)"
        self.occurrence = occurrence
        self.projectTitle = projectTitle
    }
}

public struct BoardTodayAggregationResult: Equatable, Sendable {
    public let overdue: [BoardTodayTaskItem]
    public let eventsToday: [BoardTodayEventItem]
    public let dueToday: [BoardTodayTaskItem]

    public init(
        overdue: [BoardTodayTaskItem],
        eventsToday: [BoardTodayEventItem],
        dueToday: [BoardTodayTaskItem]
    ) {
        self.overdue = overdue
        self.eventsToday = eventsToday
        self.dueToday = dueToday
    }
}

public enum BoardTodayAggregator {
    public static func aggregate(
        input: BoardTodayAggregationInput,
        referenceDay: Date,
        calendar: Calendar
    ) -> BoardTodayAggregationResult {
        let todayStart = calendar.startOfDay(for: referenceDay)
        let activeProjects = Dictionary(
            uniqueKeysWithValues: input.projects
                .filter { $0.isArchived == false }
                .map { ($0.id, $0.title) }
        )

        let overdue = input.tasks
            .compactMap { task -> BoardTodayTaskItem? in
                guard task.completedAt == nil, let dueAt = task.dueAt, let projectID = task.projectID else {
                    return nil
                }
                guard let projectTitle = activeProjects[projectID], dueAt < todayStart else {
                    return nil
                }
                return BoardTodayTaskItem(task: task, projectTitle: projectTitle)
            }
            .sorted { lhs, rhs in
                compareOverdue(lhs, rhs)
            }

        let dueToday = input.tasks
            .compactMap { task -> BoardTodayTaskItem? in
                guard task.completedAt == nil, let dueAt = task.dueAt, let projectID = task.projectID else {
                    return nil
                }
                guard let projectTitle = activeProjects[projectID],
                      calendar.isDate(dueAt, inSameDayAs: todayStart) else {
                    return nil
                }
                return BoardTodayTaskItem(task: task, projectTitle: projectTitle)
            }
            .sorted { lhs, rhs in
                compareDueToday(lhs, rhs)
            }

        let nextDayStart = calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
        let dayWindow = BoardRecurrenceWindow(start: todayStart, endExclusive: nextDayStart)

        let eventsToday = input.events
            .filter { event in
                guard let projectID = event.projectID else { return true }
                return activeProjects[projectID] != nil
            }
            .flatMap { event in
                BoardRecurrenceExpander.expand(event: event, window: dayWindow, calendar: calendar)
            }
            .filter { occurrence in
                BoardRecurrenceExpander.overlapsLocalDay(occurrence: occurrence, day: todayStart, calendar: calendar)
            }
            .map { occurrence in
                let projectTitle = occurrence.projectID.flatMap { activeProjects[$0] }
                return BoardTodayEventItem(occurrence: occurrence, projectTitle: projectTitle)
            }
            .sorted { lhs, rhs in
                compareEventsToday(lhs, rhs)
            }

        return BoardTodayAggregationResult(
            overdue: overdue,
            eventsToday: eventsToday,
            dueToday: dueToday
        )
    }

    private static func compareOverdue(_ lhs: BoardTodayTaskItem, _ rhs: BoardTodayTaskItem) -> Bool {
        let leftDue = lhs.task.dueAt ?? .distantFuture
        let rightDue = rhs.task.dueAt ?? .distantFuture
        if leftDue != rightDue {
            return leftDue < rightDue
        }
        if lhs.task.priority.sortRank != rhs.task.priority.sortRank {
            return lhs.task.priority.sortRank > rhs.task.priority.sortRank
        }
        if lhs.projectTitle != rhs.projectTitle {
            return lhs.projectTitle.localizedStandardCompare(rhs.projectTitle) == .orderedAscending
        }
        if lhs.task.title != rhs.task.title {
            return lhs.task.title.localizedStandardCompare(rhs.task.title) == .orderedAscending
        }
        return lhs.task.id.uuidString < rhs.task.id.uuidString
    }

    private static func compareDueToday(_ lhs: BoardTodayTaskItem, _ rhs: BoardTodayTaskItem) -> Bool {
        if lhs.task.priority.sortRank != rhs.task.priority.sortRank {
            return lhs.task.priority.sortRank > rhs.task.priority.sortRank
        }
        if lhs.projectTitle != rhs.projectTitle {
            return lhs.projectTitle.localizedStandardCompare(rhs.projectTitle) == .orderedAscending
        }
        if lhs.task.title != rhs.task.title {
            return lhs.task.title.localizedStandardCompare(rhs.task.title) == .orderedAscending
        }
        return lhs.task.id.uuidString < rhs.task.id.uuidString
    }

    private static func compareEventsToday(_ lhs: BoardTodayEventItem, _ rhs: BoardTodayEventItem) -> Bool {
        if lhs.occurrence.isAllDay != rhs.occurrence.isAllDay {
            return lhs.occurrence.isAllDay && rhs.occurrence.isAllDay == false
        }
        if lhs.occurrence.startsAt != rhs.occurrence.startsAt {
            return lhs.occurrence.startsAt < rhs.occurrence.startsAt
        }
        if lhs.occurrence.title != rhs.occurrence.title {
            return lhs.occurrence.title.localizedStandardCompare(rhs.occurrence.title) == .orderedAscending
        }
        return lhs.occurrence.eventID.uuidString < rhs.occurrence.eventID.uuidString
    }
}

extension TaskPriority {
    var sortRank: Int {
        switch self {
        case .high:
            3
        case .medium:
            2
        case .low:
            1
        case .none:
            0
        }
    }
}
