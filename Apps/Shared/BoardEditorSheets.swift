import BoardifyCore
import SwiftUI

// The sheets that create and edit board items, in "Tinte & Signal" (Design.md): flat on paper
// in a `BoardifySheet`, a text field on the card surface, and rows with hairlines.

struct CreateProjectSheet: View {
    let isEnabled: Bool
    let onCreate: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @FocusState private var titleFocused: Bool

    var body: some View {
        BoardifySheet(
            title: "Projekt anlegen",
            cancelTitle: "Abbrechen",
            confirmTitle: "Sichern",
            confirmDisabled: isEnabled == false || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCancel: { dismiss() },
            onConfirm: { onCreate(title) }
        ) {
            TextField(
                "Projekttitel",
                text: $title,
                prompt: Text("Projektname").foregroundStyle(.boardifyInkSecondary)
            )
            .boardifyField()
            .focused($titleFocused)
            .disabled(isEnabled == false)
            .accessibilityLabel("Projekttitel")
        }
        .onAppear { titleFocused = true }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 180)
        #endif
    }
}

struct RenameProjectSheet: View {
    let project: ProjectValue
    let isEnabled: Bool
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @FocusState private var titleFocused: Bool

    init(project: ProjectValue, isEnabled: Bool, onSave: @escaping (String) -> Void) {
        self.project = project
        self.isEnabled = isEnabled
        self.onSave = onSave
        _title = State(initialValue: project.title)
    }

    var body: some View {
        BoardifySheet(
            title: "Projekt umbenennen",
            cancelTitle: "Abbrechen",
            confirmTitle: "Sichern",
            confirmDisabled: isEnabled == false || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCancel: { dismiss() },
            onConfirm: { onSave(title) }
        ) {
            TextField(
                "Projekttitel",
                text: $title,
                prompt: Text("Projektname").foregroundStyle(.boardifyInkSecondary)
            )
            .boardifyField()
            .focused($titleFocused)
            .disabled(isEnabled == false)
            .accessibilityLabel("Projekttitel")
        }
        .onAppear { titleFocused = true }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 180)
        #endif
    }
}

/// The workspace on screen, compared to notice a profile switch.
struct ProjectEditWorkspace: Equatable {
    let kind: WorkspaceStoreKind
    let scope: WorkspaceScope?

    @MainActor
    init(session: ProfileSession) {
        kind = session.activeKind
        scope = session.activeScope
    }
}

/// Renaming and deleting a project from its row. Both belong to the workspace the project was
/// picked in: a profile switch closes them, and the model refuses a request from another one.
private struct ProjectRowEditingModifier: ViewModifier {
    let model: BoardWorkspaceModel
    let workspace: ProjectEditWorkspace
    @Binding var renaming: ProjectEditRequest?
    @Binding var deleting: ProjectEditRequest?
    let onDeleted: () -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: $renaming) { request in
                RenameProjectSheet(project: request.project, isEnabled: model.canMutate) { title in
                    model.renameProject(request, title: title)
                    renaming = nil
                }
            }
            .itemConfirmationDialog(
                "Projekt löschen?",
                item: $deleting,
                confirmTitle: "Projekt löschen"
            ) { request in
                model.deleteProject(request)
                onDeleted()
            } onCancel: {
                model.reload()
            } message: { request in
                Text(
                    "„\(request.project.title)“ und alle zugehörigen Aufgaben werden entfernt. Das lässt sich nicht rückgängig machen.",
                    comment: "Confirmation message before deleting a project. The interpolated value is the project title."
                )
            }
            .onChange(of: workspace) {
                renaming = nil
                deleting = nil
            }
    }
}

extension View {
    func projectRowEditing(
        model: BoardWorkspaceModel,
        workspace: ProjectEditWorkspace,
        renaming: Binding<ProjectEditRequest?>,
        deleting: Binding<ProjectEditRequest?>,
        onDeleted: @escaping () -> Void
    ) -> some View {
        modifier(
            ProjectRowEditingModifier(
                model: model,
                workspace: workspace,
                renaming: renaming,
                deleting: deleting,
                onDeleted: onDeleted
            )
        )
    }
}

