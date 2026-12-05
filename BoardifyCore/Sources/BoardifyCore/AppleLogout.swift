import Foundation

public protocol CloudWorkspaceCacheCleaning {
    func removeCloudCache() throws
}

/// Removes one kind of Apple-workspace content that integrations keep outside the stores,
/// such as the widget snapshot or remembered choices.
public protocol AppleWorkspaceArtifactCleaning {
    func removeAppleArtifacts() throws
}

/// Remembers across launches that a sign-out has not finished cleaning up yet.
public protocol LogoutCleanupMarking {
    var isPending: Bool { get }
    func markPending()
    func clear()
}

public struct ScopedCloudStoreCacheCleaner: CloudWorkspaceCacheCleaning {
    private let rootDirectory: URL
    private let cloudStoreFileName: String
    private let fileManager: FileManager

    public init(
        rootDirectory: URL,
        cloudStoreFileName: String = "Cloud.store",
        fileManager: FileManager = .default
    ) {
        self.rootDirectory = rootDirectory.standardizedFileURL
        self.cloudStoreFileName = cloudStoreFileName
        self.fileManager = fileManager
    }

    public func removeCloudCache() throws {
        let files = try fileManager.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: nil
        )
        for file in files where isAllowedCloudArtifact(file) {
            try fileManager.removeItem(at: file)
        }
    }

    private func isAllowedCloudArtifact(_ file: URL) -> Bool {
        let standardized = file.standardizedFileURL
        guard standardized.deletingLastPathComponent() == rootDirectory else { return false }
        return CloudStoreFiles.belongToStore(
            named: cloudStoreFileName,
            fileName: standardized.lastPathComponent
        )
    }
}

@MainActor
public protocol AppleLogoutCoordinating {
    func logout() throws
    func retryCacheCleanup() throws
    /// Removes the cloud store and every Apple artifact but keeps the Apple session.
    func discardCloudStore() throws
    /// Removes everything a device still holds of deleted Apple data, including what otherwise
    /// only a sign-out removes, and keeps the Apple session.
    func discardDeletedWorkspaceCopy() throws
}

public enum AppleProfileLogoutStatus: Equatable, Sendable {
    case idle
    case cacheCleanupFailed
    case sessionCleanupFailed
    case closeFailed
}

/// What only a sign-out removes, together with the memory that a sign-out confirmed with it is
/// still open. The two belong together: without the memory a retry could not tell a confirmed
/// removal from one nobody agreed to.
public struct AppleSignOutScope {
    let cleaners: [any AppleWorkspaceArtifactCleaning]
    let marker: any LogoutCleanupMarking

    public init(cleaners: [any AppleWorkspaceArtifactCleaning], marker: any LogoutCleanupMarking) {
        self.cleaners = cleaners
        self.marker = marker
    }
}

@MainActor
public final class AppleLogoutCoordinator: AppleLogoutCoordinating {
    private let closeAppleWorkspace: () throws -> Void
    private let sessionStore: AppleSessionStoring
    private let cacheCleaner: CloudWorkspaceCacheCleaning
    private let artifactCleaners: [any AppleWorkspaceArtifactCleaning]
    /// Content only a sign-out removes; a reload of the Apple data keeps it. A cleanup left
    /// open without its mark, such as one from an earlier app version, never grows to remove it.
    private let signOutScope: AppleSignOutScope?
    private let cleanupMarker: (any LogoutCleanupMarking)?

    public init(
        closeAppleWorkspace: @escaping () throws -> Void,
        sessionStore: AppleSessionStoring,
        cacheCleaner: CloudWorkspaceCacheCleaning,
        artifactCleaners: [any AppleWorkspaceArtifactCleaning] = [],
        signOutScope: AppleSignOutScope? = nil,
        cleanupMarker: (any LogoutCleanupMarking)? = nil
    ) {
        self.closeAppleWorkspace = closeAppleWorkspace
        self.sessionStore = sessionStore
        self.cacheCleaner = cacheCleaner
        self.artifactCleaners = artifactCleaners
        self.signOutScope = signOutScope
        self.cleanupMarker = cleanupMarker
    }

