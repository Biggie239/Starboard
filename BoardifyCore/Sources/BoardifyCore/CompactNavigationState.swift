import Foundation

/// The iPhone's tabs (Design.md): Today, the projects and the profile. The raw value names the
/// start tab of a Debug launch.
public enum CompactNavigationTab: String, Hashable, Sendable {
    case today
    case projects
    case profile
}

/// What the iPhone shows: a tab and, in the Projects tab, the stack of project destinations.
/// The workspace follows what is shown; destinations from Siri, links or Today land in their
/// tab, while a change the workspace made itself never takes the user out of the profile.
public struct CompactNavigationState: Equatable, Sendable {
    public var tab: CompactNavigationTab
    public var projectPath: [BoardRootDestination]

    public init(tab: CompactNavigationTab = .today, projectPath: [BoardRootDestination] = []) {
        self.tab = tab
        self.projectPath = projectPath
    }

    /// What the workspace should show for this state.
    public enum WorkspaceSelection: Equatable, Sendable {
        /// Today, the open project, or `nil` for the project list.
        case select(BoardRootDestination?)
        /// The profile is in front; the workspace stays as it is.
        case keep
    }

    public var workspaceSelection: WorkspaceSelection {
        switch tab {
        case .today:
            .select(.today)
        case .projects:
            .select(CompactBoardPath.mirroredRootDestination(for: projectPath))
        case .profile:
            .keep
        }
    }

    /// Shows a destination the user asked for, from Siri, a link or Today: Today in its tab, a
    /// project on top of the project list.
    public mutating func show(_ destination: BoardRootDestination?) {
        switch destination {
        case .today:
            tab = .today
        case let .project(id):
            tab = .projects
            if projectPath.last != .project(id) {
                projectPath = [.project(id)]
            }
        case nil:
            break
        }
    }

    /// Follows a destination the workspace chose itself, for example after a deletion; the
    /// profile stays in front.
    public mutating func follow(_ destination: BoardRootDestination?) {
        guard tab != .profile else { return }
        show(destination)
    }

    /// The projects of the other workspace are gone; the tab stays.
    public mutating func workspaceDidChange() {
        projectPath = []
    }

    /// Drops destinations of deleted projects, so no missing project is restored.
    public mutating func pruneProjects(existing projectIDs: some Sequence<UUID>) {
        projectPath = CompactBoardPath.pruningDeletedProjects(projectPath, existingProjectIDs: projectIDs)
    }
}

extension BoardWorkspaceModel {
    /// Shows what the iPhone shows; behind the profile the workspace stays as it is.
    public func select(_ selection: CompactNavigationState.WorkspaceSelection) {
        if case let .select(destination) = selection {
            selectRootDestination(destination)
        }
    }
}
