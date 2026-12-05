import Foundation
import OSLog

/// The time of day the digest arrives; 9:00 unless changed on this device.
public struct DailyDigestTime: Codable, Equatable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    public static let standard = DailyDigestTime(hour: 9, minute: 0)
}

/// One planned digest: when it arrives and the counts as of planning.
public struct DailyDigestEntry: Equatable, Sendable {
    public let identifier: String
    public let fireDate: Date
    public let dueCount: Int
    public let overdueCount: Int
}

/// Plans one digest per day for two weeks, leaving out days with nothing due or overdue.
/// A day counts the open tasks due that day and those due before it.
public enum DailyDigestPlanner {
    public static let dayCount = 14
    public static let identifierPrefix = "boardify.digest."

    public static func plan(
        tasks: [WorkspaceTaskValue],
        scope: WorkspaceScope,
        time: DailyDigestTime,
        now: Date,
        calendar: Calendar
    ) -> [DailyDigestEntry] {
        let dueDays = tasks
            .filter { $0.completedAt == nil }
            .compactMap(\.dueAt)
            .map { calendar.startOfDay(for: $0) }
        let today = calendar.startOfDay(for: now)
        let firstDay: Date
        if let todaysTime = fireDate(on: today, time: time, calendar: calendar), todaysTime > now {
            firstDay = today
        } else {
            firstDay = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        }
        return (0..<dayCount).compactMap { offset -> DailyDigestEntry? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: firstDay),
                  let fire = fireDate(on: day, time: time, calendar: calendar)
            else {
                return nil
            }
            let dueCount = dueDays.filter { $0 == day }.count
            let overdueCount = dueDays.filter { $0 < day }.count
            guard dueCount > 0 || overdueCount > 0 else { return nil }
            return DailyDigestEntry(
                identifier: identifier(for: day, scope: scope, calendar: calendar),
                fireDate: fire,
                dueCount: dueCount,
                overdueCount: overdueCount
            )
        }
    }

    private static func fireDate(on day: Date, time: DailyDigestTime, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day)
    }

    /// `boardify.digest.<scope>.<yyyy-MM-dd>`: one per workspace and day.
    private static func identifier(for day: Date, scope: WorkspaceScope, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        let date = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "\(identifierPrefix)\(scope.stringValue).\(date)"
    }
}

public struct DailyDigestSettings: Equatable, Sendable {
    /// The switch in the profile surface; the digest also needs the permission.
    public var isEnabled: Bool
    public var time: DailyDigestTime

    public init(isEnabled: Bool = true, time: DailyDigestTime = .standard) {
        self.isEnabled = isEnabled
        self.time = time
    }
}

/// This device's digest settings; they belong to the device, not to a profile.
@MainActor
public protocol DailyDigestSettingsStoring: AnyObject {
    var settings: DailyDigestSettings { get set }
    /// The first due date came from Siri or the menu bar; ask at the next activation.
    var permissionPromptPending: Bool { get set }
}

@MainActor
public final class MemoryDailyDigestSettingsStore: DailyDigestSettingsStoring {
    public var settings: DailyDigestSettings
    public var permissionPromptPending: Bool

    public init(settings: DailyDigestSettings = DailyDigestSettings(), permissionPromptPending: Bool = false) {
        self.settings = settings
        self.permissionPromptPending = permissionPromptPending
    }
}

@MainActor
public final class UserDefaultsDailyDigestSettingsStore: DailyDigestSettingsStoring {
    private enum Key {
        static let enabled = "boardify.digest.enabled"
        static let hour = "boardify.digest.hour"
        static let minute = "boardify.digest.minute"
        static let promptPending = "boardify.digest.permissionPromptPending"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var settings: DailyDigestSettings {
        get {
            let standard = DailyDigestTime.standard
            return DailyDigestSettings(
                isEnabled: defaults.object(forKey: Key.enabled) as? Bool ?? true,
                time: DailyDigestTime(
                    hour: defaults.object(forKey: Key.hour) as? Int ?? standard.hour,
                    minute: defaults.object(forKey: Key.minute) as? Int ?? standard.minute
                )
            )
        }
        set {
            defaults.set(newValue.isEnabled, forKey: Key.enabled)
            defaults.set(newValue.time.hour, forKey: Key.hour)
            defaults.set(newValue.time.minute, forKey: Key.minute)
        }
    }

