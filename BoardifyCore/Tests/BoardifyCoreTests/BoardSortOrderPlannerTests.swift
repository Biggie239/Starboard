import Foundation
import Testing
@testable import BoardifyCore

struct BoardSortOrderPlannerTests {
    @Test("appending without siblings starts at one")
    func appendingWithoutSiblingsStartsAtOne() {
        let moving = UUID()
        let result = BoardSortOrderPlanner.plannedOrders(
            movingID: moving,
            among: [BoardSortOrderItem(id: moving, sortOrder: 0)],
            beforeID: nil
        )
        #expect(result == [BoardSortOrderItem(id: moving, sortOrder: 1)])
    }

    @Test("inserting between neighbors uses a midpoint")
    func insertingBetweenNeighborsUsesMidpoint() {
        let first = UUID()
        let second = UUID()
        let moving = UUID()
        let result = BoardSortOrderPlanner.plannedOrders(
            movingID: moving,
            among: [
                BoardSortOrderItem(id: first, sortOrder: 1),
                BoardSortOrderItem(id: moving, sortOrder: 99),
                BoardSortOrderItem(id: second, sortOrder: 3),
            ],
            beforeID: second
        )
        #expect(result == [BoardSortOrderItem(id: moving, sortOrder: 2)])
    }

    @Test("colliding neighbors force a full renumber")
    func collidingNeighborsForceRenumber() {
        let first = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let second = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let moving = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let result = BoardSortOrderPlanner.plannedOrders(
            movingID: moving,
            among: [
                BoardSortOrderItem(id: first, sortOrder: 1),
                BoardSortOrderItem(id: second, sortOrder: 1 + 1e-12),
                BoardSortOrderItem(id: moving, sortOrder: 9),
            ],
            beforeID: second
        )
        #expect(result.map(\.id) == [first, moving, second])
        #expect(result.map(\.sortOrder) == [1, 2, 3])
    }
}
