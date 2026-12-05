import Foundation
import Testing
@testable import BoardifyCore

struct BoardNotesModelTests {
    @Test("reload lists notes for the bound project sorted by modifiedAt")
    @MainActor
    func reloadListsNotesForProject() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let first = try harness.session.repositories.board.createNote(
            projectID: project.project.id,
            title: "Erste",
            markdown: "eins"
        )
        let second = try harness.session.repositories.board.createNote(
            projectID: project.project.id,
            title: "Zweite",
            markdown: "zwei"
        )
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        #expect(model.notes.map(\.id) == [second.id, first.id])
        #expect(model.loadState == .ready)
        #expect(model.canMutate)
    }

    @Test("a repeated search reuses its result, and another search does not")
    @MainActor
    func repeatedSearchReusesItsResult() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let board = harness.session.repositories.board
        let launch = try board.createNote(projectID: project.project.id, title: "Launch", markdown: "Pressekit")
        let review = try board.createNote(projectID: project.project.id, title: "Review", markdown: "Pressekit")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        let first = model.notes(matching: ProjectSearch("presse"))
        let second = model.notes(matching: ProjectSearch("presse"))

        #expect(Set(first.map(\.id)) == [launch.id, review.id])
        #expect(first.withUnsafeBufferPointer(\.baseAddress) == second.withUnsafeBufferPointer(\.baseAddress))
        #expect(model.notes(matching: ProjectSearch("launch")).map(\.id) == [launch.id])
        #expect(model.notes(matching: ProjectSearch("")).count == 2)
    }

    @Test("a search sees new notes, edited texts and changed tags")
    @MainActor
    func searchFollowsTheNotesAndTheirTags() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let board = harness.session.repositories.board
        let note = try board.createNote(projectID: project.project.id, title: "Notiz", markdown: "")
        let launch = try board.createTag(name: "launch", colorValue: BoardTagColor.orange.rawValue)
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        let search = ProjectSearch("launch")
        #expect(model.notes(matching: search).isEmpty)

        model.assignTag(noteID: note.id, tagID: launch.id)
        #expect(model.notes(matching: search).map(\.id) == [note.id])

        let added = try board.createNote(projectID: project.project.id, title: "Launch-Plan", markdown: "")
        model.reload()
        #expect(Set(model.notes(matching: search).map(\.id)) == [note.id, added.id])

        _ = try board.updateNote(id: added.id, title: "Plan", markdown: "Pressekit")
        model.reload()
        #expect(model.notes(matching: search).map(\.id) == [note.id])
        #expect(model.notes(matching: ProjectSearch("pressekit")).map(\.id) == [added.id])
    }

    @Test("the model lists the tags of its notes and assigns, creates and removes them")
    @MainActor
    func noteTags() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let board = harness.session.repositories.board
        let note = try board.createNote(projectID: project.project.id, title: "Notiz", markdown: "")
        let launch = try board.createTag(name: "launch", colorValue: BoardTagColor.orange.rawValue)
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        #expect(model.tagListing.tags == [launch])
        #expect(model.tags(for: note.id).isEmpty)

        model.assignTag(noteID: note.id, tagID: launch.id)
        #expect(model.tags(for: note.id) == [launch])

        let created = try #require(model.createAndAssignTag(noteID: note.id, name: "presse", colorValue: BoardTagColor.blue.rawValue))
        #expect(model.tags(for: note.id).map(\.name) == ["launch", "presse"])

        model.unassignTag(noteID: note.id, tagID: launch.id)
        #expect(model.tags(for: note.id) == [created])
        #expect(model.lastMutationError == nil)

        // A refused name stores nothing and says why.
        #expect(model.createAndAssignTag(noteID: note.id, name: "  ", colorValue: BoardTagColor.blue.rawValue) == nil)
        #expect(model.lastMutationError == .invalidTagName)
        #expect(model.tagListing.tags.count == 2)

        // A tag renamed or deleted elsewhere shows after a reload.
        try board.deleteTag(id: created.id)
        model.reload()
        #expect(model.tags(for: note.id).isEmpty)

        // Another project starts without the assignments of this one.
        let beta = try harness.createProject(title: "Beta")
        model.assignTag(noteID: note.id, tagID: launch.id)
        model.sync(projectID: beta.project.id, workspaceEpoch: 1)
        #expect(model.tagListing.noteTags.isEmpty)
        #expect(model.tagListing.tags == [launch])
    }

    @Test("create save and select a note through the editor")
    @MainActor
    func createSaveAndSelectNote() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        model.beginCreate()
        model.editorTitle = "Idee"
        model.editorMarkdown = "# Hallo"
        model.saveEditor()

        #expect(model.isEditing == false)
        #expect(model.notes.count == 1)
        #expect(model.selectedNote?.title == "Idee")
        #expect(model.selectedNote?.markdown == "# Hallo")
        #expect(model.lastMutationError == nil)
    }

    @Test("edit save updates title and markdown in one pass")
    @MainActor
    func editSaveUpdatesNote() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let note = try harness.session.repositories.board.createNote(
            projectID: project.project.id,
            title: "Alt",
            markdown: "alt"
        )
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.beginEdit(noteID: note.id)
        #expect(model.hasUnsavedEditorChanges == false)

        model.editorTitle = "Neu"
        model.editorMarkdown = "neu"
        #expect(model.hasUnsavedEditorChanges)
        model.saveEditor()

        #expect(model.notes.first?.title == "Neu")
        #expect(model.notes.first?.markdown == "neu")
        #expect(model.selectedNote?.id == note.id)
    }

    @Test("cancel without changes closes; dirty cancel stays open for confirmation")
    @MainActor
    func cancelEditorRespectsDirtyState() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.beginCreate()
        #expect(model.requestCancelEditor() == false)
        #expect(model.isEditing == false)

        model.beginCreate()
        model.editorTitle = "Entwurf"
        #expect(model.requestCancelEditor())
        #expect(model.isEditing)
        model.discardEditor()
        #expect(model.isEditing == false)
    }

    @Test("choosing another note while a draft is unsaved waits for a decision")
    @MainActor
    func selectingAnotherNoteKeepsUnsavedDraft() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let board = harness.session.repositories.board
        let first = try board.createNote(projectID: project.project.id, title: "Erste", markdown: "eins")
        let second = try board.createNote(projectID: project.project.id, title: "Zweite", markdown: "zwei")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.beginEdit(noteID: first.id)
        model.editorMarkdown = "eins, geändert"

        #expect(model.selectNote(id: second.id) == false)
        #expect(model.pendingDiscard == .pendingNoteChange)
        #expect(model.canContinueEditingAfterDiscardPrompt)
        #expect(model.selectedNote?.id == first.id)
        #expect(model.editorMarkdown == "eins, geändert")

        #expect(model.cancelDiscard())
        #expect(model.isEditing)
        #expect(model.selectedNote?.id == first.id)

        #expect(model.selectNote(id: second.id) == false)
        model.confirmDiscard()
        #expect(model.isEditing == false)
        #expect(model.selectedNote?.id == second.id)
        #expect(model.notes.first { $0.id == first.id }?.markdown == "eins")
    }

    @Test("an unchanged editor gives way to another note, a new note or closing")
    @MainActor
    func cleanEditorGivesWay() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let board = harness.session.repositories.board
        let first = try board.createNote(projectID: project.project.id, title: "Erste", markdown: "eins")
        let second = try board.createNote(projectID: project.project.id, title: "Zweite", markdown: "zwei")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        model.beginEdit(noteID: first.id)
        #expect(model.selectNote(id: second.id))
        #expect(model.isEditing == false)
        #expect(model.selectedNote?.id == second.id)

        model.beginEdit(noteID: second.id)
        #expect(model.beginCreate())
        #expect(model.editorMode == .create)

        #expect(model.selectNote(id: nil))
        #expect(model.isEditing == false)
        #expect(model.showsDetail == false)
    }

    @Test("a new note while a draft is unsaved starts only after the draft is discarded")
    @MainActor
    func newNoteWaitsForUnsavedDraft() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let first = try harness.session.repositories.board.createNote(projectID: project.project.id, title: "Erste", markdown: "eins")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.beginEdit(noteID: first.id)
        model.editorTitle = "Erste, geändert"

        #expect(model.beginCreate() == false)
        #expect(model.pendingDiscard == .pendingNoteChange)
        #expect(model.editorMode == .edit(noteID: first.id))

        model.confirmDiscard()
        #expect(model.editorMode == .create)
        #expect(model.editorTitle.isEmpty)
        #expect(model.showsDetail)
    }

    @Test("cancelling a new note returns to the note that was open before")
    @MainActor
    func cancelledNewNoteReturnsToReader() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let first = try harness.session.repositories.board.createNote(projectID: project.project.id, title: "Erste", markdown: "eins")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        #expect(model.showsDetail == false)
        model.selectNote(id: first.id)
        #expect(model.showsDetail)

        model.beginCreate()
        #expect(model.requestCancelEditor() == false)
        #expect(model.selectedNote?.id == first.id)
        #expect(model.showsDetail)
    }

    @Test("the list marks the note that shows: none while a new note is written")
    @MainActor
    func shownNoteFollowsTheEditor() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let first = try harness.session.repositories.board.createNote(projectID: project.project.id, title: "Erste", markdown: "eins")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        #expect(model.shownNoteID == nil)

        model.selectNote(id: first.id)
        #expect(model.shownNoteID == first.id)
        model.beginEdit(noteID: first.id)
        #expect(model.shownNoteID == first.id)
        #expect(model.requestCancelEditor() == false)

        model.beginCreate()
        #expect(model.shownNoteID == nil)
        #expect(model.requestCancelEditor() == false)
        #expect(model.shownNoteID == first.id)

        model.beginCreate()
        model.editorTitle = "Zweite"
        model.saveEditor()
        let second = try #require(model.notes.first { $0.title == "Zweite" })
        #expect(model.shownNoteID == second.id)
    }

    @Test("delete removes the note and clears selection")
    @MainActor
    func deleteRemovesNote() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let note = try harness.session.repositories.board.createNote(
            projectID: project.project.id,
            title: "Weg",
            markdown: ""
        )
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.selectNote(id: note.id)
        model.deleteNote(id: note.id)

        #expect(model.notes.isEmpty)
        #expect(model.selectedNote == nil)
    }

    @Test("transfer lock blocks create edit and delete")
    @MainActor
    func transferLockBlocksMutations() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let note = try harness.session.repositories.board.createNote(
            projectID: project.project.id,
            title: "Gesperrt",
            markdown: ""
        )
        harness.session.boardMutationAvailability.current = .transferInProgress
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        #expect(model.canMutate == false)
        model.beginCreate()
        #expect(model.isEditing == false)
        model.beginEdit(noteID: note.id)
        #expect(model.isEditing == false)
        model.deleteNote(id: note.id)
        #expect(model.notes.map(\.id) == [note.id])
    }

    @Test("switching workspace kind clears notes and selection from the previous store")
    @MainActor
    func switchingWorkspaceKindClearsPreviousStoreNotes() async throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let note = try harness.session.repositories.board.createNote(
            projectID: project.project.id,
            title: "Alt",
            markdown: ""
        )
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.selectNote(id: note.id)
        #expect(model.notes.isEmpty == false)
        #expect(model.selectedNote?.id == note.id)

        let profile = AppleWorkspaceProfile(displayName: "Apple")
        _ = try await harness.session.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                gateway: NotesCanonicalGateway(profile: profile)
            )
        )
        model.sync(projectID: nil, workspaceEpoch: 2)

        #expect(model.notes.isEmpty)
        #expect(model.selectedNote == nil)
        #expect(model.loadState == .ready)
        #expect(harness.session.activeKind == .cloud)
    }

    @Test("dirty editor defers project sync until discard is confirmed")
    @MainActor
    func dirtyEditorDefersProjectSyncUntilDiscard() throws {
        let harness = try BoardNotesHarness()
        let first = try harness.createProject(title: "Alpha")
        let second = try harness.createProject(title: "Beta")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: first.project.id, workspaceEpoch: 1)
        model.beginCreate()
        model.editorTitle = "Entwurf"

        model.sync(projectID: second.project.id, workspaceEpoch: 1)

        #expect(model.pendingDiscard == .pendingProjectChange)
        #expect(model.canContinueEditingAfterDiscardPrompt)
        #expect(model.isEditing)
        #expect(model.projectID == first.project.id)
        #expect(model.editorTitle == "Entwurf")

        #expect(model.cancelDiscard())
        #expect(model.pendingDiscard == nil)
        #expect(model.isEditing)
        #expect(model.projectID == first.project.id)

        model.sync(projectID: second.project.id, workspaceEpoch: 1)
        #expect(model.pendingDiscard == .pendingProjectChange)
        model.confirmDiscard()

        #expect(model.isEditing == false)
        #expect(model.projectID == second.project.id)
        #expect(model.pendingDiscard == nil)
    }

    @Test("dirty editor store switch discard cannot continue editing")
    @MainActor
    func dirtyEditorStoreSwitchDiscardCannotContinue() async throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.beginCreate()
        model.editorTitle = "Entwurf"

        let profile = AppleWorkspaceProfile(displayName: "Apple")
        _ = try await harness.session.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(
                gateway: NotesCanonicalGateway(profile: profile)
            )
        )
        model.sync(projectID: nil, workspaceEpoch: 2)

        #expect(model.pendingDiscard == .pendingStoreChange)
        #expect(model.canContinueEditingAfterDiscardPrompt == false)
        #expect(model.isEditing)
        #expect(model.projectID == project.project.id)
        #expect(model.cancelDiscard() == false)
        #expect(model.pendingDiscard == .pendingStoreChange)
        #expect(model.isEditing)

        model.confirmDiscard()
        #expect(model.isEditing == false)
        #expect(model.pendingDiscard == nil)
        #expect(model.notes.isEmpty)
        #expect(model.projectID == nil)
    }

    @Test("successful save clears a stale editorCancel discard prompt")
    @MainActor
    func successfulSaveClearsStaleEditorCancelPrompt() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.beginCreate()
        model.editorTitle = "Entwurf"
        #expect(model.requestCancelEditor())
        #expect(model.pendingDiscard == .editorCancel)

        model.saveEditor()

        #expect(model.isEditing == false)
        #expect(model.pendingDiscard == nil)
        #expect(model.notes.count == 1)
    }

    @Test("project change clears selection when notes reload for another project")
    @MainActor
    func projectChangeClearsSelection() throws {
        let harness = try BoardNotesHarness()
        let first = try harness.createProject(title: "Alpha")
        let second = try harness.createProject(title: "Beta")
        let note = try harness.session.repositories.board.createNote(
            projectID: first.project.id,
            title: "Sichtbar",
            markdown: ""
        )
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: first.project.id, workspaceEpoch: 1)
        model.selectNote(id: note.id)
        #expect(model.selectedNote?.id == note.id)

        model.sync(projectID: second.project.id, workspaceEpoch: 1)

        #expect(model.selectedNote == nil)
        #expect(model.notes.isEmpty)
        #expect(model.loadState == .ready)
    }

    @Test("reload failure clears selected note and marks load failed")
    @MainActor
    func reloadFailureClearsSelectedNote() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let note = try harness.session.repositories.board.createNote(
            projectID: project.project.id,
            title: "Sichtbar",
            markdown: ""
        )
        let failGate = NotesFailGate()
        let model = BoardNotesModel(
            session: harness.session,
            fetchNotes: { projectID in
                if failGate.shouldFail { throw NotesReloadFailure() }
                return try harness.session.repositories.board.fetchNotes(projectID: projectID)
            }
        )
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.selectNote(id: note.id)
        #expect(model.selectedNote?.id == note.id)

        failGate.shouldFail = true
        model.reload()

        #expect(model.notes.isEmpty)
        #expect(model.selectedNote == nil)
        #expect(model.loadState == .failed)
    }

    @Test("invalid title surfaces a repository error on save")
    @MainActor
    func invalidTitleSurfacesError() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.beginCreate()
        model.editorTitle = "   "
        model.saveEditor()

        #expect(model.lastMutationError == .invalidNoteTitle)
        #expect(model.isEditing)
    }

    @Test("a note that joins the list counts as an insertion; edits, reordering and deletions do not")
    @MainActor
    func insertedNotesGenerationCountsOnlyNewNotes() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let board = harness.session.repositories.board
        let older = try board.createNote(projectID: project.project.id, title: "Älter", markdown: "")
        let newer = try board.createNote(projectID: project.project.id, title: "Neuer", markdown: "")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        let start = model.insertedNotesGeneration

        // An edit moves the older note to the top: same notes, new order.
        _ = try board.updateNote(id: older.id, title: "Älter", markdown: "geändert")
        model.reload()
        #expect(model.notes.map(\.id) == [older.id, newer.id])
        #expect(model.insertedNotesGeneration == start)

        // Created in the editor.
        model.beginCreate()
        model.editorTitle = "Neu"
        model.saveEditor()
        #expect(model.insertedNotesGeneration == start + 1)

        // Arrived from elsewhere, such as another device.
        _ = try board.createNote(projectID: project.project.id, title: "Von außen", markdown: "")
        model.reload()
        #expect(model.insertedNotesGeneration == start + 2)

        model.deleteNote(id: newer.id)
        #expect(model.notes.contains(where: { $0.id == newer.id }) == false)
        #expect(model.insertedNotesGeneration == start + 2)
    }

    @Test("every new draft starts a new creation, also one that follows another draft")
    @MainActor
    func createGenerationCountsEveryNewDraft() throws {
        let harness = try BoardNotesHarness()
        let project = try harness.createProject(title: "Alpha")
        let note = try harness.session.repositories.board.createNote(projectID: project.project.id, title: "Notiz", markdown: "")
        let model = BoardNotesModel(session: harness.session)
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        let start = model.createGeneration

        model.beginEdit(noteID: note.id)
        #expect(model.createGeneration == start)

        #expect(model.beginCreate())
        #expect(model.createGeneration == start + 1)

        #expect(model.beginCreate())
        #expect(model.createGeneration == start + 2)

        // A draft with changes waits for the discard decision; the creation follows it.
        model.editorTitle = "Entwurf"
        #expect(model.beginCreate() == false)
        #expect(model.createGeneration == start + 2)
        model.confirmDiscard()
        #expect(model.createGeneration == start + 3)
    }
}

