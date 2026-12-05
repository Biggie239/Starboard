import BoardifyCore
import SwiftUI

struct TodaySurfaceView: View {
    let todayModel: BoardTodayModel
    let hasProjects: Bool
    let onCreateProject: () -> Void
    let onOpenProject: (UUID) -> Void
    let onOpenEvent: (UUID) -> Void

    var body: some View {
        TodayContent(
            todayModel: todayModel,
            hasProjects: hasProjects,
            onCreateProject: onCreateProject,
            onOpenProject: onOpenProject,
            onOpenEvent: onOpenEvent
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.boardifyPaper)
        .safeAreaInset(edge: .bottom) {
            if let undo = todayModel.pendingUndo {
                TodayUndoBanner(
                    taskID: undo.taskID,
                    title: undo.title,
                    onUndo: todayModel.undoLastCompletion,
                    onDismiss: todayModel.dismissUndo
                )
                .padding(.horizontal, BoardifyMetrics.pageMargin)
                .padding(.bottom, 8)
            }
        }
        .navigationTitle("Heute")
        #if os(iOS)
        // The day number is the page's headline, so the bar keeps its title small.
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            todayModel.reloadIfDayChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            todayModel.reload()
        }
        .todayMutationAlerts(model: todayModel)
    }
}

struct TodayContent: View {
    let todayModel: BoardTodayModel
    let hasProjects: Bool
    let onCreateProject: () -> Void
    let onOpenProject: (UUID) -> Void
    let onOpenEvent: (UUID) -> Void

    var body: some View {
        TodayPage(
            state: state,
            sections: todayModel.sections,
            referenceDay: todayModel.referenceDay,
            canMutate: todayModel.canMutate,
            onComplete: todayModel.completeTask(id:),
            onReload: { todayModel.reload() },
            onCreateProject: onCreateProject,
            onOpenProject: onOpenProject,
            onOpenEvent: onOpenEvent
        )
    }

    private var state: TodayPageState {
        if todayModel.loadState == .failed {
            .failed
        } else if hasProjects == false {
            .noProjects
        } else if todayModel.isEmpty {
            .nothingPlanned
        } else {
            .content
        }
    }
}

enum TodayPageState: Equatable {
    case content
    case nothingPlanned
    case noProjects
    case failed
}

/// Today in "Tinte & Signal" (Design.md): the day number, the signal card "Als Nächstes" and flat
/// lists with hairlines. Wide surfaces (Mac, iPad across) put the day, the card and the events
/// in a left column and the tasks on the right.
struct TodayPage: View {
    let state: TodayPageState
    let sections: BoardTodayAggregationResult
    let referenceDay: Date
    let canMutate: Bool
    let onComplete: (UUID) -> Void
    let onReload: () -> Void
    let onCreateProject: () -> Void
    let onOpenProject: (UUID) -> Void
    let onOpenEvent: (UUID) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var hasRoomForColumns = false
    @ScaledMetric(relativeTo: .body) private var leadingColumnWidth: CGFloat = 300

    private var usesColumns: Bool {
        state == .content && hasRoomForColumns && dynamicTypeSize.isAccessibilitySize == false
    }

    var body: some View {
        ScrollView {
            Group {
                if usesColumns {
                    columns
                } else {
                    singleColumn
                }
            }
            .padding(.horizontal, BoardifyMetrics.pageMargin)
            .padding(.top, 12)
            .padding(.bottom, BoardifyMetrics.sectionSpacing)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 720 } action: { hasRoomForColumns = $0 }
    }

    private var singleColumn: some View {
        VStack(alignment: .leading, spacing: BoardifyMetrics.sectionSpacing) {
            // The card brings its own gap, so a day without one keeps a single gap.
            VStack(alignment: .leading, spacing: 0) {
                TodayHeader(day: referenceDay, counts: state == .content ? counts : nil, isWide: false)
                if state == .content {
                    nextUpCard(gap: BoardifyMetrics.sectionSpacing)
                }
            }
            if state == .content {
                taskSection(.overdue, layout: .stacked)
                eventsSection
                taskSection(.dueToday, layout: .stacked)
            } else {
                TodayStateMessage(
                    state: state,
                    canMutate: canMutate,
                    onCreateProject: onCreateProject,
                    onReload: onReload
                )
            }
        }
    }

