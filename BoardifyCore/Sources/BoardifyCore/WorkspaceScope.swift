import Foundation

/// The workspace a value belongs to: the profile kind plus the id of the local profile or of
/// the canonical Apple workspace. After the first copy both workspaces hold the same entity
/// ids, so widgets, intents and notifications carry the scope to never act in the wrong one.
public struct WorkspaceScope: Hashable, Sendable {
    public let kind: WorkspaceStoreKind
    public let workspaceID: UUID

    public init(kind: WorkspaceStoreKind, workspaceID: UUID) {
        self.kind = kind
        self.workspaceID = workspaceID
    }

    /// `local.<UUID>` or `apple.<UUID>`; stored in links, widget snapshots and entity ids.
    public var stringValue: String {
        "\(Self.textPrefix(for: kind))\(workspaceID.uuidString)"
    }

    /// The start every scope of `kind` shares in its text form: `local.` or `apple.`.
    public static func textPrefix(for kind: WorkspaceStoreKind) -> String {
        "\(name(for: kind))."
    }

    public init?(_ text: String) {
        let parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let kind = Self.kind(named: String(parts[0])),
              let workspaceID = UUID(uuidString: String(parts[1]))
        else {
            return nil
        }
        self.init(kind: kind, workspaceID: workspaceID)
    }

    private static func name(for kind: WorkspaceStoreKind) -> String {
        switch kind {
        case .local: "local"
        case .cloud: "apple"
        }
    }

    private static func kind(named name: String) -> WorkspaceStoreKind? {
        switch name {
        case "local": .local
        case "apple": .cloud
        default: nil
        }
    }
}

extension WorkspaceScope: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let scope = WorkspaceScope(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown workspace scope")
        }
        self = scope
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(stringValue)
    }
}

/// An entity id together with its workspace, as integrations store it: `<scope>:<UUID>`.
public struct ScopedEntityID: Hashable, Sendable {
    public let scope: WorkspaceScope
    public let id: UUID

    public init(scope: WorkspaceScope, id: UUID) {
        self.scope = scope
        self.id = id
    }

    public var stringValue: String {
        "\(scope.stringValue):\(id.uuidString)"
    }

    public init?(_ text: String) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let scope = WorkspaceScope(String(parts[0])),
              let id = UUID(uuidString: String(parts[1]))
        else {
            return nil
        }
        self.init(scope: scope, id: id)
    }
}
