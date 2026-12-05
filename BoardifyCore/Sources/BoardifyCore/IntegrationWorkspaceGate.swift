import Foundation

/// What the gate reads about identity and the open workspace.
@MainActor
public protocol IntegrationGateSource: AnyObject {
    var selection: ProfileSelection { get }
    var hasStoredAppleSession: Bool { get }
    var hasSettledFirstCheck: Bool { get }
    var identityState: AppleProfileGateState { get }
    var activeScope: WorkspaceScope? { get }
}

/// Why an integration may not read or write right now.
public enum IntegrationGateRefusal: Error, Equatable, Sendable {
    /// The first identity check has not finished in time.
    case identityCheckPending
    /// iCloud cannot be reached, so the Apple workspace is not open.
    case iCloudUnavailable
    /// The device has no usable iCloud account for Boardify.
    case iCloudMissing
    /// The Sign in with Apple session is missing or no longer valid.
    case signInRequired
    /// Apple is ready, but the Apple workspace is not open yet.
    case appleWorkspaceNotReady
}

/// Decides which workspace Siri, Shortcuts, widgets and the menu bar may use. While an Apple
/// session is saved and the user has not signed out, the answer is the Apple workspace or a
/// refusal, never the local workspace: that one is the user's other profile.
@MainActor
public struct IntegrationWorkspaceGate {
    private let source: any IntegrationGateSource
    private let timeout: Duration
    private let pollInterval: Duration
    private let pause: @MainActor (Duration) async -> Void

    public init(
        source: any IntegrationGateSource,
        timeout: Duration = .seconds(5),
        pollInterval: Duration = .milliseconds(50)
    ) {
        self.init(source: source, timeout: timeout, pollInterval: pollInterval) { interval in
            try? await Task.sleep(for: interval)
        }
    }

    init(
        source: any IntegrationGateSource,
        timeout: Duration,
        pollInterval: Duration,
        pause: @escaping @MainActor (Duration) async -> Void
    ) {
        self.source = source
        self.timeout = timeout
        self.pollInterval = pollInterval
        self.pause = pause
    }

    /// The scope to read and write in, once the first identity check allows an answer.
    public func readyScope() async throws(IntegrationGateRefusal) -> WorkspaceScope {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while true {
            switch decision() {
            case let .ready(scope):
                return scope
            case let .refused(refusal):
                throw refusal
            case .pending:
                guard clock.now < deadline, !Task.isCancelled else {
                    throw .identityCheckPending
                }
                await pause(pollInterval)
            }
        }
    }

    private enum Decision {
        case ready(WorkspaceScope)
        case refused(IntegrationGateRefusal)
        case pending
    }

    private func decision() -> Decision {
        guard let scope = source.activeScope else {
            return source.hasSettledFirstCheck ? .refused(.appleWorkspaceNotReady) : .pending
        }
        if scope.kind == .cloud {
            return .ready(scope)
        }
        if source.selection == .local || source.hasStoredAppleSession == false {
            return .ready(scope)
        }
        guard source.hasSettledFirstCheck else {
            return .pending
        }
        return .refused(Self.refusal(for: source.identityState))
    }

    private static func refusal(for state: AppleProfileGateState) -> IntegrationGateRefusal {
        switch state {
        case .temporarilyUnavailable: .iCloudUnavailable
        case .appleNeedsICloud: .iCloudMissing
        case .appleNeedsSignIn: .signInRequired
        case .appleReady, .local: .appleWorkspaceNotReady
        }
    }
}

extension M2AppleProfileLiveComposition {
    /// The gate for this app's integrations, reading the live identity and session.
    public func makeIntegrationGate(timeout: Duration = .seconds(5)) -> IntegrationWorkspaceGate {
        IntegrationWorkspaceGate(source: LiveIntegrationGateSource(composition: self), timeout: timeout)
    }
}

@MainActor
private final class LiveIntegrationGateSource: IntegrationGateSource {
    private let composition: M2AppleProfileLiveComposition

    init(composition: M2AppleProfileLiveComposition) {
        self.composition = composition
    }

    var selection: ProfileSelection { composition.controller.selection }

    var hasStoredAppleSession: Bool {
        WorkspaceLaunchReadiness.hasStoredAppleSession(in: composition.sessionStore)
    }

    var hasSettledFirstCheck: Bool { composition.controller.hasSettledFirstCheck }

    var identityState: AppleProfileGateState { composition.controller.state }

    var activeScope: WorkspaceScope? { composition.profileSession.activeScope }
}
