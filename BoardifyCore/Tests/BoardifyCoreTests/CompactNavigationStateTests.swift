import Foundation
import Testing
@testable import BoardifyCore

/// The iPhone's tabs and project stack (M7 0d-1): destinations from Siri, links or Today land in
/// the right tab, the workspace follows what is shown, and the profile is never left behind by a
/// change in the workspace.
struct CompactNavigationStateTests {
    @Test("a project from Siri, a link or Today opens the Projects tab with the project on top")
    func externalProjectOpensProjectsTab() {
        let project = UUID()
        var state = CompactNavigationState(tab: .profile)

        state.show(.project(project))

        #expect(state.tab == .projects)
        #expect(state.projectPath == [.project(project)])
    }

    @Test("Today from outside opens the Today tab and keeps the project stack")
    func externalTodayOpensTodayTab() {
        let project = UUID()
        var state = CompactNavigationState(tab: .projects, projectPath: [.project(project)])

        state.show(.today)

        #expect(state.tab == .today)
        #expect(state.projectPath == [.project(project)])
    }

    @Test("showing the project that is already open keeps the stack")
    func showingOpenProjectKeepsStack() {
        let project = UUID()
        var state = CompactNavigationState(tab: .today, projectPath: [.project(project)])

        state.show(.project(project))

        #expect(state.tab == .projects)
        #expect(state.projectPath == [.project(project)])
    }

    @Test("a destination the workspace chose never takes the user out of the profile")
    func workspaceDestinationLeavesProfileAlone() {
        var state = CompactNavigationState(tab: .profile)

        state.follow(.project(UUID()))
        state.follow(.today)

        #expect(state.tab == .profile)
        #expect(state.projectPath.isEmpty)
    }

    @Test("outside the profile the tabs follow the workspace")
    func workspaceDestinationMovesTabs() {
        let project = UUID()
        var state = CompactNavigationState(tab: .today)

        state.follow(.project(project))
        #expect(state.tab == .projects)
        #expect(state.projectPath == [.project(project)])

        state.follow(nil)
        #expect(state.tab == .projects)
        #expect(state.projectPath == [.project(project)])
    }

    @Test("a workspace switch empties the project stack and keeps the tab")
    func workspaceSwitchClearsStack() {
        var state = CompactNavigationState(tab: .profile, projectPath: [.project(UUID())])

        state.workspaceDidChange()

        #expect(state.tab == .profile)
        #expect(state.projectPath.isEmpty)
    }

    @Test("deleting the open project goes back to the project list")
    func deletingOpenProjectPopsIt() {
        let deleted = UUID()
        let remaining = UUID()
        var state = CompactNavigationState(tab: .projects, projectPath: [.project(deleted)])

        state.pruneProjects(existing: [remaining])

        #expect(state.tab == .projects)
        #expect(state.projectPath.isEmpty)
    }

    @Test("the workspace shows Today, the open project or the list, and stays as it is behind the profile")
    func workspaceSelectionFollowsTab() {
        let project = UUID()

        #expect(CompactNavigationState(tab: .today).workspaceSelection == .select(.today))
        #expect(CompactNavigationState(tab: .projects).workspaceSelection == .select(nil))
        #expect(
            CompactNavigationState(tab: .projects, projectPath: [.project(project)]).workspaceSelection
                == .select(.project(project))
        )
        #expect(CompactNavigationState(tab: .profile, projectPath: [.project(project)]).workspaceSelection == .keep)
    }

    @Test("the start tab of a Debug launch is read by name")
    func tabRawValues() {
        #expect(CompactNavigationTab(rawValue: "projects") == .projects)
        #expect(CompactNavigationTab(rawValue: "profile") == .profile)
        #expect(CompactNavigationTab(rawValue: "board") == nil)
    }
}
