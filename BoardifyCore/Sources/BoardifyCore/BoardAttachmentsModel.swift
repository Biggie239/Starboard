import Foundation
import Observation
import OSLog
import UniformTypeIdentifiers

/// Where an import started: the task or note and the workspace that was active then.
public struct AttachmentImportTarget {
    public let owner: AttachmentOwner
    fileprivate let repositories: WorkspaceRepositories
}

/// Attachment list of one task or note, as the detail and note surfaces show it.
///
/// Imports carry an `AttachmentImportTarget` taken when the user picks: an import that
/// finishes after the user moved on still lands on the task or note it was started for,
/// and is refused if another profile has become active in the meantime.
@MainActor
@Observable
public final class BoardAttachmentsModel {
    public private(set) var owner: AttachmentOwner?
    public private(set) var attachments: [AttachmentValue] = []
    /// Attachments whose bytes are still on their way from iCloud.
    public private(set) var unavailableIDs: Set<UUID> = []
    public private(set) var loadState: BoardSurfaceLoadState = .ready
    public private(set) var availability: BoardMutationAvailability = .writable
    public private(set) var lastError: BoardRepositoryError?
    /// Grows with every stored or deleted attachment, so the board can refresh its counts.
    public private(set) var mutationRevision = 0

    public var canMutate: Bool { availability == .writable && owner != nil }

