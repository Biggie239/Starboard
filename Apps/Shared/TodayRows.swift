import BoardifyCore
import SwiftUI

/// Overdue tasks or tasks due today under their section label; nothing when there are none.
struct TodayTaskSection: View {
    enum Kind {
        case overdue
        case dueToday
    }

    let kind: Kind
    let items: [BoardTodayTaskItem]
    let referenceDay: Date
    let layout: TodayRowLayout
    let canMutate: Bool
    let onComplete: (UUID) -> Void
    let onOpenProject: (UUID) -> Void

    var body: some View {
        if items.isEmpty == false {
            TodaySection(title: title, count: items.count, isAlert: kind == .overdue) {
                ForEach(items) { item in
                    TodayTaskRow(
                        content: TodayTaskRowContent(item: item, isOverdue: kind == .overdue, referenceDay: referenceDay),
                        layout: layout,
                        showsSeparator: item.id != items.last?.id,
                        canMutate: canMutate,
                        onComplete: { onComplete(item.id) },
                        onOpenProject: { if let projectID = item.task.projectID { onOpenProject(projectID) } }
                    )
                }
            }
        }
    }

    private var title: Text {
        switch kind {
        case .overdue:
            Text("ÜBERFÄLLIG", comment: "Today section label for overdue tasks, in capitals like every section label.")
        case .dueToday:
            Text("FÄLLIG HEUTE", comment: "Today section label for tasks due today, in capitals like every section label.")
        }
    }
}

/// Today's events under their section label; nothing when there are none.
struct TodayEventsSection: View {
    let items: [BoardTodayEventItem]
    let referenceDay: Date
    let canMutate: Bool
    let onOpenEvent: (UUID) -> Void

    var body: some View {
        if items.isEmpty == false {
            TodaySection(
                title: Text("TERMINE HEUTE", comment: "Today section label for today's events, in capitals like every section label."),
                count: items.count
            ) {
                ForEach(items) { item in
                    TodayEventRow(
                        entry: CalendarAgendaRowContent(
                            entry: BoardAgendaBuilder.entry(for: item.occurrence, on: referenceDay, calendar: .current)
                        ),
                        project: .title(item.projectTitle),
                        showsSeparator: item.id != items.last?.id,
                        canOpen: canMutate,
                        onOpen: { onOpenEvent(item.occurrence.eventID) }
                    )
                }
            }
            .sharesTimeColumn(scope: referenceDay)
        }
    }
}

private struct TodaySection<Rows: View>: View {
    let title: Text
    let count: Int
    var isAlert = false
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: title, count: Text(count, format: .number), isAlert: isAlert)
            LazyVStack(alignment: .leading, spacing: 0) {
                rows()
            }
        }
    }
}

enum TodayRowLayout {
    /// Title above a meta line, for iPhone, iPad upright and large text.
    case stacked
    /// One line per task, for the columns on Mac and iPad across.
    case inline
}

/// Narrow row input so rows only re-render when their own task changes.
struct TodayTaskRowContent: Equatable {
    let title: String
    /// Today names the project; the calendar of a project leaves it out.
    let projectTitle: String?
    let priority: TaskPriority
    /// Days past the due date; 0 for a task due today.
    let daysOverdue: Int

    init(title: String, projectTitle: String?, priority: TaskPriority, daysOverdue: Int) {
        self.title = title
        self.projectTitle = projectTitle
        self.priority = priority
        self.daysOverdue = daysOverdue
    }

    init(item: BoardTodayTaskItem, isOverdue: Bool, referenceDay: Date) {
        title = item.task.title
        projectTitle = item.projectTitle
        priority = item.task.priority
        daysOverdue = isOverdue ? max(1, item.daysOverdue(on: referenceDay, calendar: .current)) : 0
    }
}

/// A task: the check circle completes it, the rest of the row opens its project, or in the
/// calendar of a project the task itself.
struct TodayTaskRow: View {
    enum Destination {
        case project
        case task
    }

    let content: TodayTaskRowContent
    let layout: TodayRowLayout
    let showsSeparator: Bool
    let canMutate: Bool
    var destination: Destination = .project
    /// In the calendar the circle stands in the column of the event times, so every title of
    /// a day starts at the same edge.
    var alignsWithEvents = false
    let onComplete: () -> Void
    let onOpenProject: () -> Void

