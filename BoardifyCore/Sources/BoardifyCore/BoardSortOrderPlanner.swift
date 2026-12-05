import Foundation

public struct BoardSortOrderItem: Equatable, Sendable {
    public let id: UUID
    public var sortOrder: Double

    public init(id: UUID, sortOrder: Double) {
        self.id = id
        self.sortOrder = sortOrder
    }
}

public enum BoardSortOrderPlanner {
    public static let collisionThreshold = 1e-9

    /// Returns the updated sort orders after moving `movingID` among `siblings`
    /// so that it sits before `beforeID`, or at the end when `beforeID` is nil.
    /// Only the items whose order changed are included when a single-slot update
    /// is enough; a full renumber returns every sibling including the mover.
    public static func plannedOrders(
        movingID: UUID,
        among siblings: [BoardSortOrderItem],
        beforeID: UUID?
    ) -> [BoardSortOrderItem] {
        let others = siblings.filter { $0.id != movingID }
        let ordered = others.sorted { lhs, rhs in
            if lhs.sortOrder == rhs.sortOrder {
                return lhs.id.uuidString < rhs.id.uuidString
            }
            return lhs.sortOrder < rhs.sortOrder
        }
        let insertionIndex: Int = {
            guard let beforeID, let index = ordered.firstIndex(where: { $0.id == beforeID }) else {
                return ordered.count
            }
            return index
        }()

        let previous = insertionIndex > 0 ? ordered[insertionIndex - 1].sortOrder : nil
        let next = insertionIndex < ordered.count ? ordered[insertionIndex].sortOrder : nil
        let hasCollision = adjacentGapIsTooSmall(in: siblings)

        if hasCollision == false {
            if let previous, let next {
                let midpoint = (previous + next) / 2
                if next - previous > collisionThreshold, midpoint > previous, midpoint < next {
                    return [BoardSortOrderItem(id: movingID, sortOrder: midpoint)]
                }
            } else if let next {
                let candidate = next - 1
                if next - candidate > collisionThreshold {
                    return [BoardSortOrderItem(id: movingID, sortOrder: candidate)]
                }
            } else if let previous {
                return [BoardSortOrderItem(id: movingID, sortOrder: previous + 1)]
            } else {
                return [BoardSortOrderItem(id: movingID, sortOrder: 1)]
            }
        }

        var combined = ordered
        combined.insert(BoardSortOrderItem(id: movingID, sortOrder: 0), at: insertionIndex)
        return combined.enumerated().map { index, item in
            BoardSortOrderItem(id: item.id, sortOrder: Double(index + 1))
        }
    }

    public static func adjacentGapIsTooSmall(in items: [BoardSortOrderItem]) -> Bool {
        var seen = Set<UUID>()
        let unique = items.filter { seen.insert($0.id).inserted }
        let ordered = unique.sorted { lhs, rhs in
            if lhs.sortOrder == rhs.sortOrder {
                return lhs.id.uuidString < rhs.id.uuidString
            }
            return lhs.sortOrder < rhs.sortOrder
        }
        return zip(ordered, ordered.dropFirst()).contains { previous, next in
            next.sortOrder - previous.sortOrder <= collisionThreshold
        }
    }
}