    /// Events move to the right when there are no tasks, so neither column stands empty.
    private var columns: some View {
        let eventsOnLeft = sections.overdue.isEmpty == false || sections.dueToday.isEmpty == false
        return HStack(alignment: .top, spacing: 40) {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 0) {
                    TodayHeader(day: referenceDay, counts: counts, isWide: true)
                    nextUpCard(gap: 20)
                }
                if eventsOnLeft {
                    eventsSection
                }
            }
            .frame(width: leadingColumnWidth)
            VStack(alignment: .leading, spacing: BoardifyMetrics.sectionSpacing) {
                taskSection(.overdue, layout: .inline)
                taskSection(.dueToday, layout: .inline)
                if eventsOnLeft == false {
                    eventsSection
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var counts: TodayCounts {
        TodayCounts(overdue: sections.overdue.count, events: sections.eventsToday.count, dueToday: sections.dueToday.count)
    }

    private func nextUpCard(gap: CGFloat) -> TodayNextUpCard {
        TodayNextUpCard(
            sections: sections,
            gap: gap,
            canMutate: canMutate,
            onOpenProject: onOpenProject,
            onOpenEvent: onOpenEvent
        )
    }

    private func taskSection(_ kind: TodayTaskSection.Kind, layout: TodayRowLayout) -> TodayTaskSection {
        TodayTaskSection(
            kind: kind,
            items: kind == .overdue ? sections.overdue : sections.dueToday,
            referenceDay: referenceDay,
            layout: layout,
            canMutate: canMutate,
            onComplete: onComplete,
            onOpenProject: onOpenProject
        )
    }

    private var eventsSection: TodayEventsSection {
        TodayEventsSection(
            items: sections.eventsToday,
            referenceDay: referenceDay,
            canMutate: canMutate,
            onOpenEvent: onOpenEvent
        )
    }
}

/// What Today says when it has nothing to list: an empty state or the error with its next step.
private struct TodayStateMessage: View {
    let state: TodayPageState
    let canMutate: Bool
    let onCreateProject: () -> Void
    let onReload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch state {
            case .content, .nothingPlanned:
                BoardifyEmptyState(
                    title: Text("Für heute ist nichts geplant"),
                    detail: Text("Überfällige Aufgaben, heutige Termine und heute fällige Aufgaben erscheinen hier.")
                ) {
                    EmptyView()
                }
            case .noProjects:
                BoardifyEmptyState(
                    title: Text("Heute ist noch leer"),
                    detail: Text("Aufgaben und Termine stammen aus Projekten. Lege ein Projekt an, um Heute zu füllen.")
                ) {
                    Button(action: onCreateProject) {
                        Text("Projekt anlegen")
                    }
                    .buttonStyle(BoardifyPrimaryButtonStyle())
                    .disabled(canMutate == false)
                }
            case .failed:
                BoardifyErrorBanner(
                    title: Text("Heute konnte nicht geladen werden"),
                    detail: Text("Bitte aktualisiere die Ansicht. Deine Daten bleiben unverändert."),
                    actionTitle: Text("Neu laden"),
                    actionSymbol: "arrow.clockwise",
                    action: onReload
                )
            }
        }
    }
}

struct TodayCounts: Equatable {
    let overdue: Int
    let events: Int
    let dueToday: Int
}

/// The large day with weekday and month; next to it (or below, on wide surfaces and at large
/// text sizes) the counts of the day. At accessibility sizes everything stacks.
struct TodayHeader: View {
    let day: Date
    let counts: TodayCounts?
    let isWide: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if isWide {
            VStack(alignment: .leading, spacing: 10) {
                date(showsWeek: true)
                if let counts {
                    TodaySummary(counts: counts, layout: .line)
                }
            }
        } else if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                date(showsWeek: false)
                if let counts {
                    TodaySummary(counts: counts, layout: .list(alignment: .leading))
                }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 14) {
                    date(showsWeek: false)
                    Spacer(minLength: 8)
                    if let counts {
                        TodaySummary(counts: counts, layout: .list(alignment: .trailing))
                            .padding(.bottom, 4)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    date(showsWeek: false)
                    if let counts {
                        TodaySummary(counts: counts, layout: .line)
                    }
                }
            }
        }
    }

    private func date(showsWeek: Bool) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 14))
        return layout {
            DayNumber(Text(day, format: .dateTime.day()))
            VStack(alignment: .leading, spacing: 2) {
                Text(day, format: .dateTime.weekday(.wide))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.boardifyInk)
                Group {
                    if showsWeek {
                        Text(
                            "\(day, format: .dateTime.month(.wide).year()) · KW \(Calendar.current.component(.weekOfYear, from: day))",
                            comment: "Month and calendar week under the day number in Today. First value month and year, second the week number."
                        )
                    } else {
                        Text(day, format: .dateTime.month(.wide).year())
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.boardifyInkSecondary)
            }
            .padding(.bottom, 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).day().month(.wide).year()))
        .accessibilityAddTraits(.isHeader)
    }
}

