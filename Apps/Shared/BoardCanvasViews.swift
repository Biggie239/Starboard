import BoardifyCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct BoardDetailPane: View {
    let model: BoardWorkspaceModel
    let onCreateProject: () -> Void
    let onCreateTask: (UUID) -> Void
    let onCreateColumn: () -> Void
    let onDeleteTask: (WorkspaceTaskValue) -> Void
    let onBootstrapColumns: () -> Void
    let onOpenTask: (WorkspaceTaskValue) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if showsBanner {
                BoardBannerView(banner: model.banner, canMutate: model.canMutate, onBootstrap: onBootstrapColumns)
                    .padding(.horizontal, BoardifyMetrics.pageMargin)
                    .padding(.top, 12)
            }

            if model.loadState == .failed {
                boardState {
                    BoardifyErrorBanner(
                        title: Text("Board konnte nicht geladen werden"),
                        detail: Text("Bitte aktualisiere die Ansicht. Deine Daten bleiben unverändert."),
                        actionTitle: Text("Aktualisieren"),
                        actionSymbol: "arrow.clockwise",
                        action: { model.reload() }
                    )
                }
            } else if model.hasNoProjects {
                boardState {
                    BoardifyEmptyState(
                        title: Text("Wähle oder lege ein Projekt an"),
                        detail: Text("In der Seitenliste erscheinen deine Projekte. Neu angelegte Boards starten mit drei Spalten.")
                    ) {
                        Button(action: onCreateProject) {
                            Text("Projekt anlegen")
                        }
                        .buttonStyle(BoardifyPrimaryButtonStyle())
                        .disabled(model.canMutate == false)
                    }
                }
            } else if model.board == nil {
                boardState {
                    BoardifyEmptyState(
                        title: Text("Kein Projekt ausgewählt"),
                        detail: Text("Wähle ein Projekt in der Liste, um das Board zu öffnen.")
                    ) {
                        EmptyView()
                    }
                }
            } else if model.selectedProjectHasNoColumns {
                boardState {
                    BoardifyEmptyState(
                        title: Text("Dieses Projekt hat noch keine Spalten"),
                        detail: Text("Lege die Standardspalten an, um Aufgaben zu planen. Bestehende Daten bleiben erhalten.")
                    ) {
                        Button(action: onBootstrapColumns) {
                            Text("Standardspalten anlegen")
                        }
                        .buttonStyle(BoardifyPrimaryButtonStyle())
                        .disabled(model.canMutate == false)
                    }
                }
            } else {
                BoardCanvas(
                    projectTitle: model.selectedProject?.title ?? "",
                    // With a project search, only the cards it finds stay in their columns.
                    columns: model.visibleColumns,
                    canMutate: model.canMutate,
                    tagsForTask: { model.tags(for: $0) },
                    subtaskProgressForTask: { model.subtaskProgress(for: $0) },
                    attachmentCountForTask: { model.attachmentCount(forTask: $0) },
                    onMove: { sources, columnID, position in
                        model.moveTasks(
                            sources: sources,
                            destinationColumnID: columnID,
                            position: position
                        )
                    },
                    onToggleCompleted: { task, isCompleted in
                        model.setTaskCompleted(id: task.id, isCompleted: isCompleted)
                    },
                    onDeleteTask: onDeleteTask,
                    onCreateTask: onCreateTask,
                    onCreateColumn: onCreateColumn,
                    onOpenTask: onOpenTask,
                    onEditColumn: { column in
                        model.columnBeingEdited = column
                    },
                    onShiftColumn: { columnID, direction in
                        model.shiftColumn(id: columnID, direction: direction)
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(model.selectedProject?.title ?? String(localized: "Board", comment: "Fallback navigation title when no project is selected."))
    }

    /// The hint about missing default columns stays away while the empty board offers the same action.
    private var showsBanner: Bool {
        model.banner != .none && (model.banner != .needsDefaultColumns || model.selectedProjectHasNoColumns == false)
    }

    private func boardState<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(.horizontal, BoardifyMetrics.pageMargin)
                .padding(.top, 12)
                .padding(.bottom, BoardifyMetrics.sectionSpacing)
                .navigationBarFollowsScrolling()
        }
    }
}

