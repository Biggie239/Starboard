import Foundation
import Testing

@testable import BoardifyCore

struct WorkspaceSnapshotFingerprintTests {
    @Test("a complete valid snapshot has the versioned stable fingerprint format")
    @MainActor func completeSnapshotHasStableFingerprint() throws {
        let snapshot = completeSnapshot()

        let fingerprint = try WorkspaceSnapshotFingerprint(for: snapshot)

        #expect(fingerprint.rawValue.hasPrefix("v3:"))
        #expect(fingerprint.rawValue.count == 67)
        let legacy = try WorkspaceSnapshotFingerprint.hash(snapshot, formatVersion: WorkspaceSnapshotFingerprint.legacyFormatVersion)
        #expect(legacy.rawValue == "v1:d3f44374267a287edd61f73ba96b9f889400fdb363f0c0e84cd1f3e202e5897d")
        #expect(try legacy.matches(snapshot))
        #expect(try fingerprint.matches(snapshot))
        #expect(fingerprint != legacy)
    }

    @Test("a fingerprint stored before notes had tags still matches its workspace and ignores note tags")
    @MainActor func storedV2FingerprintStaysValid() throws {
        let snapshot = completeSnapshot()
        let withoutNoteTags = snapshot.replacing(noteTags: [])

        let stored = try WorkspaceSnapshotFingerprint.hash(withoutNoteTags, formatVersion: "v2")
        let reread = try #require(WorkspaceSnapshotFingerprint(rawValue: stored.rawValue))

        #expect(stored.rawValue.hasPrefix("v2:"))
        #expect(try reread.matches(withoutNoteTags))
        // v2 never covered note tags, so a workspace that gained some still matches it …
        #expect(try reread.matches(snapshot))
        // … while a change it did cover does not.
        #expect(try reread.matches(snapshot.replacing(notes: [snapshot.notes[0].withMarkdown("# Changed")])) == false)
        // The current version tells both apart.
        #expect(try WorkspaceSnapshotFingerprint(for: snapshot) != WorkspaceSnapshotFingerprint(for: withoutNoteTags))
        #expect(WorkspaceSnapshotFingerprint(rawValue: "v4:" + String(repeating: "a", count: 64)) == nil)
    }

    @Test("reordering each snapshot collection does not change the fingerprint")
    @MainActor func reorderingAllCollectionsIsNeutral() throws {
        let snapshot = completeSnapshot()
        let reordered = WorkspaceSnapshot(
            projects: snapshot.projects.reversed(), boardColumns: snapshot.boardColumns.reversed(),
            tasks: snapshot.tasks.reversed(), subtasks: snapshot.subtasks.reversed(),
            tags: snapshot.tags.reversed(), taskTags: snapshot.taskTags.reversed(),
            noteTags: snapshot.noteTags.reversed(),
            notes: snapshot.notes.reversed(), calendarEvents: snapshot.calendarEvents.reversed(),
            attachments: snapshot.attachments.reversed()
        )

        #expect(try WorkspaceSnapshotFingerprint(for: snapshot) == WorkspaceSnapshotFingerprint(for: reordered))
    }

