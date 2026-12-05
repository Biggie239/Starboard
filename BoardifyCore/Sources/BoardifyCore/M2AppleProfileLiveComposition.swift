import CoreData
import Foundation
import SwiftData

public enum ProfileEditError: Error, Equatable, Sendable {
    case appleProfileNotReady
    case appleWorkspaceNotActive
    case transferInProgress
    case operationInProgress
    case emptyDisplayName
    case localProfileMissing
    case multipleLocalProfiles(count: Int)
    case appleWorkspaceMissing
    case invalidProfileImage
    case updateOutcomeUnknown
    case gateway(CanonicalAppleWorkspaceGatewayError)
    case integrity(CanonicalAppleWorkspaceRecordCodecError)
    case other
}

public enum ActiveProfileSummaryError: Error, Equatable, Sendable {
    /// The workspace changed while its profile was loading; the answer belongs to the old one.
    case workspaceChanged
}

/// Production assembly for M2 identity, store switching, logout, profile surface,
/// Apple-workspace creation, and first-transfer decisions.
@MainActor
public final class M2AppleProfileLiveComposition {
    public let sessionStore: any AppleSessionStoring
    public let profileSession: ProfileSession
    public let appleProfileSession: ProductionAppleProfileSession
    public let canonicalWorkspaceStore: CanonicalAppleWorkspaceStore
    public let todaySnapshotStore: TodaySnapshotStore
    /// What this device last put into Spotlight.
    public let spotlightManifestStore: SpotlightManifestStore
    public let identitySource: LiveIdentityGateSource
    public let cacheCleaner: ScopedCloudStoreCacheCleaner
    public let logoutCoordinator: AppleLogoutCoordinator
    public let controller: AppleProfileIdentityController
    /// Whether Spotlight, the daily digest, Siri and the widget may use this workspace. Only the
    /// sample workspace of Debug builds says no, so it never reaches the real system services.
    public let integratesWithSystem: Bool
    /// The project the main window shows, shared with Siri and the widget in the app group.
    public let projectSelectionStore: any BoardProjectSelectionStoring
    /// The project the last quick capture went to.
    let taskCaptureProjectMemory: any TaskCaptureProjectMemory

    /// Keeps the Today widget's snapshot in step with the workspace the integrations may use.
    public private(set) lazy var todaySnapshotPublisher = TodaySnapshotPublisher(
        session: profileSession,
        gate: makeIntegrationGate(),
        store: todaySnapshotStore
    )

    /// Completes tasks checked off in the Today widget, in the workspace the widget showed.
    public private(set) lazy var todayTaskCompletionService = TodayTaskCompletionService(
        session: profileSession,
        gate: makeIntegrationGate(),
        publisher: todaySnapshotPublisher
    )

    /// Siri, Shortcuts and the menu bar add tasks by one rule.
    public private(set) lazy var taskCaptureService = TaskCaptureService(
        session: profileSession,
        projectMemory: taskCaptureProjectMemory,
        windowSelection: projectSelectionStore
    )

    /// What Siri and Shortcuts may list and look up.
    public private(set) lazy var integrationCatalog = IntegrationCatalog(
        session: profileSession,
        gate: makeIntegrationGate()
    )

    /// The quick capture of the Mac menu bar; it adds like Siri.
    public func makeQuickCaptureModel() -> QuickCaptureModel {
        QuickCaptureModel(catalog: integrationCatalog, capture: taskCaptureService, commands: integrationCommands)
    }

    /// Plans this device's daily digest; the app brings the notification side.
    public func makeDailyDigestScheduler(
        settings: any DailyDigestSettingsStoring,
        center: any DailyDigestNotificationCenter
    ) -> DailyDigestScheduler {
        DailyDigestScheduler(session: profileSession, gate: makeIntegrationGate(), settings: settings, center: center)
    }

    /// Keeps Spotlight in step with the workspace; the app brings the CoreSpotlight side.
    public func makeSpotlightCoordinator(indexer: any SpotlightIndexing) -> SpotlightIndexCoordinator {
        SpotlightIndexCoordinator(catalog: integrationCatalog, indexer: indexer, store: spotlightManifestStore)
    }

    /// The actions Siri and Shortcuts run.
    public private(set) lazy var integrationCommands = IntegrationCommands(
        session: profileSession,
        gate: makeIntegrationGate(),
        capture: taskCaptureService,
        completion: todayTaskCompletionService
    )

