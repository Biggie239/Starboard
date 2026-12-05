import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

@MainActor
struct WorkspaceBackupTests {
    // MARK: - Export and read

    @Test("an exported backup reads back as the same workspace including attachment bytes")
    func exportReadRoundtrip() throws {
        let source = makeBackupSnapshot()
        let container = try makeBackupContainer(with: source)
        let url = backupURL()

        let summary = try WorkspaceBackupExporter(container: container).export(to: url, metadata: .testing)
        let backup = try WorkspaceBackupReader.read(from: url)

        #expect(summary == WorkspaceContentSummary(snapshot: source))
        #expect(backup.summary == summary)
        #expect(backup.manifest.formatVersion == 1)
        #expect(backup.manifest.appVersion == "1.0 (7)")
        #expect(backup.manifest.sourceProfileKind == .apple)
        #expect(backup.snapshot == source.normalizedByID().removingAttachmentData())
        for attachment in source.attachments {
            #expect(try backup.attachmentData(id: attachment.id) == (attachment.data ?? Data()))
        }
    }

    @Test("the archive contains exactly the manifest, the data file and one file per attachment")
    func archiveLayout() throws {
        let container = try makeBackupContainer(with: makeBackupSnapshot())
        let url = backupURL()
        try WorkspaceBackupExporter(container: container).export(to: url, metadata: .testing)

        let names = Set(try StoredZipReader(url: url, limits: .backupTesting).entries.map(\.name))
        #expect(names == [
            "manifest.json",
            "data.json",
            "attachments/\(backupID(10).uuidString.lowercased()).pdf",
            "attachments/\(backupID(17).uuidString.lowercased()).txt",
            "attachments/\(backupID(18).uuidString.lowercased())",
        ])
    }

    @Test("export refuses to write a backup while attachment bytes are missing")
    func exportRefusesMissingAttachmentBytes() throws {
        let missing = AttachmentValue(id: backupID(30), fileName: "Fehlt.pdf", mediaType: "application/pdf", byteCount: 12, checksum: "", data: nil, createdAt: .distantPast, modifiedAt: .distantPast, projectID: nil, taskID: nil, noteID: nil)
        let container = try makeBackupContainer(with: WorkspaceSnapshot.empty.adding(attachment: missing))

        #expect(throws: WorkspaceBackupError.attachmentDataUnavailable("Fehlt.pdf")) {
            try WorkspaceBackupExporter(container: container).export(to: backupURL(), metadata: .testing)
        }
    }

    // MARK: - Rejection

    @Test("changed attachment bytes are detected as damage")
    func changedAttachmentIsDamaged() throws {
        let url = try exportedBackup()
        let attachmentName = "attachments/\(backupID(10).uuidString.lowercased()).pdf"
        let tampered = try rewriteArchive(url) { name, data in
            name == attachmentName ? Data([9, 9, 9]) : data
        }
        #expect(throws: WorkspaceBackupError.damaged) {
            try WorkspaceBackupReader.read(from: tampered)
        }
    }

    @Test("a changed data file is detected as damage")
    func changedDataFileIsDamaged() throws {
        let url = try exportedBackup()
        let tampered = try rewriteArchive(url) { name, data in
            name == "data.json" ? data + Data(" ".utf8) : data
        }
        #expect(throws: WorkspaceBackupError.damaged) {
            try WorkspaceBackupReader.read(from: tampered)
        }
    }

    @Test("an extra entry marks the archive as not a Boardify backup")
    func extraEntryIsRejected() throws {
        let url = try exportedBackup()
        let tampered = try rewriteArchive(url, adding: [("attachments/extra.txt", Data("x".utf8))])
        #expect(throws: WorkspaceBackupError.notABoardifyBackup) {
            try WorkspaceBackupReader.read(from: tampered)
        }
    }

    @Test("a missing attachment file marks the archive as not a Boardify backup")
    func missingAttachmentFileIsRejected() throws {
        let url = try exportedBackup()
        let attachmentName = "attachments/\(backupID(17).uuidString.lowercased()).txt"
        let tampered = try rewriteArchive(url) { name, data in
            name == attachmentName ? nil : data
        }
        #expect(throws: WorkspaceBackupError.notABoardifyBackup) {
            try WorkspaceBackupReader.read(from: tampered)
        }
    }

    @Test("a file that is not an archive is not a Boardify backup")
    func nonArchiveIsRejected() throws {
        let url = backupURL()
        try Data("hello".utf8).write(to: url)
        #expect(throws: WorkspaceBackupError.notABoardifyBackup) {
            try WorkspaceBackupReader.read(from: url)
        }
    }

    @Test("a backup from a newer format version is rejected with its version")
    func newerFormatIsRejected() throws {
        let url = try exportedBackup()
        let tampered = try rewriteArchive(url) { name, data in
            guard name == "manifest.json" else { return data }
            var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            object["formatVersion"] = 2
            return try JSONSerialization.data(withJSONObject: object)
        }
        #expect(throws: WorkspaceBackupError.newerFormat(2)) {
            try WorkspaceBackupReader.read(from: tampered)
        }
    }

    @Test("a backup written before notes had tags restores completely, without note tags")
    func backupWithoutNoteTagsIsRead() throws {
        let full = makeBackupSnapshot()
        let before = WorkspaceSnapshot(projects: full.projects, boardColumns: full.boardColumns, tasks: full.tasks, subtasks: full.subtasks, tags: full.tags, taskTags: full.taskTags, noteTags: [], notes: full.notes, calendarEvents: full.calendarEvents, attachments: full.attachments)
        let url = try exportedBackup(of: before)
        let reader = try StoredZipReader(url: url, limits: .backupTesting)
        let dataEntry = try #require(reader.entries.first { $0.name == "data.json" })
        var payloadObject = try #require(try JSONSerialization.jsonObject(with: reader.data(for: dataEntry)) as? [String: Any])
        #expect(payloadObject.removeValue(forKey: "noteTags") != nil)
        let payload = try JSONSerialization.data(withJSONObject: payloadObject)
        let old = try rewriteArchive(url) { name, data in
            switch name {
            case "data.json":
                return payload
            case "manifest.json":
                var manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
                var counts = try #require(manifest["counts"] as? [String: Any])
                #expect(counts.removeValue(forKey: "noteTags") != nil)
                manifest["counts"] = counts
                manifest["dataSHA256"] = WorkspaceBackupCoding.sha256(payload)
                return try JSONSerialization.data(withJSONObject: manifest)
            default:
                return data
            }
        }

        let backup = try WorkspaceBackupReader.read(from: old)

        #expect(backup.manifest.formatVersion == 1)
        #expect(backup.snapshot.noteTags.isEmpty)
        #expect(backup.snapshot.notes == before.notes)
        #expect(backup.snapshot.taskTags == before.taskTags)
    }

    @Test("a note tag that points to a missing note is rejected as invalid content")
    func danglingNoteTagIsRejected() throws {
        let url = try exportedBackup()
        let tampered = try rewriteArchive(url) { object in
            var noteTags = try #require(object["noteTags"] as? [[String: Any]])
            noteTags[0]["noteID"] = backupID(99).uuidString
            object["noteTags"] = noteTags
        }
        #expect(throws: WorkspaceBackupError.invalidContent) {
            try WorkspaceBackupReader.read(from: tampered)
        }
    }

    @Test("a dangling reference in the data file is rejected as invalid content")
    func danglingReferenceIsRejected() throws {
        let orphanTask = WorkspaceTaskValue(id: backupID(40), title: "Waise", details: nil, priority: .none, dueAt: nil, completedAt: nil, sortOrder: 1, createdAt: .distantPast, modifiedAt: .distantPast, projectID: backupID(99), columnID: nil)
        let url = try exportedBackup(of: WorkspaceSnapshot.empty)
        let tampered = try rewriteArchive(url, replacingDataWith: WorkspaceSnapshot.empty.adding(task: orphanTask))
        #expect(throws: WorkspaceBackupError.invalidContent) {
            try WorkspaceBackupReader.read(from: tampered)
        }
    }

    @Test("an attachment above 25 MB is rejected")
    func oversizedAttachmentIsRejected() throws {
        let bytes = Data(repeating: 1, count: WorkspaceBackupLimits.maximumAttachmentSize + 1)
        let big = AttachmentValue(id: backupID(50), fileName: "Groß.bin", mediaType: "application/octet-stream", byteCount: Int64(bytes.count), checksum: "", data: bytes, createdAt: .distantPast, modifiedAt: .distantPast, projectID: nil, taskID: nil, noteID: nil)
        let url = try exportedBackup(of: WorkspaceSnapshot.empty.adding(attachment: big))
        #expect(throws: WorkspaceBackupError.attachmentTooLarge("Groß.bin")) {
            try WorkspaceBackupReader.read(from: url)
        }
    }

    @Test("attachment file names are cleaned when a backup is read")
    func fileNamesAreSanitized() throws {
        let odd = AttachmentValue(id: backupID(60), fileName: "..\\böse/name.pdf", mediaType: "application/pdf", byteCount: 1, checksum: "", data: Data([1]), createdAt: .distantPast, modifiedAt: .distantPast, projectID: nil, taskID: nil, noteID: nil)
        let blank = AttachmentValue(id: backupID(61), fileName: " / ", mediaType: "text/plain", byteCount: 1, checksum: "", data: Data([2]), createdAt: .distantPast, modifiedAt: .distantPast, projectID: nil, taskID: nil, noteID: nil)
        let url = try exportedBackup(of: WorkspaceSnapshot.empty.adding(attachment: odd).adding(attachment: blank))
        let names = try WorkspaceBackupReader.read(from: url).snapshot.attachments.map(\.fileName)
        #expect(names == ["name.pdf", "Anhang"])
    }

    @Test("file name cleaning drops control characters and limits the length")
    func fileNameCleaningRules() {
        #expect(WorkspaceBackupCoding.sanitizedFileName("na\u{0}me\u{7F}\u{1}.pdf") == "name.pdf")
        #expect(WorkspaceBackupCoding.sanitizedFileName("..") == "Anhang")
        let long = String(repeating: "ä", count: 200) + ".pdf"
        let cleaned = WorkspaceBackupCoding.sanitizedFileName(long)
        #expect(cleaned.utf8.count <= 255)
        #expect(cleaned.hasPrefix("ää"))
    }

    // MARK: - Restore

    @Test("restore replaces the current workspace with the backup")
    func restoreReplacesWorkspace() throws {
        let backupURL = try exportedBackup()
        let current = WorkspaceSnapshot.empty.adding(project: ProjectValue(id: backupID(70), title: "Aktuell", details: nil, sortOrder: 1, isArchived: false, createdAt: .distantPast, modifiedAt: .distantPast))
        let container = try makeBackupContainer(with: current)

        try makeRestorer(container: container).replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)

        #expect(try WorkspaceSnapshotRepository(container: container).read() == makeBackupSnapshot().normalizedByID())
    }

    @Test("restore first writes a readable safety backup of the current workspace")
    func restoreWritesSafetyBackup() throws {
        let backupURL = try exportedBackup()
        let current = WorkspaceSnapshot.empty.adding(project: ProjectValue(id: backupID(71), title: "Vorher", details: nil, sortOrder: 1, isArchived: false, createdAt: .distantPast, modifiedAt: .distantPast))
        let container = try makeBackupContainer(with: current)
        let directory = temporaryDirectory()

        let safetyURL = try makeRestorer(container: container, directory: directory)
            .replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)

        #expect(safetyURL.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL)
        #expect(try WorkspaceBackupReader.read(from: safetyURL).snapshot == current)
    }

    @Test("restore keeps only the three newest safety backups")
    func restoreKeepsThreeSafetyBackups() throws {
        let backupURL = try exportedBackup()
        let container = try makeBackupContainer(with: .empty)
        let directory = temporaryDirectory()
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let restorer = WorkspaceRestorer(container: container, availability: DynamicBoardMutationAvailability(), safetyBackupDirectory: directory, now: { clock })

        var written: [URL] = []
        for _ in 0..<5 {
            written.append(try restorer.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing))
            clock.addTimeInterval(60)
        }

        let remaining = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .map(\.lastPathComponent).sorted()
        #expect(remaining == written.suffix(3).map(\.lastPathComponent).sorted())
    }

    @Test("safety backups written before the rename count towards the three that are kept")
    func retentionCountsEarlierNames() throws {
        let backupURL = try exportedBackup()
        let container = try makeBackupContainer(with: .empty)
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let earlier = (1...3).map { directory.appendingPathComponent("Boardify-Sicherheits-Backup-1970010\($0)-000000.zip") }
        for (offset, file) in earlier.enumerated() {
            try Data("zip".utf8).write(to: file)
            try FileManager.default.setAttributes(
                [.creationDate: Date(timeIntervalSince1970: TimeInterval(offset))], ofItemAtPath: file.path
            )
        }
        let foreign = directory.appendingPathComponent("Notizen.zip")
        try Data("fremd".utf8).write(to: foreign)
        let restorer = WorkspaceRestorer(
            container: container, availability: DynamicBoardMutationAvailability(), safetyBackupDirectory: directory,
            now: { Date(timeIntervalSince1970: 1_000_000) }
        )

        let written = try restorer.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)

        let remaining = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .map(\.lastPathComponent).sorted()
        #expect(written.lastPathComponent.hasPrefix("Starboard-Sicherheits-Backup-"))
        #expect(remaining == [earlier[1], earlier[2], foreign, written].map(\.lastPathComponent).sorted())
    }

    @Test("a failing save leaves the current workspace untouched")
    func failedSaveKeepsWorkspace() throws {
        let backupURL = try exportedBackup()
        let current = WorkspaceSnapshot.empty.adding(project: ProjectValue(id: backupID(72), title: "Bleibt", details: nil, sortOrder: 1, isArchived: false, createdAt: .distantPast, modifiedAt: .distantPast))
        let container = try makeBackupContainer(with: current)
        let restorer = WorkspaceRestorer(
            container: container,
            availability: DynamicBoardMutationAvailability(),
            safetyBackupDirectory: temporaryDirectory(),
            now: Date.init,
            transactionRunner: { context, block in
                try block()
                throw RestoreTestError()
            }
        )

        #expect(throws: RestoreTestError.self) {
            try restorer.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)
        }
        #expect(try WorkspaceSnapshotRepository(container: container).read() == current)
    }

    @Test("a failing safety backup stops the restore before anything is replaced")
    func failedSafetyBackupStopsRestore() throws {
        let backupURL = try exportedBackup()
        let current = WorkspaceSnapshot.empty.adding(project: ProjectValue(id: backupID(73), title: "Sicher", details: nil, sortOrder: 1, isArchived: false, createdAt: .distantPast, modifiedAt: .distantPast))
        let container = try makeBackupContainer(with: current)
        let blocker = temporaryDirectory().appendingPathComponent("not-a-folder")
        try Data("x".utf8).write(to: blocker)

        #expect(throws: WorkspaceBackupError.safetyBackupFailed) {
            try makeRestorer(container: container, directory: blocker)
                .replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)
        }
        #expect(try WorkspaceSnapshotRepository(container: container).read() == current)
    }

    @Test("restore is refused while the workspace is read-only or transferring")
    func restoreRequiresWritableWorkspace() throws {
        let backupURL = try exportedBackup()
        let container = try makeBackupContainer(with: .empty)
        for state in [BoardMutationAvailability.readOnly, .transferInProgress] {
            let restorer = WorkspaceRestorer(container: container, availability: DynamicBoardMutationAvailability(current: state), safetyBackupDirectory: temporaryDirectory())
            #expect(throws: WorkspaceBackupError.workspaceNotWritable(state)) {
                try restorer.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)
            }
        }
    }

    @Test("a persistent store survives export, restore and reopening")
    func persistentStoreRoundtrip() throws {
        let backupURL = try exportedBackup()
        let storeURL = temporaryDirectory().appendingPathComponent("Restore.store")
        do {
            let container = try makePersistentBackupContainer(at: storeURL)
            try makeRestorer(container: container).replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)
        }
        let reopened = try makePersistentBackupContainer(at: storeURL)
        #expect(try WorkspaceSnapshotRepository(container: reopened).read() == makeBackupSnapshot().normalizedByID())
    }

    // MARK: - Review round 1

    @Test("two restores within the same second keep two distinct readable safety backups")
    func sameSecondRestoresKeepBothSafetyBackups() throws {
        let backupURL = try exportedBackup()
        let first = WorkspaceSnapshot.empty.adding(project: ProjectValue(id: backupID(80), title: "Erster", details: nil, sortOrder: 1, isArchived: false, createdAt: .distantPast, modifiedAt: .distantPast))
        let container = try makeBackupContainer(with: first)
        let directory = temporaryDirectory()
        let frozen = Date(timeIntervalSince1970: 1_000_000)
        let restorer = WorkspaceRestorer(container: container, availability: DynamicBoardMutationAvailability(), safetyBackupDirectory: directory, now: { frozen })

        let firstSafety = try restorer.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)
        let secondSafety = try restorer.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)

        #expect(firstSafety != secondSafety)
        #expect(try WorkspaceBackupReader.read(from: firstSafety).snapshot == first)
        #expect(try WorkspaceBackupReader.read(from: secondSafety).snapshot == makeBackupSnapshot().normalizedByID().removingAttachmentData())
    }

    @Test("restore holds the backup lock and releases it afterwards")
    func restoreHoldsBackupLock() throws {
        let backupURL = try exportedBackup()
        let container = try makeBackupContainer(with: .empty)
        let availability = DynamicBoardMutationAvailability()
        let repository = BoardRepository(container: container, availability: availability)
        var observed: [BoardMutationAvailability] = []
        var blockedMutation: Error?
        let restorer = WorkspaceRestorer(
            container: container,
            availability: availability,
            safetyBackupDirectory: temporaryDirectory(),
            now: Date.init,
            transactionRunner: { context, block in
                observed.append(availability.availability())
                do { try repository.mutate { _ in } } catch { blockedMutation = error }
                try context.transaction(block: block)
            }
        )

        try restorer.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)

        #expect(observed == [.backupInProgress])
        #expect(blockedMutation as? BoardRepositoryError == .backupInProgress)
        #expect(availability.availability() == .writable)
    }

    @Test("the backup lock is released when the restore fails")
    func failedRestoreReleasesBackupLock() throws {
        let backupURL = try exportedBackup()
        let container = try makeBackupContainer(with: .empty)
        let availability = DynamicBoardMutationAvailability()
        let restorer = WorkspaceRestorer(container: container, availability: availability, safetyBackupDirectory: temporaryDirectory(), now: Date.init, transactionRunner: { _, _ in throw RestoreTestError() })

        #expect(throws: RestoreTestError.self) {
            try restorer.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)
        }
        #expect(availability.availability() == .writable)
    }

    @Test("a failed restore removes no earlier safety backup")
    func failedRestoreKeepsEarlierSafetyBackups() throws {
        let backupURL = try exportedBackup()
        let container = try makeBackupContainer(with: .empty)
        let directory = temporaryDirectory()
        var clock = Date(timeIntervalSince1970: 2_000_000)
        let working = WorkspaceRestorer(container: container, availability: DynamicBoardMutationAvailability(), safetyBackupDirectory: directory, now: { clock })
        for _ in 0..<3 {
            try working.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)
            clock.addTimeInterval(60)
        }
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        let failing = WorkspaceRestorer(container: container, availability: DynamicBoardMutationAvailability(), safetyBackupDirectory: directory, now: { clock }, transactionRunner: { _, _ in throw RestoreTestError() })

        #expect(throws: RestoreTestError.self) {
            try failing.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)
        }
        let after = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        #expect(before.isSubset(of: after))
        #expect(after.count == 4)
    }

    @Test("the total attachment budget is 512 MiB so a restore fits on 4 GB devices")
    func totalAttachmentBudgetFitsSmallDevices() {
        #expect(WorkspaceBackupLimits.maximumTotalAttachmentBytes == 536_870_912)
    }

    @Test("attachments within the total budget are accepted and above it rejected")
    func totalAttachmentBudget() throws {
        let one = AttachmentValue(id: backupID(90), fileName: "a.bin", mediaType: "application/octet-stream", byteCount: 6, checksum: "", data: Data(repeating: 1, count: 6), createdAt: .distantPast, modifiedAt: .distantPast, projectID: nil, taskID: nil, noteID: nil)
        let two = AttachmentValue(id: backupID(91), fileName: "b.bin", mediaType: "application/octet-stream", byteCount: 4, checksum: "", data: Data(repeating: 2, count: 4), createdAt: .distantPast, modifiedAt: .distantPast, projectID: nil, taskID: nil, noteID: nil)
        let url = try exportedBackup(of: WorkspaceSnapshot.empty.adding(attachment: one).adding(attachment: two))

        _ = try WorkspaceBackupReader.read(from: url, maximumTotalAttachmentBytes: 10)
        #expect(throws: WorkspaceBackupError.backupTooLarge) {
            try WorkspaceBackupReader.read(from: url, maximumTotalAttachmentBytes: 9)
        }
    }

    @Test("export refuses a workspace whose attachments exceed the total budget")
    func exportRefusesOversizedWorkspace() throws {
        let one = AttachmentValue(id: backupID(92), fileName: "a.bin", mediaType: "application/octet-stream", byteCount: 6, checksum: "", data: Data(repeating: 1, count: 6), createdAt: .distantPast, modifiedAt: .distantPast, projectID: nil, taskID: nil, noteID: nil)
        let container = try makeBackupContainer(with: WorkspaceSnapshot.empty.adding(attachment: one))
        let url = backupURL()

        #expect(throws: WorkspaceBackupError.backupTooLarge) {
            try WorkspaceBackupExporter(container: container, maximumTotalAttachmentBytes: 5).export(to: url, metadata: .testing)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("unknown column roles and task priorities are rejected instead of rewritten")
    func unknownEnumValuesAreRejected() throws {
        for (collection, field) in [("boardColumns", "role"), ("tasks", "priority")] {
            let url = try exportedBackup()
            let tampered = try rewriteArchive(url, editingData: { object in
                var items = try #require(object[collection] as? [[String: Any]])
                items[0][field] = "mystery"
                object[collection] = items
            })
            #expect(throws: WorkspaceBackupError.invalidContent) {
                try WorkspaceBackupReader.read(from: tampered)
            }
        }
    }

    // MARK: - Review round 2

    @Test("a failed export leaves an existing backup at the destination untouched")
    func failedExportKeepsExistingBackup() throws {
        let existing = try exportedBackup()
        let original = try Data(contentsOf: existing)
        let missing = AttachmentValue(id: backupID(100), fileName: "Fehlt.pdf", mediaType: "application/pdf", byteCount: 4, checksum: "", data: nil, createdAt: .distantPast, modifiedAt: .distantPast, projectID: nil, taskID: nil, noteID: nil)
        let container = try makeBackupContainer(with: WorkspaceSnapshot.empty.adding(attachment: missing))

        #expect(throws: WorkspaceBackupError.attachmentDataUnavailable("Fehlt.pdf")) {
            try WorkspaceBackupExporter(container: container).export(to: existing, metadata: .testing)
        }
        #expect(try Data(contentsOf: existing) == original)
        let siblings = try FileManager.default.contentsOfDirectory(atPath: existing.deletingLastPathComponent().path)
        #expect(siblings == [existing.lastPathComponent])
    }

    @Test("a successful export replaces an existing destination as a whole")
    func successfulExportReplacesDestination() throws {
        let destination = try exportedBackup(of: .empty)
        let container = try makeBackupContainer(with: makeBackupSnapshot())

        try WorkspaceBackupExporter(container: container).export(to: destination, metadata: .testing)

        #expect(try WorkspaceBackupReader.read(from: destination).snapshot == makeBackupSnapshot().normalizedByID().removingAttachmentData())
        let siblings = try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path)
        #expect(siblings == [destination.lastPathComponent])
    }

    @Test("an exclusive export refuses an occupied destination and keeps its bytes")
    func exclusiveExportKeepsOccupiedDestination() throws {
        let destination = try exportedBackup(of: .empty)
        let original = try Data(contentsOf: destination)
        let container = try makeBackupContainer(with: makeBackupSnapshot())

        #expect(throws: StoredZipError.destinationExists) {
            try WorkspaceBackupExporter(container: container).export(to: destination, metadata: .testing, replacingExistingFile: false)
        }
        #expect(try Data(contentsOf: destination) == original)
    }

    @Test("forged attachment sizes are rejected without overflowing")
    func forgedAttachmentSizesAreRejected() throws {
        let cases: [([Int64], WorkspaceBackupError)] = [
            ([Int64.max, 1], .backupTooLarge),
            ([Int64.max, Int64.max], .backupTooLarge),
            ([-1, 2], .invalidContent),
        ]
        for (sizes, expected) in cases {
            let first = AttachmentValue(id: backupID(110), fileName: "a.bin", mediaType: "application/octet-stream", byteCount: 1, checksum: "", data: Data([1]), createdAt: .distantPast, modifiedAt: .distantPast, projectID: nil, taskID: nil, noteID: nil)
            let second = AttachmentValue(id: backupID(111), fileName: "b.bin", mediaType: "application/octet-stream", byteCount: 1, checksum: "", data: Data([2]), createdAt: .distantPast, modifiedAt: .distantPast, projectID: nil, taskID: nil, noteID: nil)
            let url = try exportedBackup(of: WorkspaceSnapshot.empty.adding(attachment: first).adding(attachment: second))
            let tampered = try rewriteArchive(url, editingData: { object in
                var attachments = try #require(object["attachments"] as? [[String: Any]])
                for index in attachments.indices {
                    attachments[index]["byteCount"] = NSNumber(value: sizes[index])
                }
                object["attachments"] = attachments
            })
            #expect(throws: expected) {
                try WorkspaceBackupReader.read(from: tampered)
            }
        }
    }

    @Test("retention keeps exactly three safety backups even when timestamps tie")
    func retentionKeepsExactlyThreeWithFrozenClock() throws {
        let backupURL = try exportedBackup()
        let container = try makeBackupContainer(with: .empty)
        let directory = temporaryDirectory()
        let frozen = Date(timeIntervalSince1970: 3_000_000)
        let restorer = WorkspaceRestorer(container: container, availability: DynamicBoardMutationAvailability(), safetyBackupDirectory: directory, now: { frozen })

        var latest: URL?
        for _ in 0..<5 {
            latest = try restorer.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: .testing)
        }

        let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(remaining.count == 3)
        #expect(remaining.contains(try #require(latest).lastPathComponent))
    }
}

