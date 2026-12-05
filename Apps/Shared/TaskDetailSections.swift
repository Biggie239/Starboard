import BoardifyCore
import SwiftUI

// Steps, tags and the tag picker of the task detail (M7 slice 0d-4).

/// SCHRITTE with the done count, the progress line, one row per step and the field for a new one.
struct TaskStepsSection: View {
    let taskID: UUID
    let subtasks: [SubtaskValue]
    let isEnabled: Bool
    var focusedField: FocusState<TaskDetailField?>.Binding
    let onToggle: (SubtaskValue) -> Void
    let onRename: (SubtaskValue) -> Void
    let onShift: (SubtaskValue, BoardColumnShiftDirection) -> Void
    let onDelete: (SubtaskValue) -> Void
    /// Returns whether the step was saved, so the field empties only then.
    let onAdd: (String) -> Bool

    @State private var newTitle = ""

    /// The plus keeps its place in front of the field at every text size.
    @ScaledMetric(relativeTo: .body) private var plusWidth: CGFloat = 20

    private var doneCount: Int { subtasks.filter(\.isCompleted).count }

    var body: some View {
        VStack(spacing: 6) {
            SectionHeader(
                title: Text("SCHRITTE", comment: "Section label in the task detail, spelled in capitals."),
                count: subtasks.isEmpty ? nil : Text(verbatim: "\(doneCount)/\(subtasks.count)")
            )
            if subtasks.isEmpty == false {
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(.boardifySurface3)
                    Rectangle()
                        .fill(.boardifyInk)
                        .scaleEffect(x: Double(doneCount) / Double(subtasks.count), y: 1, anchor: .leading)
                }
                .frame(height: BoardifyMetrics.progressLine)
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(
            subtasks.isEmpty
                ? Text(verbatim: "")
                : Text("\(doneCount) von \(subtasks.count) Schritten erledigt", comment: "VoiceOver label for subtask progress on a board card.")
        )
        .taskDetailRow(top: BoardifyMetrics.sectionSpacing, bottom: 4)

        ForEach(Array(subtasks.enumerated()), id: \.element.id) { index, subtask in
            TaskStepRow(
                subtask: subtask,
                canMoveUp: isEnabled && index > 0,
                canMoveDown: isEnabled && index < subtasks.count - 1,
                isEnabled: isEnabled,
                onToggle: { onToggle(subtask) },
                onRename: { onRename(subtask) },
                onShift: { onShift(subtask, $0) },
                onDelete: { onDelete(subtask) }
            )
            .taskDetailRow(separator: .visible)
        }

        HStack(spacing: 12) {
            Image(systemName: "plus")
                .font(.body.weight(.semibold))
                .foregroundStyle(.boardifyInkSecondary)
                .frame(width: plusWidth)
                .accessibilityHidden(true)
            TextField(
                "Neuer Schritt",
                text: $newTitle,
                prompt: Text("Schritt hinzufügen").foregroundStyle(.boardifyInkSecondary)
            )
            .textFieldStyle(.plain)
            .foregroundStyle(.boardifyInk)
            .focused(focusedField, equals: .newSubtask)
            .disabled(isEnabled == false)
            .accessibilityLabel("Neuer Schritt")
            .onSubmit(add)

            if newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                Button("Hinzufügen", action: add)
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
                    .foregroundStyle(.boardifyInk)
                    .disabled(isEnabled == false)
                    .accessibilityLabel("Schritt hinzufügen")
            }
        }
        .padding(.vertical, BoardifyMetrics.rowVerticalPadding)
        .taskDetailRow()
    }

    private func add() {
        guard newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { return }
        if onAdd(newTitle) {
            newTitle = ""
        }
    }
}

/// A step: its check circle, the title and "···" with rename, move and delete. The same actions
/// sit in the context menu and, for VoiceOver, in the actions rotor.
private struct TaskStepRow: View {
    let subtask: SubtaskValue
    let canMoveUp: Bool
    let canMoveDown: Bool
    let isEnabled: Bool
    let onToggle: () -> Void
    let onRename: () -> Void
    let onShift: (BoardColumnShiftDirection) -> Void
    let onDelete: () -> Void

