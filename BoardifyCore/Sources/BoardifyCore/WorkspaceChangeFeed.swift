import Foundation
import Observation

public enum WorkspaceChangeKind: Equatable, Sendable {
    /// Saved content changed.
    case contentChanged
    /// The whole workspace is new: another workspace opened or a restore replaced it.
    case rebuilt
}

public enum WorkspaceChangeSource: Equatable, Sendable {
    /// The app's own windows.
    case app
    /// Siri, Shortcuts, widgets or the menu bar, acting while windows may be open.
    case integration
    /// Another device, brought in by an iCloud import. Windows follow imports on their own.
    case cloudImport
}

public struct WorkspaceChangeEvent: Equatable, Sendable {
    /// `nil` only for a session that started in a workspace of unknown identity.
    public let scope: WorkspaceScope?
    public let kind: WorkspaceChangeKind
    public let source: WorkspaceChangeSource

    public init(scope: WorkspaceScope?, kind: WorkspaceChangeKind, source: WorkspaceChangeSource) {
        self.scope = scope
        self.kind = kind
        self.source = source
    }
}

/// Reports saved changes of the open workspaces, so widgets, Spotlight, reminders and other
/// windows can follow. A failed save reports nothing.
@MainActor
@Observable
public final class WorkspaceChangeFeed {
    public private(set) var revision = 0
    public private(set) var lastEvent: WorkspaceChangeEvent?

    @ObservationIgnored private var currentSource = WorkspaceChangeSource.app
    @ObservationIgnored private var continuations: [UUID: AsyncStream<WorkspaceChangeEvent>.Continuation] = [:]

    public init() {}

    /// Every event reported from now on, in order. A subscriber that only needs to know that
    /// something changed passes `.bufferingNewest(1)`: saves arriving while it works leave one
    /// event, so it runs once more instead of once per save.
    public func events(
        bufferingPolicy: AsyncStream<WorkspaceChangeEvent>.Continuation.BufferingPolicy = .unbounded
    ) -> AsyncStream<WorkspaceChangeEvent> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: WorkspaceChangeEvent.self,
            bufferingPolicy: bufferingPolicy
        )
        let id = UUID()
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in
                self?.continuations[id] = nil
            }
        }
        return stream
    }

    /// Reports the changes saved in `body` as coming from `source`.
    public func performing<Result>(
        as source: WorkspaceChangeSource,
        _ body: () throws -> Result
    ) rethrows -> Result {
        let previous = currentSource
        currentSource = source
        defer { currentSource = previous }
        return try body()
    }

    func publish(scope: WorkspaceScope?, kind: WorkspaceChangeKind) {
        let event = WorkspaceChangeEvent(scope: scope, kind: kind, source: currentSource)
        revision += 1
        lastEvent = event
        for continuation in continuations.values {
            continuation.yield(event)
        }
    }
}
