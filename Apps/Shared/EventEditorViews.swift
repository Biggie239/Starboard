import BoardifyCore
import SwiftUI

// The event editor on paper, the names of its recurrence choices and how the calendar and
// Today present it with their discard and delete prompts.

extension BoardEventRecurrenceChoice {
    var title: LocalizedStringResource {
        switch self {
        case .none:
            LocalizedStringResource("Keine", comment: "Recurrence option: event does not repeat.")
        case .daily:
            LocalizedStringResource("Täglich", comment: "Recurrence option: every day.")
        case .weekly:
            LocalizedStringResource("Wöchentlich", comment: "Recurrence option: every week.")
        case .monthly:
            LocalizedStringResource("Monatlich", comment: "Recurrence option: every month.")
        case .yearly:
            LocalizedStringResource("Jährlich", comment: "Recurrence option: every year.")
        case .unsupported:
            LocalizedStringResource("Nicht unterstützt (beibehalten)", comment: "Recurrence option that keeps a recurrence this app version cannot edit.")
        }
    }

    static func label(for recurrence: BoardRecurrence) -> LocalizedStringResource {
        switch recurrence {
        case .none: BoardEventRecurrenceChoice.none.title
        case .daily: BoardEventRecurrenceChoice.daily.title
        case .weekly: BoardEventRecurrenceChoice.weekly.title
        case .monthly: BoardEventRecurrenceChoice.monthly.title
        case .yearly: BoardEventRecurrenceChoice.yearly.title
        case .unknown(let raw): BoardEventRecurrenceChoice.unsupported(raw: raw).title
        }
    }
}

struct EventEditorSheet: View {
    @Bindable var editor: BoardEventEditorModel
    let isEnabled: Bool
    let onSave: () -> Void
    let onCancel: () -> Void
    /// The event waiting for the delete question; the question opens at the delete button.
    @Binding var eventPendingDeletion: CalendarEventValue?
    let onConfirmDelete: () -> Void

    var body: some View {
        BoardifySheet(
            title: Text(navigationTitle),
            cancelTitle: "Abbrechen",
            confirmTitle: "Sichern",
            confirmDisabled: isEnabled == false,
            onCancel: onCancel,
            onConfirm: onSave
        ) {
            VStack(alignment: .leading, spacing: 0) {
                TextField(
                    "Titel",
                    text: $editor.title,
                    prompt: Text("Titel", comment: "Placeholder for the event title field.")
                        .foregroundStyle(.boardifyInkSecondary)
                )
                .boardifyField()
                .accessibilityLabel("Titel")
                .padding(.bottom, 8)

                if let seriesStart = editor.seriesStart {
                    Label {
                        Text(
                            "Du bearbeitest die ganze Serie seit \(seriesStart, format: .dateTime.day().month(.wide).year()). Änderungen gelten für alle Termine der Serie.",
                            comment: "Hint in the event editor when a recurring series is edited. The value is the series start date."
                        )
                    } icon: {
                        Image(systemName: "repeat")
                            .accessibilityHidden(true)
                    }
                    .font(.callout)
                    .foregroundStyle(.boardifyInkSecondary)
                    .taskDetailRow(separator: .visible, top: 6, bottom: 12)
                }

                EventScheduleRows(editor: editor)

                BoardifyMenuPickerRow(title: "Wiederholung", selection: $editor.recurrenceChoice) {
                    ForEach(editor.recurrenceChoices, id: \.self) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                if case .unsupported = editor.recurrenceChoice {
                    Text(
                        "Diese Wiederholung stammt aus einer anderen App-Version oder einem anderen Gerät. Sie bleibt erhalten, solange du keine andere wählst.",
                        comment: "Footer explaining a kept, unsupported recurrence in the event editor."
                    )
                    .font(.footnote)
                    .foregroundStyle(.boardifyInkSecondary)
                    .padding(.top, 8)
                }

                SectionHeader(title: Text("DETAILS", comment: "Section label above the event details in the event editor, spelled in capitals."))
                    .padding(.top, BoardifyMetrics.sectionSpacing)
                TextEditor(text: $editor.details)
                    .font(.body)
                    .foregroundStyle(.boardifyInk)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 120)
                    .padding(-4)
                    .boardifyFieldSurface()
                    .accessibilityLabel("Details")
                    .padding(.top, 12)

                if editor.editedEvent != nil, isEnabled {
                    BoardifyDestructiveButton {
                        eventPendingDeletion = editor.editedEvent
                    } label: {
                        if editor.isEditingSeries {
                            Text("Serie löschen", comment: "Deletes a whole recurring event series from the editor.")
                        } else {
                            Text("Termin löschen", comment: "Deletes a single event from the editor.")
                        }
                    }
                    .itemConfirmationDialog(
                        item: $eventPendingDeletion,
                        title: EventDeletionCopy.title(for:),
                        confirmTitle: EventDeletionCopy.confirmTitle(for:),
                        attachment: EditorPromptPolicy.attachment(for: .sheetDelete)
                    ) { _ in
                        onConfirmDelete()
                    } message: { event in
                        EventDeletionCopy.message(for: event)
                    }
                }
            }
            .disabled(isEnabled == false)
        }
        .interactiveDismissDisabled(editor.hasUnsavedChanges)
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }

