import Foundation
import OSLog

/// Keeps the Today widget's snapshot current: it writes the snapshot of the workspace the
/// integration gate allows, the neutral snapshot while the gate refuses, and nothing when
/// the content of the day is unchanged.
@MainActor
public final class TodaySnapshotPublisher {
    /// Changes arriving within this pause are published together.
    public static let coalescingInterval = Duration.seconds(1)
    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "TodaySnapshot")

    private let session: ProfileSession
    private let gate: IntegrationWorkspaceGate
    private let store: TodaySnapshotStore
    private let now: @MainActor () -> Date
    private let calendar: Calendar

    public init(
        session: ProfileSession,
        gate: IntegrationWorkspaceGate,
        store: TodaySnapshotStore,
        now: @escaping @MainActor () -> Date = Date.init,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.session = session
        self.gate = gate
        self.store = store
        self.now = now
        self.calendar = calendar
    }

    /// Writes the current snapshot; returns whether the file changed.
    @discardableResult
    public func publish() async -> Bool {
        let snapshot = await currentSnapshot()
        if let stored = store.read(), stored.showsSameContent(as: snapshot, calendar: calendar) {
            return false
        }
        do {
            try store.write(snapshot)
            return true
        } catch {
            Self.logger.error("Today snapshot not written: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            return false
        }
    }

    /// Publishes after every reported change, once per pause, given a feed subscription that
    /// keeps only the newest event; calls `onPublished` when the snapshot changed. Runs until
    /// the task is cancelled.
    public func run(
        events: AsyncStream<WorkspaceChangeEvent>,
        pause: @escaping @MainActor (Duration) async -> Void = { interval in try? await Task.sleep(for: interval) },
        onPublished: @escaping @MainActor () -> Void
    ) async {
        for await _ in events {
            await pause(Self.coalescingInterval)
            guard Task.isCancelled == false else { return }
            if await publish() {
                onPublished()
            }
        }
    }

    private func currentSnapshot() async -> TodaySnapshot {
        let scope: WorkspaceScope
        do {
            scope = try await gate.readyScope()
        } catch {
            return .notReady(at: now())
        }
        guard scope == session.activeScope else {
            return .notReady(at: now())
        }
        do {
            return TodaySnapshotBuilder.build(
                input: try session.repositories.board.fetchTodayInput(),
                scope: scope,
                // What the profile allows, not the short lock of a backup step: nothing tells
                // the widget when that ends, and a check-off during it is refused anyway.
                isWritable: session.boardMutationAvailability.current == .writable,
                now: now(),
                calendar: calendar
            )
        } catch {
            Self.logger.error("Today snapshot not built: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            return .notReady(at: now())
        }
    }
}
