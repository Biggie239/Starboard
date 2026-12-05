import BoardifyCore
import Observation
import OSLog
#if os(macOS)
import AppKit
#endif

/// Keeps what a widget link, Siri or a shortcut asks the app to show until the workspace is
/// ready; then the frontmost window shows it. Items of the other workspace open Today.
@MainActor
@Observable
final class IntegrationNavigator {
    private(set) var pending: IntegrationDestination?

    @ObservationIgnored private let resolveScope: @MainActor () async -> WorkspaceScope?
    @ObservationIgnored private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "Integrations")

    init(resolveScope: @escaping @MainActor () async -> WorkspaceScope?) {
        self.resolveScope = resolveScope
    }

    /// Waits like every integration until it is clear which workspace is active.
    static func live(composition: M2AppleProfileLiveComposition) -> IntegrationNavigator {
        let gate = composition.makeIntegrationGate()
        return IntegrationNavigator {
            do {
                return try await gate.readyScope()
            } catch {
                // Not ready or refused: items open Today instead of guessing the workspace.
                return nil
            }
        }
    }

    func open(_ target: IntegrationTarget) async {
        pending = target.destination(in: await resolveScope())
        #if os(macOS)
        openWindowIfNoneIsVisible()
        #endif
    }

    /// Hands the destination to one window, which shows it.
    func takePending() -> IntegrationDestination? {
        defer { pending = nil }
        return pending
    }

    #if os(macOS)
    /// With every window closed nothing could show the destination, so a new one opens.
    private func openWindowIfNoneIsVisible() {
        guard NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) == false else { return }
        NSApp.activate()
        if NSApp.sendAction(#selector(NSResponder.newWindowForTab(_:)), to: nil, from: nil) == false {
            Self.logger.error("No window could be opened for an integration destination")
        }
    }
    #endif
}