    private var navigationTitle: LocalizedStringResource {
        if editor.editedEvent == nil {
            return LocalizedStringResource("Termin anlegen")
        }
        if editor.isEditingSeries {
            return LocalizedStringResource("Serie bearbeiten", comment: "Title of the event editor when editing a recurring series.")
        }
        return LocalizedStringResource("Termin bearbeiten", comment: "Title of the event editor when editing a single event.")
    }
}

/// All day, start and end of an event, one row each with a hairline below.
struct EventScheduleRows: View {
    let editor: BoardEventEditorModel

    var body: some View {
        Toggle(
            "Ganztägig",
            isOn: Binding(get: { editor.isAllDay }, set: { editor.setAllDay($0) })
        )
        .boardifySheetRow()
        DatePicker(
            "Beginn",
            selection: Binding(get: { editor.startsAt }, set: { editor.setStart($0) }),
            displayedComponents: editor.isAllDay ? [.date] : [.date, .hourAndMinute]
        )
        .boardifySheetRow()
        if editor.isAllDay {
            DatePicker(
                "Letzter Tag",
                selection: Binding(get: { editor.endsAt }, set: { editor.setEnd($0) }),
                in: editor.startsAt...,
                displayedComponents: [.date]
            )
            .boardifySheetRow()
        } else {
            DatePicker(
                "Ende",
                selection: Binding(get: { editor.endsAt }, set: { editor.setEnd($0) }),
                in: editor.startsAt...,
                displayedComponents: [.date, .hourAndMinute]
            )
            .boardifySheetRow()
        }
    }
}

/// A surface model that owns an event editor and its discard rules (calendar, Today).
@MainActor
protocol EventEditorHost: AnyObject {
    var editor: BoardEventEditorModel { get }
    var canMutate: Bool { get }
    var pendingDiscard: EditorDiscardReason? { get }
    var canContinueEditingAfterDiscardPrompt: Bool { get }
    func saveEditor() -> Bool
    func deleteEditedEvent() -> Bool
    func requestCancelEditor() -> Bool
    func discardEditor()
    func confirmDiscard()
    func cancelDiscard() -> Bool
}

extension BoardCalendarModel: EventEditorHost {}
extension BoardTodayModel: EventEditorHost {}

/// Presents the shared event editor sheet with its sheet-safe discard and delete prompts.
struct EventEditorPresentationModifier<Host: EventEditorHost>: ViewModifier {
    let host: Host
    @Binding var showsEventEditor: Bool
    let onDismiss: () -> Void
    /// Called after the user chose to keep editing following a deferred switch.
    let onContinueEditing: () -> Void

    @State private var showsDiscardPrompt = false
    @State private var discardPromptConfirmed = false
    @State private var editorEventPendingDeletion: CalendarEventValue?

    func body(content: Content) -> some View {
        content
            .onChange(of: host.pendingDiscard) {
                if host.pendingDiscard != nil {
                    showsDiscardPrompt = true
                }
            }
            .sheet(isPresented: $showsEventEditor, onDismiss: {
                if host.editor.isEditing, host.editor.hasUnsavedChanges == false {
                    host.discardEditor()
                }
                onDismiss()
            }) {
                EventEditorSheet(
                    editor: host.editor,
                    isEnabled: host.canMutate,
                    onSave: {
                        if host.saveEditor() {
                            showsEventEditor = false
                        }
                    },
                    onCancel: {
                        if host.requestCancelEditor() {
                            showsDiscardPrompt = true
                        } else {
                            showsEventEditor = false
                        }
                    },
                    eventPendingDeletion: $editorEventPendingDeletion,
                    onConfirmDelete: {
                        if host.deleteEditedEvent() {
                            showsEventEditor = false
                        }
                    }
                )
                .promptConfirmation(
                    "Ungesicherte Änderungen verwerfen?",
                    isPresented: $showsDiscardPrompt,
                    attachment: EditorPromptPolicy.attachment(for: .editorDiscard)
                ) {
                    discardActions
                } message: {
                    discardMessage
                }
                .eventEditorMutationAlerts(editor: host.editor)
            }
            .onChange(of: showsDiscardPrompt) {
                if showsDiscardPrompt == false {
                    if discardPromptConfirmed == false {
                        switch host.pendingDiscard {
                        case .pendingStoreChange:
                            // Store switches cannot unwind — dismissing the prompt discards the draft.
                            host.confirmDiscard()
                            showsEventEditor = false
                        case .pendingProjectChange, .editorCancel, .pendingNoteChange:
                            continueEditingAfterDiscardPrompt()
                        case nil:
                            break
                        }
                    }
                    discardPromptConfirmed = false
                }
            }
    }

