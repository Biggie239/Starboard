import BoardifyCore
import SwiftUI
import Combine
import CoreData
import StoreKit

// Shared presentation building blocks of the root shell: board toolbar chrome, the task
// inspector, item/prompt confirmations with sheet-safe placement, mutation alerts and the
// rating request.

/// What the actions menu of the board toolbar does; one set per window.
struct BoardChromeActions {
    let createProject: @MainActor () -> Void
    let createTask: @MainActor () -> Void
    let createColumn: @MainActor () -> Void
    let createNote: @MainActor () -> Void
    let createEvent: @MainActor () -> Void
    let reload: @MainActor () -> Void
}

/// Which of the menu's actions the surface on screen offers. A project is always possible.
struct BoardChromeAvailability {
    var canMutate: Bool
    var canCreateTask = false
    var canCreateColumn = false
    var canCreateNote = false
    var canCreateEvent = false
}

private struct BoardChromeModifier: ViewModifier {
    let availability: BoardChromeAvailability
    let actions: BoardChromeActions

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Projekt anlegen", action: actions.createProject)
                            .disabled(availability.canMutate == false)
                        Button("Aufgabe anlegen", action: actions.createTask)
                            .disabled(availability.canMutate == false || availability.canCreateTask == false)
                        Button("Spalte anlegen", action: actions.createColumn)
                            .disabled(availability.canMutate == false || availability.canCreateColumn == false)
                        Button("Notiz anlegen", action: actions.createNote)
                            .disabled(availability.canMutate == false || availability.canCreateNote == false)
                        Button("Termin anlegen", action: actions.createEvent)
                            .disabled(availability.canMutate == false || availability.canCreateEvent == false)
                        Button("Aktualisieren", action: actions.reload)
                    } label: {
                        Label("Aktionen", systemImage: "plus")
                    }
                    .accessibilityLabel("Aktionen")
                    .accessibilityHint("Legt Projekte, Aufgaben, Spalten, Notizen oder Termine an oder aktualisiert die Ansicht")
                }
            }
    }
}

extension View {
    func boardChrome(_ availability: BoardChromeAvailability, actions: BoardChromeActions) -> some View {
        modifier(BoardChromeModifier(availability: availability, actions: actions))
    }

    func boardMutationAlerts(model: BoardWorkspaceModel) -> some View {
        modifier(
            MutationAlertModifier(
                isPresented: Binding(
                    get: { model.presentsMutationError },
                    set: { model.presentsMutationError = $0 }
                ),
                message: { BoardCopy.mutationMessage(for: model.lastMutationError) }
            )
        )
    }
}

extension View {
    func itemConfirmationDialog<Item: Identifiable>(
        _ title: LocalizedStringKey,
        item: Binding<Item?>,
        confirmTitle: LocalizedStringKey,
        attachment: EditorPromptAttachment = .root,
        confirm: @escaping (Item) -> Void,
        onCancel: @escaping () -> Void = {},
        message: @escaping (Item) -> Text
    ) -> some View {
        itemConfirmationDialog(
            item: item,
            title: { _ in title },
            confirmTitle: { _ in confirmTitle },
            attachment: attachment,
            confirm: confirm,
            onCancel: onCancel,
            message: message
        )
    }

    /// Variant whose titles depend on the pending item (e.g. “Serie löschen?” vs. “Termin löschen?”).
    /// Titles are resolved inside the modifier so they always match the presented item.
    func itemConfirmationDialog<Item: Identifiable>(
        item: Binding<Item?>,
        title: @escaping (Item?) -> LocalizedStringKey,
        confirmTitle: @escaping (Item?) -> LocalizedStringKey,
        attachment: EditorPromptAttachment = .root,
        confirm: @escaping (Item) -> Void,
        onCancel: @escaping () -> Void = {},
        message: @escaping (Item) -> Text
    ) -> some View {
        modifier(
            ItemConfirmationDialogModifier(
                titleProvider: title,
                item: item,
                confirmTitleProvider: confirmTitle,
                attachment: attachment,
                confirm: confirm,
                onCancel: onCancel,
                message: message
            )
        )
    }

