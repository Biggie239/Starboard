import BoardifyCore
import OSLog
import PhotosUI
import QuickLook
import SwiftUI
#if os(iOS)
import UIKit
#endif
import UniformTypeIdentifiers

/// Presentation state shared by the attachment rows and the container that presents
/// the pickers and dialogs. Presentations live on the container, not on `Form` rows,
/// because rows can be rebuilt while a picker is on screen.
struct AttachmentPresentationState {
    var showsFileImporter = false
    var showsPhotoPicker = false
    /// Where the open picker's selection goes: the task/note and profile shown when the
    /// user pressed the add button, not whatever is shown when the picker returns.
    /// Consumed by the picker's result; a cancelled picker's target is replaced on the
    /// next open (clearing it on dismissal could race the photo selection).
    var pendingImportTarget: AttachmentImportTarget?
    var photoItem: PhotosPickerItem?
    var previewURL: URL?
    var pendingDeletion: AttachmentValue?
}

/// Attachment list with add, preview and delete, placed inside a `Form`.
/// Sharing happens from the Quick Look preview, which has the system share button.
/// Pair it with `attachmentPresentation(model:isEnabled:state:)` on the container.
struct AttachmentsSection: View {
    let model: BoardAttachmentsModel
    let isEnabled: Bool
    @Binding var state: AttachmentPresentationState

    var body: some View {
        Section {
            AttachmentListRows(model: model, isEnabled: isEnabled, state: $state)
        } header: {
            Text("Anhänge")
        } footer: {
            Text("Bis zu 25 MB pro Datei.")
        }
    }
}

/// The rows of an attachment list: the attachments, the add menu and on the iPad the drop
/// row. Each is a row of its own, so it fits a `Form` section or a plain `List`.
struct AttachmentListRows: View {
    let model: BoardAttachmentsModel
    let isEnabled: Bool
    @Binding var state: AttachmentPresentationState
    @Environment(\.boardifyShowsWideLayout) private var showsWideLayout

    private var canAdd: Bool { isEnabled && model.canMutate }

    var body: some View {
        if model.loadState == .failed {
            AttachmentsLoadFailure(model: model)
        } else if model.attachments.isEmpty {
            Text("Noch keine Anhänge")
                .foregroundStyle(.boardifyInkSecondary)
        } else {
            ForEach(model.attachments) { attachment in
                AttachmentRow(
                    attachment: attachment,
                    isAvailable: model.unavailableIDs.contains(attachment.id) == false,
                    canDelete: canAdd,
                    onPreview: { state.previewURL = model.previewFile(for: attachment.id) },
                    onDelete: { state.pendingDeletion = attachment }
                )
            }
        }

        Menu {
            Button {
                state.pendingImportTarget = model.importTarget()
                state.showsFileImporter = true
            } label: {
                Label("Aus Dateien", systemImage: "folder")
            }
            Button {
                state.pendingImportTarget = model.importTarget()
                state.showsPhotoPicker = true
            } label: {
                Label("Aus Fotos", systemImage: "photo")
            }
        } label: {
            Label("Anhang hinzufügen", systemImage: "paperclip")
                .foregroundStyle(canAdd ? Color.boardifyInk : Color.boardifyInkSecondary)
        }
        .disabled(canAdd == false)

        #if os(iOS)
        // Where another app fits beside Boardify (user decision of 11.10.2026): by the room the
        // window has, not by the kind of device.
        if canAdd, showsWideLayout {
            AttachmentDropRow(model: model, isEnabled: isEnabled)
        }
        #endif
    }
}

extension View {
    /// Pickers, drop target, Quick Look and dialogs for an `AttachmentsSection`.
    func attachmentPresentation(
        model: BoardAttachmentsModel,
        isEnabled: Bool,
        state: Binding<AttachmentPresentationState>
    ) -> some View {
        modifier(AttachmentImportModifier(model: model, isEnabled: isEnabled, state: state))
            .modifier(AttachmentDialogModifier(model: model, state: state))
    }
}

private struct AttachmentImportModifier: ViewModifier {
    let model: BoardAttachmentsModel
    let isEnabled: Bool
    @Binding var state: AttachmentPresentationState

    private var canAdd: Bool { isEnabled && model.canMutate }

