import Foundation

/// Where the safety backups live that a restore writes before it replaces a workspace. Local
/// and Apple workspaces keep theirs apart.
public enum WorkspaceSafetyBackups {
    /// A storage name, not a product name: it keeps "Boardify" so that backups written by
    /// earlier builds stay where the warning, the sign-out cleanup and the retention look.
    static let folderName = "Boardify Sicherheits-Backups"
    /// The name a new safety backup starts with; the user sees it when saving one elsewhere.
    static let filePrefix = "\(BuildInfo.productName)-Sicherheits-Backup-"
    /// What builds before the product was renamed wrote; still a safety backup.
    static let legacyFilePrefix = "Boardify-Sicherheits-Backup-"

    /// Whether a file in the place is a safety backup, under the current or the earlier name.
    static func isSafetyBackup(_ file: URL) -> Bool {
        let name = file.lastPathComponent
        return file.pathExtension == "zip" && (name.hasPrefix(filePrefix) || name.hasPrefix(legacyFilePrefix))
    }

    /// `root` defaults to "Boardify Sicherheits-Backups" in Application Support.
    public static func directory(for profileKind: WorkspaceBackupProfileKind, root: URL? = nil) throws -> URL {
        let root = try root ?? FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent(folderName, isDirectory: true)
        return root.appendingPathComponent(profileKind.rawValue, isDirectory: true)
    }

    /// The safety backups of that kind of profile on this device: the ZIP files a restore named.
    /// Anything else in the place is not Boardify's. A missing place holds none; a place that
    /// cannot be read throws.
    public static func backupFiles(for profileKind: WorkspaceBackupProfileKind, root: URL? = nil) throws -> [URL] {
        let directory = try directory(for: profileKind, root: root)
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter(isSafetyBackup)
    }

    /// Whether this device holds a safety backup of that kind of profile. A place that cannot
    /// be read counts as holding some, so nobody is told there are none on a guess.
    public static func hasBackups(for profileKind: WorkspaceBackupProfileKind, root: URL? = nil) -> Bool {
        guard let files = try? backupFiles(for: profileKind, root: root) else { return true }
        return files.isEmpty == false
    }
}

/// Removes the Apple profile's safety backups at sign-out: they are full, unencrypted copies of
/// Apple data, which a signed-out device no longer keeps. A reload of the Apple data leaves
/// them alone; they are then the way back.
public struct AppleSafetyBackupCleaner: AppleWorkspaceArtifactCleaning {
    private let root: URL?

    public init(root: URL? = nil) {
        self.root = root
    }

    /// Removes exactly the files `WorkspaceSafetyBackups.hasBackups` warns about.
    public func removeAppleArtifacts() throws {
        for file in try WorkspaceSafetyBackups.backupFiles(for: .apple, root: root) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