struct ProjectSurfaceHost<NoteDetail: View>: View {
    let model: BoardWorkspaceModel
    @Bindable var notesModel: BoardNotesModel
    let calendarModel: BoardCalendarModel
    @Binding var surface: BoardProjectSurface
    let onCreateProject: () -> Void
    let onCreateTask: (UUID) -> Void
    let onCreateColumn: () -> Void
    let onDeleteTask: (WorkspaceTaskValue) -> Void
    let onBootstrapColumns: () -> Void
    let onOpenTask: (WorkspaceTaskValue) -> Void
    let onCreateNote: () -> Void
    let onOpenNote: (NoteValue) -> Void
    let onDeleteNote: (NoteValue) -> Void
    let onCreateEvent: () -> Void
    let onOpenEvent: (UUID) -> Void
    let onDeleteEvent: (UUID) -> Void
    /// Whether the open note stands beside the list (iPad, Mac) instead of being pushed.
    let showsNoteDetailBeside: Bool
    @ViewBuilder let noteDetail: (_ replacesList: Bool) -> NoteDetail

    var body: some View {
        VStack(spacing: 0) {
            ProjectSurfaceTabs(selection: $surface)

            if findsNothing {
                ProjectSearchEmptyHint(query: model.searchText)
            }

            Group {
                switch surface {
                case .board:
                    BoardDetailPane(
                        model: model,
                        onCreateProject: onCreateProject,
                        onCreateTask: onCreateTask,
                        onCreateColumn: onCreateColumn,
                        onDeleteTask: onDeleteTask,
                        onBootstrapColumns: onBootstrapColumns,
                        onOpenTask: onOpenTask
                    )
                case .notes:
                    NotesSurfaceView(
                        notesModel: notesModel,
                        projectTitle: model.selectedProject?.title
                            ?? String(localized: "Notizen", comment: "Fallback navigation title for the notes surface."),
                        search: model.projectSearch,
                        showsDetailBeside: showsNoteDetailBeside,
                        onCreateNote: onCreateNote,
                        onOpenNote: onOpenNote,
                        onDeleteNote: onDeleteNote,
                        detail: noteDetail
                    )
                case .calendar:
                    CalendarSurfaceView(
                        calendarModel: calendarModel,
                        projectTitle: model.selectedProject?.title
                            ?? String(localized: "Kalender", comment: "Fallback navigation title for the calendar surface."),
                        search: model.projectSearch,
                        tasks: model.board?.tasks ?? [],
                        canMutateTasks: model.canMutate,
                        onCreateEvent: onCreateEvent,
                        onOpenEvent: onOpenEvent,
                        onDeleteEvent: onDeleteEvent,
                        onCompleteTask: { model.setTaskCompleted(id: $0, isCompleted: true) },
                        onOpenTask: { model.openTask(id: $0) }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.boardifyPaper)
        // One system search field for the project (Design.md): it filters the surface that
        // shows, and its text stays while switching between board, notes and calendar.
        .searchable(
            text: Binding(get: { model.searchText }, set: { model.searchText = $0 }),
            placement: searchPlacement,
            prompt: Text("Im Projekt suchen", comment: "Prompt of the search field of a project; it filters board, notes and calendar.")
        )
    }

    /// iPad and Mac show the field in the toolbar. On the iPhone it stands under the title and
    /// folds away with it while the content scrolls down; back at the top it returns, and a
    /// search in use stays (decision of 12 Nov 2026). The lists of the surfaces hand their
    /// scrolling to the bar (`navigationBarFollowsScrolling`), because the tab row and the
    /// board's sideways scroll view stand between them.
    private var searchPlacement: SearchFieldPlacement {
        #if os(iOS)
        showsNoteDetailBeside ? .automatic : .navigationBarDrawer(displayMode: .automatic)
        #else
        .automatic
        #endif
    }

    /// Whether the search is on and the shown surface has entries, but none that match.
    private var findsNothing: Bool {
        let search = model.projectSearch
        guard search.isActive else { return false }
        switch surface {
        case .board:
            return model.columns.contains { $0.tasks.isEmpty == false }
                && model.visibleColumns.allSatisfy(\.tasks.isEmpty)
        case .notes:
            return notesModel.notes.isEmpty == false && notesModel.notes(matching: search).isEmpty
        case .calendar:
            let days = calendarModel.page(tasks: model.board?.tasks ?? []).days
            return days.isEmpty == false && search.agendaDays(days).isEmpty
        }
    }
}

/// Below the tabs when the project search finds nothing in the shown surface.
private struct ProjectSearchEmptyHint: View {
    let query: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Keine Treffer", comment: "Project search: nothing in the shown surface matches.")
                .font(.boardifyRowTitle)
                .foregroundStyle(.boardifyInk)
            Text(
                "Nichts in dieser Ansicht enthält „\(query.trimmingCharacters(in: .whitespacesAndNewlines))“.",
                comment: "Project search: explanation below 'Keine Treffer'. The value is the search text."
            )
            .font(.subheadline)
            .foregroundStyle(.boardifyInkSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, BoardifyMetrics.pageMargin)
        .padding(.vertical, BoardifyMetrics.rowVerticalPadding)
        .accessibilityElement(children: .combine)
    }
}

/// Board · Notizen · Kalender as underline tabs (Design.md): the active tab in ink with an ink
/// underline, the row closed by a hairline. VoiceOver reads them as tabs with their state; the
/// lines are drawn outside the tab bar element, because everything inside it is read as a tab.
struct ProjectSurfaceTabs: View {
    @Binding var selection: BoardProjectSurface

    var body: some View {
        VStack(spacing: 0) {
            // At the largest text sizes the tabs scroll sideways instead of being cut off.
            ViewThatFits(in: .horizontal) {
                tabRow
                ScrollView(.horizontal) {
                    tabRow
                }
                // `.hidden` still shows a scroller on a Mac set to always show them.
                .scrollIndicators(.never)
            }
            // The active underline covers the hairline.
            .padding(.bottom, -BoardifyMetrics.hairline)
            .zIndex(1)
            Rectangle()
                .fill(.boardifyLine)
                .frame(height: BoardifyMetrics.hairline)
                .accessibilityHidden(true)
        }
    }

    private var tabRow: some View {
        HStack(alignment: .bottom, spacing: 22) {
            tab(.board) {
                Text("Board", comment: "Project surface tab for the kanban board.")
            }
            tab(.notes) {
                Text("Notizen", comment: "Project surface tab for project notes.")
            }
            tab(.calendar) {
                Text("Kalender", comment: "Project surface tab for the project calendar.")
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .accessibilityLabel("Projektfläche")
        .overlayPreferenceValue(SelectedTabBoundsKey.self) { anchor in
            GeometryReader { proxy in
                if let anchor {
                    let bounds = proxy[anchor]
                    Rectangle()
                        .fill(.boardifyInk)
                        .frame(width: bounds.width, height: BoardifyMetrics.columnRule)
                        .offset(x: bounds.minX, y: bounds.maxY - BoardifyMetrics.columnRule)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, BoardifyMetrics.pageMargin)
    }

    private func tab(_ surface: BoardProjectSurface, @ViewBuilder title: () -> Text) -> some View {
        let isSelected = selection == surface
        return Button {
            selection = surface
        } label: {
            title()
                .font(Self.tabFont.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.boardifyInk : Color.boardifyInkSecondary)
                .padding(.top, 8)
                .padding(.bottom, 10)
                #if os(iOS)
                .frame(minHeight: 44, alignment: .bottom)
                #endif
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .anchorPreference(key: SelectedTabBoundsKey.self, value: .bounds) { isSelected ? $0 : nil }
    }

    #if os(macOS)
    private static let tabFont = Font.body
    #else
    private static let tabFont = Font.subheadline
    #endif
}

/// Where the active tab is, so its underline can be drawn outside the tab bar element.
private struct SelectedTabBoundsKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// A notice above the board, such as read-only or a running copy: a banner with radius 8 on
/// surface 2 with a hairline, the symbol, title and explanation, and the next step when there is one.
struct BoardBannerView: View {
    let banner: BoardWorkspaceBanner
    let canMutate: Bool
    let onBootstrap: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.boardifyInkSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.boardifyInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.boardifyInkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("\(title). \(detail)", comment: "VoiceOver label of a board banner: its title, then its explanation."))
                if banner == .needsDefaultColumns {
                    Button(action: onBootstrap) {
                        Label {
                            Text("Standardspalten anlegen")
                        } icon: {
                            Image(systemName: "plus")
                                .accessibilityHidden(true)
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.boardifyInk)
                        #if os(iOS)
                        .frame(minHeight: 44)
                        #endif
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(canMutate == false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(.boardifySurface2, in: .rect(cornerRadius: BoardifyMetrics.smallCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: BoardifyMetrics.smallCornerRadius)
                .strokeBorder(.boardifyLine, lineWidth: BoardifyMetrics.hairline)
        }
        .accessibilityElement(children: .contain)
    }

    private var symbol: String {
        switch banner {
        case .none, .needsDefaultColumns:
            "info.circle"
        case .transferInProgress, .backupInProgress:
            "arrow.triangle.2.circlepath"
        case .readOnly:
            "lock"
        }
    }

    private var title: String {
        switch banner {
        case .none:
            ""
        case .transferInProgress:
            String(localized: "Kopie läuft", comment: "Banner title while a local workspace is being copied into Apple.")
        case .backupInProgress:
            String(localized: "Backup läuft", comment: "Banner title while a backup is being written or restored.")
        case .readOnly:
            String(localized: "Nur Lesen", comment: "Banner title when the board cannot be edited.")
        case .needsDefaultColumns:
            String(localized: "Keine Erledigt-Spalte", comment: "Banner title when completing a task has no completion column.")
        }
    }

    private var detail: String {
        switch banner {
        case .none:
            ""
        case .transferInProgress:
            String(localized: "Während der Kopie in den Apple-Workspace kannst du das Board nicht ändern. Deine lokalen Daten bleiben erhalten.", comment: "Banner detail while a workspace copy is running.")
        case .backupInProgress:
            String(localized: "Solange Starboard ein Backup schreibt oder wiederherstellt, kannst du nichts ändern.", comment: "Shown while a backup is being written or restored: nothing can be edited until it is done.")
        case .readOnly:
            String(localized: "Das Apple-Profil ist gerade nicht schreibbereit. Du kannst das Board ansehen, aber nicht ändern.", comment: "Banner detail for a read-only Apple workspace.")
        case .needsDefaultColumns:
            String(localized: "Erledigte Aufgaben bleiben in ihrer Spalte, bis Standardspalten angelegt sind.", comment: "Banner detail when a project has no completion column.")
        }
    }
}

struct BoardStatusContent: View {
    let title: LocalizedStringResource
    let detail: LocalizedStringResource
    var actionTitle: LocalizedStringResource?
    var action: (() -> Void)?
    var actionDisabled = false
    var systemImage = "rectangle.split.3x1"

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
                // Announce the state, never the SF Symbol name (e.g. sun.max → "Helligkeit Höher").
                .accessibilityLabel(Text(title))
        } description: {
            Text(detail)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .disabled(actionDisabled)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The kanban board in "Tinte & Signal" (Design.md): flat columns on paper, each with its head,
/// its cards and "Aufgabe hinzufügen", and "+ Spalte" after the last column.
struct BoardCanvas: View {
    let projectTitle: String
    let columns: [BoardColumnPresentation]
    let canMutate: Bool
    let tagsForTask: (UUID) -> [BoardTaskTagPresentation]
    let subtaskProgressForTask: (UUID) -> BoardSubtaskProgress
    let attachmentCountForTask: (UUID) -> Int
    let onMove: ([UUID], UUID, BoardReorderPosition) -> Void
    let onToggleCompleted: (WorkspaceTaskValue, Bool) -> Void
    let onDeleteTask: (WorkspaceTaskValue) -> Void
    let onCreateTask: (UUID) -> Void
    let onCreateColumn: () -> Void
    let onOpenTask: (WorkspaceTaskValue) -> Void
    let onEditColumn: (BoardColumnValue) -> Void
    let onShiftColumn: (UUID, BoardColumnShiftDirection) -> Void

    /// Cards name days relative to today, so the board follows the date at midnight.
    @State private var today = Date.now
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    #if os(macOS)
    private let columnSpacing: CGFloat = 20
    private let cardSpacing: CGFloat = 8
    private let topPadding: CGFloat = 20
    #else
    private let columnSpacing: CGFloat = 14
    private let cardSpacing: CGFloat = 10
    private let topPadding: CGFloat = 16
    #endif

    var body: some View {
        GeometryReader { geo in
            ScrollView(.horizontal) {
                boardColumns(boardHeight: geo.size.height)
                    .padding(.horizontal, BoardifyMetrics.pageMargin)
                    .padding(.top, topPadding)
                    .scrollsOneDirectionPerDrag()
            }
            #if os(macOS)
            .scrollIndicators(.never, axes: .vertical)
            #else
            // Sideways the columns end at the safe area, so they do not run under the system
            // rail of the iPhone Duo's outer display (user decision of 11.10.2026). Up and
            // down they still pass under the bars.
            .mask {
                Rectangle()
                    .ignoresSafeArea(.container, edges: .vertical)
            }
            #endif
        }
        .accessibilityLabel(
            String(
                localized: "Board \(projectTitle)",
                comment: "Accessibility label for the kanban canvas. The interpolated value is the project title."
            )
        )
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            today = .now
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            today = .now
        }
    }

    /// Wide enough for a card's meta line; on the iPhone the next column peeks in from the edge.
    private var columnWidth: CGFloat {
        #if os(macOS)
        dynamicTypeSize.isAccessibilitySize ? 320 : 248
        #else
        if dynamicTypeSize.isAccessibilitySize {
            return 360
        }
        return horizontalSizeClass == .compact ? 296 : 272
        #endif
    }

    @ViewBuilder
    private func boardColumns(boardHeight: CGFloat) -> some View {
        let columnHeight = max(boardHeight - topPadding, 240)
        let moveTargets = columns.map { BoardTaskCardMoveTarget(id: $0.id, title: $0.column.title) }
        if #available(iOS 27, macOS 27, *) {
            HStack(alignment: .top, spacing: columnSpacing) {
                ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                    boardColumn(column, index: index, height: columnHeight) {
                        ForEach(column.tasks) { task in
                            columnTaskRow(task, in: column, moveTargets: moveTargets)
                        }
                        .reorderable(collectionID: column.id)
                    } well: {
                        columnDropWell(in: column)
                    }
                }
                addColumnButton
            }
            .reorderContainer(
                for: WorkspaceTaskValue.self,
                in: UUID.self,
                isEnabled: canMutate,
                move: applyTaskReorder
            )
            .dragContainer(for: WorkspaceTaskValue.self) { draggedID in
                columns.lazy.flatMap(\.tasks).first { $0.id == draggedID }.map { [$0] } ?? []
            }
        } else {
            HStack(alignment: .top, spacing: columnSpacing) {
                ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                    boardColumn(column, index: index, height: columnHeight) {
                        ForEach(column.tasks) { task in
                            columnTaskRow(task, in: column, moveTargets: moveTargets)
                        }
                    } well: {
                        Color.clear
                    }
                }
                addColumnButton
            }
        }
    }

    private func boardColumn<Tasks: View, Well: View>(
        _ column: BoardColumnPresentation,
        index: Int,
        height: CGFloat,
        @ViewBuilder tasks: () -> Tasks,
        @ViewBuilder well: () -> Well
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            columnHeader(column, index: index)
            ColumnTaskScroll(spacing: cardSpacing) {
                tasks()
            } footer: {
                // A done task is made by checking it off, so the completion column adds none.
                if column.column.role != .completion {
                    BoardAddTaskButton(columnTitle: column.column.title) {
                        onCreateTask(column.id)
                    }
                    .disabled(canMutate == false)
                }
            } well: {
                well()
            }
        }
        .frame(width: columnWidth, alignment: .topLeading)
        .frame(height: height, alignment: .top)
        .accessibilityElement(children: .contain)
    }

    private var addColumnButton: some View {
        BoardAddColumnButton(action: onCreateColumn)
            .disabled(canMutate == false)
    }

    private func columnHeader(_ column: BoardColumnPresentation, index: Int) -> some View {
        let isCompletion = column.column.role == .completion
        return BoardColumnHeader(
            title: column.column.title,
            isCompletion: isCompletion,
            taskCount: column.tasks.count,
            color: .boardifyColumn(.forColumn(at: index, isCompletion: isCompletion)),
            canMutate: canMutate,
            canMoveLeft: canMutate && index > 0,
            canMoveRight: canMutate && index < columns.count - 1,
            onEdit: { onEditColumn(column.column) },
            onShiftLeft: { onShiftColumn(column.id, .left) },
            onShiftRight: { onShiftColumn(column.id, .right) }
        )
        .focusedValue(\.boardFocusedColumnID, column.id)
    }

    private func columnTaskRow(
        _ task: WorkspaceTaskValue,
        in column: BoardColumnPresentation,
        moveTargets: [BoardTaskCardMoveTarget]
    ) -> some View {
        BoardColumnTaskRow(
            task: task,
            content: BoardTaskCardContent(
                task: task,
                tags: tagsForTask(task.id),
                subtaskProgress: subtaskProgressForTask(task.id),
                attachmentCount: attachmentCountForTask(task.id),
                today: today
            ),
            canMutate: canMutate,
            moveTargets: moveTargets,
            currentColumnID: column.id,
            onToggleCompleted: onToggleCompleted,
            onMoveToColumn: { task, columnID in
                onMove([task.id], columnID, .end)
            },
            onDeleteTask: onDeleteTask,
            onOpenTask: onOpenTask
        )
    }

    @available(iOS 27, macOS 27, *)
    private func columnDropWell(in column: BoardColumnPresentation) -> some View {
        Rectangle()
            .fill(.clear)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .dropDestination(for: WorkspaceTaskValue.self, isEnabled: canMutate) { items, _ in
                onMove(items.map(\.id), column.id, .end)
            }
            .accessibilityHidden(true)
    }

    @available(iOS 27, macOS 27, *)
    private func applyTaskReorder(_ difference: ReorderDifference<UUID, UUID>) {
        let position: BoardReorderPosition
        switch difference.destination.position {
        case .before(let id):
            position = .before(id)
        case .end:
            position = .end
        }
        onMove(difference.sources, difference.destination.collectionID, position)
    }
}

/// A column's cards and footer in a vertical scroll view. Below them a drop well fills the rest
/// of the column, so a card dropped anywhere under the last one lands at the column's end.
private struct ColumnTaskScroll<Tasks: View, Footer: View, Well: View>: View {
    let spacing: CGFloat
    @ViewBuilder var tasks: Tasks
    @ViewBuilder var footer: Footer
    @ViewBuilder var well: Well
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        GeometryReader { taskGeo in
            let leftover = max(64, taskGeo.size.height - contentHeight - 8)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    // Lazy: a column of a hundred cards builds only those on screen.
                    LazyVStack(alignment: .leading, spacing: spacing) {
                        tasks
                        footer
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                    well
                        .frame(maxWidth: .infinity, minHeight: leftover, maxHeight: leftover)
                }
                #if os(iOS)
                .boardColumnSwipeActions()
                #endif
                .navigationBarFollowsScrolling()
                .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            #if os(macOS)
            .scrollIndicators(.never, axes: .vertical)
            .scrollDisabled(contentHeight + leftover + 8 <= taskGeo.size.height + 0.5)
            .background(MacHiddenColumnScrollers(revision: leftover + contentHeight))
            #endif
        }
    }
}

#if os(macOS)
private struct MacHiddenColumnScrollers: NSViewRepresentable {
    var revision: CGFloat

    func makeNSView(context: Context) -> MacHiddenColumnScrollersView {
        MacHiddenColumnScrollersView()
    }

    func updateNSView(_ nsView: MacHiddenColumnScrollersView, context: Context) {
        nsView.hideScrollers()
    }
}

private final class MacHiddenColumnScrollersView: NSView {
    override var isHidden: Bool {
        get { super.isHidden }
        set { super.isHidden = false }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hideScrollers()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        hideScrollers()
    }

    override func layout() {
        super.layout()
        hideScrollers()
    }

    func hideScrollers() {
        DispatchQueue.main.async { [weak self] in
            self?.hideScrollersNow()
        }
    }

    private func hideScrollersNow() {
        guard let scrollView = MacColumnScroller.owningColumnScrollView(startingAt: self) else {
            return
        }
        MacColumnScroller.hideVerticalScroller(scrollView)
    }
}

@MainActor
private enum MacColumnScroller {
    static func owningColumnScrollView(startingAt view: NSView) -> NSScrollView? {
        var current: NSView? = view.superview
        while let node = current {
            if let scrollView = node as? NSScrollView {
                return scrollView
            }
            current = node.superview
        }
        return nil
    }

    static func hideVerticalScroller(_ scrollView: NSScrollView) {
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.verticalScroller?.isHidden = true
        scrollView.verticalScroller?.alphaValue = 0
    }
}
#endif

/// Keyboard focus as the 1.5 pt ink outline of a selected card (Design.md) instead of the
/// system's blue ring. The outline reads the focus of the nearest focusable ancestor, so it has
/// to sit inside the view that `.focusable()` makes focusable.
private struct BoardFocusOutlineModifier: ViewModifier {
    @Environment(\.isFocused) private var isFocused
    var cornerRadius: CGFloat
    var outset: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.boardifyInk, lineWidth: BoardifyMetrics.sectionRule)
                    .padding(-outset)
                    .opacity(isFocused ? 1 : 0)
                    .accessibilityHidden(true)
            }
    }
}

extension View {
    /// The focus outline alone, for content inside a view that is made focusable elsewhere.
    func boardFocusOutline(cornerRadius: CGFloat, outset: CGFloat = 0) -> some View {
        modifier(BoardFocusOutlineModifier(cornerRadius: cornerRadius, outset: outset))
    }

    /// Makes the view focusable and shows its focus as the ink outline.
    func boardFocusable(cornerRadius: CGFloat) -> some View {
        boardFocusOutline(cornerRadius: cornerRadius)
            .focusable()
            .focusEffectDisabled()
    }
}

#if os(iOS)
private extension View {
    @ViewBuilder
    func boardColumnSwipeActions() -> some View {
        if #available(iOS 27, *) {
            swipeActionsContainer()
        } else {
            self
        }
    }
}
#endif

#Preview("Banner – Backup läuft") {
    BoardBannerView(banner: .backupInProgress, canMutate: false, onBootstrap: {})
        .padding()
        .background(Color.boardifyPaper)
}
