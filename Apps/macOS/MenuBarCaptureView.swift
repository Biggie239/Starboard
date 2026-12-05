import BoardifyCore
import SwiftUI

/// Where the switch for the menu bar capture is kept. It belongs to this Mac, not to a profile.
enum MenuBarCapturePreference {
    static let isVisibleKey = "boardify.menuBarCapture.isVisible"
}

/// The window of the menu bar capture on paper: title, project and due day. Return adds and, once the
/// task is saved, closes after the confirmation was in view for a moment; Escape closes. What
/// happened is said in words with a symbol and announced to VoiceOver; a failure stays open.
struct MenuBarCaptureView: View {
    @Bindable var model: QuickCaptureModel

    /// How long the confirmation stays in view before the window closes.
    private static let confirmationDuration = Duration.seconds(1)

    @Environment(\.dismiss) private var dismiss
    @FocusState private var titleFocused: Bool
    /// The one pending close after a success; a new capture or closing the window cancels it.
    @State private var pendingClose: Task<Void, Never>?
    /// Counts how often the window closed. A save that finishes after the window closed, even
    /// if it opened again meanwhile, never closes it.
    @State private var closings = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Aufgabe hinzufügen")
                .font(.headline)
                .foregroundStyle(.boardifyInk)
                .accessibilityAddTraits(.isHeader)
            switch model.availability {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            case .noProject:
                CaptureMessage(
                    text: IntegrationIntentError.command(.noProject).localizedStringResource,
                    systemImage: "folder.badge.plus"
                )
            case let .unavailable(error):
                CaptureMessage(
                    text: IntegrationIntentError.lookup(error).localizedStringResource,
                    systemImage: "exclamationmark.triangle"
                )
                Button("Erneut versuchen") {
                    Task { await model.prepare() }
                }
                .buttonStyle(.borderless)
                .font(.body.weight(.medium))
                .tint(.boardifyInk)
            case .ready:
                form
            }
        }
        .padding(16)
        .frame(width: 360, alignment: .leading)
        .background(.boardifyPaper)
        .onExitCommand { dismiss() }
        .task {
            // The window opens anew each time: type right away and read the projects again.
            titleFocused = true
            await model.prepare()
        }
        .onChange(of: model.availability) {
            // On the first opening the field only exists once the projects are read.
            if model.availability == .ready {
                titleFocused = true
            }
        }
        .onChange(of: model.outcome) {
            if let announcement {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
        .onChange(of: model.title) {
            // Typing the next task during the confirmation keeps the window open for it.
            if model.title.isEmpty == false {
                pendingClose?.cancel()
            }
        }
        .onDisappear {
            closings += 1
            pendingClose?.cancel()
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField(
                "Aufgabentitel",
                text: $model.title,
                prompt: Text("Was steht an?").foregroundStyle(.boardifyInkSecondary)
            )
            .boardifyField()
            .focused($titleFocused)
            .padding(.bottom, 6)
            BoardifyMenuPickerRow(title: "Projekt", selection: $model.selectedProjectID) {
                ForEach(model.projects, id: \.id) { project in
                    Text(project.title).tag(Optional(project.id))
                }
            }
            BoardifyMenuPickerRow(title: "Fällig", selection: $model.due) {
                Text("Keine").tag(TaskCaptureDue.none)
                Text("Heute").tag(TaskCaptureDue.today)
                Text("Morgen").tag(TaskCaptureDue.tomorrow)
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                outcomeView
                Spacer(minLength: 0)
                Button("Hinzufügen") {
                    pendingClose?.cancel()
                    let closingsAtStart = closings
                    Task {
                        await model.add()
                        guard closings == closingsAtStart else { return }
                        guard case .added = model.outcome else {
                            titleFocused = true
                            return
                        }
                        pendingClose = Task {
                            // Long enough to read the confirmation, which VoiceOver announces too.
                            try? await Task.sleep(for: Self.confirmationDuration)
                            guard Task.isCancelled == false, closings == closingsAtStart else { return }
                            dismiss()
                        }
                    }
                }
                .buttonStyle(BoardifyPrimaryButtonStyle())
                // A long confirmation beside it wraps; the button keeps its size.
                .fixedSize()
                .keyboardShortcut(.defaultAction)
                .disabled(model.canAdd == false)
            }
            .padding(.top, 12)
        }
    }

    @ViewBuilder
    private var outcomeView: some View {
        switch model.outcome {
        case let .added(task, project):
            CaptureMessage(text: Self.addedText(task: task, project: project), systemImage: "checkmark.circle")
        case let .failed(error):
            CaptureMessage(
                text: IntegrationIntentError.command(error).localizedStringResource,
                systemImage: "exclamationmark.triangle"
            )
        case nil:
            EmptyView()
        }
    }

    private var announcement: String? {
        switch model.outcome {
        case let .added(task, project):
            String(localized: Self.addedText(task: task, project: project))
        case let .failed(error):
            String(localized: IntegrationIntentError.command(error).localizedStringResource)
        case nil:
            nil
        }
    }

    /// The same words Siri uses after adding a task.
    private static func addedText(task: String, project: String) -> LocalizedStringResource {
        LocalizedStringResource(
            "„\(task)“ in „\(project)“ angelegt.",
            comment: "After adding a task with Siri or the menu bar capture. First value: task title, second: project title."
        )
    }
}

