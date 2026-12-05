import Darwin
import Foundation

/// What the Today widget may show: overdue and due tasks and the events of today and
/// tomorrow, never descriptions, notes, attachments or tags. The app writes it into the
/// shared App Group; the widget only reads it.
public struct TodaySnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 2
    public static let maximumItemsPerList = 20

    public var schemaVersion: Int
    /// `nil` for the neutral snapshot written while no workspace may be shown.
    public var scope: WorkspaceScope?
    public var generatedAt: Date
    /// The time zone its days were counted in; the widget keeps to them after travel.
    public var timeZoneIdentifier: String
    public var isWritable: Bool
    public var overdue: TodaySnapshotTaskList
    public var dueToday: TodaySnapshotTaskList
    public var dueTomorrow: TodaySnapshotTaskList
    public var eventsToday: TodaySnapshotEventList
    public var eventsTomorrow: TodaySnapshotEventList

    public init(
        schemaVersion: Int = currentVersion,
        scope: WorkspaceScope?,
        generatedAt: Date,
        timeZoneIdentifier: String,
        isWritable: Bool,
        overdue: TodaySnapshotTaskList,
        dueToday: TodaySnapshotTaskList,
        dueTomorrow: TodaySnapshotTaskList,
        eventsToday: TodaySnapshotEventList,
        eventsTomorrow: TodaySnapshotEventList
    ) {
        self.schemaVersion = schemaVersion
        self.scope = scope
        self.generatedAt = generatedAt
        self.timeZoneIdentifier = timeZoneIdentifier
        self.isWritable = isWritable
        self.overdue = overdue
        self.dueToday = dueToday
        self.dueTomorrow = dueTomorrow
        self.eventsToday = eventsToday
        self.eventsTomorrow = eventsTomorrow
    }

    /// Shown while no workspace may be read, for example while iCloud is unreachable.
    public static func notReady(at date: Date) -> TodaySnapshot {
        TodaySnapshot(
            scope: nil,
            generatedAt: date,
            timeZoneIdentifier: TimeZone.current.identifier,
            isWritable: false,
            overdue: .empty,
            dueToday: .empty,
            dueTomorrow: .empty,
            eventsToday: .empty,
            eventsTomorrow: .empty
        )
    }

    /// Whether `other` shows the same content on the same local day.
    func showsSameContent(as other: TodaySnapshot, calendar: Calendar) -> Bool {
        var aligned = other
        aligned.generatedAt = generatedAt
        return aligned == self && calendar.isDate(generatedAt, inSameDayAs: other.generatedAt)
    }
}

/// At most `TodaySnapshot.maximumItemsPerList` entries of a list, with the exact count of all.
public struct TodaySnapshotList<Item: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var items: [Item]
    public var totalCount: Int

    public init(items: [Item], totalCount: Int) {
        self.items = items
        self.totalCount = totalCount
    }

    public static var empty: Self {
        Self(items: [], totalCount: 0)
    }

    init<Source>(_ source: [Source], transform: (Source) -> Item) {
        self.init(
            items: source.prefix(TodaySnapshot.maximumItemsPerList).map(transform),
            totalCount: source.count
        )
    }
}

public typealias TodaySnapshotTaskList = TodaySnapshotList<TodaySnapshotTask>
public typealias TodaySnapshotEventList = TodaySnapshotList<TodaySnapshotEvent>

public struct TodaySnapshotTask: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let title: String
    public let projectTitle: String
    public let priority: TaskPriority
    public let dueDay: Date

    public init(id: UUID, title: String, projectTitle: String, priority: TaskPriority, dueDay: Date) {
        self.id = id
        self.title = title
        self.projectTitle = projectTitle
        self.priority = priority
        self.dueDay = dueDay
    }

    init(_ item: BoardTodayTaskItem) {
        self.init(
            id: item.task.id,
            title: item.task.title,
            projectTitle: item.projectTitle,
            priority: item.task.priority,
            dueDay: item.task.dueAt ?? .distantPast
        )
    }
}

