import BoardifyCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct ProjectSidebar: View {
    let projects: [ProjectValue]
    @Binding var selection: BoardRootDestination?
    let canMutate: Bool
    let loadFailed: Bool
    let usesNavigationLinks: Bool
    /// The iPhone shows Today as its own tab, so its project list starts with the projects.
    var showsToday = true
    var overdueCount = 0
    var openTaskCount: (UUID) -> Int = { _ in 0 }
    let onReload: () -> Void
    let onCreateProject: () -> Void
    let onRenameProject: (ProjectValue) -> Void
    let onDeleteProject: (ProjectValue) -> Void
    var onMoveProjects: ((IndexSet, Int) -> Void)? = nil
    var onShiftProject: ((UUID, BoardProjectShiftDirection) -> Void)? = nil

    var body: some View {
        Group {
            if loadFailed {
                BoardStatusContent(
                    title: "Projekte konnten nicht geladen werden",
                    detail: "Bitte versuche es erneut. Deine Daten bleiben unverändert.",
                    actionTitle: "Neu laden",
                    action: onReload,
                    systemImage: "exclamationmark.triangle"
                )
            } else if usesNavigationLinks {
                // The iPhone's project list: flat rows on paper, separated by hairlines (Design.md).
                List {
                    if showsToday {
                        overviewSection
                    }
                    projectsSection(usesLinks: true)
                        .listRowBackground(Color.boardifyPaper)
                        .listRowSeparatorTint(Color.boardifyLine)
                        .listSectionSeparator(.hidden, edges: .top)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(.boardifyPaper)
            } else {
                // The sidebar lies on paper like the content, and the selection is an ink capsule
                // with paper lettering on iPad and Mac (user decision of 30.09.2026). The system list
                // keeps selection, keyboard and VoiceOver; only its own highlight is made clear.
                List(selection: $selection) {
                    if showsToday {
                        overviewSection
                    }
                    projectsSection(usesLinks: false)
                }
                .tint(.clear)
                .scrollContentBackground(.hidden)
                .background(.boardifyPaper)
            }
        }
    }

    @ViewBuilder
    private var overviewSection: some View {
        Section {
            if usesNavigationLinks {
                NavigationLink(value: BoardRootDestination.today) {
                    TodaySidebarRow(overdueCount: overdueCount, isSelected: false)
                }
                .listItemTint(.monochrome)
            } else {
                TodaySidebarRow(overdueCount: overdueCount, isSelected: selection == .today)
                    .tag(BoardRootDestination.today)
                    // Sidebar symbols stay in ink instead of taking the accent colour.
                    .listItemTint(.monochrome)
                    .sidebarSelection(selection == .today)
            }
        }
    }

    @ViewBuilder
    private func projectsSection(usesLinks: Bool) -> some View {
        Section {
            if projects.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Noch keine Projekte")
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Lege ein Projekt an, um Board, Notizen und Kalender zu nutzen.")
                        .font(.footnote)
                        .foregroundStyle(.boardifyInkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    // Styled by hand: the list's clear tint would hide a plain button's title.
                    Button("Projekt anlegen", action: onCreateProject)
                        .buttonStyle(BoardifyPrimaryButtonStyle())
                        .disabled(canMutate == false)
                        .padding(.top, 4)
                }
                .padding(.vertical, 4)
                .foregroundStyle(.boardifyInk)
                .accessibilityElement(children: .contain)
            } else if usesLinks {
                ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                    NavigationLink(value: BoardRootDestination.project(project.id)) {
                        ProjectSidebarRow(title: project.title, index: index, openTaskCount: openTaskCount(project.id), isSelected: false)
                    }
                    .projectRowActions(
                        project: project,
                        canMutate: canMutate,
                        canMoveUp: canMutate && index > 0 && onShiftProject != nil,
                        canMoveDown: canMutate && index + 1 < projects.count && onShiftProject != nil,
                        onRename: onRenameProject,
                        onDelete: onDeleteProject,
                        onShift: { onShiftProject?(project.id, $0) }
                    )
                }
                .onMove(perform: canMutate ? onMoveProjects : nil)
                newProjectRow
            } else {
                ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                    ProjectSidebarRow(
                        title: project.title,
                        index: index,
                        openTaskCount: openTaskCount(project.id),
                        isSelected: selection == .project(project.id)
                    )
                    .tag(BoardRootDestination.project(project.id))
                    .sidebarSelection(selection == .project(project.id))
                    .projectRowActions(
                        project: project,
                        canMutate: canMutate,
                        canMoveUp: canMutate && index > 0 && onShiftProject != nil,
                        canMoveDown: canMutate && index + 1 < projects.count && onShiftProject != nil,
                        onRename: onRenameProject,
                        onDelete: onDeleteProject,
                        onShift: { onShiftProject?(project.id, $0) }
                    )
                }
                .onMove(perform: canMutate ? onMoveProjects : nil)
                newProjectRow
            }
        } header: {
            // On the iPhone the list is the Projects tab, whose title already names it.
            if showsToday {
                Text("PROJEKTE", comment: "Sidebar section label above the project list, in capitals like every section label.")
                    .font(.boardifySectionLabel)
                    .tracking(0.8)
                    .foregroundStyle(.boardifyInkSecondary)
            }
        }
    }

    private var newProjectRow: some View {
        Button(action: onCreateProject) {
            Label {
                Text("Neues Projekt", comment: "Sidebar row below the project list that creates a project.")
            } icon: {
                Image(systemName: "plus")
                    .foregroundStyle(.boardifyInkSecondary)
            }
            .foregroundStyle(.boardifyInkSecondary)
            #if os(iOS)
            // The whole row takes the tap, not only the words.
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
            #endif
        }
        .buttonStyle(.plain)
        .disabled(canMutate == false)
        .listItemTint(.monochrome)
        .sidebarSelection(false)
    }
}

