import Foundation
import Observation
import OSLog
import SwiftData

/// What a restore would replace, shown before the user confirms.
public struct WorkspaceRestorePreview: Equatable, Sendable {
    public let current: WorkspaceContentSummary
    public let backup: WorkspaceContentSummary
    public let exportedAt: Date
    public let sourceProfileKind: WorkspaceBackupProfileKind
    /// The active workspace belongs to the Apple profile, so the restore reaches all its devices.
    public let replacesAppleWorkspace: Bool
    /// The workspace changed after the first check; these counts are the refreshed ones.
    public let wasRefreshed: Bool

    public init(
        current: WorkspaceContentSummary,
        backup: WorkspaceContentSummary,
        exportedAt: Date,
        sourceProfileKind: WorkspaceBackupProfileKind,
        replacesAppleWorkspace: Bool,
        wasRefreshed: Bool
    ) {
        self.current = current
        self.backup = backup
        self.exportedAt = exportedAt
        self.sourceProfileKind = sourceProfileKind
        self.replacesAppleWorkspace = replacesAppleWorkspace
        self.wasRefreshed = wasRefreshed
    }
}

/// A backup or restore step that did not work, as the profile surface reports it.
public enum WorkspaceBackupIssue: Error, Equatable, Sendable {
    case backup(WorkspaceBackupError)
    /// The chosen file could not be read, or the backup could not be written.
    case fileUnavailable
    /// The system could not save the exported file at the chosen place.
    case saveFailed
    /// The replace did not complete; the workspace is unchanged.
    case restoreFailed
    /// Another profile became active between check and confirmation; nothing was replaced.
    case profileChanged
}

public enum WorkspaceBackupActivity: Equatable, Sendable {
    case exporting
    case checking
    case restoring
}

public enum WorkspaceBackupPhase: Equatable, Sendable {
    case idle
    case working(WorkspaceBackupActivity)
    /// The backup is written to a private file; the system save dialog takes it from there.
    case exportReady(URL)
    case exported
    case confirmingRestore(WorkspaceRestorePreview)
    /// The workspace was replaced; `safetyBackup` holds the previous state.
    case restored(safetyBackup: URL)
    /// The replacement was saved but could not be confirmed; `safetyBackup` holds the previous state.
    case restoredUnverified(safetyBackup: URL)
}

/// Export and "replace" restore of the active workspace for the profile surface.
///
/// Files the user picks are copied into a private staging folder first, checked there
/// completely and only then offered for confirmation. Staged copies are removed as soon
/// as the step ends, whether it succeeded, failed or was cancelled.
@MainActor
@Observable
public final class WorkspaceBackupModel {
    public enum ExportOutcome: Sendable {
        case saved
        case cancelled
        case failed
    }

    public static let stagingRootDefault = FileManager.default.temporaryDirectory
        .appendingPathComponent("BoardifyBackupStaging", isDirectory: true)

    public private(set) var phase: WorkspaceBackupPhase = .idle
    public private(set) var lastIssue: WorkspaceBackupIssue?
    /// Increases after every completed restore, so surfaces know to reload.
    public private(set) var restoreRevision = 0
    /// What the confirmation shows, from the check until the restore ends or is cancelled.
    public private(set) var restorePreview: WorkspaceRestorePreview?

    public var presentsIssue: Bool {
        get { lastIssue != nil }
        set {
            if newValue == false {
                lastIssue = nil
            }
        }
    }

