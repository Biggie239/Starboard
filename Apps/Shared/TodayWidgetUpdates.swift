import BoardifyCore
import WidgetKit

/// Keeps the Today widget in step with the app: publishes the snapshot at launch, after saved
/// changes and when the app becomes active, and reloads the widget only when it changed. The
/// sample workspace of Debug builds never reaches the widget.
@MainActor
enum TodayWidgetUpdates {
    static let widgetKind = BuildInfo.todayWidgetKind

    /// Call once per process, right after the composition exists.
    static func start(composition: M2AppleProfileLiveComposition) {
        guard composition.integratesWithSystem else { return }
        let events = composition.profileSession.changeFeed.events(bufferingPolicy: .bufferingNewest(1))
        Task { @MainActor in
            await publishNow(composition: composition)
            await composition.todaySnapshotPublisher.run(events: events) {
                reloadWidget()
            }
        }
    }

    static func publishNow(composition: M2AppleProfileLiveComposition) async {
        guard composition.integratesWithSystem else { return }
        if await composition.todaySnapshotPublisher.publish() {
            reloadWidget()
        }
    }

    static func reloadWidget() {
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }
}
