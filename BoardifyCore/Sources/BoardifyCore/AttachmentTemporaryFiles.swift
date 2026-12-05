import Darwin
import Foundation

/// Private temporary folders for attachment previews and picked photos.
///
/// Each running app process owns `<root>/<pid>/`; each user of the area gets its own
/// folder below that, so one window never removes another window's files. Folders of
/// processes that are no longer running are removed on the next start.
public enum AttachmentTemporaryFiles {
    public static let previewRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("BoardifyAttachmentPreviews", isDirectory: true)
    public static let importRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("BoardifyPhotoImports", isDirectory: true)

    /// A new, owner-only folder for this process below `root`.
    public static func makePrivateFolder(in root: URL) throws -> URL {
        let processFolder = root.appendingPathComponent(String(getpid()), isDirectory: true)
        let folder = processFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for directory in [root, processFolder] {
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
        return folder
    }

    /// Removes the folders of processes that have ended; the running ones stay untouched.
    public static func removeAbandonedFolders(in root: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: root.path) else { return }
        let current = getpid()
        for entry in try fileManager.contentsOfDirectory(atPath: root.path) {
            guard let pid = Int32(entry), pid != current, isRunning(pid) == false else { continue }
            try fileManager.removeItem(at: root.appendingPathComponent(entry, isDirectory: true))
        }
    }

    /// Copies at most `limit` bytes of `source` into a new private folder below `root`.
    /// Refuses larger files while copying; on any failure nothing is left behind.
    public static func stageCopy(of source: URL, in root: URL, limit: Int) throws -> URL {
        let folder = try makePrivateFolder(in: root)
        do {
            let destination = folder.appendingPathComponent(source.lastPathComponent)
            guard FileManager.default.createFile(atPath: destination.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            var copied = 0
            var finished = false
            while finished == false {
                // Each chunk is released right away; without the pool a 1 GB copy on the
                // main actor keeps every chunk alive until the step ends.
                finished = try autoreleasepool {
                    guard let chunk = try input.read(upToCount: chunkSize), chunk.isEmpty == false else {
                        return true
                    }
                    copied += chunk.count
                    guard copied <= limit else {
                        throw BoardRepositoryError.attachmentTooLarge
                    }
                    try output.write(contentsOf: chunk)
                    return false
                }
            }
            return destination
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    static let chunkSize = 1 << 20

    private static func isRunning(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
