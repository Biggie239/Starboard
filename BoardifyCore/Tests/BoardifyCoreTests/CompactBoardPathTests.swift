import Foundation
import Testing
@testable import BoardifyCore

struct CompactBoardPathTests {
    @Test("deleting the open project empties a one-item compact stack")
    func deletingOpenProjectClearsTheStack() {
        let open = UUID()
        let remaining = UUID()

        let pruned = CompactBoardPath.pruningDeletedProjects(
            [.project(open)],
            existingProjectIDs: [remaining]
        )

        #expect(pruned.isEmpty)
    }

    @Test("cancelling deletion keeps the open project on the stack")
    func cancellingDeletionKeepsTheOpenProject() {
        let open = UUID()
        let other = UUID()

        let pruned = CompactBoardPath.pruningDeletedProjects(
            [.project(open)],
            existingProjectIDs: [open, other]
        )

        #expect(pruned == [.project(open)])
    }

    @Test("stale destinations drop while surviving IDs keep their order")
    func staleDestinationsDropInPlace() {
        let first = UUID()
        let deleted = UUID()
        let last = UUID()

        let pruned = CompactBoardPath.pruningDeletedProjects(
            [.project(first), .project(deleted), .project(last)],
            existingProjectIDs: [last, first]
        )

        #expect(pruned == [.project(first), .project(last)])
    }

    @Test("today survives project deletion and keeps order with remaining projects")
    func todaySurvivesProjectDeletion() {
        let open = UUID()
        let remaining = UUID()

        let pruned = CompactBoardPath.pruningDeletedProjects(
            [.today, .project(open), .project(remaining)],
            existingProjectIDs: [remaining]
        )

        #expect(pruned == [.today, .project(remaining)])
    }

    @Test("today alone remains when every project is gone")
    func todayAloneRemainsWithoutProjects() {
        let deleted = UUID()

        let pruned = CompactBoardPath.pruningDeletedProjects(
            [.today, .project(deleted)],
            existingProjectIDs: []
        )

        #expect(pruned == [.today])
    }

    @Test("empty compact stack mirrors a cleared root destination")
    func emptyStackMirrorsClearedDestination() {
        let project = UUID()
        #expect(CompactBoardPath.mirroredRootDestination(for: []) == nil)
        #expect(CompactBoardPath.mirroredRootDestination(for: [.today]) == .today)
        #expect(
            CompactBoardPath.mirroredRootDestination(for: [.today, .project(project)])
                == .project(project)
        )
    }
}
