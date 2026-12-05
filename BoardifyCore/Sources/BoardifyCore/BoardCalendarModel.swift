import Foundation
import Observation

/// Project calendar surface: month agenda, month navigation and the event editor.
/// The displayed month is scene state and always starts at the current month.
@MainActor
@Observable
public final class BoardCalendarModel {
    public private(set) var events: [CalendarEventValue] = []
    public private(set) var displayedMonth: Date
    /// Whether the grid shows one week or the whole month; the list follows it.
    public private(set) var viewMode: BoardCalendarViewMode = .month
    /// The day the grid marks, as the start of that day. It starts at today.
    public private(set) var selectedDay: Date
    /// The events of the shown period (the month, or the week in the week view), day by day.
    public private(set) var agendaDays: [BoardAgendaDay] = []
    /// The events of every day the grid shows, including the neighbouring months' days.
    private var gridAgendaDays: [BoardAgendaDay] = []
    public private(set) var availability: BoardMutationAvailability = .writable
    public private(set) var loadState: BoardSurfaceLoadState = .ready
    public private(set) var lastMutationError: BoardRepositoryError?

    /// Non-nil while an unsaved event draft needs an explicit discard decision.
    public private(set) var pendingDiscard: EditorDiscardReason?

    public let editor: BoardEventEditorModel

    public var projectID: UUID? { scope.projectID }
    public var canMutate: Bool { availability == .writable }

    public var isShowingCurrentMonth: Bool {
        displayedMonth == monthStart(for: now())
    }

    /// Whether the shown month, or the shown week in the week view, contains today.
    public var isShowingCurrentPeriod: Bool {
        switch viewMode {
        case .month:
            isShowingCurrentMonth
        case .week:
            calendar.isDate(selectedDay, equalTo: now(), toGranularity: .weekOfYear)
        }
    }

    /// Whether the shown period contains today and today is the selected day. "Heute" has
    /// nothing to do only then; another day chosen in the current month still leads back.
    public var isShowingToday: Bool {
        isShowingCurrentPeriod && selectedDay == calendar.startOfDay(for: now())
    }

    /// The week of the year of the selected day, for the week view's label.
    public var selectedWeekOfYear: Int {
        calendar.component(.weekOfYear, from: selectedDay)
    }

    /// The weekdays in the order the grid shows them, as `Calendar` weekday numbers (1 = Sunday).
    public var weekdayOrder: [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }

    /// Store switches cannot be unwound; the discard prompt must not offer “continue editing”.
    public var canContinueEditingAfterDiscardPrompt: Bool {
        pendingDiscard != .pendingStoreChange
    }

    public var presentsMutationError: Bool {
        get { lastMutationError != nil }
        set {
            if newValue == false {
                lastMutationError = nil
            }
        }
    }

    private let session: ProfileSession
    private let calendar: Calendar
    private let now: () -> Date
    private let fetchEvents: @MainActor (UUID) throws -> [CalendarEventValue]
    private var scope: ProjectScopeTracker
    private var deferredSync: ProjectScopeTarget?

    public init(
        session: ProfileSession,
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init,
        fetchEvents: (@MainActor (UUID) throws -> [CalendarEventValue])? = nil
    ) {
        self.session = session
        self.calendar = calendar
        self.now = now
        self.fetchEvents = fetchEvents ?? { projectID in
            try session.repositories.board.fetchEvents(projectID: projectID)
        }
        editor = BoardEventEditorModel(session: session, calendar: calendar, now: now)
        scope = ProjectScopeTracker(activeKind: session.activeKind)
        displayedMonth = calendar.dateInterval(of: .month, for: now())?.start ?? now()
        selectedDay = calendar.startOfDay(for: now())
    }