    func body(content: Content) -> some View {
        content
            #if os(macOS)
            // The whole editor accepts files and photos on the Mac. An iOS form passes
            // drops from other apps to none of its SwiftUI targets; see AttachmentDropRow.
            .onDrop(of: [.item], isTargeted: nil) { providers in
                guard canAdd, let target = model.importTarget() else { return false }
                Task { await importDrop(of: providers, to: target, model: model) }
                return true
            }
            #endif
            .fileImporter(isPresented: $state.showsFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                let target = state.pendingImportTarget
                state.pendingImportTarget = nil
                guard case .success(let urls) = result, let target else { return }
                var group = AttachmentImportGroup(model: model, target: target)
                for url in urls {
                    group.importFile(at: url)
                }
                group.finish()
            }
            .photosPicker(isPresented: $state.showsPhotoPicker, selection: $state.photoItem, matching: .images)
            .onChange(of: state.photoItem) {
                guard let item = state.photoItem else { return }
                state.photoItem = nil
                let target = state.pendingImportTarget
                state.pendingImportTarget = nil
                // Loading may finish after the editor closed; the target stays the picker's origin.
                guard let target else { return }
                Task { await importPhoto(item, to: target) }
            }
    }

    /// Loads the photo as a file, so its size is checked while reading, not after.
    private func importPhoto(_ item: PhotosPickerItem, to target: AttachmentImportTarget) async {
        let picked: PickedPhotoFile
        do {
            guard let file = try await item.loadTransferable(type: PickedPhotoFile.self) else {
                model.reportImportFailure()
                return
            }
            picked = file
        } catch BoardRepositoryError.attachmentTooLarge {
            model.reportTooLarge()
            return
        } catch {
            model.reportImportFailure()
            return
        }
        defer { picked.discard() }
        let stamp = Date.now.formatted(Date.ISO8601FormatStyle(timeSeparator: .omitted, timeZone: .current).year().month().day().time(includingFractionalSeconds: false))
        let fileExtension = picked.url.pathExtension.isEmpty ? "jpg" : picked.url.pathExtension
        model.importFile(at: picked.url, to: target, fileName: "Foto-\(stamp).\(fileExtension)")
    }
}

/// A picked photo copied into a private folder of its own, removed after the import.
/// The copy stops at the attachment limit, so an oversized photo never fills the disk.
private struct PickedPhotoFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            PickedPhotoFile(url: try stageImportCopy(of: received.file))
        }
    }

    func discard() {
        discardImportCopy(at: url)
    }
}

/// A dropped file or photo, copied the same way as a picked photo; it keeps its name.
/// A failed copy is kept as the result, so the drop can say why instead of vanishing.
private struct DroppedAttachmentFile: Transferable, Sendable {
    let copy: Result<URL, BoardRepositoryError>

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            do {
                return DroppedAttachmentFile(copy: .success(try stageImportCopy(of: received.file)))
            } catch let error as BoardRepositoryError {
                return DroppedAttachmentFile(copy: .failure(error))
            } catch {
                return DroppedAttachmentFile(copy: .failure(.attachmentImportFailed))
            }
        }
    }

    func discard() {
        if case .success(let url) = copy {
            discardImportCopy(at: url)
        }
    }
}

/// Imports the files of one drop one after another into the owner that was shown when
/// they were dropped: each is copied, stored and its copy removed before the next one
/// loads, and the first failure is shown once the whole drop is handled.
@MainActor
private func importDrop(of providers: [NSItemProvider], to target: AttachmentImportTarget, model: BoardAttachmentsModel) async {
    var group = AttachmentImportGroup(model: model, target: target)
    for provider in providers {
        let file = await loadDroppedFile(from: provider)
        switch file.copy {
        case .success(let url):
            group.importFile(at: url)
        case .failure(let failure):
            group.recordFailure(failure)
        }
        file.discard()
    }
    group.finish()
}

/// Starts the load on the main actor, so the provider never leaves it; the staged
/// copy is made on the provider's own queue.
@MainActor
private func loadDroppedFile(from provider: NSItemProvider) async -> DroppedAttachmentFile {
    await withCheckedContinuation { continuation in
        _ = provider.loadTransferable(type: DroppedAttachmentFile.self) { result in
            continuation.resume(returning: (try? result.get()) ?? DroppedAttachmentFile(copy: .failure(.attachmentImportFailed)))
        }
    }
}

private func stageImportCopy(of file: URL) throws -> URL {
    try AttachmentTemporaryFiles.stageCopy(
        of: file,
        in: AttachmentTemporaryFiles.importRoot,
        limit: WorkspaceBackupLimits.maximumAttachmentSize
    )
}

private func discardImportCopy(at url: URL) {
    do {
        try FileManager.default.removeItem(at: url.deletingLastPathComponent())
    } catch {
        attachmentLogger.error("Imported file copy could not be removed: \(error.logSummary, privacy: .public), \(String(describing: error), privacy: .private)")
    }
}