/// A result or a reason in words, with a symbol that repeats it; never color alone.
private struct CaptureMessage: View {
    let text: LocalizedStringResource
    let systemImage: String

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
        }
        .font(.callout)
        .foregroundStyle(.boardifyInk)
    }
}

/// „Schnellerfassung“ in the profile surface of the Mac: shows or hides the menu bar capture.
struct ProfileMenuBarSection: View {
    @AppStorage(MenuBarCapturePreference.isVisibleKey) private var isVisible = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Neue Aufgaben über die Menüleiste erfassen, ohne das Starboard-Fenster zu öffnen. Gilt nur für diesen Mac.")
                .font(.footnote)
                .foregroundStyle(.boardifyInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
            Toggle("In der Menüleiste zeigen", isOn: $isVisible)
                .boardifySheetRow()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

#if DEBUG
/// A local profile without Apple session, for the previews only.
@MainActor
private final class PreviewCaptureGateSource: IntegrationGateSource {
    private let session: ProfileSession
    let selection = ProfileSelection.local
    let hasStoredAppleSession = false
    let hasSettledFirstCheck = true
    let identityState = AppleProfileGateState.local

    init(session: ProfileSession) {
        self.session = session
    }

    var activeScope: WorkspaceScope? {
        session.activeScope
    }
}

@MainActor
private func previewCaptureModel(projects: [String]) -> QuickCaptureModel? {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("CapturePreview-\(UUID().uuidString)")
    guard let session = try? ProfileSession(rootDirectory: root) else { return nil }
    let columns = BoardDefaultColumnTitles(first: "Offen", second: "In Arbeit", completion: "Erledigt")
    for title in projects {
        _ = try? session.repositories.board.createProject(title: title, details: nil, columnTitles: columns)
    }
    let gate = IntegrationWorkspaceGate(source: PreviewCaptureGateSource(session: session), timeout: .zero)
    let capture = TaskCaptureService(
        session: session,
        projectMemory: UserDefaultsTaskCaptureProjectMemory(),
        windowSelection: MemoryBoardProjectSelectionStore()
    )
    let publisher = TodaySnapshotPublisher(session: session, gate: gate, store: TodaySnapshotStore(rootDirectory: root))
    return QuickCaptureModel(
        catalog: IntegrationCatalog(session: session, gate: gate),
        capture: capture,
        commands: IntegrationCommands(
            session: session,
            gate: gate,
            capture: capture,
            completion: TodayTaskCompletionService(session: session, gate: gate, publisher: publisher)
        )
    )
}

#Preview("Schnellerfassung") {
    if let model = previewCaptureModel(projects: ["Kunden", "Privat"]) {
        MenuBarCaptureView(model: model)
    }
}

#Preview("Schnellerfassung – ohne Projekt") {
    if let model = previewCaptureModel(projects: []) {
        MenuBarCaptureView(model: model)
    }
}

#Preview("Profil – Schnellerfassung") {
    ProfileMenuBarSection()
        .padding()
        .frame(width: 480)
}
#endif