public struct TodaySnapshotEvent: Codable, Equatable, Sendable, Identifiable {
    public let eventID: UUID
    public let title: String
    public let projectTitle: String?
    public let startsAt: Date
    public let endsAt: Date
    public let isAllDay: Bool

    /// One occurrence: a repeating event appears once per start.
    public var id: String {
        "\(eventID.uuidString)@\(startsAt.timeIntervalSinceReferenceDate)"
    }

    public init(eventID: UUID, title: String, projectTitle: String?, startsAt: Date, endsAt: Date, isAllDay: Bool) {
        self.eventID = eventID
        self.title = title
        self.projectTitle = projectTitle
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.isAllDay = isAllDay
    }

    init(_ item: BoardTodayEventItem) {
        self.init(
            eventID: item.occurrence.eventID,
            title: item.occurrence.title,
            projectTitle: item.projectTitle,
            startsAt: item.occurrence.startsAt,
            endsAt: item.occurrence.endsAt,
            isAllDay: item.occurrence.isAllDay
        )
    }
}

/// Builds the snapshot from the same aggregation as the Today view, for today and tomorrow.
public enum TodaySnapshotBuilder {
    public static func build(
        input: BoardTodayAggregationInput,
        scope: WorkspaceScope,
        isWritable: Bool,
        now: Date,
        calendar: Calendar
    ) -> TodaySnapshot {
        let today = BoardTodayAggregator.aggregate(input: input, referenceDay: now, calendar: calendar)
        let tomorrowDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let tomorrow = BoardTodayAggregator.aggregate(input: input, referenceDay: tomorrowDay, calendar: calendar)
        return TodaySnapshot(
            scope: scope,
            generatedAt: now,
            timeZoneIdentifier: calendar.timeZone.identifier,
            isWritable: isWritable,
            overdue: TodaySnapshotTaskList(today.overdue, transform: TodaySnapshotTask.init),
            dueToday: TodaySnapshotTaskList(today.dueToday, transform: TodaySnapshotTask.init),
            dueTomorrow: TodaySnapshotTaskList(tomorrow.dueToday, transform: TodaySnapshotTask.init),
            eventsToday: TodaySnapshotEventList(today.eventsToday, transform: TodaySnapshotEvent.init),
            eventsTomorrow: TodaySnapshotEventList(tomorrow.eventsToday, transform: TodaySnapshotEvent.init)
        )
    }
}

public enum TodaySnapshotStoreError: Error, Equatable, Sendable {
    case sharedContainerUnavailable
    case lockUnavailable(Int32)
    case lockFailed(Int32)
}

/// Reads and atomically replaces the snapshot file in the shared App Group container.
public struct TodaySnapshotStore: Sendable {
    public static let fileName = "BoardifyTodaySnapshot-v2.json"
    static let legacyFileNames = ["BoardifyWidgetSnapshot-v1.json"]

    public let rootDirectory: URL

    public init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory.standardizedFileURL
    }

    public static func shared(fileManager: FileManager = .default) throws -> TodaySnapshotStore {
        guard let rootDirectory = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: BuildInfo.appGroupIdentifier
        ) else {
            throw TodaySnapshotStoreError.sharedContainerUnavailable
        }
        return TodaySnapshotStore(rootDirectory: rootDirectory)
    }

    /// The current snapshot; `nil` when there is none or it has an unknown version.
    public func read() -> TodaySnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL),
              let snapshot = try? JSONDecoder().decode(TodaySnapshot.self, from: data),
              snapshot.schemaVersion == TodaySnapshot.currentVersion
        else {
            return nil
        }
        return snapshot
    }

    /// Replaces the snapshot in one step and removes files of older snapshot versions.
    public func write(_ snapshot: TodaySnapshot) throws {
        let data = try JSONEncoder().encode(snapshot)
        try withExclusiveLock {
            try data.write(to: snapshotURL, options: .atomic)
            for name in Self.legacyFileNames {
                try? FileManager.default.removeItem(at: rootDirectory.appendingPathComponent(name, isDirectory: false))
            }
        }
    }

    var snapshotURL: URL {
        rootDirectory.appendingPathComponent(Self.fileName, isDirectory: false)
    }

    private func withExclusiveLock(_ body: () throws -> Void) throws {
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        let lockPath = rootDirectory.appendingPathComponent(".BoardifyTodaySnapshot.lock", isDirectory: false).path
        let descriptor = open(lockPath, O_CREAT | O_RDWR, mode_t(S_IRUSR | S_IWUSR))
        guard descriptor >= 0 else {
            throw TodaySnapshotStoreError.lockUnavailable(errno)
        }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else {
            throw TodaySnapshotStoreError.lockFailed(errno)
        }
        defer { flock(descriptor, LOCK_UN) }
        try body()
    }
}

