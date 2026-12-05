import CryptoKit
import Foundation
import SwiftData

public enum WorkspaceBackupError: Error, Equatable, Sendable {
    /// The archive is not a Boardify backup or its structure was changed.
    case notABoardifyBackup
    /// The backup was written by a newer Boardify with this format version.
    case newerFormat(Int)
    /// A checksum, size or encoding does not match: the file is damaged or was edited.
    case damaged
    /// The data is readable but inconsistent, e.g. duplicate IDs or dangling references.
    case invalidContent
    case attachmentTooLarge(String)
    /// All attachments together exceed what a restore can hold in memory.
    case backupTooLarge
    /// Export only: an attachment's bytes are not on this device yet.
    case attachmentDataUnavailable(String)
    case workspaceNotWritable(BoardMutationAvailability)
    case safetyBackupFailed
    /// Restore only: the replacement was saved but could not be confirmed as the backup.
    /// The workspace has changed; `safetyBackup` holds the state before the restore.
    case replacedButUnverified(safetyBackup: URL)
}

public enum WorkspaceBackupLimits {
    public static let maximumAttachmentSize = 26_214_400
    public static let maximumDataSize = 52_428_800
    public static let maximumManifestSize = 1_048_576
    public static let maximumEntryCount = 10_000
    public static let maximumFileNameBytes = 255
    /// A restore replaces the workspace in one transaction, so every attachment
    /// is in memory at once; export and read enforce the same total. 512 MiB is chosen
    /// with the 4 GB devices iOS 26 still supports in mind.
    public static let maximumTotalAttachmentBytes: Int64 = 536_870_912
    /// Largest archive a restore copies before checking it: all attachments, `data.json`,
    /// the manifest and the ZIP headers of every allowed entry.
    public static let maximumArchiveSize = Int(maximumTotalAttachmentBytes) + maximumDataSize + maximumManifestSize + maximumEntryCount * 4_096

    static let archive = StoredZipLimits(
        maximumEntryCount: maximumEntryCount,
        maximumEntrySize: Int64(maximumDataSize)
    )
}

public enum WorkspaceBackupProfileKind: String, Codable, Equatable, Sendable {
    case local
    case apple
}

public struct WorkspaceBackupMetadata: Equatable, Sendable {
    public let appVersion: String
    public let profileKind: WorkspaceBackupProfileKind
    public let exportedAt: Date

    public init(appVersion: String, profileKind: WorkspaceBackupProfileKind, exportedAt: Date) {
        self.appVersion = appVersion
        self.profileKind = profileKind
        self.exportedAt = exportedAt
    }
}

public struct WorkspaceBackupManifest: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public let formatVersion: Int
    public let appVersion: String
    public let exportedAt: Date
    public let sourceProfileKind: WorkspaceBackupProfileKind
    public let counts: WorkspaceBackupCounts
    public let dataSHA256: String
    public let attachmentSHA256: [String: String]
}

public struct WorkspaceBackupCounts: Codable, Equatable, Sendable {
    let projects: Int
    let boardColumns: Int
    let tasks: Int
    let subtasks: Int
    let tags: Int
    let taskTags: Int
    /// Added later within format 1; a backup written before it has none.
    let noteTags: Int
    let notes: Int
    let calendarEvents: Int
    let attachments: Int

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        projects = try container.decode(Int.self, forKey: .projects)
        boardColumns = try container.decode(Int.self, forKey: .boardColumns)
        tasks = try container.decode(Int.self, forKey: .tasks)
        subtasks = try container.decode(Int.self, forKey: .subtasks)
        tags = try container.decode(Int.self, forKey: .tags)
        taskTags = try container.decode(Int.self, forKey: .taskTags)
        noteTags = try container.decodeIfPresent(Int.self, forKey: .noteTags) ?? 0
        notes = try container.decode(Int.self, forKey: .notes)
        calendarEvents = try container.decode(Int.self, forKey: .calendarEvents)
        attachments = try container.decode(Int.self, forKey: .attachments)
    }

    init(_ summary: WorkspaceContentSummary) {
        projects = summary.projects
        boardColumns = summary.boardColumns
        tasks = summary.tasks
        subtasks = summary.subtasks
        tags = summary.tags
        taskTags = summary.taskTags
        noteTags = summary.noteTags
        notes = summary.notes
        calendarEvents = summary.calendarEvents
        attachments = summary.attachments
    }
}

