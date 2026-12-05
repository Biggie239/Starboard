import BoardifyCore
import SwiftUI
import WidgetKit

/// Picks the layout for the widget's state and size. A tap outside a task opens Today.
struct TodayWidgetView: View {
    let entry: TodayWidgetEntry

    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch entry.state {
            case .notReady:
                TodayWidgetMessage(isStale: false, isLockScreen: isLockScreen)
            case .stale:
                TodayWidgetMessage(isStale: true, isLockScreen: isLockScreen)
            case let .day(day):
                TodayWidgetDayView(day: day, date: entry.date, family: family, isLockScreen: isLockScreen)
            }
        }
        .todayWidgetInk(.primary)
        .widgetURL(BoardifyLink.today.url)
        .containerBackground(.boardifyPaper, for: .widget)
    }

    private var isLockScreen: Bool {
        #if os(iOS)
        family == .accessoryRectangular
        #else
        false
        #endif
    }
}

/// The ink roles of Design.md on the paper background. Accented and vibrant widgets are tinted
/// by the system, so there the system's own levels stand in and overdue is said in words only.
enum TodayWidgetInkRole {
    case primary
    case secondary
    case danger
}

private struct TodayWidgetInk: ViewModifier {
    let role: TodayWidgetInkRole

    @Environment(\.widgetRenderingMode) private var renderingMode

    func body(content: Content) -> some View {
        if renderingMode == .fullColor {
            content.foregroundStyle(color)
        } else if role == .secondary {
            content.foregroundStyle(.secondary)
        } else {
            content.foregroundStyle(.primary)
        }
    }

    private var color: Color {
        switch role {
        case .primary: .boardifyInk
        case .secondary: .boardifyInkSecondary
        case .danger: .boardifyDanger
        }
    }
}

extension View {
    func todayWidgetInk(_ role: TodayWidgetInkRole) -> some View {
        modifier(TodayWidgetInk(role: role))
    }
}

/// Counts and the event that matters at the entry's time.
struct TodayWidgetSummary: Equatable {
    let dueTodayCount: Int
    let overdueCount: Int
    let event: TodaySnapshotEvent?
    let eventIsRunning: Bool

    init(day: TodayWidgetDay, date: Date) {
        dueTodayCount = day.dueTodayCount
        overdueCount = day.overdueCount
        event = day.nextTimedEvent(at: date)
        eventIsRunning = event.map { $0.startsAt <= date } ?? false
    }
}

struct TodayWidgetDayView: View {
    let day: TodayWidgetDay
    let date: Date
    let family: WidgetFamily
    let isLockScreen: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let summary = TodayWidgetSummary(day: day, date: date)
        if isLockScreen {
            TodayWidgetLockScreenView(summary: summary)
        } else if family == .systemSmall {
            TodayWidgetSmallView(summary: summary)
        } else if family == .systemMedium {
            TodayWidgetListView(
                summary: summary,
                // Without tasks the medium size lists the day's events instead.
                rows: day.rows(budget: mediumRowBudget, includesEvents: day.overdueCount + day.dueTodayCount == 0),
                scope: day.scope,
                canCheckOff: canCheckOff,
                showsSections: false
            )
        } else {
            TodayWidgetListView(
                summary: summary,
                rows: day.rows(budget: largeRowBudget, includesEvents: true),
                scope: day.scope,
                canCheckOff: canCheckOff,
                showsSections: true
            )
        }
    }

    /// Larger text leaves room for fewer rows.
    private var mediumRowBudget: Int {
        if dynamicTypeSize.isAccessibilitySize {
            1
        } else if dynamicTypeSize > .large {
            2
        } else {
            3
        }
    }

    private var largeRowBudget: Int {
        if dynamicTypeSize.isAccessibilitySize {
            2
        } else if dynamicTypeSize > .large {
            4
        } else {
            6
        }
    }

    /// Only from iOS 27 does the system run the check-off in the app, which owns the data.
    private var canCheckOff: Bool {
        #if os(iOS)
        if #available(iOS 27.0, *) {
            return day.isWritable
        }
        return false
        #else
        return false
        #endif
    }
}

