import BoardifyCore
import SwiftUI

// The task detail in "Tinte & Signal" (Design.md, M7 slice 0d-4): check circle and title,
// the key-value grid PRIORITÄT · FÄLLIG AM · SPALTE · PROJEKT, the description, steps, tags,
// attachments and "Aufgabe löschen …", flat on paper with hairlines and section rules. A scroll
// view rather than a plain `List`: the Mac list stopped with a fatal error on these rows.
// The host places it (Design.md): pushed as its own screen on the iPhone, in the inspector on
// iPad and Mac. The typed texts live in `BoardWorkspaceModel.taskDrafts`, and every way out goes
// through `showTask(_:)`, so switching or closing saves them first or keeps them open.

struct TaskDetailView: View {
    let task: WorkspaceTaskValue
    let model: BoardWorkspaceModel
    let attachments: BoardAttachmentsModel
    let isEnabled: Bool

    @State private var closesAfterDiscard = false
    @State private var showsDeletionFailure = false
    @State private var showsTagPicker = false
    @State private var subtaskBeingEdited: SubtaskValue?
    @State private var taskPendingDeletion: WorkspaceTaskValue?
    @State private var attachmentUI = AttachmentPresentationState()
    @State private var attachmentPresentationID = UUID()
    @FocusState private var focusedField: TaskDetailField?

    init(
        task: WorkspaceTaskValue,
        model: BoardWorkspaceModel,
        attachments: BoardAttachmentsModel,
        isEnabled: Bool
    ) {
        self.task = task
        self.model = model
        self.attachments = attachments
        self.isEnabled = isEnabled
    }

    private var columns: [BoardColumnPresentation] { model.columns }

    private var refusals: [TaskTextField: BoardRepositoryError] { model.taskDrafts?.refusals ?? [:] }

    private var hasUnsavedText: Bool { model.taskDrafts?.hasUnsavedText(comparedTo: task) ?? false }

    private func draft(_ field: TaskTextField) -> Binding<String> {
        Binding(
            get: {
                switch field {
                case .title: model.taskDrafts?.title ?? task.title
                case .details: model.taskDrafts?.details ?? task.details ?? ""
                }
            },
            set: { value in
                switch field {
                case .title: model.taskDrafts?.title = value
                case .details: model.taskDrafts?.details = value
                }
            }
        )
    }

