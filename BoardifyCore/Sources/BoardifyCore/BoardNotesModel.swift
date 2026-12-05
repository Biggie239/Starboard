import Foundation
import Observation

public enum BoardSurfaceLoadState: Equatable, Sendable {
    case ready
    case failed
}

public enum BoardNotesEditorMode: Equatable, Sendable {
    case create
    case edit(noteID: UUID)
}

/// Why the notes UI is asking to discard an unsaved editor draft.
public enum EditorDiscardReason: Equatable, Sendable {
    /// User cancelled the editor with unsaved changes.
    case editorCancel
    /// A project switch is waiting; continuing can restore the prior project selection.
    case pendingProjectChange
    /// A kind/epoch (store) switch is waiting; the board store already moved — only discard is valid.
    case pendingStoreChange
    /// Another note, a new note or closing the note is waiting; continuing keeps the draft open.
    case pendingNoteChange
}

@MainActor
@Observable
public final class BoardNotesModel {
    public private(set) var notes: [NoteValue] = [] {
        didSet {
            lastSearch = nil
            let known = Set(oldValue.map(\.id))
            if notes.contains(where: { known.contains($0.id) == false }) {
                insertedNotesGeneration += 1
            }
        }
    }
    /// Grows whenever a note joins the list: created here, arrived by sync or shown for another
    /// project. Edits, reordering and deletions leave it alone. The Mac list rebuilds on it,
    /// because AppKit keeps the height it first measured for an inserted row.
    public private(set) var insertedNotesGeneration = 0
    /// Grows with every new draft, also one that directly follows another, so the editor can
    /// put the cursor into the title of each new note.
    public private(set) var createGeneration = 0
    /// The tags of the workspace and which of them the notes of the project carry.
    public private(set) var tagListing = NoteTagListing() {
        didSet { lastSearch = nil }
    }
    @ObservationIgnored private var lastSearch: (search: ProjectSearch, found: [NoteValue])?
    public private(set) var selectedNote: NoteValue?
    public private(set) var availability: BoardMutationAvailability = .writable
    public private(set) var loadState: BoardSurfaceLoadState = .ready
    public private(set) var lastMutationError: BoardRepositoryError?
    public var projectID: UUID? { scope.projectID }

    public private(set) var editorMode: BoardNotesEditorMode?
    public var editorTitle = ""
    public var editorMarkdown = ""
    public var showsEditorPreview = false

    /// Non-nil while an unsaved draft needs an explicit discard decision.
    public private(set) var pendingDiscard: EditorDiscardReason?

    public var canMutate: Bool { availability == .writable }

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

    /// The notes a search finds. It reads the whole text of every note, so the result stays
    /// until the search, the notes or their tags change; a redraw only reads it again.
    public func notes(matching search: ProjectSearch) -> [NoteValue] {
        let notes = notes
        let tagListing = tagListing
        if let lastSearch, lastSearch.search == search {
            return lastSearch.found
        }
        let found = search.notes(notes, tags: tagListing)
        lastSearch = (search, found)
        return found
    }

    public var isEditing: Bool { editorMode != nil }

    /// The note the detail shows, for marking it in the list: the note being read or edited,
    /// and none while a new note is written. The note read before stays in `selectedNote`, so
    /// cancelling the new note returns to it.
    public var shownNoteID: UUID? {
        switch editorMode {
        case .create: nil
        case .edit(let noteID): noteID
        case nil: selectedNote?.id
        }
    }

    /// Whether a note is open, to read or to edit; the list alone shows otherwise.
    public var showsDetail: Bool { selectedNote != nil || isEditing }

    public var hasUnsavedEditorChanges: Bool {
        guard let editorMode else { return false }
        switch editorMode {
        case .create:
            return editorTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                || editorMarkdown.isEmpty == false
        case .edit(let noteID):
            guard let note = notes.first(where: { $0.id == noteID }) ?? selectedNote else {
                return true
            }
            return editorTitle != note.title || editorMarkdown != note.markdown
        }
    }

