import Foundation

/// The links the Today widget opens Boardify with, stable from 1.0 on:
/// `boardify://today` and `boardify://task/<UUID>?scope=<scope>`. Anything else opens Today.
/// From outside (Safari, App Store events) the same links start with the app's
/// public name, `starboard://`; only that scheme is registered with the system.
public enum BoardifyLink: Equatable, Sendable {
    case today
    case task(id: UUID, scope: WorkspaceScope)

    public static let scheme = "boardify"
    /// The scheme both apps register, so links carry the name people know.
    public static let publicScheme = "starboard"

    /// The widget scheme and the public schemes of both identities; the development variant
    /// registers its own (M9, decision E9).
    static let acceptedSchemes: Set<String> = [
        scheme,
        publicScheme,
        BuildIdentity.development.publicURLScheme,
    ]

    /// Always available for these two forms; optional only because `URLComponents` is.
    public var url: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .today:
            components.host = "today"
        case let .task(id, scope):
            components.host = "task"
            components.path = "/\(id.uuidString)"
            components.queryItems = [URLQueryItem(name: "scope", value: scope.stringValue)]
        }
        return components.url
    }

    /// Reads a link; a wrong scheme, path, task id or scope opens Today.
    public init(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              Self.acceptedSchemes.contains(scheme),
              components.host?.lowercased() == "task"
        else {
            self = .today
            return
        }
        let segments = components.path.split(separator: "/")
        guard segments.count == 1,
              let id = UUID(uuidString: String(segments[0])),
              let scopeText = components.queryItems?.first(where: { $0.name == "scope" })?.value,
              let scope = WorkspaceScope(scopeText)
        else {
            self = .today
            return
        }
        self = .task(id: id, scope: scope)
    }

    public var target: IntegrationTarget {
        switch self {
        case .today:
            .today
        case let .task(id, scope):
            .task(ScopedEntityID(scope: scope, id: id))
        }
    }

    /// Where the link leads in the workspace active now. A task link from the other
    /// workspace opens Today, never the task with the same id in this one.
    public func destination(in activeScope: WorkspaceScope?) -> IntegrationDestination {
        target.destination(in: activeScope)
    }
}

/// What a link, a Siri action or a shortcut asks the app window to show, with the
/// workspace its item came from.
public enum IntegrationTarget: Equatable, Sendable {
    case today
    case task(ScopedEntityID)
    case project(ScopedEntityID)
    case note(ScopedEntityID)

    /// An item of another workspace opens Today instead of the item with the same id here.
    public func destination(in activeScope: WorkspaceScope?) -> IntegrationDestination {
        switch self {
        case .today:
            .today
        case let .task(id):
            id.scope == activeScope ? .task(id.id) : .today
        case let .project(id):
            id.scope == activeScope ? .project(id.id) : .today
        case let .note(id):
            id.scope == activeScope ? .note(id.id) : .today
        }
    }
}

/// What an integration opens in the app window.
public enum IntegrationDestination: Equatable, Sendable {
    case today
    case task(UUID)
    case project(UUID)
    case note(UUID)
}