    private let containerProvider: (WorkspaceStoreKind) throws -> ModelContainer
    private let transferClaimStore: (any WorkspaceTransferClaimStoring)?
    private let cloudOccupancyChecker: (any WorkspaceCloudOccupancyChecking)?
    private var cloudImportObserver: (any NSObjectProtocol)?
    private var surfaceOperationInFlight = false
    private var localCopyLeaseHeld = false
    private let detachedCloudContainerProvider: () throws -> ModelContainer
    private var deletedCopyExportFolder: URL?

    public convenience init(
        rootDirectory: URL,
        todaySnapshotStore: TodaySnapshotStore,
        additionalAppleArtifactCleaners: [any AppleWorkspaceArtifactCleaning] = [],
        sessionStore: any AppleSessionStoring = KeychainAppleSessionStore(),
        credentialChecker: any AppleCredentialStateChecking = ASAuthorizationAppleIDCredentialChecker(),
        iCloudChecker: any CloudAccountStatusChecking = CKAccountStatusProvider(),
        notifier: AccountChangeNotifying = CloudKitAccountChangeNotifier(),
        fileManager: FileManager = .default
    ) throws {
        try self.init(
            rootDirectory: rootDirectory,
            todaySnapshotStore: todaySnapshotStore,
            sessionStore: sessionStore,
            credentialChecker: credentialChecker,
            iCloudChecker: iCloudChecker,
            notifier: notifier,
            fileManager: fileManager,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(),
            profileSessionProvider: nil,
            appleArtifactCleaners: [AppleScopedPreferenceCleaner.live()] + additionalAppleArtifactCleaners,
            signOutScope: AppleSignOutScope(
                cleaners: [AppleSafetyBackupCleaner()],
                marker: UserDefaultsLogoutCleanupMarker.signOutScope()
            ),
            logoutCleanupMarker: UserDefaultsLogoutCleanupMarker()
        )
    }