    /// Bool-based confirmation whose chrome follows `EditorPromptAttachment`
    /// (`.sheet` → macOS alert / iOS action sheet; `.root` → confirmation dialog).
    func promptConfirmation<Actions: View, Message: View>(
        _ title: LocalizedStringKey,
        isPresented: Binding<Bool>,
        attachment: EditorPromptAttachment,
        @ViewBuilder actions: @escaping () -> Actions,
        @ViewBuilder message: @escaping () -> Message
    ) -> some View {
        modifier(
            PromptConfirmationModifier(
                title: title,
                isPresented: isPresented,
                attachment: attachment,
                actions: actions,
                message: message
            )
        )
    }
}

struct ItemConfirmationDialogModifier<Item: Identifiable>: ViewModifier {
    let titleProvider: (Item?) -> LocalizedStringKey
    @Binding var item: Item?
    let confirmTitleProvider: (Item?) -> LocalizedStringKey
    let attachment: EditorPromptAttachment
    let confirm: (Item) -> Void
    let onCancel: () -> Void
    let message: (Item) -> Text

    @State private var isPresented = false
    @State private var didConfirm = false

    private var title: LocalizedStringKey { titleProvider(item) }
    private var confirmTitle: LocalizedStringKey { confirmTitleProvider(item) }

    func body(content: Content) -> some View {
        switch attachment {
        case .root:
            rootPresentation(content: content)
        case .sheet:
            sheetPresentation(content: content)
        }
    }

    @ViewBuilder
    private func rootPresentation(content: Content) -> some View {
        #if os(iOS)
        // iPhone: the iOS 27 `item:` confirmation dialog omitted Cancel and
        // aborted when a compact NavigationStack still pointed at a deleted project.
        content
            .onChange(of: item != nil) {
                isPresented = item != nil
            }
            .confirmationDialog(
                title,
                isPresented: $isPresented,
                titleVisibility: .visible,
                presenting: item
            ) { value in
                destructiveActions(for: value)
            } message: { value in
                message(value)
            }
            .onChange(of: isPresented) {
                handleDismissIfNeeded()
            }
        #else
        if #available(macOS 27, *) {
            content
                .confirmationDialog(title, item: $item, titleVisibility: .visible) { value in
                    Button(confirmTitle, role: .destructive) {
                        confirm(value)
                    }
                    Button("Abbrechen", role: .cancel) {
                        onCancel()
                    }
                } message: { value in
                    message(value)
                }
        } else {
            content
                .onChange(of: item != nil) {
                    isPresented = item != nil
                }
                .confirmationDialog(
                    title,
                    isPresented: $isPresented,
                    titleVisibility: .visible,
                    presenting: item
                ) { value in
                    destructiveActions(for: value)
                } message: { value in
                    message(value)
                }
                .onChange(of: isPresented) {
                    handleDismissIfNeeded()
                }
        }
        #endif
    }

    @ViewBuilder
    private func sheetPresentation(content: Content) -> some View {
        content
            .onChange(of: item != nil) {
                isPresented = item != nil
            }
            #if os(macOS)
            .alert(
                title,
                isPresented: $isPresented,
                presenting: item
            ) { value in
                destructiveActions(for: value)
            } message: { value in
                message(value)
            }
            #else
            .confirmationDialog(
                title,
                isPresented: $isPresented,
                titleVisibility: .visible,
                presenting: item
            ) { value in
                destructiveActions(for: value)
            } message: { value in
                message(value)
            }
            #endif
            .onChange(of: isPresented) {
                handleDismissIfNeeded()
            }
    }

    @ViewBuilder
    private func destructiveActions(for value: Item) -> some View {
        Button(confirmTitle, role: .destructive) {
            didConfirm = true
            confirm(value)
        }
        Button("Abbrechen", role: .cancel) {}
    }

    private func handleDismissIfNeeded() {
        guard isPresented == false else { return }
        item = nil
        if didConfirm == false {
            onCancel()
        }
        didConfirm = false
    }
}

private struct PromptConfirmationModifier<Actions: View, Message: View>: ViewModifier {
    let title: LocalizedStringKey
    @Binding var isPresented: Bool
    let attachment: EditorPromptAttachment
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let message: () -> Message