/// Adds attachment sizes without overflowing; negative sizes are invalid.
enum WorkspaceBackupSizeBudget {
    static func total(of sizes: some Sequence<Int64>, within budget: Int64) throws -> Int64 {
        var total: Int64 = 0
        for size in sizes {
            try add(size, to: &total, within: budget)
        }
        return total
    }

    static func add(_ size: Int64, to total: inout Int64, within budget: Int64) throws {
        guard size >= 0 else { throw WorkspaceBackupError.invalidContent }
        guard size <= budget - total else { throw WorkspaceBackupError.backupTooLarge }
        total += size
    }
}

private enum ArchivePath {
    static let manifest = "manifest.json"
    static let data = "data.json"

    static func attachment(id: UUID, fileName: String) -> String {
        let pathExtension = (fileName as NSString).pathExtension.lowercased()
        let isPlainExtension = (1...16).contains(pathExtension.count)
            && pathExtension.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII }
        let base = "attachments/\(id.uuidString.lowercased())"
        return isPlainExtension ? "\(base).\(pathExtension)" : base
    }
}

// MARK: - Export

/// Not bound to an actor: every read uses its own context, so an export can run off the
/// main actor.
public final class WorkspaceBackupExporter {
    private let container: ModelContainer
    private let maximumTotalAttachmentBytes: Int64

    public init(container: ModelContainer) {
        self.container = container
        maximumTotalAttachmentBytes = WorkspaceBackupLimits.maximumTotalAttachmentBytes
    }

    init(container: ModelContainer, maximumTotalAttachmentBytes: Int64) {
        self.container = container
        self.maximumTotalAttachmentBytes = maximumTotalAttachmentBytes
    }

    /// Writes the complete workspace to `url`. Attachment bytes are loaded one at a time.
    ///
    /// The archive is written to a private sibling file and moved to `url` only after it
    /// is complete, so a failed export never damages an existing file at `url`. With
    /// `replacingExistingFile: false` an occupied destination is refused.
    @discardableResult
    public func export(to url: URL, metadata: WorkspaceBackupMetadata, replacingExistingFile: Bool = true) throws -> WorkspaceContentSummary {
        if !replacingExistingFile, FileManager.default.fileExists(atPath: url.path) {
            throw StoredZipError.destinationExists
        }
        let snapshot = try WorkspaceSnapshotRepository(container: container)
            .read(includingAttachmentData: false)
            .normalizedByID()
        _ = try WorkspaceBackupSizeBudget.total(of: snapshot.attachments.map(\.byteCount), within: maximumTotalAttachmentBytes)

        let temporaryURL = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).partial")
        let writer = try StoredZipWriter(url: temporaryURL, replacingExistingFile: false)
        do {
            let summary = try write(snapshot, to: writer, metadata: metadata)
            try Self.move(temporaryURL, to: url, replacingExistingFile: replacingExistingFile)
            return summary
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    private func write(_ snapshot: WorkspaceSnapshot, to writer: StoredZipWriter, metadata: WorkspaceBackupMetadata) throws -> WorkspaceContentSummary {
        var attachmentChecksums: [String: String] = [:]
        var attachmentSizes: [UUID: Int64] = [:]
        var totalBytes: Int64 = 0
        for attachment in snapshot.attachments {
            // One attachment at a time: its bytes are released before the next is loaded.
            try autoreleasepool {
                let data = try attachmentData(for: attachment)
                try WorkspaceBackupSizeBudget.add(Int64(data.count), to: &totalBytes, within: maximumTotalAttachmentBytes)
                let path = ArchivePath.attachment(id: attachment.id, fileName: attachment.fileName)
                try writer.add(name: path, data: data)
                attachmentChecksums[path] = WorkspaceBackupCoding.sha256(data)
                attachmentSizes[attachment.id] = Int64(data.count)
            }
        }
        let payload = try WorkspaceBackupCoding.encodeData(snapshot, actualSizes: attachmentSizes)
        try writer.add(name: ArchivePath.data, data: payload)

        let summary = WorkspaceContentSummary(snapshot: snapshot)
        let manifest = WorkspaceBackupManifest(
            formatVersion: WorkspaceBackupManifest.currentFormatVersion,
            appVersion: metadata.appVersion,
            exportedAt: metadata.exportedAt,
            sourceProfileKind: metadata.profileKind,
            counts: WorkspaceBackupCounts(summary),
            dataSHA256: WorkspaceBackupCoding.sha256(payload),
            attachmentSHA256: attachmentChecksums
        )
        try writer.add(name: ArchivePath.manifest, data: WorkspaceBackupCoding.encoder.encode(manifest))
        try writer.finish()
        return summary
    }

    /// Atomic within one volume: `rename` replaces the destination in one step,
    /// `RENAME_EXCL` refuses an occupied destination.
    private static func move(_ source: URL, to destination: URL, replacingExistingFile: Bool) throws {
        let result = replacingExistingFile
            ? rename(source.path, destination.path)
            : renamex_np(source.path, destination.path, UInt32(RENAME_EXCL))
        guard result == 0 else {
            if errno == EEXIST { throw StoredZipError.destinationExists }
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        }
    }

    private func attachmentData(for attachment: AttachmentValue) throws -> Data {
        let context = ModelContext(container)
        let id = attachment.id
        var descriptor = FetchDescriptor<Attachment>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        let data = try context.fetch(descriptor).first?.data
        if let data {
            return data
        }
        guard attachment.byteCount == 0 else {
            throw WorkspaceBackupError.attachmentDataUnavailable(attachment.fileName)
        }
        return Data()
    }
}

// MARK: - Read and validate

/// A fully validated backup. Nothing has been written to any workspace yet.
public final class WorkspaceBackup: Sendable {
    public let manifest: WorkspaceBackupManifest
    /// Normalized by ID; attachments carry metadata without bytes.
    public let snapshot: WorkspaceSnapshot
    public let summary: WorkspaceContentSummary
    private let reader: StoredZipReader
    private let attachmentEntries: [UUID: StoredZipEntry]

