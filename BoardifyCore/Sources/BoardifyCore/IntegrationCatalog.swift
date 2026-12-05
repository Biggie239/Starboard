import Foundation

public struct IntegrationProjectItem: Equatable, Sendable {
    public let id: ScopedEntityID
    public let title: String
}

public struct IntegrationTaskItem: Equatable, Sendable {
    public let id: ScopedEntityID
    public let title: String
    public let projectTitle: String
    public let isCompleted: Bool
    public let dueAt: Date?
}

public struct IntegrationNoteItem: Equatable, Sendable {
    public let id: ScopedEntityID
    public let title: String
    public let projectTitle: String
    /// The start of the text on one line, for Spotlight.
    public let textStart: String
}

/// Everything Spotlight holds of one workspace, read in one pass after one gate check.
public struct IntegrationIndexSnapshot: Equatable, Sendable {
    public let scope: WorkspaceScope
    public let projects: [IntegrationProjectItem]
    public let tasks: [IntegrationTaskItem]
    public let notes: [IntegrationNoteItem]
}

public enum IntegrationLookupError: Error, Equatable, Sendable {
    case refused(IntegrationGateRefusal)
    /// The workspace could not be read.
    case unreadable
}

/// What Siri and Shortcuts may list and look up: projects, tasks and notes of the workspace
/// the integration gate allows, with scoped ids. Items of the other workspace are never
/// handed out, so a shortcut from there reports „not found“.
@MainActor
public final class IntegrationCatalog {
    public static let suggestionLimit = 20

    private let session: ProfileSession
    private let gate: IntegrationWorkspaceGate

    public init(session: ProfileSession, gate: IntegrationWorkspaceGate) {
        self.session = session
        self.gate = gate
    }

    // MARK: Projects

    /// Every project of the ready workspace, in board order: the choice of the menu bar capture.
    public func projects() async throws(IntegrationLookupError) -> [IntegrationProjectItem] {
        try allProjects(in: try await readyScope())
    }

    public func projects(withIDs ids: [String]) async throws(IntegrationLookupError) -> [IntegrationProjectItem] {
        let wanted = try await wantedIDs(ids)
        return try allProjects(in: wanted.scope).filter { wanted.ids.contains($0.id.id) }
    }

    public func suggestedProjects() async throws(IntegrationLookupError) -> [IntegrationProjectItem] {
        Array(try allProjects(in: try await readyScope()).prefix(Self.suggestionLimit))
    }

    public func projects(matching text: String) async throws(IntegrationLookupError) -> [IntegrationProjectItem] {
        try allProjects(in: try await readyScope()).filter { $0.title.localizedStandardContains(text) }
    }

    // MARK: Tasks

    public func tasks(withIDs ids: [String]) async throws(IntegrationLookupError) -> [IntegrationTaskItem] {
        let wanted = try await wantedIDs(ids)
        return try allTasks(in: wanted.scope).filter { wanted.ids.contains($0.id.id) }
    }

    /// Open tasks, the soonest due first.
    public func suggestedTasks() async throws(IntegrationLookupError) -> [IntegrationTaskItem] {
        let open = try allTasks(in: try await readyScope()).filter { $0.isCompleted == false }
        return Array(open.sorted(by: Self.dueFirst).prefix(Self.suggestionLimit))
    }

    public func tasks(matching text: String) async throws(IntegrationLookupError) -> [IntegrationTaskItem] {
        try allTasks(in: try await readyScope())
            .filter { $0.title.localizedStandardContains(text) }
            .sorted(by: Self.dueFirst)
    }

    // MARK: Notes

    public func notes(withIDs ids: [String]) async throws(IntegrationLookupError) -> [IntegrationNoteItem] {
        let wanted = try await wantedIDs(ids)
        return try allNotes(in: wanted.scope).filter { wanted.ids.contains($0.id.id) }
    }

    public func suggestedNotes() async throws(IntegrationLookupError) -> [IntegrationNoteItem] {
        Array(try allNotes(in: try await readyScope()).prefix(Self.suggestionLimit))
    }

    public func notes(matching text: String) async throws(IntegrationLookupError) -> [IntegrationNoteItem] {
        try allNotes(in: try await readyScope()).filter { $0.title.localizedStandardContains(text) }
    }

