import BoardifyCore
import SwiftUI

/// The calendar of a project in "Tinte & Signal" (Design.md): the month or week with its
/// controls, a grid of days, and below it the events and due tasks of the shown days.
struct CalendarSurfaceView: View {
    let calendarModel: BoardCalendarModel
    let projectTitle: String
    /// The project search; the list shows the events and tasks it finds.
    let search: ProjectSearch
    /// The tasks of the project's board; the open ones appear on the day they are due.
    let tasks: [WorkspaceTaskValue]
    let canMutateTasks: Bool
    let onCreateEvent: () -> Void
    let onOpenEvent: (UUID) -> Void
    let onDeleteEvent: (UUID) -> Void
    let onCompleteTask: (UUID) -> Void
    let onOpenTask: (UUID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            CalendarPeriodHeader(
                month: calendarModel.displayedMonth,
                weekOfYear: calendarModel.viewMode == .week ? calendarModel.selectedWeekOfYear : nil,
                mode: calendarModel.viewMode,
                isShowingToday: calendarModel.isShowingToday,
                onPrevious: calendarModel.showPreviousPeriod,
                onNext: calendarModel.showNextPeriod,
                onCurrent: calendarModel.showCurrentPeriod
            )
            Rectangle()
                .fill(.boardifyLine)
                .frame(height: BoardifyMetrics.hairline)
                .accessibilityHidden(true)
            CalendarAgendaContent(
                calendarModel: calendarModel,
                page: calendarModel.page(tasks: tasks),
                search: search,
                canMutateTasks: canMutateTasks,
                onCreateEvent: onCreateEvent,
                onOpenEvent: onOpenEvent,
                onDeleteEvent: onDeleteEvent,
                onCompleteTask: onCompleteTask,
                onOpenTask: onOpenTask
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.boardifyPaper)
        .navigationTitle(projectTitle)
    }
}

/// The shown month, in the week view with its calendar week, and the controls to move.
struct CalendarPeriodHeader: View {
    let month: Date
    /// The calendar week of the shown week; `nil` in the month view.
    let weekOfYear: Int?
    let mode: BoardCalendarViewMode
    /// Whether today is shown and selected; only then "Heute" has nothing to do.
    let isShowingToday: Bool
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onCurrent: () -> Void

    var body: some View {
        // Large Dynamic Type sizes stack the month above the controls instead of hyphenating it.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                CalendarPeriodTitle(month: month, weekOfYear: weekOfYear)
                    .lineLimit(1)
                Spacer(minLength: 8)
                CalendarPeriodStepButton(direction: .previous, mode: mode, action: onPrevious)
                CalendarPeriodStepButton(direction: .next, mode: mode, action: onNext)
                CalendarCurrentPeriodButton(mode: mode, isShowingToday: isShowingToday, action: onCurrent)
            }
            VStack(alignment: .leading, spacing: 0) {
                CalendarPeriodTitle(month: month, weekOfYear: weekOfYear)
                HStack(spacing: 4) {
                    CalendarPeriodStepButton(direction: .previous, mode: mode, action: onPrevious)
                    CalendarPeriodStepButton(direction: .next, mode: mode, action: onNext)
                    Spacer(minLength: 0)
                    CalendarCurrentPeriodButton(mode: mode, isShowingToday: isShowingToday, action: onCurrent)
                }
            }
        }
        .buttonStyle(.borderless)
        .tint(.boardifyInk)
        .padding(.leading, BoardifyMetrics.pageMargin)
        .padding(.trailing, BoardifyMetrics.pageMargin - 8)
        .padding(.vertical, 2)
    }
}

struct CalendarPeriodTitle: View {
    let month: Date
    let weekOfYear: Int?

    var body: some View {
        Group {
            if let weekOfYear {
                Text(
                    "\(month, format: .dateTime.month(.wide).year()) · KW \(weekOfYear)",
                    comment: "Month and calendar week under the day number in Today. First value month and year, second the week number."
                )
            } else {
                Text(month, format: .dateTime.month(.wide).year())
            }
        }
        .font(.title3.weight(.semibold))
        .foregroundStyle(.boardifyInk)
        .accessibilityAddTraits(.isHeader)
    }
}

struct CalendarPeriodStepButton: View {
    enum Direction {
        case previous
        case next
    }