#if os(iOS)
/// The drop area for files and photos from other apps, shown in the wide layout. An iOS form passes such
/// drops only to UIKit drop interactions inside its rows, not to SwiftUI drop targets,
/// so this row carries one. It has a row of its own because covering the other rows
/// would block their taps.
private struct AttachmentDropRow: View {
    let model: BoardAttachmentsModel
    let isEnabled: Bool

    @State private var isTargeted = false

    var body: some View {
        Label {
            if isTargeted {
                Text("Zum Anhängen loslassen")
            } else {
                Text("Dateien hierher ziehen")
            }
        } icon: {
            // The hint text keeps the full text color; secondary gray is too faint for it.
            Image(systemName: "tray.and.arrow.down")
                .foregroundStyle(.boardifyInkSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .overlay {
            AttachmentDropInteraction(model: model, isEnabled: isEnabled, isTargeted: $isTargeted)
        }
        // VoiceOver users can drop a dragged file here as well.
        .accessibilityDropPoint(.center, description: Text("Dateien hierher ziehen"))
        .listRowBackground(isTargeted ? Color.accentColor.opacity(0.15) : nil)
    }
}

private struct AttachmentDropInteraction: UIViewRepresentable {
    let model: BoardAttachmentsModel
    let isEnabled: Bool
    @Binding var isTargeted: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, isEnabled: isEnabled, isTargeted: $isTargeted)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.addInteraction(UIDropInteraction(delegate: context.coordinator))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.model = model
        context.coordinator.isEnabled = isEnabled
        context.coordinator.isTargeted = $isTargeted
    }

    final class Coordinator: NSObject, UIDropInteractionDelegate {
        var model: BoardAttachmentsModel
        var isEnabled: Bool
        var isTargeted: Binding<Bool>

        init(model: BoardAttachmentsModel, isEnabled: Bool, isTargeted: Binding<Bool>) {
            self.model = model
            self.isEnabled = isEnabled
            self.isTargeted = isTargeted
        }

        private var canAdd: Bool { isEnabled && model.canMutate }

        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
            session.hasItemsConforming(toTypeIdentifiers: [UTType.item.identifier])
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: UIDropSession) {
            isTargeted.wrappedValue = true
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
            UIDropProposal(operation: canAdd ? .copy : .forbidden)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
            isTargeted.wrappedValue = false
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
            isTargeted.wrappedValue = false
        }

        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
            isTargeted.wrappedValue = false
            // The owner shown at the drop receives the files, even if loading ends later.
            guard canAdd, let target = model.importTarget() else { return }
            let providers = session.items.map(\.itemProvider)
            Task { [model] in
                await importDrop(of: providers, to: target, model: model)
            }
        }
    }
}
#endif

private struct AttachmentDialogModifier: ViewModifier {
    let model: BoardAttachmentsModel
    @Binding var state: AttachmentPresentationState

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .attachmentPreview($state.previewURL)
            .onChange(of: state.previewURL) {
                if state.previewURL == nil {
                    model.endPreview()
                }
            }
            .itemConfirmationDialog(
                "Anhang löschen?",
                item: $state.pendingDeletion,
                confirmTitle: "Anhang löschen",
                attachment: EditorPromptPolicy.attachment(for: .sheetDelete)
            ) { attachment in
                model.delete(id: attachment.id)
                state.pendingDeletion = nil
            } message: { attachment in
                Text("„\(attachment.fileName)“ wird entfernt. Das lässt sich nicht rückgängig machen.")
            }
            .alert("Anhang", isPresented: $model.presentsError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(BoardCopy.mutationMessage(for: model.lastError))
            }
    }
}

/// Read-only attachment list for the note reader: preview (with sharing), no editing.
struct AttachmentsReadingList: View {
    let model: BoardAttachmentsModel

    @State private var previewURL: URL?

    var body: some View {
        @Bindable var model = model
        if model.attachments.isEmpty == false || model.loadState == .failed {
            VStack(alignment: .leading, spacing: 8) {
                Text("Anhänge")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if model.loadState == .failed {
                    AttachmentsLoadFailure(model: model)
                }
                ForEach(model.attachments) { attachment in
                    AttachmentRow(
                        attachment: attachment,
                        isAvailable: model.unavailableIDs.contains(attachment.id) == false,
                        canDelete: false,
                        onPreview: { previewURL = model.previewFile(for: attachment.id) },
                        onDelete: {}
                    )
                    .padding(.vertical, 4)
                }
            }
            .attachmentPreview($previewURL)
            .onChange(of: previewURL) {
                if previewURL == nil {
                    model.endPreview()
                }
            }
            .alert("Anhang", isPresented: $model.presentsError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(BoardCopy.mutationMessage(for: model.lastError))
            }
        }
    }
}