    private let session: ProfileSession
    private let fetchNotes: @MainActor (UUID) throws -> [NoteValue]
    private var scope: ProjectScopeTracker
    private var deferredSync: ProjectScopeTarget?
    /// What waits behind an unsaved draft inside the project.
    private var deferredNoteChange: DeferredNoteChange?

    private enum DeferredNoteChange {
        case select(UUID?)
        case create
    }

    public init(
        session: ProfileSession,
        fetchNotes: (@MainActor (UUID) throws -> [NoteValue])? = nil
    ) {
        self.session = session
        self.fetchNotes = fetchNotes ?? { projectID in
            try session.repositories.board.fetchNotes(projectID: projectID)
        }
        scope = ProjectScopeTracker(activeKind: session.activeKind)
    }

    public func sync(
        projectID: UUID?,
        workspaceEpoch: Int
    ) {
        let target = ProjectScopeTarget(
            projectID: projectID,
            workspaceEpoch: workspaceEpoch,
            activeKind: session.activeKind
        )
        if scope.wouldReset(for: target), isEditing, hasUnsavedEditorChanges {
            deferredSync = target
            pendingDiscard = scope.changesStore(target) ? .pendingStoreChange : .pendingProjectChange
            return
        }
        applySync(target)
    }

    public func reload() {
        refreshAvailability()
        guard let projectID else {
            notes = []
            tagListing = NoteTagListing()
            selectedNote = nil
            loadState = .ready
            return
        }

        do {
            notes = try fetchNotes(projectID)
            tagListing = try session.repositories.board.fetchNoteTags(projectID: projectID)
            if let selectedID = selectedNote?.id {
                selectedNote = notes.first(where: { $0.id == selectedID })
            }
            if case .edit(let noteID) = editorMode, notes.contains(where: { $0.id == noteID }) == false {
                clearEditor()
            }
            loadState = .ready
        } catch {
            notes = []
            tagListing = NoteTagListing()
            selectedNote = nil
            loadState = .failed
        }
    }

    public func tags(for noteID: UUID) -> [TagValue] {
        tagListing.tags(for: noteID)
    }

    public func assignTag(noteID: UUID, tagID: UUID) {
        mutateTags(fallback: .tagNotFound(tagID)) { _ = try $0.assignTag(noteID: noteID, tagID: tagID) }
    }

    public func unassignTag(noteID: UUID, tagID: UUID) {
        mutateTags(fallback: .tagNotFound(tagID)) { try $0.unassignTag(noteID: noteID, tagID: tagID) }
    }

    /// Creates a tag and assigns exactly that tag to the note in one save. Returns the new
    /// tag, or `nil` if neither was stored.
    @discardableResult
    public func createAndAssignTag(noteID: UUID, name: String, colorValue: String) -> TagValue? {
        var created: TagValue?
        mutateTags(fallback: .invalidTagName) {
            created = try $0.createTag(name: name, colorValue: colorValue, assigningToNote: noteID)
        }
        return created
    }

    private func mutateTags(fallback: BoardRepositoryError, _ change: (BoardRepository) throws -> Void) {
        guard canMutate else { return }
        do {
            try change(session.repositories.board)
            lastMutationError = nil
            reload()
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = fallback
        }
    }

    /// Opens another note, or closes the open one with `nil`. An unsaved draft is never dropped
    /// on the way: the change then waits in `pendingDiscard` and this returns `false`.
    @discardableResult
    public func selectNote(id: UUID?) -> Bool {
        guard leaveEditor(for: .select(id)) else { return false }
        applySelection(id)
        return true
    }

    /// Starts a new note. Returns `false` if it cannot start, also while an unsaved draft
    /// waits for a decision.
    @discardableResult
    public func beginCreate() -> Bool {
        guard canMutate, projectID != nil else { return false }
        guard leaveEditor(for: .create) else { return false }
        applyCreate()
        return true
    }

    /// Ends an open editor before something else shows. With unsaved changes the editor stays
    /// and the change is kept for after the decision.
    private func leaveEditor(for change: DeferredNoteChange) -> Bool {
        guard isEditing else { return true }
        if hasUnsavedEditorChanges {
            deferredNoteChange = change
            pendingDiscard = .pendingNoteChange
            return false
        }
        clearEditor()
        return true
    }