    let direction: Direction
    let mode: BoardCalendarViewMode
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            label
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .keyboardShortcut(direction == .previous ? .leftArrow : .rightArrow, modifiers: [.command, .option])
        .accessibilityHint(hint)
    }

    @ViewBuilder
    private var label: some View {
        switch (direction, mode) {
        case (.previous, .month):
            Label("Voriger Monat", systemImage: "chevron.backward")
        case (.next, .month):
            Label("Nächster Monat", systemImage: "chevron.forward")
        case (.previous, .week):
            Label {
                Text("Vorige Woche", comment: "Button that moves the calendar's week view one week back.")
            } icon: {
                Image(systemName: "chevron.backward")
            }
        case (.next, .week):
            Label {
                Text("Nächste Woche", comment: "Button that moves the calendar's week view one week ahead.")
            } icon: {
                Image(systemName: "chevron.forward")
            }
        }
    }

    private var hint: Text {
        switch (direction, mode) {
        case (.previous, .month):
            Text("Zeigt die Termine des vorigen Monats")
        case (.next, .month):
            Text("Zeigt die Termine des nächsten Monats")
        case (.previous, .week):
            Text("Zeigt die Termine der vorigen Woche", comment: "VoiceOver hint on the button that moves the calendar one week back.")
        case (.next, .week):
            Text("Zeigt die Termine der nächsten Woche", comment: "VoiceOver hint on the button that moves the calendar one week ahead.")
        }
    }
}

struct CalendarCurrentPeriodButton: View {
    let mode: BoardCalendarViewMode
    let isShowingToday: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Heute", comment: "Jumps the calendar agenda back to the current month.")
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(isShowingToday)
        .accessibilityLabel(spoken)
        // Voice Control hears the word on the button, not only the longer spoken name.
        .accessibilityInputLabels([Text("Heute"), spoken])
    }

    private var spoken: Text {
        switch mode {
        case .month:
            Text("Zum aktuellen Monat")
        case .week:
            Text("Zur aktuellen Woche", comment: "VoiceOver label of the button that returns the calendar to the current week.")
        }
    }
}