    init(
        rootDirectory: URL,
        todaySnapshotStore: TodaySnapshotStore,
        sessionStore: any AppleSessionStoring = KeychainAppleSessionStore(),
        credentialChecker: any AppleCredentialStateChecking = ASAuthorizationAppleIDCredentialChecker(),
        iCloudChecker: any CloudAccountStatusChecking = CKAccountStatusProvider(),
        notifier: AccountChangeNotifying = CloudKitAccountChangeNotifier(),
        fileManager: FileManager = .default,
        canonicalWorkspaceStore: CanonicalAppleWorkspaceStore,
        profileSessionProvider: ((WorkspaceStoreKind) throws -> ModelContainer)?,
        transferClaimStore: (any WorkspaceTransferClaimStoring)? = nil,
        cloudOccupancyChecker: (any WorkspaceCloudOccupancyChecking)? = nil,
        workspaceContent: (any AppleWorkspaceContentDeleting)? = nil,
        appleArtifactCleaners: [any AppleWorkspaceArtifactCleaning] = [],
        signOutScope: AppleSignOutScope? = nil,
        logoutCleanupMarker: (any LogoutCleanupMarking)? = nil,
        integratesWithSystem: Bool = true,
        projectSelectionStore: (any BoardProjectSelectionStoring)? = nil,
        taskCaptureProjectMemory: (any TaskCaptureProjectMemory)? = nil
    ) throws {
        let locations = WorkspaceStoreLocations(rootDirectory: rootDirectory)
        let factory = WorkspaceStoreFactory(locations: locations)
        let containerProvider = profileSessionProvider ?? { kind in
            try factory.makePersistentContainer(kind: kind)
        }
        let profileSession = try ProfileSession(
            provider: containerProvider,
            cloudStoreBinding: FileCloudStoreBinding(storeURL: locations.url(for: .cloud))
        )

        // Every cloud workspace confirmed with CloudKit, from the identity check or the
        // profile surface, is remembered for a start without a connection (B-005).
        let openedWorkspace = SessionOpenedWorkspaceMemory(sessionStore: sessionStore)
        profileSession.onConfirmedCloudWorkspace = { openedWorkspace.remember($0) }
        let appleProfileSession = ProductionAppleProfileSession(
            profileSession: profileSession,
            canonicalWorkspaceStore: canonicalWorkspaceStore,
            openedWorkspace: openedWorkspace
        )
        let identitySource = LiveIdentityGateSource(
            sessionStore: sessionStore,
            credentialChecker: credentialChecker,
            iCloudChecker: iCloudChecker
        )
        let cacheCleaner = ScopedCloudStoreCacheCleaner(
            rootDirectory: rootDirectory,
            cloudStoreFileName: "Cloud.store",
            fileManager: fileManager
        )
        let spotlightManifestStore = SpotlightManifestStore(
            fileURL: rootDirectory.appendingPathComponent("SpotlightIndex-v1.json", isDirectory: false)
        )
        let artifactCleaners: [any AppleWorkspaceArtifactCleaning] = [todaySnapshotStore, spotlightManifestStore] + appleArtifactCleaners
        let logoutCoordinator = AppleLogoutCoordinator(
            closeAppleWorkspace: { try appleProfileSession.closeAppleWorkspace() },
            sessionStore: sessionStore,
            cacheCleaner: cacheCleaner,
            artifactCleaners: artifactCleaners,
            signOutScope: signOutScope,
            cleanupMarker: logoutCleanupMarker
        )
        // Before the identity check can open the Apple workspace again: only the local
        // store is open, so an unfinished sign-out can finish its cleanup safely.
        let cleanupStillPending = logoutCoordinator.resumePendingCleanup(
            hasStoredAppleSession: WorkspaceLaunchReadiness.hasStoredAppleSession(in: sessionStore)
        )

        self.containerProvider = containerProvider
        // A provider of its own, as in tests, has no store file to open beside iCloud.
        self.detachedCloudContainerProvider = if let profileSessionProvider {
            { try profileSessionProvider(.cloud) }
        } else {
            { try factory.makeDetachedCloudContainer() }
        }
        self.transferClaimStore = transferClaimStore
        self.cloudOccupancyChecker = cloudOccupancyChecker
        self.sessionStore = sessionStore
        self.profileSession = profileSession
        self.appleProfileSession = appleProfileSession
        self.canonicalWorkspaceStore = canonicalWorkspaceStore
        self.todaySnapshotStore = todaySnapshotStore
        self.spotlightManifestStore = spotlightManifestStore
        self.identitySource = identitySource
        self.cacheCleaner = cacheCleaner
        self.logoutCoordinator = logoutCoordinator
        self.integratesWithSystem = integratesWithSystem
        self.projectSelectionStore = projectSelectionStore ?? AppGroupBoardProjectSelectionStore()
        self.taskCaptureProjectMemory = taskCaptureProjectMemory ?? UserDefaultsTaskCaptureProjectMemory()
        self.controller = AppleProfileIdentityController(
            source: identitySource,
            profileSession: appleProfileSession,
            logoutCoordinator: logoutCoordinator,
            dataDeleter: AppleCloudDataDeleter(
                canonicalWorkspaceStore: canonicalWorkspaceStore,
                content: workspaceContent ?? CloudKitAppleWorkspaceContent(),
                closeAppleWorkspace: { try appleProfileSession.closeAppleWorkspace() }
            ),
            invalidSessionCleaner: { try sessionStore.removeSession() },
            notifier: notifier
        )
        if cleanupStillPending {
            // The marker stays set, so every launch tries again; the surface offers it now.
            controller.reportUnfinishedCleanup()
        }
        // A cloud store refused by the profile surface asks for the same confirmed reload.
        profileSession.onRefusedCloudStore = { [weak controller] in
            controller?.reportRefusedCloudStore()
        }
        cloudImportObserver = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { [profileSession, weak controller] notification in
            guard WorkspaceSyncEvents.isFinishedImport(notification) else { return }
            MainActor.assumeIsolated {
                profileSession.reportFinishedCloudImport()
                // Sync itself never reports that the Apple data was deleted on another device.
                controller?.checkForWorkspaceDeletedElsewhere(afterSync: true)
            }
        }
    }

    isolated deinit {
        if let cloudImportObserver {
            NotificationCenter.default.removeObserver(cloudImportObserver)
        }
    }

    /// `additionalAppleArtifactCleaners` are the app's own, for example for notifications.
    public static func makeLive(
        additionalAppleArtifactCleaners: [any AppleWorkspaceArtifactCleaning] = []
    ) throws -> M2AppleProfileLiveComposition {
        let rootDirectory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("Boardify/M2", isDirectory: true)
        return try M2AppleProfileLiveComposition(
            rootDirectory: rootDirectory,
            todaySnapshotStore: TodaySnapshotStore.shared(),
            additionalAppleArtifactCleaners: additionalAppleArtifactCleaners
        )
    }

    public func completeSignIn(userIdentifier: String) throws {
        try AppleSignInSessionHandler(sessionStore: sessionStore).completeSignIn(
            userIdentifier: userIdentifier
        )
        // Before the Apple profile opens again: an earlier sign-out that is still open must not
        // remove anything of the new session later.
        logoutCoordinator.dropPendingCleanup()
        controller.selectAppleProfile()
    }

