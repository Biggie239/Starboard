import Foundation
import SwiftData
import Testing
@testable import BoardifyCore

@MainActor
struct WorkspaceBackupModelTests {
    @Test("an export is staged privately with the current content and removed once the save dialog is done")
    func exportIsStagedAndCleaned() async throws {
        let fixture = try BackupModelFixture()
        try fixture.addProject("Aus dem Export")

        let url = try #require(await fixture.model.prepareExport())

        #expect(fixture.model.phase == .exportReady(url))
        #expect(url.lastPathComponent == "Starboard-Backup-2026-09-23.zip")
        #expect(url.path.hasPrefix(fixture.stagingRoot.path))
        #expect(try WorkspaceBackupReader.read(from: url).summary.projects == 1)
        let fileMode = try FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path)[.posixPermissions] as? Int
        #expect(fileMode == 0o700)

        fixture.model.finishExport(.saved)

        #expect(fixture.model.phase == .exported)
        #expect(FileManager.default.fileExists(atPath: url.path) == false)
    }

    @Test("a cancelled or failed save removes the staged file and says what happened")
    func cancelledOrFailedExport() async throws {
        let fixture = try BackupModelFixture()

        let cancelled = try #require(await fixture.model.prepareExport())
        fixture.model.finishExport(.cancelled)
        #expect(fixture.model.phase == .idle)
        #expect(fixture.model.lastIssue == nil)
        #expect(FileManager.default.fileExists(atPath: cancelled.path) == false)

        let failed = try #require(await fixture.model.prepareExport())
        fixture.model.finishExport(.failed)
        #expect(fixture.model.phase == .idle)
        #expect(fixture.model.lastIssue == .saveFailed)
        #expect(FileManager.default.fileExists(atPath: failed.path) == false)
    }

    @Test("an export with attachment bytes still in iCloud is refused with the file's name")
    func exportWithMissingBytes() async throws {
        let fixture = try BackupModelFixture()
        let project = try fixture.addProject("Projekt")
        let task = try fixture.harness.board.createTask(projectID: project.project.id, columnID: project.columns[0].id, title: "A", details: nil, priority: .none, dueOn: nil)
        let attachment = try fixture.harness.board.addAttachment(to: .task(task.id), fileName: "fehlt.pdf", mediaType: "application/pdf", data: Data("abc".utf8))
        let context = ModelContext(fixture.harness.board.container)
        let id = attachment.id
        let stored = try #require(try context.fetch(FetchDescriptor<BoardifyCore.Attachment>(predicate: #Predicate { $0.id == id })).first)
        stored.data = nil
        try context.save()

        #expect(await fixture.model.prepareExport() == nil)
        #expect(fixture.model.lastIssue == .backup(.attachmentDataUnavailable("fehlt.pdf")))
        #expect(fixture.model.phase == .idle)
        #expect(try stagedFiles(in: fixture.stagingRoot).isEmpty)
    }

    @Test("a valid backup is checked and summarized without touching the workspace")
    func restorePreview() async throws {
        let fixture = try BackupModelFixture()
        try fixture.addProject("Heute")
        let backup = try exportedBackup(projects: ["Eins", "Zwei"], in: fixture)

        await fixture.model.prepareRestore(from: backup)

        guard case .confirmingRestore(let preview) = fixture.model.phase else {
            Issue.record("Expected a restore preview, got \(fixture.model.phase)")
            return
        }
        #expect(preview.current.projects == 1)
        #expect(preview.backup.projects == 2)
        #expect(preview.replacesAppleWorkspace == false)
        #expect(preview.sourceProfileKind == .local)
        #expect(try fixture.projectTitles() == ["Heute"])
    }

    @Test("confirming replaces the workspace, keeps a safety backup and cleans the staged copy")
    func confirmRestore() async throws {
        let fixture = try BackupModelFixture()
        try fixture.addProject("Vorher")
        let backup = try exportedBackup(projects: ["Nachher"], in: fixture)
        await fixture.model.prepareRestore(from: backup)

        await fixture.model.confirmRestore()

        guard case .restored(let safetyBackup) = fixture.model.phase else {
            Issue.record("Expected a finished restore, got \(fixture.model.phase)")
            return
        }
        #expect(try fixture.projectTitles() == ["Nachher"])
        #expect(safetyBackup.deletingLastPathComponent().lastPathComponent == "local")
        #expect(safetyBackup.path.hasPrefix(fixture.safetyRoot.path))
        #expect(try WorkspaceBackupReader.read(from: safetyBackup).snapshot.projects.map(\.title) == ["Vorher"])
        #expect(try stagedFiles(in: fixture.stagingRoot).isEmpty)
        #expect(fixture.model.restoreRevision == 1)
        #expect(FileManager.default.fileExists(atPath: backup.path))
    }

    @Test("a finished restore reports a rebuild of the active workspace")
    func finishedRestoreReportsRebuild() async throws {
        let fixture = try BackupModelFixture()
        try fixture.addProject("Vorher")
        let backup = try exportedBackup(projects: ["Nachher"], in: fixture)
        await fixture.model.prepareRestore(from: backup)
        let feed = fixture.harness.session.changeFeed

        await fixture.model.confirmRestore()

        #expect(feed.lastEvent == WorkspaceChangeEvent(
            scope: fixture.harness.session.activeScope,
            kind: .rebuilt,
            source: .app
        ))
    }

    @Test("cancelling a checked restore leaves everything as it was")
    func cancelRestore() async throws {
        let fixture = try BackupModelFixture()
        try fixture.addProject("Bleibt")
        let backup = try exportedBackup(projects: ["Kommt nicht"], in: fixture)
        await fixture.model.prepareRestore(from: backup)

        fixture.model.cancelRestore()

        #expect(fixture.model.phase == .idle)
        #expect(try fixture.projectTitles() == ["Bleibt"])
        #expect(try stagedFiles(in: fixture.stagingRoot).isEmpty)
        #expect(FileManager.default.fileExists(atPath: fixture.safetyRoot.path) == false)
    }

    @Test("a file that is not a Boardify backup is refused before anything is written")
    func foreignFileIsRefused() async throws {
        let fixture = try BackupModelFixture()
        try fixture.addProject("Bleibt")
        let file = fixture.directory.appendingPathComponent("Fremd.zip")
        try Data("kein Archiv".utf8).write(to: file)

        await fixture.model.prepareRestore(from: file)

        #expect(fixture.model.lastIssue == .backup(.notABoardifyBackup))
        #expect(fixture.model.phase == .idle)
        #expect(try fixture.projectTitles() == ["Bleibt"])
        #expect(try stagedFiles(in: fixture.stagingRoot).isEmpty)
    }

    @Test("a file the system could not hand over is reported as unavailable")
    @MainActor
    func unreadablePickIsReported() throws {
        let fixture = try BackupModelFixture()

        fixture.model.reportUnreadableFile()

        #expect(fixture.model.lastIssue == .fileUnavailable)
    }

    @Test("a file that cannot be read is reported as unavailable")
    func missingFile() async throws {
        let fixture = try BackupModelFixture()

        await fixture.model.prepareRestore(from: fixture.directory.appendingPathComponent("weg.zip"))

        #expect(fixture.model.lastIssue == .fileUnavailable)
        #expect(fixture.model.phase == .idle)
    }

    @Test("a read-only or transferring workspace refuses a restore before the file is read")
    func restoreNeedsWritableWorkspace() async throws {
        let fixture = try BackupModelFixture()
        let backup = try exportedBackup(projects: ["X"], in: fixture)
        for state in [BoardMutationAvailability.readOnly, .transferInProgress] {
            fixture.harness.session.boardMutationAvailability.current = state

            await fixture.model.prepareRestore(from: backup)

            #expect(fixture.model.lastIssue == .backup(.workspaceNotWritable(state)))
            #expect(fixture.model.phase == .idle)
        }
    }

    @Test("a profile switch between check and confirmation cancels the restore")
    func profileSwitchCancelsRestore() async throws {
        let fixture = try BackupModelFixture(initialKind: .cloud)
        try fixture.addProject("Apple")
        let backup = try exportedBackup(projects: ["Backup"], in: fixture)
        await fixture.model.prepareRestore(from: backup)
        guard case .confirmingRestore(let preview) = fixture.model.phase else {
            Issue.record("Expected a restore preview, got \(fixture.model.phase)")
            return
        }
        #expect(preview.replacesAppleWorkspace)

        try fixture.harness.session.activateLocalWorkspace()
        await fixture.model.confirmRestore()

        #expect(fixture.model.lastIssue == .profileChanged)
        #expect(fixture.model.phase == .idle)
        #expect(try fixture.projectTitles().isEmpty)
        #expect(try stagedFiles(in: fixture.stagingRoot).isEmpty)
    }

    @Test("a restore in the Apple profile keeps its safety backup apart from the local ones")
    func appleSafetyBackupFolder() async throws {
        let fixture = try BackupModelFixture(initialKind: .cloud)
        let backup = try exportedBackup(projects: ["Backup"], in: fixture)
        await fixture.model.prepareRestore(from: backup)

        await fixture.model.confirmRestore()

        guard case .restored(let safetyBackup) = fixture.model.phase else {
            Issue.record("Expected a finished restore, got \(fixture.model.phase)")
            return
        }
        #expect(safetyBackup.deletingLastPathComponent().lastPathComponent == "apple")
        #expect(try WorkspaceBackupReader.read(from: safetyBackup).manifest.sourceProfileKind == .apple)
    }

    @Test("the suggested file name carries the local date")
    func defaultFileName() {
        // Half past midnight in Berlin is still the previous day in UTC.
        let date = BoardTestCalendar.date(BoardTestCalendar.berlin, 2026, 1, 2, hour: 0, minute: 30)
        #expect(WorkspaceBackupModel.fileName(for: date, calendar: BoardTestCalendar.berlin) == "Starboard-Backup-2026-01-02.zip")
    }
}