    init(manifest: WorkspaceBackupManifest, snapshot: WorkspaceSnapshot, reader: StoredZipReader, attachmentEntries: [UUID: StoredZipEntry]) {
        self.manifest = manifest
        self.snapshot = snapshot
        summary = WorkspaceContentSummary(snapshot: snapshot)
        self.reader = reader
        self.attachmentEntries = attachmentEntries
    }

    /// Reads an attachment again and re-checks it, in case the file changed after validation.
    public func attachmentData(id: UUID) throws -> Data {
        guard let entry = attachmentEntries[id] else { throw WorkspaceBackupError.invalidContent }
        let data = try WorkspaceBackupReader.entryData(entry, in: reader)
        guard manifest.attachmentSHA256[entry.name] == WorkspaceBackupCoding.sha256(data) else {
            throw WorkspaceBackupError.damaged
        }
        return data
    }

    /// The snapshot including all attachment bytes, as a restore writes it.
    func snapshotIncludingAttachmentData() throws -> WorkspaceSnapshot {
        let attachments = try snapshot.attachments.map { value in
            let data = try attachmentData(id: value.id)
            return AttachmentValue(id: value.id, fileName: value.fileName, mediaType: value.mediaType, byteCount: value.byteCount, checksum: value.checksum, data: data.isEmpty ? nil : data, createdAt: value.createdAt, modifiedAt: value.modifiedAt, projectID: value.projectID, taskID: value.taskID, noteID: value.noteID)
        }
        return WorkspaceSnapshot(projects: snapshot.projects, boardColumns: snapshot.boardColumns, tasks: snapshot.tasks, subtasks: snapshot.subtasks, tags: snapshot.tags, taskTags: snapshot.taskTags, noteTags: snapshot.noteTags, notes: snapshot.notes, calendarEvents: snapshot.calendarEvents, attachments: attachments)
    }
}

public enum WorkspaceBackupReader {
    public static func read(from url: URL) throws -> WorkspaceBackup {
        try read(from: url, maximumTotalAttachmentBytes: WorkspaceBackupLimits.maximumTotalAttachmentBytes)
    }

