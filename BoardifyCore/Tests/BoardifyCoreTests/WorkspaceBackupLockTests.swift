import Foundation
import os
import SwiftData
import Testing
@testable import BoardifyCore

/// The backup lock: export and restore run off the main actor, so the workspace must stay
/// unchanged and active by an explicit lock, not because the app stands still.
@MainActor
struct WorkspaceBackupLockTests {
    @Test("a profile refresh cannot unlock a workspace while a backup step runs")
    func profileRefreshKeepsBackupLock() {
        let availability = DynamicBoardMutationAvailability()

        #expect(availability.beginBackup())
        availability.current = .writable

        #expect(availability.availability() == .backupInProgress)
        #expect(availability.beginBackup() == false)

        availability.endBackup()
        #expect(availability.availability() == .writable)
    }

    @Test("a workspace that is not writable gives no lock for a restore")
    func restoreLockNeedsWritableWorkspace() {
        for state in [BoardMutationAvailability.readOnly, .transferInProgress] {
            let availability = DynamicBoardMutationAvailability(current: state)

            #expect(availability.beginBackup() == false)
            #expect(availability.availability() == state)
        }
    }

    @Test("an export locks a read-only workspace too, and it stays locked when the profile becomes writable meanwhile")
    func exportLocksReadOnlyWorkspace() throws {
        let harness = try BoardSessionTestHarness(initialKind: .cloud)
        harness.session.boardMutationAvailability.current = .readOnly

        #expect(harness.session.beginBackup(requiringWritable: false))
        harness.session.boardMutationAvailability.current = .writable

        #expect(throws: BoardRepositoryError.backupInProgress) {
            try harness.createProject(title: "Dazwischen")
        }
        #expect(throws: ProfileSessionError.backupInProgress) {
            try harness.session.activateLocalWorkspace()
        }
        #expect(harness.session.beginBackup() == false)
    }

    @Test("no backup step starts while a transfer runs")
    func transferRefusesBackupSteps() async throws {
        let fixture = try LockFixture()
        fixture.harness.session.boardMutationAvailability.current = .transferInProgress

        #expect(fixture.harness.session.beginBackup(requiringWritable: false) == false)
        #expect(await fixture.model.prepareExport() == nil)

        #expect(fixture.model.lastIssue == .backup(.workspaceNotWritable(.transferInProgress)))
        #expect(fixture.model.phase == .idle)
        #expect(fixture.harness.session.isBackupRunning == false)
    }

    @Test("a change by another writer of the store after the safety backup is not replaced unseen")
    func changeAfterSafetyBackupStopsRestore() async throws {
        let fixture = try LockFixture { container, availability, directory in
            WorkspaceRestorer(container: container, availability: availability, safetyBackupDirectory: directory, now: Date.init) { context, block in
                // An iCloud import does not ask for the lock: it writes through its own context.
                let other = ModelContext(container)
                other.insert(Project(title: "Vom anderen Gerät"))
                try other.save()
                try context.transaction(block: block)
            }
        }
        _ = try fixture.harness.createProject(title: "Vorher")
        await fixture.model.prepareRestore(from: try fixture.backup(projects: ["Backup"]))

        await fixture.model.confirmRestore()

        // Nothing was replaced; the user sees the changed workspace and decides again.
        guard case let .confirmingRestore(preview) = fixture.model.phase else {
            Issue.record("restore ended in \(fixture.model.phase)")
            return
        }
        #expect(preview.wasRefreshed)
        #expect(preview.current.projects == 2)
        #expect(try fixture.harness.session.repositories.snapshots.read().projects.map(\.title).sorted() == ["Vom anderen Gerät", "Vorher"])
        #expect(fixture.harness.session.isBackupRunning == false)
        #expect(try WorkspaceSafetyBackups.backupFiles(for: .local, root: fixture.safetyRoot).isEmpty)
    }

    @Test("a commit by another writer after the check, inside the replacement: a new entry survives and the restore is reported as unconfirmed")
    func commitDuringReplacementIsKeptAndReported() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("BackupRace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        // A file-backed store, as two contexts of the app share it.
        let container = try WorkspaceStoreFactory(locations: .init(rootDirectory: directory))
            .makeTemporaryPersistentContainer(at: directory.appendingPathComponent("Race.store"))
        let seed = ModelContext(container)
        seed.insert(Project(title: "Vorher"))
        try seed.save()
        let approved = try WorkspaceSnapshotRepository(container: container).read(includingAttachmentData: false)
        let source = try BoardSessionTestHarness()
        _ = try source.createProject(title: "Backup")
        let replacement = try source.session.repositories.snapshots.read()
        let writer = WorkspaceSnapshotWriter(container: container, transactionRunner: { context, block in
            try context.transaction {
                try block()
                // The check and the deletions are done, the save is not: the gap no lock closes.
                let other = ModelContext(container)
                other.insert(Project(title: "Vom anderen Gerät"))
                try other.save()
            }
        })

        #expect(throws: WorkspaceSnapshotReplaceError.self) {
            try writer.replaceWorkspace(with: replacement, expecting: approved)
        }

        let titles = try WorkspaceSnapshotRepository(container: container).read(includingAttachmentData: false).projects.map(\.title).sorted()
        #expect(titles == ["Backup", "Vom anderen Gerät"])
    }

    @Test("while one window restores, another window's backup steps are refused")
    func secondModelWaitsForRestore() async throws {
        let entered = OSAllocatedUnfairLock(initialState: false)
        let release = DispatchSemaphore(value: 0)
        let fixture = try LockFixture { container, availability, directory in
            WorkspaceRestorer(container: container, availability: availability, safetyBackupDirectory: directory, now: Date.init) { context, block in
                entered.withLock { $0 = true }
                release.wait()
                try context.transaction(block: block)
            }
        }
        let backup = try fixture.backup(projects: ["Backup"])
        let other = WorkspaceBackupModel(
            session: fixture.harness.session,
            appVersion: "1.0",
            stagingRoot: fixture.directory.appendingPathComponent("Staging-2", isDirectory: true),
            safetyBackupRoot: fixture.safetyRoot
        )
        await fixture.model.prepareRestore(from: backup)
        let restore = Task { await fixture.model.confirmRestore() }
        while entered.withLock({ $0 }) == false {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(await other.prepareExport() == nil)
        #expect(other.lastIssue == .backup(.workspaceNotWritable(.backupInProgress)))
        await other.prepareRestore(from: backup)
        #expect(other.lastIssue == .backup(.workspaceNotWritable(.backupInProgress)))
        #expect(other.restorePreview == nil)
        #expect(fixture.harness.session.isBackupRunning)

        release.signal()
        await restore.value
        #expect(fixture.harness.session.isBackupRunning == false)
    }

    @Test("no other workspace becomes active while a backup step runs")
    func profileSwitchWaitsForBackup() throws {
        let harness = try BoardSessionTestHarness(initialKind: .cloud)
        #expect(harness.session.beginBackup())

        #expect(throws: ProfileSessionError.backupInProgress) {
            try harness.session.activateLocalWorkspace()
        }
        #expect(harness.session.activeKind == .cloud)

        harness.session.endBackup()
        #expect(try harness.session.activateLocalWorkspace())
        #expect(harness.session.isBackupRunning == false)
    }

    @Test("during a restore the main actor is free and the workspace is locked until it is done")
    func restoreRunsOffMainActorUnderLock() async throws {
        let entered = OSAllocatedUnfairLock(initialState: false)
        let release = DispatchSemaphore(value: 0)
        let fixture = try LockFixture(initialKind: .cloud) { container, availability, directory in
            WorkspaceRestorer(container: container, availability: availability, safetyBackupDirectory: directory, now: Date.init) { context, block in
                entered.withLock { $0 = true }
                release.wait()
                try context.transaction(block: block)
            }
        }
        _ = try fixture.harness.createProject(title: "Vorher")
        let session = fixture.harness.session
        await fixture.model.prepareRestore(from: try fixture.backup(projects: ["Backup"]))

        let restore = Task { await fixture.model.confirmRestore() }
        while entered.withLock({ $0 }) == false {
            try await Task.sleep(for: .milliseconds(5))
        }

        // The restore is in its transaction; this test still runs on the main actor.
        #expect(fixture.model.phase == .working(.restoring))
        #expect(session.isBackupRunning)
        session.boardMutationAvailability.current = .writable
        #expect(throws: BoardRepositoryError.backupInProgress) {
            try fixture.harness.createProject(title: "Dazwischen")
        }
        #expect(throws: ProfileSessionError.backupInProgress) {
            try session.activateLocalWorkspace()
        }
        #expect(await fixture.model.prepareExport() == nil)
        #expect(fixture.model.phase == .working(.restoring))

        release.signal()
        await restore.value

        guard case .restored = fixture.model.phase else {
            Issue.record("restore ended in \(fixture.model.phase)")
            return
        }
        #expect(session.isBackupRunning == false)
        #expect(session.boardMutationAvailability.availability() == .writable)
        #expect(try session.repositories.snapshots.read().projects.map(\.title) == ["Backup"])
        _ = try fixture.harness.createProject(title: "Danach")
    }

    @Test("a failed restore releases the lock and leaves the workspace as it was")
    func failedRestoreReleasesLock() async throws {
        let fixture = try LockFixture { container, availability, directory in
            WorkspaceRestorer(container: container, availability: availability, safetyBackupDirectory: directory, now: Date.init) { _, _ in
                throw LockTestError()
            }
        }
        _ = try fixture.harness.createProject(title: "Vorher")
        await fixture.model.prepareRestore(from: try fixture.backup(projects: ["Backup"]))

        await fixture.model.confirmRestore()

        #expect(fixture.model.lastIssue == .restoreFailed)
        #expect(fixture.harness.session.isBackupRunning == false)
        #expect(fixture.harness.session.boardMutationAvailability.availability() == .writable)
        #expect(try fixture.harness.session.repositories.snapshots.read().projects.map(\.title) == ["Vorher"])
    }

    @Test("an export releases the lock, and a read-only workspace can still be exported")
    func exportReleasesLock() async throws {
        let fixture = try LockFixture()
        _ = try fixture.harness.createProject(title: "Export")
        let session = fixture.harness.session

        let first = try #require(await fixture.model.prepareExport())
        #expect(session.isBackupRunning == false)
        #expect(session.boardMutationAvailability.availability() == .writable)
        #expect(try WorkspaceBackupReader.read(from: first).summary.projects == 1)
        fixture.model.finishExport(.saved)

        session.boardMutationAvailability.current = .readOnly
        let second = try #require(await fixture.model.prepareExport())
        #expect(try WorkspaceBackupReader.read(from: second).summary.projects == 1)
        #expect(session.boardMutationAvailability.availability() == .readOnly)
    }

    @Test("an export does not start while another backup step holds the lock")
    func exportWaitsForOtherStep() async throws {
        let fixture = try LockFixture()
        #expect(fixture.harness.session.beginBackup())

        #expect(await fixture.model.prepareExport() == nil)

        #expect(fixture.model.lastIssue == .backup(.workspaceNotWritable(.backupInProgress)))
        #expect(fixture.model.phase == .idle)
        #expect(fixture.harness.session.isBackupRunning)
    }
}