    #if os(macOS)
    private let hitPadding: CGFloat = 4
    #else
    private let hitPadding: CGFloat = 12
    #endif

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button(action: onToggle) {
                CheckCircle(isDone: subtask.isCompleted, diameter: 20)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                    .padding(hitPadding)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(-hitPadding)
            .disabled(isEnabled == false)
            .accessibilityLabel(
                subtask.isCompleted
                    ? String(localized: "Schritt als offen markieren", comment: "VoiceOver label to reopen a completed subtask.")
                    : String(localized: "Schritt als erledigt markieren", comment: "VoiceOver label to complete an open subtask.")
            )
            .accessibilityValue(subtask.title)

            Text(subtask.title)
                .strikethrough(subtask.isCompleted)
                .foregroundStyle(subtask.isCompleted ? Color.boardifyInkSecondary : Color.boardifyInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)

            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.boardifyInkSecondary)
                    #if os(iOS)
                    .frame(minWidth: 44, minHeight: 44)
                    #else
                    .frame(minWidth: 22, minHeight: 22)
                    #endif
                    .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .disabled(isEnabled == false)
            .accessibilityLabel("Aktionen für „\(subtask.title)“")
        }
        // On iPhone and iPad the 44 pt menu already gives the row its height.
        #if os(iOS)
        .padding(.vertical, 2)
        #else
        .padding(.vertical, 8)
        #endif
        .contextMenu { actions }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var actions: some View {
        Button(action: onRename) { Text("Umbenennen", comment: "Menu action on a step in the task detail.") }
            .disabled(isEnabled == false)
            .accessibilityLabel("Schritt umbenennen")
        Button { onShift(.left) } label: { Text("Nach oben", comment: "Menu action on a step in the task detail: move it up.") }
            .disabled(canMoveUp == false)
            .accessibilityLabel("Schritt nach oben")
        Button { onShift(.right) } label: { Text("Nach unten", comment: "Menu action on a step in the task detail: move it down.") }
            .disabled(canMoveDown == false)
            .accessibilityLabel("Schritt nach unten")
        Button("Löschen", role: .destructive, action: onDelete)
            .disabled(isEnabled == false)
            .accessibilityLabel("Schritt löschen")
    }
}

/// TAGS with the task's tags as chips and "+ Tag", which opens the picker.
struct TaskTagChips: View {
    let tags: [TagValue]
    let isEnabled: Bool
    let onOpenPicker: () -> Void
    let onRemove: (TagValue) -> Void

    var body: some View {
        TaskDetailSectionHeader(title: Text("TAGS", comment: "Section label in the task detail, spelled in capitals."))

        TagChipFlow(tags: tags, isEnabled: isEnabled, onOpenPicker: onOpenPicker, onRemove: onRemove)
            .padding(.vertical, 8)
            .taskDetailRow()
    }
}

/// Tags as chips with "+ Tag" at the end, for a task or a note. A chip opens the picker as
/// well; its context menu and VoiceOver action remove the tag.
struct TagChipFlow: View {
    let tags: [TagValue]
    let isEnabled: Bool
    let onOpenPicker: () -> Void
    let onRemove: (TagValue) -> Void

    var body: some View {
        BoardCardMetaLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(tags) { tag in
                Button(action: onOpenPicker) {
                    Text(verbatim: "#\(tag.name)")
                        .font(.boardifyMeta)
                        .foregroundStyle(.boardifyInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.boardifyCard, in: .capsule)
                        .overlay { Capsule().strokeBorder(.boardifyLine, lineWidth: BoardifyMetrics.hairline) }
                        .chipHitArea()
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(role: .destructive) { onRemove(tag) } label: { Text("Tag entfernen", comment: "Context menu and VoiceOver action on a tag chip in the task detail: removes the tag from the task.") }
                        .disabled(isEnabled == false)
                }
                .accessibilityLabel(Text("Tag \(tag.name)", comment: "VoiceOver label of a tag. The value is the tag name."))
                .accessibilityHint(Text("Öffnet die Tag-Auswahl", comment: "VoiceOver hint on a tag chip in the task detail."))
                .accessibilityActions {
                    if isEnabled {
                        Button { onRemove(tag) } label: { Text("Tag entfernen", comment: "Context menu and VoiceOver action on a tag chip in the task detail: removes the tag from the task.") }
                    }
                }
            }

            Button(action: onOpenPicker) {
                Text("+ Tag", comment: "Task detail: chip that opens the tag picker.")
                    .font(.boardifyMeta)
                    .foregroundStyle(.boardifyInkSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .overlay {
                        Capsule().strokeBorder(
                            .boardifyInkTertiary,
                            style: StrokeStyle(lineWidth: BoardifyMetrics.hairline, dash: [3, 2])
                        )
                    }
                    .chipHitArea()
            }
            .buttonStyle(.plain)
            .disabled(isEnabled == false)
            .accessibilityLabel(Text("Tags bearbeiten", comment: "VoiceOver label of the + Tag chip in the task detail."))
        }
    }
}