    public func loadActiveProfile() async throws -> ActiveWorkspaceProfile {
        switch profileSession.activeKind {
        case .local:
            return try profileSession.repositories.loadActiveLocalProfile()
        case .cloud:
            guard let apple = try await canonicalWorkspaceStore.fetchExistingWorkspace() else {
                throw ActiveWorkspaceProfileError.appleWorkspaceMissing
            }
            applyBoardMutationAvailability(from: apple)
            return ActiveWorkspaceProfile(
                kind: .apple,
                id: apple.id,
                name: .custom(apple.displayName),
                imageData: apple.imageData
            )
        }
    }

    /// Name, picture and kind of the active workspace for places that only show it, such as the
    /// sidebar. Unlike `loadActiveProfile()` it changes nothing: the board's write availability
    /// stays as it is. An Apple answer that arrives after the workspace changed throws
    /// `ActiveProfileSummaryError.workspaceChanged`.
    public func loadActiveProfileSummary() async throws -> ActiveWorkspaceProfile {
        switch profileSession.activeKind {
        case .local:
            return try profileSession.repositories.loadActiveLocalProfile()
        case .cloud:
            let scope = profileSession.activeScope
            guard let apple = try await canonicalWorkspaceStore.fetchExistingWorkspace() else {
                throw ActiveWorkspaceProfileError.appleWorkspaceMissing
            }
            guard profileSession.activeKind == .cloud,
                  profileSession.activeScope == scope,
                  scope.map({ $0.workspaceID == apple.id }) ?? true
            else {
                throw ActiveProfileSummaryError.workspaceChanged
            }
            return ActiveWorkspaceProfile(
                kind: .apple,
                id: apple.id,
                name: .custom(apple.displayName),
                imageData: apple.imageData
            )
        }
    }

