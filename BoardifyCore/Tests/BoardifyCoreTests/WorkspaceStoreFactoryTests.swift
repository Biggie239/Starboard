import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

struct WorkspaceStoreFactoryTests {
    @Test("persistent workspace stores use exact isolated file names")
    func persistentStoreLocationsAreIsolated() {
        let rootDirectory = URL(fileURLWithPath: "/tmp/boardify-store-locations")
        let locations = WorkspaceStoreLocations(rootDirectory: rootDirectory)

        #expect(
            locations.url(for: .local)
                == rootDirectory.appendingPathComponent("Local.store")
        )
        #expect(
            locations.url(for: .cloud)
                == rootDirectory.appendingPathComponent("Cloud.store")
        )
        #expect(locations.url(for: .local) != locations.url(for: .cloud))
    }

    @Test("only the cloud workspace definition uses Boardify's private CloudKit database")
    func persistentDefinitionsSeparateCloudKit() {
        let rootDirectory = URL(fileURLWithPath: "/tmp/boardify-store-definitions")
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: rootDirectory)
        )

        let local = factory.definition(for: .local)
        let cloud = factory.definition(for: .cloud)

        #expect(local.name == "Local")
        #expect(local.url == rootDirectory.appendingPathComponent("Local.store"))
        #expect(local.cloudKitDatabase == .none)
        #expect(cloud.name == "Cloud")
        #expect(cloud.url == rootDirectory.appendingPathComponent("Cloud.store"))
        #expect(
            cloud.cloudKitDatabase
                == .privateDatabase(
                    containerIdentifier: BuildInfo.cloudKitContainerIdentifier
                )
        )
    }

    @Test("actual SwiftData configurations preserve the store and CloudKit contract")
    func modelConfigurationsPreserveDefinition() {
        let rootDirectory = URL(fileURLWithPath: "/tmp/boardify-model-configurations")
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: rootDirectory)
        )

        let local = factory.modelConfiguration(for: .local)
        let cloud = factory.modelConfiguration(for: .cloud)

        #expect(local.name == "Local")
        #expect(local.url == rootDirectory.appendingPathComponent("Local.store"))
        #expect(local.cloudKitContainerIdentifier == nil)
        #expect(local.isStoredInMemoryOnly == false)
        #expect(cloud.name == "Cloud")
        #expect(cloud.url == rootDirectory.appendingPathComponent("Cloud.store"))
        #expect(
            cloud.cloudKitContainerIdentifier
                == BuildInfo.cloudKitContainerIdentifier
        )
        #expect(cloud.isStoredInMemoryOnly == false)
    }

    @Test("in-memory workspace containers use the production schema and remain isolated")
    @MainActor
    func inMemoryContainersAreIsolated() throws {
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(
                rootDirectory: URL(fileURLWithPath: "/tmp/unused-in-memory-location")
            )
        )
        let first = try factory.makeInMemoryContainer()
        let second = try factory.makeInMemoryContainer()

        first.mainContext.insert(Profile(kind: .local, displayName: "Erstes Profil"))
        try first.mainContext.save()

        #expect(try first.mainContext.fetchCount(FetchDescriptor<Profile>()) == 1)
        #expect(try second.mainContext.fetchCount(FetchDescriptor<Profile>()) == 0)
    }

    @Test("the local persistent workspace writes only Local.store")
    @MainActor
    func localPersistentContainerUsesItsOwnFile() throws {
        let rootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("boardify-local-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: rootDirectory) }

        let locations = WorkspaceStoreLocations(rootDirectory: rootDirectory)
        let factory = WorkspaceStoreFactory(locations: locations)
        let container = try factory.makePersistentContainer(kind: .local)

        container.mainContext.insert(Profile(kind: .local, displayName: "Lokal"))
        try container.mainContext.save()

        #expect(FileManager.default.fileExists(atPath: locations.url(for: .local).path))
        #expect(
            FileManager.default.fileExists(atPath: locations.url(for: .cloud).path)
                == false
        )
    }

    @Test("a temporary persistent workspace survives reopening")
    @MainActor
    func temporaryPersistentContainerSurvivesReopening() throws {
        let rootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("boardify-temporary-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: rootDirectory) }

        let storeURL = rootDirectory.appendingPathComponent("Restart.store")
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: rootDirectory)
        )

        try saveTemporaryProfile(using: factory, at: storeURL)

        let reopened = try factory.makeTemporaryPersistentContainer(at: storeURL)
        let profiles = try reopened.mainContext.fetch(FetchDescriptor<Profile>())
        let profile = try #require(profiles.first)

        #expect(profiles.count == 1)
        #expect(profile.displayName == "Neustartfest")
    }
}

@MainActor
private func saveTemporaryProfile(
    using factory: WorkspaceStoreFactory,
    at storeURL: URL
) throws {
    let container = try factory.makeTemporaryPersistentContainer(at: storeURL)
    container.mainContext.insert(
        Profile(kind: .local, displayName: "Neustartfest")
    )
    try container.mainContext.save()
}
