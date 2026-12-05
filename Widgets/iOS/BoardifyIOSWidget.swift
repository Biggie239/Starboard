import AppIntents
import SwiftUI
import WidgetKit

@main
struct BoardifyIOSWidgets: WidgetBundle {
    init() {
        // From iOS 27 the check-off runs in the app. Should it ever run here, it only refuses:
        // the widget extension has no workspace and may never change one.
        AppDependencyManager.shared.add(dependency: TodayTaskCompletion.unavailable)
    }

    var body: some Widget {
        TodayWidget()
    }
}