/// Today with the count of overdue tasks, in the danger colour and read out as a number.
/// On the ink selection everything is written in paper: red on ink stays below 4.5:1, and the
/// "!" keeps the meaning without colour.
private struct TodaySidebarRow: View {
    let overdueCount: Int
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Label {
                Text("Heute", comment: "Sidebar row and tab that open Today.")
            } icon: {
                // Coloured by hand: on the Mac the row's monochrome item tint colours the icon
                // and would leave the sun ink on ink while Today is selected.
                Image(systemName: "sun.max")
                    .foregroundStyle(isSelected ? Color.boardifyPaper : Color.boardifyInk)
            }
            Spacer(minLength: 8)
            if overdueCount > 0 {
                Text(verbatim: "\(overdueCount)!")
                    .font(.boardifyMetaEmphasis)
                    .foregroundStyle(isSelected ? Color.boardifyPaper : Color.boardifyDanger)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(isSelected ? Color.boardifyPaper : Color.boardifyInk)
        .accessibilityElement(children: .combine)
        .accessibilityValue(
            overdueCount > 0
                ? Text("Überfällig: \(overdueCount)", comment: "VoiceOver value of the Today row: the number of overdue tasks.")
                : Text(verbatim: "")
        )
    }
}

/// A project with its colour line and the number of open tasks. On the ink selection title and
/// count are written in paper.
private struct ProjectSidebarRow: View {
    let title: String
    let index: Int
    let openTaskCount: Int
    let isSelected: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 8) {
            // The colour line takes the icon place, so every title in the sidebar starts in one line.
            Label {
                // The largest text sizes need more than two lines for a longer title.
                Text(title)
                    #if os(macOS)
                    // The Mac table's own highlight set the selected title in semibold; with
                    // that highlight switched off the row does it itself.
                    .fontWeight(isSelected ? .semibold : nil)
                    #endif
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Rectangle()
                    .fill(Color.boardifyColumn(.forColumn(at: index, isCompletion: false)))
                    .frame(width: 10, height: BoardifyMetrics.columnRule)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 8)
            if openTaskCount > 0 {
                Text(openTaskCount, format: .number)
                    .font(.boardifyMeta)
                    .foregroundStyle(isSelected ? Color.boardifyPaper : Color.boardifyInkSecondary)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(isSelected ? Color.boardifyPaper : Color.boardifyInk)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(
            openTaskCount > 0
                ? Text("Offene Aufgaben: \(openTaskCount)", comment: "VoiceOver value of a project row: the number of open tasks.")
                : Text(verbatim: "")
        )
    }
}