    static func read(from url: URL, maximumTotalAttachmentBytes: Int64) throws -> WorkspaceBackup {
        let reader: StoredZipReader
        do {
            reader = try StoredZipReader(url: url, limits: WorkspaceBackupLimits.archive)
        } catch let error as StoredZipError {
            throw backupError(for: error)
        }
        let entries = Dictionary(uniqueKeysWithValues: reader.entries.map { ($0.name, $0) })

        guard let manifestEntry = entries[ArchivePath.manifest],
              let dataEntry = entries[ArchivePath.data] else {
            throw WorkspaceBackupError.notABoardifyBackup
        }
        guard manifestEntry.size <= Int64(WorkspaceBackupLimits.maximumManifestSize) else {
            throw WorkspaceBackupError.notABoardifyBackup
        }
        let manifest = try decodeManifest(entryData(manifestEntry, in: reader))

        let payload = try entryData(dataEntry, in: reader)
        guard WorkspaceBackupCoding.sha256(payload) == manifest.dataSHA256 else {
            throw WorkspaceBackupError.damaged
        }
        let decoded: WorkspaceSnapshot
        do {
            decoded = try WorkspaceBackupCoding.decodeData(payload)
        } catch let error as WorkspaceBackupError {
            throw error
        } catch {
            throw WorkspaceBackupError.damaged
        }
        let snapshot = decoded.normalizedByID()
        guard WorkspaceBackupCounts(WorkspaceContentSummary(snapshot: snapshot)) == manifest.counts else {
            throw WorkspaceBackupError.damaged
        }
        do {
            try WorkspaceSnapshotRepository.validate(snapshot)
        } catch {
            throw WorkspaceBackupError.invalidContent
        }

        _ = try WorkspaceBackupSizeBudget.total(of: snapshot.attachments.map(\.byteCount), within: maximumTotalAttachmentBytes)

        var expectedNames: Set<String> = [ArchivePath.manifest, ArchivePath.data]
        var attachmentEntries: [UUID: StoredZipEntry] = [:]
        for attachment in snapshot.attachments {
            let path = ArchivePath.attachment(id: attachment.id, fileName: attachment.fileName)
            guard let entry = entries[path], expectedNames.insert(path).inserted else {
                throw WorkspaceBackupError.notABoardifyBackup
            }
            attachmentEntries[attachment.id] = entry
        }
        guard Set(entries.keys) == expectedNames, Set(manifest.attachmentSHA256.keys) == expectedNames.subtracting([ArchivePath.manifest, ArchivePath.data]) else {
            throw WorkspaceBackupError.notABoardifyBackup
        }

        let sanitizedAttachments = try snapshot.attachments.map { attachment in
            let cleanName = WorkspaceBackupCoding.sanitizedFileName(attachment.fileName)
            guard attachment.byteCount <= Int64(WorkspaceBackupLimits.maximumAttachmentSize) else {
                throw WorkspaceBackupError.attachmentTooLarge(cleanName)
            }
            guard let entry = attachmentEntries[attachment.id], entry.size == attachment.byteCount else {
                throw WorkspaceBackupError.damaged
            }
            // One attachment at a time: its bytes are released before the next is read.
            try autoreleasepool {
                let data = try entryData(entry, in: reader)
                guard manifest.attachmentSHA256[entry.name] == WorkspaceBackupCoding.sha256(data) else {
                    throw WorkspaceBackupError.damaged
                }
            }
            return AttachmentValue(id: attachment.id, fileName: cleanName, mediaType: attachment.mediaType, byteCount: attachment.byteCount, checksum: attachment.checksum, data: nil, createdAt: attachment.createdAt, modifiedAt: attachment.modifiedAt, projectID: attachment.projectID, taskID: attachment.taskID, noteID: attachment.noteID)
        }
        let sanitizedSnapshot = WorkspaceSnapshot(projects: snapshot.projects, boardColumns: snapshot.boardColumns, tasks: snapshot.tasks, subtasks: snapshot.subtasks, tags: snapshot.tags, taskTags: snapshot.taskTags, noteTags: snapshot.noteTags, notes: snapshot.notes, calendarEvents: snapshot.calendarEvents, attachments: sanitizedAttachments)

        return WorkspaceBackup(manifest: manifest, snapshot: sanitizedSnapshot, reader: reader, attachmentEntries: attachmentEntries)
    }

    static func entryData(_ entry: StoredZipEntry, in reader: StoredZipReader) throws -> Data {
        do {
            return try reader.data(for: entry)
        } catch let error as StoredZipError {
            throw backupError(for: error)
        }
    }