    // MARK: Spotlight

    /// All projects, tasks (open and done) and notes of the workspace the gate allows.
    public func indexSnapshot() async throws(IntegrationLookupError) -> IntegrationIndexSnapshot {
        let scope = try await readyScope()
        return IntegrationIndexSnapshot(
            scope: scope,
            projects: try allProjects(in: scope),
            tasks: try allTasks(in: scope),
            notes: try allNotes(in: scope)
        )
    }

    // MARK: Reading

    private func readyScope() async throws(IntegrationLookupError) -> WorkspaceScope {
        let scope: WorkspaceScope
        do throws(IntegrationGateRefusal) {
            scope = try await gate.readyScope()
        } catch {
            throw .refused(error)
        }
        guard session.activeScope == scope else {
            throw .refused(.appleWorkspaceNotReady)
        }
        return scope
    }

    /// The ids of the ready workspace among `ids`; ids of the other workspace are dropped.
    private func wantedIDs(_ ids: [String]) async throws(IntegrationLookupError) -> (scope: WorkspaceScope, ids: Set<UUID>) {
        let scope = try await readyScope()
        let wanted = ids.compactMap(ScopedEntityID.init).filter { $0.scope == scope }.map(\.id)
        return (scope, Set(wanted))
    }

    private func allProjects(in scope: WorkspaceScope) throws(IntegrationLookupError) -> [IntegrationProjectItem] {
        let projects: [ProjectValue]
        do {
            projects = try session.repositories.board.fetchProjects()
        } catch {
            throw .unreadable
        }
        return projects.map { IntegrationProjectItem(id: ScopedEntityID(scope: scope, id: $0.id), title: $0.title) }
    }

    private func allTasks(in scope: WorkspaceScope) throws(IntegrationLookupError) -> [IntegrationTaskItem] {
        let board = session.repositories.board
        let projects: [ProjectValue]
        let tasks: [WorkspaceTaskValue]
        do {
            projects = try board.fetchProjects()
            tasks = try board.fetchAllTasks()
        } catch {
            throw .unreadable
        }
        let projectTitles = Dictionary(projects.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        return tasks.compactMap { task in
            guard let projectID = task.projectID, let projectTitle = projectTitles[projectID] else { return nil }
            return IntegrationTaskItem(
                id: ScopedEntityID(scope: scope, id: task.id),
                title: task.title,
                projectTitle: projectTitle,
                isCompleted: task.completedAt != nil,
                dueAt: task.dueAt
            )
        }
    }

    private func allNotes(in scope: WorkspaceScope) throws(IntegrationLookupError) -> [IntegrationNoteItem] {
        let board = session.repositories.board
        let projects: [ProjectValue]
        let notes: [NoteValue]
        do {
            projects = try board.fetchProjects()
            notes = try board.fetchAllNotes()
        } catch {
            throw .unreadable
        }
        let projectTitles = Dictionary(projects.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        return notes
            .sorted { $0.modifiedAt > $1.modifiedAt }
            .compactMap { note in
                guard let projectID = note.projectID, let projectTitle = projectTitles[projectID] else { return nil }
                return IntegrationNoteItem(
                    id: ScopedEntityID(scope: scope, id: note.id),
                    title: note.title,
                    projectTitle: projectTitle,
                    textStart: Self.textStart(of: note.markdown)
                )
            }
    }

    static let textStartLength = 200

    /// The text on one line, cut after about 200 characters.
    static func textStart(of markdown: String) -> String {
        let words = markdown.split(whereSeparator: \.isWhitespace)
        var result = ""
        for word in words {
            let next = result.isEmpty ? String(word) : result + " " + word
            guard next.count <= textStartLength else { break }
            result = next
        }
        return result
    }

    /// Due tasks by date, then tasks without a date; equal ones by title.
    private static func dueFirst(_ lhs: IntegrationTaskItem, _ rhs: IntegrationTaskItem) -> Bool {
        switch (lhs.dueAt, rhs.dueAt) {
        case let (left?, right?) where left != right:
            left < right
        case (.some, nil):
            true
        case (nil, .some):
            false
        default:
            lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }
}
