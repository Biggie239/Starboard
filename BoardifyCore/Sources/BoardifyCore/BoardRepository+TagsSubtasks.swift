import Foundation
import SwiftData

extension BoardRepository {
    public func createTag(name: String, colorValue: String) throws -> TagValue {
        let tagName = try requireTitle(name, invalid: .invalidTagName)
        let color = try requireTagColor(colorValue)
        return try mutate { context in
            let timestamp = now()
            let tag = Tag(
                name: tagName,
                colorValue: color.rawValue,
                createdAt: timestamp,
                modifiedAt: timestamp
            )
            context.insert(tag)
            return TagValue(tag)
        }
    }

    /// Creates a tag and assigns it to the task in one save: either both are stored or neither.
    public func createTag(name: String, colorValue: String, assigningTo taskID: UUID) throws -> TagValue {
        let tagName = try requireTitle(name, invalid: .invalidTagName)
        let color = try requireTagColor(colorValue)
        return try mutate { context in
            let task = try requireTask(id: taskID, in: context)
            let timestamp = now()
            let tag = Tag(
                name: tagName,
                colorValue: color.rawValue,
                createdAt: timestamp,
                modifiedAt: timestamp
            )
            context.insert(tag)
            context.insert(TaskTag(task: task, tag: tag, createdAt: timestamp, modifiedAt: timestamp))
            task.modifiedAt = timestamp
            return TagValue(tag)
        }
    }

    public func updateTag(id: UUID, name: String, colorValue: String) throws -> TagValue {
        let tagName = try requireTitle(name, invalid: .invalidTagName)
        let color = try requireTagColor(colorValue)
        return try mutate { context in
            let tag = try requireTag(id: id, in: context)
            let timestamp = now()
            tag.name = tagName
            tag.colorValue = color.rawValue
            tag.modifiedAt = timestamp
            return TagValue(tag)
        }
    }

    public func deleteTag(id: UUID) throws {
        try mutate { context in
            let tag = try requireTag(id: id, in: context)
            (tag.taskTags ?? []).forEach(context.delete)
            (tag.noteTags ?? []).forEach(context.delete)
            context.delete(tag)
        }
    }

    public func assignTag(taskID: UUID, tagID: UUID) throws -> TaskTagValue {
        try mutate { context in
            let task = try requireTask(id: taskID, in: context)
            let tag = try requireTag(id: tagID, in: context)
            if let existing = (task.taskTags ?? []).first(where: { $0.tag?.id == tagID }) {
                return TaskTagValue(existing)
            }
            let timestamp = now()
            let assignment = TaskTag(task: task, tag: tag, createdAt: timestamp, modifiedAt: timestamp)
            context.insert(assignment)
            task.modifiedAt = timestamp
            return TaskTagValue(assignment)
        }
    }

    public func unassignTag(taskID: UUID, tagID: UUID) throws {
        try mutate { context in
            let task = try requireTask(id: taskID, in: context)
            _ = try requireTag(id: tagID, in: context)
            let matches = (task.taskTags ?? []).filter { $0.tag?.id == tagID }
            guard matches.isEmpty == false else { return }
            matches.forEach(context.delete)
            task.modifiedAt = now()
        }
    }

