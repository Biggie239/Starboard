import Foundation

public enum BoardReorderPosition: Equatable, Sendable {
    case before(UUID)
    case end
}

public struct PlannedBoardTaskMove: Equatable, Sendable {
    public let taskID: UUID
    public let toColumnID: UUID
    public let beforeTaskID: UUID?

    public init(taskID: UUID, toColumnID: UUID, beforeTaskID: UUID?) {
        self.taskID = taskID
        self.toColumnID = toColumnID
        self.beforeTaskID = beforeTaskID
    }
}

public enum BoardTaskMovePlanner {
    public static func plannedMove(
        sources: [UUID],
        destinationColumnID: UUID,
        position: BoardReorderPosition,
        tasks: [WorkspaceTaskValue]
    ) -> PlannedBoardTaskMove? {
        guard let taskID = sources.first else { return nil }
        guard tasks.contains(where: { $0.id == taskID }) else { return nil }

        let beforeTaskID: UUID?
        switch position {
        case .before(let id):
            if sources.contains(id) {
                beforeTaskID = nil
            } else if tasks.contains(where: { $0.id == id }) {
                beforeTaskID = id
            } else {
                beforeTaskID = nil
            }
        case .end:
            beforeTaskID = nil
        }

        return PlannedBoardTaskMove(
            taskID: taskID,
            toColumnID: destinationColumnID,
            beforeTaskID: beforeTaskID
        )
    }
}

public struct PlannedBoardColumnMove: Equatable, Sendable {
    public let columnID: UUID
    public let beforeColumnID: UUID?

    public init(columnID: UUID, beforeColumnID: UUID?) {
        self.columnID = columnID
        self.beforeColumnID = beforeColumnID
    }
}

public enum BoardColumnMovePlanner {
    public static func plannedMove(
        sources: [UUID],
        position: BoardReorderPosition,
        columns: [BoardColumnValue]
    ) -> PlannedBoardColumnMove? {
        guard let columnID = sources.first else { return nil }
        guard columns.contains(where: { $0.id == columnID }) else { return nil }

        let beforeColumnID: UUID?
        switch position {
        case .before(let id):
            if sources.contains(id) {
                beforeColumnID = nil
            } else if columns.contains(where: { $0.id == id }) {
                beforeColumnID = id
            } else {
                beforeColumnID = nil
            }
        case .end:
            beforeColumnID = nil
        }

        return PlannedBoardColumnMove(columnID: columnID, beforeColumnID: beforeColumnID)
    }

    public static func plannedShift(
        columnID: UUID,
        direction: BoardColumnShiftDirection,
        columns: [BoardColumnValue]
    ) -> PlannedBoardColumnMove? {
        guard let index = columns.firstIndex(where: { $0.id == columnID }) else { return nil }
        switch direction {
        case .left:
            guard index > 0 else { return nil }
            return PlannedBoardColumnMove(columnID: columnID, beforeColumnID: columns[index - 1].id)
        case .right:
            guard index < columns.count - 1 else { return nil }
            let afterNeighbor = index + 2
            let beforeColumnID = afterNeighbor < columns.count ? columns[afterNeighbor].id : nil
            return PlannedBoardColumnMove(columnID: columnID, beforeColumnID: beforeColumnID)
        }
    }
}

public enum BoardColumnShiftDirection: Equatable, Sendable {
    case left
    case right
}

public enum BoardProjectShiftDirection: Equatable, Sendable {
    case up
    case down
}

public struct PlannedBoardProjectMove: Equatable, Sendable {
    public let projectIDs: [UUID]
    public let beforeProjectID: UUID?

    public init(projectIDs: [UUID], beforeProjectID: UUID?) {
        self.projectIDs = projectIDs
        self.beforeProjectID = beforeProjectID
    }
}

public enum BoardProjectMovePlanner {
    /// Computes the stable-ID move intent for SwiftUI's `onMove(perform:)`, where
    /// `destination` is the index before removing `source`. Returns `nil` when nothing moves.
    public static func plannedMove(
        from currentIDs: [UUID],
        movingOffsets source: IndexSet,
        toOffset destination: Int
    ) -> PlannedBoardProjectMove? {
        let validSource = IndexSet(source.filter { currentIDs.indices.contains($0) })
        guard validSource.isEmpty == false else { return nil }
        let clampedDestination = max(0, min(currentIDs.count, destination))
        let moving = validSource.sorted().map { currentIDs[$0] }
        let removedBeforeDestination = validSource.filter { $0 < clampedDestination }.count
        let remaining = currentIDs.enumerated().compactMap { offset, id in
            validSource.contains(offset) ? nil : id
        }
        let insertionIndex = max(0, min(remaining.count, clampedDestination - removedBeforeDestination))
        var result = remaining
        result.insert(contentsOf: moving, at: insertionIndex)
        guard result != currentIDs else { return nil }
        let beforeProjectID = insertionIndex < remaining.count ? remaining[insertionIndex] : nil
        return PlannedBoardProjectMove(projectIDs: moving, beforeProjectID: beforeProjectID)
    }

    public static func canShift(
        projectID: UUID,
        direction: BoardProjectShiftDirection,
        projects currentIDs: [UUID]
    ) -> Bool {
        guard let index = currentIDs.firstIndex(of: projectID) else { return false }
        switch direction {
        case .up: return index > 0
        case .down: return index + 1 < currentIDs.count
        }
    }
}