@MainActor
private struct BackupModelFixture {
    let harness: BoardSessionTestHarness
    let model: WorkspaceBackupModel
    let directory: URL
    let stagingRoot: URL
    let safetyRoot: URL

    init(initialKind: WorkspaceStoreKind = .local) throws {
        harness = try BoardSessionTestHarness(initialKind: initialKind)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("BackupModel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        stagingRoot = directory.appendingPathComponent("Staging", isDirectory: true)
        safetyRoot = directory.appendingPathComponent("Safety", isDirectory: true)
        let now = BoardTestCalendar.date(BoardTestCalendar.berlin, 2026, 9, 23, hour: 12)
        model = WorkspaceBackupModel(
            session: harness.session,
            appVersion: "1.0",
            stagingRoot: stagingRoot,
            safetyBackupRoot: safetyRoot,
            calendar: BoardTestCalendar.berlin,
            now: { now }
        )
    }

    @discardableResult
    func addProject(_ title: String) throws -> BoardGraphValue {
        try harness.createProject(title: title)
    }

    func projectTitles() throws -> [String] {
        try harness.session.repositories.snapshots.read().projects.map(\.title).sorted()
    }
}

/// A backup of a separate workspace holding `projects`, written outside the fixture's staging area.
@MainActor
private func exportedBackup(projects: [String], in fixture: BackupModelFixture) throws -> URL {
    let source = try BoardSessionTestHarness()
    for title in projects {
        _ = try source.createProject(title: title)
    }
    let url = fixture.directory.appendingPathComponent("Quelle-\(UUID().uuidString).zip")
    try WorkspaceBackupExporter(container: source.board.container)
        .export(to: url, metadata: WorkspaceBackupMetadata(appVersion: "1.0", profileKind: .local, exportedAt: .distantPast))
    return url
}

private func stagedFiles(in root: URL) throws -> [String] {
    guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
        return []
    }
    return enumerator.compactMap { $0 as? URL }
        .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        .map(\.lastPathComponent)
}