    /// The tags of the workspace by name and which of them the notes of a project carry.
    public func fetchNoteTags(projectID: UUID) throws -> NoteTagListing {
        let context = ModelContext(container)
        guard let project = try fetchProject(id: projectID, in: context) else {
            return NoteTagListing()
        }
        let tags = try context.fetch(FetchDescriptor<Tag>())
            .sorted { lhs, rhs in
                if lhs.name == rhs.name {
                    return lhs.id.uuidString < rhs.id.uuidString
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        let noteTags = (project.notes ?? [])
            .flatMap { $0.noteTags ?? [] }
            .sorted { lhs, rhs in
                if lhs.createdAt == rhs.createdAt {
                    return lhs.id.uuidString < rhs.id.uuidString
                }
                return lhs.createdAt < rhs.createdAt
            }
        return NoteTagListing(tags: tags.map(TagValue.init), noteTags: noteTags.map(NoteTagValue.init))
    }

    public func assignTag(noteID: UUID, tagID: UUID) throws -> NoteTagValue {
        try mutate { context in
            let note = try requireNote(id: noteID, in: context)
            let tag = try requireTag(id: tagID, in: context)
            if let existing = (note.noteTags ?? []).first(where: { $0.tag?.id == tagID }) {
                return NoteTagValue(existing)
            }
            let timestamp = now()
            let assignment = NoteTag(note: note, tag: tag, createdAt: timestamp, modifiedAt: timestamp)
            context.insert(assignment)
            touch(note, at: timestamp)
            return NoteTagValue(assignment)
        }
    }

    public func unassignTag(noteID: UUID, tagID: UUID) throws {
        try mutate { context in
            let note = try requireNote(id: noteID, in: context)
            _ = try requireTag(id: tagID, in: context)
            let matches = (note.noteTags ?? []).filter { $0.tag?.id == tagID }
            guard matches.isEmpty == false else { return }
            matches.forEach(context.delete)
            touch(note, at: now())
        }
    }

    /// Creates a tag and assigns it to the note in one save: either both are stored or neither.
    public func createTag(name: String, colorValue: String, assigningToNote noteID: UUID) throws -> TagValue {
        let tagName = try requireTitle(name, invalid: .invalidTagName)
        let color = try requireTagColor(colorValue)
        return try mutate { context in
            let note = try requireNote(id: noteID, in: context)
            let timestamp = now()
            let tag = Tag(name: tagName, colorValue: color.rawValue, createdAt: timestamp, modifiedAt: timestamp)
            context.insert(tag)
            context.insert(NoteTag(note: note, tag: tag, createdAt: timestamp, modifiedAt: timestamp))
            touch(note, at: timestamp)
            return TagValue(tag)
        }
    }

    /// A tag change is a change of the note, as it is for a task: its date and list position follow.
    private func touch(_ note: Note, at timestamp: Date) {
        note.modifiedAt = timestamp
        note.project?.modifiedAt = timestamp
    }

    public func createSubtask(taskID: UUID, title: String) throws -> SubtaskValue {
        let subtaskTitle = try requireTitle(title, invalid: .invalidSubtaskTitle)
        return try mutate { context in
            let task = try requireTask(id: taskID, in: context)
            let timestamp = now()
            let subtask = Subtask(
                title: subtaskTitle,
                sortOrder: 0,
                task: task,
                createdAt: timestamp,
                modifiedAt: timestamp
            )
            context.insert(subtask)
            assignSubtaskSortOrder(to: subtask, among: task.subtasks ?? [], beforeSubtaskID: nil)
            task.modifiedAt = timestamp
            return SubtaskValue(subtask)
        }
    }

    public func setSubtaskCompleted(id: UUID, isCompleted: Bool) throws -> SubtaskValue {
        try mutate { context in
            let subtask = try requireSubtask(id: id, in: context)
            let timestamp = now()
            subtask.isCompleted = isCompleted
            subtask.modifiedAt = timestamp
            subtask.task?.modifiedAt = timestamp
            return SubtaskValue(subtask)
        }
    }

    public func renameSubtask(id: UUID, title: String) throws -> SubtaskValue {
        let subtaskTitle = try requireTitle(title, invalid: .invalidSubtaskTitle)
        return try mutate { context in
            let subtask = try requireSubtask(id: id, in: context)
            let timestamp = now()
            subtask.title = subtaskTitle
            subtask.modifiedAt = timestamp
            subtask.task?.modifiedAt = timestamp
            return SubtaskValue(subtask)
        }
    }

    public func moveSubtask(id: UUID, beforeSubtaskID: UUID?) throws -> SubtaskValue {
        try mutate { context in
            let subtask = try requireSubtask(id: id, in: context)
            guard let task = subtask.task else {
                throw BoardRepositoryError.subtaskNotFound(id)
            }
            if let beforeSubtaskID {
                let sibling = try requireSubtask(id: beforeSubtaskID, in: context)
                guard sibling.task?.id == task.id else {
                    throw BoardRepositoryError.subtaskNotFound(beforeSubtaskID)
                }
            }
            let timestamp = now()
            assignSubtaskSortOrder(to: subtask, among: task.subtasks ?? [subtask], beforeSubtaskID: beforeSubtaskID)
            subtask.modifiedAt = timestamp
            task.modifiedAt = timestamp
            return SubtaskValue(subtask)
        }
    }

    public func deleteSubtask(id: UUID) throws {
        try mutate { context in
            let subtask = try requireSubtask(id: id, in: context)
            let task = subtask.task
            context.delete(subtask)
            task?.modifiedAt = now()
        }
    }

    func assignSortOrder(to task: BoardTask, among siblings: [BoardTask], beforeTaskID: UUID?) {
        applyPlannedSortOrders(
            moving: task,
            among: siblings,
            beforeID: beforeTaskID,
            sortOrder: \.sortOrder,
            id: \.id
        )
    }

    func assignColumnSortOrder(
        to column: BoardColumn,
        among siblings: [BoardColumn],
        beforeColumnID: UUID?
    ) {
        applyPlannedSortOrders(
            moving: column,
            among: siblings,
            beforeID: beforeColumnID,
            sortOrder: \.sortOrder,
            id: \.id
        )
    }

    func assignSubtaskSortOrder(
        to subtask: Subtask,
        among siblings: [Subtask],
        beforeSubtaskID: UUID?
    ) {
        applyPlannedSortOrders(
            moving: subtask,
            among: siblings,
            beforeID: beforeSubtaskID,
            sortOrder: \.sortOrder,
            id: \.id
        )
    }

    func applyPlannedSortOrders<Model: AnyObject>(
        moving: Model,
        among siblings: [Model],
        beforeID: UUID?,
        sortOrder: ReferenceWritableKeyPath<Model, Double>,
        id: KeyPath<Model, UUID>
    ) {
        var modelsByID = Dictionary(uniqueKeysWithValues: siblings.map { ($0[keyPath: id], $0) })
        modelsByID[moving[keyPath: id]] = moving
        let items = modelsByID.values.map {
            BoardSortOrderItem(id: $0[keyPath: id], sortOrder: $0[keyPath: sortOrder])
        }
        let planned = BoardSortOrderPlanner.plannedOrders(
            movingID: moving[keyPath: id],
            among: items,
            beforeID: beforeID
        )
        for item in planned {
            modelsByID[item.id]?[keyPath: sortOrder] = item.sortOrder
        }
    }
}

/// The workspace tags and the tag assignments of the notes of one project.
public struct NoteTagListing: Equatable, Sendable {
    public let tags: [TagValue]
    public let noteTags: [NoteTagValue]
    /// The tags of each note in the order of the workspace tags, built once.
    private let tagsByNote: [UUID: [TagValue]]

    public init(tags: [TagValue] = [], noteTags: [NoteTagValue] = []) {
        self.tags = tags
        self.noteTags = noteTags
        var assigned: [UUID: Set<UUID>] = [:]
        for noteTag in noteTags {
            if let noteID = noteTag.noteID, let tagID = noteTag.tagID {
                assigned[noteID, default: []].insert(tagID)
            }
        }
        tagsByNote = assigned.mapValues { ids in tags.filter { ids.contains($0.id) } }
    }

    /// The tags of a note in the order of the workspace tags.
    public func tags(for noteID: UUID) -> [TagValue] {
        tagsByNote[noteID] ?? []
    }
}

private extension NoteTagValue {
    init(_ noteTag: NoteTag) {
        self.init(
            id: noteTag.id,
            createdAt: noteTag.createdAt,
            modifiedAt: noteTag.modifiedAt,
            noteID: noteTag.note?.id,
            tagID: noteTag.tag?.id
        )
    }
}

private extension TagValue {
    init(_ tag: Tag) {
        self.init(
            id: tag.id,
            name: tag.name,
            colorValue: tag.colorValue,
            createdAt: tag.createdAt,
            modifiedAt: tag.modifiedAt
        )
    }
}

private extension TaskTagValue {
    init(_ taskTag: TaskTag) {
        self.init(
            id: taskTag.id,
            createdAt: taskTag.createdAt,
            modifiedAt: taskTag.modifiedAt,
            taskID: taskTag.task?.id,
            tagID: taskTag.tag?.id
        )
    }
}

private extension SubtaskValue {
    init(_ subtask: Subtask) {
        self.init(
            id: subtask.id,
            title: subtask.title,
            isCompleted: subtask.isCompleted,
            sortOrder: subtask.sortOrder,
            createdAt: subtask.createdAt,
            modifiedAt: subtask.modifiedAt,
            taskID: subtask.task?.id
        )
    }
}
