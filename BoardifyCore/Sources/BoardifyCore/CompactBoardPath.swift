import Foundation

/// Compact iPhone navigation keeps destinations on a stack that is independent
/// of `BoardWorkspaceModel.selectedProjectID`. After a project is deleted the
/// stack must drop that project destination so SwiftUI does not restore a missing
/// destination. `.today` always remains valid.
///
/// An empty stack means the root list is visible: mirror that as a cleared
/// `rootDestination` (`nil`), not a stale Today/project selection.
public enum CompactBoardPath {
    public static func pruningDeletedProjects(
        _ path: [BoardRootDestination],
        existingProjectIDs: some Sequence<UUID>
    ) -> [BoardRootDestination] {
        let live = Set(existingProjectIDs)
        return path.filter { destination in
            switch destination {
            case .today:
                true
            case .project(let id):
                live.contains(id)
            }
        }
    }

    /// Workspace destination that should mirror the compact stack.
    /// Empty path → `nil` (root list showing).
    public static func mirroredRootDestination(
        for path: [BoardRootDestination]
    ) -> BoardRootDestination? {
        path.last
    }
}
