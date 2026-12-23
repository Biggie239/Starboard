import BoardifyCore
import SwiftUI

struct BoardRootView: View {
    let composition: M2AppleProfileLiveComposition
    /// Shared by all windows; the frontmost one shows what a link, Siri or a shortcut asks for.
    let navigator: IntegrationNavigator
    /// The daily digest of this device.
    let digest: DailyDigestController?
    /// Asks for an App Store rating after some completed tasks; none in previews and sample data.
    let reviewPrompt: ReviewPromptController?

    @State private var model: BoardWorkspaceModel
    @State private var notesModel: BoardNotesModel
    @State private var calendarModel: BoardCalendarModel
    @State private var todayModel: BoardTodayModel
    @State private var attachmentsModel: BoardAttachmentsModel
    @State private var showProfile = false
    /// A destination from outside closed the settings sheet, not the user.
    @State private var settingsClosedForDestination = false
    @State private var showsDeletedAppleDataNotice = false
    /// One for the app, so a running export or restore outlasts the settings page that began it.
    private let settingsSession: SettingsSession
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    /// The iPhone's tabs and project stack; set here as well, for destinations from outside.
    @State private var compactNavigation: CompactNavigationState
    /// Shown at the foot of the sidebar on iPad and Mac.
    @State private var sidebarProfile: SidebarProfileModel
    @State private var launchWaitExpired = false
    @State private var projectPendingDeletion: ProjectEditRequest?
    @State private var projectBeingRenamed: ProjectEditRequest?
    @State private var taskPendingDeletion: WorkspaceTaskValue?
    @State private var listNotePendingDeletion: NoteValue?
    @State private var showsEventEditor = false
    @State private var showsTodayEventEditor = false
    @State private var listEventPendingDeletion: CalendarEventValue?
    /// The column whose "Aufgabe hinzufügen" opened the new task; `nil` for the general action.
    @State private var createTaskColumnID: UUID?
    /// The width of the split layout; the task inspector does not change it.
    @State private var splitWidth: CGFloat = 0

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appearsActive) private var appearsActive

    /// Read once at launch: only a saved Apple session can switch the workspace right after start.
    private let hasStoredAppleSessionAtLaunch: Bool
    /// A project whose board opens right after launch, for design review with sample data.
    private let initialProjectID: UUID?
    /// A task whose detail opens right after launch, for design review with sample data.
    private let initialTaskID: UUID?
    /// The surface of the initial project that shows right after launch, for design review.
    private let initialSurface: BoardProjectSurface

    init(
        composition: M2AppleProfileLiveComposition,
        navigator: IntegrationNavigator,
        digest: DailyDigestController?,
        reviewPrompt: ReviewPromptController? = nil,
        settingsSession: SettingsSession? = nil,
        initialCompactTab: CompactNavigationTab = .today,
        initialProjectID: UUID? = nil,
        initialTaskID: UUID? = nil,
        initialSurface: BoardProjectSurface = .board
    ) {
        self.composition = composition
        self.navigator = navigator
        self.initialProjectID = initialProjectID
        self.initialTaskID = initialTaskID
        self.initialSurface = initialSurface
        self.digest = digest
        self.reviewPrompt = reviewPrompt
        // The apps pass theirs; without one, as in previews, the view brings its own.
        self.settingsSession = settingsSession ?? SettingsSession(composition: composition)
        compactNavigation = CompactNavigationState(tab: initialCompactTab)
        sidebarProfile = SidebarProfileModel(composition: composition)
        hasStoredAppleSessionAtLaunch = WorkspaceLaunchReadiness.hasStoredAppleSession(in: composition.sessionStore)
        let session = composition.profileSession
        model = BoardWorkspaceModel(session: session, selectionStore: composition.projectSelectionStore)
        notesModel = BoardNotesModel(session: session)
        calendarModel = BoardCalendarModel(session: session)
        todayModel = BoardTodayModel(session: session)
        attachmentsModel = BoardAttachmentsModel(session: session)
    }

    var body: some View {
        @Bindable var model = model
        @Bindable var notesModel = notesModel
        Group {
            if isWorkspaceReady {
                if prefersSplitNavigation {
                    splitNavigation
                } else {
                    compactTabs
                }
            } else {
                WorkspaceLaunchPlaceholder { launchWaitExpired = true }
            }
        }
        .id(model.workspaceEpoch)
        .environment(\.boardifyShowsWideLayout, prefersSplitNavigation)
        .tint(.boardifyInk)
        .task {
            // The first due date set in the app asks for the notification permission.
            model.onDueDateSaved = { [digest] in digest?.dueDateWasSet(fromApp: true) }
            model.onTaskCompleted = { [reviewPrompt] in reviewPrompt?.taskWasCompleted() }
            todayModel.onTaskCompleted = { [reviewPrompt] in reviewPrompt?.taskWasCompleted() }
            reloadWorkspace()
            if prefersSplitNavigation == false {
                model.select(compactNavigation.workspaceSelection)
            }
            if let initialProjectID {
                openProjectFromToday(initialProjectID)
                if initialSurface != .board {
                    model.selectProjectSurface(initialSurface)
                }
            }
            if let initialTaskID {
                model.openTask(id: initialTaskID)
            }
            // A window opened for Siri or a shortcut finds the destination already waiting;
            // no change of it follows, so it is taken here.
            applyPendingDestination()
            await sidebarProfile.refresh()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                // Sync never reports that the Apple data was deleted on another device.
                composition.controller.checkForWorkspaceDeletedElsewhere()
                reloadWorkspace()
                Task { await TodayWidgetUpdates.publishNow(composition: composition) }
            }
        }
        .requestsReview(from: reviewPrompt, appearsActive: appearsActive)
        .reloadsAfterCloudImport(
            isCloudActive: { composition.profileSession.activeKind == .cloud },
            activeStoreURL: { composition.profileSession.activeStoreURL },
            refreshAfterSync
        )
        .reloadsAfterIntegrationChange(in: composition.profileSession.changeFeed, refreshAfterSync)
        .onOpenURL { url in
            Task { await navigator.open(BoardifyLink(url: url).target) }
        }
        // A link goes to an open window instead of opening a new one each time.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onChange(of: navigator.pending) {
            applyPendingDestination()
        }
        .onChange(of: isWorkspaceReady) {
            applyPendingDestination()
        }
        .onChange(of: appearsActive) {
            applyPendingDestination()
            #if os(macOS)
            // Back from another app or settings: check deletion, profile, and fresh attachments
            // without a full workspace reload that could disturb an open draft.
            if appearsActive {
                composition.controller.checkForWorkspaceDeletedElsewhere()
                model.refreshAttachmentCounts()
                attachmentsModel.reload()
                Task { await sidebarProfile.refresh() }
            }
            #endif
        }
        .onChange(of: composition.controller.deletedWorkspaceCopy) { old, new in
            // The board has just switched to the local profile; say why, and where the copy
            // on this device can be saved.
            if old == nil, new != nil {
                showsDeletedAppleDataNotice = true
            }
        }
        .alert(
            Text("Apple-Daten gelöscht", comment: "Title of the notice when the app finds that the Apple workspace was deleted, usually on another device."),
            isPresented: $showsDeletedAppleDataNotice
        ) {
            Button(role: .cancel) {} label: {
                Text("OK")
            }
        } message: {
            Text(
                "Deine Apple-Daten wurden gelöscht. Starboard zeigt jetzt dein lokales Profil. Den Stand, der noch auf diesem Gerät liegt, kannst du in den Einstellungen unter „Profil“ als Backup sichern oder entfernen.",
                comment: "Notice when the app finds that the Apple workspace was deleted, usually on another device. „Profil“ is the name of a settings page."
            )
        }
        .onChange(of: composition.profileSession.activeKind) {
            // No attachment list or preview copy may outlive the profile it came from.
            attachmentsModel.show(owner: nil)
            reloadWorkspace()
            compactNavigation.workspaceDidChange()
            Task { await sidebarProfile.refresh() }
        }
        .onChange(of: composition.profileSession.isBackupRunning) {
            // The lock of a backup step came or went; surfaces show it and edit again after.
            reloadWorkspace()
        }
        .onChange(of: settingsSession.holdsThePage) {
            // A destination that waited for the step to end.
            applyPendingDestination()
        }
        .modifier(OnboardingProfileHandoff(session: settingsSession, prefersSplitNavigation: prefersSplitNavigation, compactNavigation: $compactNavigation, showProfile: $showProfile))
        .onChange(of: showProfile) {
            if showProfile == false {
                if settingsClosedForDestination {
                    // Closed for a link or Siri: an outcome nobody may have read yet stays, on
                    // its page, for the next time the settings open.
                    settingsClosedForDestination = false
                } else {
                    // Closed by the user: next time on the overview, without old outcomes.
                    settingsSession.path = []
                    settingsSession.profileFeedback = ProfileStepFeedback()
                }
                reloadWorkspace()
                Task { await sidebarProfile.refresh() }
            }
        }
        .onChange(of: model.selectedProjectID) {
            syncSurfaceModels()
        }
        .onChange(of: model.workspaceEpoch) {
            syncSurfaceModels()
            syncTodayModel()
        }
        .onChange(of: model.rootDestination) {
            if model.rootDestination == .today {
                syncTodayModel()
            }
        }
        .onChange(of: attachmentsModel.mutationRevision) {
            // An attachment added or removed in the task detail changes its card.
            model.refreshAttachmentCounts()
        }
        .onChange(of: todayModel.mutationRevision) {
            // Completions and event edits in Today change board and calendar data.
            model.reload()
            syncSurfaceModels()
        }
        .onChange(of: model.projectSurface) {
            switch model.projectSurface {
            case .notes:
                syncNotesModel()
            case .calendar:
                syncCalendarModel()
            case .board:
                break
            }
        }
        #if os(iOS)
        // The iPad's settings as a sheet over the board; the Mac has its settings window.
        .sheet(isPresented: $showProfile) {
            SettingsStack(context: settingsContext, profile: sidebarProfile) {
                showProfile = false
            }
            // A backup or profile step ends with a result the user must see; the sheet stays.
            .interactiveDismissDisabled(settingsSession.holdsThePage)
            .presentationBackground(.boardifyPaper)
        }
        #endif
        .sheet(isPresented: $model.presentsCreateProject) {
            CreateProjectSheet(isEnabled: model.canMutate) { title in
                model.createProject(title: title, columnTitles: BoardCopy.defaultColumnTitles)
                model.presentsCreateProject = false
                if let id = model.selectedProjectID {
                    model.selectRootDestination(.project(id))
                    if prefersSplitNavigation == false {
                        compactNavigation.show(.project(id))
                    }
                }
            }
        }
        .sheet(isPresented: $model.presentsCreateTask, onDismiss: { createTaskColumnID = nil }) {
            CreateTaskSheet(
                columns: model.columns,
                initialColumnID: createTaskColumnID,
                isEnabled: model.canMutate
            ) { title, columnID, priority, dueOn in
                model.createTask(title: title, columnID: columnID, priority: priority, dueOn: dueOn)
                model.presentsCreateTask = false
            }
        }
        .sheet(isPresented: $model.presentsCreateColumn) {
            CreateColumnSheet(isEnabled: model.canMutate) { title, role in
                model.createColumn(title: title, role: role)
                model.presentsCreateColumn = false
            }
        }
        .sheet(item: $model.columnBeingEdited) { column in
            EditColumnSheet(
                column: column,
                columns: model.columns,
                taskCount: model.columns.first(where: { $0.id == column.id })?.tasks.count ?? 0,
                isEnabled: model.canMutate,
                onSave: { title, role in
                    model.saveColumn(id: column.id, title: title, role: role)
                    model.columnBeingEdited = nil
                },
                onDelete: { destinationID in
                    model.deleteColumn(id: column.id, reassignTasksTo: destinationID)
                    model.columnBeingEdited = nil
                }
            )
        }
        .notesPresentation(
            notesModel: notesModel,
            board: model,
            listNotePendingDeletion: $listNotePendingDeletion,
            compactNavigation: $compactNavigation,
            prefersSplitNavigation: prefersSplitNavigation,
            onSync: syncNotesModel
        )
        .calendarPresentation(
            calendarModel: calendarModel,
            board: model,
            showsEventEditor: $showsEventEditor,
            listEventPendingDeletion: $listEventPendingDeletion,
            compactNavigation: $compactNavigation,
            prefersSplitNavigation: prefersSplitNavigation,
            onSync: syncCalendarModel
        )
        .todayPresentation(
            todayModel: todayModel,
            showsEventEditor: $showsTodayEventEditor,
            onSync: syncTodayModel
        )
        .projectRowEditing(
            model: model,
            workspace: ProjectEditWorkspace(session: composition.profileSession),
            renaming: $projectBeingRenamed,
            deleting: $projectPendingDeletion,
            onDeleted: { compactNavigation.pruneProjects(existing: model.projects.map(\.id)) }
        )
        .itemConfirmationDialog(
            "Aufgabe löschen?",
            item: $taskPendingDeletion,
            confirmTitle: "Aufgabe löschen"
        ) { task in
            model.deleteTask(id: task.id)
        } onCancel: {
            model.reload()
        } message: { task in
            Text(
                "„\(task.title)“ wird entfernt. Das lässt sich nicht rückgängig machen.",
                comment: "Confirmation message before deleting a task. The interpolated value is the task title."
            )
        }
        .focusedSceneValue(\.boardWorkspaceModel, model)
        .boardMutationAlerts(model: model)
    }

    private func reloadWorkspace() {
        model.reload()
        syncSurfaceModels()
        syncTodayModel()
        attachmentsModel.reload()
    }

    /// Shows changes that arrived from other devices without leaving the current view.
    private func refreshAfterSync() {
        reloadWorkspace()
    }

    /// The workspace appears once it is known which one to show, so the local one does
    /// not flash up before the Apple one replaces it.
    private var isWorkspaceReady: Bool {
        WorkspaceLaunchReadiness.isReady(
            selection: composition.controller.selection,
            hasStoredAppleSession: hasStoredAppleSessionAtLaunch,
            firstCheckSettled: composition.controller.hasSettledFirstCheck,
            waitExpired: launchWaitExpired
        )
    }

    private func syncTodayModel() {
        todayModel.sync(workspaceEpoch: model.workspaceEpoch)
    }

    /// Only the frontmost window shows the destination, once its workspace is on screen.
    private func applyPendingDestination() {
        // A running backup or profile step keeps the settings open; the destination waits.
        guard isWorkspaceReady, appearsActive, settingsSession.holdsThePage == false,
              let destination = navigator.takePending() else { return }
        if showProfile {
            settingsClosedForDestination = true
            showProfile = false
        }
        reloadWorkspace()
        switch destination {
        case .today:
            model.selectRootDestination(.today)
        case let .task(id):
            model.openTask(id: id)
        case let .project(id):
            // A project that is gone opens Today; only a shown project switches to its board.
            model.selectRootDestination(.project(id))
            if model.rootDestination == .project(id) {
                model.selectProjectSurface(.board)
            }
        case let .note(id):
            if model.openNote(id: id) {
                syncNotesModel()
                notesModel.selectNote(id: id)
            }
        }
        if prefersSplitNavigation == false {
            compactNavigation.show(model.rootDestination)
        }
    }

    private func openTodayEvent(_ eventID: UUID) {
        todayModel.beginEdit(eventID: eventID)
        if todayModel.editor.isEditing {
            showsTodayEventEditor = true
        }
    }

    private func openProjectFromToday(_ projectID: UUID) {
        model.selectRootDestination(.project(projectID))
        model.selectProjectSurface(.board)
        if prefersSplitNavigation == false {
            compactNavigation.show(.project(projectID))
        }
    }

    private func syncSurfaceModels() {
        syncNotesModel()
        syncCalendarModel()
    }

    private func syncNotesModel() {
        notesModel.sync(
            projectID: model.selectedProjectID,
            workspaceEpoch: model.workspaceEpoch
        )
    }

    private func syncCalendarModel() {
        calendarModel.sync(
            projectID: model.selectedProjectID,
            workspaceEpoch: model.workspaceEpoch
        )
    }

    private func beginCreateEvent() {
        calendarModel.beginCreate()
        if calendarModel.editor.isEditing {
            showsEventEditor = true
        }
    }

    private func openEvent(_ eventID: UUID) {
        guard calendarModel.canMutate else { return }
        calendarModel.beginEdit(eventID: eventID)
        if calendarModel.editor.isEditing {
            showsEventEditor = true
        }
    }

    private func requestDeleteEvent(_ eventID: UUID) {
        listEventPendingDeletion = calendarModel.events.first(where: { $0.id == eventID })
    }

    private func openNote(_ note: NoteValue) {
        notesModel.selectNote(id: note.id)
    }

    private func beginCreateNote() {
        notesModel.beginCreate()
    }

    private var prefersSplitNavigation: Bool {
        #if os(macOS)
        true
        #else
        horizontalSizeClass != .compact
        #endif
    }

    private var chromeActions: BoardChromeActions {
        BoardChromeActions(
            createProject: { model.presentsCreateProject = true },
            createTask: { model.presentsCreateTask = true },
            createColumn: { model.presentsCreateColumn = true },
            createNote: beginCreateNote,
            createEvent: beginCreateEvent,
            reload: { reloadWorkspace() }
        )
    }

    /// What the actions menu offers for `destination`: tasks and columns on a board, notes
    /// and events in their surfaces, projects everywhere.
    private func chromeAvailability(for destination: BoardRootDestination?) -> BoardChromeAvailability {
        let showsProject = destination?.projectID != nil
        return BoardChromeAvailability(
            canMutate: model.canMutate,
            canCreateTask: showsProject && model.projectSurface == .board && model.board != nil && model.columns.isEmpty == false,
            canCreateColumn: showsProject && model.projectSurface == .board && model.board != nil,
            canCreateNote: showsProject && model.projectSurface == .notes && notesModel.canMutate,
            canCreateEvent: showsProject && model.projectSurface == .calendar && calendarModel.canMutate
        )
    }

    private var splitNavigation: some View {
        @Bindable var model = model
        return splitView(model: model)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { splitWidth = $0 }
            #if os(macOS)
            // The window, toolbar included, lies on paper like sidebar and board (user decision of
            // 30.09.2026): the toolbar draws no surface of its own over the paper window.
            .containerBackground(Color.boardifyPaper, for: .window)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            #endif
    }

    private func splitView(model: BoardWorkspaceModel) -> some View {
        @Bindable var model = model
        return NavigationSplitView {
            ProjectSidebar(
                projects: model.projects,
                selection: $model.rootDestinationBinding,
                canMutate: model.canMutate,
                loadFailed: model.loadState == .failed,
                usesNavigationLinks: false,
                overdueCount: todayModel.sections.overdue.count,
                openTaskCount: model.openTaskCount(forProject:),
                onReload: { reloadWorkspace() },
                onCreateProject: { model.presentsCreateProject = true },
                onRenameProject: { projectBeingRenamed = model.editRequest(for: $0) },
                onDeleteProject: { projectPendingDeletion = model.editRequest(for: $0) },
                onMoveProjects: { model.moveProjects(fromOffsets: $0, toOffset: $1) },
                onShiftProject: { model.shiftProject(id: $0, direction: $1) }
            )
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SidebarProfileFooter(model: sidebarProfile) {
                    #if os(macOS)
                    openSettings()
                    #else
                    showProfile = true
                    #endif
                }
            }
            .sidebarColumnWidth()
            .workspacePullToRefresh(reloadWorkspace) { model.loadState == .ready }
            // The sidebar holds Today and the projects, so it carries the app's name.
            .navigationTitle(BuildInfo.productName)
        } detail: {
            destinationContent(for: model.rootDestination)
                .workspacePullToRefresh(reloadWorkspace) { model.loadState == .ready }
                #if os(iOS)
                // Split detail already has a top bar; large titles leave an empty band above the content.
                .navigationBarTitleDisplayMode(.inline)
                #endif
                // The actions stay with the content, so they remain when the sidebar is hidden:
                // in portrait on iPad and on an unfolded iPhone, or when it is closed on the Mac.
                .boardChrome(chromeAvailability(for: model.rootDestination), actions: chromeActions)
                #if os(macOS)
                // Paper reaches under the see-through toolbar, without the light edge effect
                // macOS draws there.
                .background(Color.boardifyPaper.ignoresSafeArea())
                .scrollEdgeEffectHidden(true, for: .top)
                #endif
                // An open task sits in the inspector next to the board (Design.md); where the
                // window is too narrow for it, the system shows the inspector over the board.
                .modifier(TaskInspectorModifier(model: model, splitWidth: splitWidth) { taskInspector })
        }
    }

    @ViewBuilder
    private var taskInspector: some View {
        if let task = model.taskBeingEdited {
            NavigationStack {
                taskDetail(task)
                    #if os(macOS)
                    // Paper reaches under the toolbar above the inspector as well.
                    .background(Color.boardifyPaper.ignoresSafeArea())
                    .scrollEdgeEffectHidden(true, for: .top)
                    #endif
            }
            // Another task gets fresh drafts; the one it replaces saves its own on the way out.
            .id(task.id)
        }
    }

    private func taskDetail(_ task: WorkspaceTaskValue) -> some View {
        TaskDetailView(
            task: task,
            model: model,
            attachments: attachmentsModel,
            isEnabled: model.canMutate
        )
    }

    private var settingsContext: SettingsContext {
        SettingsContext(composition: composition, digest: digest, session: settingsSession)
    }

    private var compactTabs: some View {
        CompactWorkspaceNavigation(
            state: $compactNavigation,
            model: model,
            actions: chromeActions,
            destinationChrome: { chromeAvailability(for: $0) },
            onRenameProject: { projectBeingRenamed = model.editRequest(for: $0) },
            onDeleteProject: { projectPendingDeletion = model.editRequest(for: $0) },
            onLeaveProfile: { reloadWorkspace() },
            destination: { compactDestination(for: $0) },
            profile: {
                #if os(iOS)
                SettingsStack(context: settingsContext, profile: sidebarProfile)
                #endif
            }
        )
    }

    /// On the iPhone an open task is its own screen on top of its project.
    @ViewBuilder
    private func compactDestination(for destination: BoardRootDestination) -> some View {
        switch destination {
        case .today:
            destinationContent(for: destination)
        case .project:
            destinationContent(for: destination)
                .navigationDestination(item: openTaskID) { _ in
                    if let task = model.taskBeingEdited {
                        taskDetail(task)
                    }
                }
                .navigationDestination(isPresented: isShowingNote) {
                    noteDetail(replacesList: false)
                }
        }
    }

    /// Whether the iPhone shows a note on top of the notes list; going back closes it. The
    /// editor hides the back button, so an unsaved draft leaves only through its own buttons.
    private var isShowingNote: Binding<Bool> {
        Binding(
            get: { notesModel.showsDetail && model.projectSurface == .notes },
            set: { if $0 == false { notesModel.selectNote(id: nil) } }
        )
    }

    private func noteDetail(replacesList: Bool) -> some View {
        NoteDetailView(
            notesModel: notesModel,
            board: model,
            attachments: attachmentsModel,
            showsBackToList: replacesList,
            onDelete: { listNotePendingDeletion = $0 }
        )
    }

    /// The open task's identity for the iPhone stack; going back closes the task.
    private var openTaskID: Binding<UUID?> {
        Binding(
            get: { model.taskBeingEdited?.id },
            set: { if $0 == nil { model.showTask(nil) } }
        )
    }

    @ViewBuilder
    private func destinationContent(for destination: BoardRootDestination?) -> some View {
        @Bindable var model = model
        switch destination {
        case .today:
            TodaySurfaceView(
                todayModel: todayModel,
                hasProjects: model.hasNoProjects == false,
                onCreateProject: { model.presentsCreateProject = true },
                onOpenProject: openProjectFromToday,
                onOpenEvent: openTodayEvent
            )
        case .project:
            ProjectSurfaceHost(
                model: model,
                notesModel: notesModel,
                calendarModel: calendarModel,
                surface: $model.projectSurfaceBinding,
                onCreateProject: { model.presentsCreateProject = true },
                onCreateTask: { columnID in
                    createTaskColumnID = columnID
                    model.presentsCreateTask = true
                },
                onCreateColumn: { model.presentsCreateColumn = true },
                onDeleteTask: { taskPendingDeletion = $0 },
                onBootstrapColumns: {
                    model.bootstrapDefaultColumns(titles: BoardCopy.defaultColumnTitles)
                },
                onOpenTask: { model.showTask($0.id) },
                onCreateNote: beginCreateNote,
                onOpenNote: openNote,
                onDeleteNote: { listNotePendingDeletion = $0 },
                onCreateEvent: beginCreateEvent,
                onOpenEvent: openEvent,
                onDeleteEvent: requestDeleteEvent,
                showsNoteDetailBeside: prefersSplitNavigation,
                noteDetail: { noteDetail(replacesList: $0) }
            )
        case nil:
            BoardStatusContent(
                title: "Kein Projekt ausgewählt",
                detail: "Wähle Heute oder ein Projekt in der Liste.",
                actionTitle: nil,
                action: nil
            )
        }
    }
}