struct TodayWidgetTitle: View {
    var body: some View {
        Label("Heute", systemImage: "sun.max")
            .font(.headline)
            .widgetAccentable()
            .accessibilityAddTraits(.isHeader)
    }
}

/// „3 heute fällig · 1 überfällig“; the words carry the state, not a color.
struct TodayWidgetCounts: View {
    let dueToday: Int
    let overdue: Int

    var body: some View {
        if dueToday == 0, overdue == 0 {
            Text("Nichts fällig")
        } else if overdue == 0 {
            Text("\(dueToday) heute fällig")
        } else if dueToday == 0 {
            Text("\(overdue) überfällig")
        } else {
            Text("\(dueToday) heute fällig · \(overdue) überfällig")
        }
    }
}

/// The running or next event, by time only.
struct TodayWidgetEventHint: View {
    let startsAt: Date
    let endsAt: Date
    let isRunning: Bool

    var body: some View {
        Label {
            if isRunning {
                Text("Termin bis \(endsAt, format: .dateTime.hour().minute())")
            } else {
                Text("Nächster Termin \(startsAt, format: .dateTime.hour().minute())")
            }
        } icon: {
            Image(systemName: "calendar")
        }
    }
}

/// The lock screen has room for the time only: the start of the next event or the span of
/// the running one. VoiceOver still hears the whole sentence.
struct TodayWidgetCompactEventHint: View {
    let startsAt: Date
    let endsAt: Date
    let isRunning: Bool

    var body: some View {
        Label {
            // Only a time is shown here, so it takes the number face at the size it inherits.
            Group {
                if isRunning {
                    Text(min(startsAt, endsAt)..<max(startsAt, endsAt), format: .interval.hour().minute())
                } else {
                    Text(startsAt, format: .dateTime.hour().minute())
                }
            }
            .monospaced()
        } icon: {
            Image(systemName: "calendar")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            isRunning
                ? Text("Termin bis \(endsAt, format: .dateTime.hour().minute())")
                : Text("Nächster Termin \(startsAt, format: .dateTime.hour().minute())")
        )
    }
}