    /// One sentence per refused draft; both refused can have different reasons.
    private var refusalMessage: String {
        let order: [TaskTextField] = [.title, .details]
        let messages = order.compactMap { refusals[$0] }.map(BoardCopy.mutationMessage(for:))
        return messages.reduce(into: [String]()) { if $0.contains($1) == false { $0.append($1) } }.joined(separator: " ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TaskDetailHeader(
                    title: draft(.title),
                    isCompleted: task.completedAt != nil,
                    isEnabled: isEnabled,
                    focusedField: $focusedField,
                    onToggleCompleted: {
                        model.setTaskCompleted(id: task.id, isCompleted: task.completedAt == nil)
                    }
                )
                .taskDetailRow(separator: .visible, top: 8, bottom: 16)

                TaskPropertyRows(
                    task: task,
                    columns: columns,
                    projectTitle: model.board?.project.title,
                    isEnabled: isEnabled,
                    onSetPriority: { model.setTaskPriority(id: task.id, priority: $0) },
                    onSetDueDate: { model.setTaskDueDate(id: task.id, dueOn: $0) },
                    onMoveToColumn: { model.moveTaskToColumn(id: task.id, columnID: $0) }
                )

                TaskDescriptionField(
                    text: draft(.details),
                    isEnabled: isEnabled,
                    focusedField: $focusedField
                )
                .taskDetailRow(top: 16, bottom: 8)

                TaskStepsSection(
                    taskID: task.id,
                    subtasks: model.subtasks(for: task.id),
                    isEnabled: isEnabled,
                    focusedField: $focusedField,
                    onToggle: { model.setSubtaskCompleted(id: $0.id, isCompleted: !$0.isCompleted) },
                    onRename: { subtaskBeingEdited = $0 },
                    onShift: { model.shiftSubtask(id: $0.id, direction: $1) },
                    onDelete: { model.deleteSubtask(id: $0.id) },
                    onAdd: { title in
                        model.createSubtask(taskID: task.id, title: title)
                        return model.lastMutationError == nil
                    }
                )

                TaskTagChips(
                    tags: model.tags(for: task.id).map(\.tag),
                    isEnabled: isEnabled,
                    onOpenPicker: { showsTagPicker = true },
                    onRemove: { model.unassignTag(taskID: task.id, tagID: $0.id) }
                )

                TaskDetailSectionHeader(
                    title: Text("ANHÄNGE", comment: "Section label in the task detail, spelled in capitals."),
                    trailing: Text("BIS 25 MB", comment: "Task detail: attachment size limit next to the section label, spelled in capitals.")
                )
                AttachmentListRows(model: attachments, isEnabled: isEnabled, state: $attachmentUI)
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .taskDetailRow(separator: .visible, top: 10, bottom: 10)

                Button(role: .destructive) {
                    taskPendingDeletion = task
                } label: {
                    Text("Aufgabe löschen …")
                        .font(.body.weight(.semibold))
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(isEnabled ? Color.boardifyDanger : Color.boardifyInkSecondary)
                        #if os(iOS)
                        // The whole row takes the tap, not only the words.
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                        #endif
                }
                .buttonStyle(.borderless)
                .disabled(isEnabled == false)
                // On the button, so the question opens where it was asked.
                .itemConfirmationDialog(
                    "Aufgabe löschen?",
                    item: $taskPendingDeletion,
                    confirmTitle: "Aufgabe löschen",
                    attachment: EditorPromptPolicy.attachment(for: .sheetDelete)
                ) { task in
                    // The detail closes once the task is gone; typed text stays otherwise.
                    if model.deleteTask(id: task.id) == false {
                        showsDeletionFailure = true
                    }
                } message: { task in
                    Text(
                        "„\(task.title)“ wird entfernt. Das lässt sich nicht rückgängig machen.",
                        comment: "Confirmation message before deleting a task. The interpolated value is the task title."
                    )
                }
                #if os(iOS)
                // The taller tap area replaces part of the spacing, so the row keeps its height.
                .taskDetailRow(top: BoardifyMetrics.sectionSpacing - 11, bottom: BoardifyMetrics.sectionSpacing - 11)
                #else
                .taskDetailRow(top: BoardifyMetrics.sectionSpacing, bottom: BoardifyMetrics.sectionSpacing)
                #endif
            }
            .padding(.horizontal, BoardifyMetrics.pageMargin)
        }
        .background(.boardifyPaper)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Aufgabe")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") {
                    // Both texts are saved on their own; a refused one keeps the task open.
                    if model.showTask(nil) == false {
                        closesAfterDiscard = true
                    }
                }
                .accessibilityLabel("Fertig")
            }
        }
        .onChange(of: focusedField) { oldField, _ in
            switch oldField {
            case .title: model.commitTaskDraft(.title)
            case .details: model.commitTaskDraft(.details)
            case .newSubtask, .none: break
            }
        }
        // Unsaved text must not be lost by going back or swiping the detail away; "Fertig"
        // saves it or explains why it cannot.
        .interactiveDismissDisabled(hasUnsavedText)
        #if os(iOS)
        .navigationBarBackButtonHidden(hasUnsavedText)
        #endif
        .alert(
            "Änderung nicht möglich",
            isPresented: Binding(
                get: { refusals.isEmpty == false },
                set: { if $0 == false { model.taskDrafts?.keepEditing() } }
            )
        ) {
            // Discarding is always possible, also when the workspace turned read-only.
            Button("Verwerfen", role: .destructive, action: discardRefusedDraft)
            if isEnabled {
                Button("Weiter bearbeiten", role: .cancel) {
                    closesAfterDiscard = false
                }
            } else {
                Button("OK", role: .cancel) {
                    closesAfterDiscard = false
                }
            }
        } message: {
            Text(refusalMessage)
        }
        .alert("Änderung nicht möglich", isPresented: $showsDeletionFailure) {
            Button("OK", role: .cancel) {
                // Shown here; the board must not repeat it once the detail closes.
                model.presentsMutationError = false
            }
        } message: {
            Text(BoardCopy.mutationMessage(for: model.lastMutationError))
        }
        .attachmentPresentation(model: attachments, isEnabled: isEnabled, state: $attachmentUI)
        .sheet(isPresented: $showsTagPicker) {
            TaskTagPickerSheet(taskID: task.id, model: model, isEnabled: isEnabled)
        }
        .sheet(item: $subtaskBeingEdited) { subtask in
            EditSubtaskSheet(subtask: subtask, isEnabled: isEnabled) { title in
                model.renameSubtask(id: subtask.id, title: title)
                subtaskBeingEdited = nil
            }
        }
        #if os(macOS)
        // On the Mac a new step can be typed right away. iPhone and iPad would raise
        // the on-screen keyboard over half of the detail, so there the field waits for a tap.
        .onAppear { focusedField = .newSubtask }
        #endif
        .task(id: task.id) { attachments.show(owner: .task(task.id), presentationID: attachmentPresentationID) }
        .onDisappear { attachments.hide(presentationID: attachmentPresentationID) }
    }

    /// Drops every text that cannot be saved and closes the detail if "Fertig" asked for it;
    /// the texts already saved stay saved.
    private func discardRefusedDraft() {
        model.discardRefusedTaskDrafts()
        focusedField = nil
        if closesAfterDiscard {
            model.showTask(nil)
        }
        closesAfterDiscard = false
    }
}