// MARK: - Fixtures

private struct RestoreTestError: Error {}

private extension WorkspaceBackupMetadata {
    static let testing = WorkspaceBackupMetadata(appVersion: "1.0 (7)", profileKind: .apple, exportedAt: Date(timeIntervalSince1970: 1_700_000_000))
}

private extension StoredZipLimits {
    static let backupTesting = StoredZipLimits(maximumEntryCount: 100, maximumEntrySize: 1 << 26)
}

private extension WorkspaceSnapshot {
    static let empty = WorkspaceSnapshot(projects: [], boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: [])

    func adding(project: ProjectValue) -> WorkspaceSnapshot {
        WorkspaceSnapshot(projects: projects + [project], boardColumns: boardColumns, tasks: tasks, subtasks: subtasks, tags: tags, taskTags: taskTags, noteTags: noteTags, notes: notes, calendarEvents: calendarEvents, attachments: attachments)
    }

    func adding(task: WorkspaceTaskValue) -> WorkspaceSnapshot {
        WorkspaceSnapshot(projects: projects, boardColumns: boardColumns, tasks: tasks + [task], subtasks: subtasks, tags: tags, taskTags: taskTags, noteTags: noteTags, notes: notes, calendarEvents: calendarEvents, attachments: attachments)
    }

