import Testing
@testable import BoardifyCore

/// Whether the calendar grid stays above the agenda or scrolls with it (Design.md, Kalender).
struct BoardCalendarGridPlacementTests {
    @Test("with little height the grid scrolls with the list, as before")
    func littleHeightScrollsTheGrid() {
        #expect(BoardCalendarGridPlacement.pinsGrid(gridHeight: 140, availableHeight: 439) == false)
        #expect(BoardCalendarGridPlacement.pinsGrid(gridHeight: nil, availableHeight: 300) == false)
    }

    @Test("a grid that leaves the list less than its share scrolls with the list")
    func tallGridScrolls() {
        // Month on an iPhone in portrait: the grid would take about four fifths.
        #expect(BoardCalendarGridPlacement.pinsGrid(gridHeight: 420, availableHeight: 560) == false)
    }

    @Test("a grid that leaves the list enough room stays above it")
    func shortGridStays() {
        // Week on an iPhone, month on an iPad.
        #expect(BoardCalendarGridPlacement.pinsGrid(gridHeight: 150, availableHeight: 560))
        #expect(BoardCalendarGridPlacement.pinsGrid(gridHeight: 420, availableHeight: 900))
    }

    @Test("the boundary: the grid may take up to the share, not more")
    func boundary() {
        let available = 1000.0
        let limit = available * BoardCalendarGridPlacement.largestGridShare
        #expect(BoardCalendarGridPlacement.pinsGrid(gridHeight: limit, availableHeight: available))
        #expect(BoardCalendarGridPlacement.pinsGrid(gridHeight: limit + 1, availableHeight: available) == false)
    }

    @Test("before the grid is measured it starts in the list, so taking it out later never shifts the list")
    func unmeasuredGridStartsInTheList() {
        #expect(BoardCalendarGridPlacement.pinsGrid(gridHeight: nil, availableHeight: 700) == false)
    }
}
