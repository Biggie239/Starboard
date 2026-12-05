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