    private static func decodeManifest(_ data: Data) throws -> WorkspaceBackupManifest {
        struct VersionProbe: Decodable { let formatVersion: Int }
        guard let version = try? WorkspaceBackupCoding.decoder.decode(VersionProbe.self, from: data).formatVersion else {
            throw WorkspaceBackupError.notABoardifyBackup
        }
        guard version <= WorkspaceBackupManifest.currentFormatVersion else {
            throw WorkspaceBackupError.newerFormat(version)
        }
        guard version == WorkspaceBackupManifest.currentFormatVersion,
              let manifest = try? WorkspaceBackupCoding.decoder.decode(WorkspaceBackupManifest.self, from: data) else {
            throw WorkspaceBackupError.notABoardifyBackup
        }
        return manifest
    }

    private static func backupError(for error: StoredZipError) -> WorkspaceBackupError {
        switch error {
        case .checksumMismatch:
            .damaged
        case .notAZipArchive, .malformedArchive, .unsupportedFeature, .unsafePath, .duplicateEntry, .tooManyEntries,
             .entryTooLarge, .writerFinished, .nameTooLong, .directoryTooLarge, .destinationExists:
            .notABoardifyBackup
        }
    }
}

// MARK: - Restore

/// Not bound to an actor: a restore runs off the main actor, under the backup lock.
public final class WorkspaceRestorer {
    static let safetyBackupsToKeep = 3
    static let safetyBackupPrefix = WorkspaceSafetyBackups.filePrefix
    static let maximumNameAttempts = 100

    private let container: ModelContainer
    private let availability: DynamicBoardMutationAvailability
    private let safetyBackupDirectory: URL
    private let now: () -> Date
    private let writer: WorkspaceSnapshotWriter

    public init(
        container: ModelContainer,
        availability: DynamicBoardMutationAvailability,
        safetyBackupDirectory: URL,
        now: @escaping () -> Date = Date.init
    ) {
        self.container = container
        self.availability = availability
        self.safetyBackupDirectory = safetyBackupDirectory
        self.now = now
        writer = WorkspaceSnapshotWriter(container: container)
    }

    init(
        container: ModelContainer,
        availability: DynamicBoardMutationAvailability,
        safetyBackupDirectory: URL,
        now: @escaping () -> Date,
        transactionRunner: @escaping (ModelContext, () throws -> Void) throws -> Void,
        replacementReader: @escaping (ModelContainer) throws -> WorkspaceSnapshot = WorkspaceSnapshotWriter.readWorkspaceMetadata
    ) {
        self.container = container
        self.availability = availability
        self.safetyBackupDirectory = safetyBackupDirectory
        self.now = now
        writer = WorkspaceSnapshotWriter(container: container, transactionRunner: transactionRunner, replacementReader: replacementReader)
    }

    /// Holds the backup lock, writes a new safety backup of the current workspace,
    /// replaces the workspace with `backup` in one transaction and only then prunes
    /// older safety backups. Returns the new safety backup's location.
    @discardableResult
    public func replace(with backup: WorkspaceBackup, metadata: WorkspaceBackupMetadata) throws -> URL {
        guard availability.beginBackup() else {
            throw WorkspaceBackupError.workspaceNotWritable(availability.availability())
        }
        defer { availability.endBackup() }
        return try replaceUnderBackupLock(with: backup, metadata: metadata)
    }

    /// The same for a caller that already holds the backup lock, as the backup model does
    /// from its last check of the workspace until the replacement is stored.
    /// With `expected`, a workspace that changed since it was approved is not replaced:
    /// `WorkspaceChangedBeforeReplace` is thrown and the safety backup just written is removed.
    func replaceUnderBackupLock(
        with backup: WorkspaceBackup,
        metadata: WorkspaceBackupMetadata,
        expecting expected: WorkspaceSnapshot? = nil
    ) throws -> URL {
        let replacement = try backup.snapshotIncludingAttachmentData()
        let safetyURL = try writeSafetyBackup(metadata: metadata)
        do {
            try writer.replaceWorkspace(with: replacement, expecting: expected)
        } catch let refusal as WorkspaceChangedBeforeReplace {
            // Nothing was replaced, so this copy guards nothing; the next attempt writes its own.
            try? FileManager.default.removeItem(at: safetyURL)
            throw refusal
        } catch is WorkspaceSnapshotReplaceError {
            // Saved but unconfirmed: keep every safety backup, the newest one is needed now.
            throw WorkspaceBackupError.replacedButUnverified(safetyBackup: safetyURL)
        }
        pruneSafetyBackups(keeping: safetyURL)
        return safetyURL
    }