    @Test("invalid snapshots are rejected before a fingerprint is made")
    @MainActor func invalidSnapshotIsRejected() {
        let snapshot = completeSnapshot()
        let invalid = WorkspaceSnapshot(
            projects: [snapshot.projects[0], snapshot.projects[0]], boardColumns: snapshot.boardColumns,
            tasks: snapshot.tasks, subtasks: snapshot.subtasks, tags: snapshot.tags,
            taskTags: snapshot.taskTags, noteTags: snapshot.noteTags, notes: snapshot.notes, calendarEvents: snapshot.calendarEvents,
            attachments: snapshot.attachments
        )

        #expect(throws: WorkspaceSnapshotRepositoryError.duplicateID(entity: .project, id: snapshot.projects[0].id)) {
            _ = try WorkspaceSnapshotFingerprint(for: invalid)
        }
    }

    @Test("each snapshot type has an independently hash-relevant field")
    @MainActor func eachSnapshotTypeFieldMutationChangesFingerprint() throws {
        let snapshot = completeSnapshot()
        let baseline = try WorkspaceSnapshotFingerprint(for: snapshot)

        let mutations: [(String, WorkspaceSnapshot)] = [
            ("Project.title", snapshot.replacing(projects: [snapshot.projects[0].withTitle("Changed project")])),
            ("BoardColumn.title", snapshot.replacing(boardColumns: [snapshot.boardColumns[0].withTitle("Changed column")])),
            ("BoardColumn.role", snapshot.replacing(boardColumns: [snapshot.boardColumns[0].withRole(.completion)])),
            ("Task.title", snapshot.replacing(tasks: [snapshot.tasks[0].withTitle("Changed task")])),
            ("Subtask.createdAt", snapshot.replacing(subtasks: [snapshot.subtasks[0].withCreatedAt(Date(timeIntervalSinceReferenceDate: 789))])),
            ("Tag.name", snapshot.replacing(tags: [snapshot.tags[0].withName("Changed tag")])),
            ("TaskTag.createdAt", snapshot.replacing(taskTags: [snapshot.taskTags[0].withCreatedAt(Date(timeIntervalSinceReferenceDate: 789))])),
            ("NoteTag.createdAt", snapshot.replacing(noteTags: [NoteTagValue(id: snapshot.noteTags[0].id, createdAt: Date(timeIntervalSinceReferenceDate: 789), modifiedAt: snapshot.noteTags[0].modifiedAt, noteID: snapshot.noteTags[0].noteID, tagID: snapshot.noteTags[0].tagID)])),
            ("NoteTag.tagID", snapshot.replacing(noteTags: [NoteTagValue(id: snapshot.noteTags[0].id, createdAt: snapshot.noteTags[0].createdAt, modifiedAt: snapshot.noteTags[0].modifiedAt, noteID: snapshot.noteTags[0].noteID, tagID: nil)])),
            ("NoteTag removed", snapshot.replacing(noteTags: [])),
            ("Note.markdown", snapshot.replacing(notes: [snapshot.notes[0].withMarkdown("# Changed note")])),
            ("CalendarEvent.title", snapshot.replacing(calendarEvents: [snapshot.calendarEvents[0].withTitle("Changed event")])),
            ("Attachment.data", snapshot.replacing(attachments: [snapshot.attachments[0].withData(Data([1, 2, 4]))]))
        ]

        for (label, mutation) in mutations {
            #expect(try WorkspaceSnapshotFingerprint(for: mutation) != baseline, "\(label) must change the fingerprint")
        }
    }

    @Test("each optional relation is hash-relevant and can be cleared")
    @MainActor func eachOptionalRelationMutationChangesFingerprint() throws {
        let snapshot = completeSnapshot()
        let baseline = try WorkspaceSnapshotFingerprint(for: snapshot)
        let mutations: [(String, WorkspaceSnapshot)] = [
            ("BoardColumn.projectID", snapshot.replacing(boardColumns: [snapshot.boardColumns[0].withoutProject()])),
            ("Task.projectID", snapshot.replacing(tasks: [snapshot.tasks[0].withoutProject()])),
            ("Task.columnID", snapshot.replacing(tasks: [snapshot.tasks[0].withoutColumn()])),
            ("Subtask.taskID", snapshot.replacing(subtasks: [snapshot.subtasks[0].withoutTask()])),
            ("TaskTag.taskID", snapshot.replacing(taskTags: [snapshot.taskTags[0].withoutTask()])),
            ("TaskTag.tagID", snapshot.replacing(taskTags: [snapshot.taskTags[0].withoutTag()])),
            ("Note.projectID", snapshot.replacing(notes: [snapshot.notes[0].withoutProject()])),
            ("CalendarEvent.projectID", snapshot.replacing(calendarEvents: [snapshot.calendarEvents[0].withoutProject()])),
            ("Attachment.projectID", snapshot.replacing(attachments: [snapshot.attachments[0].withoutProject()])),
            ("Attachment.taskID", snapshot.replacing(attachments: [snapshot.attachments[0].withoutTask()])),
            ("Attachment.noteID", snapshot.replacing(attachments: [snapshot.attachments[0].withoutNote()]))
        ]

        for (label, mutation) in mutations {
            #expect(try WorkspaceSnapshotFingerprint(for: mutation) != baseline, "\(label) must change the fingerprint")
        }
    }

    @Test("only lowercase ASCII hexadecimal fingerprints are valid")
    func fingerprintFormatRejectsUnicodeDigits() {
        #expect(WorkspaceSnapshotFingerprint(rawValue: "v1:d3f44374267a287edd61f73ba96b9f889400fdb363f0c0e84cd1f3e202e5897d") != nil)
        #expect(WorkspaceSnapshotFingerprint(rawValue: "v2:" + String(repeating: "a", count: 64)) != nil)
        #expect(WorkspaceSnapshotFingerprint(rawValue: "v1:١٣f44374267a287edd61f73ba96b9f889400fdb363f0c0e84cd1f3e202e5897d") == nil)
    }

    @Test("a 25 MB attachment has a deterministic versioned fingerprint")
    func largeAttachmentFingerprintIsDeterministic() throws {
        let snapshot = completeSnapshot()
        let attachment = snapshot.attachments[0]
        let large = AttachmentValue(
            id: attachment.id,
            fileName: attachment.fileName,
            mediaType: attachment.mediaType,
            byteCount: 25 * 1_024 * 1_024,
            checksum: attachment.checksum,
            data: Data(repeating: 0x5A, count: 25 * 1_024 * 1_024),
            createdAt: attachment.createdAt,
            modifiedAt: attachment.modifiedAt,
            projectID: attachment.projectID,
            taskID: attachment.taskID,
            noteID: attachment.noteID
        )
        let largeSnapshot = WorkspaceSnapshot(
            projects: snapshot.projects, boardColumns: snapshot.boardColumns, tasks: snapshot.tasks,
            subtasks: snapshot.subtasks, tags: snapshot.tags, taskTags: snapshot.taskTags,
            noteTags: snapshot.noteTags,
            notes: snapshot.notes, calendarEvents: snapshot.calendarEvents, attachments: [large]
        )

        let first = try WorkspaceSnapshotFingerprint(for: largeSnapshot)
        let second = try WorkspaceSnapshotFingerprint(for: largeSnapshot)
        #expect(first == second)
        #expect(first.rawValue.hasPrefix("v3:"))
        #expect(first.rawValue.count == 67)
    }

}