/// What one widget timeline entry shows.
public enum TodayWidgetState: Equatable, Sendable {
    /// No workspace may be shown; the widget asks to open Boardify.
    case notReady
    /// The snapshot is older than one day change; the widget asks to open Boardify.
    case stale
    case day(TodayWidgetDay)
}

public struct TodayWidgetDay: Equatable, Sendable {
    public let scope: WorkspaceScope
    public let isWritable: Bool
    public let overdue: [TodaySnapshotTask]
    public let overdueCount: Int
    public let dueToday: [TodaySnapshotTask]
    public let dueTodayCount: Int
    /// The day's events like the Today view lists them, at most the snapshot's list limit.
    public let events: [TodaySnapshotEvent]
    /// How many events the day has in all.
    public let eventCount: Int

    public init(
        scope: WorkspaceScope,
        isWritable: Bool,
        overdue: [TodaySnapshotTask],
        overdueCount: Int,
        dueToday: [TodaySnapshotTask],
        dueTodayCount: Int,
        events: [TodaySnapshotEvent],
        eventCount: Int
    ) {
        self.scope = scope
        self.isWritable = isWritable
        self.overdue = overdue
        self.overdueCount = overdueCount
        self.dueToday = dueToday
        self.dueTodayCount = dueTodayCount
        self.events = events
        self.eventCount = eventCount
    }

    /// The event with a time of day that has not ended at `date`: the running or the next one.
    public func nextTimedEvent(at date: Date) -> TodaySnapshotEvent? {
        events
            .filter { $0.isAllDay == false && $0.endsAt > date }
            .min { $0.startsAt < $1.startsAt }
    }

    /// What fits into `budget` rows. The sections take turns (overdue, due today, then
    /// events when shown), so a long overdue list does not crowd out today's work and tasks
    /// come first when there is room for little.
    public func rows(budget: Int, includesEvents: Bool) -> TodayWidgetRows {
        let eventLimit = includesEvents ? events.count : 0
        let eventTotal = includesEvents ? eventCount : 0
        var overdueTaken = 0
        var eventsTaken = 0
        var dueTaken = 0
        var remaining = max(budget, 0)
        while remaining > 0 {
            let before = remaining
            if overdueTaken < overdue.count, remaining > 0 {
                overdueTaken += 1
                remaining -= 1
            }
            if dueTaken < dueToday.count, remaining > 0 {
                dueTaken += 1
                remaining -= 1
            }
            if eventsTaken < eventLimit, remaining > 0 {
                eventsTaken += 1
                remaining -= 1
            }
            if remaining == before {
                break
            }
        }
        let hiddenTasks = overdueCount + dueTodayCount - overdueTaken - dueTaken
        let hiddenEvents = eventTotal - eventsTaken
        return TodayWidgetRows(
            overdue: Array(overdue.prefix(overdueTaken)),
            events: Array(events.prefix(eventsTaken)),
            dueToday: Array(dueToday.prefix(dueTaken)),
            hiddenCount: max(hiddenTasks + hiddenEvents, 0)
        )
    }
}

/// The part of a day one widget size shows.
public struct TodayWidgetRows: Equatable, Sendable {
    public let overdue: [TodaySnapshotTask]
    public let events: [TodaySnapshotEvent]
    public let dueToday: [TodaySnapshotTask]
    /// Tasks and shown-kind events of the day that did not fit.
    public let hiddenCount: Int

    public var isEmpty: Bool {
        overdue.isEmpty && events.isEmpty && dueToday.isEmpty
    }
}