extension View {
    /// The row background of the paper sidebar: an ink capsule when selected, paper otherwise.
    /// The Mac's settings list uses it as well.
    func sidebarSelection(_ isSelected: Bool) -> some View {
        modifier(SidebarSelectionModifier(isSelected: isSelected))
    }
}

/// The ink capsule behind the selected sidebar row. At the largest text sizes a row runs over
/// several lines, where a capsule would turn into a blob; there it is a rounded rectangle.
private struct SidebarSelectionModifier: ViewModifier {
    let isSelected: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if os(macOS)
    /// The sidebar list has the keyboard; reported by the row's AppKit helper.
    @State private var isFocused = false
    #endif

    func body(content: Content) -> some View {
        content
            .listRowBackground(
                selectionShape
                    .fill(isSelected ? Color.boardifyInk : Color.clear)
                    .padding(showsKeyboardFocus ? Self.focusGap : 0)
                    .overlay {
                        // Where the keyboard is: the ink outline of a focused card (Design.md),
                        // drawn in the row's own bounds so the next row does not clip it.
                        selectionShape
                            .stroke(.boardifyInk, lineWidth: BoardifyMetrics.sectionRule)
                            .padding(BoardifyMetrics.sectionRule / 2)
                            .opacity(showsKeyboardFocus ? 1 : 0)
                    }
                    .padding(.horizontal, 8)
                    .accessibilityHidden(true)
            )
            #if os(macOS)
            .background(
                MacSidebarSystemHighlightHider(watchesKeyboard: isSelected) { isFocused = $0 }
            )
            #endif
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Paper between the focus outline and the ink capsule.
    private static let focusGap: CGFloat = 3

    private var showsKeyboardFocus: Bool {
        #if os(macOS)
        isSelected && isFocused
        #else
        false
        #endif
    }

    private var selectionShape: AnyShape {
        dynamicTypeSize.isAccessibilitySize
            ? AnyShape(RoundedRectangle(cornerRadius: BoardifyMetrics.signalCornerRadius, style: .continuous))
            : AnyShape(Capsule())
    }
}

private struct ProjectRowActionsModifier: ViewModifier {
    let project: ProjectValue
    let canMutate: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onRename: (ProjectValue) -> Void
    let onDelete: (ProjectValue) -> Void
    let onShift: (BoardProjectShiftDirection) -> Void

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Löschen") {
                    onDelete(project)
                }
                .tint(.red)
                .disabled(canMutate == false)
                .accessibilityLabel("Projekt löschen")
                Button("Umbenennen") {
                    onRename(project)
                }
                // Without a tint the sidebar draws the action in white on paper.
                .tint(.gray)
                .disabled(canMutate == false)
                .accessibilityLabel("Projekt umbenennen")
            }
            .contextMenu {
                Button("Projekt umbenennen") {
                    onRename(project)
                }
                .disabled(canMutate == false)
                Divider()
                Button("Nach oben") {
                    onShift(.up)
                }
                .disabled(canMoveUp == false)
                Button("Nach unten") {
                    onShift(.down)
                }
                .disabled(canMoveDown == false)
                Divider()
                Button("Projekt löschen", role: .destructive) {
                    onDelete(project)
                }
                .disabled(canMutate == false)
            }
            .accessibilityActions {
                if canMoveUp {
                    Button("Nach oben") {
                        onShift(.up)
                    }
                }
                if canMoveDown {
                    Button("Nach unten") {
                        onShift(.down)
                    }
                }
            }
    }
}

private extension View {
    func projectRowActions(
        project: ProjectValue,
        canMutate: Bool,
        canMoveUp: Bool,
        canMoveDown: Bool,
        onRename: @escaping (ProjectValue) -> Void,
        onDelete: @escaping (ProjectValue) -> Void,
        onShift: @escaping (BoardProjectShiftDirection) -> Void
    ) -> some View {
        modifier(
            ProjectRowActionsModifier(
                project: project,
                canMutate: canMutate,
                canMoveUp: canMoveUp,
                canMoveDown: canMoveDown,
                onRename: onRename,
                onDelete: onDelete,
                onShift: onShift
            )
        )
    }
}

