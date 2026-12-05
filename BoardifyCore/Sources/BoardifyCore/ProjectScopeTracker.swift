import Foundation

/// The project and store a project-scoped surface model (notes, calendar) should show.
struct ProjectScopeTarget: Equatable {
    let projectID: UUID?
    let workspaceEpoch: Int
    let activeKind: WorkspaceStoreKind
}

/// Remembers which project and store a surface model is bound to, so it can tell
/// a project switch (reversible) from a store switch (cannot be unwound).
struct ProjectScopeTracker {
    private(set) var projectID: UUID?
    private var activeKind: WorkspaceStoreKind
    private var workspaceEpoch = -1

    init(activeKind: WorkspaceStoreKind) {
        self.activeKind = activeKind
    }

    func changesStore(_ target: ProjectScopeTarget) -> Bool {
        target.activeKind != activeKind || target.workspaceEpoch != workspaceEpoch
    }

    func wouldReset(for target: ProjectScopeTarget) -> Bool {
        changesStore(target) || target.projectID != projectID
    }

    /// Binds to the target and reports what changed.
    mutating func apply(_ target: ProjectScopeTarget) -> (storeChanged: Bool, projectChanged: Bool) {
        let storeChanged = changesStore(target)
        activeKind = target.activeKind
        workspaceEpoch = target.workspaceEpoch
        let projectChanged = target.projectID != projectID
        projectID = target.projectID
        return (storeChanged, projectChanged)
    }
}