    #if os(macOS)
    private let circleDiameter: CGFloat = 20
    private let circleHitPadding: CGFloat = 4
    /// Half the cap height of the title, so the circle sits centred on its first line.
    @ScaledMetric(relativeTo: .body) private var titleMidline: CGFloat = 4.5
    #else
    private let circleDiameter: CGFloat = 22
    /// Grows the circle's tap area to 44 pt without moving it off the page margin.
    private let circleHitPadding: CGFloat = 11
    @ScaledMetric(relativeTo: .body) private var titleMidline: CGFloat = 6
    #endif
    @ScaledMetric(relativeTo: .caption2) private var prioritySlotWidth: CGFloat = 30
    @ScaledMetric(relativeTo: .subheadline) private var timeColumnBase = TodayTimeColumn.baseWidth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.todayTimeColumnWidth) private var sharedTimeColumnWidth

    var body: some View {
        let midline = titleMidline
        // At accessibility sizes an event has no column either: its time stands above the title.
        let inEventColumn = alignsWithEvents && dynamicTypeSize.isAccessibilitySize == false
        let columnWidth = max(timeColumnBase, sharedTimeColumnWidth)
        HStack(alignment: .firstTextBaseline, spacing: inEventColumn ? TodayTimeColumn.spacing : 12) {
            completeButton
                .frame(minWidth: inEventColumn ? columnWidth : nil, alignment: .leading)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + midline }
            Button(action: onOpenProject) {
                Group {
                    switch layout {
                    case .stacked:
                        stacked
                    case .inline:
                        inline
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(openHint)
        }
        .padding(.vertical, BoardifyMetrics.rowVerticalPadding)
        .overlay(alignment: .bottom) {
            if showsSeparator {
                Rectangle()
                    .fill(.boardifyLine)
                    .frame(height: BoardifyMetrics.hairline)
                    .accessibilityHidden(true)
            }
        }
        .contextMenu {
            Button("Als erledigt markieren", action: onComplete)
                .disabled(canMutate == false)
            switch destination {
            case .project:
                Button("Im Projekt öffnen", action: onOpenProject)
            case .task:
                Button("Aufgabe öffnen", action: onOpenProject)
            }
        }
    }

    private var openHint: Text {
        switch destination {
        case .project:
            Text("Wechselt zum Board des Projekts")
        case .task:
            Text("Öffnet die Aufgabe", comment: "VoiceOver hint on a due task in the calendar.")
        }
    }

    private var completeButton: some View {
        Button(action: onComplete) {
            CheckCircle(isDone: false, diameter: circleDiameter)
                .padding(circleHitPadding)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(-circleHitPadding)
        .opacity(canMutate ? 1 : 0.4)
        .disabled(canMutate == false)
        .accessibilityLabel("„\(content.title)“ als erledigt markieren")
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(content.title)
                .font(.boardifyRowTitle)
                .foregroundStyle(.boardifyInk)
                .multilineTextAlignment(.leading)
            if dynamicTypeSize.isAccessibilitySize {
                // One part per line, so the project keeps the full width.
                priority
                projectTitle
                overdue
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    priority
                    projectTitle
                    Spacer(minLength: 8)
                    overdue
                }
            }
        }
    }

    @ViewBuilder
    private var projectTitle: some View {
        if let title = content.projectTitle {
            Text(title)
                .font(.boardifyMeta)
                .foregroundStyle(.boardifyInkSecondary)
                .multilineTextAlignment(.leading)
        }
    }

    private var inline: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            priority
                .frame(width: prioritySlotWidth, alignment: .leading)
            Text(content.title)
                .font(.boardifyRowTitle)
                .foregroundStyle(.boardifyInk)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let title = content.projectTitle {
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(.boardifyInkSecondary)
                    .multilineTextAlignment(.trailing)
            }
            overdue
        }
    }

    @ViewBuilder
    private var priority: some View {
        if let short = content.priority.shortLabel {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                PriorityMark(priority: content.priority)
                Text(verbatim: short)
                    .font(.boardifyMetaEmphasis)
                    .foregroundStyle(content.priority == .low ? Color.boardifyInkSecondary : Color.boardifyInk)
                    .accessibilityLabel(Text(verbatim: content.priority.spokenLabel ?? short))
            }
            .fixedSize()
        }
    }

    @ViewBuilder
    private var overdue: some View {
        if content.daysOverdue > 0 {
            Text("−\(content.daysOverdue) T", comment: "Today row: days a task is overdue, short. T stands for days.")
                .font(.boardifyMetaEmphasis)
                .foregroundStyle(.boardifyDanger)
                .fixedSize()
                .accessibilityLabel(
                    Text("\(content.daysOverdue) Tage überfällig", comment: "VoiceOver in Today: how many days a task is overdue.")
                )
        }
    }
}

/// The column in front of the titles that holds an event's start time and, in the calendar, the
/// check circle of a due task. Every row reports how wide its own content is and the list
/// gives all of them the widest, so the titles share one edge whatever the region's clock,
/// script or text size makes of a time.
enum TodayTimeColumn {
    /// The width without any measured row, enough for "22:00" at the default text size.
    static let baseWidth: CGFloat = 52
    static let spacing: CGFloat = 14
}

