import BoardifyCore
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// "Backup" card on the profile surface: export the workspace as ZIP or replace it from one.
struct ProfileBackupSection: View {
    let model: WorkspaceBackupModel
    /// Holds what outlasts this page: the open file panel and a running profile step.
    let session: SettingsSession

    /// The file the save dialog is showing, on iOS/iPadOS; the Mac uses a save panel.
    @State private var exportFile: BackupExportFile?
    #if os(iOS)
    @State private var showsImporter = false
    #endif

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 0) {
            Text("Sichert alle Projekte, Aufgaben, Notizen, Termine und Anhänge in einer ZIP-Datei. Beim Wiederherstellen wird der aktuelle Arbeitsbereich ersetzt.")
                .font(.footnote)
                .foregroundStyle(.boardifyInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)

            Button {
                Task { await export() }
            } label: {
                ProfileRowLabel(title: "Backup exportieren …", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.plain)
            .disabled(session.isProfileBusy || model.isWorking || isChoosingFile)
            .boardifySheetRow()

            Button {
                #if os(macOS)
                guard !session.isFilePanelOpen, !session.isProfileBusy else { return }
                session.isFilePanelOpen = true
                Task { await pickBackupToRestore() }
                #else
                showsImporter = true
                #endif
            } label: {
                ProfileRowLabel(title: "Aus Backup wiederherstellen …", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.plain)
            .disabled(session.isProfileBusy || model.isWorking || isChoosingFile)
            .boardifySheetRow()
            #if os(iOS)
            .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.zip]) { result in
                switch result {
                case .success(let url):
                    Task { await model.prepareRestore(from: url) }
                case .failure:
                    model.reportUnreadableFile()
                }
            }
            #endif

            status
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        #if os(iOS)
        .sheet(item: $exportFile) { file in
            BackupDocumentExporter(url: file.url) { saved in
                finishSaving(file, outcome: saved ? .saved : .cancelled)
            }
            .ignoresSafeArea()
        }
        #endif
        .sheet(isPresented: showsRestoreSheet) {
            if let preview = model.restorePreview {
                RestoreConfirmationSheet(
                    preview: preview,
                    isRestoring: model.phase == .working(.restoring),
                    onCancel: { model.cancelRestore() },
                    onConfirm: { Task { await model.confirmRestore() } }
                )
            }
        }
        .onChange(of: model.phase) {
            announceOutcome()
        }
        .alert("Backup", isPresented: $model.presentsIssue) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(BackupCopy.message(for: model.lastIssue))
        }
    }

    @ViewBuilder
    private var status: some View {
        switch model.phase {
        case .working(let activity):
            HStack(spacing: 8) {
                ProgressView()
                Text(BackupCopy.progress(for: activity))
                    .font(.footnote)
                    .foregroundStyle(.boardifyInk)
            }
            .accessibilityElement(children: .combine)
        case .exported:
            statusText("Backup gesichert.")
        case .restored(let safetyBackup):
            VStack(alignment: .leading, spacing: 8) {
                statusText("Arbeitsbereich wiederhergestellt. Der vorherige Stand liegt als Sicherheits-Backup auf diesem Gerät.")
                saveSafetyBackupButton(safetyBackup)
            }
        case .restoredUnverified(let safetyBackup):
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    statusText("Der Arbeitsbereich wurde ersetzt, stimmt aber nicht vollständig mit dem Backup überein. Prüfe deine Daten; der vorherige Stand liegt als Sicherheits-Backup auf diesem Gerät.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .accessibilityHidden(true)
                }
                saveSafetyBackupButton(safetyBackup)
            }
        case .idle, .exportReady, .confirmingRestore:
            EmptyView()
        }
    }

    /// The status line changes without focus moving there, so VoiceOver hears the outcome.
    private func announceOutcome() {
        let message: String
        switch model.phase {
        case .exported:
            message = String(localized: "Backup gesichert.")
        case .restored:
            message = String(localized: "Arbeitsbereich wiederhergestellt. Der vorherige Stand liegt als Sicherheits-Backup auf diesem Gerät.")
        case .restoredUnverified:
            message = String(localized: "Der Arbeitsbereich wurde ersetzt, stimmt aber nicht vollständig mit dem Backup überein. Prüfe deine Daten; der vorherige Stand liegt als Sicherheits-Backup auf diesem Gerät.")
        case .confirmingRestore(let preview) where preview.wasRefreshed:
            message = String(localized: "Dein Arbeitsbereich hat sich inzwischen geändert. Prüfe die aktualisierte Übersicht und bestätige erneut.")
        default:
            return
        }
        AccessibilityNotification.Announcement(message).post()
    }

    private func statusText(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.boardifyInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func saveSafetyBackupButton(_ safetyBackup: URL) -> some View {
        Button {
            Task { await save(BackupExportFile(url: safetyBackup, isSafetyBackup: true)) }
        } label: {
            Text("Vorherigen Stand sichern …")
                .font(.body.weight(.medium))
                #if os(iOS)
                .frame(minHeight: 44, alignment: .leading)
                #endif
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .tint(.boardifyInk)
        .disabled(model.isWorking || isChoosingFile)
    }

    /// The sheet stays up from the check until the restore ends, so a refreshed preview
    /// never needs a dismiss and re-present.
    private var showsRestoreSheet: Binding<Bool> {
        Binding(
            get: { model.restorePreview != nil },
            set: { isPresented in
                // Swiping the sheet away is a cancellation; a running restore cannot be swiped.
                if isPresented == false, model.restorePreview != nil, model.isWorking == false {
                    model.cancelRestore()
                }
            }
        )
    }

    private func export() async {
        guard !isChoosingFile, !session.isProfileBusy else { return }
        guard let url = await model.prepareExport() else { return }
        await save(BackupExportFile(url: url, isSafetyBackup: false))
    }

    /// A Mac panel for choosing or saving a backup file is open.
    private var isChoosingFile: Bool {
        #if os(macOS)
        session.isFilePanelOpen
        #else
        false
        #endif
    }

    #if os(macOS)
    /// The panel is already marked open by the button, before this task starts.
    private func pickBackupToRestore() async {
        let choice = await BackupOpenPanel.pick()
        session.isFilePanelOpen = false
        switch choice {
        case .picked(let url):
            await model.prepareRestore(from: url)
        case .cancelled:
            break
        case .failed:
            model.reportUnreadableFile()
        }
    }
    #endif

    /// Shows the platform's save dialog, which copies the file straight to the chosen place.
    /// SwiftUI's `fileExporter` is avoided on purpose: it keeps an extra copy of the whole
    /// workspace in the app's caches.
    private func save(_ file: BackupExportFile) async {
        #if os(iOS)
        exportFile = file
        #elseif os(macOS)
        // One panel at a time: whoever opened it is the only one to release it.
        guard !session.isFilePanelOpen else { return }
        session.isFilePanelOpen = true
        let outcome = await BackupSavePanel.save(file.url)
        session.isFilePanelOpen = false
        finishSaving(file, outcome: outcome)
        #endif
    }

    private func finishSaving(_ file: BackupExportFile, outcome: WorkspaceBackupModel.ExportOutcome) {
        exportFile = nil
        if file.isSafetyBackup {
            // The safety backup itself stays on the device; only a failed copy is reported.
            if case .failed = outcome {
                model.reportSaveFailure()
            }
            return
        }
        model.finishExport(outcome)
    }
}

/// A finished backup file waiting for the save dialog.
struct BackupExportFile: Identifiable {
    let url: URL
    let isSafetyBackup: Bool

    var id: URL { url }
}

#if os(iOS)
/// The system's "save to Files" dialog in copy mode: the original stays with the app.
struct BackupDocumentExporter: UIViewControllerRepresentable {
    let url: URL
    let onFinish: (_ saved: Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onFinish: (Bool) -> Void

        init(onFinish: @escaping (Bool) -> Void) {
            self.onFinish = onFinish
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onFinish(true)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish(false)
        }
    }
}
#endif

#if os(macOS)
/// The Mac open panel for a backup to restore. It stands on its own like the save panel:
/// attached to the profile sheet it would be a sheet on a sheet, which can push the
/// window partly off the screen.
@MainActor
private enum BackupOpenPanel {
    enum Choice {
        case picked(URL)
        case cancelled
        /// The panel could not be shown, or reported a choice without a file.
        case failed
    }

    static func pick() async -> Choice {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        switch response {
        case .OK:
            guard let url = panel.url else { return .failed }
            return .picked(url)
        case .cancel:
            return .cancelled
        default:
            return .failed
        }
    }
}

/// The Mac save panel; the chosen place is granted to the app, which copies the file there.
@MainActor
enum BackupSavePanel {
    static func save(_ file: URL) async -> WorkspaceBackupModel.ExportOutcome {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.lastPathComponent
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        guard response == .OK, let destination = panel.url else { return .cancelled }
        do {
            // The panel has already asked about replacing; an existing file stays intact
            // until the new copy is complete.
            try ReplacingFileCopy.copy(file, to: destination)
            return .saved
        } catch {
            return .failed
        }
    }
}
#endif

/// Shows what a restore replaces and asks for the explicit decision.
private struct RestoreConfirmationSheet: View {
    let preview: WorkspaceRestorePreview
    let isRestoring: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private struct CountRow: Identifiable {
        let id: String
        let title: LocalizedStringKey
        let current: Int
        let backup: Int
    }

    private var rows: [CountRow] {
        [
            CountRow(id: "projects", title: "Projekte", current: preview.current.projects, backup: preview.backup.projects),
            CountRow(id: "tasks", title: "Aufgaben", current: preview.current.tasks, backup: preview.backup.tasks),
            CountRow(id: "notes", title: "Notizen", current: preview.current.notes, backup: preview.backup.notes),
            CountRow(id: "events", title: "Termine", current: preview.current.calendarEvents, backup: preview.backup.calendarEvents),
            CountRow(id: "attachments", title: "Anhänge", current: preview.current.attachments, backup: preview.backup.attachments),
        ]
    }

    var body: some View {
        BoardifySheet(
            title: "Wiederherstellen?",
            cancelTitle: "Abbrechen",
            cancelDisabled: isRestoring,
            confirmTitle: nil,
            onCancel: onCancel,
            onConfirm: {}
        ) {
            VStack(alignment: .leading, spacing: 0) {
                if preview.wasRefreshed {
                    Label {
                        Text("Dein Arbeitsbereich hat sich inzwischen geändert. Prüfe die aktualisierte Übersicht und bestätige erneut.")
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "arrow.clockwise")
                            .accessibilityHidden(true)
                    }
                    .font(.callout)
                    .foregroundStyle(.boardifyInk)
                    .padding(.bottom, 16)
                }

                SectionHeader(title: Text("Backup vom \(preview.exportedAt.formatted(date: .long, time: .shortened))", comment: "Heading of the restore preview. The value is the date and time of the backup."))
                    .padding(.bottom, 8)
                if dynamicTypeSize.isAccessibilitySize {
                    // Three columns do not fit at accessibility sizes; each row stacks instead.
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.title)
                                .font(.headline)
                            Text("Jetzt \(row.current), im Backup \(row.backup)", comment: "Restore preview: how many items of a kind exist now and how many are in the backup.")
                        }
                        .accessibilityElement(children: .combine)
                        .boardifySheetRow()
                    }
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                        GridRow {
                            Text(verbatim: "")
                                .accessibilityHidden(true)
                            Text("Jetzt")
                                .font(.boardifyMeta)
                                .foregroundStyle(.boardifyInkSecondary)
                                .gridColumnAlignment(.trailing)
                            Text("Im Backup")
                                .font(.boardifyMeta)
                                .foregroundStyle(.boardifyInkSecondary)
                                .gridColumnAlignment(.trailing)
                        }
                        .accessibilityHidden(true)
                        ForEach(rows) { row in
                            countRow(row)
                        }
                    }
                    .foregroundStyle(.boardifyInk)
                    .padding(.vertical, 4)
                    .taskDetailRow(separator: .visible, bottom: 12)
                }

                Label {
                    Text(preview.replacesAppleWorkspace
                         ? "Das ersetzt den Arbeitsbereich auf allen Geräten mit diesem Apple-Profil."
                         : "Das ersetzt den lokalen Arbeitsbereich auf diesem Gerät.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .accessibilityHidden(true)
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(.boardifyInk)
                .padding(.top, 16)
                Text("Vorher legt Starboard automatisch ein Sicherheits-Backup des jetzigen Stands an.")
                    .font(.footnote)
                    .foregroundStyle(.boardifyInkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)

                if isRestoring {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(BackupCopy.progress(for: .restoring))
                            .foregroundStyle(.boardifyInk)
                    }
                    .accessibilityElement(children: .combine)
                    .padding(.top, BoardifyMetrics.sectionSpacing)
                } else {
                    BoardifyDestructiveButton(action: onConfirm) {
                        Text("Arbeitsbereich ersetzen")
                    }
                }
            }
        }
        .interactiveDismissDisabled(isRestoring)
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 440)
        #endif
    }

    private func countRow(_ row: CountRow) -> some View {
        GridRow {
            Text(row.title)
            Text(row.current, format: .number)
                .monospacedDigit()
            Text(row.backup, format: .number)
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(row.title))
        .accessibilityValue(Text("Jetzt \(row.current), im Backup \(row.backup)", comment: "Restore preview: how many items of a kind exist now and how many are in the backup."))
    }
}