    func adding(attachment: AttachmentValue) -> WorkspaceSnapshot {
        WorkspaceSnapshot(projects: projects, boardColumns: boardColumns, tasks: tasks, subtasks: subtasks, tags: tags, taskTags: taskTags, noteTags: noteTags, notes: notes, calendarEvents: calendarEvents, attachments: attachments + [attachment])
    }

    func removingAttachmentData() -> WorkspaceSnapshot {
        WorkspaceSnapshot(projects: projects, boardColumns: boardColumns, tasks: tasks, subtasks: subtasks, tags: tags, taskTags: taskTags, noteTags: noteTags, notes: notes, calendarEvents: calendarEvents, attachments: attachments.map {
            AttachmentValue(id: $0.id, fileName: $0.fileName, mediaType: $0.mediaType, byteCount: $0.byteCount, checksum: $0.checksum, data: nil, createdAt: $0.createdAt, modifiedAt: $0.modifiedAt, projectID: $0.projectID, taskID: $0.taskID, noteID: $0.noteID)
        })
    }
}

@MainActor private func makeBackupContainer(with snapshot: WorkspaceSnapshot) throws -> ModelContainer {
    let container = try WorkspaceStoreFactory(locations: .init(rootDirectory: FileManager.default.temporaryDirectory)).makeInMemoryContainer()
    try WorkspaceSnapshotWriter(container: container).writeToEmptyWorkspace(snapshot)
    return container
}