    /// Creates a new file for every safety backup; an existing backup is never replaced.
    private func writeSafetyBackup(metadata: WorkspaceBackupMetadata) throws -> URL {
        let timestamp = now()
        let safetyMetadata = WorkspaceBackupMetadata(appVersion: metadata.appVersion, profileKind: metadata.profileKind, exportedAt: timestamp)
        let baseName = "\(Self.safetyBackupPrefix)\(Self.fileTimestamp(timestamp))"
        do {
            try FileManager.default.createDirectory(at: safetyBackupDirectory, withIntermediateDirectories: true)
            for attempt in 1...Self.maximumNameAttempts {
                let name = attempt == 1 ? "\(baseName).zip" : "\(baseName)-\(attempt).zip"
                let url = safetyBackupDirectory.appendingPathComponent(name)
                do {
                    try WorkspaceBackupExporter(container: container).export(to: url, metadata: safetyMetadata, replacingExistingFile: false)
                    return url
                } catch StoredZipError.destinationExists {
                    continue
                }
            }
        } catch {
            throw WorkspaceBackupError.safetyBackupFailed
        }
        throw WorkspaceBackupError.safetyBackupFailed
    }

    /// Keeps `current` plus the newest others by creation date, three in total.
    private func pruneSafetyBackups(keeping current: URL) {
        let fileManager = FileManager.default
        guard let urls = try? fileManager.contentsOfDirectory(at: safetyBackupDirectory, includingPropertiesForKeys: [.creationDateKey]) else { return }
        let currentPath = current.standardizedFileURL.path
        let others = urls
            .filter(WorkspaceSafetyBackups.isSafetyBackup)
            .filter { $0.standardizedFileURL.path != currentPath }
            .map { url in (url: url, created: (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
            .sorted { ($0.created, $0.url.lastPathComponent) < ($1.created, $1.url.lastPathComponent) }
            .map(\.url)
        for url in others.dropLast(Self.safetyBackupsToKeep - 1) {
            try? fileManager.removeItem(at: url)
        }
    }

    private static func fileTimestamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let values = [parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second].map { $0 ?? 0 }
        return String(format: "%04d%02d%02d-%02d%02d%02d", values[0], values[1], values[2], values[3], values[4], values[5])
    }
}

// MARK: - Coding

enum WorkspaceBackupCoding {
    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static var decoder: JSONDecoder { JSONDecoder() }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func encodeData(_ snapshot: WorkspaceSnapshot, actualSizes: [UUID: Int64] = [:]) throws -> Data {
        try encoder.encode(BackupPayload(snapshot, actualSizes: actualSizes))
    }

    static func decodeData(_ data: Data) throws -> WorkspaceSnapshot {
        let payload = try decoder.decode(BackupPayload.self, from: data)
        guard payload.formatVersion == WorkspaceBackupManifest.currentFormatVersion else {
            throw WorkspaceBackupError.notABoardifyBackup
        }
        return try payload.snapshot()
    }

    /// Keeps the last path component, drops control characters and limits the length.
    static func sanitizedFileName(_ fileName: String) -> String {
        let lastComponent = fileName
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: false)
            .last.map(String.init) ?? ""
        let visible = String(String.UnicodeScalarView(lastComponent.unicodeScalars.filter {
            $0.value >= 0x20 && $0.value != 0x7F
        }))
        var cleaned = visible.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.utf8.count > WorkspaceBackupLimits.maximumFileNameBytes {
            cleaned.removeLast()
        }
        return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "Anhang" : cleaned
    }
}

// MARK: - Stable data transfer objects (format version 1)

private struct BackupPayload: Codable {
    let formatVersion: Int
    let projects: [BackupProject]
    let boardColumns: [BackupColumn]
    let tasks: [BackupTask]
    let subtasks: [BackupSubtask]
    let tags: [BackupTag]
    let taskTags: [BackupTaskTag]
    /// Added later within format 1; a backup written before it has none.
    let noteTags: [BackupNoteTag]?
    let notes: [BackupNote]
    let calendarEvents: [BackupEvent]
    let attachments: [BackupAttachment]

