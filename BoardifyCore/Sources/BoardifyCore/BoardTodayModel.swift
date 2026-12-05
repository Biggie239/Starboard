import Foundation
import Observation

/// The last completion made in Today, kept so it can be undone exactly.
public struct BoardTodayUndo: Equatable, Sendable {
    public var taskID: UUID { receipt.taskID }
    public var title: String { receipt.title }
    let receipt: BoardTaskCompletionReceipt
}

/// Workspace-wide Today surface: overdue tasks, today's events, tasks due today,
/// completion with undo, the shared event editor and a day-change reload.
@MainActor
@Observable
public final class BoardTodayModel {
    public private(set) var sections = BoardTodayAggregationResult(overdue: [], eventsToday: [], dueToday: [])
    public private(set) var referenceDay: Date
    public private(set) var availability: BoardMutationAvailability = .writable
    public private(set) var loadState: BoardSurfaceLoadState = .ready
    public private(set) var lastMutationError: BoardRepositoryError?
    public private(set) var pendingUndo: BoardTodayUndo?
    /// Increments after every successful write from Today so other surfaces (board) can reload.
    public private(set) var mutationRevision = 0
    /// Called after the user completed a task in Today; the rating request counts these.
    @ObservationIgnored public var onTaskCompleted: (@MainActor () -> Void)?

    /// Non-nil while an unsaved event draft needs an explicit discard decision.
    public private(set) var pendingDiscard: EditorDiscardReason?

    public let editor: BoardEventEditorModel

    public var canMutate: Bool { availability == .writable }

    public var isEmpty: Bool {
        sections.overdue.isEmpty && sections.eventsToday.isEmpty && sections.dueToday.isEmpty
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
    private var input = BoardTodayAggregationInput(projects: [], tasks: [], events: [])
    private var scope: ProjectScopeTracker
    private var deferredSync: ProjectScopeTarget?

    public init(session: ProfileSession, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.session = session
        self.calendar = calendar
        self.now = now
        editor = BoardEventEditorModel(session: session, calendar: calendar, now: now)
        scope = ProjectScopeTracker(activeKind: session.activeKind)
        referenceDay = calendar.startOfDay(for: now())
    }

    public func sync(workspaceEpoch: Int) {
        let target = ProjectScopeTarget(
            projectID: nil,
            workspaceEpoch: workspaceEpoch,
            activeKind: session.activeKind
        )
        if scope.changesStore(target), editor.isEditing, editor.hasUnsavedChanges {
            deferredSync = target
            pendingDiscard = .pendingStoreChange
            return
        }
        applySync(target)
    }

    public func reload() {
        availability = session.boardMutationAvailability.availability()
        referenceDay = calendar.startOfDay(for: now())
        do {
            input = try session.repositories.board.fetchTodayInput()
            loadState = .ready
        } catch {
            input = BoardTodayAggregationInput(projects: [], tasks: [], events: [])
            loadState = .failed
        }
        sections = BoardTodayAggregator.aggregate(input: input, referenceDay: referenceDay, calendar: calendar)
        if case .edit(let eventID) = editor.mode, input.events.contains(where: { $0.id == eventID }) == false {
            editor.clear()
        }
    }

    /// Reloads when the local day has changed since the last reload (midnight, time zone).
    @discardableResult
    public func reloadIfDayChanged() -> Bool {
        guard calendar.startOfDay(for: now()) != referenceDay else { return false }
        reload()
        return true
    }

    public func completeTask(id: UUID) {
        guard canMutate, input.tasks.contains(where: { $0.id == id }) else { return }
        do {
            let receipt = try session.repositories.board.completeTask(id: id)
            pendingUndo = BoardTodayUndo(receipt: receipt)
            mutationRevision += 1
            lastMutationError = nil
            reload()
            onTaskCompleted?()
        } catch let error as BoardRepositoryError {
            // Stale list (completed or deleted elsewhere): drop any undo offer and show the truth.
            pendingUndo = nil
            lastMutationError = error
            reload()
        } catch {
            pendingUndo = nil
            lastMutationError = .taskNotFound(id)
        }
    }

    public func undoLastCompletion() {
        guard canMutate, let pendingUndo else { return }
        do {
            try session.repositories.board.undoTaskCompletion(pendingUndo.receipt)
            self.pendingUndo = nil
            mutationRevision += 1
            lastMutationError = nil
            reload()
        } catch let error as BoardRepositoryError {
            // Conflict or missing task: the task stays as it is now; the offer is gone.
            self.pendingUndo = nil
            lastMutationError = error
            reload()
        } catch {
            self.pendingUndo = nil
            lastMutationError = .taskNotFound(pendingUndo.taskID)
        }
    }

    public func dismissUndo() {
        pendingUndo = nil
    }

    public func beginEdit(eventID: UUID) {
        guard canMutate, let event = input.events.first(where: { $0.id == eventID }) else { return }
        editor.beginEdit(event: event)
    }

    /// Returns `true` when the editor saved and closed.
    @discardableResult
    public func saveEditor() -> Bool {
        guard canMutate, editor.save() != nil else { return false }
        finishEditorMutation()
        return true
    }

    /// Returns `true` when the edited event (series) was deleted.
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
        editor.clear()
        pendingDiscard = nil
    }

    public func confirmDiscard() {
        let deferred = deferredSync
        discardEditor()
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
        case .pendingProjectChange, .editorCancel, .pendingNoteChange, nil:
            pendingDiscard = nil
            return true
        }
    }

    private func finishEditorMutation() {
        mutationRevision += 1
        pendingDiscard = nil
        reload()
        if let deferredSync {
            applySync(deferredSync)
        }
    }

    private func applySync(_ target: ProjectScopeTarget) {
        deferredSync = nil
        pendingDiscard = nil
        if scope.apply(target).storeChanged {
            editor.clear()
            pendingUndo = nil
        }
        reload()
    }
}