enum TaskDetailField: Hashable {
    case title
    case details
    case newSubtask
}


// MARK: - Rows

enum TaskDetailMetrics {
    /// Keeps the property values an even height, whether they hold a menu or plain text. On
    /// iPhone and iPad the value is the tap area of its menu, so it is 44 pt high and the row
    /// adds only a little space around it; the rows stay as tall as before.
    #if os(macOS)
    static let minValueHeight: CGFloat = 22
    /// The space above and below a value inside the grid.
    static let rowInset: CGFloat = 5
    /// The space between the grid and the hairlines around it.
    static let gridEdgeInset: CGFloat = 12
    /// The space above and below a value in a sheet's row.
    static let sheetRowInset: CGFloat = 6
    #else
    static let minValueHeight: CGFloat = 44
    static let rowInset: CGFloat = 1
    static let gridEdgeInset: CGFloat = 8
    static let sheetRowInset: CGFloat = 2
    #endif
}

extension View {
    /// A row of the task detail: full width on paper with its vertical spacing and, where
    /// asked, a hairline below. Applied to a view with several rows, it styles each of them.
    func taskDetailRow(separator: Visibility = .hidden, top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        padding(.top, top)
            .padding(.bottom, bottom)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) {
                if separator == .visible {
                    Rectangle()
                        .fill(.boardifyLine)
                        .frame(height: BoardifyMetrics.hairline)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// A section rule as its own row, with the gap to the previous section above it.
struct TaskDetailSectionHeader: View {
    let title: Text
    var trailing: Text?

    var body: some View {
        SectionHeader(title: title, count: trailing)
            .taskDetailRow(top: BoardifyMetrics.sectionSpacing, bottom: 4)
    }
}

/// The 26 pt check circle and the title in large type; a done title is struck through.
private struct TaskDetailHeader: View {
    @Binding var title: String
    let isCompleted: Bool
    let isEnabled: Bool
    var focusedField: FocusState<TaskDetailField?>.Binding
    let onToggleCompleted: () -> Void

    #if os(macOS)
    private let hitPadding: CGFloat = 4
    #else
    /// Grows the circle's tap area to 44 pt without moving it.
    private let hitPadding: CGFloat = 9
    #endif

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Button(action: onToggleCompleted) {
                CheckCircle(isDone: isCompleted, diameter: 26)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 8 }
                    .padding(hitPadding)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(-hitPadding)
            .disabled(isEnabled == false)
            .accessibilityLabel(
                isCompleted
                    ? Text("„\(title)“ als offen markieren", comment: "VoiceOver label of the check circle on a done board card. The value is the task title.")
                    : Text("„\(title)“ als erledigt markieren")
            )

            TextField(
                "Aufgabentitel",
                text: $title,
                prompt: Text("Was steht an?").foregroundStyle(.boardifyInkSecondary),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.boardifySignalTitle)
            .strikethrough(isCompleted)
            .foregroundStyle(isCompleted ? Color.boardifyInkSecondary : Color.boardifyInk)
            .focused(focusedField, equals: .title)
            .submitLabel(.done)
            .onSubmit { focusedField.wrappedValue = nil }
            .onChange(of: title) {
                // A title is a single line: Return ends editing instead of adding a line.
                if title.contains(where: \.isNewline) {
                    title = String(title.map { $0.isNewline ? " " : $0 })
                    focusedField.wrappedValue = nil
                }
            }
            .disabled(isEnabled == false)
            .accessibilityLabel("Aufgabentitel")
        }
    }
}

/// PRIORITÄT · FÄLLIG AM · SPALTE · PROJEKT, one row each, between two hairlines.
private struct TaskPropertyRows: View {
    let task: WorkspaceTaskValue
    let columns: [BoardColumnPresentation]
    let projectTitle: String?
    let isEnabled: Bool
    let onSetPriority: (TaskPriority) -> Void
    let onSetDueDate: (Date?) -> Void
    let onMoveToColumn: (UUID) -> Void