    init(_ snapshot: WorkspaceSnapshot, actualSizes: [UUID: Int64]) {
        formatVersion = WorkspaceBackupManifest.currentFormatVersion
        projects = snapshot.projects.map(BackupProject.init)
        boardColumns = snapshot.boardColumns.map(BackupColumn.init)
        tasks = snapshot.tasks.map(BackupTask.init)
        subtasks = snapshot.subtasks.map(BackupSubtask.init)
        tags = snapshot.tags.map(BackupTag.init)
        taskTags = snapshot.taskTags.map(BackupTaskTag.init)
        noteTags = snapshot.noteTags.map(BackupNoteTag.init)
        notes = snapshot.notes.map(BackupNote.init)
        calendarEvents = snapshot.calendarEvents.map(BackupEvent.init)
        attachments = snapshot.attachments.map { BackupAttachment($0, byteCount: actualSizes[$0.id] ?? $0.byteCount) }
    }

    func snapshot() throws -> WorkspaceSnapshot {
        WorkspaceSnapshot(
            projects: projects.map(\.value),
            boardColumns: try boardColumns.map { try $0.value() },
            tasks: try tasks.map { try $0.value() },
            subtasks: subtasks.map(\.value),
            tags: tags.map(\.value),
            taskTags: taskTags.map(\.value),
            noteTags: (noteTags ?? []).map(\.value),
            notes: notes.map(\.value),
            calendarEvents: calendarEvents.map(\.value),
            attachments: attachments.map(\.value)
        )
    }
}

private struct BackupProject: Codable {
    let id: UUID
    let title: String
    let details: String?
    let sortOrder: Double
    let isArchived: Bool
    let createdAt: Date
    let modifiedAt: Date

    init(_ value: ProjectValue) {
        id = value.id; title = value.title; details = value.details; sortOrder = value.sortOrder
        isArchived = value.isArchived; createdAt = value.createdAt; modifiedAt = value.modifiedAt
    }

    var value: ProjectValue {
        ProjectValue(id: id, title: title, details: details, sortOrder: sortOrder, isArchived: isArchived, createdAt: createdAt, modifiedAt: modifiedAt)
    }
}

private struct BackupColumn: Codable {
    let id: UUID
    let title: String
    let sortOrder: Double
    let createdAt: Date
    let modifiedAt: Date
    let projectID: UUID?
    let role: String

    init(_ value: BoardColumnValue) {
        id = value.id; title = value.title; sortOrder = value.sortOrder; createdAt = value.createdAt
        modifiedAt = value.modifiedAt; projectID = value.projectID; role = value.role.rawValue
    }

    func value() throws -> BoardColumnValue {
        guard let role = BoardColumnRole(rawValue: role) else { throw WorkspaceBackupError.invalidContent }
        return BoardColumnValue(id: id, title: title, sortOrder: sortOrder, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID, role: role)
    }
}

private struct BackupTask: Codable {
    let id: UUID
    let title: String
    let details: String?
    let priority: String
    let dueAt: Date?
    let completedAt: Date?
    let sortOrder: Double
    let createdAt: Date
    let modifiedAt: Date
    let projectID: UUID?
    let columnID: UUID?

    init(_ value: WorkspaceTaskValue) {
        id = value.id; title = value.title; details = value.details; priority = value.priority.rawValue
        dueAt = value.dueAt; completedAt = value.completedAt; sortOrder = value.sortOrder
        createdAt = value.createdAt; modifiedAt = value.modifiedAt; projectID = value.projectID; columnID = value.columnID
    }

    func value() throws -> WorkspaceTaskValue {
        guard let priority = TaskPriority(rawValue: priority) else { throw WorkspaceBackupError.invalidContent }
        return WorkspaceTaskValue(id: id, title: title, details: details, priority: priority, dueAt: dueAt, completedAt: completedAt, sortOrder: sortOrder, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID, columnID: columnID)
    }
}

private struct BackupSubtask: Codable {
    let id: UUID
    let title: String
    let isCompleted: Bool
    let sortOrder: Double
    let createdAt: Date
    let modifiedAt: Date
    let taskID: UUID?