    @discardableResult
    public func updateActiveProfile(
        displayName: String,
        imageData: Data?
    ) async throws -> ActiveWorkspaceProfile {
        try beginSurfaceOperationForProfileEdit()
        defer { surfaceOperationInFlight = false }

        switch profileSession.activeKind {
        case .local:
            do {
                let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    let current = try profileSession.repositories.loadActiveLocalProfile()
                    guard case .systemDefaultLocal = current.name else {
                        throw ProfileEditError.emptyDisplayName
                    }
                    _ = try profileSession.repositories
                        .updateActiveLocalProfileImageKeepingSystemDefaultDisplayName(
                            imageData: imageData
                        )
                } else {
                    _ = try profileSession.repositories.updateActiveLocalProfile(
                        displayName: trimmed,
                        imageData: imageData
                    )
                }
            } catch let error as LocalProfileUpdateError {
                throw mapLocalProfileUpdateError(error)
            } catch is ProfileImageProcessor.Error {
                throw ProfileEditError.invalidProfileImage
            }
            return try await loadActiveProfile()
        case .cloud:
            try requireAppleReadyForProfileEdit()
            guard let apple = try await canonicalWorkspaceStore.fetchExistingWorkspace() else {
                throw ProfileEditError.appleWorkspaceMissing
            }
            if apple.transferStatus == .copyingLocalWorkspace {
                throw ProfileEditError.transferInProgress
            }
            do {
                _ = try await canonicalWorkspaceStore.updateWorkspaceProfile(
                    displayName: displayName,
                    imageData: imageData,
                    forProfileID: apple.id
                )
            } catch let error as CanonicalAppleWorkspaceStoreError {
                throw mapCanonicalStoreError(error)
            }
            return try await loadActiveProfile()
        }
    }

    @discardableResult
    public func resetActiveLocalDisplayNameToSystemDefault() async throws -> ActiveWorkspaceProfile {
        try beginSurfaceOperationForProfileEdit()
        defer { surfaceOperationInFlight = false }

        guard profileSession.activeKind == .local else {
            throw ProfileEditError.other
        }
        do {
            _ = try profileSession.repositories.resetActiveLocalProfileDisplayNameToSystemDefault()
        } catch let error as LocalProfileUpdateError {
            throw mapLocalProfileUpdateError(error)
        }
        return try await loadActiveProfile()
    }

    public func evaluateWorkspaceSurfacePrompt() async throws -> AppleWorkspaceSurfacePrompt {
        try requireAppleReady()
        return try await evaluateWorkspaceSurfacePromptUnlocked()
    }

    @discardableResult
    public func createAppleWorkspace(
        displayName: String
    ) async throws -> AppleWorkspaceSurfacePrompt {
        try beginSurfaceOperation()
        defer { surfaceOperationInFlight = false }

        try requireAppleReady()
        // The new workspace would replace the deletion mark, and the copy on this device
        // could then only be removed, no longer saved.
        guard controller.deletedWorkspaceCopy == nil else {
            throw AppleWorkspaceSurfaceError.deletedWorkspaceCopyPending
        }
        if try await canonicalWorkspaceStore.fetchExistingWorkspace() != nil {
            throw AppleWorkspaceSurfaceError.canonicalWorkspaceAlreadyExists
        }

        _ = try await canonicalWorkspaceStore.createConfirmedWorkspace(
            AppleWorkspaceProfileCreationProposal(displayName: displayName)
        )
        return try await resolveAutomaticTransferIfNeeded()
    }

    /// Deletes the Apple workspace for every device and signs out on this one; the local
    /// profile is not touched. Returns why it stopped, or `nil` once the data in iCloud is gone.
    /// `workspaceID` is what `appleDataDeletionTarget()` named when the user was asked.
    public func deleteAppleData(of workspaceID: UUID) async -> AppleDataDeletionError? {
        do {
            try beginSurfaceOperation()
        } catch {
            return .busy
        }
        defer { surfaceOperationInFlight = false }
        return await controller.deleteAppleData(of: workspaceID)
    }

    /// The Apple workspace a deletion asked for now would delete, read before the user
    /// confirms: the one this device has open or holds a copy of, else the one the server
    /// names. `nil` when there is none or it cannot be read.
    public func appleDataDeletionTarget() async -> UUID? {
        if profileSession.activeKind == .cloud, let workspaceID = profileSession.activeScope?.workspaceID {
            return workspaceID
        }
        if let mark = controller.deletedWorkspaceCopy {
            return mark.workspaceID
        }
        switch try? await canonicalWorkspaceStore.fetchWorkspaceState() {
        case let .active(profile): return profile.id
        case let .deleted(mark): return mark.workspaceID
        case .missing, nil: return nil
        }
    }

    /// Writes what this device still holds of deleted Apple data as a backup into a private
    /// staging file and returns it for the system save dialog. The store is read beside
    /// iCloud, so nothing of it is uploaded again.
    public func prepareDeletedWorkspaceCopyExport(
        appVersion: String,
        now: Date = .now,
        calendar: Calendar = .current
    ) async throws -> URL {
        guard controller.deletedWorkspaceCopy != nil, profileSession.activeKind == .local else {
            throw AppleWorkspaceSurfaceError.deletedWorkspaceCopyMissing
        }
        try beginSurfaceOperation()
        defer { surfaceOperationInFlight = false }
        discardDeletedWorkspaceCopyExport()
        let folder = try AttachmentTemporaryFiles.makePrivateFolder(in: WorkspaceBackupModel.stagingRootDefault)
        deletedCopyExportFolder = folder
        let url = folder.appendingPathComponent(WorkspaceBackupModel.fileName(for: now, calendar: calendar))
        let container = try detachedCloudContainerProvider()
        let metadata = WorkspaceBackupMetadata(appVersion: appVersion, profileKind: .apple, exportedAt: now)
        try await Self.offMainActor {
            _ = try WorkspaceBackupExporter(container: container).export(to: url, metadata: metadata)
        }
        return url
    }

    /// The system save dialog is done, or the copy goes: the staged file is no longer needed.
    public func discardDeletedWorkspaceCopyExport() {
        guard let folder = deletedCopyExportFolder else { return }
        deletedCopyExportFolder = nil
        try? FileManager.default.removeItem(at: folder)
    }

    /// Removes what this device still holds of deleted Apple data.
    @discardableResult
    public func removeDeletedWorkspaceCopy() async -> Bool {
        do {
            try beginSurfaceOperation()
        } catch {
            return false
        }
        defer { surfaceOperationInFlight = false }
        discardDeletedWorkspaceCopyExport()
        return await controller.removeDeletedWorkspaceCopy()
    }

    private nonisolated static func offMainActor<Value: Sendable>(_ work: @Sendable () throws -> Value) async throws -> Value {
        try work()
    }

    @discardableResult
    public func startAppleWorkspaceWithoutCopy() async throws -> AppleWorkspaceProfile {
        try beginSurfaceOperation()
        defer { surfaceOperationInFlight = false }

        try requireAppleReady()
        guard let profile = try await canonicalWorkspaceStore.fetchExistingWorkspace() else {
            throw AppleWorkspaceSurfaceError.canonicalWorkspaceMissing
        }
        return try await startAppleWorkspaceWithoutCopyUnlocked(profileID: profile.id)
    }

    @discardableResult
    public func retryInitialEmptyAppleWorkspace() async throws -> AppleWorkspaceProfile {
        try beginSurfaceOperation()
        defer { surfaceOperationInFlight = false }

        try requireAppleReady()
        let prompt = try await evaluateWorkspaceSurfacePromptUnlocked()
        guard case .retryInitialEmptyWorkspace = prompt else {
            throw AppleWorkspaceSurfaceError.transferNotAvailable
        }
        guard let profile = try await canonicalWorkspaceStore.fetchExistingWorkspace() else {
            throw AppleWorkspaceSurfaceError.canonicalWorkspaceMissing
        }
        return try await startAppleWorkspaceWithoutCopyUnlocked(profileID: profile.id)
    }

    @discardableResult
    public func retryTransferPreflight() async throws -> AppleWorkspaceSurfacePrompt {
        try beginSurfaceOperation()
        defer { surfaceOperationInFlight = false }

        try requireAppleReady()
        // Re-run staged evaluation once cloud may be available again. Never copies or adopts here.
        return try await evaluateWorkspaceSurfacePromptUnlocked()
    }

    @discardableResult
    public func openConfirmedAppleWorkspace() async throws -> AppleWorkspaceProfile {
        try beginSurfaceOperation()
        defer { surfaceOperationInFlight = false }

        try requireAppleReady()
        guard let profile = try await canonicalWorkspaceStore.fetchExistingWorkspace() else {
            throw AppleWorkspaceSurfaceError.canonicalWorkspaceMissing
        }

        switch profile.transferStatus {
        case .startedWithoutCopy:
            _ = try await profileSession.activateCloudWorkspaceWithoutCopy(
                forProfileID: profile.id,
                canonicalWorkspaceStore: canonicalWorkspaceStore
            )
            applyBoardMutationAvailability(from: profile)
            return profile
        case .copiedLocalWorkspace:
            _ = try await profileSession.activateCloudWorkspaceAfterCopy(
                forProfileID: profile.id,
                canonicalWorkspaceStore: canonicalWorkspaceStore
            )
            applyBoardMutationAvailability(from: profile)
            return profile
        case .undecided, .copyingLocalWorkspace:
            throw AppleWorkspaceSurfaceError.transferNotAvailable
        }
    }

    @discardableResult
    public func copyLocalWorkspaceIntoAppleWorkspace() async throws -> WorkspaceTransferCoordinatorResult {
        try beginSurfaceOperation()
        defer { surfaceOperationInFlight = false }

        beginLocalCopyLease()
        var confirmedCopy: AppleWorkspaceProfile?
        do {
            try requireAppleReady()
            guard let profile = try await canonicalWorkspaceStore.fetchExistingWorkspace() else {
                throw AppleWorkspaceSurfaceError.canonicalWorkspaceMissing
            }

            let prompt = try await evaluateWorkspaceSurfacePromptUnlocked()
            switch prompt {
            case .offerFirstTransfer, .resumeCopy:
                break
            case .none, .createWorkspace, .copySourceChanged, .openConfirmedAppleWorkspace,
                 .retryInitialEmptyWorkspace, .retryTransferPreflight:
                throw AppleWorkspaceSurfaceError.transferNotAvailable
            }

            let result = try await makeTransferCoordinator(forProfileID: profile.id)
                .copyLocalWorkspace(forExpectedProfileID: profile.id)
            let completedProfile: AppleWorkspaceProfile = switch result {
            case let .copiedNewLocalWorkspace(profile),
                 let .completedExistingCopy(profile),
                 let .alreadyCompleted(profile):
                profile
            }
            confirmedCopy = completedProfile
            _ = try await profileSession.activateCloudWorkspaceAfterCopy(
                forProfileID: completedProfile.id,
                canonicalWorkspaceStore: canonicalWorkspaceStore
            )
            endLocalCopyLease(applying: completedProfile)
            return result
        } catch {
            let current = try? await canonicalWorkspaceStore.fetchExistingWorkspace()
            endLocalCopyLease(applying: current ?? confirmedCopy)
            throw error
        }
    }

    private func resolveAutomaticTransferIfNeeded() async throws -> AppleWorkspaceSurfacePrompt {
        let evaluation = try await evaluateWorkspaceSurfacePromptDetailed()
        switch evaluation.prompt {
        case .openConfirmedAppleWorkspace, .createWorkspace, .offerFirstTransfer, .resumeCopy,
             .copySourceChanged, .retryTransferPreflight:
            return evaluation.prompt
        case .retryInitialEmptyWorkspace:
            guard evaluation.shouldAutomaticallyStartEmptyWorkspace,
                  let profile = try await canonicalWorkspaceStore.fetchExistingWorkspace()
            else {
                return .retryInitialEmptyWorkspace
            }
            do {
                _ = try await startAppleWorkspaceWithoutCopyUnlocked(profileID: profile.id)
                return .none
            } catch {
                let recovered = try? await evaluateWorkspaceSurfacePromptUnlocked()
                if case .openConfirmedAppleWorkspace = recovered {
                    return .openConfirmedAppleWorkspace
                }
                return .retryInitialEmptyWorkspace
            }
        case .none:
            return .none
        }
    }

    private func startAppleWorkspaceWithoutCopyUnlocked(
        profileID: UUID
    ) async throws -> AppleWorkspaceProfile {
        let adopted = try await canonicalWorkspaceStore.adoptExistingCloudWorkspace(
            forProfileID: profileID
        )
        _ = try await profileSession.activateCloudWorkspaceWithoutCopy(
            forProfileID: adopted.id,
            canonicalWorkspaceStore: canonicalWorkspaceStore
        )
        return adopted
    }

    private func evaluateWorkspaceSurfacePromptUnlocked() async throws -> AppleWorkspaceSurfacePrompt {
        try await evaluateWorkspaceSurfacePromptDetailed().prompt
    }

    private func evaluateWorkspaceSurfacePromptDetailed() async throws -> SurfacePromptEvaluation {
        let appleProfile = try await canonicalWorkspaceStore.fetchExistingWorkspace()
        applyBoardMutationAvailability(from: appleProfile)
        switch AppleWorkspaceSurfacePromptResolver.stage1(
            gateState: controller.state,
            activeKind: profileSession.activeKind,
            appleProfile: appleProfile
        ) {
        case .none:
            return SurfacePromptEvaluation(
                prompt: .none,
                shouldAutomaticallyStartEmptyWorkspace: false
            )
        case .createWorkspace:
            return SurfacePromptEvaluation(
                prompt: .createWorkspace,
                shouldAutomaticallyStartEmptyWorkspace: false
            )
        case .openConfirmedAppleWorkspace:
            return SurfacePromptEvaluation(
                prompt: .openConfirmedAppleWorkspace,
                shouldAutomaticallyStartEmptyWorkspace: false
            )
        case let .needsTransferEvaluation(profile):
            let localSnapshot = try currentLocalSnapshot()
            do {
                let cloudSnapshot = try makeCloudSideRepositories(forProfileID: profile.id)
                    .snapshots.read()
                let prompt = try AppleWorkspaceSurfacePromptResolver.prompt(
                    gateState: controller.state,
                    activeKind: profileSession.activeKind,
                    appleProfile: profile,
                    localSnapshot: localSnapshot,
                    cloudSnapshot: cloudSnapshot
                )
                return SurfacePromptEvaluation(
                    prompt: prompt,
                    shouldAutomaticallyStartEmptyWorkspace: prompt == .retryInitialEmptyWorkspace
                )
            } catch ProfileSessionError.foreignCloudStore {
                // No transfer or start is offered into a store that holds another workspace.
                throw ProfileSessionError.foreignCloudStore
            } catch {
                let localSummary = WorkspaceContentSummary(snapshot: localSnapshot)
                switch profile.transferStatus {
                case .undecided where localSummary.isEmpty:
                    return SurfacePromptEvaluation(
                        prompt: .retryInitialEmptyWorkspace,
                        shouldAutomaticallyStartEmptyWorkspace: false
                    )
                case .undecided, .copyingLocalWorkspace:
                    return SurfacePromptEvaluation(
                        prompt: .retryTransferPreflight(localItemCount: localSummary.totalCount),
                        shouldAutomaticallyStartEmptyWorkspace: false
                    )
                case .startedWithoutCopy, .copiedLocalWorkspace:
                    throw error
                }
            }
        }
    }

    private func requireAppleReady() throws {
        guard controller.state == .appleReady else {
            throw AppleWorkspaceSurfaceError.appleProfileNotReady
        }
    }

    private func requireAppleReadyForProfileEdit() throws {
        guard controller.state == .appleReady else {
            throw ProfileEditError.appleProfileNotReady
        }
    }

    /// A running backup step counts as an operation: no copy, switch or profile edit starts
    /// under a workspace that is being exported or replaced.
    private func beginSurfaceOperation() throws {
        guard surfaceOperationInFlight == false, profileSession.isBackupRunning == false else {
            throw AppleWorkspaceSurfaceError.operationInProgress
        }
        surfaceOperationInFlight = true
    }

    private func beginSurfaceOperationForProfileEdit() throws {
        guard surfaceOperationInFlight == false, profileSession.isBackupRunning == false else {
            throw ProfileEditError.operationInProgress
        }
        surfaceOperationInFlight = true
    }

    private func mapLocalProfileUpdateError(_ error: LocalProfileUpdateError) -> ProfileEditError {
        switch error {
        case .emptyDisplayName:
            .emptyDisplayName
        case .profileMissing:
            .localProfileMissing
        case let .multipleProfiles(count):
            .multipleLocalProfiles(count: count)
        }
    }

    private func mapCanonicalStoreError(_ error: CanonicalAppleWorkspaceStoreError) -> ProfileEditError {
        switch error {
        case .integrity(.missingDisplayName):
            .emptyDisplayName
        case .invalidProfileImage:
            .invalidProfileImage
        case .canonicalWorkspaceMissing:
            .appleWorkspaceMissing
        case .profileMetadataUpdateOutcomeUnknown:
            .updateOutcomeUnknown
        case let .gateway(gatewayError):
            .gateway(gatewayError)
        case let .integrity(integrityError):
            .integrity(integrityError)
        default:
            .other
        }
    }

    private func currentLocalSnapshot() throws -> WorkspaceSnapshot {
        if profileSession.activeKind == .local {
            return try profileSession.repositories.snapshots.read()
        }
        return try makeLocalSideRepositories().snapshots.read()
    }

    private func localRepositoriesForTransfer() throws -> WorkspaceRepositories {
        if profileSession.activeKind == .local {
            return profileSession.repositories
        }
        return try makeLocalSideRepositories()
    }

    private func makeLocalSideRepositories() throws -> WorkspaceRepositories {
        WorkspaceRepositories(
            container: try containerProvider(.local),
            availability: profileSession.boardMutationAvailability
        )
    }

    /// The cloud store opens beside the session only under its binding to the confirmed
    /// workspace, like an activation (B-005).
    private func makeCloudSideRepositories(forProfileID profileID: UUID) throws -> WorkspaceRepositories {
        WorkspaceRepositories(
            container: try profileSession.makeCloudStoreContainer(forConfirmedProfileID: profileID),
            availability: profileSession.boardMutationAvailability
        )
    }

    private func makeTransferCoordinator(forProfileID profileID: UUID) throws -> WorkspaceTransferCoordinator {
        let localRepositories = try localRepositoriesForTransfer()
        let cloudRepositories = try makeCloudSideRepositories(forProfileID: profileID)
        if let transferClaimStore, let cloudOccupancyChecker {
            return WorkspaceTransferCoordinator(
                localRepositories: localRepositories,
                cloudRepositories: cloudRepositories,
                canonicalWorkspaceStore: canonicalWorkspaceStore,
                transferClaimStore: transferClaimStore,
                cloudOccupancyChecker: cloudOccupancyChecker
            )
        }
        return WorkspaceTransferCoordinator(
            localRepositories: localRepositories,
            cloudRepositories: cloudRepositories,
            canonicalWorkspaceStore: canonicalWorkspaceStore
        )
    }

    private func beginLocalCopyLease() {
        localCopyLeaseHeld = true
        profileSession.boardMutationAvailability.current = .transferInProgress
    }

    private func endLocalCopyLease(applying profile: AppleWorkspaceProfile?) {
        localCopyLeaseHeld = false
        applyBoardMutationAvailability(from: profile)
    }

    private func applyBoardMutationAvailability(from profile: AppleWorkspaceProfile?) {
        let copiedButStillLocal =
            profile?.transferStatus == .copiedLocalWorkspace
            && profileSession.activeKind != .cloud
        if localCopyLeaseHeld
            || profile?.transferStatus == .copyingLocalWorkspace
            || copiedButStillLocal {
            profileSession.boardMutationAvailability.current = .transferInProgress
        } else {
            profileSession.boardMutationAvailability.current = .writable
        }
    }
}

private struct SurfacePromptEvaluation: Equatable, Sendable {
    let prompt: AppleWorkspaceSurfacePrompt
    let shouldAutomaticallyStartEmptyWorkspace: Bool
}