extension EnvironmentValues {
    /// The window shows Boardify in its wide layout, with the sidebar: an iPad, an unfolded
    /// iPhone Duo. There another app fits beside it, so files can be dragged over. Asked of
    /// the window as a whole: a task shown in the narrow inspector still belongs to a wide one.
    @Entry var boardifyShowsWideLayout = false
}

extension FocusedValues {
    @Entry var boardWorkspaceModel: BoardWorkspaceModel?
    @Entry var boardFocusedTaskID: UUID?
    @Entry var boardFocusedColumnID: UUID?
}

struct BoardCommands: Commands {
    @FocusedValue(\.boardWorkspaceModel) private var model: BoardWorkspaceModel?
    @FocusedValue(\.boardFocusedTaskID) private var focusedTaskID: UUID?
    @FocusedValue(\.boardFocusedColumnID) private var focusedColumnID: UUID?

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Projekt anlegen") {
                model?.presentsCreateProject = true
            }
            .keyboardShortcut("n", modifiers: [.command])
            .disabled(model?.canMutate != true)

            Button("Aufgabe anlegen") {
                model?.presentsCreateTask = true
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(model?.canMutate != true || model?.columns.isEmpty != false)

            Button("Spalte anlegen") {
                model?.presentsCreateColumn = true
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(model?.canMutate != true || model?.board == nil)
        }

        CommandMenu("Gehe zu") {
            Button("Heute") {
                model?.selectRootDestination(.today)
            }
            .keyboardShortcut("1", modifiers: [.command])

            Button("Board") {
                model?.selectProjectSurface(.board)
            }
            .keyboardShortcut("2", modifiers: [.command])

            Button("Notizen") {
                model?.selectProjectSurface(.notes)
            }
            .keyboardShortcut("3", modifiers: [.command])

            Button("Kalender") {
                model?.selectProjectSurface(.calendar)
            }
            .keyboardShortcut("4", modifiers: [.command])
        }

        CommandMenu("Board") {
            Button("Aktualisieren") {
                model?.reload()
            }
            .keyboardShortcut("r", modifiers: [.command])

            Divider()

            Button("Aufgabe als erledigt markieren") {
                if let focusedTaskID {
                    model?.setTaskCompleted(id: focusedTaskID, isCompleted: true)
                }
            }
            .keyboardShortcut(KeyEquivalent("."), modifiers: [.command])
            .disabled(model?.canMutate != true || focusedTaskID == nil)

            Button("Aufgabe als offen markieren") {
                if let focusedTaskID {
                    model?.setTaskCompleted(id: focusedTaskID, isCompleted: false)
                }
            }
            .disabled(model?.canMutate != true || focusedTaskID == nil)

            // iPadOS rebuilds this command menu when the software keyboard
            // appears. A ForEach submenu there aborts in UIMenuBuilder.
            #if os(macOS)
            Menu("In Spalte verschieben") {
                ForEach(model?.columns ?? []) { column in
                    Button(column.column.title) {
                        if let focusedTaskID {
                            model?.moveTaskToColumn(id: focusedTaskID, columnID: column.id)
                        }
                    }
                    .disabled(column.id == focusedTaskColumnID)
                }
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
            .disabled(canMoveFocusedTask == false)
            #endif

            Divider()

            Button("Spalte nach links") {
                if let focusedColumnID {
                    model?.shiftColumn(id: focusedColumnID, direction: .left)
                }
            }
            .keyboardShortcut("[", modifiers: [.command])
            .disabled(canShiftFocusedColumn(direction: .left) == false)

            Button("Spalte nach rechts") {
                if let focusedColumnID {
                    model?.shiftColumn(id: focusedColumnID, direction: .right)
                }
            }
            .keyboardShortcut("]", modifiers: [.command])
            .disabled(canShiftFocusedColumn(direction: .right) == false)

            Button("Spalte bearbeiten") {
                if let focusedColumnID {
                    model?.columnBeingEdited = model?.columns.first(where: { $0.id == focusedColumnID })?.column
                }
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
            .disabled(model?.canMutate != true || focusedColumnID == nil)

            Divider()

            Menu("Projekt") {
                Button("Nach oben") {
                    if let selectedProjectID = selectedProjectIDForReorder {
                        model?.shiftProject(id: selectedProjectID, direction: .up)
                    }
                }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(canShiftSelectedProject(direction: .up) == false)

                Button("Nach unten") {
                    if let selectedProjectID = selectedProjectIDForReorder {
                        model?.shiftProject(id: selectedProjectID, direction: .down)
                    }
                }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(canShiftSelectedProject(direction: .down) == false)
            }
            .disabled(selectedProjectIDForReorder == nil || model?.canMutate != true)
        }
    }

    private var selectedProjectIDForReorder: UUID? {
        guard case .project(let id) = model?.rootDestination else { return nil }
        return id
    }

    private func canShiftSelectedProject(direction: BoardProjectShiftDirection) -> Bool {
        guard let selectedProjectID = selectedProjectIDForReorder else { return false }
        return model?.canShiftProject(id: selectedProjectID, direction: direction) == true
    }

    #if os(macOS)
    private var focusedTaskColumnID: UUID? {
        guard let focusedTaskID else { return nil }
        return model?.board?.tasks.first(where: { $0.id == focusedTaskID })?.columnID
    }

    private var canMoveFocusedTask: Bool {
        guard model?.canMutate == true, focusedTaskID != nil else { return false }
        let destinations = (model?.columns ?? []).filter { $0.id != focusedTaskColumnID }
        return destinations.isEmpty == false
    }
    #endif

    private func canShiftFocusedColumn(direction: BoardColumnShiftDirection) -> Bool {
        guard model?.canMutate == true, let focusedColumnID else { return false }
        return BoardColumnMovePlanner.plannedShift(
            columnID: focusedColumnID,
            direction: direction,
            columns: (model?.columns ?? []).map(\.column)
        ) != nil
    }
}

#if DEBUG
extension M2AppleProfileLiveComposition {
    /// The first task with this title in any project, to open it for design review.
    func sampleTaskID(titled title: String) -> UUID? {
        let board = profileSession.repositories.board
        let projects = (try? board.fetchProjects()) ?? []
        return projects.lazy.compactMap { project in
            try? board.fetchBoard(projectID: project.id)?.tasks.first { $0.title == title }?.id
        }.first
    }
}

/// Built once: the sample stores must outlive every redraw of the preview.
@MainActor private let previewComposition = try? M2AppleProfileLiveComposition.makePreview()

/// The whole app on the sample workspace, for design review of every surface.
@MainActor
private func previewApp(
    tab: CompactNavigationTab = .today,
    project: String? = nil,
    task: String? = nil,
    surface: BoardProjectSurface = .board
) -> some View {
    Group {
        if let previewComposition {
            BoardRootView(
                composition: previewComposition,
                navigator: IntegrationNavigator(resolveScope: { nil }),
                digest: nil,
                initialCompactTab: tab,
                initialProjectID: project.flatMap { title in
                    try? previewComposition.profileSession.repositories.board.fetchProjects().first { $0.title == title }?.id
                },
                initialTaskID: task.flatMap { previewComposition.sampleTaskID(titled: $0) },
                initialSurface: surface
            )
        }
    }
    #if os(macOS)
    .frame(width: 1240, height: 760)
    #endif
}

#Preview("App – Beispieldaten") {
    previewApp()
}