    init(_ value: SubtaskValue) {
        id = value.id; title = value.title; isCompleted = value.isCompleted; sortOrder = value.sortOrder
        createdAt = value.createdAt; modifiedAt = value.modifiedAt; taskID = value.taskID
    }

    var value: SubtaskValue {
        SubtaskValue(id: id, title: title, isCompleted: isCompleted, sortOrder: sortOrder, createdAt: createdAt, modifiedAt: modifiedAt, taskID: taskID)
    }
}

private struct BackupTag: Codable {
    let id: UUID
    let name: String
    let colorValue: String
    let createdAt: Date
    let modifiedAt: Date

    init(_ value: TagValue) {
        id = value.id; name = value.name; colorValue = value.colorValue; createdAt = value.createdAt; modifiedAt = value.modifiedAt
    }

    var value: TagValue {
        TagValue(id: id, name: name, colorValue: colorValue, createdAt: createdAt, modifiedAt: modifiedAt)
    }
}

private struct BackupTaskTag: Codable {
    let id: UUID
    let createdAt: Date
    let modifiedAt: Date
    let taskID: UUID?
    let tagID: UUID?

    init(_ value: TaskTagValue) {
        id = value.id; createdAt = value.createdAt; modifiedAt = value.modifiedAt; taskID = value.taskID; tagID = value.tagID
    }

    var value: TaskTagValue {
        TaskTagValue(id: id, createdAt: createdAt, modifiedAt: modifiedAt, taskID: taskID, tagID: tagID)
    }
}

private struct BackupNoteTag: Codable {
    let id: UUID
    let createdAt: Date
    let modifiedAt: Date
    let noteID: UUID?
    let tagID: UUID?

    init(_ value: NoteTagValue) {
        id = value.id; createdAt = value.createdAt; modifiedAt = value.modifiedAt; noteID = value.noteID; tagID = value.tagID
    }

    var value: NoteTagValue {
        NoteTagValue(id: id, createdAt: createdAt, modifiedAt: modifiedAt, noteID: noteID, tagID: tagID)
    }
}

private struct BackupNote: Codable {
    let id: UUID
    let title: String
    let markdown: String
    let createdAt: Date
    let modifiedAt: Date
    let projectID: UUID?

    init(_ value: NoteValue) {
        id = value.id; title = value.title; markdown = value.markdown; createdAt = value.createdAt
        modifiedAt = value.modifiedAt; projectID = value.projectID
    }

    var value: NoteValue {
        NoteValue(id: id, title: title, markdown: markdown, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID)
    }
}

private struct BackupEvent: Codable {
    let id: UUID
    let title: String
    let details: String?
    let startsAt: Date
    let endsAt: Date
    let isAllDay: Bool
    let recurrenceValue: String?
    let createdAt: Date
    let modifiedAt: Date
    let projectID: UUID?

    init(_ value: CalendarEventValue) {
        id = value.id; title = value.title; details = value.details; startsAt = value.startsAt; endsAt = value.endsAt
        isAllDay = value.isAllDay; recurrenceValue = value.recurrenceValue; createdAt = value.createdAt
        modifiedAt = value.modifiedAt; projectID = value.projectID
    }

    var value: CalendarEventValue {
        CalendarEventValue(id: id, title: title, details: details, startsAt: startsAt, endsAt: endsAt, isAllDay: isAllDay, recurrenceValue: recurrenceValue, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID)
    }
}

private struct BackupAttachment: Codable {
    let id: UUID
    let fileName: String
    let mediaType: String
    let byteCount: Int64
    let checksum: String
    let createdAt: Date
    let modifiedAt: Date
    let projectID: UUID?
    let taskID: UUID?
    let noteID: UUID?

    init(_ value: AttachmentValue, byteCount: Int64) {
        id = value.id; fileName = value.fileName; mediaType = value.mediaType; self.byteCount = byteCount
        checksum = value.checksum; createdAt = value.createdAt; modifiedAt = value.modifiedAt
        projectID = value.projectID; taskID = value.taskID; noteID = value.noteID
    }

    var value: AttachmentValue {
        AttachmentValue(id: id, fileName: fileName, mediaType: mediaType, byteCount: byteCount, checksum: checksum, data: nil, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID, taskID: taskID, noteID: noteID)
    }
}
