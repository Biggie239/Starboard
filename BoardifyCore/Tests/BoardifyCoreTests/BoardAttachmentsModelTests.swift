import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

@MainActor
struct BoardAttachmentsModelTests {
    @Test("showing an owner lists its attachments and showing nothing clears them")
    func showOwner() throws {
        let fixture = try ModelFixture()
        let added = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))

        fixture.model.show(owner: .task(fixture.taskID))
        #expect(fixture.model.attachments.map(\.id) == [added.id])
        #expect(fixture.model.loadState == .ready)

        fixture.model.show(owner: nil)
        #expect(fixture.model.attachments.isEmpty)
    }

    @Test("adding stores the attachment and refreshes the list")
    func addRefreshesList() throws {
        let fixture = try ModelFixture()
        fixture.model.show(owner: .note(fixture.noteID))

        fixture.model.add(to: try fixture.target(.note(fixture.noteID)), fileName: "Foto.jpg", mediaType: "image/jpeg", data: Data([1, 2, 3]))

        #expect(fixture.model.attachments.map(\.fileName) == ["Foto.jpg"])
        #expect(fixture.model.lastError == nil)
    }

    @Test("importing a file keeps its name and derives the media type")
    func importFile() throws {
        let fixture = try ModelFixture()
        fixture.model.show(owner: .task(fixture.taskID))
        let file = fixture.directory.appendingPathComponent("Angebot.pdf")
        try Data("%PDF".utf8).write(to: file)

        fixture.model.importFile(at: file, to: try fixture.target(.task(fixture.taskID)))

        let attachment = try #require(fixture.model.attachments.first)
        #expect(attachment.fileName == "Angebot.pdf")
        #expect(attachment.mediaType == "application/pdf")
        #expect(attachment.byteCount == 4)
    }

    @Test("a file above 25 MB is refused before it is read")
    func oversizedImportIsRefused() throws {
        let fixture = try ModelFixture()
        fixture.model.show(owner: .task(fixture.taskID))
        let file = fixture.directory.appendingPathComponent("Groß.bin")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(WorkspaceBackupLimits.maximumAttachmentSize + 1))
        try handle.close()

        fixture.model.importFile(at: file, to: try fixture.target(.task(fixture.taskID)))

        #expect(fixture.model.lastError == .attachmentTooLarge)
        #expect(fixture.model.attachments.isEmpty)
    }

    @Test("a file that cannot be read is reported as an import failure")
    func unreadableImportFails() throws {
        let fixture = try ModelFixture()
        fixture.model.show(owner: .task(fixture.taskID))

        fixture.model.importFile(at: fixture.directory.appendingPathComponent("fehlt.pdf"), to: try fixture.target(.task(fixture.taskID)))

        #expect(fixture.model.lastError == .attachmentImportFailed)
    }

    @Test("a failed file of a group stays reported after a later file is stored")
    func groupKeepsEarlierFailure() throws {
        let fixture = try ModelFixture()
        let target = try fixture.target(.task(fixture.taskID))
        let tooLarge = fixture.directory.appendingPathComponent("Groß.bin")
        FileManager.default.createFile(atPath: tooLarge.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tooLarge)
        try handle.truncate(atOffset: UInt64(WorkspaceBackupLimits.maximumAttachmentSize + 1))
        try handle.close()
        let valid = fixture.directory.appendingPathComponent("Notiz.txt")
        try Data("ok".utf8).write(to: valid)

        var group = AttachmentImportGroup(model: fixture.model, target: target)
        group.importFile(at: tooLarge)
        group.importFile(at: valid)
        group.finish()

        #expect(fixture.model.attachments.map(\.fileName) == ["Notiz.txt"])
        #expect(fixture.model.lastError == .attachmentTooLarge)
    }

    @Test("every readable file of a group is stored around a failure, which is reported")
    func groupStoresAroundFailure() throws {
        let fixture = try ModelFixture()
        let target = try fixture.target(.task(fixture.taskID))
        let first = fixture.directory.appendingPathComponent("Eins.txt")
        let second = fixture.directory.appendingPathComponent("Zwei.txt")
        try Data("1".utf8).write(to: first)
        try Data("2".utf8).write(to: second)

        var group = AttachmentImportGroup(model: fixture.model, target: target)
        group.importFile(at: first)
        group.recordFailure(.attachmentImportFailed)
        group.importFile(at: fixture.directory.appendingPathComponent("fehlt.pdf"))
        group.importFile(at: second)
        group.finish()

        #expect(Set(fixture.model.attachments.map(\.fileName)) == ["Eins.txt", "Zwei.txt"])
        #expect(fixture.model.lastError == .attachmentImportFailed)
    }

    @Test("a group whose files are all stored reports no error")
    func groupWithoutFailure() throws {
        let fixture = try ModelFixture()
        let target = try fixture.target(.note(fixture.noteID))
        let file = fixture.directory.appendingPathComponent("Plan.txt")
        try Data("p".utf8).write(to: file)

        var group = AttachmentImportGroup(model: fixture.model, target: target)
        group.importFile(at: file)
        group.finish()

        #expect(fixture.model.attachments.map(\.fileName) == ["Plan.txt"])
        #expect(fixture.model.lastError == nil)
    }

    @Test("deleting removes the attachment from the list")
    func deleteRemoves() throws {
        let fixture = try ModelFixture()
        let added = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))
        fixture.model.show(owner: .task(fixture.taskID))

        fixture.model.delete(id: added.id)

        #expect(fixture.model.attachments.isEmpty)
    }

    @Test("every stored or deleted attachment counts as a change; a refused one does not")
    func mutationRevisionCountsChanges() throws {
        let fixture = try ModelFixture()
        let target = try fixture.target(.task(fixture.taskID))
        #expect(fixture.model.mutationRevision == 0)

        fixture.model.add(to: target, fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))
        #expect(fixture.model.mutationRevision == 1)

        let added = try #require(fixture.model.attachments.first)
        fixture.model.delete(id: added.id)
        #expect(fixture.model.mutationRevision == 2)

        fixture.model.delete(id: added.id)
        fixture.model.add(to: target, fileName: "zu-groß.bin", mediaType: "application/octet-stream", data: Data(count: WorkspaceBackupLimits.maximumAttachmentSize + 1))
        #expect(fixture.model.mutationRevision == 2)
    }

    @Test("a preview file carries the attachment's name and bytes")
    func previewFile() throws {
        let fixture = try ModelFixture()
        let bytes = Data("Inhalt".utf8)
        let added = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "Notiz.txt", mediaType: "text/plain", data: bytes)
        fixture.model.show(owner: .task(fixture.taskID))

        let url = try #require(fixture.model.previewFile(for: added.id))

        #expect(url.lastPathComponent == "Notiz.txt")
        #expect(try Data(contentsOf: url) == bytes)
        #expect(url.path.hasPrefix(fixture.previewRoot.path))
    }

    @Test("a preview of bytes that are still in iCloud reports them as unavailable")
    func previewOfUnavailableBytes() throws {
        let fixture = try ModelFixture()
        let added = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "a.txt", mediaType: "text/plain", data: Data("abc".utf8))
        let context = ModelContext(fixture.harness.board.container)
        let id = added.id
        let model = try #require(try context.fetch(FetchDescriptor<BoardifyCore.Attachment>(predicate: #Predicate { $0.id == id })).first)
        model.data = nil
        try context.save()
        fixture.model.show(owner: .task(fixture.taskID))

        #expect(fixture.model.previewFile(for: added.id) == nil)
        #expect(fixture.model.lastError == .attachmentUnavailable(added.id))
    }

    @Test("a photo that could not be loaded is reported as an import failure")
    func photoImportFailure() throws {
        let fixture = try ModelFixture()
        fixture.model.show(owner: .task(fixture.taskID))
        fixture.model.reportImportFailure()
        #expect(fixture.model.lastError == .attachmentImportFailed)
    }

    @Test("a read-only workspace cannot add attachments")
    func readOnlyWorkspace() throws {
        let fixture = try ModelFixture()
        fixture.harness.session.boardMutationAvailability.current = .readOnly
        fixture.model.show(owner: .task(fixture.taskID))

        #expect(fixture.model.canMutate == false)
        fixture.model.add(to: try fixture.target(.task(fixture.taskID)), fileName: "a.txt", mediaType: "text/plain", data: Data())
        #expect(fixture.model.lastError == .readOnlySession)
        #expect(fixture.model.attachments.isEmpty)
    }

    @Test("an import started for one task lands there even when another note is shown by then")
    func importKeepsItsOwner() throws {
        let fixture = try ModelFixture()
        let target = try fixture.target(.task(fixture.taskID))
        fixture.model.show(owner: .note(fixture.noteID))

        fixture.model.add(to: target, fileName: "Foto.jpg", mediaType: "image/jpeg", data: Data([1]))

        #expect(fixture.model.attachments.isEmpty)
        #expect(try fixture.harness.board.fetchAttachments(for: .task(fixture.taskID)).map(\.fileName) == ["Foto.jpg"])
        #expect(try fixture.harness.board.fetchAttachments(for: .note(fixture.noteID)).isEmpty)
    }

    @Test("an import finishing after the editor closed is still stored")
    func importAfterDismissal() throws {
        let fixture = try ModelFixture()
        let target = try fixture.target(.task(fixture.taskID))
        fixture.model.show(owner: nil)

        fixture.model.add(to: target, fileName: "spät.txt", mediaType: "text/plain", data: Data("x".utf8))

        #expect(try fixture.harness.board.fetchAttachments(for: .task(fixture.taskID)).map(\.fileName) == ["spät.txt"])
    }

    @Test("an importer name override keeps the file's bytes and derives the media type from it")
    func importWithNameOverride() throws {
        let fixture = try ModelFixture()
        let file = fixture.directory.appendingPathComponent("tmp-123.heic")
        try Data([7, 7]).write(to: file)

        fixture.model.importFile(at: file, to: try fixture.target(.note(fixture.noteID)), fileName: "Foto-1.png")

        let stored = try #require(try fixture.harness.board.fetchAttachments(for: .note(fixture.noteID)).first)
        #expect(stored.fileName == "Foto-1.png")
        #expect(stored.mediaType == "image/png")
    }

    @Test("reading a file stops at the limit instead of loading all of it")
    func cappedRead() throws {
        let fixture = try ModelFixture()
        let file = fixture.directory.appendingPathComponent("wachsend.bin")
        try Data(count: 11).write(to: file)

        #expect(throws: BoardRepositoryError.attachmentTooLarge) {
            try BoardAttachmentsModel.readCapped(from: file, limit: 10)
        }
        #expect(try BoardAttachmentsModel.readCapped(from: file, limit: 11).count == 11)
    }

    @Test("closing the preview removes its copy")
    func endingPreviewRemovesCopy() throws {
        let fixture = try ModelFixture()
        let added = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))
        fixture.model.show(owner: .task(fixture.taskID))
        let url = try #require(fixture.model.previewFile(for: added.id))

        fixture.model.endPreview()

        #expect(FileManager.default.fileExists(atPath: url.path) == false)
    }

    @Test("a preview copy is private to the user")
    func previewCopyIsPrivate() throws {
        let fixture = try ModelFixture()
        let added = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))
        fixture.model.show(owner: .task(fixture.taskID))
        let url = try #require(fixture.model.previewFile(for: added.id))

        let fileMode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(fileMode == 0o600)
        var folder = url.deletingLastPathComponent()
        for _ in 0..<3 {
            let folderMode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
            #expect(folderMode == 0o700)
            folder = folder.deletingLastPathComponent()
        }
    }

    @Test("deleting an attachment or switching the owner removes preview copies")
    func previewCopiesDoNotOutliveTheirContext() throws {
        let fixture = try ModelFixture()
        let first = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))
        let second = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "b.txt", mediaType: "text/plain", data: Data("b".utf8))
        fixture.model.show(owner: .task(fixture.taskID))

        let deleted = try #require(fixture.model.previewFile(for: first.id))
        fixture.model.delete(id: first.id)
        #expect(FileManager.default.fileExists(atPath: deleted.path) == false)

        let switched = try #require(fixture.model.previewFile(for: second.id))
        fixture.model.show(owner: .note(fixture.noteID))
        #expect(FileManager.default.fileExists(atPath: switched.path) == false)
    }

    @Test("closing a preview in one window leaves another window's preview readable")
    func previewsArePerWindow() throws {
        let fixture = try ModelFixture()
        let added = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))
        let otherWindow = BoardAttachmentsModel(session: fixture.harness.session, previewRoot: fixture.previewRoot, importRoot: fixture.importRoot)
        fixture.model.show(owner: .task(fixture.taskID))
        otherWindow.show(owner: .task(fixture.taskID))
        let first = try #require(fixture.model.previewFile(for: added.id))
        let second = try #require(otherWindow.previewFile(for: added.id))

        fixture.model.endPreview()
        fixture.model.show(owner: .note(fixture.noteID))
        _ = BoardAttachmentsModel(session: fixture.harness.session, previewRoot: fixture.previewRoot, importRoot: fixture.importRoot)

        #expect(FileManager.default.fileExists(atPath: first.path) == false)
        #expect(try Data(contentsOf: second) == Data("a".utf8))
    }

    @Test("a new window keeps running previews and removes copies of ended processes")
    func startupRemovesOnlyAbandonedCopies() throws {
        let fixture = try ModelFixture()
        let added = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))
        fixture.model.show(owner: .task(fixture.taskID))
        let running = try #require(fixture.model.previewFile(for: added.id))
        // A process id far above the system limit never belongs to a running process.
        let abandoned = fixture.previewRoot.appendingPathComponent("2147483000", isDirectory: true)
        let abandonedImport = fixture.importRoot.appendingPathComponent("2147483000", isDirectory: true)
        for folder in [abandoned, abandonedImport] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("alt".utf8).write(to: folder.appendingPathComponent("alt.txt"))
        }

        _ = BoardAttachmentsModel(session: fixture.harness.session, previewRoot: fixture.previewRoot, importRoot: fixture.importRoot)

        #expect(FileManager.default.fileExists(atPath: running.path))
        #expect(FileManager.default.fileExists(atPath: abandoned.path) == false)
        #expect(FileManager.default.fileExists(atPath: abandonedImport.path) == false)
    }

    @Test("an import that finishes after a profile switch is refused and changes neither workspace")
    func importAcrossProfileSwitchIsRefused() throws {
        let fixture = try ModelFixture(initialKind: .cloud)
        let cloudRepositories = fixture.harness.session.repositories
        let target = try fixture.target(.task(fixture.taskID))
        // The local workspace gets the same task ids, as after a copy between profiles.
        let snapshot = try cloudRepositories.snapshots.read()
        try fixture.harness.session.activateLocalWorkspace()
        try fixture.harness.session.repositories.snapshotWriter.writeToEmptyWorkspace(snapshot)
        #expect(try fixture.harness.board.fetchAttachments(for: .task(fixture.taskID)).isEmpty)

        fixture.model.add(to: target, fileName: "spät.jpg", mediaType: "image/jpeg", data: Data([1]))
        let file = fixture.directory.appendingPathComponent("spät.txt")
        try Data("x".utf8).write(to: file)
        fixture.model.importFile(at: file, to: target)

        #expect(fixture.model.lastError == .attachmentProfileChanged)
        #expect(try fixture.harness.board.fetchAttachments(for: .task(fixture.taskID)).isEmpty)
        #expect(try cloudRepositories.board.fetchAttachments(for: .task(fixture.taskID)).isEmpty)
    }

    @Test("a staged copy stops at the limit and leaves nothing behind when refused or failing")
    func stagedCopyIsCappedAndCleaned() throws {
        let fixture = try ModelFixture()
        let source = fixture.directory.appendingPathComponent("gross.jpg")
        try Data(count: 11).write(to: source)

        let staged = try AttachmentTemporaryFiles.stageCopy(of: source, in: fixture.importRoot, limit: 11)
        #expect(try Data(contentsOf: staged).count == 11)
        #expect(throws: BoardRepositoryError.attachmentTooLarge) {
            try AttachmentTemporaryFiles.stageCopy(of: source, in: fixture.importRoot, limit: 10)
        }
        #expect(throws: (any Error).self) {
            try AttachmentTemporaryFiles.stageCopy(of: fixture.directory.appendingPathComponent("fehlt.jpg"), in: fixture.importRoot, limit: 10)
        }

        let processFolder = staged.deletingLastPathComponent().deletingLastPathComponent()
        let remaining = try FileManager.default.contentsOfDirectory(atPath: processFolder.path)
        #expect(remaining == [staged.deletingLastPathComponent().lastPathComponent])
    }

    @Test("attachments whose bytes are still in iCloud are marked as loading")
    func unavailableBytesAreListed() throws {
        let fixture = try ModelFixture()
        let pending = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "a.txt", mediaType: "text/plain", data: Data("abc".utf8))
        let ready = try fixture.harness.board.addAttachment(to: .task(fixture.taskID), fileName: "b.txt", mediaType: "text/plain", data: Data("b".utf8))
        let context = ModelContext(fixture.harness.board.container)
        let id = pending.id
        let model = try #require(try context.fetch(FetchDescriptor<BoardifyCore.Attachment>(predicate: #Predicate { $0.id == id })).first)
        model.data = nil
        try context.save()

        fixture.model.show(owner: .task(fixture.taskID))

        #expect(fixture.model.unavailableIDs == [pending.id])
        #expect(fixture.model.attachments.map(\.id) == [pending.id, ready.id])
    }

    @Test("a failed fetch is reported as failed, not as an empty list")
    func failedFetchIsNotEmpty() throws {
        struct FetchFailure: Error {}
        let fixture = try ModelFixture()
        let model = BoardAttachmentsModel(session: fixture.harness.session, previewRoot: fixture.previewRoot, importRoot: fixture.importRoot) { _ in
            throw FetchFailure()
        }

        model.show(owner: .task(fixture.taskID))

        #expect(model.loadState == .failed)
        #expect(model.attachments.isEmpty)
    }

    @Test("delayed hide from replaced A -> B -> A task views does not clear the active presentation")
    func delayedHideAcrossTaskSwitchKeepsActiveAttachments() throws {
        let fixture = try ModelFixture()
        let board = try fixture.harness.board.fetchProjects()[0]
        let columns = try #require(try fixture.harness.board.fetchBoard(projectID: board.id)).columns
        let secondTaskID = try fixture.harness.board.createTask(
            projectID: board.id,
            columnID: columns[0].id,
            title: "Nachbarkarte",
            details: nil,
            priority: .none,
            dueOn: nil
        ).id
        let photo = try fixture.harness.board.addAttachment(
            to: .task(fixture.taskID),
            fileName: "Foto.jpg",
            mediaType: "image/jpeg",
            data: Data([1, 2, 3])
        )

        let firstA = UUID()
        let viewB = UUID()
        let secondA = UUID()

        fixture.model.show(owner: .task(fixture.taskID), presentationID: firstA)
        fixture.model.show(owner: .task(secondTaskID), presentationID: viewB)
        fixture.model.show(owner: .task(fixture.taskID), presentationID: secondA)

        // Late onDisappear from both earlier views (including the first instance of task A).
        fixture.model.hide(presentationID: firstA)
        fixture.model.hide(presentationID: viewB)

        #expect(fixture.model.owner == .task(fixture.taskID))
        #expect(fixture.model.attachments.map(\.id) == [photo.id])

        // Closing the currently active view clears the list.
        fixture.model.hide(presentationID: secondA)
        #expect(fixture.model.owner == nil)
        #expect(fixture.model.attachments.isEmpty)
    }

    @Test("empty note view hiding does not clear an active task's attachments, and switching task <-> note preserves active owner")
    func taskAndNotePresentationsDoNotClobberEachOther() throws {
        let fixture = try ModelFixture()
        let taskFile = try fixture.harness.board.addAttachment(
            to: .task(fixture.taskID),
            fileName: "Aufgabe.pdf",
            mediaType: "application/pdf",
            data: Data("%PDF".utf8)
        )
        let noteFile = try fixture.harness.board.addAttachment(
            to: .note(fixture.noteID),
            fileName: "Notiz.txt",
            mediaType: "text/plain",
            data: Data("ok".utf8)
        )

        let taskPresentation = UUID()
        let emptyNotePresentation = UUID()
        let notePresentation = UUID()

        fixture.model.show(owner: .task(fixture.taskID), presentationID: taskPresentation)
        // An unselected note view calling hide must not clear the open task.
        fixture.model.hide(presentationID: emptyNotePresentation)
        #expect(fixture.model.attachments.map(\.id) == [taskFile.id])

        // Switching to a note and getting a delayed hide from the task keeps the note's attachments.
        fixture.model.show(owner: .note(fixture.noteID), presentationID: notePresentation)
        fixture.model.hide(presentationID: taskPresentation)
        #expect(fixture.model.owner == .note(fixture.noteID))
        #expect(fixture.model.attachments.map(\.id) == [noteFile.id])
    }

    @Test("reload picks up attachment bytes that arrive after the metadata")
    func reloadClearsUnavailableOnceBytesArrive() throws {
        let fixture = try ModelFixture()
        let pending = try fixture.harness.board.addAttachment(
            to: .task(fixture.taskID),
            fileName: "Foto.jpg",
            mediaType: "image/jpeg",
            data: Data([1, 2, 3])
        )
        let context = ModelContext(fixture.harness.board.container)
        let id = pending.id
        let record = try #require(try context.fetch(FetchDescriptor<BoardifyCore.Attachment>(predicate: #Predicate { $0.id == id })).first)
        record.data = nil
        try context.save()

        fixture.model.show(owner: .task(fixture.taskID))
        #expect(fixture.model.unavailableIDs == [pending.id])

        record.data = Data([1, 2, 3])
        try context.save()

        fixture.model.reload()
        #expect(fixture.model.unavailableIDs.isEmpty)
        #expect(fixture.model.attachments.map(\.id) == [pending.id])
    }
}

@MainActor
private struct ModelFixture {
    let harness: BoardSessionTestHarness
    let model: BoardAttachmentsModel
    let taskID: UUID
    let noteID: UUID
    let directory: URL
    let previewRoot: URL
    let importRoot: URL

    init(initialKind: WorkspaceStoreKind = .local) throws {
        harness = try BoardSessionTestHarness(initialKind: initialKind)
        let board = try harness.createProject(title: "Projekt")
        taskID = try harness.board.createTask(projectID: board.project.id, columnID: board.columns[0].id, title: "Aufgabe", details: nil, priority: .none, dueOn: nil).id
        noteID = try harness.board.createNote(projectID: board.project.id, title: "Notiz", markdown: "").id
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentsModel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        previewRoot = directory.appendingPathComponent("Previews", isDirectory: true)
        importRoot = directory.appendingPathComponent("Imports", isDirectory: true)
        model = BoardAttachmentsModel(session: harness.session, previewRoot: previewRoot, importRoot: importRoot)
    }

    /// The import target for `owner`, as a surface takes it when the user picks.
    func target(_ owner: AttachmentOwner) throws -> AttachmentImportTarget {
        model.show(owner: owner)
        return try #require(model.importTarget())
    }
}