/// User-facing text for backup progress and problems. Every case is spelled out.
enum BackupCopy {
    static func progress(for activity: WorkspaceBackupActivity) -> String {
        switch activity {
        case .exporting:
            String(localized: "Backup wird erstellt …", comment: "Progress while the workspace is written to a ZIP backup.")
        case .checking:
            String(localized: "Backup wird geprüft …", comment: "Progress while a chosen backup file is validated.")
        case .restoring:
            String(localized: "Arbeitsbereich wird ersetzt …", comment: "Progress while the workspace is replaced from a backup.")
        }
    }

    static func message(for issue: WorkspaceBackupIssue?) -> String {
        switch issue {
        case .backup(let error):
            message(for: error)
        case .fileUnavailable:
            String(localized: "Die Datei konnte nicht gelesen oder geschrieben werden. Prüfe, ob sie noch verfügbar ist und genug Speicherplatz frei ist.", comment: "Backup file could not be read or the backup could not be written.")
        case .saveFailed:
            String(localized: "Das Backup konnte am gewählten Ort nicht gesichert werden. Wähle einen anderen Ort.", comment: "The system save dialog failed to store the backup.")
        case .restoreFailed:
            String(localized: "Die Wiederherstellung ist fehlgeschlagen. Dein Arbeitsbereich bleibt unverändert.", comment: "Replacing the workspace failed before anything was saved.")
        case .profileChanged:
            String(localized: "Inzwischen ist ein anderes Profil aktiv. Es wurde nichts ersetzt. Wähle das Backup erneut aus.", comment: "Profile switched between checking and confirming a restore.")
        case nil:
            String(localized: "Das hat nicht geklappt. Bitte versuche es erneut.", comment: "Generic backup failure.")
        }
    }