private func completeSnapshot() -> WorkspaceSnapshot {
    let project = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    let column = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    let task = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    let subtask = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
    let tag = UUID(uuidString: "00000000-0000-0000-0000-000000000005")!
    let taskTag = UUID(uuidString: "00000000-0000-0000-0000-000000000006")!
    let note = UUID(uuidString: "00000000-0000-0000-0000-000000000007")!
    let event = UUID(uuidString: "00000000-0000-0000-0000-000000000008")!
    let attachment = UUID(uuidString: "00000000-0000-0000-0000-000000000009")!
    let start = Date(timeIntervalSinceReferenceDate: 123)
    let changed = Date(timeIntervalSinceReferenceDate: 456)
    return WorkspaceSnapshot(
        projects: [.init(id: project, title: "Project", details: "Details", sortOrder: 1, isArchived: false, createdAt: start, modifiedAt: changed)],
        boardColumns: [.init(id: column, title: "Column", sortOrder: 2, createdAt: start, modifiedAt: changed, projectID: project)],
        tasks: [.init(id: task, title: "Task", details: "Details", priority: .high, dueAt: changed, completedAt: nil, sortOrder: 3, createdAt: start, modifiedAt: changed, projectID: project, columnID: column)],
        subtasks: [.init(id: subtask, title: "Subtask", isCompleted: true, sortOrder: 4, createdAt: start, modifiedAt: changed, taskID: task)],
        tags: [.init(id: tag, name: "Tag", colorValue: "#abcdef", createdAt: start, modifiedAt: changed)],
        taskTags: [.init(id: taskTag, createdAt: start, modifiedAt: changed, taskID: task, tagID: tag)],
        noteTags: [.init(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, createdAt: start, modifiedAt: changed, noteID: note, tagID: tag)],
        notes: [.init(id: note, title: "Note", markdown: "# Note", createdAt: start, modifiedAt: changed, projectID: project)],
        calendarEvents: [.init(id: event, title: "Event", details: "Details", startsAt: start, endsAt: changed, isAllDay: false, recurrenceValue: "weekly", createdAt: start, modifiedAt: changed, projectID: project)],
        attachments: [.init(id: attachment, fileName: "file.bin", mediaType: "application/octet-stream", byteCount: 3, checksum: "checksum", data: Data([1, 2, 3]), createdAt: start, modifiedAt: changed, projectID: project, taskID: task, noteID: note)]
    )
}

private extension WorkspaceSnapshot {
    func replacing(
        projects: [ProjectValue]? = nil,
        boardColumns: [BoardColumnValue]? = nil,
        tasks: [WorkspaceTaskValue]? = nil,
        subtasks: [SubtaskValue]? = nil,
        tags: [TagValue]? = nil,
        taskTags: [TaskTagValue]? = nil,
        noteTags: [NoteTagValue]? = nil,
        notes: [NoteValue]? = nil,
        calendarEvents: [CalendarEventValue]? = nil,
        attachments: [AttachmentValue]? = nil
    ) -> Self {
        Self(
            projects: projects ?? self.projects,
            boardColumns: boardColumns ?? self.boardColumns,
            tasks: tasks ?? self.tasks,
            subtasks: subtasks ?? self.subtasks,
            tags: tags ?? self.tags,
            taskTags: taskTags ?? self.taskTags,
            noteTags: noteTags ?? self.noteTags,
            notes: notes ?? self.notes,
            calendarEvents: calendarEvents ?? self.calendarEvents,
            attachments: attachments ?? self.attachments
        )
    }
}