    public var permissionPromptPending: Bool {
        get { defaults.bool(forKey: Key.promptPending) }
        set { defaults.set(newValue, forKey: Key.promptPending) }
    }
}

public enum NotificationPermission: Equatable, Sendable {
    case notDetermined
    case allowed
    case denied
}

/// Local notifications; the app implements it with UserNotifications and writes the texts.
@MainActor
public protocol DailyDigestNotificationCenter: AnyObject {
    func currentPermission() async -> NotificationPermission
    func requestPermission() async -> NotificationPermission
    func pendingDigestIdentifiers() async -> [String]
    func removePending(_ identifiers: [String])
    func schedule(_ entries: [DailyDigestEntry]) async throws
}

/// Keeps this device's digests planned for the workspace the integration gate allows, and asks
/// for the permission when the first due date is set: in the app right away, after Siri or the
/// menu bar at the next activation. While the gate refuses, planned digests stay as they are.
@MainActor
public final class DailyDigestScheduler {
    /// Changes arriving within this pause are planned together.
    public static let coalescingInterval = Duration.seconds(2)
    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "DailyDigest")

    private let session: ProfileSession
    private let gate: IntegrationWorkspaceGate
    private let settings: any DailyDigestSettingsStoring
    private let center: any DailyDigestNotificationCenter
    private let now: @MainActor () -> Date
    private let calendar: Calendar
    private let loadTasks: @MainActor () throws -> [WorkspaceTaskValue]

    public init(
        session: ProfileSession,
        gate: IntegrationWorkspaceGate,
        settings: any DailyDigestSettingsStoring,
        center: any DailyDigestNotificationCenter,
        now: @escaping @MainActor () -> Date = Date.init,
        // Follows a changed time zone while the app keeps running.
        calendar: Calendar = .autoupdatingCurrent,
        loadTasks: (@MainActor () throws -> [WorkspaceTaskValue])? = nil
    ) {
        self.session = session
        self.gate = gate
        self.settings = settings
        self.center = center
        self.now = now
        self.calendar = calendar
        self.loadTasks = loadTasks ?? { try session.repositories.board.fetchAllTasks() }
    }

    public func reschedule() async {
        let scope: WorkspaceScope
        do throws(IntegrationGateRefusal) {
            scope = try await gate.readyScope()
        } catch {
            return
        }
        guard session.activeScope == scope else { return }
        let planned = await center.pendingDigestIdentifiers()
        guard settings.settings.isEnabled, await center.currentPermission() == .allowed else {
            center.removePending(planned)
            return
        }
        let entries: [DailyDigestEntry]
        do {
            entries = DailyDigestPlanner.plan(
                tasks: try loadTasks(),
                scope: scope,
                time: settings.settings.time,
                now: now(),
                calendar: calendar
            )
            // A digest for a day already planned replaces the planned one under the same
            // identifier; a failure here keeps what was planned.
            try await center.schedule(entries)
        } catch {
            Self.logger.error("Daily digest not planned: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            return
        }
        let wanted = Set(entries.map(\.identifier))
        center.removePending(planned.filter { wanted.contains($0) == false })
    }

    /// A due date was set: in the app the permission is asked right away, after Siri or the
    /// menu bar at the next activation, so the question never appears out of context.
    public func dueDateWasSet(fromApp: Bool) async {
        guard await center.currentPermission() == .notDetermined else { return }
        if fromApp {
            await askForPermission()
        } else {
            settings.permissionPromptPending = true
        }
    }

    public func appDidBecomeActive() async {
        if settings.permissionPromptPending {
            guard await center.currentPermission() != .notDetermined else {
                await askForPermission()
                return
            }
            // Answered elsewhere in the meantime, for example with the switch.
            settings.permissionPromptPending = false
        }
        await reschedule()
    }

    /// Asks the system, for example when the switch is turned on before any due date was set.
    public func askForPermission() async {
        settings.permissionPromptPending = false
        _ = await center.requestPermission()
        await reschedule()
    }

    /// Plans again after every reported change, once per pause, given a feed subscription that
    /// keeps only the newest event. Runs until the task is cancelled.
    public func run(
        events: AsyncStream<WorkspaceChangeEvent>,
        pause: @escaping @MainActor (Duration) async -> Void = { interval in try? await Task.sleep(for: interval) }
    ) async {
        for await _ in events {
            await pause(Self.coalescingInterval)
            guard Task.isCancelled == false else { return }
            await reschedule()
        }
    }
}
