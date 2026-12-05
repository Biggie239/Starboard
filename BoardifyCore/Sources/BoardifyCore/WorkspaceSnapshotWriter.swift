import Foundation
import SwiftData

public enum WorkspaceSnapshotWriterError: Error, Equatable, Sendable {
    case targetNotEmpty(WorkspaceContentSummary)
    case targetChangedDuringWrite(WorkspaceContentSummary)
}

/// The workspace is no longer the one the replacement was approved for. Nothing was replaced.
struct WorkspaceChangedBeforeReplace: Error, Equatable, Sendable {
    let current: WorkspaceSnapshot
}

public enum WorkspaceSnapshotReplaceError: Error, Equatable, Sendable {
    /// The replacement was saved, but reading it back gave a different workspace.
    case replacedWorkspaceDiffers(WorkspaceContentSummary)
    /// The replacement was saved, but it could not be read back for the check.
    case verificationFailed
}

/// Not bound to an actor: every step uses its own context, so a restore can run off the
/// main actor.
public final class WorkspaceSnapshotWriter {
    private let container: ModelContainer
    private let transactionRunner: (ModelContext, () throws -> Void) throws -> Void
    private let replacementReader: (ModelContainer) throws -> WorkspaceSnapshot

    init(container: ModelContainer) {
        self.container = container
        transactionRunner = { context, block in
            try context.transaction(block: block)
        }
        replacementReader = Self.readWorkspaceMetadata
    }

    init(
        container: ModelContainer,
        transactionRunner: @escaping (ModelContext, () throws -> Void) throws -> Void,
        replacementReader: @escaping (ModelContainer) throws -> WorkspaceSnapshot = WorkspaceSnapshotWriter.readWorkspaceMetadata
    ) {
        self.container = container
        self.transactionRunner = transactionRunner
        self.replacementReader = replacementReader
    }

    /// The replacement check reads metadata only; attachment bytes are compared one by one.
    static func readWorkspaceMetadata(from container: ModelContainer) throws -> WorkspaceSnapshot {
        try WorkspaceSnapshotRepository(container: container).read(includingAttachmentData: false)
    }

    public func writeToEmptyWorkspace(_ snapshot: WorkspaceSnapshot) throws {
        try WorkspaceSnapshotRepository.validate(snapshot)

        let normalizedSnapshot = snapshot.normalizedByID()
        let context = ModelContext(container)
        var writtenGraph: WorkspaceModelGraph?

        do {
            try transactionRunner(context) { [self] in
                let targetSummary = try targetContentSummary(in: context)
                guard targetSummary.isEmpty else {
                    throw WorkspaceSnapshotWriterError.targetNotEmpty(targetSummary)
                }

                let graph = WorkspaceModelGraph(snapshot: normalizedSnapshot)
                graph.insert(into: context)
                writtenGraph = graph
            }
        } catch {
            context.rollback()
            throw error
        }

        guard let writtenGraph else {
            preconditionFailure("A successful writer transaction must retain its inserted model graph.")
        }

        let observedSnapshot: WorkspaceSnapshot
        do {
            observedSnapshot = try WorkspaceSnapshotRepository(container: container).read()
        } catch {
            let verificationError = error
            try compensate(for: writtenGraph)
            throw verificationError
        }

        guard observedSnapshot == normalizedSnapshot else {
            let observedSummary = WorkspaceContentSummary(snapshot: observedSnapshot)
            try compensate(for: writtenGraph)
            throw WorkspaceSnapshotWriterError.targetChangedDuringWrite(observedSummary)
        }
    }