#Preview("App – Projekte") {
    previewApp(tab: .projects)
}

#Preview("App – Profil") {
    previewApp(tab: .profile)
}

#Preview("App – Board") {
    previewApp(project: "Starboard Launch")
}

#Preview("App – Board, dunkel") {
    previewApp(project: "Starboard Launch")
        .preferredColorScheme(.dark)
}

#Preview("App – Aufgabe") {
    previewApp(task: "App-Store-Screenshots finalisieren")
}

#Preview("App – Aufgabe, dunkel") {
    previewApp(task: "App-Store-Screenshots finalisieren")
        .preferredColorScheme(.dark)
}

#Preview("Einstellungen – Profil") {
    if let previewComposition {
        ProfileHomeView(composition: previewComposition, session: SettingsSession(composition: previewComposition))
            .frame(width: 600, height: 760)
    }
}

#Preview("Einstellungen – Profil, dunkel") {
    if let previewComposition {
        ProfileHomeView(composition: previewComposition, session: SettingsSession(composition: previewComposition))
            .frame(width: 600, height: 760)
            .preferredColorScheme(.dark)
    }
}

#Preview("App – Kalender") {
    previewApp(project: "Website Relaunch", surface: .calendar)
}

#Preview("App – Kalender, dunkel") {
    previewApp(project: "Website Relaunch", surface: .calendar)
        .preferredColorScheme(.dark)
}

#Preview("App – Beispieldaten, dunkel") {
    previewApp()
        .preferredColorScheme(.dark)
}
#endif