    public func logout() throws {
        do {
            try closeAppleWorkspace()
        } catch {
            throw AppleLogoutError.workspaceCloseFailed
        }
        var sessionCleanupFailed = false
        do { try sessionStore.removeSession() } catch { sessionCleanupFailed = true }
        let cacheCleanupFailed = cleanUpAppleContent(confirmsSignOutScope: true) == false
        if sessionCleanupFailed { throw AppleLogoutError.sessionCleanupFailed }
        if cacheCleanupFailed { throw AppleLogoutError.cacheCleanupFailed }
    }

    public func retryCacheCleanup() throws {
        if cleanUpAppleContent(confirmsSignOutScope: false) == false {
            throw AppleLogoutError.cacheCleanupFailed
        }
    }

    /// Removes a cloud store that may not open, so the next check loads the canonical workspace
    /// fresh into a new store. The Apple session stays, and no sign-out is left open: a failed
    /// step leaves the store closed, and the reload can run again.
    public func discardCloudStore() throws {
        do {
            try closeAppleWorkspace()
        } catch {
            throw AppleLogoutError.workspaceCloseFailed
        }
        if removeAppleContent() == false {
            throw AppleLogoutError.cacheCleanupFailed
        }
    }

    /// The Apple data is deleted for good, so nothing of it stays on the device: also the
    /// safety backups a reload would keep. No sign-out is left open; a failed step leaves the
    /// store closed, and the removal can run again.
    public func discardDeletedWorkspaceCopy() throws {
        do {
            try closeAppleWorkspace()
        } catch {
            throw AppleLogoutError.workspaceCloseFailed
        }
        var succeeded = removeAppleContent()
        for cleaner in signOutScope?.cleaners ?? [] {
            do { try cleaner.removeAppleArtifacts() } catch { succeeded = false }
        }
        if succeeded == false {
            throw AppleLogoutError.cacheCleanupFailed
        }
    }

    /// At launch: finishes a cleanup an earlier sign-out left open. Once an Apple session is
    /// saved again, the open cleanup is dropped instead, so nothing of the new sign-in is deleted.
    /// Returns whether the cleanup is still open because a step failed again.
    public func resumePendingCleanup(hasStoredAppleSession: Bool) -> Bool {
        guard let cleanupMarker, cleanupMarker.isPending else { return false }
        guard hasStoredAppleSession == false else {
            dropPendingCleanup()
            return false
        }
        return cleanUpAppleContent(confirmsSignOutScope: false) == false
    }

    /// Marks the cleanup as open, removes the cloud cache, every Apple artifact and what only a
    /// sign-out removes, and clears the mark only when all of them succeeded. Workspace data in
    /// iCloud is never touched.
    /// Ends an open sign-out without removing anything more. A new sign-in calls this: what the
    /// earlier sign-out was allowed to remove must not reach content of the new session.
    public func dropPendingCleanup() {
        cleanupMarker?.clear()
        signOutScope?.marker.clear()
    }

    /// The sign-out-only content goes only when the sign-out itself asked for it
    /// (`confirmsSignOutScope`), or when such a sign-out is remembered as still open.
    private func cleanUpAppleContent(confirmsSignOutScope: Bool) -> Bool {
        cleanupMarker?.markPending()
        if confirmsSignOutScope {
            signOutScope?.marker.markPending()
        }
        var succeeded = removeAppleContent()
        if let signOutScope, signOutScope.marker.isPending {
            var scopeSucceeded = true
            for cleaner in signOutScope.cleaners {
                do { try cleaner.removeAppleArtifacts() } catch { scopeSucceeded = false }
            }
            if scopeSucceeded {
                signOutScope.marker.clear()
            } else {
                succeeded = false
            }
        }
        if succeeded {
            cleanupMarker?.clear()
        }
        return succeeded
    }

    private func removeAppleContent() -> Bool {
        var succeeded = true
        do { try cacheCleaner.removeCloudCache() } catch { succeeded = false }
        for cleaner in artifactCleaners {
            do { try cleaner.removeAppleArtifacts() } catch { succeeded = false }
        }
        return succeeded
    }
}

public enum AppleLogoutError: Error, Equatable {
    case cacheCleanupFailed
    case sessionCleanupFailed
    case workspaceCloseFailed
}
