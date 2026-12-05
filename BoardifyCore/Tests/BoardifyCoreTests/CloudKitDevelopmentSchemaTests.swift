#if DEBUG
import CloudKit
import CoreData
import Foundation
import Testing
@testable import BoardifyCore

struct CloudKitDevelopmentSchemaTests {
    @Test("the schema initializer covers every entity the cloud store mirrors")
    func modelCoversTheStoreSchema() throws {
        let model = try CloudKitDevelopmentSchema.managedObjectModel()

        #expect(
            Set(model.entities.compactMap(\.name))
                == Set(WorkspaceStoreFactory.schema.entities.map(\.name))
        )
    }

    @Test("only the argument pair of the launch starts the schema initializer")
    func onlyTheLaunchArgumentStartsARun() {
        let flag = "-" + CloudKitDevelopmentSchema.launchArgument

        #expect(CloudKitDevelopmentSchema.isRequested(arguments: ["Boardify", flag, "YES"]))
        #expect(CloudKitDevelopmentSchema.isRequested(arguments: ["Boardify"]) == false)
        #expect(CloudKitDevelopmentSchema.isRequested(arguments: ["Boardify", flag]) == false)
        #expect(CloudKitDevelopmentSchema.isRequested(arguments: ["Boardify", flag, "NO"]) == false)
        #expect(CloudKitDevelopmentSchema.isRequested(arguments: ["Boardify", "-BoardifyOther", "YES"]) == false)
    }

    @Test("the temporary store is unloaded and removed when the run fails")
    func failedRunLeavesNoStore() throws {
        struct Failure: Error {}
        var container: NSPersistentCloudKitContainer?
        var storeURL: URL?

        #expect(throws: Failure.self) {
            try CloudKitDevelopmentSchema.withTemporaryStore(cloudKitContainerIdentifier: nil) { loaded in
                container = loaded
                storeURL = loaded.persistentStoreCoordinator.persistentStores.first?.url
                throw Failure()
            }
        }

        let url = try #require(storeURL)
        #expect(container?.persistentStoreCoordinator.persistentStores.isEmpty == true)
        #expect(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) == false)
    }

    @Test("a store that cannot be unloaded keeps its files and fails the run")
    func unloadFailureFailsTheRun() throws {
        struct UnloadFailure: Error {}
        struct BodyFailure: Error {}
        var directory: URL?
        var coordinator: NSPersistentStoreCoordinator?
        defer {
            if let coordinator { try? CloudKitDevelopmentSchema.removeAllStores(from: coordinator) }
            if let directory { try? FileManager.default.removeItem(at: directory) }
        }

        #expect(throws: UnloadFailure.self) {
            try CloudKitDevelopmentSchema.withTemporaryStore(
                cloudKitContainerIdentifier: nil,
                unload: { _ in throw UnloadFailure() }
            ) { loaded in
                coordinator = loaded.persistentStoreCoordinator
                directory = loaded.persistentStoreCoordinator.persistentStores.first?.url?.deletingLastPathComponent()
            }
        }
        #expect(FileManager.default.fileExists(atPath: try #require(directory).path))

        // The failure of the run itself stays the one that is reported.
        #expect(throws: BodyFailure.self) {
            try CloudKitDevelopmentSchema.withTemporaryStore(
                cloudKitContainerIdentifier: nil,
                unload: { coordinator in
                    try CloudKitDevelopmentSchema.removeAllStores(from: coordinator)
                    throw UnloadFailure()
                }
            ) { _ in throw BodyFailure() }
        }
    }

    @Test("a failed run stops the launch and never writes the helper record")
    func failedRunStopsTheLaunch() async throws {
        struct Failure: Error {}
        let flag = "-" + CloudKitDevelopmentSchema.launchArgument
        let (profileRuns, continuation) = AsyncStream.makeStream(of: Void.self)

        let failed = CloudKitDevelopmentSchema.initializeIfRequested(
            arguments: ["Boardify", flag, "YES"],
            initializeMirror: { throw Failure() },
            initializeProfile: { continuation.yield() }
        )
        #expect(failed == false)

        let succeeded = CloudKitDevelopmentSchema.initializeIfRequested(
            arguments: ["Boardify", flag, "YES"],
            initializeMirror: {},
            initializeProfile: {
                continuation.yield()
                continuation.finish()
            }
        )
        #expect(succeeded)

        var runs = 0
        for await _ in profileRuns { runs += 1 }
        #expect(runs == 1)
    }

    @Test("a launch without the argument starts nothing and goes on")
    func launchWithoutArgumentGoesOn() {
        let goesOn = CloudKitDevelopmentSchema.initializeIfRequested(
            arguments: ["Boardify"],
            initializeMirror: { Issue.record("must not run") },
            initializeProfile: { Issue.record("must not run") }
        )
        #expect(goesOn)
    }

    @Test("the helper record carries every field of the canonical workspace record")
    func helperRecordCarriesEveryField() {
        let record = CloudKitDevelopmentSchema.profileSchemaRecord(
            imageFileURL: URL(fileURLWithPath: "/tmp/boardify-schema-image")
        )

        #expect(record.recordType == CanonicalAppleWorkspaceRecordCodec.recordType)
        #expect(
            Set(record.allKeys()) == [
                "contractVersion", "profileID", "displayName", "transferStatus",
                "transferSourceFingerprint", "transferClaimID", "createdAt", "modifiedAt", "image",
            ]
        )
    }

    @Test("the schema initializer never writes the canonical workspace record")
    func profileRecordIsNotTheCanonicalRecord() {
        #expect(CloudKitDevelopmentSchema.profileRecordName != CanonicalAppleWorkspaceRecordCodec.recordName)
    }
}
#endif
