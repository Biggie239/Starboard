import Foundation

/// The search inside a project: it filters what the shown surface lists — the cards of the
/// board, the notes, the events of the agenda. Every word of the query must occur in one of
/// an entry's texts, whatever the case or accents. An empty query shows everything.
public struct ProjectSearch: Equatable, Sendable {
    private let words: [Substring]

    public init(_ text: String) {
        words = text.split(whereSeparator: \.isWhitespace)
    }

    public var isActive: Bool { words.isEmpty == false }

    /// Whether every word occurs in at least one of the texts.
    public func matches(_ texts: [String?]) -> Bool {
        words.allSatisfy { word in
            texts.contains { text in
                text?.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    /// Notes are searched in title, text and the names of their tags.
    public func notes(_ notes: [NoteValue], tags: NoteTagListing = NoteTagListing()) -> [NoteValue] {
        guard isActive else { return notes }
        return notes.filter { matches([$0.title, $0.markdown] + tags.tags(for: $0.id).map(\.name)) }
    }

    /// Events are searched in title and note, due tasks in title and description; a day without
    /// a match is left out.
    public func agendaDays(_ days: [BoardAgendaDay]) -> [BoardAgendaDay] {
        guard isActive else { return days }
        return days.compactMap { day in
            let entries = day.entries.filter { matches([$0.occurrence.title, $0.occurrence.details]) }
            let tasks = day.tasks.filter { matches([$0.title, $0.details]) }
            guard entries.isEmpty == false || tasks.isEmpty == false else { return nil }
            return BoardAgendaDay(day: day.day, relative: day.relative, entries: entries, tasks: tasks)
        }
    }

    /// Tasks are searched in title, description, the names of their tags and their steps. The
    /// columns stay, also when none of their cards matches.
    public func columns(_ columns: [BoardColumnPresentation], in board: BoardGraphValue?) -> [BoardColumnPresentation] {
        guard isActive, let board else { return columns }
        let tagNamesByID = Dictionary(board.tags.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var texts: [UUID: [String]] = [:]
        for assignment in board.taskTags {
            if let taskID = assignment.taskID, let tagID = assignment.tagID, let name = tagNamesByID[tagID] {
                texts[taskID, default: []].append(name)
            }
        }
        for subtask in board.subtasks {
            if let taskID = subtask.taskID {
                texts[taskID, default: []].append(subtask.title)
            }
        }
        return columns.map { column in
            BoardColumnPresentation(
                column: column.column,
                tasks: column.tasks.filter { matches([$0.title, $0.details] + (texts[$0.id] ?? [])) }
            )
        }
    }

    /// Where a drop in a filtered column goes in its stored order. The end of what the column
    /// shows is the place after its last card shown, before the hidden cards that follow it; a
    /// card that already is the last one shown therefore stays where it is. Without hidden
    /// cards behind it, and for a drop before a card, the position stays.
    public static func storedPosition(
        _ position: BoardReorderPosition,
        shown: [UUID],
        stored: [UUID],
        moving: [UUID]
    ) -> BoardReorderPosition {
        guard position == .end,
              let lastShown = shown.last,
              let index = stored.firstIndex(of: lastShown),
              let next = stored[(index + 1)...].first(where: { moving.contains($0) == false })
        else { return position }
        return .before(next)
    }

    /// The same for a column of the board: `shown` are its columns as filtered, `stored` in full.
    public static func storedPosition(
        _ position: BoardReorderPosition,
        inColumn columnID: UUID,
        shown: [BoardColumnPresentation],
        stored: [BoardColumnPresentation],
        moving: [UUID]
    ) -> BoardReorderPosition {
        storedPosition(
            position,
            shown: shown.first { $0.id == columnID }?.tasks.map(\.id) ?? [],
            stored: stored.first { $0.id == columnID }?.tasks.map(\.id) ?? [],
            moving: moving
        )
    }
}