    private static func message(for error: WorkspaceBackupError) -> String {
        switch error {
        case .notABoardifyBackup:
            String(localized: "Dieses Archiv stammt nicht aus Starboard oder wurde verändert.", comment: "Chosen file is not a Starboard backup.")
        case .newerFormat:
            String(localized: "Dieses Backup stammt aus einer neueren Starboard-Version. Aktualisiere Starboard und versuche es erneut.", comment: "Backup format version is newer than this app.")
        case .damaged:
            String(localized: "Das Backup ist beschädigt oder wurde verändert. Dein Arbeitsbereich bleibt unverändert.", comment: "Checksum or size mismatch in a backup.")
        case .invalidContent:
            String(localized: "Das Backup enthält widersprüchliche Daten und kann nicht wiederhergestellt werden. Dein Arbeitsbereich bleibt unverändert.", comment: "Backup data is inconsistent.")
        case .attachmentTooLarge(let name):
            String(localized: "Der Anhang „\(name)“ ist größer als 25 MB. Das Backup kann nicht wiederhergestellt werden.", comment: "A backup contains an attachment above the 25 MB limit. Argument: file name.")
        case .backupTooLarge:
            String(localized: "Die Anhänge sind zusammen größer als 512 MB. So große Backups kann Starboard nicht verarbeiten.", comment: "All attachments together exceed the 512 MiB backup limit.")
        case .attachmentDataUnavailable(let name):
            String(localized: "Der Anhang „\(name)“ wird noch aus iCloud geladen. Öffne ihn einmal oder warte kurz und exportiere dann erneut.", comment: "Export stopped because an attachment is not downloaded yet. Argument: file name.")
        case .workspaceNotWritable(let availability):
            switch availability {
            case .transferInProgress:
                String(localized: "Gerade läuft eine Übertragung. Versuche es danach erneut.", comment: "Restore blocked by a running transfer.")
            case .backupInProgress:
                String(localized: "Ein Vorgang läuft bereits. Bitte warte einen Moment.")
            case .readOnly, .writable:
                String(localized: "Der Arbeitsbereich ist gerade schreibgeschützt und kann nicht ersetzt werden.", comment: "Restore blocked because the workspace is read-only.")
            }
        case .safetyBackupFailed:
            String(localized: "Das Sicherheits-Backup konnte nicht angelegt werden. Deshalb wurde nichts ersetzt. Prüfe den freien Speicherplatz.", comment: "Safety backup before a restore failed; nothing was replaced.")
        case .replacedButUnverified:
            String(localized: "Der Arbeitsbereich wurde ersetzt, stimmt aber nicht vollständig mit dem Backup überein. Prüfe deine Daten; der vorherige Stand liegt als Sicherheits-Backup auf diesem Gerät.", comment: "Restore saved but could not be confirmed against the backup.")
        }
    }
}