/// The switch Woche · Monat and the grid of days. A day shows its number, a dot when it has
/// events and a ring when tasks are due; the selected day sits in an ink circle, today in a ring.
struct CalendarGridSection: View {
    let mode: BoardCalendarViewMode
    /// `Calendar` weekday numbers in the order of the columns.
    let weekdayOrder: [Int]
    let weeks: [[BoardCalendarGridDay]]
    let onSetMode: (BoardCalendarViewMode) -> Void
    let onSelect: (Date) -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 6) {
            Picker(
                "Kalenderansicht",
                selection: Binding(get: { mode }, set: { onSetMode($0) })
            ) {
                Text("Woche", comment: "Calendar view that shows one week.").tag(BoardCalendarViewMode.week)
                Text("Monat", comment: "Calendar view that shows the whole month.").tag(BoardCalendarViewMode.month)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel(Text("Kalenderansicht", comment: "VoiceOver label of the switch between week and month in the calendar."))
            .padding(.bottom, 6)

            Group {
                HStack(spacing: 0) {
                    ForEach(weekdayOrder, id: \.self) { weekday in
                        Text(verbatim: symbol(for: weekday))
                            .font(.boardifyMeta)
                            .tracking(0.6)
                            .foregroundStyle(.boardifyInkSecondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                // Every day speaks its own weekday.
                .accessibilityHidden(true)

                ForEach(weeks, id: \.first?.day) { week in
                    HStack(spacing: 0) {
                        ForEach(week) { day in
                            CalendarGridCell(day: day) { onSelect(day.day) }
                        }
                    }
                }
            }
            // Seven columns cannot grow without end; the list below carries every detail in
            // full size, and a long press shows a day large.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    /// The short weekday in capitals without its dot: MO, DI, … or MON, TUE, ….
    private func symbol(for weekday: Int) -> String {
        var calendar = Calendar.current
        calendar.locale = locale
        let symbols = calendar.shortStandaloneWeekdaySymbols
        guard symbols.indices.contains(weekday - 1) else { return "" }
        return BoardCalendarWeekdayLabel.capitals(symbols[weekday - 1], locale: locale)
    }
}

private struct CalendarGridCell: View {
    let day: BoardCalendarGridDay
    let onSelect: () -> Void

    @ScaledMetric(relativeTo: .callout) private var circle: CGFloat = 30
    #if os(macOS)
    private let minHeight: CGFloat = 38
    #else
    private let minHeight: CGFloat = 44
    #endif

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 3) {
                Text(day.day, format: .dateTime.day())
                    .font(.callout.weight(day.isToday || day.isSelected ? .bold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(numberStyle)
                    .frame(minWidth: circle, minHeight: circle)
                    .background {
                        if day.isSelected {
                            Circle().fill(.boardifyInk)
                        } else if day.isToday {
                            Circle().strokeBorder(.boardifyInk, lineWidth: 1.5)
                        }
                    }
                HStack(spacing: 3) {
                    if day.eventCount > 0 {
                        Circle()
                            .fill(.boardifyInk)
                            .frame(width: 5, height: 5)
                    }
                    if day.dueTaskCount > 0 {
                        Circle()
                            .strokeBorder(.boardifyInk, lineWidth: 1.2)
                            .frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spokenDay)
        .accessibilityValue(spokenItems)
        .accessibilityAddTraits(day.isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Text(day.day, format: .dateTime.weekday(.wide).day().month(.wide))
        }
    }

    private var numberStyle: Color {
        if day.isSelected {
            return .boardifyPaper
        }
        return day.isInDisplayedMonth ? .boardifyInk : .boardifyInkSecondary
    }

    private var spokenDay: Text {
        if day.isToday {
            return Text(
                "Heute · \(day.day, format: .dateTime.weekday(.wide).day().month(.wide))",
                comment: "Agenda day header for the current day. The value is the weekday and date."
            )
        }
        return Text(day.day, format: .dateTime.weekday(.wide).day().month(.wide))
    }

    private var spokenItems: Text {
        CalendarDayHeader.spokenCounts(events: day.eventCount, dueTasks: day.dueTaskCount)
    }
}

/// The grid and, below it, the events and due tasks of the shown days in "Tinte & Signal"
/// (Design.md): flat on paper, one section per day with its label over an ink rule, and rows
/// like in Today. On iPhone and iPad it stays a system list, so swiping to delete keeps working;
/// only its look is Boardify's. Choosing a day in the grid scrolls the list to it.
struct CalendarAgendaContent: View {
    let calendarModel: BoardCalendarModel
    let page: BoardCalendarPage
    let search: ProjectSearch
    let canMutateTasks: Bool
    let onCreateEvent: () -> Void
    let onOpenEvent: (UUID) -> Void
    let onDeleteEvent: (UUID) -> Void
    let onCompleteTask: (UUID) -> Void
    let onOpenTask: (UUID) -> Void

    /// Counts the taps on a day and the switches of the view, so choosing the selected day
    /// again scrolls to it as well.
    @State private var scrollRequests = 0
    /// The grid's measured height; it decides together with the space whether the grid stays.
    @State private var gridHeight: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let days = search.agendaDays(page.days)
        GeometryReader { geometry in
            // The grid stays above the list while it leaves the list enough room, so choosing
            // a day never scrolls it away. A month on an iPhone, an iPhone across or large text
            // make it the list's first row, and it scrolls with it.
            let pinsGrid = BoardCalendarGridPlacement.pinsGrid(
                gridHeight: gridHeight.map(Double.init),
                availableHeight: Double(geometry.size.height)
            )
            VStack(spacing: 0) {
                if pinsGrid {
                    grid
                        .frame(maxWidth: 760, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, BoardifyMetrics.pageMargin)
                        .padding(.top, 12)
                        .padding(.bottom, 6)
                    Rectangle()
                        .fill(.boardifyLine)
                        .frame(height: BoardifyMetrics.hairline)
                        .accessibilityHidden(true)
                }
                ScrollViewReader { proxy in
                    container {
                        if pinsGrid == false {
                            grid
                                .calendarAgendaRow(top: 12)
                        }
                        content(days)
                    }
                    .sharesTimeColumn(scope: page.weeks.first?.first?.day)
                    // A tap on the selected day again counts as a request of its own; "Heute"
                    // and the arrows change the selected day.
                    .onChange(of: scrollRequests) {
                        scroll(proxy, in: days)
                    }
                    .onChange(of: calendarModel.selectedDay) {
                        scroll(proxy, in: days)
                    }
                }
            }
        }
    }

    /// Brings the selected day to the top of the list, or the next day that has anything.
    private func scroll(_ proxy: ScrollViewProxy, in days: [BoardAgendaDay]) {
        let selected = calendarModel.selectedDay
        guard let target = days.first(where: { $0.day >= selected })?.day else { return }
        if reduceMotion {
            proxy.scrollTo(target, anchor: .top)
        } else {
            withAnimation {
                proxy.scrollTo(target, anchor: .top)
            }
        }
    }

    private var grid: some View {
        CalendarGridSection(
            mode: calendarModel.viewMode,
            weekdayOrder: calendarModel.weekdayOrder,
            weeks: page.weeks,
            onSetMode: { mode in
                calendarModel.setViewMode(mode)
                scrollRequests += 1
            },
            onSelect: { day in
                calendarModel.select(day: day)
                scrollRequests += 1
            }
        )
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            gridHeight = height
        }
    }

    @ViewBuilder
    private func content(_ days: [BoardAgendaDay]) -> some View {
        if calendarModel.loadState == .failed {
            BoardifyErrorBanner(
                title: Text("Termine konnten nicht geladen werden"),
                detail: Text("Prüfe die Verbindung und lade die Ansicht neu."),
                actionTitle: Text("Neu laden"),
                actionSymbol: "arrow.clockwise",
                action: { calendarModel.reload() }
            )
            .calendarAgendaRow(top: 16)
        } else if page.days.isEmpty {
            BoardifyEmptyState(title: emptyTitle, detail: emptyDetail) {
                Button(action: onCreateEvent) {
                    Text("Termin anlegen")
                }
                .buttonStyle(BoardifyPrimaryButtonStyle())
                .disabled(calendarModel.canMutate == false)
            }
            .calendarAgendaRow(top: 16)
        } else {
            rows(days)
        }
    }

    private var emptyTitle: Text {
        switch calendarModel.viewMode {
        case .month:
            Text("Keine Termine in diesem Monat")
        case .week:
            Text("Keine Termine in dieser Woche", comment: "Empty state title of the calendar's week view.")
        }
    }

    private var emptyDetail: Text {
        switch calendarModel.viewMode {
        case .month:
            Text("Plane Termine für dieses Projekt. Wiederkehrende Termine erscheinen in jedem Monat.")
        case .week:
            Text(
                "Plane Termine für dieses Projekt. Aufgaben mit Fälligkeit erscheinen an ihrem Tag.",
                comment: "Empty state detail of the calendar's week view."
            )
        }
    }

    @ViewBuilder
    private func container<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        #if os(macOS)
        // The Mac has no swipe actions, and its list would add its own row gaps and insets.
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                rows()
            }
            .padding(.bottom, BoardifyMetrics.sectionSpacing)
        }
        #else
        List {
            rows()
                .navigationBarFollowsScrolling()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        #endif
    }

    private func rows(_ days: [BoardAgendaDay]) -> some View {
        ForEach(days) { day in
            // One section per day: the list then knows its rows without building each of them.
            Section {
                CalendarDayHeader(
                    day: day.day,
                    relative: day.relative,
                    eventCount: day.entries.count,
                    dueTaskCount: day.tasks.count
                )
                .calendarAgendaRow(top: day.id == days.first?.id ? 16 : BoardifyMetrics.sectionSpacing)
                .id(day.day)
                ForEach(day.entries) { entry in
                    CalendarAgendaRow(
                        entry: CalendarAgendaRowContent(entry: entry),
                        showsSeparator: entry.id != day.entries.last?.id || day.tasks.isEmpty == false,
                        canMutate: calendarModel.canMutate,
                        onOpen: { onOpenEvent(entry.occurrence.eventID) },
                        onDelete: { onDeleteEvent(entry.occurrence.eventID) }
                    )
                    .calendarAgendaRow()
                }
                ForEach(day.tasks) { task in
                    TodayTaskRow(
                        content: TodayTaskRowContent(
                            title: task.title,
                            projectTitle: nil,
                            priority: task.priority,
                            daysOverdue: Self.daysOverdue(task)
                        ),
                        layout: .stacked,
                        showsSeparator: task.id != day.tasks.last?.id,
                        canMutate: canMutateTasks,
                        destination: .task,
                        alignsWithEvents: true,
                        onComplete: { onCompleteTask(task.id) },
                        onOpenProject: { onOpenTask(task.id) }
                    )
                    .calendarAgendaRow()
                }
            }
        }
    }

    /// Whole days a task is past its due day; 0 when it is due today or later.
    private static func daysOverdue(_ task: WorkspaceTaskValue) -> Int {
        guard let dueAt = task.dueAt else { return 0 }
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: dueAt),
            to: calendar.startOfDay(for: .now)
        ).day ?? 0
        return max(0, days)
    }
}