struct CreateTaskSheet: View {
    let columns: [BoardColumnPresentation]
    /// The column that asked for the task; without one the first open column is chosen.
    var initialColumnID: UUID?
    let isEnabled: Bool
    let onCreate: (String, UUID?, TaskPriority, Date?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var selectedColumnID: UUID?
    @State private var priority: TaskPriority = .none
    @State private var dueOn: Date?
    @FocusState private var titleFocused: Bool

    var body: some View {
        BoardifySheet(
            title: "Aufgabe anlegen",
            cancelTitle: "Abbrechen",
            confirmTitle: "Sichern",
            confirmDisabled: isEnabled == false || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCancel: { dismiss() },
            onConfirm: { onCreate(title, selectedColumnID, priority, dueOn) }
        ) {
            VStack(alignment: .leading, spacing: 0) {
                TextField(
                    "Aufgabentitel",
                    text: $title,
                    prompt: Text("Was steht an?").foregroundStyle(.boardifyInkSecondary)
                )
                .boardifyField()
                .focused($titleFocused)
                .disabled(isEnabled == false)
                .accessibilityLabel("Aufgabentitel")
                .padding(.bottom, 8)

                // The same rows as in the task itself, so a new task reads like an open one.
                TaskPropertyRow(label: Text("PRIORITÄT", comment: "Task detail property label, spelled in capitals.")) {
                    TaskPriorityMenu(priority: priority, isEnabled: isEnabled) { priority = $0 }
                }
                .taskDetailRow(separator: .visible, top: TaskDetailMetrics.sheetRowInset, bottom: TaskDetailMetrics.sheetRowInset)

                TaskPropertyRow(label: Text("FÄLLIG AM", comment: "Task detail property label, spelled in capitals.")) {
                    TaskDueDateButton(dueAt: dueOn, isEnabled: isEnabled) { dueOn = $0 }
                }
                .taskDetailRow(separator: .visible, top: TaskDetailMetrics.sheetRowInset, bottom: TaskDetailMetrics.sheetRowInset)

                if let columnIndex = columns.firstIndex(where: { $0.id == selectedColumnID }) {
                    TaskPropertyRow(label: Text("SPALTE", comment: "Task detail property label, spelled in capitals.")) {
                        TaskColumnMenu(
                            columns: columns,
                            currentIndex: columnIndex,
                            isEnabled: isEnabled,
                            hint: nil
                        ) { selectedColumnID = $0 }
                    }
                    .taskDetailRow(separator: .visible, top: TaskDetailMetrics.sheetRowInset, bottom: TaskDetailMetrics.sheetRowInset)
                }
            }
        }
        .onAppear {
            if selectedColumnID == nil {
                selectedColumnID = columns.first(where: { $0.id == initialColumnID })?.id
                    ?? columns.first(where: { $0.column.role != .completion })?.id
                    ?? columns.first?.id
            }
            titleFocused = true
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 360)
        #endif
    }
}

/// The column's name and whether checking a task off moves it here.
private struct ColumnTitleAndRoleFields: View {
    @Binding var title: String
    @Binding var isCompletion: Bool
    let isEnabled: Bool
    var titleFocused: FocusState<Bool>.Binding