/// A row of the profile that starts something: its symbol and its words in ink, across the row.
struct ProfileRowLabel: View {
    let title: LocalizedStringKey
    let systemImage: String

    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .frame(width: iconWidth, alignment: .leading)
                .accessibilityHidden(true)
            Text(title)
                .font(.boardifyRowTitle)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .foregroundStyle(isEnabled ? Color.boardifyInk : Color.boardifyInkSecondary)
        #if os(iOS)
        .frame(minHeight: 44)
        #endif
        .contentShape(.rect)
    }
}

#if DEBUG
private func previewSummary(projects: Int, tasks: Int, notes: Int, events: Int, attachments: Int) -> WorkspaceContentSummary {
    WorkspaceContentSummary(
        projects: projects,
        boardColumns: projects * 3,
        tasks: tasks,
        subtasks: 0,
        tags: 0,
        taskTags: 0,
        noteTags: 0,
        notes: notes,
        calendarEvents: events,
        attachments: attachments
    )
}

#Preview("Wiederherstellen – Blatt") {
    RestoreConfirmationSheet(
        preview: WorkspaceRestorePreview(
            current: previewSummary(projects: 4, tasks: 23, notes: 6, events: 3, attachments: 2),
            backup: previewSummary(projects: 3, tasks: 18, notes: 5, events: 3, attachments: 1),
            exportedAt: Date(timeIntervalSince1970: 1_790_000_000),
            sourceProfileKind: .local,
            replacesAppleWorkspace: false,
            wasRefreshed: true
        ),
        isRestoring: false,
        onCancel: {},
        onConfirm: {}
    )
}
#endif