@MainActor
struct WorkspaceBackupSafetyTests {
    @Test("a workspace edited after the check is not replaced; the preview is refreshed instead")
    func editAfterCheckStopsRestore() async throws {
        let fixture = try BackupModelFixture()
        try fixture.addProject("Vorher")
        let backup = try exportedBackup(projects: ["Backup"], in: fixture)
        await fixture.model.prepareRestore(from: backup)

        // Another window of the same profile adds a project while the sheet is open.
        try fixture.addProject("Neu aus anderem Fenster")
        await fixture.model.confirmRestore()

        guard case .confirmingRestore(let preview) = fixture.model.phase else {
            Issue.record("Expected a refreshed preview, got \(fixture.model.phase)")
            return
        }
        #expect(preview.wasRefreshed)
        #expect(preview.current.projects == 2)
        #expect(try fixture.projectTitles() == ["Neu aus anderem Fenster", "Vorher"])
        #expect(FileManager.default.fileExists(atPath: fixture.safetyRoot.path) == false)

        await fixture.model.confirmRestore()

        #expect(try fixture.projectTitles() == ["Backup"])
    }

    @Test("a replacement saved but not readable afterwards is reported as changed, with the safety backup")
    func unverifiedRestoreIsNotCalledUnchanged() async throws {
        struct ReadFailure: Error {}
        let harness = try BoardSessionTestHarness()
        _ = try harness.createProject(title: "Vorher")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("BackupSafety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let model = WorkspaceBackupModel(
            session: harness.session,
            appVersion: "1.0",
            stagingRoot: directory.appendingPathComponent("Staging", isDirectory: true),
            safetyBackupRoot: directory.appendingPathComponent("Safety", isDirectory: true),
            calendar: BoardTestCalendar.berlin,
            now: Date.init
        ) { container, availability, safetyDirectory in
            WorkspaceRestorer(
                container: container,
                availability: availability,
                safetyBackupDirectory: safetyDirectory,
                now: Date.init,
                transactionRunner: { context, block in try context.transaction(block: block) },
                replacementReader: { _ in throw ReadFailure() }
            )
        }
        let source = try BoardSessionTestHarness()
        _ = try source.createProject(title: "Backup")
        let backupURL = directory.appendingPathComponent("Quelle.zip")
        try WorkspaceBackupExporter(container: source.board.container)
            .export(to: backupURL, metadata: WorkspaceBackupMetadata(appVersion: "1.0", profileKind: .local, exportedAt: .distantPast))
        await model.prepareRestore(from: backupURL)

        await model.confirmRestore()

        guard case .restoredUnverified(let safetyBackup) = model.phase else {
            Issue.record("Expected an unverified restore, got \(model.phase)")
            return
        }
        #expect(model.lastIssue == nil)
        #expect(model.restoreRevision == 1)
        #expect(harness.session.changeFeed.lastEvent?.kind == .rebuilt)
        #expect(try harness.session.repositories.snapshots.read().projects.map(\.title) == ["Backup"])
        #expect(try WorkspaceBackupReader.read(from: safetyBackup).snapshot.projects.map(\.title) == ["Vorher"])
    }

