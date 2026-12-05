import BoardifyCore
import SwiftUI
import WidgetKit

/// Deleting the Apple data for every device, and what a device offers that still holds a copy
/// of deleted data. Only the look and the questions live here; the steps and their order are
/// decided in `BoardifyCore`.
struct ProfileAppleDataSection: View {
    let composition: M2AppleProfileLiveComposition
    /// Holds the outcome of a step: deleting switches the workspace, which rebuilds the page.
    let session: SettingsSession
    /// The profile card and the offers above follow what was deleted or removed.
    let onChanged: () async -> Void

    /// The workspace the user is asked about; only this one is deleted.
    @State private var deletionTarget: UUID?
    @State private var confirmsCopyRemoval = false
    @State private var attempts = 0
    /// The file the save dialog is showing, on iOS/iPadOS; the Mac uses a save panel.
    @State private var exportFile: BackupExportFile?

    private var controller: AppleProfileIdentityController { composition.controller }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if controller.deletedWorkspaceCopy != nil, controller.selection == .apple {
                deletedCopyActions
            } else if controller.isAppleProfileLogoutAvailable {
                BoardifyDestructiveButton {
                    Task { await askToDelete() }
                } label: {
                    Text("Apple-Daten löschen …", comment: "Button on the profile page. Deletes the Apple workspace in iCloud and on all devices, after a confirmation.")
                }
                .disabled(isBusy)
            }
            if let message {
                ProfileNote(message, tone: .ink)
            }
        }
        .announcesStatus(message, attempt: attempts)
        .announcesStatus(controller.deletedWorkspaceCopyRemovalFailed ? Self.copyRemovalFailedMessage : nil, attempt: attempts)
        .confirmationDialog(
            Text("Apple-Daten löschen?", comment: "Title of the confirmation before the Apple workspace is deleted everywhere."),
            isPresented: Binding(get: { deletionTarget != nil }, set: { if $0 == false { deletionTarget = nil } }),
            titleVisibility: .visible,
            presenting: deletionTarget
        ) { target in
            Button(role: .destructive) {
                Task { await deleteAppleData(of: target) }
            } label: {
                Text("Endgültig löschen", comment: "Destructive button that confirms deleting the Apple workspace everywhere.")
            }
            Button(role: .cancel) {} label: {
                Text("Abbrechen")
            }
        } message: { _ in
            Text(
                "Starboard löscht deinen Apple-Workspace mit allen Projekten, Aufgaben, Notizen, Terminen und Anhängen aus iCloud und von diesem Gerät. Das gilt für alle deine Geräte und lässt sich nicht rückgängig machen. Wenn du die Daten behalten möchtest, exportiere vorher unter „Backup“ eine ZIP-Datei. Dein lokales Profil bleibt erhalten.",
                comment: "Message of the confirmation before the Apple workspace is deleted everywhere. „Backup“ is the name of a settings page."
            )
        }
        .confirmationDialog(
            Text("Stand von diesem Gerät entfernen?", comment: "Title of the confirmation before a device removes its remaining copy of deleted Apple data."),
            isPresented: $confirmsCopyRemoval,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                Task { await removeCopy() }
            } label: {
                Text("Entfernen")
            }
            Button(role: .cancel) {} label: {
                Text("Abbrechen")
            }
        } message: {
            Text(
                "Der Stand der gelöschten Apple-Daten wird endgültig von diesem Gerät entfernt. Ohne vorher gesichertes Backup lässt er sich nicht zurückholen.",
                comment: "Message of the confirmation before a device removes its remaining copy of deleted Apple data."
            )
        }
        #if os(iOS)
        .sheet(item: $exportFile) { file in
            BackupDocumentExporter(url: file.url) { saved in
                finishSaving(saved ? .saved : .cancelled)
            }
            .ignoresSafeArea()
        }
        #endif
    }

    @ViewBuilder
    private var deletedCopyActions: some View {
        ProfileNote(
            String(
                localized: "Deine Apple-Daten wurden gelöscht. Auf diesem Gerät liegt noch ein Stand davon; er wird nicht mehr synchronisiert. Du kannst ihn als Backup sichern, bevor du ihn entfernst.",
                comment: "Shown on a device that still holds a copy of Apple data that was deleted, usually on another device."
            ),
            tone: .ink
        )
        .padding(.top, BoardifyMetrics.sectionSpacing)
        ProfileActionButton(
            title: String(localized: "Stand als Backup sichern …", comment: "Button. Saves the remaining copy of deleted Apple data as a ZIP backup."),
            systemImage: "square.and.arrow.up"
        ) {
            Task { await exportCopy() }
        }
        .disabled(isBusy)
        ProfileActionButton(
            title: String(localized: "Stand von diesem Gerät entfernen …", comment: "Button. Removes the remaining copy of deleted Apple data from this device, after a confirmation."),
            systemImage: "trash"
        ) {
            confirmsCopyRemoval = true
        }
        .disabled(isBusy)
        if controller.deletedWorkspaceCopyRemovalFailed {
            ProfileNote(Self.copyRemovalFailedMessage, tone: .error)
        }
    }

    private static var copyRemovalFailedMessage: String {
        String(
            localized: "Der Stand konnte nicht entfernt werden. Prüfe die Verbindung zu iCloud und versuche es erneut.",
            comment: "Error after removing the remaining copy of deleted Apple data failed."
        )
    }

    private var message: String? {
        get { session.profileFeedback.appleDataMessage }
        nonmutating set { session.profileFeedback.appleDataMessage = newValue }
    }

    private var isBusy: Bool {
        session.isProfileBusy || session.backupModel.isWorking || session.isFilePanelOpen || exportFile != nil
    }

    /// Reads which workspace a deletion would delete before the question appears, so the
    /// answer is about that workspace and no other.
    private func askToDelete() async {
        guard isBusy == false else { return }
        session.isProfileBusy = true
        let target = await composition.appleDataDeletionTarget()
        session.isProfileBusy = false
        guard let target else {
            message = Self.message(for: .notReady)
            attempts += 1
            return
        }
        deletionTarget = target
    }

    private func deleteAppleData(of workspaceID: UUID) async {
        guard isBusy == false else { return }
        session.isProfileBusy = true
        // What earlier steps said about the Apple workspace no longer holds.
        session.profileFeedback = ProfileStepFeedback()
        let failure = await composition.deleteAppleData(of: workspaceID)
        session.isProfileBusy = false
        message = Self.message(for: failure)
        attempts += 1
        WidgetCenter.shared.reloadAllTimelines()
        await onChanged()
    }

    private static func message(for failure: AppleDataDeletionError?) -> String {
        switch failure {
        case nil:
            String(
                localized: "Deine Apple-Daten wurden gelöscht. Die Verknüpfung „Mit Apple anmelden“ kannst du in den Einstellungen deines Geräts unter Apple-Account › Mit Apple anmelden entfernen.",
                comment: "Confirmation after the Apple workspace was deleted everywhere. Explains where to revoke Sign in with Apple in the system settings."
            )
        case .notReady:
            String(
                localized: "Zum Löschen müssen die Apple-Anmeldung und iCloud auf diesem Gerät bereit sein. Es wurde nichts gelöscht.",
                comment: "Deleting the Apple data was refused because Sign in with Apple or iCloud is not available."
            )
        case .busy:
            String(localized: "Ein Vorgang läuft bereits. Bitte warte einen Moment.")
        case .temporarilyUnavailable:
            String(
                localized: "iCloud ist gerade nicht erreichbar. Das Löschen wurde nicht abgeschlossen; bitte versuche es erneut.",
                comment: "Deleting the Apple data stopped because iCloud could not be reached."
            )
        case .workspaceChanged:
            String(
                localized: "Dein Apple-Workspace hat sich inzwischen auf einem anderen Gerät geändert. Es wurde nichts gelöscht.",
                comment: "Deleting the Apple data was refused because the server names another Apple workspace than the one the user confirmed."
            )
        case .failed:
            String(
                localized: "Das Löschen wurde nicht abgeschlossen. Bitte versuche es erneut.",
                comment: "Deleting the Apple data stopped for an unknown reason."
            )
        }
    }

    private func exportCopy() async {
        guard isBusy == false else { return }
        session.isProfileBusy = true
        message = nil
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let url: URL
        do {
            url = try await composition.prepareDeletedWorkspaceCopyExport(appVersion: appVersion)
        } catch {
            session.isProfileBusy = false
            message = String(
                localized: "Das Backup konnte nicht geschrieben werden. Bitte versuche es erneut.",
                comment: "Error after saving the remaining copy of deleted Apple data as a backup failed."
            )
            attempts += 1
            return
        }
        session.isProfileBusy = false
        #if os(iOS)
        exportFile = BackupExportFile(url: url, isSafetyBackup: false)
        #elseif os(macOS)
        // One panel at a time: whoever opened it is the only one to release it.
        guard !session.isFilePanelOpen else {
            composition.discardDeletedWorkspaceCopyExport()
            return
        }
        session.isFilePanelOpen = true
        let outcome = await BackupSavePanel.save(url)
        session.isFilePanelOpen = false
        finishSaving(outcome)
        #endif
    }

    private func finishSaving(_ outcome: WorkspaceBackupModel.ExportOutcome) {
        exportFile = nil
        composition.discardDeletedWorkspaceCopyExport()
        switch outcome {
        case .saved:
            message = String(localized: "Backup gesichert.")
        case .cancelled:
            message = nil
        case .failed:
            message = String(
                localized: "Das Backup konnte nicht geschrieben werden. Bitte versuche es erneut.",
                comment: "Error after saving the remaining copy of deleted Apple data as a backup failed."
            )
        }
        attempts += 1
    }

    private func removeCopy() async {
        guard isBusy == false else { return }
        session.isProfileBusy = true
        message = nil
        let removed = await composition.removeDeletedWorkspaceCopy()
        session.isProfileBusy = false
        if removed {
            message = String(
                localized: "Der Stand wurde von diesem Gerät entfernt.",
                comment: "Confirmation after the remaining copy of deleted Apple data was removed from the device."
            )
        }
        attempts += 1
        WidgetCenter.shared.reloadAllTimelines()
        await onChanged()
    }
}
