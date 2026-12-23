import Foundation

extension BoardWorkspaceModel {
    public func moveProjects(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard canMutate,
              let planned = BoardProjectMovePlanner.plannedMove(
                  from: projects.map(\.id),
                  movingOffsets: source,
                  toOffset: destination
              )
        else {
            return
        }
        performProjectOrderMutation {
            _ = try session.repositories.board.moveProjects(
                ids: planned.projectIDs,
                beforeProjectID: planned.beforeProjectID
            )
        }
    }

    public func shiftProject(id: UUID, direction: BoardProjectShiftDirection) {
        guard canMutate,
              BoardProjectMovePlanner.canShift(
                  projectID: id,
                  direction: direction,
                  projects: projects.map(\.id)
              )
        else {
            return
        }
        performProjectOrderMutation {
            _ = try session.repositories.board.shiftProject(id: id, direction: direction)
        }
    }

    public func canShiftProject(id: UUID, direction: BoardProjectShiftDirection) -> Bool {
        guard canMutate else { return false }
        return BoardProjectMovePlanner.canShift(
            projectID: id,
            direction: direction,
            projects: projects.map(\.id)
        )
    }

    private func performProjectOrderMutation(_ mutation: () throws -> Void) {
        do {
            try mutation()
            applySuccessfulMutation(selecting: selectedProjectID)
        } catch let error as BoardRepositoryError {
            lastMutationError = error
            reload()
        } catch {
            reload()
        }
    }
}