#if os(iOS)
/// The iPad's sidebar at its system width breaks words apart at the largest text sizes; there it
/// takes more room. Regular sizes keep the system width, which has no value to pass, hence the
/// two branches: switching the text size between regular and accessibility sizes while the app
/// runs rebuilds the list, so its scroll position starts over. Selection lives outside and stays.
private struct SidebarWidthForLargeText: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            content.navigationSplitViewColumnWidth(min: 320, ideal: 440, max: 560)
        } else {
            content
        }
    }
}
#endif

extension View {
    /// The width of the sidebar column: on the Mac a set width with a grip to drag it, on the
    /// iPad the system width, and more room at the largest text sizes.
    func sidebarColumnWidth() -> some View {
        #if os(macOS)
        navigationSplitViewColumnWidth(min: 200, ideal: 240)
            .resizeGrip(on: .trailing)
        #else
        modifier(SidebarWidthForLargeText())
        #endif
    }
}

#if os(macOS)
/// Sits in a sidebar row and switches off the highlight the Mac's table draws for the selected
/// row. `.tint(.clear)` alone leaves the system's accent colour showing at the corners of the
/// ink capsule. Selection, keyboard and VoiceOver stay with the table. With that highlight gone
/// nothing shows where the keyboard is, so the selected row also learns whether the table has
/// it; SwiftUI's `isFocused` does not reach a list row.
private struct MacSidebarSystemHighlightHider: NSViewRepresentable {
    /// Only the selected row draws a focus outline, so only it watches the keyboard.
    let watchesKeyboard: Bool
    let onKeyboardChange: (Bool) -> Void

    func makeNSView(context: Context) -> MacSidebarSystemHighlightHiderView {
        MacSidebarSystemHighlightHiderView()
    }

    func updateNSView(_ nsView: MacSidebarSystemHighlightHiderView, context: Context) {
        nsView.onKeyboardChange = onKeyboardChange
        nsView.watchesKeyboard = watchesKeyboard
        nsView.hideSystemHighlight()
    }
}

private final class MacSidebarSystemHighlightHiderView: NSView {
    var onKeyboardChange: ((Bool) -> Void)?
    var watchesKeyboard = false {
        didSet {
            guard watchesKeyboard != oldValue else { return }
            watchKeyboard()
        }
    }

    private var responderObservation: NSKeyValueObservation?
    private var keyObservers: [NSObjectProtocol] = []
    private var reported: Bool?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hideSystemHighlight()
        watchKeyboard()
    }

    isolated deinit {
        keyObservers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Without a table around it there is nothing to switch off.
    func hideSystemHighlight() {
        guard let table = enclosingTable, table.selectionHighlightStyle != .none else { return }
        table.selectionHighlightStyle = .none
    }

    private var enclosingTable: NSTableView? {
        var node = superview
        while let current = node {
            if let table = current as? NSTableView {
                return table
            }
            node = current.superview
        }
        return nil
    }

    private func watchKeyboard() {
        responderObservation = nil
        keyObservers.forEach(NotificationCenter.default.removeObserver)
        keyObservers = []
        guard watchesKeyboard, let window else {
            report(false)
            return
        }
        responderObservation = window.observe(\.firstResponder) { [weak self] _, _ in
            Task { @MainActor in self?.reportKeyboard() }
        }
        keyObservers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reportKeyboard() }
            }
        }
        reportKeyboard()
    }

    /// The keyboard is in the sidebar when the key window's first responder is the table or
    /// lies inside it.
    private func reportKeyboard() {
        guard let window, window.isKeyWindow, let table = enclosingTable,
              let responder = window.firstResponder as? NSView
        else {
            report(false)
            return
        }
        report(responder === table || responder.isDescendant(of: table))
    }

    private func report(_ hasKeyboard: Bool) {
        guard reported != hasKeyboard else { return }
        reported = hasKeyboard
        // Not during a SwiftUI update, which may be what called this.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.reported == hasKeyboard else { return }
            self.onKeyboardChange?(hasKeyboard)
        }
    }
}
#endif