    public var isWorking: Bool {
        if case .working = phase { true } else { false }
    }

    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "Backup")

    private let session: ProfileSession
    private let appVersion: String
    private let stagingRoot: URL
    private let safetyBackupRoot: URL?
    private let calendar: Calendar
    private let now: () -> Date
    private var stagedFolder: URL?
    private var pendingRestore: PendingRestore?
    /// Called off the main actor, where the restore runs.
    private let makeRestorer: @Sendable (ModelContainer, DynamicBoardMutationAvailability, URL) -> WorkspaceRestorer
    /// A suspension at the start of each step, before its work leaves the main actor.
    /// Tests use it to change the session exactly there.
    private let suspend: @MainActor (WorkspaceBackupActivity) async -> Void

    /// The workspace a step was started in. Export, check and restore capture it when the
    /// user acts and use only it afterwards, never the session's current profile; a step
    /// ends with `.profileChanged` once another workspace has become active.
    private struct WorkspaceContext {
        let repositories: WorkspaceRepositories
        let profileKind: WorkspaceBackupProfileKind
    }

    /// A checked backup plus the workspace it was checked against; the restore goes ahead
    /// only while that workspace is still active and still matches `reviewed`.
    private struct PendingRestore {
        let backup: WorkspaceBackup
        let context: WorkspaceContext
        var reviewed: WorkspaceSnapshot
    }

    /// `safetyBackupRoot` defaults to "Boardify Sicherheits-Backups" in Application Support.
    public convenience init(
        session: ProfileSession,
        appVersion: String,
        stagingRoot: URL = WorkspaceBackupModel.stagingRootDefault,
        safetyBackupRoot: URL? = nil,
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init
    ) {
        self.init(
            session: session,
            appVersion: appVersion,
            stagingRoot: stagingRoot,
            safetyBackupRoot: safetyBackupRoot,
            calendar: calendar,
            now: now
        ) { container, availability, directory in
            WorkspaceRestorer(container: container, availability: availability, safetyBackupDirectory: directory)
        }
    }

    init(
        session: ProfileSession,
        appVersion: String,
        stagingRoot: URL,
        safetyBackupRoot: URL?,
        calendar: Calendar,
        now: @escaping () -> Date,
        suspend: @escaping @MainActor (WorkspaceBackupActivity) async -> Void = { _ in await Task.yield() },
        makeRestorer: @escaping @Sendable (ModelContainer, DynamicBoardMutationAvailability, URL) -> WorkspaceRestorer
    ) {
        self.makeRestorer = makeRestorer
        self.suspend = suspend
        self.session = session
        self.appVersion = appVersion
        self.stagingRoot = stagingRoot
        self.safetyBackupRoot = safetyBackupRoot
        self.calendar = calendar
        self.now = now
        do {
            try AttachmentTemporaryFiles.removeAbandonedFolders(in: stagingRoot)
        } catch {
            Self.logger.error("Abandoned backup copies could not be removed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
        }
    }

    /// "Starboard-Backup-<local date>.zip"
    public static func fileName(for date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "\(BuildInfo.productName)-Backup-\(day).zip"
    }

    // MARK: Export

    /// Writes the whole workspace into a private staging file and returns it for the
    /// system save dialog. Returns `nil` and reports why when the backup cannot be written.
    public func prepareExport() async -> URL? {
        guard isWorking == false else { return nil }
        discardStagedFiles()
        lastIssue = nil
        let context = currentContext()
        phase = .working(.exporting)
        await suspend(.exporting)
        guard stillActive(context) else { return nil }
        // Also for a read-only workspace: the export is one state of a store that stays open.
        guard session.beginBackup(requiringWritable: false) else {
            let state = session.boardMutationAvailability.availability()
            fail(with: WorkspaceBackupError.workspaceNotWritable(state), otherwise: .fileUnavailable)
            return nil
        }
        let result: Result<URL, any Error>
        do {
            let folder = try AttachmentTemporaryFiles.makePrivateFolder(in: stagingRoot)
            stagedFolder = folder
            let url = folder.appendingPathComponent(Self.fileName(for: now(), calendar: calendar))
            let container = context.repositories.container
            let metadata = metadata(for: context.profileKind)
            try await Self.offMainActor {
                _ = try WorkspaceBackupExporter(container: container).export(to: url, metadata: metadata)
            }
            result = .success(url)
        } catch {
            result = .failure(error)
        }
        session.endBackup()
        switch result {
        case let .success(url):
            phase = .exportReady(url)
            return url
        case let .failure(error):
            fail(with: error, otherwise: .fileUnavailable)
            return nil
        }
    }

    /// The system save dialog is done; the staged file is no longer needed.
    public func finishExport(_ outcome: ExportOutcome) {
        discardStagedFiles()
        switch outcome {
        case .saved:
            phase = .exported
        case .cancelled:
            phase = .idle
        case .failed:
            phase = .idle
            lastIssue = .saveFailed
        }
    }

    // MARK: Restore

    /// Copies the chosen file into the staging area, checks it completely and prepares a
    /// preview. Nothing in the workspace changes until `confirmRestore()`.
    public func prepareRestore(from url: URL) async {
        guard isWorking == false else { return }
        discardStagedFiles()
        lastIssue = nil
        let availability = session.boardMutationAvailability.availability()
        guard availability == .writable else {
            phase = .idle
            lastIssue = .backup(.workspaceNotWritable(availability))
            return
        }
        let context = currentContext()
        phase = .working(.checking)
        await suspend(.checking)
        guard stillActive(context) else { return }

        let stagingRoot = stagingRoot
        let staged: URL
        do {
            staged = try await Self.offMainActor {
                let didAccess = url.startAccessingSecurityScopedResource()
                defer {
                    if didAccess { url.stopAccessingSecurityScopedResource() }
                }
                return try AttachmentTemporaryFiles.stageCopy(
                    of: url,
                    in: stagingRoot,
                    limit: WorkspaceBackupLimits.maximumArchiveSize
                )
            }
        } catch BoardRepositoryError.attachmentTooLarge {
            guard stillActive(context) else { return }
            fail(with: WorkspaceBackupError.backupTooLarge, otherwise: .fileUnavailable)
            return
        } catch {
            guard stillActive(context) else { return }
            fail(with: error, otherwise: .fileUnavailable)
            return
        }
        stagedFolder = staged.deletingLastPathComponent()
        guard stillActive(context) else { return }

        do {
            let container = context.repositories.container
            let checked = try await Self.offMainActor {
                let backup = try WorkspaceBackupReader.read(from: staged)
                let reviewed = try WorkspaceSnapshotRepository(container: container).read(includingAttachmentData: false)
                return CheckedBackup(backup: backup, reviewed: reviewed)
            }
            guard stillActive(context) else { return }
            let pending = PendingRestore(backup: checked.backup, context: context, reviewed: checked.reviewed)
            pendingRestore = pending
            let preview = preview(of: pending, current: checked.reviewed, wasRefreshed: false)
            restorePreview = preview
            phase = .confirmingRestore(preview)
        } catch {
            guard stillActive(context) else { return }
            fail(with: error, otherwise: .fileUnavailable)
        }
    }

    public func cancelRestore() {
        guard isWorking == false else { return }
        discardStagedFiles()
        phase = .idle
    }

    /// Writes a safety backup of the current state and replaces the workspace in one step.
    public func confirmRestore() async {
        guard case .confirmingRestore = phase, let pendingRestore else { return }
        guard stillActive(pendingRestore.context) else { return }
        phase = .working(.restoring)
        await suspend(.restoring)
        // The profile may have switched during the suspension (another window, sign-out).
        guard stillActive(pendingRestore.context) else { return }
        // Locked from here until the replacement is stored: nothing can be edited and no other
        // workspace can become active, so what is checked next is what gets replaced.
        guard session.beginBackup() else {
            let state = session.boardMutationAvailability.availability()
            fail(with: WorkspaceBackupError.workspaceNotWritable(state), otherwise: .restoreFailed)
            return
        }
        let result: Result<RestoreOutcome, any Error>
        do {
            let container = pendingRestore.context.repositories.container
            let availability = session.boardMutationAvailability
            let directory = try safetyBackupDirectory(for: pendingRestore.context.profileKind)
            let metadata = metadata(for: pendingRestore.context.profileKind)
            let backup = pendingRestore.backup
            let reviewed = pendingRestore.reviewed
            let makeRestorer = makeRestorer
            result = .success(try await Self.offMainActor {
                // What the user approved must still be what gets replaced; another window
                // may have edited it since the check.
                let current = try WorkspaceSnapshotRepository(container: container).read(includingAttachmentData: false)
                guard current == reviewed else { return .changed(current) }
                let restorer = makeRestorer(container, availability, directory)
                do {
                    // Checked once more inside the replacing transaction: an iCloud import
                    // does not ask for the lock and may arrive while the safety backup is written.
                    return .replaced(safetyBackup: try restorer.replaceUnderBackupLock(with: backup, metadata: metadata, expecting: reviewed))
                } catch let refusal as WorkspaceChangedBeforeReplace {
                    return .changed(refusal.current)
                }
            })
        } catch {
            result = .failure(error)
        }
        // Unlocked before anyone is told, so surfaces that reload find a writable workspace.
        session.endBackup()
        switch result {
        case let .success(.changed(current)):
            self.pendingRestore?.reviewed = current
            let refreshed = preview(of: pendingRestore, current: current, wasRefreshed: true)
            restorePreview = refreshed
            phase = .confirmingRestore(refreshed)
        case let .success(.replaced(safetyBackup)):
            discardStagedFiles()
            restoreRevision += 1
            session.changeFeed.publish(scope: session.activeScope, kind: .rebuilt)
            phase = .restored(safetyBackup: safetyBackup)
        case let .failure(error):
            fail(with: error, otherwise: .restoreFailed)
        }
    }

    /// Saving a copy of the safety backup through the system dialog did not work.
    public func reportSaveFailure() {
        lastIssue = .saveFailed
    }

    /// The system's file dialog could not hand over the chosen backup.
    public func reportUnreadableFile() {
        lastIssue = .fileUnavailable
    }

    /// Returns to the start after a finished export or restore.
    public func acknowledge() {
        switch phase {
        case .exported, .restored, .restoredUnverified:
            phase = .idle
        default:
            break
        }
    }

    // MARK: Helpers

    private struct CheckedBackup: Sendable {
        let backup: WorkspaceBackup
        let reviewed: WorkspaceSnapshot
    }

    private enum RestoreOutcome: Sendable {
        case replaced(safetyBackup: URL)
        /// The workspace is no longer what the user approved; nothing was replaced.
        case changed(WorkspaceSnapshot)
    }

    /// Runs a step's file and store work off the main actor, so the surface stays responsive.
    @concurrent
    private nonisolated static func offMainActor<Value: Sendable>(_ work: @Sendable () throws -> Value) async throws -> Value {
        try work()
    }


    private func currentContext() -> WorkspaceContext {
        WorkspaceContext(repositories: session.repositories, profileKind: activeProfileKind)
    }

    /// Whether the step's workspace is still the active one; otherwise the step ends.
    private func stillActive(_ context: WorkspaceContext) -> Bool {
        guard context.repositories === session.repositories else {
            discardStagedFiles()
            phase = .idle
            lastIssue = .profileChanged
            return false
        }
        return true
    }

    private func preview(of pending: PendingRestore, current: WorkspaceSnapshot, wasRefreshed: Bool) -> WorkspaceRestorePreview {
        WorkspaceRestorePreview(
            current: WorkspaceContentSummary(snapshot: current),
            backup: pending.backup.summary,
            exportedAt: pending.backup.manifest.exportedAt,
            sourceProfileKind: pending.backup.manifest.sourceProfileKind,
            replacesAppleWorkspace: pending.context.profileKind == .apple,
            wasRefreshed: wasRefreshed
        )
    }

    private func metadata(for profileKind: WorkspaceBackupProfileKind) -> WorkspaceBackupMetadata {
        WorkspaceBackupMetadata(appVersion: appVersion, profileKind: profileKind, exportedAt: now())
    }

    private var activeProfileKind: WorkspaceBackupProfileKind {
        switch session.activeKind {
        case .local: .local
        case .cloud: .apple
        }
    }

    /// Local and Apple workspaces keep their safety backups apart, three each.
    private func safetyBackupDirectory(for profileKind: WorkspaceBackupProfileKind) throws -> URL {
        try WorkspaceSafetyBackups.directory(for: profileKind, root: safetyBackupRoot)
    }

    private func fail(with error: Error, otherwise fallback: WorkspaceBackupIssue) {
        discardStagedFiles()
        phase = .idle
        if case WorkspaceBackupError.replacedButUnverified(let safetyBackup) = error {
            // The workspace did change; say so and keep the way back in reach.
            restoreRevision += 1
            session.changeFeed.publish(scope: session.activeScope, kind: .rebuilt)
            phase = .restoredUnverified(safetyBackup: safetyBackup)
        } else if let error = error as? WorkspaceBackupError {
            lastIssue = .backup(error)
        } else {
            Self.logger.error("Backup step failed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            lastIssue = fallback
        }
    }

    private func discardStagedFiles() {
        pendingRestore = nil
        restorePreview = nil
        guard let folder = stagedFolder else { return }
        stagedFolder = nil
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            Self.logger.error("Staged backup copy could not be removed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
        }
    }
}

/// Copies a finished file to a place the user chose, never losing what is already there:
/// the copy is completed next to the destination first and only then swapped in.
public enum ReplacingFileCopy {
    private static let logger = Logger(subsystem: "com.buildingvibes.boardify", category: "Backup")

    public static func copy(_ source: URL, to destination: URL) throws {
        try copy(source, to: destination) { destination, candidate in
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: candidate)
        }
    }

    static func copy(_ source: URL, to destination: URL, replace: (URL, URL) throws -> Void) throws {
        let fileManager = FileManager.default
        // The replacement directory sits on the destination's volume, so the swap is atomic,
        // and it is reachable inside the sandbox for a file the user picked.
        let workFolder = try fileManager.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: destination,
            create: true
        )
        defer {
            do {
                if fileManager.fileExists(atPath: workFolder.path) {
                    try fileManager.removeItem(at: workFolder)
                }
            } catch {
                logger.error("Replacement folder could not be removed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
            }
        }
        let candidate = workFolder.appendingPathComponent(destination.lastPathComponent)
        try fileManager.copyItem(at: source, to: candidate)
        if fileManager.fileExists(atPath: destination.path) {
            try replace(destination, candidate)
        } else {
            try fileManager.moveItem(at: candidate, to: destination)
        }
    }
}