    @Test("a profile switch during the confirmation's suspension replaces nothing in either profile")
    func profileSwitchDuringSuspension() async throws {
        let harness = try BoardSessionTestHarness(initialKind: .cloud)
        _ = try harness.createProject(title: "Apple")
        let appleRepositories = harness.session.repositories
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("BackupSuspension-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safetyRoot = directory.appendingPathComponent("Safety", isDirectory: true)
        let session = harness.session
        let model = WorkspaceBackupModel(
            session: session,
            appVersion: "1.0",
            stagingRoot: directory.appendingPathComponent("Staging", isDirectory: true),
            safetyBackupRoot: safetyRoot,
            calendar: BoardTestCalendar.berlin,
            now: Date.init,
            // Another window signs out exactly while the confirmation is suspended.
            suspend: { activity in
                if activity == .restoring {
                    _ = try? session.activateLocalWorkspace()
                }
            }
        ) { container, availability, safetyDirectory in
            WorkspaceRestorer(container: container, availability: availability, safetyBackupDirectory: safetyDirectory)
        }
        let source = try BoardSessionTestHarness()
        _ = try source.createProject(title: "Backup")
        let backupURL = directory.appendingPathComponent("Quelle.zip")
        try WorkspaceBackupExporter(container: source.board.container)
            .export(to: backupURL, metadata: WorkspaceBackupMetadata(appVersion: "1.0", profileKind: .local, exportedAt: .distantPast))
        await model.prepareRestore(from: backupURL)

        await model.confirmRestore()

        #expect(session.activeKind == .local)
        #expect(model.lastIssue == .profileChanged)
        #expect(model.phase == .idle)
        #expect(model.restorePreview == nil)
        #expect(try appleRepositories.snapshots.read().projects.map(\.title) == ["Apple"])
        // The local workspace the session switched to is still the fresh, empty one.
        #expect(WorkspaceContentSummary(snapshot: try session.repositories.snapshots.read()).isEmpty)
        #expect(FileManager.default.fileExists(atPath: safetyRoot.path) == false)
    }

    @Test("a profile switch during the export or check suspension stops the step without touching the other profile")
    func profileSwitchDuringExportOrCheck() async throws {
        for switchedActivity in [WorkspaceBackupActivity.exporting, .checking] {
            let harness = try BoardSessionTestHarness(initialKind: .cloud)
            _ = try harness.createProject(title: "Apple")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("BackupContext-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let stagingRoot = directory.appendingPathComponent("Staging", isDirectory: true)
            let session = harness.session
            let model = WorkspaceBackupModel(
                session: session,
                appVersion: "1.0",
                stagingRoot: stagingRoot,
                safetyBackupRoot: directory.appendingPathComponent("Safety", isDirectory: true),
                calendar: BoardTestCalendar.berlin,
                now: Date.init,
                suspend: { activity in
                    if activity == switchedActivity {
                        _ = try? session.activateLocalWorkspace()
                    }
                }
            ) { container, availability, safetyDirectory in
                WorkspaceRestorer(container: container, availability: availability, safetyBackupDirectory: safetyDirectory)
            }

            switch switchedActivity {
            case .exporting:
                #expect(await model.prepareExport() == nil)
            default:
                let source = try BoardSessionTestHarness()
                _ = try source.createProject(title: "Backup")
                let backupURL = directory.appendingPathComponent("Quelle.zip")
                try WorkspaceBackupExporter(container: source.board.container)
                    .export(to: backupURL, metadata: WorkspaceBackupMetadata(appVersion: "1.0", profileKind: .local, exportedAt: .distantPast))
                await model.prepareRestore(from: backupURL)
                #expect(model.restorePreview == nil)
            }

            #expect(session.activeKind == .local)
            #expect(model.lastIssue == .profileChanged)
            #expect(model.phase == .idle)
            #expect(try stagedFiles(in: stagingRoot).isEmpty)
        }
    }

    @Test("attachment bytes that differ after saving are reported as unverified, not as restored")
    func differingBytesAfterSaveAreUnverified() throws {
        let source = try BoardSessionTestHarness()
        let board = try source.createProject(title: "Backup")
        let task = try source.board.createTask(projectID: board.project.id, columnID: board.columns[0].id, title: "A", details: nil, priority: .none, dueOn: nil)
        try source.board.addAttachment(to: .task(task.id), fileName: "a.bin", mediaType: "application/octet-stream", data: Data([1, 2, 3]))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("BackupBytes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let backupURL = directory.appendingPathComponent("Quelle.zip")
        try WorkspaceBackupExporter(container: source.board.container)
            .export(to: backupURL, metadata: WorkspaceBackupMetadata(appVersion: "1.0", profileKind: .local, exportedAt: .distantPast))
        let target = try BoardSessionTestHarness()
        // The save writes different bytes than the backup holds, as a faulty store would.
        let restorer = WorkspaceRestorer(
            container: target.board.container,
            availability: DynamicBoardMutationAvailability(),
            safetyBackupDirectory: directory.appendingPathComponent("Safety", isDirectory: true),
            now: Date.init,
            transactionRunner: { context, block in
                try context.transaction {
                    try block()
                    for attachment in try context.fetch(FetchDescriptor<BoardifyCore.Attachment>()) {
                        attachment.data = Data([9, 9, 9])
                    }
                }
            }
        )

        do {
            try restorer.replace(with: WorkspaceBackupReader.read(from: backupURL), metadata: WorkspaceBackupMetadata(appVersion: "1.0", profileKind: .local, exportedAt: .distantPast))
            Issue.record("Expected an unverified restore")
        } catch WorkspaceBackupError.replacedButUnverified {
        } catch {
            Issue.record("Unexpected error \(error)")
        }
    }

    @Test("replacing a chosen file keeps the old bytes when the copy or the swap fails")
    func replacingCopyKeepsOldFileOnFailure() throws {
        struct SwapFailure: Error {}
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ReplacingCopy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("Boardify-Backup.zip")
        try Data("alt".utf8).write(to: destination)
        let source = directory.appendingPathComponent("neu.zip")
        try Data("neu".utf8).write(to: source)

        var candidate: URL?
        #expect(throws: SwapFailure.self) {
            try ReplacingFileCopy.copy(source, to: destination) { _, staged in
                candidate = staged
                throw SwapFailure()
            }
        }
        #expect(try Data(contentsOf: destination) == Data("alt".utf8))
        #expect(candidate.map { FileManager.default.fileExists(atPath: $0.path) } == false)

        #expect(throws: (any Error).self) {
            try ReplacingFileCopy.copy(directory.appendingPathComponent("fehlt.zip"), to: destination)
        }
        #expect(try Data(contentsOf: destination) == Data("alt".utf8))

        try ReplacingFileCopy.copy(source, to: destination)
        #expect(try Data(contentsOf: destination) == Data("neu".utf8))

        // A name of its own: "Neu.zip" next to "neu.zip" is the same file on the Mac's volume.
        let fresh = directory.appendingPathComponent("Frisch.zip")
        try ReplacingFileCopy.copy(source, to: fresh)
        #expect(try Data(contentsOf: fresh) == Data("neu".utf8))
    }
}