    var body: some View {
        TextField(
            "Spaltentitel",
            text: $title,
            prompt: Text("Spaltenname").foregroundStyle(.boardifyInkSecondary)
        )
        .boardifyField()
        .focused(titleFocused)
        .disabled(isEnabled == false)
        .accessibilityLabel("Spaltentitel")
        .padding(.bottom, 8)

        Toggle("Als Erledigt-Spalte verwenden", isOn: $isCompletion)
            .disabled(isEnabled == false)
            .accessibilityLabel("Als Erledigt-Spalte verwenden")
            .accessibilityHint("Eine andere Erledigt-Spalte wird dabei zurückgesetzt. Das Board darf auch ohne Erledigt-Spalte bleiben.")
            .boardifySheetRow()
    }
}

struct CreateColumnSheet: View {
    let isEnabled: Bool
    let onCreate: (String, BoardColumnRole) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var isCompletion = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        BoardifySheet(
            title: "Spalte anlegen",
            cancelTitle: "Abbrechen",
            confirmTitle: "Sichern",
            confirmDisabled: isEnabled == false || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCancel: { dismiss() },
            onConfirm: { onCreate(title, isCompletion ? .completion : .none) }
        ) {
            VStack(alignment: .leading, spacing: 0) {
                ColumnTitleAndRoleFields(
                    title: $title,
                    isCompletion: $isCompletion,
                    isEnabled: isEnabled,
                    titleFocused: $titleFocused
                )
            }
        }
        .onAppear { titleFocused = true }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 220)
        #endif
    }
}

struct EditColumnSheet: View {
    let column: BoardColumnValue
    let columns: [BoardColumnPresentation]
    let taskCount: Int
    let isEnabled: Bool
    let onSave: (String, BoardColumnRole) -> Void
    let onDelete: (UUID?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var isCompletion: Bool
    @State private var destinationID: UUID?
    @State private var confirmsDelete = false
    @FocusState private var titleFocused: Bool

    init(
        column: BoardColumnValue,
        columns: [BoardColumnPresentation],
        taskCount: Int,
        isEnabled: Bool,
        onSave: @escaping (String, BoardColumnRole) -> Void,
        onDelete: @escaping (UUID?) -> Void
    ) {
        self.column = column
        self.columns = columns
        self.taskCount = taskCount
        self.isEnabled = isEnabled
        self.onSave = onSave
        self.onDelete = onDelete
        _title = State(initialValue: column.title)
        _isCompletion = State(initialValue: column.role == .completion)
        _destinationID = State(initialValue: columns.first(where: { $0.id != column.id })?.id)
    }

    private var destinations: [BoardColumnPresentation] {
        columns.filter { $0.id != column.id }
    }

    private var canDelete: Bool {
        isEnabled && (taskCount == 0 || destinationID != nil)
    }

    var body: some View {
        BoardifySheet(
            title: "Spalte bearbeiten",
            cancelTitle: "Abbrechen",
            confirmTitle: "Sichern",
            confirmDisabled: isEnabled == false || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCancel: { dismiss() },
            onConfirm: { onSave(title, isCompletion ? .completion : .none) }
        ) {
            VStack(alignment: .leading, spacing: 0) {
                ColumnTitleAndRoleFields(
                    title: $title,
                    isCompletion: $isCompletion,
                    isEnabled: isEnabled,
                    titleFocused: $titleFocused
                )

                if taskCount > 0 {
                    BoardifyMenuPickerRow(title: "Zielspalte für Karten", selection: $destinationID) {
                        ForEach(destinations) { destination in
                            Text(destination.column.title).tag(Optional(destination.id))
                        }
                    }
                    .disabled(isEnabled == false || destinations.isEmpty)
                    .accessibilityLabel("Zielspalte für Karten")
                    .accessibilityHint("Karten dieser Spalte werden beim Löschen dorthin verschoben")
                }

                BoardifyDestructiveButton {
                    confirmsDelete = true
                } label: {
                    Text("Spalte löschen")
                }
                .disabled(canDelete == false)
                .accessibilityLabel("Spalte löschen")
                .accessibilityHint(
                    taskCount == 0
                        ? "Entfernt die leere Spalte"
                        : "Verschiebt die Karten in die Zielspalte und entfernt diese Spalte"
                )
                // On the button, so the question opens where it was asked.
                .confirmationDialog(
                    "Spalte löschen?",
                    isPresented: $confirmsDelete,
                    titleVisibility: .visible
                ) {
                    Button("Spalte löschen", role: .destructive) {
                        onDelete(taskCount == 0 ? nil : destinationID)
                    }
                    Button("Abbrechen", role: .cancel) {}
                } message: {
                    if taskCount == 0 {
                        Text(
                            "Die leere Spalte wird entfernt. Das lässt sich nicht rückgängig machen.",
                            comment: "Confirmation message before deleting an empty board column."
                        )
                    } else {
                        Text(
                            "Die Karten werden in die gewählte Spalte verschoben. Das lässt sich nicht rückgängig machen.",
                            comment: "Confirmation message before deleting a board column that still has tasks."
                        )
                    }
                }
            }
        }
        .onAppear { titleFocused = true }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
    }
}

struct EditTagSheet: View {
    let tag: TagValue
    let isEnabled: Bool
    let onSave: (String, BoardTagColor) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var color: BoardTagColor
    @FocusState private var nameFocused: Bool

