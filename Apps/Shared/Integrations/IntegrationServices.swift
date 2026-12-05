import AppIntents
import BoardifyCore
import Foundation
import UserNotifications
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// What Siri and Shortcuts use in the app process. Registered once in `App.init()`; when the
/// workspace could not be opened, every action refuses with a message.
@MainActor
final class IntegrationServices {
    let navigator: IntegrationNavigator
    /// The daily digest of this device; `nil` when the workspace could not be opened.
    let digest: DailyDigestController?
    #if os(macOS)
    /// The quick capture of the menu bar; `nil` when the workspace could not be opened.
    let quickCapture: QuickCaptureModel?
    #endif
    private let composition: M2AppleProfileLiveComposition?
    private let notificationRouter: NotificationRouter
    private var activationObserver: (any NSObjectProtocol)?
    private var timeObservers: [any NSObjectProtocol] = []

    init(composition: M2AppleProfileLiveComposition?) {
        self.composition = composition
        let navigator = composition.map(IntegrationNavigator.live) ?? IntegrationNavigator { nil }
        self.navigator = navigator
        notificationRouter = NotificationRouter(navigator: navigator)
        let digest = composition.map { composition in
            let store = UserDefaultsDailyDigestSettingsStore()
            let center = UserNotificationsDigestCenter()
            return DailyDigestController(
                store: store,
                scheduler: composition.makeDailyDigestScheduler(settings: store, center: center),
                center: center
            )
        }
        self.digest = digest
        #if os(macOS)
        quickCapture = composition.map { composition in
            let model = composition.makeQuickCaptureModel()
            model.onCaptured = { due in
                // Like Siri: the permission is asked at the next activation, in context.
                if due != .none {
                    digest?.dueDateWasSet(fromApp: false)
                }
            }
            return model
        }
        #endif
    }

    /// Keeps Spotlight and the phrases that name a project current: at launch and after
    /// workspace changes. An unfinished sign-out was cleaned up before, in the composition.
    func start() {
        // Before launch ends, so a tapped digest that started the app is not lost.
        UNUserNotificationCenter.current().delegate = notificationRouter
        guard let composition else { return }
        let feed = composition.profileSession.changeFeed
        // Each follower only needs to know that something changed, not every single save.
        digest?.start(events: feed.events(bufferingPolicy: .bufferingNewest(1)))
        observeActivation()
        let spotlight = composition.makeSpotlightCoordinator(indexer: CoreSpotlightIndexer())
        let spotlightEvents = feed.events(bufferingPolicy: .bufferingNewest(1))
        Task { @MainActor in
            await spotlight.refresh(forceRebuild: false)
            await spotlight.run(events: spotlightEvents)
        }
        let events = feed.events(bufferingPolicy: .bufferingNewest(1))
        BoardifyShortcuts.updateAppShortcutParameters()
        Task { @MainActor in
            var updatedRevision = feed.revision
            for await _ in events {
                try? await Task.sleep(for: .seconds(2))
                guard Task.isCancelled == false else { return }
                // Changes that arrived during the pause are covered by one update.
                guard feed.revision != updatedRevision else { continue }
                updatedRevision = feed.revision
                BoardifyShortcuts.updateAppShortcutParameters()
            }
        }
    }

