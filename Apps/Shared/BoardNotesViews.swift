import BoardifyCore
import MarkdownUI
import SwiftUI

struct NoteMarkdownView: View {
    let markdown: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// How much larger than the text a heading is. The note title (`title2`) grows less than
    /// the text at the accessibility sizes, so there headings keep the text's size and stand
    /// out by weight alone, and the title still leads.
    private func headingScale(_ scale: Double) -> Double {
        dynamicTypeSize.isAccessibilitySize ? 1 : scale
    }

    var body: some View {
        if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("Kein Inhalt", comment: "Empty state when a note has no markdown body.")
                .foregroundStyle(.boardifyInkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // Remote images stay unsupported: asset providers never fetch NetworkImage URLs.
            Markdown(markdown)
                .markdownImageProvider(.asset)
                .markdownInlineImageProvider(.asset)
                // Headings stay below the note title (`title2`), so the title leads the page.
                .markdownBlockStyle(\.heading1) { configuration in
                    NoteMarkdownHeading(configuration: configuration, size: headingScale(1.2), top: 1.25)
                }
                .markdownBlockStyle(\.heading2) { configuration in
                    NoteMarkdownHeading(configuration: configuration, size: headingScale(1.1), top: 1.1)
                }
                .markdownBlockStyle(\.heading3) { configuration in
                    NoteMarkdownHeading(configuration: configuration, size: 1, top: 1)
                }
                .markdownBlockStyle(\.heading4) { configuration in
                    NoteMarkdownHeading(configuration: configuration, size: 1, top: 1)
                }
                .markdownBlockStyle(\.heading5) { configuration in
                    NoteMarkdownHeading(configuration: configuration, size: 1, top: 1)
                }
                .markdownBlockStyle(\.heading6) { configuration in
                    NoteMarkdownHeading(configuration: configuration, size: 1, top: 1)
                }
                // Checklists use the app's check circle, like tasks and subtasks.
                .markdownBlockStyle(\.taskListMarker) { configuration in
                    // Hidden from VoiceOver, like the library's square before it: the library
                    // exposes only the item's text, so the checked state is not spoken yet.
                    CheckCircle(isDone: configuration.isCompleted, diameter: 18)
                        .relativeFrame(minWidth: .em(1.5), alignment: .leading)
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A heading inside a note: semibold, a little larger than the text and smaller than the title.
private struct NoteMarkdownHeading: View {
    let configuration: BlockConfiguration
    let size: Double
    let top: Double

    var body: some View {
        configuration.label
            .markdownMargin(top: .rem(top), bottom: .rem(0.5))
            .markdownTextStyle {
                FontWeight(.semibold)
                FontSize(.em(size))
            }
    }
}

/// The notes of a project in "Tinte & Signal" (Design.md): flat rows on paper with hairlines,
/// each with title, date, the first lines and a meta line, and "Neue Notiz" below them.
struct NotesSurfaceView<Detail: View>: View {
    @Bindable var notesModel: BoardNotesModel
    let projectTitle: String
    /// The project search; the list shows the notes it finds.
    let search: ProjectSearch
    /// On iPad and Mac the open note stands beside the list; the iPhone pushes it instead.
    let showsDetailBeside: Bool
    let onCreateNote: () -> Void
    let onOpenNote: (NoteValue) -> Void
    let onDeleteNote: (NoteValue) -> Void
    /// The open note; the flag tells it to offer the way back to the list, when the list is
    /// not beside it.
    @ViewBuilder let detail: (_ replacesList: Bool) -> Detail

    #if os(macOS)
    private let listWidth: CGFloat = 300
    #else
    private let listWidth: CGFloat = 340
    #endif
    /// Below this the note would be too narrow to read or edit beside the list.
    private let minimumDetailWidth: CGFloat = 320

    var body: some View {
        // The surface takes the width it is given and never reports one back: a layout that
        // measured itself and then changed its own minimum width made the Mac window loop.
        GeometryReader { geometry in
            // A narrow window, or the iPad in portrait next to its sidebar, shows one of the two.
            let fitsBeside = geometry.size.width >= listWidth + minimumDetailWidth
            Group {
                if showsDetailBeside, fitsBeside {
                    HStack(spacing: 0) {
                        list(marksOpenNote: true)
                            .frame(width: listWidth)
                        Rectangle()
                            .fill(.boardifyLine)
                            .frame(width: BoardifyMetrics.hairline)
                            .accessibilityHidden(true)
                        detail(false)
                    }
                } else if showsDetailBeside, notesModel.showsDetail {
                    detail(true)
                } else {
                    list(marksOpenNote: false)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(.boardifyPaper)
        .navigationTitle(projectTitle)
    }

    private func list(marksOpenNote: Bool) -> some View {
        Group {
            if notesModel.loadState == .failed {
                notesState {
                    BoardifyErrorBanner(
                        title: Text("Notizen konnten nicht geladen werden"),
                        detail: Text("Prüfe die Verbindung und lade die Ansicht neu."),
                        actionTitle: Text("Neu laden"),
                        actionSymbol: "arrow.clockwise",
                        action: { notesModel.reload() }
                    )
                }
            } else if notesModel.notes.isEmpty {
                notesState {
                    BoardifyEmptyState(
                        title: Text("Noch keine Notizen"),
                        detail: Text("Halte Ideen und Projektwissen als Markdown-Notizen fest.")
                    ) {
                        Button(action: onCreateNote) {
                            Text("Notiz anlegen")
                        }
                        .buttonStyle(BoardifyPrimaryButtonStyle())
                        .disabled(notesModel.canMutate == false)
                    }
                }
            } else {
                List {
                    ForEach(notesModel.notes(matching: search)) { note in
                        NoteListRow(note: note, tags: notesModel.tags(for: note.id), onOpen: { onOpenNote(note) })
                            // Not `role: .destructive`: that removes the row before the confirmation,
                            // and a cancelled deletion then leaves the list without it.
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if notesModel.canMutate {
                                    Button("Löschen") {
                                        onDeleteNote(note)
                                    }
                                    .tint(.red)
                                }
                            }
                            .contextMenu {
                                if notesModel.canMutate {
                                    Button("Löschen", role: .destructive) {
                                        onDeleteNote(note)
                                    }
                                }
                            }
                            // The open note is marked by an ink bar on a tinted row, and VoiceOver
                            // reads it as selected.
                            .notesListRow(isOpen: marksOpenNote && notesModel.shownNoteID == note.id)
                            .accessibilityAddTraits(marksOpenNote && notesModel.shownNoteID == note.id ? .isSelected : [])
                            .navigationBarFollowsScrolling()
                    }
                    // Also when a search finds no note, this row keeps the list followed.
                    NoteAddRow(action: onCreateNote)
                        .disabled(notesModel.canMutate == false)
                        .notesListRow()
                        .listRowSeparator(.hidden)
                        .navigationBarFollowsScrolling()
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                #if os(macOS)
                // The Mac list keeps the height it had measured for an inserted row, so a new
                // note showed as half a line until the window changed. The list rebuilds only
                // when a note joins it; edits, reordering and deletions keep its scroll position.
                .id(notesModel.insertedNotesGeneration)
                #endif
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func notesState<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(.horizontal, BoardifyMetrics.pageMargin)
                .padding(.top, 12)
                .padding(.bottom, BoardifyMetrics.sectionSpacing)
                .navigationBarFollowsScrolling()
        }
    }
}

/// Paper, or for the open note the second surface with an ink bar at the leading edge.
private struct NoteRowBackground: View {
    let isOpen: Bool

    var body: some View {
        (isOpen ? Color.boardifySurface2 : Color.boardifyPaper)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(.boardifyInk)
                    .frame(width: 3)
                    .opacity(isOpen ? 1 : 0)
            }
            .accessibilityHidden(true)
    }
}

private extension View {
    /// A row of the notes list: on paper with page margins and a hairline below.
    func notesListRow(isOpen: Bool = false) -> some View {
        listRowInsets(
            EdgeInsets(
                top: BoardifyMetrics.rowVerticalPadding,
                leading: BoardifyMetrics.pageMargin,
                bottom: BoardifyMetrics.rowVerticalPadding,
                trailing: BoardifyMetrics.pageMargin
            )
        )
        .listRowBackground(NoteRowBackground(isOpen: isOpen))
        .listRowSeparatorTint(Color.boardifyLine)
    }
}

/// A note in the list: title and date in one line, the first lines of its text and a meta line
/// with the checklist state or the number of words. VoiceOver reads it as one button.
private struct NoteListRow: View {
    let note: NoteValue
    let tags: [TagValue]
    let onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let summary = NoteListSummary(markdown: note.markdown, title: note.title)
        let date = NoteListDate(modifiedAt: note.modifiedAt, now: Date(), calendar: .current)
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        title
                        Spacer(minLength: 0)
                        NoteDateText(date: date)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        NoteDateText(date: date)
                    }
                }
                // Each source line has its own room, so a long first line never hides the second;
                // at accessibility sizes a line may wrap once.
                ForEach(Array(summary.excerptLines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(.boardifyInkSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)
                }
                NoteMetaText(summary: summary, tags: tags)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var title: some View {
        Text(note.title)
            .font(.boardifyRowTitle)
            .foregroundStyle(.boardifyInk)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// When the note was changed, in SF Mono: "VOR 9 MIN.", "HEUTE 08:12", "GESTERN" or "23.09.".
private struct NoteDateText: View {
    let date: NoteListDate

    var body: some View {
        Group {
            switch date {
            case .minutesAgo(0):
                Text("GERADE EBEN", comment: "Note list: the note was changed within the last minute, in capitals.")
            case .minutesAgo(let minutes):
                Text("VOR \(minutes) MIN.", comment: "Note list: minutes since the note was changed, in capitals.")
            case .today(let time):
                Text("HEUTE \(time, format: .dateTime.hour().minute())", comment: "Done board card: completed today, followed by the time.")
            case .yesterday:
                Text("GESTERN", comment: "Done board card: completed yesterday.")
            case .day(let day, let showsYear):
                Text(day, format: BoardTaskCard.dayFormat(showsYear: showsYear))
            }
        }
        .font(.boardifyMeta)
        .foregroundStyle(.boardifyInkSecondary)
        .fixedSize()
    }
}

/// The checklist state ("1/4") or, without a checklist, the number of words, then the tags
/// of the note ("1/4 · #launch"); nothing for an empty note without tags.
private struct NoteMetaText: View {
    let summary: NoteListSummary
    let tags: [TagValue]

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let tagLine = tags.map { "#" + $0.name }.joined(separator: " ")
        if summary.checklist != nil || summary.wordCount > 0 || tags.isEmpty == false {
            line(tagLine: tagLine)
                .font(.boardifyMeta)
                .foregroundStyle(.boardifyInkSecondary)
        }
    }

    private func line(tagLine: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let checklist = summary.checklist {
                Text(verbatim: "\(checklist.done)/\(checklist.total)")
                    .accessibilityLabel(
                        Text(
                            "\(checklist.done) von \(checklist.total) Punkten erledigt",
                            comment: "VoiceOver in the note list: checked items of the note's checklist."
                        )
                    )
                    .fixedSize()
            } else if summary.wordCount > 0 {
                Text("\(summary.wordCount) WÖRTER", comment: "Note list meta line: number of words, in capitals.")
                    .fixedSize()
            }
            if tags.isEmpty == false {
                if summary.checklist != nil || summary.wordCount > 0 {
                    Text(verbatim: "·")
                        .accessibilityHidden(true)
                }
                Text(verbatim: tagLine)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .accessibilityLabel(
                        Text(
                            "Tags: \(tags.map(\.name).formatted(.list(type: .and)))",
                            comment: "VoiceOver in the note list: the tags of the note. The value is the list of tag names."
                        )
                    )
            }
        }
    }
}

/// "Neue Notiz" below the list, like "Aufgabe hinzufügen" below a board column.
private struct NoteAddRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text("Neue Notiz")
            } icon: {
                Image(systemName: "plus")
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.boardifyInkSecondary)
            #if os(iOS)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            #else
            .frame(maxWidth: .infinity, alignment: .leading)
            #endif
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Owns the note delete and discard prompts so `BoardRootView` stays a navigation shell.
struct NotesPresentationModifier: ViewModifier {
    @Bindable var notesModel: BoardNotesModel
    @Bindable var board: BoardWorkspaceModel
    @Binding var listNotePendingDeletion: NoteValue?
    @Binding var compactNavigation: CompactNavigationState
    let prefersSplitNavigation: Bool
    let onSync: () -> Void

    @State private var showsDiscardPrompt = false
    @State private var discardPromptConfirmed = false

    private var listDeleteAttachment: EditorPromptAttachment {
        EditorPromptPolicy.attachment(for: .listDelete)
    }

    private var editorDiscardAttachment: EditorPromptAttachment {
        EditorPromptPolicy.attachment(for: .editorDiscard)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: notesModel.pendingDiscard) {
                if notesModel.pendingDiscard != nil {
                    showsDiscardPrompt = true
                }
            }
            .promptConfirmation(
                "Ungesicherte Änderungen verwerfen?",
                isPresented: $showsDiscardPrompt,
                attachment: editorDiscardAttachment
            ) {
                discardActions
            } message: {
                discardMessage
            }
            .onChange(of: showsDiscardPrompt) {
                if showsDiscardPrompt == false {
                    if discardPromptConfirmed == false {
                        switch notesModel.pendingDiscard {
                        case .pendingStoreChange:
                            // Store switches cannot unwind — dismissing the prompt discards the draft.
                            notesModel.confirmDiscard()
                        case .pendingProjectChange, .editorCancel, .pendingNoteChange:
                            continueEditingAfterDiscardPrompt()
                        case nil:
                            break
                        }
                    }
                    discardPromptConfirmed = false
                }
            }
            .itemConfirmationDialog(
                "Notiz löschen?",
                item: $listNotePendingDeletion,
                confirmTitle: "Notiz löschen",
                attachment: listDeleteAttachment
            ) { note in
                // Deleting the open note closes it; another open note stays.
                notesModel.deleteNote(id: note.id)
            } onCancel: {
                onSync()
            } message: { note in
                noteDeleteMessage(for: note)
            }
            .notesMutationAlerts(model: notesModel)
    }

    @ViewBuilder
    private var discardActions: some View {
        Button("Verwerfen", role: .destructive) {
            discardPromptConfirmed = true
            notesModel.confirmDiscard()
        }
        if notesModel.canContinueEditingAfterDiscardPrompt {
            Button("Weiter bearbeiten", role: .cancel) {
                discardPromptConfirmed = true
                continueEditingAfterDiscardPrompt()
            }
        }
    }

    @ViewBuilder
    private var discardMessage: some View {
        if notesModel.pendingDiscard == .pendingStoreChange {
            Text(
                "Der Workspace hat gewechselt. Ungesicherte Notizänderungen können nicht übernommen werden.",
                comment: "Discard message when a dirty note editor collides with a store/kind switch."
            )
        } else {
            Text(
                "Deine Änderungen an dieser Notiz sind noch nicht gesichert.",
                comment: "Confirmation message when dismissing a dirty note editor."
            )
        }
    }

    private func noteDeleteMessage(for note: NoteValue) -> Text {
        Text(
            "„\(note.title)“ wird entfernt. Das lässt sich nicht rückgängig machen.",
            comment: "Confirmation message before deleting a note. The interpolated value is the note title."
        )
    }

    private func continueEditingAfterDiscardPrompt() {
        guard notesModel.cancelDiscard() else {
            showsDiscardPrompt = true
            return
        }
        guard let projectID = notesModel.projectID else { return }
        board.selectRootDestination(.project(projectID))
        if prefersSplitNavigation == false {
            compactNavigation.show(.project(projectID))
        }
    }
}

extension View {
    func notesPresentation(
        notesModel: BoardNotesModel,
        board: BoardWorkspaceModel,
        listNotePendingDeletion: Binding<NoteValue?>,
        compactNavigation: Binding<CompactNavigationState>,
        prefersSplitNavigation: Bool,
        onSync: @escaping () -> Void
    ) -> some View {
        modifier(
            NotesPresentationModifier(
                notesModel: notesModel,
                board: board,
                listNotePendingDeletion: listNotePendingDeletion,
                compactNavigation: compactNavigation,
                prefersSplitNavigation: prefersSplitNavigation,
                onSync: onSync
            )
        )
    }

    func notesMutationAlerts(model: BoardNotesModel) -> some View {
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