    public func sync(projectID: UUID?, workspaceEpoch: Int) {
        let target = ProjectScopeTarget(
            projectID: projectID,
            workspaceEpoch: workspaceEpoch,
            activeKind: session.activeKind
        )
        if scope.wouldReset(for: target), editor.isEditing, editor.hasUnsavedChanges {
            deferredSync = target
            pendingDiscard = scope.changesStore(target) ? .pendingStoreChange : .pendingProjectChange
            return
        }
        applySync(target)
    }

    public func reload() {
        availability = session.boardMutationAvailability.availability()
        guard let projectID else {
            events = []
            rebuildAgenda()
            loadState = .ready
            return
        }
        do {
            events = try fetchEvents(projectID)
            if case .edit(let eventID) = editor.mode, events.contains(where: { $0.id == eventID }) == false {
                editor.clear()
            }
            loadState = .ready
        } catch {
            events = []
            loadState = .failed
        }
        rebuildAgenda()
    }

    public func showPreviousMonth() {
        moveMonth(by: -1)
    }

    public func showNextMonth() {
        moveMonth(by: 1)
    }

    public func showCurrentMonth() {
        displayedMonth = monthStart(for: now())
        selectedDay = calendar.startOfDay(for: now())
        rebuildAgenda()
    }

    public func setViewMode(_ mode: BoardCalendarViewMode) {
        guard mode != viewMode else { return }
        viewMode = mode
        // The week view shows the selected day's week; the month follows that day.
        displayedMonth = monthStart(for: selectedDay)
        rebuildAgenda()
    }

    /// Marks a day in the grid. A day of a neighbouring month shows that month.
    public func select(day: Date) {
        selectedDay = calendar.startOfDay(for: day)
        displayedMonth = monthStart(for: selectedDay)
        rebuildAgenda()
    }

    /// One month back, or one week in the week view.
    public func showPreviousPeriod() {
        movePeriod(by: -1)
    }

    /// One month ahead, or one week in the week view.
    public func showNextPeriod() {
        movePeriod(by: 1)
    }

    /// Back to today's month or week, with today selected.
    public func showCurrentPeriod() {
        showCurrentMonth()
    }

    /// The grid and the list with the open tasks due in them. The tasks come from the board
    /// the surface already holds, so a task checked off there leaves the calendar at once.
    public func page(tasks: [WorkspaceTaskValue]) -> BoardCalendarPage {
        let today = now()
        guard let gridWindow, let listWindow else {
            return BoardCalendarPage(weeks: [], days: agendaDays)
        }
        let gridAgenda = BoardAgendaBuilder.days(
            gridAgendaDays,
            addingDueTasks: tasks,
            window: gridWindow,
            today: today,
            calendar: calendar
        )
        return BoardCalendarPage(
            weeks: BoardCalendarGrid.weeks(
                window: gridWindow,
                displayedMonth: displayedMonth,
                today: today,
                selectedDay: selectedDay,
                agenda: gridAgenda,
                calendar: calendar
            ),
            days: BoardAgendaBuilder.days(
                agendaDays,
                addingDueTasks: tasks,
                window: listWindow,
                today: today,
                calendar: calendar
            )
        )
    }

    public func beginCreate() {
        guard canMutate, let projectID else { return }
        editor.beginCreate(projectID: projectID)
    }

    public func beginEdit(eventID: UUID) {
        guard let event = events.first(where: { $0.id == eventID }) else { return }
        editor.beginEdit(event: event)
    }

    /// Returns `true` when the editor saved and closed.
    @discardableResult
    public func saveEditor() -> Bool {
        guard canMutate, editor.save() != nil else { return false }
        finishEditorMutation()
        return true
    }

    /// Returns `true` when the edited series was deleted.
    @discardableResult
    public func deleteEditedEvent() -> Bool {
        guard canMutate, editor.deleteEditedEvent() else { return false }
        finishEditorMutation()
        return true
    }

    /// Returns `true` when the caller must show the discard prompt.
    public func requestCancelEditor() -> Bool {
        guard editor.isEditing else { return false }
        if editor.hasUnsavedChanges {
            pendingDiscard = .editorCancel
            return true
        }
        editor.clear()
        return false
    }

