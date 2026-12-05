import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

@MainActor
struct CloudStoreBindingTests {
    @Test("a new store is unbound until bound, then names its workspace")
    func newStoreRoundTrip() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // The local store is no part of the cloud store.
        try Data("local".utf8).write(to: directory.appendingPathComponent("Local.store"))
        let storeURL = directory.appendingPathComponent("Cloud.store")
        let workspaceID = UUID()

        #expect(try FileCloudStoreBinding(storeURL: storeURL).state() == .newStore)
        try FileCloudStoreBinding(storeURL: storeURL).bind(to: workspaceID)

        #expect(try FileCloudStoreBinding(storeURL: storeURL).state() == .bound(workspaceID))
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Cloud.store-binding").path))
    }

    @Test("a store directory that does not exist yet holds a new store")
    func missingDirectoryHoldsNewStore() throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyCloudStoreBinding-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Cloud.store")

        #expect(try FileCloudStoreBinding(storeURL: storeURL).state() == .newStore)
    }

    @Test(
        "any file of the store without a binding is a store of unknown workspace",
        arguments: ["Cloud.store", "Cloud.store-wal", "Cloud.store-shm", ".Cloud.store_SUPPORT"]
    )
    func storeFilesWithoutBindingAreUnknown(fileName: String) throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent(fileName)
        if fileName.hasSuffix("_SUPPORT") {
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        } else {
            try Data("older version".utf8).write(to: file)
        }

        #expect(try FileCloudStoreBinding(storeURL: directory.appendingPathComponent("Cloud.store")).state() == .unboundExistingStore)
    }

    @Test("files that only share part of the name are no part of the store")
    func similarNamesAreNoStoreFiles() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["Cloud-backup.store", "Cloud.storage", "Local.store-wal"] {
            try Data("other".utf8).write(to: directory.appendingPathComponent(name))
        }

        #expect(try FileCloudStoreBinding(storeURL: directory.appendingPathComponent("Cloud.store")).state() == .newStore)
    }

    @Test("an unreadable binding keeps the cloud store closed instead of binding it anew")
    func unreadableBindingKeepsStoreClosed() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("Cloud.store")
        let bindingURL = directory.appendingPathComponent("Cloud.store-binding")
        try Data("not a binding".utf8).write(to: bindingURL)
        let session = try makeSession(binding: FileCloudStoreBinding(storeURL: storeURL))

        #expect(throws: ProfileSessionError.foreignCloudStore) {
            try session.makeCloudStoreContainer(forConfirmedProfileID: UUID())
        }
        #expect(try Data(contentsOf: bindingURL) == Data("not a binding".utf8))
    }

    @Test("store files without a binding stay closed and unbound for a confirmed workspace")
    func storeWithoutBindingStaysClosed() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("Cloud.store")
        try Data("older version".utf8).write(to: directory.appendingPathComponent("Cloud.store-wal"))
        let session = try makeSession(binding: FileCloudStoreBinding(storeURL: storeURL))
        var refusals = 0
        session.onRefusedCloudStore = { refusals += 1 }

        // Without CloudKit the refusal only means waiting; nothing asks for a reload yet.
        #expect(throws: ProfileSessionError.foreignCloudStore) {
            try session.activateRememberedCloudWorkspace(forProfileID: UUID())
        }
        #expect(refusals == 0)

        #expect(throws: ProfileSessionError.foreignCloudStore) {
            try session.makeCloudStoreContainer(forConfirmedProfileID: UUID())
        }
        #expect(refusals == 1)
        #expect(try FileCloudStoreBinding(storeURL: storeURL).state() == .unboundExistingStore)
    }

    private func makeSession(binding: FileCloudStoreBinding) throws -> ProfileSession {
        try ProfileSession(
            provider: { kind in
                try ModelContainer(
                    for: BoardifySchemaV1_2.schema,
                    configurations: [
                        ModelConfiguration(
                            kind == .local ? "Local" : "Cloud",
                            schema: BoardifySchemaV1_2.schema,
                            isStoredInMemoryOnly: true
                        ),
                    ]
                )
            },
            cloudStoreBinding: binding
        )
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyCloudStoreBinding-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