/// "2 überfällig · 2 Termine · 3 fällig" in SF Mono; overdue in danger red only when there is any.
private struct TodaySummary: View {
    enum Layout {
        /// One count per line, next to the day or below it at large text sizes.
        case list(alignment: HorizontalAlignment)
        /// All counts in one line with separators.
        case line
    }

    let counts: TodayCounts
    let layout: Layout

    var body: some View {
        container {
            Text("\(counts.overdue) überfällig", comment: "Today header: number of overdue tasks.")
                .fontWeight(counts.overdue > 0 ? .bold : .regular)
                .foregroundStyle(counts.overdue > 0 ? Color.boardifyDanger : Color.boardifyInkSecondary)
            if showsSeparators {
                separator
            }
            Text("\(counts.events) Termine", comment: "Today header: number of events today.")
            if showsSeparators {
                separator
            }
            Text("\(counts.dueToday) fällig", comment: "Today header: number of open tasks due today.")
        }
        .font(.boardifyMeta)
        .foregroundStyle(.boardifyInkSecondary)
        .multilineTextAlignment(textAlignment)
        .accessibilityElement(children: .combine)
    }

    private var container: AnyLayout {
        switch layout {
        case let .list(alignment):
            AnyLayout(VStackLayout(alignment: alignment, spacing: 2))
        case .line:
            AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
        }
    }

    private var showsSeparators: Bool {
        if case .line = layout { true } else { false }
    }

    private var textAlignment: TextAlignment {
        if case .list(alignment: .trailing) = layout { .trailing } else { .leading }
    }

    private var separator: some View {
        Text(verbatim: "·")
            .accessibilityHidden(true)
    }
}

/// Short-lived undo offer after completing a task. Stays while it has VoiceOver focus.
struct TodayUndoBanner: View {
    let taskID: UUID
    let title: String
    let onUndo: () -> Void
    let onDismiss: () -> Void

    @AccessibilityFocusState private var isUndoFocused: Bool
    @FocusState private var isUndoKeyboardFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At the largest text sizes the action moves under the text instead of squeezing it.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Text("„\(title)“ erledigt", comment: "Undo banner after completing a task in Today. The value is the task title.")
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onUndo) {
                Text("Widerrufen", comment: "Undoes the last task completion in Today.")
                    .fontWeight(.semibold)
                    #if os(iOS)
                    .frame(minHeight: 44)
                    #endif
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("z", modifiers: .command)
            .accessibilityFocused($isUndoFocused)
            .focused($isUndoKeyboardFocused)
        }
        .foregroundStyle(.boardifyPaper)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.boardifyInk, in: .rect(cornerRadius: BoardifyMetrics.smallCornerRadius))
        .task(id: taskID) {
            AccessibilityNotification.Announcement(
                String(localized: "„\(title)“ erledigt. Widerrufen ist kurz möglich.", comment: "VoiceOver announcement after completing a task in Today. The value is the task title.")
            ).post()
            do {
                try await Task.sleep(for: .seconds(6))
                while isUndoFocused || isUndoKeyboardFocused {
                    try await Task.sleep(for: .seconds(1))
                }
                onDismiss()
            } catch {
                // Cancelled because a newer completion replaced this banner.
            }
        }
    }
}

extension View {
    func todayMutationAlerts(model: BoardTodayModel) -> some View {
        modifier(
            MutationAlertModifier(
                isPresented: Binding(
                    get: { model.presentsMutationError },
                    set: { model.presentsMutationError = $0 }
                ),
                message: { BoardCopy.mutationMessage(for: model.lastMutationError) }
            )
        )
    }

    func todayPresentation(
        todayModel: BoardTodayModel,
        showsEventEditor: Binding<Bool>,
        onSync: @escaping () -> Void
    ) -> some View {
        modifier(
            EventEditorPresentationModifier(
                host: todayModel,
                showsEventEditor: showsEventEditor,
                onDismiss: onSync,
                onContinueEditing: {}
            )
        )
    }
}
