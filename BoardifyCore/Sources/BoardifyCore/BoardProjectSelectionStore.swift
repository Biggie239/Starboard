import Foundation

public protocol BoardProjectSelectionStoring: Sendable {
    func load(kind: WorkspaceStoreKind) -> UUID?
    func save(_ id: UUID?, kind: WorkspaceStoreKind)
}

public final class AppGroupBoardProjectSelectionStore: BoardProjectSelectionStoring, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults? = UserDefaults(suiteName: BuildInfo.appGroupIdentifier)) {
        self.defaults = defaults ?? .standard
    }

    public func load(kind: WorkspaceStoreKind) -> UUID? {
        guard let raw = defaults.string(forKey: Self.key(for: kind)) else {
            return nil
        }
        return UUID(uuidString: raw)
    }

    public func save(_ id: UUID?, kind: WorkspaceStoreKind) {
        let key = Self.key(for: kind)
        if let id {
            defaults.set(id.uuidString, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    static func key(for kind: WorkspaceStoreKind) -> String {
        switch kind {
        case .local: "boardify.selectedProjectID.local"
        case .cloud: "boardify.selectedProjectID.cloud"
        }
    }
}

public final class MemoryBoardProjectSelectionStore: BoardProjectSelectionStoring, @unchecked Sendable {
    private var values: [WorkspaceStoreKind: UUID] = [:]

    public init(values: [WorkspaceStoreKind: UUID] = [:]) {
        self.values = values
    }

    public func load(kind: WorkspaceStoreKind) -> UUID? {
        values[kind]
    }

    public func save(_ id: UUID?, kind: WorkspaceStoreKind) {
        values[kind] = id
    }
}
