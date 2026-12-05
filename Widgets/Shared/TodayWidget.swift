import BoardifyCore
import SwiftUI
import WidgetKit

/// The Today widget on iPhone, iPad and Mac. It only reads the snapshot the app writes into
/// the App Group; a tap opens Boardify, and from iOS 27 a circle checks a task off.
struct TodayWidget: Widget {
    static let kind = BuildInfo.todayWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: TodayWidgetProvider()) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("Heute")
        .description("Überfällige und heute fällige Aufgaben und Termine.")
        .supportedFamilies(Self.families)
    }

    private static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular]
        #else
        [.systemSmall, .systemMedium, .systemLarge]
        #endif
    }
}

struct TodayWidgetEntry: TimelineEntry {
    let date: Date
    let state: TodayWidgetState
}

struct TodayWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayWidgetEntry {
        TodayWidgetEntry(date: .now, state: .day(.placeholder))
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayWidgetEntry) -> Void) {
        completion(plannedEntries().first ?? TodayWidgetEntry(date: .now, state: .notReady))
    }

    /// The plan covers every change until the snapshot is stale; after that only the app can
    /// say something new, and it reloads the widget when it publishes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayWidgetEntry>) -> Void) {
        completion(Timeline(entries: plannedEntries(), policy: .never))
    }

    private func plannedEntries() -> [TodayWidgetEntry] {
        let snapshot: TodaySnapshot?
        do {
            snapshot = try TodaySnapshotStore.shared().read()
        } catch {
            // Without the shared container the widget asks to open Boardify.
            snapshot = nil
        }
        return TodayWidgetTimelinePlanner.entries(for: snapshot, now: .now, calendar: .current)
            .map { TodayWidgetEntry(date: $0.date, state: $0.state) }
    }
}

extension TodayWidgetDay {
    /// Shape-only content for the placeholder; the system shows it redacted.
    static var placeholder: TodayWidgetDay {
        let tasks = (0..<3).map { _ in
            TodaySnapshotTask(id: UUID(), title: "Starboard", projectTitle: "Starboard", priority: .none, dueDay: .now)
        }
        return TodayWidgetDay(
            scope: WorkspaceScope(kind: .local, workspaceID: UUID()),
            isWritable: false,
            overdue: [],
            overdueCount: 0,
            dueToday: tasks,
            dueTodayCount: tasks.count,
            events: [],
            eventCount: 0
        )
    }
}