private struct TimeColumnWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension EnvironmentValues {
    /// The widest time column content among the rows of the list; 0 before any was measured.
    @Entry var todayTimeColumnWidth: CGFloat = 0
}

/// What the measured widths belong to: the rows on show, the text size and the region. A width
/// measured for one of them says nothing about another.
private struct TimeColumnContext<Scope: Hashable & Sendable>: Hashable, Sendable {
    let scope: Scope
    let dynamicTypeSize: DynamicTypeSize
    let localeIdentifier: String
}

private struct TimeColumnMeasure<Scope: Hashable & Sendable>: Sendable {
    var context: TimeColumnContext<Scope>?
    /// The widest content seen in `context`. Within one context it only grows: the rows of a
    /// lazy list come and go, and a column that narrowed again would make the titles jump.
    var widest: CGFloat = 0
    /// The widest content of the rows drawn right now.
    var current: CGFloat = 0

    func width(in context: TimeColumnContext<Scope>) -> CGFloat {
        self.context == context ? widest : current
    }

    mutating func record(_ measured: CGFloat, in context: TimeColumnContext<Scope>) {
        current = measured
        if self.context == context {
            widest = max(widest, measured)
        } else {
            self.context = context
            widest = measured
        }
    }
}

private struct SharedTimeColumn<Scope: Hashable & Sendable>: ViewModifier {
    let scope: Scope

    @State private var measure = TimeColumnMeasure<Scope>()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale

    func body(content: Content) -> some View {
        let context = TimeColumnContext(scope: scope, dynamicTypeSize: dynamicTypeSize, localeIdentifier: locale.identifier)
        content
            .environment(\.todayTimeColumnWidth, measure.width(in: context))
            .onPreferenceChange(TimeColumnWidthKey.self) { [$measure] measured in
                $measure.wrappedValue.record(measured, in: context)
            }
    }
}

extension View {
    /// Gives the event and task rows inside one time column width, that of the widest content.
    /// `scope` names what is on show, such as the month of the calendar: a new scope, text
    /// size or region starts the measuring again.
    func sharesTimeColumn(scope: some Hashable & Sendable) -> some View {
        modifier(SharedTimeColumn(scope: scope))
    }

    /// The content of a row's time column: takes the shared width and, where the row has a
    /// column at all, reports its own.
    fileprivate func timeColumn(width: CGFloat, reports: Bool) -> some View {
        fixedSize(horizontal: true, vertical: false)
            .background {
                if reports {
                    GeometryReader { geometry in
                        Color.clear.preference(key: TimeColumnWidthKey.self, value: geometry.size.width)
                    }
                }
            }
            .frame(minWidth: width, alignment: .leading)
    }
}

/// An event: start time in SF Mono, title and a line with duration, repetition and project.
/// Today names the project; the calendar of a project leaves it out.
struct TodayEventRow: View {
    enum Project {
        /// The project of the event; nil reads "Ohne Projekt".
        case title(String?)
        case hidden
    }

    let entry: CalendarAgendaRowContent
    let project: Project
    let showsSeparator: Bool
    let canOpen: Bool
    let onOpen: () -> Void