private struct NotesReloadFailure: Error {}

@MainActor
private final class NotesFailGate {
    var shouldFail = false
}

@MainActor
private final class BoardNotesHarness {
    let session: ProfileSession

    init() throws {
        let factory = WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: FileManager.default.temporaryDirectory)
        )
        let local = try factory.makeInMemoryContainer()
        let cloud = try factory.makeInMemoryContainer()
        session = try ProfileSession { kind in
            switch kind {
            case .local: local
            case .cloud: cloud
            }
        }
    }

    func createProject(title: String) throws -> BoardGraphValue {
        try session.repositories.board.createProject(
            title: title,
            details: nil,
            columnTitles: BoardDefaultColumnTitles(
                first: "Offen",
                second: "In Arbeit",
                completion: "Erledigt"
            )
        )
    }
}

private actor NotesCanonicalGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord

    init(profile: AppleWorkspaceProfile) {
        record = .from(profile)
    }

    func fetchCanonicalRecord() -> CanonicalAppleWorkspaceRecord? {
        record
    }

    func saveCanonicalRecord(
        _ record: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) throws -> CanonicalAppleWorkspaceRecord {
        throw CanonicalAppleWorkspaceGatewayError.other
    }

    func updateCanonicalTransferStatus(
        expectedProfileID: UUID,
        expectedStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        to newStatus: ProfileTransferStatus,
        transferSourceFingerprint: WorkspaceSnapshotFingerprint?,
        transferClaimID: UUID?,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord {
        guard record.profileID == expectedProfileID.uuidString,
              record.transferStatus == expectedStatus.rawValue,
              record.transferSourceFingerprint == expectedFingerprint?.rawValue,
              record.transferClaimID == expectedClaimID?.uuidString
        else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        record.transferStatus = newStatus.rawValue
        record.transferSourceFingerprint = transferSourceFingerprint?.rawValue
        record.transferClaimID = transferClaimID?.uuidString
        record.modifiedAt = modifiedAt
        return record
    }
}