private struct AttachmentRow: View {
    let attachment: AttachmentValue
    let isAvailable: Bool
    let canDelete: Bool
    let onPreview: () -> Void
    let onDelete: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var symbolName: String {
        guard let type = UTType(mimeType: attachment.mediaType) else { return "doc" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .audiovisualContent) { return "film" }
        if type.conforms(to: .text) { return "doc.text" }
        return "doc"
    }

    private var sizeText: String {
        attachment.byteCount.formatted(.byteCount(style: .file))
    }

    /// Size, or a note that the bytes are still coming from iCloud.
    private var detailText: String {
        isAvailable ? sizeText : String(localized: "\(sizeText) · Lädt aus iCloud …", comment: "Attachment row: file size while the file is still loading from iCloud.")
    }

    var body: some View {
        Button(action: onPreview) {
            HStack(spacing: 12) {
                Image(systemName: symbolName)
                    .foregroundStyle(.boardifyInkSecondary)
                    .frame(minWidth: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    // Full name at accessibility sizes; otherwise keep the extension visible.
                    Text(attachment.fileName)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .truncationMode(.middle)
                    Text(detailText)
                        .font(.boardifyMeta)
                        .foregroundStyle(.boardifyInkSecondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(attachment.fileName), \(detailText)", comment: "VoiceOver label of an attachment: file name, then its size or status."))
        .accessibilityHint("Öffnet die Vorschau zum Ansehen und Teilen")
        .contextMenu {
            Button(action: onPreview) {
                Label("Vorschau", systemImage: "eye")
            }
            if canDelete {
                Button(role: .destructive, action: onDelete) {
                    Label("Löschen", systemImage: "trash")
                }
            }
        }
        .accessibilityActions {
            if canDelete {
                Button("Löschen", action: onDelete)
            }
        }
        #if os(iOS)
        // Not `role: .destructive`: that removes the row before the confirmation,
        // and the later data removal then no longer matches the list (crash).
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canDelete {
                Button("Löschen", action: onDelete)
                    .tint(.red)
            }
        }
        #endif
    }
}

/// Shown instead of an empty list when the attachments could not be read.
private struct AttachmentsLoadFailure: View {
    let model: BoardAttachmentsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Anhänge konnten nicht geladen werden.", systemImage: "exclamationmark.triangle")
            Button("Neu laden") {
                model.reload()
            }
            // Ink instead of the accent colour, which is not a text colour on paper.
            .buttonStyle(.borderless)
            .tint(.boardifyInk)
        }
        .foregroundStyle(.boardifyInk)
    }
}

private let attachmentLogger = Logger(subsystem: "com.buildingvibes.boardify", category: "Attachments")

// MARK: - Preview

extension View {
    /// Shows an attachment for viewing and sharing. The preview works on a temporary copy, so
    /// on iPhone and iPad it offers no markup: an edit there would be lost without notice.
    func attachmentPreview(_ url: Binding<URL?>) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: Binding(
            get: { url.wrappedValue != nil },
            set: { isPresented in
                if isPresented == false {
                    url.wrappedValue = nil
                }
            }
        )) {
            if let previewURL = url.wrappedValue {
                ReadOnlyAttachmentPreview(url: previewURL) {
                    url.wrappedValue = nil
                }
                .ignoresSafeArea()
            }
        }
        #else
        quickLookPreview(url)
        #endif
    }
}

#if os(iOS)
/// Quick Look with editing switched off.
private struct ReadOnlyAttachmentPreview: UIViewControllerRepresentable {
    let url: URL
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url, onClose: onClose)
    }

    func makeUIViewController(context: Context) -> UINavigationController {
        let preview = QLPreviewController()
        preview.dataSource = context.coordinator
        preview.delegate = context.coordinator
        preview.navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .close,
            primaryAction: UIAction { [coordinator = context.coordinator] _ in
                coordinator.onClose()
            }
        )
        return UINavigationController(rootViewController: preview)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, QLPreviewControllerDataSource, @MainActor QLPreviewControllerDelegate {
        let url: URL
        let onClose: () -> Void

        init(url: URL, onClose: @escaping () -> Void) {
            self.url = url
            self.onClose = onClose
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            1
        }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            url as NSURL
        }

        func previewController(
            _ controller: QLPreviewController,
            editingModeFor previewItem: any QLPreviewItem
        ) -> QLPreviewItemEditingMode {
            .disabled
        }
    }
}
#endif