    @ScaledMetric(relativeTo: .subheadline) private var timeColumnBase = TodayTimeColumn.baseWidth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.todayTimeColumnWidth) private var sharedTimeColumnWidth

    var body: some View {
        // At accessibility sizes the time stands above the title, which keeps the full width.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: TodayTimeColumn.spacing))
        let detail = visibleDetail
        let timeColumnWidth = max(timeColumnBase, sharedTimeColumnWidth)
        Button(action: onOpen) {
            layout {
                if let startTime {
                    Text(startTime, format: .dateTime.hour().minute())
                        .font(.boardifyTime)
                        .foregroundStyle(.boardifyInk)
                        .timeColumn(width: timeColumnWidth, reports: dynamicTypeSize.isAccessibilitySize == false)
                } else if let columnLabel {
                    // The column is never empty, so an event without a start on this day
                    // still reads as an event and its title lines up with the timed ones.
                    Text(verbatim: columnLabel)
                        .font(.boardifyMetaEmphasis)
                        .foregroundStyle(.boardifyInk)
                        .multilineTextAlignment(.leading)
                        .timeColumn(width: timeColumnWidth, reports: true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.boardifyRowTitle)
                        .foregroundStyle(.boardifyInk)
                        .multilineTextAlignment(.leading)
                    if detail.isEmpty == false {
                        Text(verbatim: detail.joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.boardifyInkSecondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, BoardifyMetrics.rowVerticalPadding)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(canOpen == false)
        .overlay(alignment: .bottom) {
            if showsSeparator {
                Rectangle()
                    .fill(.boardifyLine)
                    .frame(height: BoardifyMetrics.hairline)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(Text(verbatim: ([entry.title, spokenTime] + otherDetail).joined(separator: ", ")))
        // A read-only workspace cannot open the editor, so it promises nothing.
        .accessibilityHint(canOpen ? Text("Öffnet den Termin zum Bearbeiten") : Text(verbatim: ""))
    }

    /// Only a timed event that starts on this day shows its start in the time column.
    private var startTime: Date? {
        entry.isAllDay || entry.dayIndex > 1 ? nil : entry.startsAt
    }

    private var isMiddleDay: Bool {
        entry.dayCount > 1 && entry.dayIndex > 1 && entry.dayIndex < entry.dayCount
    }

    private var isLastDay: Bool {
        entry.dayCount > 1 && entry.dayIndex == entry.dayCount
    }

    /// What stands in the time column of an event that does not start on this day; nil at
    /// accessibility sizes, where the row has no column and `timingDetail` says it instead.
    private var columnLabel: String? {
        guard startTime == nil, dynamicTypeSize.isAccessibilitySize == false else { return nil }
        if entry.isAllDay || isMiddleDay {
            return String(
                localized: "GANZ-\nTÄGIG",
                comment: "Time column of an all-day event in Today and the calendar: two short lines in capitals, in place of a start time."
            )
        }
        return String(
            localized: "BIS\n\(entry.endsAt, format: .dateTime.hour().minute())",
            comment: "Time column on the last day of a multi-day timed event: the word in capitals above the end time."
        )
    }

    /// The line under the title; the timing is left out when the time column already says it.
    private var visibleDetail: [String] {
        if columnLabel == nil, let timingDetail {
            [timingDetail] + otherDetail
        } else {
            otherDetail
        }
    }

    /// The timing part of the detail line, which the spoken label replaces by `spokenTime`.
    private var timingDetail: String? {
        if entry.isAllDay || isMiddleDay {
            String(localized: "Ganztägig", comment: "Agenda row time for an all-day event.")
        } else if isLastDay {
            String(
                localized: "bis \(entry.endsAt, format: .dateTime.hour().minute())",
                comment: "Agenda row time on the last day of a multi-day timed event. The value is the end time."
            )
        } else if entry.dayCount == 1 {
            Duration.seconds(entry.endsAt.timeIntervalSince(entry.startsAt))
                .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        } else {
            nil
        }
    }

    private var otherDetail: [String] {
        var parts: [String] = []
        if entry.dayCount > 1 {
            parts.append(
                String(
                    localized: "Tag \(entry.dayIndex) von \(entry.dayCount)",
                    comment: "Position of this day within a multi-day event. First value is the day number, second the total days."
                )
            )
        }
        switch entry.recurrence {
        case .none:
            break
        case .unknown:
            parts.append(
                String(localized: "Wiederholung nicht unterstützt", comment: "Agenda badge for a recurrence this app version cannot expand.")
            )
        case .daily, .weekly, .monthly, .yearly:
            parts.append(String(localized: BoardEventRecurrenceChoice.label(for: entry.recurrence)))
        }
        if case .title(let title) = project {
            parts.append(
                title ?? String(localized: "Ohne Projekt", comment: "Today event row for an event that belongs to no project.")
            )
        }
        return parts
    }

    private var spokenTime: String {
        if entry.isAllDay || isMiddleDay {
            String(localized: "Ganztägig", comment: "Agenda row time for an all-day event.")
        } else if entry.dayCount > 1, entry.dayIndex == 1 {
            String(
                localized: "ab \(entry.startsAt, format: .dateTime.hour().minute())",
                comment: "Agenda row time on the first day of a multi-day timed event. The value is the start time."
            )
        } else if isLastDay {
            String(
                localized: "bis \(entry.endsAt, format: .dateTime.hour().minute())",
                comment: "Agenda row time on the last day of a multi-day timed event. The value is the end time."
            )
        } else {
            String(
                localized: "\(entry.startsAt, format: .dateTime.hour().minute()) bis \(entry.endsAt, format: .dateTime.hour().minute())",
                comment: "Agenda row time range of a timed event. First value start time, second end time."
            )
        }
    }
}

extension TaskPriority {
    /// P1 to P3 next to the priority mark; no label without a priority.
    var shortLabel: String? {
        switch self {
        case .high: "P1"
        case .medium: "P2"
        case .low: "P3"
        case .none: nil
        }
    }

    var spokenLabel: String? {
        switch self {
        case .high:
            String(localized: "Hohe Priorität", comment: "Task priority label for high.")
        case .medium:
            String(localized: "Mittlere Priorität", comment: "Task priority label for medium.")
        case .low:
            String(localized: "Niedrige Priorität", comment: "Task priority label for low.")
        case .none:
            nil
        }
    }
}