private extension View {
    /// Grows a chip's tap area to 44 pt on iPhone and iPad without changing its look.
    func chipHitArea() -> some View {
        #if os(iOS)
        self
            .padding(.vertical, 11)
            .contentShape(.rect)
            .padding(.vertical, -11)
        #else
        self.contentShape(.rect)
        #endif
    }
}

/// The tag picker of a task.
struct TaskTagPickerSheet: View {
    let taskID: UUID
    let model: BoardWorkspaceModel
    let isEnabled: Bool

    var body: some View {
        TagPickerSheet(
            tags: model.board?.tags ?? [],
            assignedIDs: Set(model.tags(for: taskID).map(\.id)),
            isEnabled: isEnabled,
            onSetAssigned: { tag, isOn in
                if isOn {
                    model.assignTag(taskID: taskID, tagID: tag.id)
                } else {
                    model.unassignTag(taskID: taskID, tagID: tag.id)
                }
            },
            onCreate: { name, color in
                model.createAndAssignTag(taskID: taskID, name: name, colorValue: color.rawValue) != nil
            },
            onUpdate: { tag, name, color in model.updateTag(id: tag.id, name: name, colorValue: color.rawValue) },
            onDelete: { model.deleteTag(id: $0.id) }
        )
    }
}

/// The tag picker of a note. Assignments belong to the notes; the tags themselves are the
/// workspace's, so renaming and deleting go through the board and both sides reload.
struct NoteTagPickerSheet: View {
    let noteID: UUID
    let notesModel: BoardNotesModel
    let board: BoardWorkspaceModel

    var body: some View {
        TagPickerSheet(
            tags: notesModel.tagListing.tags,
            assignedIDs: Set(notesModel.tags(for: noteID).map(\.id)),
            isEnabled: notesModel.canMutate,
            onSetAssigned: { tag, isOn in
                if isOn {
                    notesModel.assignTag(noteID: noteID, tagID: tag.id)
                } else {
                    notesModel.unassignTag(noteID: noteID, tagID: tag.id)
                }
            },
            onCreate: { name, color in
                let created = notesModel.createAndAssignTag(noteID: noteID, name: name, colorValue: color.rawValue) != nil
                board.reload()
                return created
            },
            onUpdate: { tag, name, color in
                board.updateTag(id: tag.id, name: name, colorValue: color.rawValue)
                notesModel.reload()
            },
            onDelete: { tag in
                board.deleteTag(id: tag.id)
                notesModel.reload()
            }
        )
    }
}

/// All tags of the workspace in "Tinte & Signal": flat on paper, a check circle assigns or
/// removes a tag, "···" edits or deletes it, and below a new tag is created and assigned.
private struct TagPickerSheet: View {
    let tags: [TagValue]
    let assignedIDs: Set<UUID>
    let isEnabled: Bool
    let onSetAssigned: (TagValue, Bool) -> Void
    /// Creates the tag and assigns exactly that tag right away; false if it was refused.
    let onCreate: (String, BoardTagColor) -> Bool
    let onUpdate: (TagValue, String, BoardTagColor) -> Void
    let onDelete: (TagValue) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var newTagName = ""
    @State private var newTagColor: BoardTagColor = .orange
    @State private var tagPendingDeletion: TagValue?
    @State private var tagBeingEdited: TagValue?