    /// The app coming to the front, once for all windows: a question held back after Siri is
    /// asked now, and a permission changed in the system settings takes effect. On the Mac the
    /// scene phase stays active while another app is in front, so it cannot tell.
    private func observeActivation() {
        guard let digest else { return }
        #if os(iOS)
        let name = UIApplication.didBecomeActiveNotification
        #else
        let name = NSApplication.didBecomeActiveNotification
        #endif
        activationObserver = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                digest.appDidBecomeActive()
            }
        }
        // A new time zone or a new day while the app keeps running plans the days again;
        // changes while it is in the background are planned at the next activation.
        timeObservers = [Notification.Name.NSSystemTimeZoneDidChange, .NSCalendarDayChanged].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    digest.timeDidChange()
                }
            }
        }
    }

    // MARK: Lookups

    func projects(withIDs ids: [String]) async throws(IntegrationIntentError) -> [ProjectEntity] {
        let catalog = try requireComposition().integrationCatalog
        do throws(IntegrationLookupError) {
            return try await catalog.projects(withIDs: ids).map(ProjectEntity.init)
        } catch {
            throw .lookup(error)
        }
    }

    func suggestedProjects() async throws(IntegrationIntentError) -> [ProjectEntity] {
        let catalog = try requireComposition().integrationCatalog
        do throws(IntegrationLookupError) {
            return try await catalog.suggestedProjects().map(ProjectEntity.init)
        } catch {
            throw .lookup(error)
        }
    }

    func projects(matching text: String) async throws(IntegrationIntentError) -> [ProjectEntity] {
        let catalog = try requireComposition().integrationCatalog
        do throws(IntegrationLookupError) {
            return try await catalog.projects(matching: text).map(ProjectEntity.init)
        } catch {
            throw .lookup(error)
        }
    }

    func tasks(withIDs ids: [String]) async throws(IntegrationIntentError) -> [TaskEntity] {
        let catalog = try requireComposition().integrationCatalog
        do throws(IntegrationLookupError) {
            return try await catalog.tasks(withIDs: ids).map(TaskEntity.init)
        } catch {
            throw .lookup(error)
        }
    }

    func suggestedTasks() async throws(IntegrationIntentError) -> [TaskEntity] {
        let catalog = try requireComposition().integrationCatalog
        do throws(IntegrationLookupError) {
            return try await catalog.suggestedTasks().map(TaskEntity.init)
        } catch {
            throw .lookup(error)
        }
    }

    func tasks(matching text: String) async throws(IntegrationIntentError) -> [TaskEntity] {
        let catalog = try requireComposition().integrationCatalog
        do throws(IntegrationLookupError) {
            return try await catalog.tasks(matching: text).map(TaskEntity.init)
        } catch {
            throw .lookup(error)
        }
    }

    func notes(withIDs ids: [String]) async throws(IntegrationIntentError) -> [NoteEntity] {
        let catalog = try requireComposition().integrationCatalog
        do throws(IntegrationLookupError) {
            return try await catalog.notes(withIDs: ids).map(NoteEntity.init)
        } catch {
            throw .lookup(error)
        }
    }

    func suggestedNotes() async throws(IntegrationIntentError) -> [NoteEntity] {
        let catalog = try requireComposition().integrationCatalog
        do throws(IntegrationLookupError) {
            return try await catalog.suggestedNotes().map(NoteEntity.init)
        } catch {
            throw .lookup(error)
        }
    }

    func notes(matching text: String) async throws(IntegrationIntentError) -> [NoteEntity] {
        let catalog = try requireComposition().integrationCatalog
        do throws(IntegrationLookupError) {
            return try await catalog.notes(matching: text).map(NoteEntity.init)
        } catch {
            throw .lookup(error)
        }
    }

    // MARK: Actions

    func addTask(
        title: String,
        project: ProjectEntity?,
        due: TaskDueOption,
        priority: TaskPriorityOption
    ) async throws(IntegrationIntentError) -> TaskCaptureResult {
        let composition = try requireComposition()
        let projectID: ScopedEntityID?
        if let project {
            guard let id = ScopedEntityID(project.id) else { throw .command(.notFound) }
            projectID = id
        } else {
            projectID = nil
        }
        let result: TaskCaptureResult
        do throws(IntegrationCommandError) {
            result = try await composition.integrationCommands.addTask(
                title: title,
                project: projectID,
                due: due.captureDue,
                priority: priority.taskPriority
            )
        } catch {
            throw .command(error)
        }
        // Siri may leave before the snapshot's usual pause is over.
        await TodayWidgetUpdates.publishNow(composition: composition)
        if due != .none {
            // Outside the app the permission is asked at the next activation, in context.
            digest?.dueDateWasSet(fromApp: false)
        }
        return result
    }

    func completeTask(_ task: TaskEntity) async throws(IntegrationIntentError) -> IntegrationCompletion {
        let composition = try requireComposition()
        guard let id = ScopedEntityID(task.id) else { throw .command(.notFound) }
        let outcome: IntegrationCompletion
        do throws(IntegrationCommandError) {
            outcome = try await composition.integrationCommands.completeTask(id)
        } catch {
            throw .command(error)
        }
        // The completion already published the snapshot; the widget still has to reload it.
        TodayWidgetUpdates.reloadWidget()
        return outcome
    }

    func open(_ target: IntegrationTarget) async {
        await navigator.open(target)
    }

    private func requireComposition() throws(IntegrationIntentError) -> M2AppleProfileLiveComposition {
        guard let composition else { throw .unavailable }
        return composition
    }
}

/// Every failure has its own message with the next step; Siri and Shortcuts show it.
enum IntegrationIntentError: Error, CustomLocalizedStringResourceConvertible {
    case unavailable
    case lookup(IntegrationLookupError)
    case command(IntegrationCommandError)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .unavailable:
            "Starboard konnte dein Profil nicht öffnen. Öffne Starboard und versuche es erneut."
        case let .lookup(error):
            switch error {
            case let .refused(refusal):
                Self.message(for: refusal)
            case .unreadable:
                "Starboard konnte deine Daten gerade nicht lesen. Versuche es erneut."
            }
        case let .command(error):
            switch error {
            case let .refused(refusal):
                Self.message(for: refusal)
            case .notFound:
                "Nicht gefunden. Vielleicht wurde es gelöscht oder gehört zum anderen Profil."
            case .noProject:
                "Lege zuerst in Starboard ein Projekt an."
            case .noOpenColumn:
                "Das Projekt hat keine offene Spalte. Lege in Starboard eine Spalte ohne Erledigt-Rolle an."
            case .emptyTitle:
                "Der Titel darf nicht leer sein."
            case .titleTooLong:
                "Der Titel ist zu lang."
            case .notWritable:
                "Starboard kann gerade nichts ändern, etwa während der Kopie ins Apple-Profil. Versuche es später erneut."
            case .failed:
                "Die Änderung konnte nicht gespeichert werden. Bitte versuche es erneut."
            }
        }
    }

    private static func message(for refusal: IntegrationGateRefusal) -> LocalizedStringResource {
        switch refusal {
        case .identityCheckPending:
            "Starboard prüft noch dein Apple-Profil. Versuche es gleich noch einmal."
        case .iCloudUnavailable:
            "iCloud ist gerade nicht erreichbar. Versuche es erneut, sobald das Gerät online ist."
        case .iCloudMissing:
            "Auf diesem Gerät ist kein iCloud-Konto verfügbar. Melde dich in den Einstellungen bei iCloud an, um das Apple-Profil zu nutzen."
        case .signInRequired:
            "Melde dich in Starboard mit Apple an, um das Apple-Profil zu nutzen."
        case .appleWorkspaceNotReady:
            "Das Apple-Profil ist noch nicht bereit. Öffne Starboard und versuche es erneut."
        }
    }
}
