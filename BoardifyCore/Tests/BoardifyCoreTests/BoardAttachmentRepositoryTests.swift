import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

@MainActor
struct BoardAttachmentRepositoryTests {
    @Test("an attachment added to a task is listed with metadata only")
    func addToTaskListsMetadata() throws {
        let fixture = try AttachmentFixture()
        let bytes = Data("Rechnung".utf8)

        let added = try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "Beleg.pdf", mediaType: "application/pdf", data: bytes)

        #expect(added.fileName == "Beleg.pdf")
        #expect(added.mediaType == "application/pdf")
        #expect(added.byteCount == Int64(bytes.count))
        #expect(added.checksum == SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        #expect(added.taskID == fixture.task.id)
        #expect(added.noteID == nil)
        #expect(added.projectID == fixture.projectID)
        #expect(added.data == nil)
        #expect(try fixture.repository.fetchAttachments(for: .task(fixture.task.id)) == [added])
        #expect(try fixture.repository.attachmentData(id: added.id) == bytes)
    }

    @Test("an attachment added to a note belongs to that note only")
    func addToNote() throws {
        let fixture = try AttachmentFixture()
        let added = try fixture.repository.addAttachment(to: .note(fixture.note.id), fileName: "Skizze.png", mediaType: "image/png", data: Data([1, 2]))

        #expect(added.noteID == fixture.note.id)
        #expect(added.taskID == nil)
        #expect(try fixture.repository.fetchAttachments(for: .note(fixture.note.id)).map(\.id) == [added.id])
        #expect(try fixture.repository.fetchAttachments(for: .task(fixture.task.id)).isEmpty)
    }

    @Test("attachments are listed oldest first with the id as tie-break")
    func listingOrder() throws {
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let fixture = try AttachmentFixture(now: { clock })
        let first = try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))
        clock.addTimeInterval(10)
        let second = try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "b.txt", mediaType: "text/plain", data: Data("b".utf8))

        #expect(try fixture.repository.fetchAttachments(for: .task(fixture.task.id)).map(\.id) == [first.id, second.id])
    }

    @Test("attachments are counted per task of one project, without notes or other projects")
    func countsTaskAttachmentsOfOneProject() throws {
        let fixture = try AttachmentFixture()
        let repository = fixture.repository
        let columnID = try #require(try repository.fetchBoard(projectID: fixture.projectID)?.columns.first?.id)
        let second = try repository.createTask(projectID: fixture.projectID, columnID: columnID, title: "Zweite", details: nil, priority: .none, dueOn: nil)
        let empty = try repository.createTask(projectID: fixture.projectID, columnID: columnID, title: "Ohne", details: nil, priority: .none, dueOn: nil)
        let other = try repository.createProject(
            title: "Anderes",
            details: nil,
            columnTitles: BoardDefaultColumnTitles(first: "Offen", second: "In Arbeit", completion: "Erledigt")
        )
        let otherTask = try repository.createTask(projectID: other.project.id, columnID: other.columns[0].id, title: "Fremd", details: nil, priority: .none, dueOn: nil)
        for name in ["a.txt", "b.txt"] {
            try repository.addAttachment(to: .task(fixture.task.id), fileName: name, mediaType: "text/plain", data: Data(name.utf8))
        }
        let removed = try repository.addAttachment(to: .task(second.id), fileName: "c.txt", mediaType: "text/plain", data: Data("c".utf8))
        try repository.addAttachment(to: .task(second.id), fileName: "d.txt", mediaType: "text/plain", data: Data("d".utf8))
        try repository.addAttachment(to: .note(fixture.note.id), fileName: "Notiz.txt", mediaType: "text/plain", data: Data("n".utf8))
        try repository.addAttachment(to: .task(otherTask.id), fileName: "fremd.txt", mediaType: "text/plain", data: Data("f".utf8))
        try repository.deleteAttachment(id: removed.id)

        let counts = try repository.countTaskAttachments(inProject: fixture.projectID)

        #expect(counts == [fixture.task.id: 2, second.id: 1])
        #expect(counts[empty.id] == nil)
    }

    @Test("an attachment at 25 MB is accepted and one byte more is refused")
    func sizeLimit() throws {
        let fixture = try AttachmentFixture()
        let limit = WorkspaceBackupLimits.maximumAttachmentSize

        _ = try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "voll.bin", mediaType: "application/octet-stream", data: Data(count: limit))
        #expect(throws: BoardRepositoryError.attachmentTooLarge) {
            try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "zu-groß.bin", mediaType: "application/octet-stream", data: Data(count: limit + 1))
        }
    }

    @Test("file names are cleaned and an empty name becomes a fallback")
    func fileNamesAreCleaned() throws {
        let fixture = try AttachmentFixture()
        let cleaned = try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "../Ordner/Plan.pdf", mediaType: "application/pdf", data: Data([1]))
        let fallback = try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "  ", mediaType: "text/plain", data: Data([2]))

        #expect(cleaned.fileName == "Plan.pdf")
        #expect(fallback.fileName == "Anhang")
    }

    @Test("adding to a missing task or note reports it as missing")
    func missingOwner() throws {
        let fixture = try AttachmentFixture()
        let unknown = UUID()
        #expect(throws: BoardRepositoryError.taskNotFound(unknown)) {
            try fixture.repository.addAttachment(to: .task(unknown), fileName: "a", mediaType: "text/plain", data: Data())
        }
        #expect(throws: BoardRepositoryError.noteNotFound(unknown)) {
            try fixture.repository.addAttachment(to: .note(unknown), fileName: "a", mediaType: "text/plain", data: Data())
        }
    }

    @Test("adding and deleting are refused while the workspace is not writable")
    func writabilityIsEnforced() throws {
        let fixture = try AttachmentFixture()
        let added = try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))

        for (state, error) in [(BoardMutationAvailability.readOnly, BoardRepositoryError.readOnlySession), (.transferInProgress, .transferInProgress)] {
            fixture.availability.current = state
            #expect(throws: error) {
                try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "b.txt", mediaType: "text/plain", data: Data())
            }
            #expect(throws: error) {
                try fixture.repository.deleteAttachment(id: added.id)
            }
        }
    }

    @Test("deleting an attachment removes it; an unknown id is reported")
    func deleteAttachment() throws {
        let fixture = try AttachmentFixture()
        let added = try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "a.txt", mediaType: "text/plain", data: Data("a".utf8))

        try fixture.repository.deleteAttachment(id: added.id)

        #expect(try fixture.repository.fetchAttachments(for: .task(fixture.task.id)).isEmpty)
        #expect(throws: BoardRepositoryError.attachmentNotFound(added.id)) {
            try fixture.repository.deleteAttachment(id: added.id)
        }
    }

    @Test("bytes that are not on this device yet are reported as unavailable")
    func missingBytesAreUnavailable() throws {
        let fixture = try AttachmentFixture()
        let added = try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "a.txt", mediaType: "text/plain", data: Data("abc".utf8))
        let context = ModelContext(fixture.container)
        let id = added.id
        let model = try #require(try context.fetch(FetchDescriptor<BoardifyCore.Attachment>(predicate: #Predicate { $0.id == id })).first)
        model.data = nil
        try context.save()

        #expect(try fixture.repository.attachmentData(id: added.id) == nil)
        #expect(try fixture.repository.fetchAttachments(for: .task(fixture.task.id)).first?.byteCount == 3)
    }

    @Test("an empty attachment returns empty bytes")
    func emptyAttachmentReturnsEmptyData() throws {
        let fixture = try AttachmentFixture()
        let added = try fixture.repository.addAttachment(to: .note(fixture.note.id), fileName: "leer.txt", mediaType: "text/plain", data: Data())
        #expect(try fixture.repository.attachmentData(id: added.id) == Data())
    }

    @Test("deleting a task or a note also deletes its attachments")
    func ownerDeletionCascades() throws {
        let fixture = try AttachmentFixture()
        let onTask = try fixture.repository.addAttachment(to: .task(fixture.task.id), fileName: "t.txt", mediaType: "text/plain", data: Data("t".utf8))
        let onNote = try fixture.repository.addAttachment(to: .note(fixture.note.id), fileName: "n.txt", mediaType: "text/plain", data: Data("n".utf8))

        try fixture.repository.deleteTask(id: fixture.task.id)
        try fixture.repository.deleteNote(id: fixture.note.id)

        let remaining = try ModelContext(fixture.container).fetch(FetchDescriptor<BoardifyCore.Attachment>()).map(\.id)
        #expect(!remaining.contains(onTask.id))
        #expect(!remaining.contains(onNote.id))
    }
    @Test("the listing marks missing bytes without loading stored ones, also in an on-disk store")
    func listingOnDiskMarksMissingBytes() throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AttachmentListing-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Store.sqlite")
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }
        let container = try WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: FileManager.default.temporaryDirectory)
        ).makeTemporaryPersistentContainer(at: storeURL)
        let repository = BoardRepository(container: container, availability: DynamicBoardMutationAvailability())
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: BoardDefaultColumnTitles(first: "Offen", second: "In Arbeit", completion: "Erledigt")
        )
        let task = try repository.createTask(projectID: board.project.id, columnID: board.columns[0].id, title: "A", details: nil, priority: .none, dueOn: nil)
        let other = try repository.createTask(projectID: board.project.id, columnID: board.columns[0].id, title: "B", details: nil, priority: .none, dueOn: nil)
        // Large enough for external storage.
        let large = try repository.addAttachment(to: .task(task.id), fileName: "groß.bin", mediaType: "application/octet-stream", data: Data(count: 512 * 1024))
        let pending = try repository.addAttachment(to: .task(task.id), fileName: "fehlt.txt", mediaType: "text/plain", data: Data("abc".utf8))
        let empty = try repository.addAttachment(to: .task(task.id), fileName: "leer.txt", mediaType: "text/plain", data: Data())
        let elsewhere = try repository.addAttachment(to: .task(other.id), fileName: "anders.txt", mediaType: "text/plain", data: Data("x".utf8))
        let context = ModelContext(container)
        for id in [pending.id, elsewhere.id] {
            let model = try #require(try context.fetch(FetchDescriptor<BoardifyCore.Attachment>(predicate: #Predicate { $0.id == id })).first)
            model.data = nil
        }
        try context.save()

        let listing = try repository.fetchAttachmentListing(for: .task(task.id))

        let listedIDs: Set<UUID> = Set(listing.attachments.map(\.id))
        let expectedIDs: Set<UUID> = [large.id, pending.id, empty.id]
        #expect(listedIDs == expectedIDs)
        #expect(listing.unavailableIDs == [pending.id])
    }
}

@MainActor
private struct AttachmentFixture {
    let container: ModelContainer
    let availability: DynamicBoardMutationAvailability
    let repository: BoardRepository
    let projectID: UUID
    let task: WorkspaceTaskValue
    let note: NoteValue

    init(now: @escaping () -> Date = { Date(timeIntervalSince1970: 1_700_000_000) }) throws {
        container = try WorkspaceStoreFactory(
            locations: WorkspaceStoreLocations(rootDirectory: FileManager.default.temporaryDirectory)
        ).makeInMemoryContainer()
        availability = DynamicBoardMutationAvailability()
        repository = BoardRepository(container: container, availability: availability, now: now)
        let board = try repository.createProject(
            title: "Projekt",
            details: nil,
            columnTitles: BoardDefaultColumnTitles(first: "Offen", second: "In Arbeit", completion: "Erledigt")
        )
        projectID = board.project.id
        task = try repository.createTask(projectID: board.project.id, columnID: board.columns[0].id, title: "Aufgabe", details: nil, priority: .none, dueOn: nil)
        note = try repository.createNote(projectID: board.project.id, title: "Notiz", markdown: "")
    }
}
