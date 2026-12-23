import Combine
import CoreData
import Foundation

/// Whether the workspace may be shown at launch. Only a saved Apple session can make the
/// first identity check switch to the Apple workspace; then the app waits for that check
/// or until the wait is over, so the local workspace does not flash up before the Apple
/// one replaces it. Without a saved session it starts at once.
public enum WorkspaceLaunchReadiness {
    public static func isReady(
        selection: ProfileSelection,
        hasStoredAppleSession: Bool,
        firstCheckSettled: Bool,
        waitExpired: Bool
    ) -> Bool {
        selection == .local || hasStoredAppleSession == false || firstCheckSettled || waitExpired
    }

    /// Whether an Apple session is saved on this device. A store that cannot be read
    /// counts as saved, so the identity check decides.
    public static func hasStoredAppleSession(in store: any AppleSessionStoring) -> Bool {
        do {
            return try store.loadSession() != nil
        } catch {
            return true
        }
    }
}

/// Signals from the CloudKit mirroring behind the Apple workspace.
public enum WorkspaceSyncEvents {
    /// Whether a CloudKit sync event reports a finished import of changes from iCloud,
    /// the moment to show changes made on other devices.
    public static func isFinishedImport(_ notification: Notification) -> Bool {
        guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
            as? NSPersistentCloudKitContainer.Event
        else {
            return false
        }
        return event.type == .import && event.endDate != nil && event.succeeded
    }

    /// A sync signal ready to cross from a notification posting thread to the main thread.
    public enum IncomingSignal: Equatable, Sendable {
        case cloudImport
        case remoteStoreChange(URL)
    }

    /// Extracts the changed store URL from a Core Data remote-change notification without
    /// touching any MainActor state.
    public static func remoteChangeStoreURL(_ notification: Notification) -> URL? {
        notification.userInfo?[NSPersistentStoreURLKey] as? URL
    }

    /// Whether `changedURL` refers to the same file on disk as `activeStoreURL`.
    public static func matchesStoreURL(_ changedURL: URL, activeStoreURL: URL?) -> Bool {
        guard let activeStoreURL else { return false }
        return changedURL.standardizedFileURL == activeStoreURL.standardizedFileURL
    }

    /// Whether a Core Data persistent-store remote-change notification belongs to `storeURL`.
    public static func isRemoteChange(_ notification: Notification, forStoreURL storeURL: URL?) -> Bool {
        guard let changedURL = remoteChangeStoreURL(notification) else { return false }
        return matchesStoreURL(changedURL, activeStoreURL: storeURL)
    }

    /// Whether `signal` still applies to the currently active cloud workspace.
    public static func shouldReload(
        for signal: IncomingSignal,
        isCloudActive: Bool,
        activeStoreURL: URL?
    ) -> Bool {
        guard isCloudActive else { return false }
        switch signal {
        case .cloudImport:
            return true
        case .remoteStoreChange(let changedURL):
            return matchesStoreURL(changedURL, activeStoreURL: activeStoreURL)
        }
    }

    /// Combines finished CloudKit imports and Core Data remote-store changes, hopping onto
    /// `RunLoop.main` before reading any `@MainActor` session state and re-validating after
    /// the debounce window so a profile switch during debounce drops the stale reload.
    public static func incomingReloadPublisher(
        center: NotificationCenter = .default,
        debounce: RunLoop.SchedulerTimeType.Stride = .milliseconds(300),
        isCloudActive: @escaping @MainActor () -> Bool,
        activeStoreURL: @escaping @MainActor () -> URL?
    ) -> AnyPublisher<IncomingSignal, Never> {
        let finishedImports = center
            .publisher(for: NSPersistentCloudKitContainer.eventChangedNotification)
            .filter(isFinishedImport)
            .map { _ in IncomingSignal.cloudImport }
        let remoteChanges = center
            .publisher(for: .NSPersistentStoreRemoteChange)
            .compactMap { notification in
                remoteChangeStoreURL(notification).map(IncomingSignal.remoteStoreChange)
            }
        return finishedImports
            .merge(with: remoteChanges)
            .receive(on: RunLoop.main)
            .filter { signal in
                MainActor.assumeIsolated {
                    shouldReload(for: signal, isCloudActive: isCloudActive(), activeStoreURL: activeStoreURL())
                }
            }
            .debounce(for: debounce, scheduler: RunLoop.main)
            .filter { signal in
                MainActor.assumeIsolated {
                    shouldReload(for: signal, isCloudActive: isCloudActive(), activeStoreURL: activeStoreURL())
                }
            }
            .eraseToAnyPublisher()
    }
}

/// What a launch opens, decided once: the stored workspace, or instead the sample workspace for
/// design review in Debug builds. Spotlight, the daily digest, Siri and the widget only ever
/// get a workspace that integrates with the system; the sample workspace never does.
@MainActor
public struct WorkspaceLaunch {
    /// The workspace the window shows.
    public let composition: Result<M2AppleProfileLiveComposition, any Error>
    /// The workspace the system integrations may use; `nil` for the sample workspace or when
    /// the stored one could not be opened.
    public let integrated: M2AppleProfileLiveComposition?

    /// Opens `sampleWorkspace` when given, without touching the stored workspace; otherwise
    /// the stored one.
    public static func open(
        sampleWorkspace: (() throws -> M2AppleProfileLiveComposition)?,
        stored: () throws -> M2AppleProfileLiveComposition
    ) -> WorkspaceLaunch {
        let composition: Result<M2AppleProfileLiveComposition, any Error>
        if let sampleWorkspace {
            composition = Result { try sampleWorkspace() }
        } else {
            composition = Result { try stored() }
        }
        let integrated = (try? composition.get()).flatMap { $0.integratesWithSystem ? $0 : nil }
        return WorkspaceLaunch(composition: composition, integrated: integrated)
    }
}
