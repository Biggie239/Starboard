import Foundation

/// Removes the choices Boardify remembers for the Apple workspace outside its store: the
/// project selected in the main window and the last quick-capture project.
public struct AppleScopedPreferenceCleaner: AppleWorkspaceArtifactCleaning {
    private let appGroupDefaults: UserDefaults?
    private let appDefaults: UserDefaults

    public init(appGroupDefaults: UserDefaults?, appDefaults: UserDefaults) {
        self.appGroupDefaults = appGroupDefaults
        self.appDefaults = appDefaults
    }

    /// The shared App Group preferences and this app's own preferences.
    public static func live() -> AppleScopedPreferenceCleaner {
        AppleScopedPreferenceCleaner(
            appGroupDefaults: UserDefaults(suiteName: BuildInfo.appGroupIdentifier),
            appDefaults: .standard
        )
    }

    public func removeAppleArtifacts() throws {
        appGroupDefaults?.removeObject(forKey: AppGroupBoardProjectSelectionStore.key(for: .cloud))
        let applePrefix = UserDefaultsTaskCaptureProjectMemory.keyPrefix(for: .cloud)
        for key in appDefaults.dictionaryRepresentation().keys where key.hasPrefix(applePrefix) {
            appDefaults.removeObject(forKey: key)
        }
    }
}

/// Keeps an open sign-out cleanup in this app's preferences until it has finished.
public struct UserDefaultsLogoutCleanupMarker: LogoutCleanupMarking {
    static let key = "boardify.logout.cleanupPending"
    /// Set only by a sign-out that was confirmed to remove the Apple profile's safety backups.
    static let safetyBackupRemovalKey = "boardify.logout.safetyBackupRemovalPending"
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, key: Self.key)
    }

    init(defaults: UserDefaults, key: String) {
        self.defaults = defaults
        self.key = key
    }

    /// The marker for the content only a sign-out removes.
    public static func signOutScope(defaults: UserDefaults = .standard) -> UserDefaultsLogoutCleanupMarker {
        UserDefaultsLogoutCleanupMarker(defaults: defaults, key: safetyBackupRemovalKey)
    }

    public var isPending: Bool {
        defaults.bool(forKey: key)
    }

    public func markPending() {
        defaults.set(true, forKey: key)
    }

    public func clear() {
        defaults.removeObject(forKey: key)
    }
}