    init(tag: TagValue, isEnabled: Bool, onSave: @escaping (String, BoardTagColor) -> Void) {
        self.tag = tag
        self.isEnabled = isEnabled
        self.onSave = onSave
        _name = State(initialValue: tag.name)
        _color = State(initialValue: BoardTagColor(rawValue: tag.colorValue) ?? .orange)
    }

    var body: some View {
        BoardifySheet(
            title: "Tag bearbeiten",
            cancelTitle: "Abbrechen",
            confirmTitle: "Sichern",
            confirmDisabled: isEnabled == false || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCancel: { dismiss() },
            onConfirm: { onSave(name, color) }
        ) {
            TagNameAndColorFields(name: $name, color: $color, isEnabled: isEnabled, nameFocused: $nameFocused)
        }
        .onAppear { nameFocused = true }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 220)
        #endif
    }
}

struct EditSubtaskSheet: View {
    let subtask: SubtaskValue
    let isEnabled: Bool
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @FocusState private var titleFocused: Bool

    init(subtask: SubtaskValue, isEnabled: Bool, onSave: @escaping (String) -> Void) {
        self.subtask = subtask
        self.isEnabled = isEnabled
        self.onSave = onSave
        _title = State(initialValue: subtask.title)
    }

    var body: some View {
        BoardifySheet(
            title: "Schritt bearbeiten",
            cancelTitle: "Abbrechen",
            confirmTitle: "Sichern",
            confirmDisabled: isEnabled == false || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCancel: { dismiss() },
            onConfirm: { onSave(title) }
        ) {
            TextField(
                "Schritt",
                text: $title,
                prompt: Text("Titel").foregroundStyle(.boardifyInkSecondary)
            )
            .boardifyField()
            .focused($titleFocused)
            .disabled(isEnabled == false)
            .accessibilityLabel("Titel des Schritts")
        }
        .onAppear { titleFocused = true }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 180)
        #endif
    }
}

enum BoardTagPalette {
    static func color(for rawValue: String) -> Color {
        switch BoardTagColor(rawValue: rawValue) {
        case .orange: .orange
        case .blue: .blue
        case .green: .green
        case .purple: .purple
        case .red: .red
        case .gray, .none: .secondary
        }
    }

    static func label(for color: BoardTagColor) -> String {
        switch color {
        case .orange:
            String(localized: "Orange", comment: "Tag color option orange.")
        case .blue:
            String(localized: "Blau", comment: "Tag color option blue.")
        case .green:
            String(localized: "Grün", comment: "Tag color option green.")
        case .purple:
            String(localized: "Violett", comment: "Tag color option purple.")
        case .red:
            String(localized: "Rot", comment: "Tag color option red.")
        case .gray:
            String(localized: "Grau", comment: "Tag color option gray.")
        }
    }
}

#Preview("Blatt – Aufgabe anlegen") {
    CreateTaskSheet(columns: [], isEnabled: true) { _, _, _, _ in }
}

#Preview("Blatt – Spalte anlegen") {
    CreateColumnSheet(isEnabled: true) { _, _ in }
}
