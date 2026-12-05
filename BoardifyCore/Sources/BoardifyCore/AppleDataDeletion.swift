import CloudKit
import Foundation
import OSLog

/// What the Apple workspace synced to iCloud, apart from the canonical record: the record zone
/// SwiftData mirrors the cloud store into.
protocol AppleWorkspaceContentDeleting: Sendable {
    /// Missing content counts as deleted. Throws `CanonicalAppleWorkspaceGatewayError`.
    func deleteContent() async throws
    func hasContent() async throws -> Bool
}

struct CloudKitAppleWorkspaceContent: AppleWorkspaceContentDeleting {
    /// The zone `NSPersistentCloudKitContainer` creates in the private database.
    static let zoneName = "com.apple.coredata.cloudkit.zone"

    private let containerIdentifier: String

    init(containerIdentifier: String = BuildInfo.cloudKitContainerIdentifier) {
        self.containerIdentifier = containerIdentifier
    }

    /// Reached only when content is checked or deleted: a container needs the iCloud
    /// entitlement, which a process that merely assembles the app, such as a test, lacks.
    private var database: CKDatabase {
        CKContainer(identifier: containerIdentifier).privateCloudDatabase
    }

    private var zoneID: CKRecordZone.ID {
        CKRecordZone.ID(zoneName: Self.zoneName, ownerName: CKCurrentUserDefaultName)
    }

    func deleteContent() async throws {
        do {
            _ = try await database.deleteRecordZone(withID: zoneID)
        } catch let error as CKError where Self.meansMissingZone(error.code) {
            return
        } catch let error as CKError {
            throw CloudKitCanonicalAppleWorkspaceGateway.classify(error.code)
        } catch {
            throw CanonicalAppleWorkspaceGatewayError.other
        }
    }

    func hasContent() async throws -> Bool {
        do {
            _ = try await database.recordZone(for: zoneID)
            return true
        } catch let error as CKError where Self.meansMissingZone(error.code) {
            return false
        } catch let error as CKError {
            throw CloudKitCanonicalAppleWorkspaceGateway.classify(error.code)
        } catch {
            throw CanonicalAppleWorkspaceGatewayError.other
        }
    }

    static func meansMissingZone(_ code: CKError.Code) -> Bool {
        code == .zoneNotFound || code == .userDeletedZone
    }
}

public enum AppleDataDeletionError: Error, Equatable, Sendable {
    /// Sign in with Apple or the device's iCloud account is not available.
    case notReady
    /// Another step, such as a backup, holds the workspace.
    case busy
    /// iCloud could not be reached; nothing is lost by trying again.
    case temporarilyUnavailable
    /// The server no longer names the workspace the user confirmed; nothing was deleted.
    case workspaceChanged
    case failed
}

/// The steps of deleting the Apple data that happen in iCloud.
@MainActor
public protocol AppleDataDeleting {
    /// Marks this workspace as deleted for every device, closes it on this one and deletes its
    /// content in iCloud. Only the workspace the user confirmed is deleted: if the server names
    /// another one or none, nothing happens. Each step can be repeated; throws
    /// `AppleDataDeletionError`.
    func deleteCloudData(of workspaceID: UUID) async throws
    /// Deletes content a device uploaded again after the deletion, but only while the mark of
    /// this workspace still stands: a new workspace is never touched.
    func deleteLeftoverContent(of mark: AppleWorkspaceDeletionMark) async throws
}

@MainActor
public final class AppleCloudDataDeleter: AppleDataDeleting {
    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "AppleProfile")
    private let canonicalWorkspaceStore: CanonicalAppleWorkspaceStore
    private let content: any AppleWorkspaceContentDeleting
    private let closeAppleWorkspace: () throws -> Void

    public convenience init(
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore,
        closeAppleWorkspace: @escaping () throws -> Void
    ) {
        self.init(
            canonicalWorkspaceStore: canonicalWorkspaceStore,
            content: CloudKitAppleWorkspaceContent(),
            closeAppleWorkspace: closeAppleWorkspace
        )
    }

    init(
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore,
        content: any AppleWorkspaceContentDeleting,
        closeAppleWorkspace: @escaping () throws -> Void
    ) {
        self.canonicalWorkspaceStore = canonicalWorkspaceStore
        self.content = content
        self.closeAppleWorkspace = closeAppleWorkspace
    }

    /// The order matters (two-device probe, 12 Oct 2026): a device with the workspace open
    /// creates the deleted zone again within seconds and uploads its copy. So the mark comes
    /// first, the workspace closes, and only then the content goes.
    public func deleteCloudData(of workspaceID: UUID) async throws {
        let mark: AppleWorkspaceDeletionMark
        do {
            switch try await canonicalWorkspaceStore.fetchWorkspaceState() {
            case let .active(profile) where profile.id == workspaceID:
                mark = try await canonicalWorkspaceStore.markWorkspaceDeleted(forProfileID: workspaceID)
            case let .deleted(standing) where standing.workspaceID == workspaceID:
                mark = standing
            case .active, .deleted, .missing:
                throw AppleDataDeletionError.workspaceChanged
            }
        } catch let error as AppleDataDeletionError {
            throw error
        } catch CanonicalAppleWorkspaceStoreError.canonicalProfileMismatch {
            throw AppleDataDeletionError.workspaceChanged
        } catch {
            throw Self.deletionError(for: error)
        }
        do {
            try closeAppleWorkspace()
        } catch {
            Self.logger.error("The Apple workspace could not be closed before deleting its content: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            throw AppleDataDeletionError.failed
        }
        try await removeContent(under: mark)
    }

    public func deleteLeftoverContent(of mark: AppleWorkspaceDeletionMark) async throws {
        try await removeContent(under: mark)
    }

    /// A write that was still on its way can create the zone again, so its absence is checked
    /// and the deletion repeated once. The zone is the same for every workspace of the account,
    /// so the mark is read again right before each deletion: once a new workspace replaced it,
    /// the content is that workspace's and stays. CloudKit cannot tie the two together, so a
    /// new workspace created in the moment between that read and the deletion can still lose
    /// what it had uploaded; the device that created it holds the data and uploads it again.
    private func removeContent(under mark: AppleWorkspaceDeletionMark) async throws {
        do {
            guard try await stands(mark) else { return }
            try await content.deleteContent()
            guard try await content.hasContent() else { return }
            guard try await stands(mark) else { return }
            try await content.deleteContent()
            guard try await content.hasContent() == false else {
                Self.logger.error("The Apple workspace content is back in iCloud after deleting it twice")
                throw AppleDataDeletionError.failed
            }
        } catch let error as AppleDataDeletionError {
            throw error
        } catch {
            throw Self.deletionError(for: error)
        }
    }

    private func stands(_ mark: AppleWorkspaceDeletionMark) async throws -> Bool {
        guard case let .deleted(current) = try await canonicalWorkspaceStore.fetchWorkspaceState() else {
            return false
        }
        return current.workspaceID == mark.workspaceID
    }

    static func deletionError(for error: any Error) -> AppleDataDeletionError {
        let gatewayError: CanonicalAppleWorkspaceGatewayError? = switch error {
        case let error as CanonicalAppleWorkspaceGatewayError: error
        case CanonicalAppleWorkspaceStoreError.gateway(let error): error
        default: nil
        }
        logger.error("Deleting the Apple data stopped: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
        switch gatewayError {
        case .networkUnavailable, .serviceUnavailable, .rateLimited, .responseLost:
            return .temporarilyUnavailable
        case .accountUnavailable:
            return .notReady
        case .serverRecordChanged, .other, nil:
            return .failed
        }
    }
}