    func body(content: Content) -> some View {
        switch attachment {
        case .sheet:
            #if os(macOS)
            content
                .alert(title, isPresented: $isPresented) {
                    actions()
                } message: {
                    message()
                }
            #else
            content
                .confirmationDialog(
                    title,
                    isPresented: $isPresented,
                    titleVisibility: .visible
                ) {
                    actions()
                } message: {
                    message()
                }
            #endif
        case .root:
            content
                .confirmationDialog(
                    title,
                    isPresented: $isPresented,
                    titleVisibility: .visible
                ) {
                    actions()
                } message: {
                    message()
                }
        }
    }
}

struct MutationAlertModifier: ViewModifier {
    @Binding var isPresented: Bool
    let message: () -> String

    func body(content: Content) -> some View {
        content
            .alert(
                "Änderung nicht möglich",
                isPresented: $isPresented
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message())
            }
    }
}

/// Calm first screen while the app finds out which workspace to open. A spinner only
/// appears after a moment, so a quick start shows no flicker; after the wait the
/// workspace is shown anyway.
struct WorkspaceLaunchPlaceholder: View {
    let onWaitExpired: () -> Void

    @State private var showsProgress = false

    var body: some View {
        ProgressView()
            .opacity(showsProgress ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background)
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                showsProgress = true
                try? await Task.sleep(for: .milliseconds(1500))
                onWaitExpired()
            }
    }
}

extension View {
    /// Shows changes from other devices as soon as iCloud has brought them in or Core Data
    /// committed a remote change to the active cloud store.
    func reloadsAfterCloudImport(
        isCloudActive: @escaping @MainActor () -> Bool,
        activeStoreURL: @escaping @MainActor () -> URL?,
        _ reload: @escaping () -> Void
    ) -> some View {
        onReceive(
            WorkspaceSyncEvents.incomingReloadPublisher(
                isCloudActive: isCloudActive,
                activeStoreURL: activeStoreURL
            )
        ) { _ in
            reload()
        }
    }

    /// Shows what Siri, Shortcuts, a widget or the menu bar changed while this window is open.
    /// The window's own edits are already on screen and are not reloaded again.
    func reloadsAfterIntegrationChange(
        in feed: WorkspaceChangeFeed,
        _ reload: @escaping () -> Void
    ) -> some View {
        onChange(of: feed.revision) {
            if feed.lastEvent?.source == .integration {
                reload()
            }
        }
    }

    /// Pull down to reload on iPhone and iPad; on the Mac, ⌘R reloads. A reload that worked is
    /// confirmed for a moment, because the system spinner is gone before it is seen.
    @ViewBuilder
    func workspacePullToRefresh(
        _ reload: @escaping @MainActor () -> Void,
        succeeded: @escaping @MainActor () -> Bool
    ) -> some View {
        #if os(iOS)
        modifier(WorkspacePullToRefresh(reload: reload, succeeded: succeeded))
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct WorkspacePullToRefresh: ViewModifier {
    let reload: @MainActor () -> Void
    let succeeded: @MainActor () -> Bool
    /// Changes with every confirmed reload, so pulling again restarts the timer.
    @State private var confirmation: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .refreshable {
                reload()
                // A failed reload shows its own message and is not confirmed.
                if succeeded() {
                    confirmation = UUID()
                }
            }
            // In the bar, so it covers neither a large title nor the first row.
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if confirmation != nil {
                        RefreshConfirmationBanner()
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9)))
                    }
                }
            }
            .animation(.snappy, value: confirmation)
            .task(id: confirmation) {
                guard confirmation != nil else { return }
                AccessibilityNotification.Announcement(
                    String(localized: "Aktualisiert", comment: "Confirmation after pulling down to reload the workspace.")
                ).post()
                do {
                    try await Task.sleep(for: .seconds(1.6))
                    confirmation = nil
                } catch {
                    // Cancelled because a newer reload replaced this confirmation.
                }
            }
    }
}

