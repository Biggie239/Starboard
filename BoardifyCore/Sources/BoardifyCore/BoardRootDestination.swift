import Foundation

/// Sidebar / compact-stack selection owned by `BoardWorkspaceModel` for M4 Slice 2.
/// Only project IDs are persisted; `.today` is scene-only.
/// Later slices add separate content models for Today / Notes / Calendar — keep
/// board CRUD and surface content out of this selection type.
public enum BoardRootDestination: Hashable, Sendable {
    case today
    case project(UUID)

    public var projectID: UUID? {
        switch self {
        case .today:
            nil
        case .project(let id):
            id
        }
    }
}

/// In-project surface. Scene-only; resets to `.board` on project change, profile change, and launch.
public enum BoardProjectSurface: String, CaseIterable, Hashable, Sendable {
    case board
    case notes
    case calendar
}
