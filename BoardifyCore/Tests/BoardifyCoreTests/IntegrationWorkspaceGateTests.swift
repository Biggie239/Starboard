import Foundation
import Testing
@testable import BoardifyCore

@MainActor
struct IntegrationWorkspaceGateTests {
    private let localScope = WorkspaceScope(kind: .local, workspaceID: UUID())
    private let appleScope = WorkspaceScope(kind: .cloud, workspaceID: UUID())

    @Test("without a saved Apple session the local workspace is ready at once")
    func localWorkspaceWithoutSessionIsReady() async throws {
        let source = GateSourceDouble(storedSession: false, settled: false, scope: localScope)

        let scope = try await IntegrationWorkspaceGate(source: source, timeout: .zero).readyScope()

        #expect(scope == localScope)
    }

    @Test("after an explicit sign-out the local workspace is ready, even if the session could not be removed")
    func localWorkspaceAfterSignOutIsReady() async throws {
        let source = GateSourceDouble(storedSession: true, settled: true, state: .local, scope: localScope)
        source.selection = .local

        let scope = try await IntegrationWorkspaceGate(source: source, timeout: .zero).readyScope()

        #expect(scope == localScope)
    }

    @Test("an open Apple workspace is ready at once")
    func openAppleWorkspaceIsReady() async throws {
        let source = GateSourceDouble(storedSession: true, settled: true, state: .appleReady, scope: appleScope)

        let scope = try await IntegrationWorkspaceGate(source: source, timeout: .zero).readyScope()

        #expect(scope == appleScope)
    }

    @Test("the gate waits for the first identity check and then uses the Apple workspace")
    func gateWaitsForFirstCheck() async throws {
        let source = GateSourceDouble(storedSession: true, settled: false, scope: localScope)
        let appleScope = appleScope
        let pauses = PauseRecorder {
            // The check finishes while the gate waits for the second time.
            if $0 == 2 {
                source.activeScope = appleScope
                source.identityState = .appleReady
                source.hasSettledFirstCheck = true
            }
        }

        let scope = try await IntegrationWorkspaceGate(
            source: source,
            timeout: .seconds(60),
            pollInterval: .milliseconds(10),
            pause: pauses.pause
        ).readyScope()

        #expect(scope == appleScope)
        #expect(pauses.count == 2)
    }

    @Test("a first check that does not finish in time is refused, never answered locally")
    func pendingCheckIsRefusedAfterTimeout() async throws {
        let source = GateSourceDouble(storedSession: true, settled: false, scope: localScope)
        let pauses = PauseRecorder()

        await #expect(throws: IntegrationGateRefusal.identityCheckPending) {
            _ = try await IntegrationWorkspaceGate(
                source: source,
                timeout: .milliseconds(60),
                pollInterval: .milliseconds(10),
                pause: pauses.pause
            ).readyScope()
        }
        #expect(pauses.count > 0)
    }

    @Test(
        "a finished check that keeps the local workspace refuses with its reason and does not wait",
        arguments: [
            (AppleProfileGateState.temporarilyUnavailable, IntegrationGateRefusal.iCloudUnavailable),
            (.appleNeedsICloud, .iCloudMissing),
            (.appleNeedsSignIn, .signInRequired),
            (.appleReady, .appleWorkspaceNotReady),
        ]
    )
    func settledLocalFallbackIsRefused(state: AppleProfileGateState, refusal: IntegrationGateRefusal) async throws {
        let source = GateSourceDouble(storedSession: true, settled: true, state: state, scope: localScope)
        let pauses = PauseRecorder()

        await #expect(throws: refusal) {
            _ = try await IntegrationWorkspaceGate(
                source: source,
                timeout: .seconds(5),
                pollInterval: .milliseconds(10),
                pause: pauses.pause
            ).readyScope()
        }
        #expect(pauses.count == 0)
    }

    @Test("a session in a cloud store of unknown identity is not ready")
    func unknownCloudWorkspaceIsNotReady() async throws {
        let source = GateSourceDouble(storedSession: true, settled: true, state: .appleReady, scope: nil)

        await #expect(throws: IntegrationGateRefusal.appleWorkspaceNotReady) {
            _ = try await IntegrationWorkspaceGate(source: source, timeout: .zero).readyScope()
        }
    }
}

@MainActor
private final class GateSourceDouble: IntegrationGateSource {
    var selection = ProfileSelection.apple
    var hasStoredAppleSession: Bool
    var hasSettledFirstCheck: Bool
    var identityState: AppleProfileGateState
    var activeScope: WorkspaceScope?

    init(
        storedSession: Bool,
        settled: Bool,
        state: AppleProfileGateState = .temporarilyUnavailable,
        scope: WorkspaceScope?
    ) {
        hasStoredAppleSession = storedSession
        hasSettledFirstCheck = settled
        identityState = state
        activeScope = scope
    }
}

/// Stands in for the gate's pause between checks: counts the pauses and lets a test act on them.
@MainActor
private final class PauseRecorder {
    private(set) var count = 0
    private let onPause: @MainActor (Int) -> Void

    init(onPause: @escaping @MainActor (Int) -> Void = { _ in }) {
        self.onPause = onPause
    }

    func pause(_ duration: Duration) async {
        count += 1
        onPause(count)
        await Task.yield()
    }
}
