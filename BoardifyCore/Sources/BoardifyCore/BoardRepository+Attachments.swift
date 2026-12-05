import CryptoKit
import Foundation
import SwiftData

/// The task or note an attachment belongs to.
public enum AttachmentOwner: Hashable, Sendable {
    case task(UUID)
    case note(UUID)
}

/// Attachments of one owner plus the ones whose bytes have not reached this device yet.
public struct AttachmentListing: Equatable, Sendable {
    public var attachments: [AttachmentValue]
    public var unavailableIDs: Set<UUID>

    public init(attachments: [AttachmentValue] = [], unavailableIDs: Set<UUID> = []) {
        self.attachments = attachments
        self.unavailableIDs = unavailableIDs
    }
}

extension BoardRepository {
    /// Metadata of `owner`'s attachments and which of them still wait for their bytes.
    /// The bytes are never loaded; the check runs as a store query.
    public func fetchAttachmentListing(for owner: AttachmentOwner) throws -> AttachmentListing {
        let attachments = try fetchAttachments(for: owner)
        guard attachments.isEmpty == false else { return AttachmentListing() }
        let context = ModelContext(container)
        let predicate: Predicate<Attachment>
        switch owner {
        case .task(let id):
            predicate = #Predicate { $0.data == nil && $0.byteCount > 0 && $0.task?.id == id }
        case .note(let id):
            predicate = #Predicate { $0.data == nil && $0.byteCount > 0 && $0.note?.id == id }
        }
        let missing = try context.fetch(FetchDescriptor<Attachment>(predicate: predicate)).map(\.id)
        return AttachmentListing(attachments: attachments, unavailableIDs: Set(missing))
    }

    /// Attachments of `owner`, oldest first, as metadata without bytes.
    public func fetchAttachments(for owner: AttachmentOwner) throws -> [AttachmentValue] {
        let context = ModelContext(container)
        let attachments: [Attachment]
        switch owner {
        case .task(let id):
            attachments = try fetchAttachmentTask(id: id, in: context)?.attachments ?? []
        case .note(let id):
            attachments = try fetchAttachmentNote(id: id, in: context)?.attachments ?? []
        }
        return attachments
            .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
            .map { AttachmentValue($0, includingData: false) }
    }

    /// How many attachments each task of `projectID` has, without the bytes. Tasks without
    /// attachments are missing from the result.
    ///
    /// The query asks for the project's tasks and reads their attachments from there. Asking
    /// for attachments by `task?.project?.id` ended the app on iOS 26.5: its store raised
    /// "Unsupported function expression" for that predicate. macOS 26 was not tried.
    public func countTaskAttachments(inProject projectID: UUID) throws -> [UUID: Int] {
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<BoardTask>(predicate: #Predicate { $0.project?.id == projectID })
        descriptor.relationshipKeyPathsForPrefetching = [\.attachments]
        var counts: [UUID: Int] = [:]
        for task in try context.fetch(descriptor) {
            let count = task.attachments?.count ?? 0
            if count > 0 {
                counts[task.id] = count
            }
        }
        return counts
    }

    /// Stores `data` as a new attachment of `owner` and returns its metadata.
    @discardableResult
    public func addAttachment(to owner: AttachmentOwner, fileName: String, mediaType: String, data: Data) throws -> AttachmentValue {
        guard data.count <= WorkspaceBackupLimits.maximumAttachmentSize else {
            throw BoardRepositoryError.attachmentTooLarge
        }
        let timestamp = now()
        return try mutate { context in
            let attachment = Attachment(
                fileName: WorkspaceBackupCoding.sanitizedFileName(fileName),
                mediaType: mediaType,
                byteCount: Int64(data.count),
                checksum: WorkspaceBackupCoding.sha256(data),
                data: data.isEmpty ? nil : data,
                createdAt: timestamp,
                modifiedAt: timestamp
            )
            switch owner {
            case .task(let id):
                guard let task = try fetchAttachmentTask(id: id, in: context) else {
                    throw BoardRepositoryError.taskNotFound(id)
                }
                attachment.task = task
                attachment.project = task.project
            case .note(let id):
                guard let note = try fetchAttachmentNote(id: id, in: context) else {
                    throw BoardRepositoryError.noteNotFound(id)
                }
                attachment.note = note
                attachment.project = note.project
            }
            context.insert(attachment)
            return AttachmentValue(attachment, includingData: false)
        }
    }

    public func deleteAttachment(id: UUID) throws {
        try mutate { context in
            guard let attachment = try fetchAttachment(id: id, in: context) else {
                throw BoardRepositoryError.attachmentNotFound(id)
            }
            context.delete(attachment)
        }
    }

    /// The attachment's bytes, or `nil` while they have not reached this device yet.
    public func attachmentData(id: UUID) throws -> Data? {
        let context = ModelContext(container)
        guard let attachment = try fetchAttachment(id: id, in: context) else {
            throw BoardRepositoryError.attachmentNotFound(id)
        }
        if let data = attachment.data {
            return data
        }
        return attachment.byteCount == 0 ? Data() : nil
    }

    private func fetchAttachment(id: UUID, in context: ModelContext) throws -> Attachment? {
        var descriptor = FetchDescriptor<Attachment>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func fetchAttachmentTask(id: UUID, in context: ModelContext) throws -> BoardTask? {
        var descriptor = FetchDescriptor<BoardTask>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func fetchAttachmentNote(id: UUID, in context: ModelContext) throws -> Note? {
        var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
}
