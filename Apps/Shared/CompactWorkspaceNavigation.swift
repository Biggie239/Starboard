import BoardifyCore
import SwiftUI

/// The iPhone's navigation (Design.md): the tabs Today, Projects and Profile. It shows what
/// `state` says and keeps the workspace in step: the workspace follows the tab and the project
/// stack, a destination the workspace chose moves the tabs, and deleted projects leave the stack.
struct CompactWorkspaceNavigation<Destination: View, Profile: View>: View {
    @Binding var state: CompactNavigationState
    let model: BoardWorkspaceModel
    let actions: BoardChromeActions
    /// The actions a destination offers, such as a task on a board.
    let destinationChrome: (BoardRootDestination) -> BoardChromeAvailability
    let onRenameProject: (ProjectValue) -> Void
    let onDeleteProject: (ProjectValue) -> Void
    /// Signing in or out happens in the profile, so leaving it reloads the workspace.
    let onLeaveProfile: () -> Void
    @ViewBuilder let destination: (BoardRootDestination) -> Destination
    @ViewBuilder let profile: () -> Profile

    var body: some View {
        TabView(selection: $state.tab) {
            Tab(value: CompactNavigationTab.today) {
                NavigationStack {
                    destination(.today)
                        .workspacePullToRefresh(actions.reload) { model.loadState == .ready }
                        .boardChrome(BoardChromeAvailability(canMutate: model.canMutate), actions: actions)
                }
            } label: {
                CompactTabLabel(systemImage: "sun.max", isSelected: state.tab == .today) {
                    Text("Heute", comment: "Sidebar row and tab that open Today.")
                }
            }

            Tab(value: CompactNavigationTab.projects) {
                NavigationStack(path: $state.projectPath) {
                    ProjectSidebar(
                        projects: model.projects,
                        selection: $state.projectPath.firstDestination,
                        canMutate: model.canMutate,
                        loadFailed: model.loadState == .failed,
                        usesNavigationLinks: true,
                        showsToday: false,
                        openTaskCount: model.openTaskCount(forProject:),
                        onReload: actions.reload,
                        onCreateProject: actions.createProject,
                        onRenameProject: onRenameProject,
                        onDeleteProject: onDeleteProject,
                        onMoveProjects: model.moveProjects(fromOffsets:toOffset:),
                        onShiftProject: model.shiftProject(id:direction:)
                    )
                    .workspacePullToRefresh(actions.reload) { model.loadState == .ready }
                    .navigationTitle("Projekte")
                    .boardChrome(BoardChromeAvailability(canMutate: model.canMutate), actions: actions)
                    .navigationDestination(for: BoardRootDestination.self) { target in
                        destination(target)
                            .workspacePullToRefresh(actions.reload) { model.loadState == .ready }
                            .onAppear {
                                model.selectRootDestination(target)
                            }
                            .boardChrome(destinationChrome(target), actions: actions)
                    }
                }
            } label: {
                CompactTabLabel(systemImage: "rectangle.split.3x1", isSelected: state.tab == .projects) {
                    Text("Projekte", comment: "Tab and sidebar title for the project list.")
                }
            }

            Tab(value: CompactNavigationTab.profile) {
                // Brings its own navigation stack, whose open pages outlast a workspace switch.
                profile()
            } label: {
                CompactTabLabel(systemImage: "gearshape", isSelected: state.tab == .profile) {
                    Text("Einstellungen", comment: "Tab and title of the settings.")
                }
            }
        }
        .onChange(of: state.tab) { oldTab, _ in
            if oldTab == .profile {
                onLeaveProfile()
            }
            model.select(state.workspaceSelection)
        }
        .onChange(of: state.projectPath) {
            model.select(state.workspaceSelection)
        }
        .onChange(of: model.rootDestination) {
            state.follow(model.rootDestination)
        }
        .onChange(of: model.projects.map(\.id)) {
            state.pruneProjects(existing: model.projects.map(\.id))
        }
    }
}

/// A tab with its symbol; the selected tab shows the filled symbol in the signal symbol colour
/// while its title stays in ink (Design.md, accent).
private struct CompactTabLabel<Title: View>: View {
    let systemImage: String
    let isSelected: Bool
    @ViewBuilder let title: () -> Title

    var body: some View {
        Label {
            title()
        } icon: {
            icon
        }
    }

    private var icon: Image {
        #if canImport(UIKit)
        if isSelected,
           let symbol = UIImage(systemName: "\(systemImage).fill") ?? UIImage(systemName: systemImage) {
            return Image(uiImage: symbol.withTintColor(.boardifySignalSymbol, renderingMode: .alwaysOriginal))
        }
        #endif
        return Image(systemName: systemImage)
    }
}

private extension Binding where Value == [BoardRootDestination] {
    var firstDestination: Binding<BoardRootDestination?> {
        Binding<BoardRootDestination?>(
            get: { wrappedValue.first },
            set: { newValue in
                if let newValue {
                    wrappedValue = [newValue]
                } else {
                    wrappedValue = []
                }
            }
        )
    }
}