private extension View {
    /// A row of the agenda: on paper with page margins; the rows draw their own hairlines.
    func calendarAgendaRow(top: CGFloat = 0) -> some View {
        let row = frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        #if os(macOS)
        return row
            .padding(.top, top)
            .padding(.horizontal, BoardifyMetrics.pageMargin)
        #else
        return row
            .listRowInsets(
                EdgeInsets(top: top, leading: BoardifyMetrics.pageMargin, bottom: 0, trailing: BoardifyMetrics.pageMargin)
            )
            .listRowBackground(Color.boardifyPaper)
            .listRowSeparator(.hidden)
        #endif
    }
}

/// The label of a day: "SO 27.09. · HEUTE" over the ink rule, with the number of its events and
/// due tasks. VoiceOver reads the full weekday and date and names both numbers.
struct CalendarDayHeader: View {
    let day: Date
    let relative: BoardAgendaRelativeDay
    let eventCount: Int
    let dueTaskCount: Int

    @Environment(\.locale) private var locale

    var body: some View {
        SectionHeader(title: title, count: Text(eventCount + dueTaskCount, format: .number))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityValue(Self.spokenCounts(events: eventCount, dueTasks: dueTaskCount))
            .accessibilityAddTraits(.isHeader)
    }

    /// "2 Termine", and with due tasks "2 Termine, 3 fällig".
    static func spokenCounts(events: Int, dueTasks: Int) -> Text {
        var parts = [String(localized: "\(events) Termine", comment: "VoiceOver: number of events on an agenda day.")]
        if dueTasks > 0 {
            parts.append(String(localized: "\(dueTasks) fällig", comment: "Today header: number of open tasks due today."))
        }
        return Text(verbatim: parts.formatted(.list(type: .and, width: .narrow)))
    }