    /// Deletes the whole workspace and inserts `snapshot` in one transaction.
    /// A failing transaction leaves the previous workspace untouched. Once the transaction
    /// is saved, every later failure is a `WorkspaceSnapshotReplaceError`: the replacement
    /// is stored, only its check did not succeed.
    ///
    /// The check never holds a second copy of all attachments: metadata is compared as a
    /// whole, attachment bytes one at a time.
    ///
    /// With `expected`, the transaction first reads the workspace without attachment bytes
    /// and throws `WorkspaceChangedBeforeReplace` unless it still is `expected`: a change by
    /// another writer of the store, such as an iCloud import after the safety backup, is not
    /// deleted unseen. SwiftData offers no lock across contexts, so this narrows the gap to
    /// the transaction itself; it does not close it.
    func replaceWorkspace(with snapshot: WorkspaceSnapshot, expecting expected: WorkspaceSnapshot? = nil) throws {
        try WorkspaceSnapshotRepository.validate(snapshot)

        let normalizedSnapshot = snapshot.normalizedByID()
        // In its own scope, so the save context and its models are gone before the check.
        try autoreleasepool {
            try commitReplacement(normalizedSnapshot, expecting: expected)
        }

        let observedSnapshot: WorkspaceSnapshot
        do {
            observedSnapshot = try replacementReader(container)
        } catch {
            throw WorkspaceSnapshotReplaceError.verificationFailed
        }
        guard observedSnapshot == normalizedSnapshot.withoutAttachmentData() else {
            throw WorkspaceSnapshotReplaceError.replacedWorkspaceDiffers(WorkspaceContentSummary(snapshot: observedSnapshot))
        }
        for attachment in normalizedSnapshot.attachments {
            let matches: Bool
            do {
                matches = try autoreleasepool {
                    try storedAttachmentData(id: attachment.id) == (attachment.data ?? Data())
                }
            } catch {
                throw WorkspaceSnapshotReplaceError.verificationFailed
            }
            guard matches else {
                throw WorkspaceSnapshotReplaceError.replacedWorkspaceDiffers(WorkspaceContentSummary(snapshot: observedSnapshot))
            }
        }
    }

    private func commitReplacement(_ snapshot: WorkspaceSnapshot, expecting expected: WorkspaceSnapshot?) throws {
        let context = ModelContext(container)
        do {
            try transactionRunner(context) {
                if let expected {
                    let current = try WorkspaceSnapshotRepository.read(in: context, includingAttachmentData: false)
                    guard current == expected else { throw WorkspaceChangedBeforeReplace(current: current) }
                }
                try deleteWorkspaceContent(in: context)
                WorkspaceModelGraph(snapshot: snapshot).insert(into: context)
            }
        } catch {
            context.rollback()
            throw error
        }
    }

    private func storedAttachmentData(id: UUID) throws -> Data {
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<Attachment>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let attachment = try context.fetch(descriptor).first else {
            throw WorkspaceSnapshotReplaceError.verificationFailed
        }
        return attachment.data ?? Data()
    }

    private func deleteWorkspaceContent(in context: ModelContext) throws {
        try deleteAll(Attachment.self, in: context)
        try deleteAll(CalendarEvent.self, in: context)
        try deleteAll(NoteTag.self, in: context)
        try deleteAll(Note.self, in: context)
        try deleteAll(TaskTag.self, in: context)
        try deleteAll(Tag.self, in: context)
        try deleteAll(Subtask.self, in: context)
        try deleteAll(BoardTask.self, in: context)
        try deleteAll(BoardColumn.self, in: context)
        try deleteAll(Project.self, in: context)
    }

    private func deleteAll<Model: PersistentModel>(_ type: Model.Type, in context: ModelContext) throws {
        for model in try context.fetch(FetchDescriptor<Model>()) {
            context.delete(model)
        }
    }

    private func targetContentSummary(in context: ModelContext) throws -> WorkspaceContentSummary {
        try WorkspaceContentSummary(
            projects: context.fetchCount(FetchDescriptor<Project>()),
            boardColumns: context.fetchCount(FetchDescriptor<BoardColumn>()),
            tasks: context.fetchCount(FetchDescriptor<BoardTask>()),
            subtasks: context.fetchCount(FetchDescriptor<Subtask>()),
            tags: context.fetchCount(FetchDescriptor<Tag>()),
            taskTags: context.fetchCount(FetchDescriptor<TaskTag>()),
            noteTags: context.fetchCount(FetchDescriptor<NoteTag>()),
            notes: context.fetchCount(FetchDescriptor<Note>()),
            calendarEvents: context.fetchCount(FetchDescriptor<CalendarEvent>()),
            attachments: context.fetchCount(FetchDescriptor<Attachment>())
        )
    }