    public var presentsError: Bool {
        get { lastError != nil }
        set {
            if newValue == false {
                lastError = nil
            }
        }
    }

    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "Attachments")

    private let session: ProfileSession
    private let previewRoot: URL
    private let listing: @MainActor (AttachmentOwner) throws -> AttachmentListing
    /// This model's own preview folder; other windows have their own.
    private var previewFolder: URL?
    /// Identifies the view instance that last claimed this shared attachment list, so a
    /// delayed `onDisappear` from an earlier view (even for the same task) cannot clear it.
    private var activePresentationID: UUID?

    public convenience init(
        session: ProfileSession,
        previewRoot: URL = AttachmentTemporaryFiles.previewRoot,
        importRoot: URL = AttachmentTemporaryFiles.importRoot
    ) {
        self.init(session: session, previewRoot: previewRoot, importRoot: importRoot) { owner in
            try session.repositories.board.fetchAttachmentListing(for: owner)
        }
    }

    init(
        session: ProfileSession,
        previewRoot: URL,
        importRoot: URL = AttachmentTemporaryFiles.importRoot,
        listing: @escaping @MainActor (AttachmentOwner) throws -> AttachmentListing
    ) {
        self.session = session
        self.previewRoot = previewRoot
        self.listing = listing
        // Copies left behind by an earlier run are not needed anymore.
        for root in [previewRoot, importRoot] {
            do {
                try AttachmentTemporaryFiles.removeAbandonedFolders(in: root)
            } catch {
                Self.logger.error("Abandoned attachment copies could not be removed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            }
        }
    }

    /// The current task or note together with the active workspace, for an import.
    public func importTarget() -> AttachmentImportTarget? {
        owner.map { AttachmentImportTarget(owner: $0, repositories: session.repositories) }
    }

    public func show(owner: AttachmentOwner?) {
        activePresentationID = owner == nil ? nil : UUID()
        applyOwner(owner)
    }

    /// Shows `owner`'s attachments for a specific view presentation. Pair with
    /// `hide(presentationID:)` so a replaced view's late disappear cannot clear a newer view.
    public func show(owner: AttachmentOwner, presentationID: UUID) {
        activePresentationID = presentationID
        applyOwner(owner)
    }

    /// Clears the attachment list only if `presentationID` is still the active presentation.
    public func hide(presentationID: UUID) {
        guard activePresentationID == presentationID else { return }
        activePresentationID = nil
        applyOwner(nil)
    }

    private func applyOwner(_ owner: AttachmentOwner?) {
        if owner != self.owner {
            attachments = []
            unavailableIDs = []
            lastError = nil
            endPreview()
        }
        self.owner = owner
        reload()
    }

    public func reload() {
        availability = session.boardMutationAvailability.availability()
        guard let owner else {
            attachments = []
            unavailableIDs = []
            loadState = .ready
            return
        }
        do {
            let result = try listing(owner)
            attachments = result.attachments
            unavailableIDs = result.unavailableIDs
            loadState = .ready
        } catch {
            attachments = []
            unavailableIDs = []
            loadState = .failed
        }
    }

    public func add(to target: AttachmentImportTarget, fileName: String, mediaType: String, data: Data) {
        lastError = store(to: target, fileName: fileName, mediaType: mediaType, data: data)
    }

    /// Reads a file for `target` without ever holding more than the attachment limit.
    /// `fileName` replaces the file's own name, for example for picked photos.
    public func importFile(at url: URL, to target: AttachmentImportTarget, fileName: String? = nil) {
        lastError = storeFile(at: url, to: target, fileName: fileName)
    }

    /// Stores a file and returns why it failed instead of showing it.
    func storeFile(at url: URL, to target: AttachmentImportTarget, fileName: String?) -> BoardRepositoryError? {
        guard target.repositories === session.repositories else {
            return .attachmentProfileChanged
        }
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }
        let data: Data
        do {
            data = try Self.readCapped(from: url, limit: WorkspaceBackupLimits.maximumAttachmentSize)
        } catch let error as BoardRepositoryError {
            return error
        } catch {
            return .attachmentImportFailed
        }
        let name = fileName ?? url.lastPathComponent
        let fileExtension = (name as NSString).pathExtension
        let mediaType = UTType(filenameExtension: fileExtension)?.preferredMIMEType ?? "application/octet-stream"
        return store(to: target, fileName: name, mediaType: mediaType, data: data)
    }

    /// Shows how a group of imports ended: its first failure, or none.
    func finishImportGroup(failure: BoardRepositoryError?) {
        lastError = failure
    }

    /// A picked photo could not be loaded.
    public func reportImportFailure() {
        lastError = .attachmentImportFailed
    }

    /// A picked photo was refused because it is larger than the attachment limit.
    public func reportTooLarge() {
        lastError = .attachmentTooLarge
    }

    public func delete(id: UUID) {
        endPreview()
        lastError = perform {
            try session.repositories.board.deleteAttachment(id: id)
        }
    }

    /// Writes the attachment to a private temporary file for Quick Look and sharing.
    /// Only one preview copy exists at a time; `endPreview()` removes it.
    /// Returns `nil` and reports the reason when the bytes are not available.
    public func previewFile(for id: UUID) -> URL? {
        guard let attachment = attachments.first(where: { $0.id == id }) else {
            lastError = .attachmentNotFound(id)
            return nil
        }
        endPreview()
        do {
            guard let data = try session.repositories.board.attachmentData(id: id) else {
                unavailableIDs.insert(id)
                lastError = .attachmentUnavailable(id)
                return nil
            }
            unavailableIDs.remove(id)
            let folder = try AttachmentTemporaryFiles.makePrivateFolder(in: previewRoot)
            previewFolder = folder
            let url = folder.appendingPathComponent(attachment.fileName)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return url
        } catch let error as BoardRepositoryError {
            lastError = error
            return nil
        } catch {
            endPreview()
            lastError = .attachmentImportFailed
            return nil
        }
    }

    /// Removes this model's preview copy once Quick Look is closed or the context changes.
    public func endPreview() {
        guard let folder = previewFolder else { return }
        previewFolder = nil
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            Self.logger.error("Preview copies could not be removed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
        }
    }

    /// Reads at most `limit` bytes and refuses the file as soon as it turns out larger,
    /// whether or not the file reports its size up front.
    static func readCapped(from url: URL, limit: Int) throws -> Data {
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit {
            throw BoardRepositoryError.attachmentTooLarge
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: AttachmentTemporaryFiles.chunkSize), chunk.isEmpty == false {
            guard data.count + chunk.count <= limit else {
                throw BoardRepositoryError.attachmentTooLarge
            }
            data.append(chunk)
        }
        return data
    }

    private func store(to target: AttachmentImportTarget, fileName: String, mediaType: String, data: Data) -> BoardRepositoryError? {
        guard target.repositories === session.repositories else {
            return .attachmentProfileChanged
        }
        return perform {
            try target.repositories.board.addAttachment(to: target.owner, fileName: fileName, mediaType: mediaType, data: data)
        }
    }

    /// Runs a mutation, refreshes the list and returns why it failed, if it did.
    private func perform(_ mutation: () throws -> Void) -> BoardRepositoryError? {
        availability = session.boardMutationAvailability.availability()
        defer { reload() }
        do {
            try mutation()
            mutationRevision += 1
            return nil
        } catch let error as BoardRepositoryError {
            return error
        } catch {
            return .attachmentImportFailed
        }
    }
}

/// Several files imported as one step, such as a multi-file drop or file selection.
/// Every file is tried; the first failure is shown when the group finishes, so a later
/// file that is stored cannot clear it.
@MainActor
public struct AttachmentImportGroup {
    private let model: BoardAttachmentsModel
    private let target: AttachmentImportTarget
    private var firstFailure: BoardRepositoryError?

    public init(model: BoardAttachmentsModel, target: AttachmentImportTarget) {
        self.model = model
        self.target = target
    }

    /// Reads and stores one file of the group; `fileName` replaces the file's own name.
    public mutating func importFile(at url: URL, fileName: String? = nil) {
        if let failure = model.storeFile(at: url, to: target, fileName: fileName) {
            recordFailure(failure)
        }
    }

    /// A file of the group that could not be handed over, such as a failed drop item.
    public mutating func recordFailure(_ failure: BoardRepositoryError) {
        firstFailure = firstFailure ?? failure
    }

    public func finish() {
        model.finishImportGroup(failure: firstFailure)
    }
}

extension AttachmentValue: Identifiable {}
