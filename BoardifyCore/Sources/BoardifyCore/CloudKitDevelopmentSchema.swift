#if DEBUG
import CloudKit
import CoreData
import Foundation
import OSLog
import SwiftData

/// Creates every record type and field Boardify can write in the CloudKit development
/// environment.
///
/// CloudKit adds a field to the development schema only when a record first carries a value for
/// it, and production accepts no field the deployed schema lacks. A field no test happened to
/// fill would therefore be missing after the promotion. A debug build started with
/// `-BoardifyInitializeCloudKitSchema YES` closes that gap before the schema is promoted.
public enum CloudKitDevelopmentSchema {
    public static let launchArgument = "BoardifyInitializeCloudKitSchema"

    /// The record the profile fields are written to; never the canonical workspace record.
    static let profileRecordName = "boardify.schema-initializer.v1"

    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "SchemaInitializer")

    /// Runs when the process was started with the launch argument; the outcome goes to the log.
    ///
    /// Blocks until the mirrored model is done, so that the app opens its own cloud store only
    /// afterwards and two mirrors never sync side by side. Returns `false` when the run failed:
    /// its store may still be loaded, so the launch must not go on to the cloud store.
    public static func initializeIfRequested() -> Bool {
        initializeIfRequested(
            arguments: ProcessInfo.processInfo.arguments,
            initializeMirror: {
                try withTemporaryStore(cloudKitContainerIdentifier: BuildInfo.cloudKitContainerIdentifier) { container in
                    try container.initializeCloudKitSchema()
                }
            },
            initializeProfile: initializeProfileRecord
        )
    }

    static func initializeIfRequested(
        arguments: [String],
        initializeMirror: () throws -> Void,
        initializeProfile: @escaping @Sendable () async throws -> Void
    ) -> Bool {
        guard isRequested(arguments: arguments) else { return true }
        logger.notice("Schema initialization started")
        do {
            try initializeMirror()
        } catch {
            logger.error("Schema initialization failed: \(String(describing: error), privacy: .public)")
            return false
        }
        Task.detached(priority: .userInitiated) {
            do {
                try await initializeProfile()
                logger.notice("Schema initialization finished")
            } catch {
                logger.error("Schema initialization failed: \(String(describing: error), privacy: .public)")
            }
        }
        return true
    }

    /// Only the argument pair of this very launch counts; a stored default of the same name
    /// must never start a run.
    static func isRequested(arguments: [String]) -> Bool {
        guard let index = arguments.firstIndex(of: "-\(launchArgument)"),
              arguments.indices.contains(index + 1)
        else { return false }
        return arguments[index + 1] == "YES"
    }

    /// The model the cloud store mirrors, as Core Data sees it.
    static func managedObjectModel() throws -> NSManagedObjectModel {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: BoardifySchemaV1_2.models) else {
            throw CloudKitDevelopmentSchemaError.modelUnavailable
        }
        return model
    }

    /// Hands `body` a container on a store of its own, so the cloud store of the app stays
    /// untouched, and unloads that store on every way out before its files go. A store that
    /// could not be unloaded keeps its files and fails the run. With a container identifier the
    /// run leaves the record zone of the mirror behind, empty if it was missing.
    static func withTemporaryStore(
        cloudKitContainerIdentifier: String?,
        unload: (NSPersistentStoreCoordinator) throws -> Void = removeAllStores,
        _ body: (NSPersistentCloudKitContainer) throws -> Void
    ) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifySchemaInitializer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let description = NSPersistentStoreDescription(url: directory.appendingPathComponent("Schema.store"))
        description.cloudKitContainerOptions = cloudKitContainerIdentifier.map(
            NSPersistentCloudKitContainerOptions.init(containerIdentifier:)
        )
        description.shouldAddStoreAsynchronously = false

        let container = NSPersistentCloudKitContainer(
            name: "BoardifySchemaInitializer",
            managedObjectModel: try managedObjectModel()
        )
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }

        let outcome = Result { () throws -> Void in
            if let loadError { throw loadError }
            try body(container)
        }
        do {
            try unload(container.persistentStoreCoordinator)
        } catch {
            logger.error(
                "Schema store at \(directory.path, privacy: .public) is still loaded: \(String(describing: error), privacy: .public)"
            )
            try outcome.get()
            throw error
        }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            logger.error(
                "Unloaded schema store at \(directory.path, privacy: .public) was not removed: \(String(describing: error), privacy: .public)"
            )
        }
        try outcome.get()
    }

    static func removeAllStores(from coordinator: NSPersistentStoreCoordinator) throws {
        for store in coordinator.persistentStores {
            try coordinator.remove(store)
        }
    }

    /// Carries every field of the canonical workspace record, under a record name of its own.
    static func profileSchemaRecord(imageFileURL: URL) -> CKRecord {
        CanonicalAppleWorkspaceCloudKitRecordCodec.encode(
            CanonicalAppleWorkspaceRecord(
                recordType: CanonicalAppleWorkspaceRecordCodec.recordType,
                recordName: profileRecordName,
                contractVersion: CanonicalAppleWorkspaceRecordCodec.legacyContractVersion,
                profileID: UUID().uuidString,
                displayName: "Schema",
                imageData: nil,
                transferStatus: CanonicalAppleWorkspaceRecordCodec.deletedStatus,
                transferSourceFingerprint: "schema",
                transferClaimID: UUID().uuidString,
                createdAt: .now,
                modifiedAt: .now
            ),
            imageFileURL: imageFileURL
        )
    }

    /// The canonical workspace record is plain CloudKit, so its optional fields need a record
    /// that carries all of them once. Overwrites a helper record an earlier run left behind.
    private static func initializeProfileRecord() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifySchemaInitializer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let imageURL = directory.appendingPathComponent("image")
        try Data([0]).write(to: imageURL)

        let record = profileSchemaRecord(imageFileURL: imageURL)
        let database = CKContainer(identifier: BuildInfo.cloudKitContainerIdentifier).privateCloudDatabase
        let saved = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
        for result in saved.saveResults.values {
            _ = try result.get()
        }
        do {
            _ = try await database.deleteRecord(withID: record.recordID)
        } catch {
            logger.error(
                "Helper record \(profileRecordName, privacy: .public) is still in the default zone; run again or delete it in the CloudKit Console"
            )
            throw error
        }
    }
}

enum CloudKitDevelopmentSchemaError: Error {
    case modelUnavailable
}
#endif
