import AppIntents
import BoardifyCore
import Foundation
import WidgetKit

/// Checks off a task from the Today widget. Only in the iOS app and widget: from iOS 27 the
/// system runs it in the app process, which owns the workspace. The Mac widget opens the
/// task instead, because macOS 27.2 refused the hand-over to the app (M6 decision 2).
struct CompleteTodayTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Aufgabe erledigen"
    static let isDiscoverable = false
    static var supportedModes: IntentModes { .background }

    @available(iOS 27.0, macOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Aufgabe")
    var taskID: String

    @Parameter(title: "Profil")
    var scope: String

    @Dependency private var completion: TodayTaskCompletion

    init() {}

    init(taskID: UUID, scope: WorkspaceScope) {
        self.taskID = taskID.uuidString
        self.scope = scope.stringValue
    }

    func perform() async throws -> some IntentResult {
        do {
            guard let id = UUID(uuidString: taskID), let workspace = WorkspaceScope(scope) else {
                throw TodayTaskCompletionUnavailable()
            }
            try await completion.complete(id, workspace)
            return .result()
        } catch {
            // The system learns that nothing was checked off, and the widget shows the
            // current state either way: a widget cannot show a message.
            WidgetCenter.shared.reloadTimelines(ofKind: BuildInfo.todayWidgetKind)
            throw error
        }
    }
}

/// What the intent calls. The app registers the real completion; the widget extension and an
/// app whose workspace failed to open register one that only refuses.
struct TodayTaskCompletion: Sendable {
    let complete: @Sendable (UUID, WorkspaceScope) async throws -> Void

    static let unavailable = TodayTaskCompletion { _, _ in
        throw TodayTaskCompletionUnavailable()
    }

    /// Completes in the app's workspace; every outcome ends with a fresh snapshot. Only a done
    /// task is a success, anything else fails the intent.
    @MainActor
    static func live(composition: M2AppleProfileLiveComposition) -> TodayTaskCompletion {
        let service = composition.todayTaskCompletionService
        return TodayTaskCompletion { taskID, scope in
            guard await service.complete(taskID: taskID, in: scope).countsAsDone else {
                throw TodayTaskCompletionUnavailable()
            }
        }
    }
}

/// Nothing was checked off: Boardify was not ready, the workspace was read-only or had
/// changed, or the widget entry was broken. The app shows why when it opens.
struct TodayTaskCompletionUnavailable: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        "Öffne Starboard, um die Aufgabe zu erledigen."
    }
}