    public func discardEditor() {
        clearEditor()
    }

    /// Confirms discarding a dirty editor (cancel or deferred sync).
    public func confirmDiscard() {
        let deferred = deferredSync
        clearEditor()
        if let deferred {
            applySync(deferred)
        }
    }

    /// Keeps the dirty editor when continuing is possible. Store switches cannot unwind.
    @discardableResult
    public func cancelDiscard() -> Bool {
        switch pendingDiscard {
        case .pendingStoreChange:
            return false
        case .pendingProjectChange:
            deferredSync = nil
            pendingDiscard = nil
            return true
        case .editorCancel, .pendingNoteChange, nil:
            pendingDiscard = nil
            return true
        }
    }

    public func deleteEvent(id: UUID) {
        guard canMutate else { return }
        do {
            try session.repositories.board.deleteEvent(id: id)
            if case .edit(let editingID) = editor.mode, editingID == id {
                clearEditor()
            }
            lastMutationError = nil
            reload()
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .eventNotFound(id)
        }
    }

    private func finishEditorMutation() {
        pendingDiscard = nil
        reload()
        if let deferredSync {
            applySync(deferredSync)
        }
    }

    private func applySync(_ target: ProjectScopeTarget) {
        deferredSync = nil
        pendingDiscard = nil

        let change = scope.apply(target)
        if change.storeChanged {
            editor.clear()
            events = []
        }
        if change.projectChanged {
            editor.clear()
        }
        if change.storeChanged || change.projectChanged {
            displayedMonth = monthStart(for: now())
            selectedDay = calendar.startOfDay(for: now())
        }
        reload()
    }

    private func clearEditor() {
        editor.clear()
        pendingDiscard = nil
    }

    private func moveMonth(by value: Int) {
        displayedMonth = calendar.date(byAdding: .month, value: value, to: displayedMonth) ?? displayedMonth
        // The selection follows into the shown month: today in the current one, else its first day.
        let today = calendar.startOfDay(for: now())
        selectedDay = monthStart(for: today) == displayedMonth ? today : displayedMonth
        rebuildAgenda()
    }

    private func movePeriod(by value: Int) {
        switch viewMode {
        case .month:
            moveMonth(by: value)
        case .week:
            selectedDay = calendar.date(byAdding: .day, value: 7 * value, to: selectedDay) ?? selectedDay
            displayedMonth = monthStart(for: selectedDay)
            rebuildAgenda()
        }
    }

    /// The days the list shows: the month, or the selected day's week.
    private var listWindow: BoardRecurrenceWindow? {
        switch viewMode {
        case .month:
            BoardAgendaBuilder.monthWindow(containing: displayedMonth, calendar: calendar)
        case .week:
            BoardCalendarGrid.weekWindow(containing: selectedDay, calendar: calendar)
        }
    }

    /// The days the grid shows: the whole weeks around the month, or the selected day's week.
    private var gridWindow: BoardRecurrenceWindow? {
        switch viewMode {
        case .month:
            BoardCalendarGrid.monthGridWindow(containing: displayedMonth, calendar: calendar)
        case .week:
            BoardCalendarGrid.weekWindow(containing: selectedDay, calendar: calendar)
        }
    }

    private func monthStart(for date: Date) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    private func rebuildAgenda() {
        guard let listWindow, let gridWindow else {
            agendaDays = []
            gridAgendaDays = []
            return
        }
        let today = now()
        agendaDays = BoardAgendaBuilder.build(events: events, window: listWindow, today: today, calendar: calendar)
        gridAgendaDays = gridWindow == listWindow
            ? agendaDays
            : BoardAgendaBuilder.build(events: events, window: gridWindow, today: today, calendar: calendar)
    }
}

extension CalendarEventValue: Identifiable {}