    private func compensate(for graph: WorkspaceModelGraph) throws {
        let context = ModelContext(container)
        do {
            try context.transaction {
                graph.delete(from: context)
            }
        } catch {
            context.rollback()
            throw error
        }
    }
}

private struct WorkspaceModelGraph {
    let projects: [Project]
    let columns: [BoardColumn]
    let tasks: [BoardTask]
    let subtasks: [Subtask]
    let tags: [Tag]
    let taskTags: [TaskTag]
    let notes: [Note]
    let noteTags: [NoteTag]
    let events: [CalendarEvent]
    let attachments: [Attachment]

    init(snapshot: WorkspaceSnapshot) {
        let projects = Dictionary(uniqueKeysWithValues: snapshot.projects.map { value in
            (
                value.id,
                Project(
                    id: value.id,
                    title: value.title,
                    details: value.details,
                    sortOrder: value.sortOrder,
                    isArchived: value.isArchived,
                    createdAt: value.createdAt,
                    modifiedAt: value.modifiedAt
                )
            )
        })
        let columns = Dictionary(uniqueKeysWithValues: snapshot.boardColumns.map { value in
            (
                value.id,
                BoardColumn(
                    id: value.id,
                    title: value.title,
                    sortOrder: value.sortOrder,
                    role: value.role.rawValue,
                    project: value.projectID.flatMap { projects[$0] },
                    createdAt: value.createdAt,
                    modifiedAt: value.modifiedAt
                )
            )
        })
        let tasks = Dictionary(uniqueKeysWithValues: snapshot.tasks.map { value in
            (
                value.id,
                BoardTask(
                    id: value.id,
                    title: value.title,
                    details: value.details,
                    priority: value.priority,
                    dueAt: value.dueAt,
                    completedAt: value.completedAt,
                    sortOrder: value.sortOrder,
                    project: value.projectID.flatMap { projects[$0] },
                    column: value.columnID.flatMap { columns[$0] },
                    createdAt: value.createdAt,
                    modifiedAt: value.modifiedAt
                )
            )
        })
        let subtasks = Dictionary(uniqueKeysWithValues: snapshot.subtasks.map { value in
            (
                value.id,
                Subtask(
                    id: value.id,
                    title: value.title,
                    isCompleted: value.isCompleted,
                    sortOrder: value.sortOrder,
                    task: value.taskID.flatMap { tasks[$0] },
                    createdAt: value.createdAt,
                    modifiedAt: value.modifiedAt
                )
            )
        })
        let tags = Dictionary(uniqueKeysWithValues: snapshot.tags.map { value in
            (
                value.id,
                Tag(
                    id: value.id,
                    name: value.name,
                    colorValue: value.colorValue,
                    createdAt: value.createdAt,
                    modifiedAt: value.modifiedAt
                )
            )
        })
        let taskTags = Dictionary(uniqueKeysWithValues: snapshot.taskTags.map { value in
            (
                value.id,
                TaskTag(
                    id: value.id,
                    task: value.taskID.flatMap { tasks[$0] },
                    tag: value.tagID.flatMap { tags[$0] },
                    createdAt: value.createdAt,
                    modifiedAt: value.modifiedAt
                )
            )
        })
        let notes = Dictionary(uniqueKeysWithValues: snapshot.notes.map { value in
            (
                value.id,
                Note(
                    id: value.id,
                    title: value.title,
                    markdown: value.markdown,
                    project: value.projectID.flatMap { projects[$0] },
                    createdAt: value.createdAt,
                    modifiedAt: value.modifiedAt
                )
            )
        })
        let noteTags = Dictionary(uniqueKeysWithValues: snapshot.noteTags.map { value in
            (
                value.id,
                NoteTag(
                    id: value.id,
                    note: value.noteID.flatMap { notes[$0] },
                    tag: value.tagID.flatMap { tags[$0] },
                    createdAt: value.createdAt,
                    modifiedAt: value.modifiedAt
                )
            )
        })
        let events = Dictionary(uniqueKeysWithValues: snapshot.calendarEvents.map { value in
            (
                value.id,
                CalendarEvent(
                    id: value.id,
                    title: value.title,
                    details: value.details,
                    startsAt: value.startsAt,
                    endsAt: value.endsAt,
                    isAllDay: value.isAllDay,
                    recurrenceValue: value.recurrenceValue,
                    project: value.projectID.flatMap { projects[$0] },
                    createdAt: value.createdAt,
                    modifiedAt: value.modifiedAt
                )
            )
        })
        let attachments = Dictionary(uniqueKeysWithValues: snapshot.attachments.map { value in
            (
                value.id,
                Attachment(
                    id: value.id,
                    fileName: value.fileName,
                    mediaType: value.mediaType,
                    byteCount: value.byteCount,
                    checksum: value.checksum,
                    data: value.data,
                    project: value.projectID.flatMap { projects[$0] },
                    task: value.taskID.flatMap { tasks[$0] },
                    note: value.noteID.flatMap { notes[$0] },
                    createdAt: value.createdAt,
                    modifiedAt: value.modifiedAt
                )
            )
        })

        self.projects = Array(projects.values)
        self.columns = Array(columns.values)
        self.tasks = Array(tasks.values)
        self.subtasks = Array(subtasks.values)
        self.tags = Array(tags.values)
        self.taskTags = Array(taskTags.values)
        self.notes = Array(notes.values)
        self.noteTags = Array(noteTags.values)
        self.events = Array(events.values)
        self.attachments = Array(attachments.values)
    }