@MainActor private func makePersistentBackupContainer(at storeURL: URL) throws -> ModelContainer {
    try WorkspaceStoreFactory(locations: .init(rootDirectory: storeURL.deletingLastPathComponent())).makeTemporaryPersistentContainer(at: storeURL)
}

@MainActor private func makeRestorer(container: ModelContainer, directory: URL = temporaryDirectory()) -> WorkspaceRestorer {
    WorkspaceRestorer(container: container, availability: DynamicBoardMutationAvailability(), safetyBackupDirectory: directory)
}

@MainActor private func exportedBackup(of snapshot: WorkspaceSnapshot = makeBackupSnapshot()) throws -> URL {
    let url = backupURL()
    try WorkspaceBackupExporter(container: makeBackupContainer(with: snapshot)).export(to: url, metadata: .testing)
    return url
}

private func backupURL() -> URL {
    temporaryDirectory().appendingPathComponent("Backup.zip")
}

private func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("WorkspaceBackupTests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Copies an archive entry by entry; the transform may change or drop entries.
private func rewriteArchive(
    _ url: URL,
    adding extra: [(String, Data)] = [],
    transform: (String, Data) throws -> Data? = { $1 }
) throws -> URL {
    let reader = try StoredZipReader(url: url, limits: .backupTesting)
    let output = backupURL()
    let writer = try StoredZipWriter(url: output)
    for entry in reader.entries {
        if let data = try transform(entry.name, reader.data(for: entry)) {
            try writer.add(name: entry.name, data: data)
        }
    }
    for (name, data) in extra {
        try writer.add(name: name, data: data)
    }
    try writer.finish()
    return output
}

/// Replaces data.json with an encoding of `snapshot` and fixes the manifest checksum,
/// so only the content validation can reject the archive.
private func rewriteArchive(_ url: URL, replacingDataWith snapshot: WorkspaceSnapshot) throws -> URL {
    let payload = try WorkspaceBackupCoding.encodeData(snapshot)
    return try rewriteArchive(url) { name, data in
        switch name {
        case "data.json":
            return payload
        case "manifest.json":
            var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            object["dataSHA256"] = WorkspaceBackupCoding.sha256(payload)
            var counts = try #require(object["counts"] as? [String: Any])
            counts["tasks"] = snapshot.tasks.count
            object["counts"] = counts
            return try JSONSerialization.data(withJSONObject: object)
        default:
            return data
        }
    }
}

/// Edits data.json as JSON and fixes the manifest checksum, so only content validation can reject it.
private func rewriteArchive(_ url: URL, editingData edit: (inout [String: Any]) throws -> Void) throws -> URL {
    let reader = try StoredZipReader(url: url, limits: .backupTesting)
    let dataEntry = try #require(reader.entries.first { $0.name == "data.json" })
    var object = try #require(try JSONSerialization.jsonObject(with: reader.data(for: dataEntry)) as? [String: Any])
    try edit(&object)
    let payload = try JSONSerialization.data(withJSONObject: object)
    return try rewriteArchive(url) { name, data in
        switch name {
        case "data.json":
            return payload
        case "manifest.json":
            var manifest = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            manifest["dataSHA256"] = WorkspaceBackupCoding.sha256(payload)
            return try JSONSerialization.data(withJSONObject: manifest)
        default:
            return data
        }
    }
}

private func makeBackupSnapshot() -> WorkspaceSnapshot {
    let created = Date(timeIntervalSince1970: 100.25)
    let modified = Date(timeIntervalSince1970: 200.5)
    let project = ProjectValue(id: backupID(2), title: "Alpha", details: "A", sortOrder: 20, isArchived: true, createdAt: created, modifiedAt: modified)
    let column = BoardColumnValue(id: backupID(3), title: "Erledigt", sortOrder: 8, createdAt: created, modifiedAt: modified, projectID: project.id, role: .completion)
    let task = WorkspaceTaskValue(id: backupID(4), title: "Aufgabe", details: "Details", priority: .high, dueAt: modified, completedAt: created, sortOrder: 7, createdAt: created, modifiedAt: modified, projectID: project.id, columnID: column.id)
    let subtask = SubtaskValue(id: backupID(5), title: "Teilaufgabe", isCompleted: true, sortOrder: 6, createdAt: created, modifiedAt: modified, taskID: task.id)
    let tag = TagValue(id: backupID(6), name: "Dringend", colorValue: "#123456", createdAt: created, modifiedAt: modified)
    let taskTag = TaskTagValue(id: backupID(7), createdAt: created, modifiedAt: modified, taskID: task.id, tagID: tag.id)
    let note = NoteValue(id: backupID(8), title: "Notiz", markdown: "# Inhalt\n**fett**", createdAt: created, modifiedAt: modified, projectID: project.id)
    let noteTag = NoteTagValue(id: backupID(19), createdAt: created, modifiedAt: modified, noteID: note.id, tagID: tag.id)
    let event = CalendarEventValue(id: backupID(9), title: "Termin", details: "Raum", startsAt: created, endsAt: modified, isAllDay: true, recurrenceValue: "weekly", createdAt: created, modifiedAt: modified, projectID: project.id)
    let pdf = AttachmentValue(id: backupID(10), fileName: "Beleg.PDF", mediaType: "application/pdf", byteCount: 3, checksum: "abc", data: Data([1, 2, 3]), createdAt: created, modifiedAt: modified, projectID: nil, taskID: task.id, noteID: nil)
    let empty = AttachmentValue(id: backupID(17), fileName: "Leer.txt", mediaType: "text/plain", byteCount: 0, checksum: "", data: nil, createdAt: modified, modifiedAt: modified, projectID: nil, taskID: nil, noteID: note.id)
    let noExtension = AttachmentValue(id: backupID(18), fileName: "README", mediaType: "text/plain", byteCount: 2, checksum: "", data: Data("hi".utf8), createdAt: modified, modifiedAt: modified, projectID: nil, taskID: nil, noteID: note.id)
    return WorkspaceSnapshot(projects: [project], boardColumns: [column], tasks: [task], subtasks: [subtask], tags: [tag], taskTags: [taskTag], noteTags: [noteTag], notes: [note], calendarEvents: [event], attachments: [pdf, empty, noExtension])
}

private func backupID(_ value: UInt8) -> UUID {
    UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, value))
}