struct TodayWidgetSmallView: View {
    let summary: TodayWidgetSummary

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TodayWidgetTitle()
            Spacer(minLength: 4)
            if summary.dueTodayCount == 0, summary.overdueCount == 0 {
                Text("Nichts fällig")
                    .font(.title3.weight(.semibold))
            }
            if summary.dueTodayCount > 0 {
                Group {
                    if usesShortForms {
                        Text("\(summary.dueTodayCount) fällig")
                    } else {
                        Text("\(summary.dueTodayCount) heute fällig")
                    }
                }
                .font(.title3.weight(.semibold))
                .invalidatableContent()
            }
            if summary.overdueCount > 0 {
                Group {
                    if usesShortForms {
                        Text("\(summary.overdueCount) überfällig")
                    } else {
                        Label("\(summary.overdueCount) überfällig", systemImage: "exclamationmark.circle")
                    }
                }
                .font(.subheadline)
                .todayWidgetInk(.danger)
                .invalidatableContent()
            }
            if let event = summary.event {
                Group {
                    if usesShortForms {
                        TodayWidgetCompactEventHint(startsAt: event.startsAt, endsAt: event.endsAt, isRunning: summary.eventIsRunning)
                    } else {
                        TodayWidgetEventHint(startsAt: event.startsAt, endsAt: event.endsAt, isRunning: summary.eventIsRunning)
                    }
                }
                .font(.caption)
                .todayWidgetInk(.secondary)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// Large text leaves room for the short forms only.
    private var usesShortForms: Bool {
        dynamicTypeSize >= .xxLarge
    }
}

/// Lock screen: counts and the time of the event, never titles.
struct TodayWidgetLockScreenView: View {
    let summary: TodayWidgetSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TodayWidgetTitle()
            Group {
                if summary.dueTodayCount == 0, summary.overdueCount == 0 {
                    Text("Nichts fällig")
                } else if summary.overdueCount == 0 {
                    Text("\(summary.dueTodayCount) fällig")
                } else {
                    // Where both counts do not fit the line, the overdue one stays readable.
                    ViewThatFits(in: .horizontal) {
                        Text("\(summary.dueTodayCount) fällig · \(summary.overdueCount) überfällig")
                        Text("\(summary.overdueCount) überfällig")
                    }
                    // VoiceOver hears both counts, whichever form is shown.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(summary.dueTodayCount) fällig · \(summary.overdueCount) überfällig"))
                }
            }
            .lineLimit(1)
            if let event = summary.event {
                TodayWidgetCompactEventHint(startsAt: event.startsAt, endsAt: event.endsAt, isRunning: summary.eventIsRunning)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Medium and large: a header with the counts, then the rows that fit.
struct TodayWidgetListView: View {
    let summary: TodayWidgetSummary
    let rows: TodayWidgetRows
    let scope: WorkspaceScope
    let canCheckOff: Bool
    let showsSections: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // An empty day says so once, below, instead of also in the header.
            TodayWidgetListHeader(
                dueToday: summary.dueTodayCount,
                overdue: summary.overdueCount,
                showsCounts: rows.isEmpty == false
            )
            if rows.isEmpty {
                Text("Für heute ist nichts geplant")
                    .font(.subheadline)
                    .todayWidgetInk(.secondary)
            }
            if rows.overdue.isEmpty == false {
                if showsSections {
                    TodayWidgetSectionHeader(
                        title: Text("ÜBERFÄLLIG", comment: "Widget section label for overdue tasks, in capitals like every section label."),
                        isAlert: true
                    )
                }
                ForEach(rows.overdue) { task in
                    TodayWidgetTaskRow(
                        taskID: task.id,
                        title: task.title,
                        projectTitle: task.projectTitle,
                        marksOverdue: showsSections == false,
                        scope: scope,
                        canCheckOff: canCheckOff
                    )
                }
            }
            if rows.events.isEmpty == false {
                if showsSections {
                    TodayWidgetSectionHeader(
                        title: Text("TERMINE HEUTE", comment: "Widget section label for today's events, in capitals like every section label.")
                    )
                }
                ForEach(rows.events) { event in
                    TodayWidgetEventRow(
                        title: event.title,
                        startsAt: event.startsAt,
                        endsAt: event.endsAt,
                        isAllDay: event.isAllDay
                    )
                }
            }
            if rows.dueToday.isEmpty == false {
                if showsSections {
                    TodayWidgetSectionHeader(
                        title: Text("FÄLLIG HEUTE", comment: "Widget section label for tasks due today, in capitals like every section label.")
                    )
                }
                ForEach(rows.dueToday) { task in
                    TodayWidgetTaskRow(
                        taskID: task.id,
                        title: task.title,
                        projectTitle: task.projectTitle,
                        marksOverdue: false,
                        scope: scope,
                        canCheckOff: canCheckOff
                    )
                }
            }
            if showsSections, rows.hiddenCount > 0 {
                Text("+\(rows.hiddenCount) weitere")
                    .font(.caption)
                    .todayWidgetInk(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Title and counts side by side; with large text the counts move below the title.
struct TodayWidgetListHeader: View {
    let dueToday: Int
    let overdue: Int
    let showsCounts: Bool

    var body: some View {
        if showsCounts {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    TodayWidgetTitle()
                    Spacer(minLength: 0)
                    TodayWidgetHeaderCounts(dueToday: dueToday, overdue: overdue)
                }
                VStack(alignment: .leading, spacing: 2) {
                    TodayWidgetTitle()
                    TodayWidgetHeaderCounts(dueToday: dueToday, overdue: overdue)
                }
            }
        } else {
            TodayWidgetTitle()
        }
    }
}

struct TodayWidgetHeaderCounts: View {
    let dueToday: Int
    let overdue: Int

    var body: some View {
        TodayWidgetCounts(dueToday: dueToday, overdue: overdue)
            .font(.caption)
            .todayWidgetInk(.secondary)
            .lineLimit(1)
            .invalidatableContent()
    }
}

/// A section label in capitals, as in "Heute"; the words are capitals in the catalog.
struct TodayWidgetSectionHeader: View {
    let title: Text
    var isAlert = false

    var body: some View {
        title
            .font(.boardifySectionLabel)
            .tracking(0.8)
            .todayWidgetInk(isAlert ? .danger : .primary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A task: from iOS 27 a circle checks it off, the text opens it in Boardify.
struct TodayWidgetTaskRow: View {
    let taskID: UUID
    let title: String
    let projectTitle: String
    let marksOverdue: Bool
    let scope: WorkspaceScope
    let canCheckOff: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            #if os(iOS)
            if canCheckOff {
                TodayWidgetCheckOffButton(taskID: taskID, title: title, scope: scope)
            }
            #endif
            if let url = BoardifyLink.task(id: taskID, scope: scope).url {
                Link(destination: url) {
                    TodayWidgetTaskText(title: title, projectTitle: projectTitle, marksOverdue: marksOverdue)
                }
            } else {
                TodayWidgetTaskText(title: title, projectTitle: projectTitle, marksOverdue: marksOverdue)
            }
        }
        .invalidatableContent()
    }
}

#if os(iOS)
struct TodayWidgetCheckOffButton: View {
    let taskID: UUID
    let title: String
    let scope: WorkspaceScope

    /// The tap area grows with the text size.
    @ScaledMetric(relativeTo: .body) private var tapSize: CGFloat = 24

    var body: some View {
        Button(intent: CompleteTodayTaskIntent(taskID: taskID, scope: scope)) {
            Image(systemName: "circle")
                .font(.body)
                .todayWidgetInk(.primary)
                .widgetAccentable()
                .frame(minWidth: tapSize, minHeight: tapSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("„\(title)“ als erledigt markieren"))
    }
}
#endif

struct TodayWidgetTaskText: View {
    let title: String
    let projectTitle: String
    let marksOverdue: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            // Large text shows fewer rows, so a title may use a second line there.
            Text(title)
                .font(.subheadline)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            Group {
                if marksOverdue {
                    Text("Überfällig · \(projectTitle)")
                } else {
                    Text(projectTitle)
                }
            }
            .font(.caption)
            .todayWidgetInk(marksOverdue ? .danger : .secondary)
            .lineLimit(1)
        }
        .privacySensitive()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct TodayWidgetEventRow: View {
    let title: String
    let startsAt: Date
    let endsAt: Date
    let isAllDay: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.subheadline)
                .lineLimit(1)
                .privacySensitive()
            Group {
                if isAllDay {
                    Text("Ganztägig")
                } else {
                    Text(min(startsAt, endsAt)..<max(startsAt, endsAt), format: .interval.hour().minute())
                }
            }
            .font(.caption.monospaced())
            .todayWidgetInk(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Not ready or out of date: the widget asks to open Boardify instead of guessing.
struct TodayWidgetMessage: View {
    let isStale: Bool
    let isLockScreen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TodayWidgetTitle()
            Group {
                if isStale {
                    Text("Öffne Starboard, um „Heute“ zu aktualisieren.")
                } else {
                    Text("Öffne Starboard, um „Heute“ zu sehen.")
                }
            }
            .font(isLockScreen ? .caption : .subheadline)
            .todayWidgetInk(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

#if DEBUG
private enum TodayWidgetPreviewData {
    static let scope = WorkspaceScope(kind: .local, workspaceID: UUID())

    static func task(_ title: String, project: String) -> TodaySnapshotTask {
        TodaySnapshotTask(id: UUID(), title: title, projectTitle: project, priority: .none, dueDay: .now)
    }

    static func event(_ title: String, hour: Int, allDay: Bool = false) -> TodaySnapshotEvent {
        let start = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now
        return TodaySnapshotEvent(
            eventID: UUID(),
            title: title,
            projectTitle: nil,
            startsAt: start,
            endsAt: start.addingTimeInterval(3_600),
            isAllDay: allDay
        )
    }

    static let busyDay = TodayWidgetDay(
        scope: scope,
        isWritable: true,
        overdue: [task("Rechnung an Müller schicken", project: "Kunden")],
        overdueCount: 1,
        dueToday: [
            task("Angebot für Website abstimmen", project: "Kunden"),
            task("Steuerunterlagen sortieren", project: "Büro"),
            task("Newsletter-Entwurf lesen", project: "Marketing"),
        ],
        dueTodayCount: 3,
        events: [event("Kundentermin", hour: 14), event("Team-Call", hour: 16)],
        eventCount: 2
    )

    /// Rows without the check-off circle, as on the Mac, under iOS 26 and while read-only.
    static let linkOnlyDay = TodayWidgetDay(
        scope: scope,
        isWritable: false,
        overdue: busyDay.overdue,
        overdueCount: busyDay.overdueCount,
        dueToday: busyDay.dueToday,
        dueTodayCount: busyDay.dueTodayCount,
        events: busyDay.events,
        eventCount: busyDay.eventCount
    )

    static let quietDay = TodayWidgetDay(
        scope: scope,
        isWritable: true,
        overdue: [],
        overdueCount: 0,
        dueToday: [],
        dueTodayCount: 0,
        events: [],
        eventCount: 0
    )

    static let entryDate = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: .now) ?? .now
}

#Preview("Klein", as: .systemSmall) {
    TodayWidget()
} timeline: {
    TodayWidgetEntry(date: TodayWidgetPreviewData.entryDate, state: .day(TodayWidgetPreviewData.busyDay))
    TodayWidgetEntry(date: TodayWidgetPreviewData.entryDate, state: .day(TodayWidgetPreviewData.quietDay))
    TodayWidgetEntry(date: TodayWidgetPreviewData.entryDate, state: .notReady)
}

#Preview("Mittel", as: .systemMedium) {
    TodayWidget()
} timeline: {
    TodayWidgetEntry(date: TodayWidgetPreviewData.entryDate, state: .day(TodayWidgetPreviewData.busyDay))
    TodayWidgetEntry(date: TodayWidgetPreviewData.entryDate, state: .day(TodayWidgetPreviewData.quietDay))
    TodayWidgetEntry(date: TodayWidgetPreviewData.entryDate, state: .stale)
    TodayWidgetEntry(date: TodayWidgetPreviewData.entryDate, state: .day(TodayWidgetPreviewData.linkOnlyDay))
}

#Preview("Groß", as: .systemLarge) {
    TodayWidget()
} timeline: {
    TodayWidgetEntry(date: TodayWidgetPreviewData.entryDate, state: .day(TodayWidgetPreviewData.busyDay))
    TodayWidgetEntry(date: TodayWidgetPreviewData.entryDate, state: .day(TodayWidgetPreviewData.quietDay))
}

#if os(iOS)
#Preview("Sperrbildschirm", as: .accessoryRectangular) {
    TodayWidget()
} timeline: {
    TodayWidgetEntry(date: TodayWidgetPreviewData.entryDate, state: .day(TodayWidgetPreviewData.busyDay))
    TodayWidgetEntry(date: TodayWidgetPreviewData.entryDate, state: .notReady)
}
#endif
#endif
