import CryptoKit
import Foundation

public struct WorkspaceSnapshotFingerprint: Equatable, Hashable, Sendable {
    /// v3 adds the tags on notes; v2 added the column role. Stored fingerprints of the older
    /// versions stay checkable with what they covered.
    public static let formatVersion = "v3"
    public static let legacyFormatVersion = "v1"
    static let supportedFormatVersions = [formatVersion, "v2", legacyFormatVersion]
    public let rawValue: String

    public init(for snapshot: WorkspaceSnapshot) throws {
        self = try Self.hash(snapshot, formatVersion: Self.formatVersion)
    }

    init?(rawValue: String) {
        guard Self.isValid(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    public func matches(_ snapshot: WorkspaceSnapshot) throws -> Bool {
        try Self.hash(snapshot, formatVersion: parsedFormatVersion) == self
    }

    var parsedFormatVersion: String {
        String(rawValue.prefix(while: { $0 != ":" }))
    }

    static func hash(
        _ snapshot: WorkspaceSnapshot,
        formatVersion: String
    ) throws -> WorkspaceSnapshotFingerprint {
        try WorkspaceSnapshotRepository.validate(snapshot)
        var encoder = FingerprintEncoder(includesColumnRole: formatVersion != legacyFormatVersion)
        encoder.string(formatVersion)
        encoder.projects(snapshot.projects)
        encoder.boardColumns(snapshot.boardColumns)
        encoder.tasks(snapshot.tasks)
        encoder.subtasks(snapshot.subtasks)
        encoder.tags(snapshot.tags)
        encoder.taskTags(snapshot.taskTags)
        if formatVersion != legacyFormatVersion, formatVersion != "v2" {
            encoder.noteTags(snapshot.noteTags)
        }
        encoder.notes(snapshot.notes)
        encoder.calendarEvents(snapshot.calendarEvents)
        encoder.attachments(snapshot.attachments)
        let digest = encoder.finalize()
        return WorkspaceSnapshotFingerprint(
            validatedRawValue: "\(formatVersion):" + digest.map { String(format: "%02x", $0) }.joined()
        )
    }

    private init(validatedRawValue: String) {
        rawValue = validatedRawValue
    }

    static func isValid(_ value: String) -> Bool {
        for version in supportedFormatVersions {
            let prefix = "\(version):"
            guard value.hasPrefix(prefix), value.count == prefix.count + 64 else { continue }
            return value.dropFirst(prefix.count).unicodeScalars.allSatisfy { scalar in
                (48...57).contains(scalar.value) || (97...102).contains(scalar.value)
            }
        }
        return false
    }
}

private struct FingerprintEncoder {
    private var hasher = SHA256()
    private let includesColumnRole: Bool

    init(includesColumnRole: Bool) {
        self.includesColumnRole = includesColumnRole
    }

    mutating func finalize() -> SHA256.Digest {
        hasher.finalize()
    }

    mutating func append(_ value: UInt8) {
        hasher.update(data: Data([value]))
    }

    mutating func string(_ value: String) {
        bytes(Data(value.utf8))
    }
    mutating func optionalString(_ value: String?) {
        guard let value else {
            append(0)
            return
        }
        append(1)
        string(value)
    }
    mutating func uuid(_ value: UUID) {
        string(value.uuidString)
    }
    mutating func optionalUUID(_ value: UUID?) {
        guard let value else {
            append(0)
            return
        }
        append(1)
        uuid(value)
    }
    mutating func date(_ value: Date) {
        integer(value.timeIntervalSinceReferenceDate.bitPattern)
    }
    mutating func optionalDate(_ value: Date?) {
        guard let value else {
            append(0)
            return
        }
        append(1)
        date(value)
    }
    mutating func double(_ value: Double) {
        integer(value.bitPattern)
    }

    mutating func bool(_ value: Bool) {
        append(value ? 1 : 0)
    }

    mutating func int64(_ value: Int64) {
        integer(UInt64(bitPattern: value))
    }

    mutating func bytes(_ value: Data) {
        integer(UInt64(value.count))
        hasher.update(data: value)
    }

    mutating func integer(_ value: UInt64) {
        var value = value.bigEndian
        withUnsafeBytes(of: &value) { hasher.update(bufferPointer: $0) }
    }

    mutating func optionalData(_ value: Data?) {
        guard let value else {
            append(0)
            return
        }
        append(1)
        bytes(value)
    }

    mutating func projects(_ values: [ProjectValue]) {
        collection(values, id: \.id) { encoder, value in
            encoder.uuid(value.id); encoder.string(value.title); encoder.optionalString(value.details)
            encoder.double(value.sortOrder); encoder.bool(value.isArchived); encoder.date(value.createdAt); encoder.date(value.modifiedAt)
        }
    }
    mutating func boardColumns(_ values: [BoardColumnValue]) {
        collection(values, id: \.id) { encoder, value in
            encoder.uuid(value.id); encoder.string(value.title); encoder.double(value.sortOrder); encoder.date(value.createdAt); encoder.date(value.modifiedAt); encoder.optionalUUID(value.projectID)
            if encoder.includesColumnRole {
                encoder.string(value.role.rawValue)
            }
        }
    }
    mutating func tasks(_ values: [WorkspaceTaskValue]) {
        collection(values, id: \.id) { encoder, value in
            encoder.uuid(value.id); encoder.string(value.title); encoder.optionalString(value.details); encoder.string(value.priority.rawValue); encoder.optionalDate(value.dueAt); encoder.optionalDate(value.completedAt); encoder.double(value.sortOrder); encoder.date(value.createdAt); encoder.date(value.modifiedAt); encoder.optionalUUID(value.projectID); encoder.optionalUUID(value.columnID)
        }
    }
    mutating func subtasks(_ values: [SubtaskValue]) {
        collection(values, id: \.id) { encoder, value in
            encoder.uuid(value.id); encoder.string(value.title); encoder.bool(value.isCompleted); encoder.double(value.sortOrder); encoder.date(value.createdAt); encoder.date(value.modifiedAt); encoder.optionalUUID(value.taskID)
        }
    }
    mutating func tags(_ values: [TagValue]) {
        collection(values, id: \.id) { encoder, value in
            encoder.uuid(value.id); encoder.string(value.name); encoder.string(value.colorValue); encoder.date(value.createdAt); encoder.date(value.modifiedAt)
        }
    }
    mutating func taskTags(_ values: [TaskTagValue]) {
        collection(values, id: \.id) { encoder, value in
            encoder.uuid(value.id); encoder.date(value.createdAt); encoder.date(value.modifiedAt); encoder.optionalUUID(value.taskID); encoder.optionalUUID(value.tagID)
        }
    }
    mutating func noteTags(_ values: [NoteTagValue]) {
        collection(values, id: \.id) { encoder, value in
            encoder.uuid(value.id); encoder.date(value.createdAt); encoder.date(value.modifiedAt); encoder.optionalUUID(value.noteID); encoder.optionalUUID(value.tagID)
        }
    }
    mutating func notes(_ values: [NoteValue]) {
        collection(values, id: \.id) { encoder, value in
            encoder.uuid(value.id); encoder.string(value.title); encoder.string(value.markdown); encoder.date(value.createdAt); encoder.date(value.modifiedAt); encoder.optionalUUID(value.projectID)
        }
    }
    mutating func calendarEvents(_ values: [CalendarEventValue]) {
        collection(values, id: \.id) { encoder, value in
            encoder.uuid(value.id); encoder.string(value.title); encoder.optionalString(value.details); encoder.date(value.startsAt); encoder.date(value.endsAt); encoder.bool(value.isAllDay); encoder.optionalString(value.recurrenceValue); encoder.date(value.createdAt); encoder.date(value.modifiedAt); encoder.optionalUUID(value.projectID)
        }
    }
    mutating func attachments(_ values: [AttachmentValue]) {
        collection(values, id: \.id) { encoder, value in
            encoder.uuid(value.id); encoder.string(value.fileName); encoder.string(value.mediaType); encoder.int64(value.byteCount); encoder.string(value.checksum); encoder.optionalData(value.data); encoder.date(value.createdAt); encoder.date(value.modifiedAt); encoder.optionalUUID(value.projectID); encoder.optionalUUID(value.taskID); encoder.optionalUUID(value.noteID)
        }
    }

    mutating func collection<T>(
        _ values: [T],
        id: (T) -> UUID,
        _ write: (inout FingerprintEncoder, T) -> Void
    ) {
        let sorted = values.sorted { id($0).uuidString < id($1).uuidString }
        integer(UInt64(sorted.count))
        for value in sorted {
            write(&self, value)
        }
    }
}