    var body: some View {
        TaskPropertyRow(label: Text("PRIORITÄT", comment: "Task detail property label, spelled in capitals.")) {
            TaskPriorityMenu(priority: task.priority, isEnabled: isEnabled, onSelect: onSetPriority)
        }
        .taskDetailRow(top: TaskDetailMetrics.gridEdgeInset, bottom: TaskDetailMetrics.rowInset)

        TaskPropertyRow(label: Text("FÄLLIG AM", comment: "Task detail property label, spelled in capitals.")) {
            TaskDueDateButton(dueAt: task.dueAt, isEnabled: isEnabled, onSetDueDate: onSetDueDate)
        }
        .taskDetailRow(top: TaskDetailMetrics.rowInset, bottom: TaskDetailMetrics.rowInset)

        if let columnIndex = columns.firstIndex(where: { $0.id == task.columnID }) {
            TaskPropertyRow(label: Text("SPALTE", comment: "Task detail property label, spelled in capitals.")) {
                TaskColumnMenu(
                    columns: columns,
                    currentIndex: columnIndex,
                    isEnabled: isEnabled,
                    onSelect: onMoveToColumn
                )
            }
            .taskDetailRow(top: TaskDetailMetrics.rowInset, bottom: TaskDetailMetrics.rowInset)
        }

        TaskPropertyRow(label: Text("PROJEKT", comment: "Task detail property label, spelled in capitals.")) {
            Text(projectTitle ?? "")
                .foregroundStyle(.boardifyInk)
                .frame(maxWidth: .infinity, minHeight: TaskDetailMetrics.minValueHeight, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .taskDetailRow(separator: .visible, top: TaskDetailMetrics.rowInset, bottom: TaskDetailMetrics.gridEdgeInset)
    }
}

/// A label in SF Mono capitals in a fixed column and its value; at accessibility sizes the
/// value moves under the label.
struct TaskPropertyRow<Value: View>: View {
    let label: Text
    @ViewBuilder let value: () -> Value

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 96

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            label
                .font(.boardifyMeta)
                .tracking(0.6)
                .foregroundStyle(.boardifyInkSecondary)
                .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading)
            value()
        }
    }
}

/// The value of a property that opens a choice: the value and a chevron in secondary ink.
struct TaskPropertyValueLabel<Value: View>: View {
    let isEnabled: Bool
    @ViewBuilder let value: () -> Value

    var body: some View {
        HStack(spacing: 8) {
            value()
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.boardifyInkSecondary)
                .opacity(isEnabled ? 1 : 0)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: TaskDetailMetrics.minValueHeight, alignment: .leading)
        .contentShape(.rect)
    }
}

struct TaskPriorityMenu: View {
    let priority: TaskPriority
    let isEnabled: Bool
    let onSelect: (TaskPriority) -> Void

