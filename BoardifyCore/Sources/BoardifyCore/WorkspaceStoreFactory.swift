import Foundation
import SwiftData

public enum WorkspaceStoreKind: Equatable, Sendable {
    case local
    case cloud
}

enum WorkspaceCloudKitDatabase: Equatable, Sendable {
    case none
    case privateDatabase(containerIdentifier: String)
}

struct WorkspaceStoreDefinition: Equatable, Sendable {
    public let name: String
    public let url: URL
    public let cloudKitDatabase: WorkspaceCloudKitDatabase
}

struct WorkspaceStoreLocations: Sendable {
    public let rootDirectory: URL

    public init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory
    }

    public func url(for kind: WorkspaceStoreKind) -> URL {
        let fileName = switch kind {
        case .local: "Local.store"
        case .cloud: "Cloud.store"
        }

        return rootDirectory.appendingPathComponent(fileName)
    }
}

struct WorkspaceStoreFactory: Sendable {
    public static let schema = BoardifySchemaV1_2.schema

    public let locations: WorkspaceStoreLocations

    public init(locations: WorkspaceStoreLocations) {
        self.locations = locations
    }

    public func definition(for kind: WorkspaceStoreKind) -> WorkspaceStoreDefinition {
        switch kind {
        case .local:
            WorkspaceStoreDefinition(
                name: "Local",
                url: locations.url(for: .local),
                cloudKitDatabase: .none
            )
        case .cloud:
            WorkspaceStoreDefinition(
                name: "Cloud",
                url: locations.url(for: .cloud),
                cloudKitDatabase: .privateDatabase(
                    containerIdentifier: BuildInfo.cloudKitContainerIdentifier
                )
            )
        }
    }

    public func makeInMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            "InMemory",
            schema: Self.schema,
            isStoredInMemoryOnly: true
        )
        return try makeContainer(configuration: configuration)
    }

    public func makePersistentContainer(kind: WorkspaceStoreKind) throws -> ModelContainer {
        try FileManager.default.createDirectory(
            at: locations.rootDirectory,
            withIntermediateDirectories: true
        )

        return try makeContainer(configuration: modelConfiguration(for: kind))
    }

    func modelConfiguration(for kind: WorkspaceStoreKind) -> ModelConfiguration {
        let definition = definition(for: kind)
        let cloudKitDatabase: ModelConfiguration.CloudKitDatabase =
            switch definition.cloudKitDatabase {
            case .none:
                .none
            case let .privateDatabase(containerIdentifier):
                .private(containerIdentifier)
            }
        let configuration = ModelConfiguration(
            definition.name,
            schema: Self.schema,
            url: definition.url,
            allowsSave: true,
            cloudKitDatabase: cloudKitDatabase
        )
        return configuration
    }

    public func makeTemporaryPersistentContainer(at storeURL: URL) throws -> ModelContainer {
        try FileManager.default.createDirectory(
            at: storeURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let configuration = ModelConfiguration(
            "Temporary",
            schema: Self.schema,
            url: storeURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        return try makeContainer(configuration: configuration)
    }

    /// The cloud store opened beside iCloud: read-only and never synced. For content a device
    /// still holds of deleted Apple data, which must be readable for a backup but may not be
    /// uploaded again.
    func makeDetachedCloudContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            "CloudDetached",
            schema: Self.schema,
            url: locations.url(for: .cloud),
            allowsSave: false,
            cloudKitDatabase: .none
        )
        return try makeContainer(configuration: configuration)
    }

    private func makeContainer(configuration: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(
            for: Self.schema,
            migrationPlan: BoardifyMigrationPlan.self,
            configurations: configuration
        )
    }
}