    /// The short weekday in capitals without its dot, then day and month as numbers.
    private var shortDay: String {
        let weekday = BoardCalendarWeekdayLabel.capitals(
            day.formatted(.dateTime.weekday(.abbreviated).locale(locale)),
            locale: locale
        )
        return weekday + " " + day.formatted(BoardTaskCard.dayFormat(showsYear: false))
    }

    private var title: Text {
        switch relative {
        case .today:
            Text("\(shortDay) · HEUTE", comment: "Agenda day label for today, in capitals. The value is the short weekday and date, e.g. SO 27.09.")
        case .tomorrow:
            Text("\(shortDay) · MORGEN", comment: "Agenda day label for tomorrow, in capitals. The value is the short weekday and date, e.g. MO 28.09.")
        case .other:
            Text(verbatim: shortDay)
        }
    }

    private var spoken: Text {
        switch relative {
        case .today:
            Text(
                "Heute · \(day, format: .dateTime.weekday(.wide).day().month(.wide))",
                comment: "Agenda day header for the current day. The value is the weekday and date."
            )
        case .tomorrow:
            Text(
                "Morgen · \(day, format: .dateTime.weekday(.wide).day().month(.wide))",
                comment: "Agenda day header for the next day. The value is the weekday and date."
            )
        case .other:
            Text(day, format: .dateTime.weekday(.wide).day().month(.wide))
        }
    }
}

/// Narrow, equatable row input so rows only re-render when their own entry changes.
struct CalendarAgendaRowContent: Equatable {
    let title: String
    let startsAt: Date
    let endsAt: Date
    let isAllDay: Bool
    let dayIndex: Int
    let dayCount: Int
    let recurrence: BoardRecurrence

    init(entry: BoardAgendaEntry) {
        title = entry.occurrence.title
        startsAt = entry.occurrence.startsAt
        endsAt = entry.occurrence.endsAt
        isAllDay = entry.occurrence.isAllDay
        dayIndex = entry.dayIndex
        dayCount = entry.dayCount
        recurrence = BoardRecurrence.parse(entry.occurrence.recurrenceValue)
    }
}

/// An event in the agenda: the row of Today without the project, plus deleting.
struct CalendarAgendaRow: View {
    let entry: CalendarAgendaRowContent
    let showsSeparator: Bool
    let canMutate: Bool
    let onOpen: () -> Void
    let onDelete: () -> Void

    var body: some View {
        TodayEventRow(
            entry: entry,
            project: .hidden,
            showsSeparator: showsSeparator,
            canOpen: true,
            onOpen: onOpen
        )
        .accessibilityActions {
            if canMutate {
                Button("Löschen", action: onDelete)
            }
        }
        // Not `role: .destructive`: that removes the row before the confirmation, and
        // a cancelled deletion then leaves the list without it (or crashes the list).
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canMutate {
                Button("Löschen", action: onDelete)
                    .tint(.red)
            }
        }
        .contextMenu {
            if canMutate {
                Button("Löschen", role: .destructive, action: onDelete)
            }
        }
    }
}