    var body: some View {
        Menu {
            Picker(
                "Priorität",
                selection: Binding(get: { priority }, set: { onSelect($0) })
            ) {
                Text("Keine").tag(TaskPriority.none)
                Text("Niedrig").tag(TaskPriority.low)
                Text("Mittel").tag(TaskPriority.medium)
                Text("Hoch").tag(TaskPriority.high)
            }
            .pickerStyle(.inline)
        } label: {
            TaskPropertyValueLabel(isEnabled: isEnabled) {
                if let short = priority.shortLabel {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        PriorityMark(priority: priority)
                        Text(verbatim: short)
                            .font(.body.monospaced().weight(.semibold))
                        Text(verbatim: "·")
                            .foregroundStyle(.boardifyInkSecondary)
                        Text(priority.wordLabel)
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(.boardifyInk)
                } else {
                    Text("Keine")
                        .foregroundStyle(.boardifyInkSecondary)
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(isEnabled == false)
        .accessibilityLabel("Priorität")
        .accessibilityValue(priority.spokenLabel ?? String(localized: "Keine"))
    }
}

/// The due day as a date with the card's badge ("−1 T", HEUTE, MORGEN); a tap opens a popover
/// with the switch and the calendar.
struct TaskDueDateButton: View {
    let dueAt: Date?
    let isEnabled: Bool
    let onSetDueDate: (Date?) -> Void

    @State private var showsPicker = false

    var body: some View {
        let due = BoardCardDue(dueAt: dueAt, now: Date(), calendar: .current)
        Button {
            showsPicker = true
        } label: {
            TaskPropertyValueLabel(isEnabled: isEnabled) {
                if let dueAt, let due {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            dateText(dueAt, due: due)
                            badge(due)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            dateText(dueAt, due: due)
                            badge(due)
                        }
                    }
                } else {
                    Text("Kein Datum", comment: "Task detail: the task has no due date.")
                        .foregroundStyle(.boardifyInkSecondary)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(isEnabled == false)
        .accessibilityLabel("Fällig am")
        .accessibilityValue(
            due.map(BoardTaskCard.spokenDue) ?? String(localized: "Kein Datum", comment: "Task detail: the task has no due date.")
        )
        .accessibilityHint(Text("Öffnet die Auswahl der Fälligkeit", comment: "VoiceOver hint on the due date in the task detail."))
        // Voice Control users say the visible label.
        .accessibilityInputLabels([Text("Fällig am"), Text("Fälligkeit festlegen")])
        .popover(isPresented: $showsPicker) {
            TaskDueDatePopover(dueAt: dueAt, onSetDueDate: onSetDueDate)
                .presentationCompactAdaptation(.popover)
        }
    }

    private func dateText(_ dueAt: Date, due: BoardCardDue) -> some View {
        let isOverdue = if case .overdue = due { true } else { false }
        let format = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
        let showsYear = Calendar.current.isDate(dueAt, equalTo: Date(), toGranularity: .year) == false
        return Text(dueAt, format: showsYear ? format.year() : format)
            .fontWeight(isOverdue ? .semibold : .regular)
            .foregroundStyle(isOverdue ? Color.boardifyDanger : Color.boardifyInk)
    }

    @ViewBuilder
    private func badge(_ due: BoardCardDue) -> some View {
        if case .day = due {
            EmptyView()
        } else {
            BoardTaskCard.dueText(due)
        }
    }
}

private struct TaskDueDatePopover: View {
    let dueAt: Date?
    let onSetDueDate: (Date?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Switching the due date on starts with today, as when creating a task.
            Toggle(
                "Fällig am",
                isOn: Binding(get: { dueAt != nil }, set: { onSetDueDate($0 ? Date() : nil) })
            )
            .font(.body.weight(.semibold))
            .accessibilityLabel("Fälligkeit festlegen")
            .accessibilityInputLabels([Text("Fällig am"), Text("Fälligkeit festlegen")])

            if dueAt != nil {
                DatePicker(
                    "Fälligkeitsdatum",
                    selection: Binding(get: { dueAt ?? Date() }, set: { onSetDueDate($0) }),
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .labelsHidden()
                .accessibilityLabel("Fälligkeitsdatum")
            }
        }
        .padding(16)
        .frame(minWidth: 300)
        .tint(.boardifyInk)
    }
}

/// The column as its colour line and name; choosing another moves the task there, into the
/// completion column as well.
struct TaskColumnMenu: View {
    let columns: [BoardColumnPresentation]
    let currentIndex: Int
    let isEnabled: Bool
    /// What choosing another column does; the task detail moves the task, a new task has none.
    var hint: Text? = Text("Verschiebt die Aufgabe in eine andere Spalte", comment: "VoiceOver hint on the column in the task detail.")
    let onSelect: (UUID) -> Void

    var body: some View {
        let current = columns[currentIndex].column
        Menu {
            Picker(
                "Spalte",
                selection: Binding(get: { current.id }, set: { onSelect($0) })
            ) {
                ForEach(columns) { column in
                    Text(column.column.title).tag(column.id)
                }
            }
            .pickerStyle(.inline)
        } label: {
            TaskPropertyValueLabel(isEnabled: isEnabled) {
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(Color.boardifyColumn(.forColumn(at: currentIndex, isCompletion: current.role == .completion)))
                        .frame(width: 10, height: BoardifyMetrics.columnRule)
                        .accessibilityHidden(true)
                    Text(current.title)
                        .foregroundStyle(.boardifyInk)
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(isEnabled == false)
        .accessibilityLabel("Spalte")
        .accessibilityValue(current.title)
        .accessibilityHint(hint ?? Text(verbatim: ""))
    }
}

/// The description in body text under the grid; it keeps line breaks.
private struct TaskDescriptionField: View {
    @Binding var text: String
    let isEnabled: Bool
    var focusedField: FocusState<TaskDetailField?>.Binding

    var body: some View {
        TextField(
            "Beschreibung",
            text: $text,
            prompt: Text("Beschreibung hinzufügen", comment: "Placeholder of the task description in the task detail.")
                .foregroundStyle(.boardifyInkSecondary),
            axis: .vertical
        )
        .lineLimit(2...)
        .textFieldStyle(.plain)
        .foregroundStyle(.boardifyInk)
        .focused(focusedField, equals: .details)
        .disabled(isEnabled == false)
        .accessibilityLabel(Text("Beschreibung", comment: "VoiceOver label of the task description field."))
    }
}

extension TaskPriority {
    /// The word after the short label in the task detail: "P1 · Hoch".
    var wordLabel: LocalizedStringKey {
        switch self {
        case .high: "Hoch"
        case .medium: "Mittel"
        case .low: "Niedrig"
        case .none: "Keine"
        }
    }
}

#if DEBUG
/// The task detail alone on the sample workspace, as the inspector column shows it.
/// Built once, so the sample stores outlive every redraw.
@MainActor private let taskDetailPreviewModels: (M2AppleProfileLiveComposition, BoardWorkspaceModel, BoardAttachmentsModel)? = {
    guard let composition = try? M2AppleProfileLiveComposition.makePreview(),
          let taskID = composition.sampleTaskID(titled: "App-Store-Screenshots finalisieren") else { return nil }
    let session = composition.profileSession
    let model = BoardWorkspaceModel(session: session, selectionStore: composition.projectSelectionStore)
    model.reload()
    guard model.openTask(id: taskID) else { return nil }
    return (composition, model, BoardAttachmentsModel(session: session))
}()

@MainActor
private func taskDetailPreview() -> some View {
    Group {
        if let (_, model, attachments) = taskDetailPreviewModels, let task = model.taskBeingEdited {
            NavigationStack {
                TaskDetailView(task: task, model: model, attachments: attachments, isEnabled: true)
            }
        }
    }
    #if os(macOS)
    .frame(width: 400, height: 1100)
    #endif
}

// The task as the inspector of a wide window, with the row for dropped files on iPad.
#Preview("Aufgabe") {
    taskDetailPreview()
        .environment(\.boardifyShowsWideLayout, true)
}

// The task as the iPhone's own screen, without that row.
#Preview("Aufgabe – schmal") {
    taskDetailPreview()
}

#Preview("Aufgabe, dunkel") {
    taskDetailPreview()
        .preferredColorScheme(.dark)
}
#endif