    var body: some View {
        BoardifySheet(title: "Tags", confirmTitle: "Fertig", onConfirm: { dismiss() }) {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(
                    title: Text("TAGS", comment: "Section label in the task detail, spelled in capitals."),
                    count: Text(verbatim: "\(assignedIDs.count)/\(tags.count)")
                )
                if tags.isEmpty {
                    Text("Noch keine Tags im Workspace")
                        .font(.subheadline)
                        .foregroundStyle(.boardifyInkSecondary)
                        .padding(.vertical, BoardifyMetrics.rowVerticalPadding)
                } else {
                    ForEach(tags) { tag in
                        TagPickerRow(
                            tag: tag,
                            isAssigned: assignedIDs.contains(tag.id),
                            isEnabled: isEnabled,
                            showsSeparator: tag.id != tags.last?.id,
                            onSetAssigned: { onSetAssigned(tag, $0) },
                            onEdit: { tagBeingEdited = tag },
                            onDelete: { tagPendingDeletion = tag }
                        )
                    }
                }

                SectionHeader(title: Text("NEUER TAG", comment: "Section label in the tag picker, spelled in capitals."))
                    .padding(.top, BoardifyMetrics.sectionSpacing)
                TagNameAndColorFields(name: $newTagName, color: $newTagColor, isEnabled: isEnabled)
                    .padding(.top, 12)
                Button {
                    if onCreate(newTagName, newTagColor) {
                        newTagName = ""
                    }
                } label: {
                    Text("Tag anlegen")
                }
                .buttonStyle(BoardifyPrimaryButtonStyle())
                .disabled(
                    isEnabled == false
                        || newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
                .padding(.top, 16)
            }
        }
        .itemConfirmationDialog(
            "Tag löschen?",
            item: $tagPendingDeletion,
            confirmTitle: "Tag löschen",
            attachment: EditorPromptPolicy.attachment(for: .sheetDelete)
        ) { tag in
            onDelete(tag)
        } message: { tag in
            Text(
                "„\(tag.name)“ wird von allen Aufgaben und Notizen entfernt. Das lässt sich nicht rückgängig machen.",
                comment: "Confirmation message before deleting a workspace tag. The interpolated value is the tag name."
            )
        }
        .sheet(item: $tagBeingEdited) { tag in
            EditTagSheet(tag: tag, isEnabled: isEnabled) { name, color in
                onUpdate(tag, name, color)
                tagBeingEdited = nil
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 440)
        #endif
    }
}

/// A sheet on paper with a title, scrolling content and its buttons. iPhone and iPad use the
/// system navigation bar; the Mac draws title and buttons itself, because the bars of a Mac
/// sheet stay on the system background.
struct BoardifySheet<Content: View>: View {
    let title: Text
    var cancelTitle: LocalizedStringKey?
    var cancelDisabled = false
    /// `nil` for a sheet whose only way on is a button in its content, such as a destructive one.
    let confirmTitle: LocalizedStringKey?
    var confirmDisabled = false
    var onCancel: () -> Void = {}
    let onConfirm: () -> Void
    @ViewBuilder let content: () -> Content

    init(
        title: LocalizedStringKey,
        cancelTitle: LocalizedStringKey? = nil,
        cancelDisabled: Bool = false,
        confirmTitle: LocalizedStringKey?,
        confirmDisabled: Bool = false,
        onCancel: @escaping () -> Void = {},
        onConfirm: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            title: Text(title),
            cancelTitle: cancelTitle,
            cancelDisabled: cancelDisabled,
            confirmTitle: confirmTitle,
            confirmDisabled: confirmDisabled,
            onCancel: onCancel,
            onConfirm: onConfirm,
            content: content
        )
    }

