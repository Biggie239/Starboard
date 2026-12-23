import BoardifyCore
import SwiftUI

// An open note in "Tinte & Signal" (Design.md, M7 slice 0d-5b): it reads first, and "Bearbeiten"
// turns the same surface into the editor. The host places it like the task: pushed as its own
// screen on the iPhone, beside the list on iPad and Mac. The draft lives in `BoardNotesModel`,
// which keeps it when another note, a new note or closing would drop unsaved changes.

struct NoteDetailView: View {
    @Bindable var notesModel: BoardNotesModel
    /// The workspace tags are the board's; renaming or deleting one goes through it.
    let board: BoardWorkspaceModel
    let attachments: BoardAttachmentsModel
    /// In a narrow window on iPad and Mac the note takes the place of the list and offers
    /// the way back to it.
    let showsBackToList: Bool
    let onDelete: (NoteValue) -> Void

    @State private var attachmentUI = AttachmentPresentationState()
    @State private var attachmentPresentationID = UUID()
    @State private var tagPickerNoteID: TagPickerNote?

    private var editedNoteID: UUID? {
        if case .edit(let noteID) = notesModel.editorMode { noteID } else { nil }
    }

    var body: some View {
        Group {
            if notesModel.isEditing {
                NoteEditorContent(
                    notesModel: notesModel,
                    attachments: attachments,
                    showsAttachments: editedNoteID != nil,
                    attachmentUI: $attachmentUI
                )
            } else if let note = notesModel.selectedNote {
                NoteReaderContent(
                    note: note,
                    tags: notesModel.tags(for: note.id),
                    canMutate: notesModel.canMutate,
                    attachments: attachments,
                    onOpenTagPicker: { tagPickerNoteID = TagPickerNote(id: note.id) },
                    onRemoveTag: { notesModel.unassignTag(noteID: note.id, tagID: $0.id) }
                )
            } else {
                NoteDetailPlaceholder()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.boardifyPaper)
        .task(id: notesModel.selectedNote?.id ?? editedNoteID) {
            if let noteID = notesModel.selectedNote?.id ?? editedNoteID {
                attachments.show(owner: .note(noteID), presentationID: attachmentPresentationID)
            } else {
                attachments.hide(presentationID: attachmentPresentationID)
            }
        }
        .onDisappear { attachments.hide(presentationID: attachmentPresentationID) }
        .attachmentPresentation(model: attachments, isEnabled: notesModel.canMutate, state: $attachmentUI)
        .sheet(item: $tagPickerNoteID) { note in
            NoteTagPickerSheet(noteID: note.id, notesModel: notesModel, board: board)
        }
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        // While editing, "Abbrechen" and "Sichern" are the ways out, so no draft is left behind.
        .navigationBarBackButtonHidden(notesModel.isEditing)
        #endif
        .toolbar {
            if notesModel.isEditing {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") {
                        // An unsaved draft asks before it is dropped.
                        _ = notesModel.requestCancelEditor()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        notesModel.saveEditor()
                    }
                    .disabled(notesModel.canMutate == false)
                }
            } else if showsBackToList {
                ToolbarItem(placement: .navigation) {
                    Button {
                        notesModel.selectNote(id: nil)
                    } label: {
                        Label("Notizen", systemImage: "chevron.backward")
                    }
                }
            }
            if notesModel.isEditing == false, let note = notesModel.selectedNote, notesModel.canMutate {
                ToolbarItem(placement: .primaryAction) {
                    Button("Bearbeiten") {
                        notesModel.beginEdit(noteID: note.id)
                    }
                }
                // Deleting stands apart from editing, in a group of its own and as a symbol, so
                // the bar keeps room for its title even at the largest text sizes.
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .destructiveAction) {
                    Button(role: .destructive) {
                        onDelete(note)
                    } label: {
                        Label("Löschen", systemImage: "trash")
                    }
                }
            }
        }
    }

    private var title: Text {
        switch notesModel.editorMode {
        case .create: Text("Notiz anlegen")
        case .edit: Text("Notiz bearbeiten")
        case nil: Text("Notiz")
        }
    }
}

/// The note whose tag picker is open.
private struct TagPickerNote: Identifiable {
    let id: UUID
}