    func insert(into context: ModelContext) {
        projects.forEach(context.insert)
        columns.forEach(context.insert)
        tasks.forEach(context.insert)
        subtasks.forEach(context.insert)
        tags.forEach(context.insert)
        taskTags.forEach(context.insert)
        notes.forEach(context.insert)
        noteTags.forEach(context.insert)
        events.forEach(context.insert)
        attachments.forEach(context.insert)
    }

    func delete(from context: ModelContext) {
        delete(attachments, from: context)
        delete(events, from: context)
        delete(noteTags, from: context)
        delete(notes, from: context)
        delete(taskTags, from: context)
        delete(tags, from: context)
        delete(subtasks, from: context)
        delete(tasks, from: context)
        delete(columns, from: context)
        delete(projects, from: context)
    }

    private func delete<Model: PersistentModel>(_ models: [Model], from context: ModelContext) {
        for model in models {
            let persistedModel: Model? = context.registeredModel(for: model.persistentModelID)
                ?? (context.model(for: model.persistentModelID) as? Model)
            if let persistedModel {
                context.delete(persistedModel)
            }
        }
    }
}

extension WorkspaceSnapshot {
    func normalizedByID() -> WorkspaceSnapshot {
        WorkspaceSnapshot(
            projects: projects.sortedByID(\.id),
            boardColumns: boardColumns.sortedByID(\.id),
            tasks: tasks.sortedByID(\.id),
            subtasks: subtasks.sortedByID(\.id),
            tags: tags.sortedByID(\.id),
            taskTags: taskTags.sortedByID(\.id),
            noteTags: noteTags.sortedByID(\.id),
            notes: notes.sortedByID(\.id),
            calendarEvents: calendarEvents.sortedByID(\.id),
            attachments: attachments.sortedByID(\.id)
        )
    }
}

private extension Array {
    func sortedByID(_ id: (Element) -> UUID) -> [Element] {
        sorted { id($0).uuidString < id($1).uuidString }
    }
}

private extension WorkspaceSnapshot {
    func withoutAttachmentData() -> WorkspaceSnapshot {
        WorkspaceSnapshot(
            projects: projects,
            boardColumns: boardColumns,
            tasks: tasks,
            subtasks: subtasks,
            tags: tags,
            taskTags: taskTags,
            noteTags: noteTags,
            notes: notes,
            calendarEvents: calendarEvents,
            attachments: attachments.map { value in
                AttachmentValue(id: value.id, fileName: value.fileName, mediaType: value.mediaType, byteCount: value.byteCount, checksum: value.checksum, data: nil, createdAt: value.createdAt, modifiedAt: value.modifiedAt, projectID: value.projectID, taskID: value.taskID, noteID: value.noteID)
            }
        )
    }
}
