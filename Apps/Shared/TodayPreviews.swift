import BoardifyCore
import SwiftUI

#if DEBUG
@MainActor
private enum TodayPreviewData {
    static let calendar = Calendar.current
    static let now = Date()
    static let today = calendar.startOfDay(for: now)

    static func task(_ title: String, _ priority: TaskPriority, dueInDays: Int, project: String) -> BoardTodayTaskItem {
        BoardTodayTaskItem(
            task: WorkspaceTaskValue(
                id: UUID(),
                title: title,
                details: nil,
                priority: priority,
                dueAt: calendar.date(byAdding: .day, value: dueInDays, to: today),
                completedAt: nil,
                sortOrder: 1,
                createdAt: now,
                modifiedAt: now,
                projectID: UUID(),
                columnID: nil
            ),
            projectTitle: project
        )
    }

    /// Tasks only, so the card shows the most urgent task.
    static let tasksOnly = BoardTodayAggregationResult(
        overdue: [task("Rechnung an Nordlicht senden", .medium, dueInDays: -2, project: "Kundenprojekt Nordlicht")],
        eventsToday: [],
        dueToday: [
            task("Newsletter September planen", .medium, dueInDays: 0, project: "Website Relaunch"),
            task("Backup-Strategie testen", .low, dueInDays: 0, project: "Starboard Launch"),
        ]
    )

    /// An event that has already ended, so there is no card.
    static let endedEventOnly = BoardTodayAggregationResult(
        overdue: [],
        eventsToday: [
            BoardTodayEventItem(
                occurrence: BoardEventOccurrence(
                    eventID: UUID(),
                    title: "Stand-up",
                    details: nil,
                    startsAt: now.addingTimeInterval(-2 * 60 * 60),
                    endsAt: now.addingTimeInterval(-60 * 60),
                    isAllDay: false,
                    recurrenceValue: nil,
                    projectID: nil
                ),
                projectTitle: nil
            ),
        ],
        dueToday: []
    )

    static func page(_ state: TodayPageState, sections: BoardTodayAggregationResult = tasksOnly) -> some View {
        TodayPage(
            state: state,
            sections: sections,
            referenceDay: today,
            canMutate: true,
            onComplete: { _ in },
            onReload: {},
            onCreateProject: {},
            onOpenProject: { _ in },
            onOpenEvent: { _ in }
        )
        .background(.boardifyPaper)
    }
}

#Preview("Heute – nur Aufgaben") {
    TodayPreviewData.page(.content)
}

#Preview("Heute – Termin vorbei, keine Karte") {
    TodayPreviewData.page(.content, sections: TodayPreviewData.endedEventOnly)
}

#Preview("Heute – nichts geplant") {
    TodayPreviewData.page(.nothingPlanned)
}

#Preview("Heute – ohne Projekte, dunkel") {
    TodayPreviewData.page(.noProjects)
        .preferredColorScheme(.dark)
}

#Preview("Heute – Fehler") {
    TodayPreviewData.page(.failed)
}
#endif