    private func applySelection(_ id: UUID?) {
        selectedNote = id.flatMap { id in notes.first(where: { $0.id == id }) }
    }

    private func applyCreate() {
        editorMode = .create
        editorTitle = ""
        editorMarkdown = ""
        showsEditorPreview = false
        lastMutationError = nil
        createGeneration += 1
    }

    public func beginEdit(noteID: UUID) {
        guard canMutate else { return }
        guard let note = notes.first(where: { $0.id == noteID }) else { return }
        selectedNote = note
        editorMode = .edit(noteID: note.id)
        editorTitle = note.title
        editorMarkdown = note.markdown
        showsEditorPreview = false
        lastMutationError = nil
    }

    public func saveEditor() {
        guard canMutate, let projectID, let editorMode else { return }
        do {
            switch editorMode {
            case .create:
                let created = try session.repositories.board.createNote(
                    projectID: projectID,
                    title: editorTitle,
                    markdown: editorMarkdown
                )
                clearEditor()
                reload()
                selectedNote = notes.first(where: { $0.id == created.id }) ?? created
            case .edit(let noteID):
                let updated = try session.repositories.board.updateNote(
                    id: noteID,
                    title: editorTitle,
                    markdown: editorMarkdown
                )
                clearEditor()
                reload()
                selectedNote = notes.first(where: { $0.id == updated.id }) ?? updated
            }
            lastMutationError = nil
            if let deferredSync {
                applySync(deferredSync)
            }
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .invalidNoteTitle
        }
    }

    /// Returns `true` when the caller must show the discard prompt.
    public func requestCancelEditor() -> Bool {
        guard isEditing else { return false }
        if hasUnsavedEditorChanges {
            pendingDiscard = .editorCancel
            return true
        }
        clearEditor()
        return false
    }

    public func discardEditor() {
        clearEditor()
    }

    /// Confirms discarding a dirty editor (cancel or deferred sync).
    public func confirmDiscard() {
        let deferred = deferredSync
        let noteChange = deferredNoteChange
        clearEditor()
        if let deferred {
            applySync(deferred)
        } else {
            switch noteChange {
            case .select(let id): applySelection(id)
            case .create: applyCreate()
            case nil: break
            }
        }
    }

    /// Keeps the dirty editor when continuing is possible (project change / editor cancel).
    /// Store-change prompts cannot unwind; this is a no-op and leaves `pendingDiscard` set.
    @discardableResult
    public func cancelDiscard() -> Bool {
        switch pendingDiscard {
        case .pendingStoreChange:
            return false
        case .pendingProjectChange:
            deferredSync = nil
            pendingDiscard = nil
            return true
        case .editorCancel, .pendingNoteChange:
            deferredNoteChange = nil
            pendingDiscard = nil
            return true
        case nil:
            return true
        }
    }

    public func deleteNote(id: UUID) {
        guard canMutate else { return }
        do {
            try session.repositories.board.deleteNote(id: id)
            if selectedNote?.id == id {
                selectedNote = nil
            }
            if case .edit(let editingID) = editorMode, editingID == id {
                clearEditor()
            }
            lastMutationError = nil
            reload()
        } catch let error as BoardRepositoryError {
            lastMutationError = error
        } catch {
            lastMutationError = .noteNotFound(id)
        }
    }

    private func applySync(_ target: ProjectScopeTarget) {
        deferredSync = nil
        pendingDiscard = nil

        let change = scope.apply(target)
        if change.storeChanged {
            clearEditor()
            selectedNote = nil
            notes = []
        }
        if change.projectChanged {
            clearEditor()
            selectedNote = nil
        }
        reload()
    }

    private func clearEditor() {
        editorMode = nil
        editorTitle = ""
        editorMarkdown = ""
        showsEditorPreview = false
        pendingDiscard = nil
        deferredNoteChange = nil
    }

    private func refreshAvailability() {
        availability = session.boardMutationAvailability.availability()
    }
}

extension NoteValue: Identifiable {}