/// Says that pulling down reloaded the workspace. The check mark is green and the word stands
/// beside it, so the state does not rest on colour alone (Design.md).
private struct RefreshConfirmationBanner: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.boardifyColumn(.green))
            Text("Aktualisiert", comment: "Confirmation after pulling down to reload the workspace.")
                .foregroundStyle(.boardifyInk)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.boardifyCard, in: .capsule)
        .overlay {
            Capsule().strokeBorder(.boardifyLine, lineWidth: BoardifyMetrics.hairline)
        }
        .allowsHitTesting(false)
        // VoiceOver hears the announcement; the banner is gone before it could be focused.
        .accessibilityHidden(true)
    }
}
#endif

extension View {
    /// Speaks a status text that appears without the focus moving there. `attempt` counts the
    /// actions that can end in this text: a second try that fails the same way leaves the text
    /// as it is, and is still said again.
    func announcesStatus(_ message: String?, attempt: Int = 0) -> some View {
        onChange(of: AnnouncedStatus(message: message, attempt: attempt)) {
            if let message {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }
}

private struct AnnouncedStatus: Equatable {
    let message: String?
    let attempt: Int
}

/// Texts shared by the board surfaces.
enum BoardCopy {
    static var defaultColumnTitles: BoardDefaultColumnTitles {
        BoardDefaultColumnTitles(
            first: String(localized: "Offen", comment: "Default title of the first board column when creating a project."),
            second: String(localized: "In Arbeit", comment: "Default title of the middle board column when creating a project."),
            completion: String(localized: "Erledigt", comment: "Default title of the completion board column when creating a project.")
        )
    }

    static func mutationMessage(for error: BoardRepositoryError?) -> String {
        switch error {
        case .invalidProjectTitle, .invalidColumnTitle, .invalidTaskTitle, .invalidTagName, .invalidSubtaskTitle, .invalidNoteTitle, .invalidEventTitle:
            String(localized: "Der Titel darf nicht leer sein.", comment: "Validation error when a project, column, task, tag, subtask, note, or event title is blank.")
        case .bodyTooLong:
            String(localized: "Der Text ist zu lang.", comment: "Validation error when note markdown or event details exceed the repository limit.")
        case .invalidEventTimeRange:
            String(localized: "Das Enddatum muss am oder nach dem Beginn liegen.", comment: "Validation error when an event ends before it starts.")
        case .invalidRecurrence:
            String(localized: "Diese Wiederholung wird nicht unterstützt.", comment: "Validation error when a recurrence value is outside the supported set.")
        case .taskAlreadyCompleted:
            String(localized: "Die Aufgabe wurde bereits an anderer Stelle erledigt. Die Ansicht ist jetzt aktuell.", comment: "Completing in Today refused because the task was already completed elsewhere.")
        case .completionUndoConflict:
            String(localized: "Die Aufgabe wurde inzwischen geändert. Widerrufen ist nicht mehr möglich; der aktuelle Stand bleibt erhalten.", comment: "Undo in Today refused because the task changed after it was completed.")
        case .noteNotFound, .eventNotFound:
            String(localized: "Der Eintrag wurde nicht gefunden. Bitte aktualisiere die Ansicht.", comment: "Mutation error when a note or event no longer exists.")
        case .invalidTagColor:
            String(localized: "Diese Tagfarbe ist nicht verfügbar.", comment: "Validation error when a tag color is outside the allowed palette.")
        case .titleTooLong:
            String(localized: "Der Titel ist zu lang.", comment: "Validation error when a title exceeds the repository limit.")
        case .transferInProgress:
            String(localized: "Während der Kopie in den Apple-Workspace kannst du das Board nicht ändern.", comment: "Board mutation blocked because a local-to-Apple copy is running.")
        case .backupInProgress:
            String(localized: "Solange Starboard ein Backup schreibt oder wiederherstellt, kannst du nichts ändern.", comment: "Shown while a backup is being written or restored: nothing can be edited until it is done.")
        case .readOnlySession:
            String(localized: "Das Board ist gerade schreibgeschützt.", comment: "Board mutation blocked because the session is read-only.")
        case .attachmentTooLarge:
            String(localized: "Die Datei ist größer als 25 MB und kann nicht angehängt werden.", comment: "Attachment refused because it exceeds the 25 MB limit.")
        case .attachmentUnavailable:
            String(localized: "Dieser Anhang wird noch aus iCloud geladen. Versuche es gleich noch einmal.", comment: "Attachment bytes have not been downloaded from iCloud yet.")
        case .attachmentImportFailed:
            String(localized: "Die Datei konnte nicht gelesen werden. Prüfe, ob sie noch verfügbar ist.", comment: "Reading a chosen file or photo for an attachment failed.")
        case .attachmentProfileChanged:
            String(localized: "Der Anhang wurde nicht gespeichert, weil inzwischen ein anderes Profil aktiv ist. Füge ihn dort erneut hinzu, wo du ihn brauchst.", comment: "An attachment import finished after the user switched between local and Apple profile, so it was not stored.")
        case .attachmentNotFound:
            String(localized: "Der Anhang wurde nicht gefunden. Bitte aktualisiere die Ansicht.", comment: "Attachment no longer exists.")
        case .columnDestinationRequired:
            String(localized: "Wähle eine Zielspalte für die Karten, bevor du diese Spalte löschst.", comment: "Validation error when deleting a column that still has tasks without a destination.")
        case .none:
            String(localized: "Die Änderung konnte nicht gespeichert werden. Bitte versuche es erneut.", comment: "Generic board mutation failure.")
        default:
            String(localized: "Die Änderung konnte nicht gespeichert werden. Bitte versuche es erneut.", comment: "Generic board mutation failure.")
        }
    }
}

// MARK: - Task inspector

/// Shows the open task in the inspector next to a project. It follows `taskBeingEdited` alone:
/// the system hides the inspector for a moment when it switches between column and overlay, on
/// rotating the iPad, and that shows it again; the task closes only through `showTask(nil)`.
struct TaskInspectorModifier<Inspector: View>: ViewModifier {
    let model: BoardWorkspaceModel
    /// The whole split layout's width: rotating the iPad changes it, the inspector itself does not.
    let splitWidth: CGFloat
    @ViewBuilder let inspector: () -> Inspector

    @State private var isPresented = false

    /// A width jump this large switches the inspector between column and overlay, as rotating the
    /// iPad does; dragging a Mac window changes the width in far smaller steps.
    private static var layoutJump: CGFloat { 100 }

    /// Today keeps an open task for later, without showing it.
    private var showsTask: Bool {
        model.taskBeingEdited != nil && model.rootDestination?.projectID != nil
    }

    func body(content: Content) -> some View {
        content
            // After a jump between column and overlay the system may leave the inspector hidden
            // while it counts as shown; showing it anew brings the open task back.
            .onChange(of: splitWidth) { oldWidth, newWidth in
                guard oldWidth > 0, abs(newWidth - oldWidth) > Self.layoutJump, showsTask else { return }
                isPresented = false
                Task { @MainActor in isPresented = showsTask }
            }
            .inspector(isPresented: $isPresented) {
                inspector()
                    .inspectorColumnWidth(min: 320, ideal: 400, max: 560)
                    #if os(macOS)
                    .resizeGrip(on: .leading)
                    #endif
            }
            .onChange(of: showsTask, initial: true) {
                isPresented = showsTask
            }
            .onChange(of: isPresented) {
                guard isPresented == false, showsTask else { return }
                // Presenting again in the same update would be ignored.
                Task { @MainActor in isPresented = showsTask }
            }
    }
}

// MARK: - Rating request

private struct ReviewRequestModifier: ViewModifier {
    let prompt: ReviewPromptController?
    let appearsActive: Bool
    @Environment(\.requestReview) private var requestReview

    func body(content: Content) -> some View {
        content.task(id: prompt?.isRequestPending == true && appearsActive) {
            guard let prompt, prompt.isRequestPending, appearsActive else { return }
            // Lets the completed card settle first; the system decides whether the dialog shows.
            guard (try? await Task.sleep(for: .seconds(1.5))) != nil, prompt.isRequestPending else { return }
            prompt.requestWasHandled()
            requestReview()
        }
    }
}

extension View {
    /// Only the frontmost window asks, and only once for all windows.
    func requestsReview(from prompt: ReviewPromptController?, appearsActive: Bool) -> some View {
        modifier(ReviewRequestModifier(prompt: prompt, appearsActive: appearsActive))
    }
}