/// The note to read: title, when it was changed, its tags, the rendered text and its
/// attachments. Tags are set here and saved at once; they are not part of the text draft.
private struct NoteReaderContent: View {
    let note: NoteValue
    let tags: [TagValue]
    let canMutate: Bool
    let attachments: BoardAttachmentsModel
    let onOpenTagPicker: () -> Void
    let onRemoveTag: (TagValue) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(note.title)
                    .font(.boardifySignalTitle)
                    .foregroundStyle(.boardifyInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                Text(note.modifiedAt, format: .dateTime.year().month().day().hour().minute())
                    .font(.boardifyMeta)
                    .foregroundStyle(.boardifyInkSecondary)
                TagChipFlow(tags: tags, isEnabled: canMutate, onOpenPicker: onOpenTagPicker, onRemove: onRemoveTag)
                Rectangle()
                    .fill(.boardifyLine)
                    .frame(height: BoardifyMetrics.hairline)
                    .accessibilityHidden(true)
                NoteMarkdownView(markdown: note.markdown)
                    .padding(.top, 4)
                AttachmentsReadingList(model: attachments)
                    .padding(.top, BoardifyMetrics.sectionSpacing - 12)
            }
            .padding(.horizontal, BoardifyMetrics.pageMargin)
            .padding(.vertical, 16)
        }
    }
}

/// The note to edit: the title in large type, source or preview, and for a saved note its
/// attachments.
private struct NoteEditorContent: View {
    @Bindable var notesModel: BoardNotesModel
    let attachments: BoardAttachmentsModel
    let showsAttachments: Bool
    @Binding var attachmentUI: AttachmentPresentationState
    @FocusState private var isTitleFocused: Bool

    private var isEnabled: Bool { notesModel.canMutate }

    private var isCreating: Bool {
        if case .create = notesModel.editorMode { true } else { false }
    }

    private func focusTitleOfNewDraft() {
        if isCreating, isEnabled { isTitleFocused = true }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TextField(
                    "Titel",
                    text: $notesModel.editorTitle,
                    prompt: Text("Titel", comment: "Placeholder for the note title field.")
                        .foregroundStyle(.boardifyInkSecondary),
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(.boardifySignalTitle)
                .foregroundStyle(.boardifyInk)
                .disabled(isEnabled == false)
                .accessibilityLabel("Titel")
                .focused($isTitleFocused)
                #if os(macOS)
                // A new note starts in its title, like "Aufgabe anlegen"; otherwise typing
                // went to whatever had focus before, such as the project search. The editor
                // can stay on screen from one draft to the next, so each new draft asks again.
                .onAppear(perform: focusTitleOfNewDraft)
                .onChange(of: notesModel.createGeneration) { focusTitleOfNewDraft() }
                #endif

                Picker("Darstellung", selection: $notesModel.showsEditorPreview) {
                    Text("Bearbeiten", comment: "Note editor mode showing the plain-text markdown field.").tag(false)
                    Text("Vorschau", comment: "Note editor mode showing the rendered markdown preview.").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Notizdarstellung")
                .accessibilityHint("Wechselt zwischen Bearbeiten und Vorschau")

                if notesModel.showsEditorPreview {
                    NoteMarkdownView(markdown: notesModel.editorMarkdown)
                        .padding(.vertical, 4)
                } else {
                    TextEditor(text: $notesModel.editorMarkdown)
                        .font(.body.monospaced())
                        .foregroundStyle(.boardifyInk)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(minHeight: 260)
                        .background(.boardifyCard, in: .rect(cornerRadius: BoardifyMetrics.smallCornerRadius))
                        .overlay {
                            RoundedRectangle(cornerRadius: BoardifyMetrics.smallCornerRadius)
                                .strokeBorder(.boardifyLine, lineWidth: BoardifyMetrics.hairline)
                        }
                        .disabled(isEnabled == false)
                        .accessibilityLabel("Markdown")
                }

                if showsAttachments {
                    TaskDetailSectionHeader(
                        title: Text("ANHÄNGE", comment: "Section label in the task detail, spelled in capitals."),
                        trailing: Text("BIS 25 MB", comment: "Task detail: attachment size limit next to the section label, spelled in capitals.")
                    )
                    AttachmentListRows(model: attachments, isEnabled: isEnabled, state: $attachmentUI)
                        .menuStyle(.button)
                        .buttonStyle(.borderless)
                        .taskDetailRow(separator: .visible, top: 10, bottom: 10)
                }
            }
            .padding(.horizontal, BoardifyMetrics.pageMargin)
            .padding(.vertical, 16)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

/// Beside the list on iPad and Mac, before a note is chosen.
private struct NoteDetailPlaceholder: View {
    var body: some View {
        Text("Wähle eine Notiz in der Liste oder lege eine neue an.", comment: "Placeholder beside the note list while no note is open.")
            .font(.subheadline)
            .foregroundStyle(.boardifyInkSecondary)
            .multilineTextAlignment(.center)
            .padding(BoardifyMetrics.pageMargin)
    }
}