    /// For a title that depends on what is edited, such as a new event or a whole series.
    init(
        title: Text,
        cancelTitle: LocalizedStringKey? = nil,
        cancelDisabled: Bool = false,
        confirmTitle: LocalizedStringKey?,
        confirmDisabled: Bool = false,
        onCancel: @escaping () -> Void = {},
        onConfirm: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.cancelTitle = cancelTitle
        self.cancelDisabled = cancelDisabled
        self.confirmTitle = confirmTitle
        self.confirmDisabled = confirmDisabled
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        self.content = content
    }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            title
                .font(.headline)
                .foregroundStyle(.boardifyInk)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, BoardifyMetrics.pageMargin)
                .padding(.top, 18)
                .padding(.bottom, 4)
            scrollingContent
            Rectangle()
                .fill(.boardifyLine)
                .frame(height: BoardifyMetrics.hairline)
                .accessibilityHidden(true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if let cancelTitle {
                    Button(cancelTitle, action: onCancel)
                        .disabled(cancelDisabled)
                        .keyboardShortcut(.cancelAction)
                }
                confirmButton
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, BoardifyMetrics.pageMargin)
            .padding(.vertical, 12)
        }
        .background(.boardifyPaper)
        .tint(.boardifyInk)
        #else
        NavigationStack {
            scrollingContent
                .background(.boardifyPaper)
                .tint(.boardifyInk)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                // The system's sheet glyphs (cross and check) instead of text capsules, so the
                // title keeps its room (design audit 2026-11-11-2). VoiceOver and Voice Control
                // keep the words.
                .toolbar {
                    if let cancelTitle {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(role: .cancel, action: onCancel)
                                .accessibilityLabel(Text(cancelTitle))
                                .disabled(cancelDisabled)
                        }
                    }
                    // The system fills the confirming check with the tint; ink, not system blue.
                    if let confirmTitle {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(role: .confirm, action: onConfirm)
                                .accessibilityLabel(Text(confirmTitle))
                                .disabled(confirmDisabled)
                                .tint(.boardifyInk)
                        }
                    }
                }
        }
        .presentationBackground(.boardifyPaper)
        #endif
    }

    private var scrollingContent: some View {
        ScrollView {
            content()
                .padding(.horizontal, BoardifyMetrics.pageMargin)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    #if os(macOS)
    @ViewBuilder
    private var confirmButton: some View {
        if let confirmTitle {
            Button(confirmTitle, action: onConfirm)
                .disabled(confirmDisabled)
        }
    }
    #endif
}

/// A workspace tag: the check circle and the name assign or remove it, "···" edits or deletes.
private struct TagPickerRow: View {
    let tag: TagValue
    let isAssigned: Bool
    let isEnabled: Bool
    let showsSeparator: Bool
    let onSetAssigned: (Bool) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @ScaledMetric(relativeTo: .body) private var dot: CGFloat = 10

    var body: some View {
        HStack(spacing: 12) {
            Button {
                onSetAssigned(isAssigned == false)
            } label: {
                HStack(spacing: 12) {
                    CheckCircle(isDone: isAssigned, diameter: 22)
                    Circle()
                        .fill(BoardTagPalette.color(for: tag.colorValue))
                        .frame(width: dot, height: dot)
                        .accessibilityHidden(true)
                    Text(verbatim: "#\(tag.name)")
                        .font(.boardifyRowTitle)
                        .foregroundStyle(.boardifyInk)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                #if os(iOS)
                .frame(minHeight: 44)
                #endif
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isEnabled == false)
            .accessibilityLabel(Text("Tag \(tag.name)", comment: "VoiceOver label of a tag. The value is the tag name."))
            .accessibilityValue(isAssigned ? "Zugewiesen" : "Nicht zugewiesen")
            .accessibilityAddTraits(isAssigned ? .isSelected : [])

            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.boardifyInkSecondary)
                    #if os(iOS)
                    .frame(minWidth: 44, minHeight: 44)
                    #else
                    .frame(minWidth: 22, minHeight: 22)
                    #endif
                    .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .disabled(isEnabled == false)
            .accessibilityLabel("Aktionen für „\(tag.name)“")
        }
        #if os(macOS)
        .padding(.vertical, 8)
        #else
        .padding(.vertical, 2)
        #endif
        .overlay(alignment: .bottom) {
            if showsSeparator {
                Rectangle()
                    .fill(.boardifyLine)
                    .frame(height: BoardifyMetrics.hairline)
                    .accessibilityHidden(true)
            }
        }
        .contextMenu { actions }
    }

    @ViewBuilder
    private var actions: some View {
        Button("Bearbeiten", action: onEdit)
            .disabled(isEnabled == false)
            .accessibilityLabel(Text("Tag \(tag.name) bearbeiten", comment: "VoiceOver label of the edit button of a tag. The value is the tag name."))
        Button("Löschen", role: .destructive, action: onDelete)
            .disabled(isEnabled == false)
            .accessibilityLabel(Text("Tag \(tag.name) löschen", comment: "VoiceOver label of the delete button of a tag. The value is the tag name."))
    }
}

/// The name of a tag on the card surface and its colour as a row of swatches; the chosen one
/// carries an ink ring, and VoiceOver reads each colour by name.
struct TagNameAndColorFields: View {
    @Binding var name: String
    @Binding var color: BoardTagColor
    let isEnabled: Bool
    var nameFocused: FocusState<Bool>.Binding?

    @ScaledMetric(relativeTo: .body) private var swatch: CGFloat = 22

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            nameField
                .boardifyField()
                .accessibilityLabel("Tagname")

            // Wraps at the largest text sizes, where six swatches no longer fit one line.
            BoardCardMetaLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(BoardTagColor.allCases, id: \.self) { option in
                    Button {
                        color = option
                    } label: {
                        Circle()
                            .fill(BoardTagPalette.color(for: option.rawValue))
                            .frame(width: swatch, height: swatch)
                            .padding(4)
                            .overlay {
                                Circle().strokeBorder(.boardifyInk, lineWidth: 1.5)
                                    .opacity(option == color ? 1 : 0)
                            }
                            #if os(iOS)
                            .frame(minWidth: 44, minHeight: 44)
                            #endif
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(BoardTagPalette.label(for: option))
                    .accessibilityAddTraits(option == color ? .isSelected : [])
                }
            }
            #if os(iOS)
            // The 44 pt tap areas reach past the swatches; the first one still starts at the margin.
            .padding(.leading, -7)
            #endif
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Tagfarbe")
        }
        .disabled(isEnabled == false)
    }

    @ViewBuilder
    private var nameField: some View {
        let field = TextField("Tagname", text: $name, prompt: Text("Tagname"))
        if let nameFocused {
            field.focused(nameFocused)
        } else {
            field
        }
    }
}
