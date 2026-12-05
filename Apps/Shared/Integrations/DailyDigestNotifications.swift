import BoardifyCore
import Foundation
import Observation
import OSLog
import UserNotifications

/// Plans the digest as local notifications with counts only, never task titles (M6 decision 3).
/// The texts are written when planning, in the language the device uses then.
@MainActor
final class UserNotificationsDigestCenter: DailyDigestNotificationCenter {
    nonisolated static let destinationKey = "destination"
    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "DailyDigest")

    private let center = UNUserNotificationCenter.current()

    func currentPermission() async -> NotificationPermission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined:
            .notDetermined
        case .denied:
            .denied
        case .authorized, .provisional, .ephemeral:
            .allowed
        @unknown default:
            .denied
        }
    }

    func requestPermission() async -> NotificationPermission {
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            Self.logger.error("Notification permission request failed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
        }
        return await currentPermission()
    }

    func pendingDigestIdentifiers() async -> [String] {
        await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(DailyDigestPlanner.identifierPrefix) }
    }

    func removePending(_ identifiers: [String]) {
        guard identifiers.isEmpty == false else { return }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func schedule(_ entries: [DailyDigestEntry]) async throws {
        let calendar = Calendar.current
        for entry in entries {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Heute")
            content.body = Self.body(dueCount: entry.dueCount, overdueCount: entry.overdueCount)
            content.threadIdentifier = "boardify.digest"
            if let destination = BoardifyLink.today.url?.absoluteString {
                content.userInfo = [Self.destinationKey: destination]
            }
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: entry.fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try await center.add(UNNotificationRequest(identifier: entry.identifier, content: content, trigger: trigger))
        }
    }

    /// „Heute fällig: 3 Aufgaben · 1 überfällig“: two separate facts, each with its own plural.
    static func body(dueCount: Int, overdueCount: Int) -> String {
        let due = String(localized: "Heute fällig: \(dueCount) Aufgaben", comment: "Daily digest: number of open tasks due today.")
        let overdue = String(localized: "\(overdueCount) überfällig", comment: "Daily digest, after the tasks due today: number of overdue tasks.")
        if dueCount == 0 {
            return String(localized: "\(overdueCount) Aufgaben überfällig", comment: "Daily digest when nothing is due today: number of overdue tasks.")
        }
        return overdueCount == 0 ? due : "\(due) · \(overdue)"
    }
}

/// After sign-out no digest of the Apple profile may stay planned or visible. Boardify posts no
/// other notifications, and the local digest is planned again right after the switch.
struct DigestNotificationCleaner: AppleWorkspaceArtifactCleaning {
    func removeAppleArtifacts() throws {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }
}

/// A tapped digest opens its destination, checked like a widget link: Today.
///
/// On the main actor: Swift calls the system's completion handler of these async methods on the
/// thread they finish on, and UIKit ends the app when a tapped notification completes off the
/// main thread (iOS 27.2).
@MainActor
final class NotificationRouter: NSObject, @MainActor UNUserNotificationCenterDelegate {
    private let navigator: IntegrationNavigator

    init(navigator: IntegrationNavigator) {
        self.navigator = navigator
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let text = response.notification.request.content.userInfo[UserNotificationsDigestCenter.destinationKey] as? String
        let link = text.flatMap(URL.init(string:)).map(BoardifyLink.init(url:)) ?? .today
        await navigator.open(link.target)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}

/// The digest settings of this device for the profile surface, and the hooks that plan again.
@MainActor
@Observable
final class DailyDigestController {
    private var settings: DailyDigestSettings
    private(set) var permission: NotificationPermission = .notDetermined

    @ObservationIgnored private let store: any DailyDigestSettingsStoring
    @ObservationIgnored private let scheduler: DailyDigestScheduler
    @ObservationIgnored private let center: any DailyDigestNotificationCenter

    init(store: any DailyDigestSettingsStoring, scheduler: DailyDigestScheduler, center: any DailyDigestNotificationCenter) {
        self.store = store
        self.scheduler = scheduler
        self.center = center
        settings = store.settings
    }

    /// The switch in the profile surface. Turning it on before any due date was set asks for the
    /// permission then.
    var isEnabled: Bool {
        get { settings.isEnabled }
        set {
            settings.isEnabled = newValue
            store.settings = settings
            Task {
                if newValue, permission == .notDetermined {
                    await scheduler.askForPermission()
                } else {
                    await scheduler.reschedule()
                }
                await refreshPermission()
            }
        }
    }

    /// The time as a date today, for the time picker; only hour and minute are kept.
    var time: Date {
        get {
            Calendar.current.date(bySettingHour: settings.time.hour, minute: settings.time.minute, second: 0, of: .now) ?? .now
        }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            settings.time = DailyDigestTime(
                hour: parts.hour ?? DailyDigestTime.standard.hour,
                minute: parts.minute ?? DailyDigestTime.standard.minute
            )
            store.settings = settings
            Task { await scheduler.reschedule() }
        }
    }

    func start(events: AsyncStream<WorkspaceChangeEvent>) {
        Task {
            await refreshPermission()
            await scheduler.reschedule()
            await scheduler.run(events: events)
        }
    }

    func refreshPermission() async {
        permission = await center.currentPermission()
    }

    func dueDateWasSet(fromApp: Bool) {
        Task {
            await scheduler.dueDateWasSet(fromApp: fromApp)
            await refreshPermission()
        }
    }

    func appDidBecomeActive() {
        Task {
            await scheduler.appDidBecomeActive()
            await refreshPermission()
        }
    }

    func timeDidChange() {
        Task { await scheduler.reschedule() }
    }
}