public struct TodayWidgetEntryPlan: Equatable, Sendable {
    public let date: Date
    public let state: TodayWidgetState

    public init(date: Date, state: TodayWidgetState) {
        self.date = date
        self.state = state
    }
}

/// Plans the widget's entries from one snapshot: its day, the day after (tomorrow's tasks
/// become today's, today's open ones overdue), and a stale state after that. Within a day a
/// new entry starts whenever an event starts or ends, so the event shown stays current.
public enum TodayWidgetTimelinePlanner {
    public static func entries(
        for snapshot: TodaySnapshot?,
        now: Date,
        calendar: Calendar
    ) -> [TodayWidgetEntryPlan] {
        guard let snapshot, let scope = snapshot.scope else {
            return [TodayWidgetEntryPlan(date: now, state: .notReady)]
        }
        // Days turn over where the snapshot was made, so its lists stay true after travel.
        var calendar = calendar
        if let timeZone = TimeZone(identifier: snapshot.timeZoneIdentifier) {
            calendar.timeZone = timeZone
        }
        let snapshotDay = calendar.startOfDay(for: snapshot.generatedAt)
        let today = calendar.startOfDay(for: now)
        let daysLater = calendar.dateComponents([.day], from: snapshotDay, to: today).day ?? 0
        let firstMidnight = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        let secondMidnight = calendar.date(byAdding: .day, value: 2, to: today) ?? now

        switch daysLater {
        case ...0:
            return dayEntries(sameDay(snapshot, scope: scope), from: now, until: firstMidnight)
                + dayEntries(nextDay(snapshot, scope: scope), from: firstMidnight, until: secondMidnight)
                + [TodayWidgetEntryPlan(date: secondMidnight, state: .stale)]
        case 1:
            return dayEntries(nextDay(snapshot, scope: scope), from: now, until: firstMidnight)
                + [TodayWidgetEntryPlan(date: firstMidnight, state: .stale)]
        default:
            return [TodayWidgetEntryPlan(date: now, state: .stale)]
        }
    }

    /// One entry at `start` and one at every start and end of a timed event before `end`.
    private static func dayEntries(_ day: TodayWidgetDay, from start: Date, until end: Date) -> [TodayWidgetEntryPlan] {
        let changes = Set(day.events.filter { $0.isAllDay == false }.flatMap { [$0.startsAt, $0.endsAt] })
            .filter { $0 > start && $0 < end }
            .sorted()
        return ([start] + changes).map { TodayWidgetEntryPlan(date: $0, state: .day(day)) }
    }

    private static func sameDay(_ snapshot: TodaySnapshot, scope: WorkspaceScope) -> TodayWidgetDay {
        TodayWidgetDay(
            scope: scope,
            isWritable: snapshot.isWritable,
            overdue: snapshot.overdue.items,
            overdueCount: snapshot.overdue.totalCount,
            dueToday: snapshot.dueToday.items,
            dueTodayCount: snapshot.dueToday.totalCount,
            events: snapshot.eventsToday.items,
            eventCount: snapshot.eventsToday.totalCount
        )
    }

    private static func nextDay(_ snapshot: TodaySnapshot, scope: WorkspaceScope) -> TodayWidgetDay {
        TodayWidgetDay(
            scope: scope,
            isWritable: snapshot.isWritable,
            overdue: Array((snapshot.overdue.items + snapshot.dueToday.items).prefix(TodaySnapshot.maximumItemsPerList)),
            overdueCount: snapshot.overdue.totalCount + snapshot.dueToday.totalCount,
            dueToday: snapshot.dueTomorrow.items,
            dueTodayCount: snapshot.dueTomorrow.totalCount,
            events: snapshot.eventsTomorrow.items,
            eventCount: snapshot.eventsTomorrow.totalCount
        )
    }
}

extension TodaySnapshotStore: AppleWorkspaceArtifactCleaning {
    /// After sign-out no Apple content may stay visible in the widget.
    public func removeAppleArtifacts() throws {
        try write(.notReady(at: .now))
    }
}