    @ViewBuilder
    private var discardActions: some View {
        Button("Verwerfen", role: .destructive) {
            discardPromptConfirmed = true
            host.confirmDiscard()
            showsEventEditor = false
        }
        if host.canContinueEditingAfterDiscardPrompt {
            Button("Weiter bearbeiten", role: .cancel) {
                discardPromptConfirmed = true
                continueEditingAfterDiscardPrompt()
            }
        }
    }

    @ViewBuilder
    private var discardMessage: some View {
        if host.pendingDiscard == .pendingStoreChange {
            Text(
                "Der Workspace hat gewechselt. Ungesicherte Terminänderungen können nicht übernommen werden.",
                comment: "Discard message when a dirty event editor collides with a store/kind switch."
            )
        } else {
            Text(
                "Deine Änderungen an diesem Termin sind noch nicht gesichert.",
                comment: "Confirmation message when dismissing a dirty event editor."
            )
        }
    }

    private func continueEditingAfterDiscardPrompt() {
        guard host.cancelDiscard() else {
            showsDiscardPrompt = true
            return
        }
        onContinueEditing()
    }
}

/// Series-aware wording for event delete confirmations.
enum EventDeletionCopy {
    static func isSeries(_ event: CalendarEventValue?) -> Bool {
        BoardRecurrence.parse(event?.recurrenceValue).isKnownRepeating
    }

    static func title(for event: CalendarEventValue?) -> LocalizedStringKey {
        isSeries(event) ? "Serie löschen?" : "Termin löschen?"
    }

    static func confirmTitle(for event: CalendarEventValue?) -> LocalizedStringKey {
        isSeries(event) ? "Serie löschen" : "Termin löschen"
    }

    static func message(for event: CalendarEventValue) -> Text {
        if isSeries(event) {
            Text(
                "„\(event.title)“ wird mit allen Wiederholungen entfernt. Das lässt sich nicht rückgängig machen.",
                comment: "Confirmation message before deleting a recurring series. The value is the event title."
            )
        } else {
            Text(
                "„\(event.title)“ wird entfernt. Das lässt sich nicht rückgängig machen.",
                comment: "Confirmation message before deleting an event. The value is the event title."
            )
        }
    }
}

/// Calendar surface presentation: the shared editor plus list deletes and project restore.
struct CalendarPresentationModifier: ViewModifier {
    let calendarModel: BoardCalendarModel
    let board: BoardWorkspaceModel
    @Binding var showsEventEditor: Bool
    @Binding var listEventPendingDeletion: CalendarEventValue?
    @Binding var compactNavigation: CompactNavigationState
    let prefersSplitNavigation: Bool
    let onSync: () -> Void

    func body(content: Content) -> some View {
        content
            .modifier(
                EventEditorPresentationModifier(
                    host: calendarModel,
                    showsEventEditor: $showsEventEditor,
                    onDismiss: onSync,
                    onContinueEditing: restoreCalendarSelection
                )
            )
            .itemConfirmationDialog(
                item: $listEventPendingDeletion,
                title: EventDeletionCopy.title(for:),
                confirmTitle: EventDeletionCopy.confirmTitle(for:),
                attachment: EditorPromptPolicy.attachment(for: .listDelete)
            ) { event in
                calendarModel.deleteEvent(id: event.id)
            } onCancel: {
                onSync()
            } message: { event in
                EventDeletionCopy.message(for: event)
            }
            .calendarMutationAlerts(model: calendarModel)
    }

    /// Keeping a draft after a deferred project switch puts the calendar back on its project.
    private func restoreCalendarSelection() {
        guard let projectID = calendarModel.projectID else { return }
        board.selectRootDestination(.project(projectID))
        board.selectProjectSurface(.calendar)
        if prefersSplitNavigation == false {
            compactNavigation.show(.project(projectID))
        }
    }
}

extension View {
    func calendarPresentation(
        calendarModel: BoardCalendarModel,
        board: BoardWorkspaceModel,
        showsEventEditor: Binding<Bool>,
        listEventPendingDeletion: Binding<CalendarEventValue?>,
        compactNavigation: Binding<CompactNavigationState>,
        prefersSplitNavigation: Bool,
        onSync: @escaping () -> Void
    ) -> some View {
        modifier(
            CalendarPresentationModifier(
                calendarModel: calendarModel,
                board: board,
                showsEventEditor: showsEventEditor,
                listEventPendingDeletion: listEventPendingDeletion,
                compactNavigation: compactNavigation,
                prefersSplitNavigation: prefersSplitNavigation,
                onSync: onSync
            )
        )
    }

    func calendarMutationAlerts(model: BoardCalendarModel) -> some View {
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

    func eventEditorMutationAlerts(editor: BoardEventEditorModel) -> some View {
        modifier(
            MutationAlertModifier(
                isPresented: Binding(
                    get: { editor.presentsMutationError },
                    set: { editor.presentsMutationError = $0 }
                ),
                message: { BoardCopy.mutationMessage(for: editor.lastMutationError) }
            )
        )
    }
}