private extension ProjectValue {
    func withTitle(_ title: String) -> Self {
        Self(id: id, title: title, details: details, sortOrder: sortOrder, isArchived: isArchived, createdAt: createdAt, modifiedAt: modifiedAt)
    }
}

private extension BoardColumnValue {
    func withTitle(_ title: String) -> Self {
        Self(id: id, title: title, sortOrder: sortOrder, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID, role: role)
    }

    func withRole(_ role: BoardColumnRole) -> Self {
        Self(id: id, title: title, sortOrder: sortOrder, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID, role: role)
    }

    func withoutProject() -> Self {
        Self(id: id, title: title, sortOrder: sortOrder, createdAt: createdAt, modifiedAt: modifiedAt, projectID: nil, role: role)
    }
}

private extension WorkspaceTaskValue {
    func withTitle(_ title: String) -> Self {
        Self(id: id, title: title, details: details, priority: priority, dueAt: dueAt, completedAt: completedAt, sortOrder: sortOrder, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID, columnID: columnID)
    }

    func withoutProject() -> Self {
        Self(id: id, title: title, details: details, priority: priority, dueAt: dueAt, completedAt: completedAt, sortOrder: sortOrder, createdAt: createdAt, modifiedAt: modifiedAt, projectID: nil, columnID: columnID)
    }

    func withoutColumn() -> Self {
        Self(id: id, title: title, details: details, priority: priority, dueAt: dueAt, completedAt: completedAt, sortOrder: sortOrder, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID, columnID: nil)
    }
}

private extension SubtaskValue {
    func withCreatedAt(_ createdAt: Date) -> Self {
        Self(id: id, title: title, isCompleted: isCompleted, sortOrder: sortOrder, createdAt: createdAt, modifiedAt: modifiedAt, taskID: taskID)
    }

    func withoutTask() -> Self {
        Self(id: id, title: title, isCompleted: isCompleted, sortOrder: sortOrder, createdAt: createdAt, modifiedAt: modifiedAt, taskID: nil)
    }
}

private extension TagValue {
    func withName(_ name: String) -> Self {
        Self(id: id, name: name, colorValue: colorValue, createdAt: createdAt, modifiedAt: modifiedAt)
    }
}

private extension TaskTagValue {
    func withCreatedAt(_ createdAt: Date) -> Self {
        Self(id: id, createdAt: createdAt, modifiedAt: modifiedAt, taskID: taskID, tagID: tagID)
    }

    func withoutTask() -> Self {
        Self(id: id, createdAt: createdAt, modifiedAt: modifiedAt, taskID: nil, tagID: tagID)
    }

    func withoutTag() -> Self {
        Self(id: id, createdAt: createdAt, modifiedAt: modifiedAt, taskID: taskID, tagID: nil)
    }
}

private extension NoteValue {
    func withMarkdown(_ markdown: String) -> Self {
        Self(id: id, title: title, markdown: markdown, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID)
    }

    func withoutProject() -> Self {
        Self(id: id, title: title, markdown: markdown, createdAt: createdAt, modifiedAt: modifiedAt, projectID: nil)
    }
}

private extension CalendarEventValue {
    func withTitle(_ title: String) -> Self {
        Self(id: id, title: title, details: details, startsAt: startsAt, endsAt: endsAt, isAllDay: isAllDay, recurrenceValue: recurrenceValue, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID)
    }

    func withoutProject() -> Self {
        Self(id: id, title: title, details: details, startsAt: startsAt, endsAt: endsAt, isAllDay: isAllDay, recurrenceValue: recurrenceValue, createdAt: createdAt, modifiedAt: modifiedAt, projectID: nil)
    }
}

private extension AttachmentValue {
    func withData(_ data: Data?) -> Self {
        Self(id: id, fileName: fileName, mediaType: mediaType, byteCount: byteCount, checksum: checksum, data: data, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID, taskID: taskID, noteID: noteID)
    }

    func withoutProject() -> Self {
        Self(id: id, fileName: fileName, mediaType: mediaType, byteCount: byteCount, checksum: checksum, data: data, createdAt: createdAt, modifiedAt: modifiedAt, projectID: nil, taskID: taskID, noteID: noteID)
    }

    func withoutTask() -> Self {
        Self(id: id, fileName: fileName, mediaType: mediaType, byteCount: byteCount, checksum: checksum, data: data, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID, taskID: nil, noteID: noteID)
    }

    func withoutNote() -> Self {
        Self(id: id, fileName: fileName, mediaType: mediaType, byteCount: byteCount, checksum: checksum, data: data, createdAt: createdAt, modifiedAt: modifiedAt, projectID: projectID, taskID: taskID, noteID: nil)
    }
}