private struct LockTestError: Error {}

@MainActor
private struct LockFixture {
    let harness: BoardSessionTestHarness
    let model: WorkspaceBackupModel
    let directory: URL
    let safetyRoot: URL

    init(
        initialKind: WorkspaceStoreKind = .local,
        makeRestorer: @escaping @Sendable (ModelContainer, DynamicBoardMutationAvailability, URL) -> WorkspaceRestorer = { container, availability, directory in
            WorkspaceRestorer(container: container, availability: availability, safetyBackupDirectory: directory)
        }
    ) throws {
        harness = try BoardSessionTestHarness(initialKind: initialKind)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("BackupLock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        safetyRoot = directory.appendingPathComponent("Safety", isDirectory: true)
        model = WorkspaceBackupModel(
            session: harness.session,
            appVersion: "1.0",
            stagingRoot: directory.appendingPathComponent("Staging", isDirectory: true),
            safetyBackupRoot: safetyRoot,
            calendar: BoardTestCalendar.berlin,
            now: Date.init,
            makeRestorer: makeRestorer
        )
    }

    func backup(projects: [String]) throws -> URL {
        let source = try BoardSessionTestHarness()
        for title in projects {
            _ = try source.createProject(title: title)
        }
        let url = directory.appendingPathComponent("Quelle-\(UUID().uuidString).zip")
        try WorkspaceBackupExporter(container: source.board.container)
            .export(to: url, metadata: WorkspaceBackupMetadata(appVersion: "1.0", profileKind: .local, exportedAt: .distantPast))
        return url
    }
}
