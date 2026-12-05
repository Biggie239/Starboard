import AuthenticationServices
import BoardifyCore
import PhotosUI
import SwiftUI
import WidgetKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The "Profil" page of the settings: the active profile, the two requirements of the Apple
/// profile, sign-in and sign-out. Backup, reminders and the rest are pages of their own.
struct ProfileHomeView: View {
    let composition: M2AppleProfileLiveComposition
    /// Shared with the other pages: signing out waits for a running backup step, and they
    /// wait for a running step of this page.
    let session: SettingsSession
    /// The Mac's settings window scrolls its pages itself and sizes the window by them.
    let scrolls: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .title3) private var profileAvatarSize = 52

    @State private var controller: AppleProfileIdentityController
    @State private var activeProfile: ActiveWorkspaceProfile?
    @State private var profileLoadFailed = false
    /// Finished tries of an action; a repeated failure with the same text is announced again.
    @State private var signInAttempts = 0
    @State private var logoutAttempts = 0
    @State private var reloadAttempts = 0
    @State private var surfacePrompt: AppleWorkspaceSurfacePrompt = .none
    @State private var confirmCloudStoreReload = false
    @State private var confirmSignOutRemovingCloudStore = false
    @State private var confirmSignOutRemovingSafetyBackups = false
    @State private var showProfileEdit = false

    init(composition: M2AppleProfileLiveComposition, session: SettingsSession, scrolls: Bool = true) {
        self.composition = composition
        self.session = session
        self.scrolls = scrolls
        _controller = State(initialValue: composition.controller)
    }

    var body: some View {
        Group {
            if scrolls {
                ScrollView {
                    content
                }
            } else {
                content
            }
        }
            // A restore ends with a result the user must see; the sheet stays until then.
            .interactiveDismissDisabled(backupModel.isWorking)
            .background(Color.boardifyPaper.ignoresSafeArea())
            .tint(.boardifyInk)
            .task {
                controller.refresh()
                await reloadActiveProfile()
                await refreshSurfacePrompt()
            }
            .onChange(of: controller.state) {
                Task {
                    await reloadActiveProfile()
                    await refreshSurfacePrompt()
                }
            }
            .onChange(of: controller.isAppleWorkspaceAccessGranted) {
                Task {
                    await reloadActiveProfile()
                    await refreshSurfacePrompt()
                }
            }
            .onChange(of: controller.deletedWorkspaceCopy) {
                Task {
                    await reloadActiveProfile()
                    await refreshSurfacePrompt()
                }
            }
            .confirmationDialog(
                String(localized: "Apple-Workspace erstellen"),
                isPresented: feedbackBinding(\.confirmCreateWorkspace),
                titleVisibility: .visible
            ) {
                Button(String(localized: "Apple-Workspace erstellen")) {
                    Task { await createAppleWorkspace() }
                }
                Button(String(localized: "Abbrechen"), role: .cancel) {}
            } message: {
                Text(
                    String(
                        localized: "Der Apple-Workspace wird in deinem Geräte-iCloud angelegt. Bestehende lokale Daten bleiben auf diesem Gerät."
                    )
                )
            }
            .confirmationDialog(
                String(localized: "Apple-Daten neu laden?"),
                isPresented: $confirmCloudStoreReload,
                titleVisibility: .visible
            ) {
                Button(String(localized: "Entfernen und neu laden"), role: .destructive) {
                    controller.reloadCloudStore(confirmingLossOfUnsyncedChanges: true)
                    reloadAttempts += 1
                    WidgetCenter.shared.reloadAllTimelines()
                    Task {
                        await reloadActiveProfile()
                        await refreshSurfacePrompt()
                    }
                }
                Button(String(localized: "Abbrechen"), role: .cancel) {}
            } message: {
                Text(
                    String(
                        localized: "Starboard entfernt die Apple-Daten auf diesem Gerät und lädt deinen Apple-Workspace frisch aus iCloud. Änderungen, die noch nicht in iCloud angekommen sind, gehen dabei verloren."
                    )
                )
            }
            .confirmationDialog(
                String(localized: "Apple-Profil abmelden?"),
                isPresented: $confirmSignOutRemovingCloudStore,
                titleVisibility: .visible
            ) {
                Button(String(localized: "Abmelden und entfernen"), role: .destructive) {
                    signOut(confirmingLossOfUnsyncedChanges: true)
                }
                Button(String(localized: "Abbrechen"), role: .cancel) {}
            } message: {
                let cloudStoreWarning = Text(
                    String(
                        localized: "Starboard entfernt beim Abmelden die Apple-Daten auf diesem Gerät. Änderungen, die noch nicht in iCloud angekommen sind, gehen verloren."
                    )
                )
                if WorkspaceSafetyBackups.hasBackups(for: .apple) {
                    // Both warnings in one message; the pattern needs no translation.
                    Text("\(cloudStoreWarning) \(safetyBackupSignOutWarning)")
                } else {
                    cloudStoreWarning
                }
            }
            .confirmationDialog(
                String(localized: "Apple-Profil abmelden?"),
                isPresented: $confirmSignOutRemovingSafetyBackups,
                titleVisibility: .visible
            ) {
                Button(String(localized: "Abmelden und entfernen"), role: .destructive) {
                    signOut(confirmingLossOfUnsyncedChanges: false)
                }
                Button(String(localized: "Abbrechen"), role: .cancel) {}
            } message: {
                safetyBackupSignOutWarning
            }
            .confirmationDialog(
                String(localized: "Lokalen Workspace übernehmen?"),
                isPresented: feedbackBinding(\.confirmFirstTransfer),
                titleVisibility: .visible
            ) {
                Button(String(localized: "Lokalen Workspace kopieren")) {
                    Task { await copyLocalWorkspace() }
                }
                Button(String(localized: "Ohne Übernahme starten")) {
                    Task { await startWithoutCopy() }
                }
                Button(String(localized: "Abbrechen"), role: .cancel) {}
            } message: {
                Text(firstTransferMessage)
            }
            .sheet(isPresented: $showProfileEdit) {
                if let activeProfile {
                    ProfileEditSheet(
                        profile: activeProfile,
                        isLocalProfile: activeProfile.kind == .local,
                        onCancel: { showProfileEdit = false },
                        onSave: { displayName, imageData in
                            try await saveProfileEdit(displayName: displayName, imageData: imageData)
                        },
                        onResetLocalDisplayName: {
                            try await resetLocalDisplayNameToSystemDefault()
                        }
                    )
                }
            }
    }

    // The profile in "Tinte & Signal" (Design.md): flat on paper, the active profile on top, then
    // one section per topic under its label in capitals, rows with hairlines. Only the look
    // lives here; what each state offers is decided by the controller and the prompts below.
    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            activeProfileCard

            ProfileSectionHeader(
                title: Text("APPLE-PROFIL", comment: "Kind of the active profile at the foot of the sidebar, in capitals like every section label.")
            )
            VStack(alignment: .leading, spacing: 0) {
                ProfileRequirementRow(
                    icon: "person.crop.circle",
                    title: String(localized: "Mit Apple anmelden"),
                    detail: appleSessionDetail
                )
                .boardifySheetRow()
                ProfileRequirementRow(
                    icon: "icloud",
                    title: String(localized: "Geräte-iCloud"),
                    detail: iCloudDetail
                )
                .boardifySheetRow()
            }
            .accessibilityElement(children: .contain)

            ProfileNote(gateDetail)
                .padding(.top, 10)

            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = []
            } onCompletion: { result in
                defer { signInAttempts += 1 }
                guard case let .success(authorization) = result,
                      let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                    signInMessage = String(localized: "Die Anmeldung konnte nicht abgeschlossen werden.")
                    return
                }
                do {
                    try composition.completeSignIn(userIdentifier: credential.user)
                    signInMessage = nil
                    controller.refresh()
                } catch {
                    signInMessage = String(
                        localized: "Die Anmeldung konnte nicht sicher gespeichert werden. Bitte erneut versuchen."
                    )
                }
            }
            // Ink on paper in both appearances: black when light, white when dark.
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .id(colorScheme)
            .frame(maxWidth: 420)
            .frame(minHeight: 44)
            .accessibilityLabel(String(localized: "Mit Apple anmelden"))
            .padding(.top, 14)

            VStack(alignment: .leading, spacing: 8) {
                workspaceSurfaceActions

                // A copy of deleted Apple data is saved or removed in its own section below.
                if controller.needsCloudStoreReset, controller.selection == .apple, controller.deletedWorkspaceCopy == nil {
                    ProfileNote(cloudStoreResetMessage, tone: .ink)
                    ProfileActionButton(title: String(localized: "Apple-Daten neu laden")) {
                        confirmCloudStoreReload = true
                    }
                    if controller.cloudStoreReloadFailed {
                        ProfileNote(cloudStoreReloadFailedMessage, tone: .error)
                    }
                }

                if isSurfaceBusy {
                    ProgressView()
                        .accessibilityLabel(String(localized: "Apple-Workspace wird vorbereitet"))
                }

                if let signInMessage {
                    ProfileNote(signInMessage, tone: .ink)
                }
                if let logoutMessage {
                    ProfileNote(logoutMessage, tone: .error)
                }
                if let surfaceMessage {
                    ProfileNote(surfaceMessage, tone: .ink)
                }
                if controller.logoutStatus == .cacheCleanupFailed {
                    ProfileActionButton(title: String(localized: "Bereinigung erneut versuchen")) {
                        controller.retryCacheCleanup()
                        logoutAttempts += 1
                    }
                }
            }
            .padding(.top, 12)
            // These lines appear after an action without the focus moving, so VoiceOver hears them.
            .announcesStatus(signInMessage, attempt: signInAttempts)
            .announcesStatus(logoutMessage, attempt: logoutAttempts)
            .announcesStatus(surfaceMessage)
            .announcesStatus(controller.cloudStoreReloadFailed ? cloudStoreReloadFailedMessage : nil, attempt: reloadAttempts)

            if controller.isAppleProfileLogoutAvailable {
                BoardifyDestructiveButton {
                    // An unverified cloud store may hold changes that never reached iCloud, and
                    // a copy of deleted Apple data exists nowhere else.
                    if controller.needsCloudStoreReset || controller.deletedWorkspaceCopy != nil {
                        confirmSignOutRemovingCloudStore = true
                    } else if WorkspaceSafetyBackups.hasBackups(for: .apple) {
                        // Sign-out removes them; they may be the only copy of an earlier state.
                        confirmSignOutRemovingSafetyBackups = true
                    } else {
                        signOut(confirmingLossOfUnsyncedChanges: false)
                    }
                } label: {
                    Text(String(localized: "Apple-Profil abmelden"))
                }
                // Signing out removes the store a running backup step works on.
                .disabled(backupModel.isWorking)
                .accessibilityLabel(String(localized: "Apple-Profil abmelden"))
            }

            ProfileAppleDataSection(composition: composition, session: session) {
                await reloadActiveProfile()
                await refreshSurfacePrompt()
            }
        }
        .padding(.horizontal, BoardifyMetrics.pageMargin)
        .padding(.top, 8)
        .padding(.bottom, BoardifyMetrics.sectionSpacing)
        .frame(maxWidth: 640, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
#if os(macOS)
        .frame(minWidth: 520)
#endif
    }

    private var backupModel: WorkspaceBackupModel { session.backupModel }

    /// Kept in the session, so the other pages and the window know while this page works.
    private var isSurfaceBusy: Bool {
        get { session.isProfileBusy }
        nonmutating set { session.isProfileBusy = newValue }
    }

    // The outcome and the follow-up question of a step live in the session: the step may
    // switch the workspace, which rebuilds this page.
    private var signInMessage: String? {
        get { session.profileFeedback.signInMessage }
        nonmutating set { session.profileFeedback.signInMessage = newValue }
    }

    private var surfaceMessage: String? {
        get { session.profileFeedback.surfaceMessage }
        nonmutating set { session.profileFeedback.surfaceMessage = newValue }
    }

    private var confirmCreateWorkspace: Bool {
        get { session.profileFeedback.confirmCreateWorkspace }
        nonmutating set { session.profileFeedback.confirmCreateWorkspace = newValue }
    }

    private var confirmFirstTransfer: Bool {
        get { session.profileFeedback.confirmFirstTransfer }
        nonmutating set { session.profileFeedback.confirmFirstTransfer = newValue }
    }

    private func feedbackBinding(_ keyPath: WritableKeyPath<ProfileStepFeedback, Bool>) -> Binding<Bool> {
        Binding(
            get: { session.profileFeedback[keyPath: keyPath] },
            set: { session.profileFeedback[keyPath: keyPath] = $0 }
        )
    }

    private var prefersStackedProfileCard: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    /// What the Apple workspace needs next. It is the one step that leads on, so its button is
    /// the surface's primary action; the sentence under it says what happens to the local data.
    @ViewBuilder
    private var workspaceSurfaceActions: some View {
        switch surfacePrompt {
        case .none:
            EmptyView()
        case .createWorkspace:
            primaryAction(String(localized: "Apple-Workspace erstellen")) {
                confirmCreateWorkspace = true
            }
        case .offerFirstTransfer:
            primaryAction(String(localized: "Lokalen Workspace übernehmen?")) {
                confirmFirstTransfer = true
            }
            ProfileNote(String(localized: "Dein lokales Original bleibt in beiden Fällen auf diesem Gerät erhalten."))
        case .resumeCopy:
            primaryAction(String(localized: "Kopie fortsetzen")) {
                Task { await copyLocalWorkspace() }
            }
        case .openConfirmedAppleWorkspace:
            primaryAction(String(localized: "Apple-Workspace erneut öffnen")) {
                Task { await openConfirmedAppleWorkspace() }
            }
            ProfileNote(
                String(
                    localized: "Der Apple-Workspace ist bestätigt, konnte aber noch nicht geöffnet werden. Deine lokalen Daten bleiben unverändert."
                )
            )
        case .retryInitialEmptyWorkspace:
            primaryAction(String(localized: "Apple-Workspace erneut starten")) {
                Task { await retryInitialEmptyAppleWorkspace() }
            }
            ProfileNote(
                String(
                    localized: "Der leere Apple-Workspace konnte noch nicht geöffnet werden. Deine lokalen Daten bleiben unverändert."
                )
            )
        case .retryTransferPreflight:
            primaryAction(String(localized: "Status erneut prüfen")) {
                Task { await retryTransferPreflight() }
            }
            ProfileNote(
                String(
                    localized: "Die Übernahmeentscheidung konnte noch nicht geladen werden. Deine lokalen Daten bleiben unverändert."
                )
            )
        case .copySourceChanged:
            ProfileNote(
                String(
                    localized: "Die lokale Quelle hat sich seit dem Kopierversuch geändert. Eine automatische Fortsetzung ist nicht möglich."
                )
            )
        }
    }

    private func primaryAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(BoardifyPrimaryButtonStyle())
            .disabled(isSurfaceBusy || backupModel.isWorking)
            .accessibilityLabel(title)
    }

    /// The active profile: its picture, its kind in capitals and its name, and "Bearbeiten".
    private var activeProfileCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let activeProfile {
                let identity = VStack(alignment: .leading, spacing: 3) {
                    kindLabel(for: activeProfile.kind)
                        .font(.boardifyMeta)
                        .tracking(0.6)
                        .foregroundStyle(.boardifyInkSecondary)
                    Text(presentedDisplayName(for: activeProfile))
                        .font(.title2.bold())
                        .foregroundStyle(.boardifyInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(
                    Text("\(kindTitle(for: activeProfile.kind)): \(presentedDisplayName(for: activeProfile))", comment: "VoiceOver label of a titled value, in the form title: value.")
                )

                let editButton = ProfileActionButton(title: String(localized: "Bearbeiten")) {
                    showProfileEdit = true
                }
                .disabled(canEditActiveProfile == false)
                .accessibilityLabel(String(localized: "Profil bearbeiten"))
                .accessibilityHint(
                    canEditActiveProfile
                        ? String(localized: "Öffnet die Bearbeitung von Anzeigename und Profilbild")
                        : String(
                            localized: "Profilbearbeitung ist gerade nicht verfügbar"
                        )
                )

                if prefersStackedProfileCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: 12) {
                            profileImage(for: activeProfile)
                            identity
                            Spacer(minLength: 0)
                        }
                        editButton
                    }
                } else {
                    HStack(alignment: .center, spacing: 12) {
                        profileImage(for: activeProfile)
                        identity
                        Spacer(minLength: 0)
                        editButton
                    }
                }
            } else if profileLoadFailed {
                ProfileNote(String(localized: "Das aktive Profil konnte nicht geladen werden. Bitte versuche es erneut."))
                ProfileActionButton(title: String(localized: "Neu laden")) {
                    Task { await reloadActiveProfile() }
                }
            } else {
                ProgressView()
                    .accessibilityLabel(String(localized: "Profil wird geladen"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .taskDetailRow(separator: .visible, top: 4, bottom: 14)
    }

    @ViewBuilder
    private func profileImage(for profile: ActiveWorkspaceProfile) -> some View {
        if let imageData = profile.imageData, let image = platformImage(from: imageData) {
            image
                .resizable()
                .scaledToFill()
                .frame(width: profileAvatarSize, height: profileAvatarSize)
                .clipShape(Circle())
                .accessibilityHidden(true)
        } else {
            Image(systemName: profile.kind == .apple ? "icloud" : "internaldrive")
                .font(.title2)
                .foregroundStyle(.boardifyInkSecondary)
                .frame(width: profileAvatarSize, height: profileAvatarSize)
                .background(.boardifySurface2, in: Circle())
                .accessibilityHidden(true)
        }
    }

    /// The kind in capitals, as at the foot of the sidebar.
    private func kindLabel(for kind: ActiveWorkspaceProfileKind) -> Text {
        switch kind {
        case .local:
            Text("LOKALES PROFIL", comment: "Kind of the active profile at the foot of the sidebar, in capitals like every section label.")
        case .apple:
            Text("APPLE-PROFIL", comment: "Kind of the active profile at the foot of the sidebar, in capitals like every section label.")
        }
    }

    private func kindTitle(for kind: ActiveWorkspaceProfileKind) -> String {
        switch kind {
        case .local: String(localized: "Lokales Profil")
        case .apple: String(localized: "Apple-Profil")
        }
    }

    private var canEditActiveProfile: Bool {
        guard let activeProfile, isSurfaceBusy == false, backupModel.isWorking == false else { return false }
        if case .resumeCopy = surfacePrompt { return false }
        if activeProfile.kind == .apple {
            return controller.state == .appleReady
        }
        return true
    }

    private func presentedDisplayName(for profile: ActiveWorkspaceProfile) -> String {
        profile.presentedDisplayName(
            localizedSystemDefault: String(localized: "Lokales Profil")
        )
    }

    @discardableResult
    private func saveProfileEdit(displayName: String, imageData: Data?) async throws -> ActiveWorkspaceProfile {
        guard isSurfaceBusy == false else {
            throw ProfileEditError.operationInProgress
        }
        isSurfaceBusy = true
        defer { isSurfaceBusy = false }
        do {
            let updated = try await composition.updateActiveProfile(
                displayName: displayName,
                imageData: imageData
            )
            activeProfile = updated
            profileLoadFailed = false
            showProfileEdit = false
            return updated
        } catch {
            if isAmbiguousOrConflictingProfileEdit(error) {
                await reloadActiveProfile()
            }
            throw error
        }
    }

    @discardableResult
    private func resetLocalDisplayNameToSystemDefault() async throws -> ActiveWorkspaceProfile {
        guard isSurfaceBusy == false else {
            throw ProfileEditError.operationInProgress
        }
        isSurfaceBusy = true
        defer { isSurfaceBusy = false }
        let updated = try await composition.resetActiveLocalDisplayNameToSystemDefault()
        activeProfile = updated
        profileLoadFailed = false
        return updated
    }

    private func isAmbiguousOrConflictingProfileEdit(_ error: Error) -> Bool {
        guard let editError = error as? ProfileEditError else { return false }
        switch editError {
        case .gateway(.serverRecordChanged), .updateOutcomeUnknown:
            return true
        default:
            return false
        }
    }

    private var appleSessionDetail: String {
        switch controller.appleSession {
        case .valid: String(localized: "Bereit")
        case .missing: String(localized: "Noch nicht angemeldet")
        case .temporarilyUnavailable: String(localized: "Status wird erneut geprüft")
        }
    }

    private var iCloudDetail: String {
        switch controller.iCloud {
        case .available: String(localized: "Verfügbar")
        case .unavailable: String(localized: "Auf diesem Gerät nicht verfügbar")
        case .temporarilyUnavailable: String(localized: "Status wird erneut geprüft")
        }
    }

    private var gateDetail: String {
        switch controller.state {
        case .appleReady:
            String(localized: "Das Apple-Profil kann diesen Geräte-iCloud-Account verwenden.")
        case .appleNeedsSignIn:
            String(localized: "Melde dich mit Apple an, um das Apple-Profil zu verwenden.")
        case .appleNeedsICloud:
            String(localized: "Melde dieses Gerät bei iCloud an, um das Apple-Profil zu verwenden.")
        case .temporarilyUnavailable:
            String(localized: "Die Synchronisierung wartet. Deine lokalen Daten bleiben unverändert.")
        case .local:
            String(localized: "Das lokale Profil bleibt auf diesem Gerät.")
        }
    }

    /// The device's cloud store is bound to another Apple workspace or to none it can prove
    /// (B-005); only a confirmed reload or sign-out removes it.
    private var cloudStoreResetMessage: String {
        String(
            localized: "Starboard kann die Apple-Daten auf diesem Gerät nicht sicher deinem aktuellen Apple-Workspace zuordnen und öffnet sie deshalb nicht."
        )
    }

    private var safetyBackupSignOutWarning: Text {
        Text(
            "Starboard entfernt beim Abmelden auch die Sicherheits-Backups der Apple-Daten von diesem Gerät. Sie enthalten den Stand vor einer Wiederherstellung und lassen sich danach nicht zurückholen. Deine Daten in iCloud bleiben erhalten.",
            comment: "Sign-out confirmation when safety backups of the Apple profile exist on the device."
        )
    }

    private var cloudStoreReloadFailedMessage: String {
        String(
            localized: "Die Apple-Daten auf diesem Gerät konnten nicht vollständig entfernt werden. Bitte versuche es erneut."
        )
    }

    private var firstTransferMessage: String {
        if case let .offerFirstTransfer(localItemCount) = surfacePrompt {
            // Interpolated, so the catalog picks the singular for one entry.
            return String(
                localized: "Es gibt \(localItemCount) lokale Einträge. Du kannst sie einmalig in den Apple-Workspace kopieren oder ohne Übernahme starten. Das lokale Original bleibt erhalten.",
                comment: "Offer to copy the local workspace on the first Apple sign-in. The value is the number of local entries."
            )
        }
        return String(
            localized: "Du kannst den lokalen Workspace einmalig kopieren oder ohne Übernahme starten. Das lokale Original bleibt erhalten."
        )
    }

    private var logoutMessage: String? {
        switch controller.logoutStatus {
        case .idle: nil
        case .cacheCleanupFailed:
            String(
                localized: "Das Apple-Profil wurde abgemeldet. Der lokale Cloud-Cache konnte nicht vollständig entfernt werden. Bitte versuche es erneut."
            )
        case .sessionCleanupFailed:
            String(
                localized: "Der lokale Workspace ist aktiv, aber die Apple-Sitzung konnte nicht entfernt werden. Bitte versuche die Abmeldung erneut."
            )
        case .closeFailed:
            String(
                localized: "Das Apple-Profil konnte nicht sicher abgemeldet werden. Deine Daten wurden nicht entfernt."
            )
        }
    }

    private func reloadActiveProfile() async {
        do {
            activeProfile = try await composition.loadActiveProfile()
            profileLoadFailed = false
        } catch {
            activeProfile = nil
            profileLoadFailed = true
        }
    }

    private func signOut(confirmingLossOfUnsyncedChanges: Bool) {
        // What earlier steps said about the Apple workspace no longer holds after sign-out.
        session.profileFeedback = ProfileStepFeedback()
        controller.logout(confirmingLossOfUnsyncedChanges: confirmingLossOfUnsyncedChanges)
        logoutAttempts += 1
        WidgetCenter.shared.reloadAllTimelines()
        Task {
            await reloadActiveProfile()
            await refreshSurfacePrompt()
        }
    }

    private func refreshSurfacePrompt() async {
        // A cloud store bound to another workspace opens nothing, so nothing is offered.
        // Nor while this device still holds a copy of deleted Apple data: a new workspace
        // would leave that copy without a way to save it.
        guard controller.state == .appleReady,
              controller.needsCloudStoreReset == false,
              controller.deletedWorkspaceCopy == nil
        else {
            surfacePrompt = .none
            return
        }
        do {
            surfacePrompt = try await composition.evaluateWorkspaceSurfacePrompt()
            if case .copySourceChanged = surfacePrompt {
                surfaceMessage = String(
                    localized: "Die lokale Quelle hat sich seit dem Kopierversuch geändert. Eine automatische Fortsetzung ist nicht möglich."
                )
            }
        } catch ProfileSessionError.foreignCloudStore {
            // The controller shows the hint and the reload for a refused store.
            surfacePrompt = .none
        } catch {
            surfacePrompt = .none
            surfaceMessage = String(
                localized: "Der Apple-Workspace-Status konnte nicht geladen werden. Bitte versuche es erneut."
            )
        }
    }

    private func createAppleWorkspace() async {
        await runSurfaceOperation {
            let prompt = try await composition.createAppleWorkspace(
                displayName: String(localized: "Apple-Profil")
            )
            surfacePrompt = prompt
            if prompt == .none {
                surfaceMessage = String(localized: "Der Apple-Workspace ist bereit.")
            } else if case .offerFirstTransfer = prompt {
                surfaceMessage = nil
                confirmFirstTransfer = true
            } else if case .retryInitialEmptyWorkspace = prompt {
                surfaceMessage = String(
                    localized: "Der leere Apple-Workspace konnte noch nicht geöffnet werden. Deine lokalen Daten bleiben unverändert."
                )
            } else if case .retryTransferPreflight = prompt {
                surfaceMessage = String(
                    localized: "Die Übernahmeentscheidung konnte noch nicht geladen werden. Deine lokalen Daten bleiben unverändert."
                )
            }
        }
    }

    private func startWithoutCopy() async {
        await runSurfaceOperation {
            _ = try await composition.startAppleWorkspaceWithoutCopy()
            surfacePrompt = .none
            surfaceMessage = String(localized: "Der Apple-Workspace wurde ohne Übernahme gestartet.")
        }
    }

    private func openConfirmedAppleWorkspace() async {
        await runSurfaceOperation {
            _ = try await composition.openConfirmedAppleWorkspace()
            surfacePrompt = .none
            surfaceMessage = String(localized: "Der Apple-Workspace ist bereit.")
        }
    }

    private func retryInitialEmptyAppleWorkspace() async {
        await runSurfaceOperation {
            _ = try await composition.retryInitialEmptyAppleWorkspace()
            surfacePrompt = .none
            surfaceMessage = String(localized: "Der Apple-Workspace wurde ohne Übernahme gestartet.")
        }
    }

    private func retryTransferPreflight() async {
        await runSurfaceOperation {
            let prompt = try await composition.retryTransferPreflight()
            surfacePrompt = prompt
            if case .offerFirstTransfer = prompt {
                surfaceMessage = nil
                confirmFirstTransfer = true
            } else if case .resumeCopy = prompt {
                surfaceMessage = nil
            } else if case .retryTransferPreflight = prompt {
                surfaceMessage = String(
                    localized: "Die Übernahmeentscheidung konnte noch nicht geladen werden. Deine lokalen Daten bleiben unverändert."
                )
            } else if prompt == .none {
                surfaceMessage = String(localized: "Der Apple-Workspace ist bereit.")
            }
        }
    }

    private func copyLocalWorkspace() async {
        await runSurfaceOperation {
            _ = try await composition.copyLocalWorkspaceIntoAppleWorkspace()
            surfacePrompt = .none
            surfaceMessage = String(
                localized: "Der lokale Workspace wurde in den Apple-Workspace kopiert. Das lokale Original bleibt erhalten."
            )
        }
    }

    private func runSurfaceOperation(_ operation: () async throws -> Void) async {
        guard isSurfaceBusy == false else { return }
        isSurfaceBusy = true
        surfaceMessage = nil
        defer { isSurfaceBusy = false }
        do {
            try await operation()
            await reloadActiveProfile()
            await refreshSurfacePrompt()
        } catch ProfileSessionError.foreignCloudStore {
            // The controller shows the hint and the reload for a refused store.
            await refreshSurfacePrompt()
        } catch {
            surfaceMessage = surfaceErrorMessage(for: error)
            await refreshSurfacePrompt()
        }
    }

    private func surfaceErrorMessage(for error: Error) -> String {
        if let surfaceError = error as? AppleWorkspaceSurfaceError {
            switch surfaceError {
            case .appleProfileNotReady:
                return String(
                    localized: "Apple-Anmeldung und Geräte-iCloud müssen bereit sein."
                )
            case .canonicalWorkspaceAlreadyExists:
                return String(localized: "Der Apple-Workspace existiert bereits.")
            case .canonicalWorkspaceMissing:
                return String(
                    localized: "Es gibt noch keinen Apple-Workspace. Bitte zuerst einen erstellen."
                )
            case .operationInProgress:
                return String(localized: "Ein Vorgang läuft bereits. Bitte warte einen Moment.")
            case .transferNotAvailable:
                return String(
                    localized: "Diese Übernahme ist gerade nicht möglich. Bitte lade den Status neu."
                )
            case .deletedWorkspaceCopyMissing, .deletedWorkspaceCopyPending:
                return String(
                    localized: "Der Apple-Workspace-Vorgang ist fehlgeschlagen. Bitte versuche es erneut."
                )
            }
        }
        if let transferError = error as? WorkspaceTransferCoordinatorError {
            switch transferError {
            case .emptyLocalWorkspace:
                return String(localized: "Der lokale Workspace ist leer.")
            case .startedWithoutCopy:
                return String(
                    localized: "Für diesen Apple-Workspace wurde bereits ohne Übernahme gestartet."
                )
            case .copySourceChanged:
                return String(
                    localized: "Die lokale Quelle hat sich seit dem Kopierversuch geändert. Eine automatische Fortsetzung ist nicht möglich."
                )
            case .cloudWorkspaceAlreadyExists, .cloudWorkspaceExistsRemotely:
                return String(
                    localized: "Im Apple-Workspace sind bereits Daten vorhanden. Es findet keine Übernahme statt."
                )
            case .copyClaimedByAnotherTransfer, .copyOwnershipRequiresRepair, .localOwnershipUnavailable,
                 .cloudWorkspaceRequiresRepair:
                return String(
                    localized: "Die Kopie konnte nicht sicher fortgesetzt werden. Deine lokalen Daten bleiben unverändert."
                )
            }
        }
        return String(
            localized: "Der Apple-Workspace-Vorgang ist fehlgeschlagen. Bitte versuche es erneut."
        )
    }


    private func platformImage(from data: Data) -> Image? {
#if canImport(UIKit)
        guard let uiImage = UIImage(data: data) else { return nil }
        return Image(uiImage: uiImage)
#elseif canImport(AppKit)
        guard let nsImage = NSImage(data: data) else { return nil }
        return Image(nsImage: nsImage)
#else
        return nil
#endif
    }
}

private extension View {
    /// On iPhone and iPad a text button in the profile sheet is at least 44 pt high to tap.
    @ViewBuilder
    nonisolated func profileEditTapArea() -> some View {
        #if os(iOS)
        frame(minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        #else
        self
        #endif
    }
}

private struct ProfileEditSheet: View {
    let profile: ActiveWorkspaceProfile
    let isLocalProfile: Bool
    let onCancel: () -> Void
    let onSave: (String, Data?) async throws -> ActiveWorkspaceProfile
    let onResetLocalDisplayName: () async throws -> ActiveWorkspaceProfile

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var draftAvatarSize = 64

    @State private var draftDisplayName: String
    @State private var draftImageData: Data?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isSaving = false
    @State private var isResetting = false
    @State private var statusMessage: String?
    @State private var emptyNameBlocked = false
    @State private var isUsingSystemDefault: Bool
    @FocusState private var nameFieldFocused: Bool

    init(
        profile: ActiveWorkspaceProfile,
        isLocalProfile: Bool,
        onCancel: @escaping () -> Void,
        onSave: @escaping (String, Data?) async throws -> ActiveWorkspaceProfile,
        onResetLocalDisplayName: @escaping () async throws -> ActiveWorkspaceProfile
    ) {
        self.profile = profile
        self.isLocalProfile = isLocalProfile
        self.onCancel = onCancel
        self.onSave = onSave
        self.onResetLocalDisplayName = onResetLocalDisplayName
        switch profile.name {
        case .systemDefaultLocal:
            _draftDisplayName = State(initialValue: "")
            _isUsingSystemDefault = State(initialValue: true)
        case let .custom(name):
            _draftDisplayName = State(initialValue: name)
            _isUsingSystemDefault = State(initialValue: false)
        }
        _draftImageData = State(initialValue: profile.imageData)
    }

    var body: some View {
        BoardifySheet(
            title: "Profil bearbeiten",
            cancelTitle: "Abbrechen",
            cancelDisabled: isBusy,
            confirmTitle: "Sichern",
            confirmDisabled: isBusy,
            onCancel: onCancel,
            onConfirm: { Task { await save() } }
        ) {
            VStack(alignment: .leading, spacing: 0) {
                nameField
                    .boardifyField()

                if emptyNameBlocked {
                    Text(String(localized: "Der Anzeigename darf nicht leer sein."))
                        .font(.footnote)
                        .foregroundStyle(.boardifyDanger)
                        .accessibilityLabel(String(localized: "Der Anzeigename darf nicht leer sein."))
                        .padding(.top, 8)
                }

                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 16) {
                            draftProfileImage
                            photoActions
                        }
                    } else {
                        HStack(spacing: 16) {
                            draftProfileImage
                            photoActions
                        }
                    }
                }
                .taskDetailRow(separator: .visible, top: 16, bottom: 16)

                if isLocalProfile {
                    Button {
                        Task { await resetToSystemDefaultName() }
                    } label: {
                        Text(String(localized: "Standardnamen verwenden"))
                            #if os(iOS)
                            // The whole row takes the tap, not only the words.
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                            #endif
                    }
                    .buttonStyle(.borderless)
                    .disabled(isBusy || usesSystemDefaultAlready)
                    .accessibilityLabel(String(localized: "Standardnamen verwenden"))
                    .accessibilityHint(
                        String(
                            localized: "Setzt den Anzeigenamen wieder auf den Systemstandard"
                        )
                    )
                    .boardifySheetRow()
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.boardifyInkSecondary)
                        .accessibilityLabel(statusMessage)
                        .padding(.top, 12)
                }
            }
        }
        .interactiveDismissDisabled(isBusy)
        .announcesStatus(statusMessage)
        .announcesStatus(emptyNameBlocked ? String(localized: "Der Anzeigename darf nicht leer sein.") : nil)
        .task(id: selectedPhoto) {
            await loadSelectedPhoto()
        }
#if os(macOS)
        .defaultFocus($nameFieldFocused, true)
        .frame(minWidth: 420, minHeight: 360)
#endif
    }

    @ViewBuilder
    private var photoActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            PhotosPicker(
                selection: $selectedPhoto,
                matching: .images
            ) {
                Text(String(localized: "Foto auswählen"))
                    .profileEditTapArea()
            }
            .disabled(isBusy)
            .accessibilityLabel(String(localized: "Foto auswählen"))

            if draftImageData != nil {
                Button(role: .destructive) {
                    draftImageData = nil
                    selectedPhoto = nil
                    statusMessage = nil
                } label: {
                    Text(String(localized: "Bild entfernen"))
                        .profileEditTapArea()
                }
                .disabled(isBusy)
                .accessibilityLabel(String(localized: "Bild entfernen"))
            }
        }
    }

    private var isBusy: Bool { isSaving || isResetting }

    private var usesSystemDefaultAlready: Bool {
        isUsingSystemDefault && draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var namePlaceholder: String {
        isLocalProfile ? String(localized: "Lokales Profil") : String(localized: "Anzeigename")
    }

    @ViewBuilder
    private var nameField: some View {
        let field = TextField(
            String(localized: "Anzeigename"),
            text: $draftDisplayName,
            prompt: Text(namePlaceholder)
        )
        .focused($nameFieldFocused)
        .disabled(isBusy)
        .accessibilityLabel(String(localized: "Anzeigename"))
        .onChange(of: draftDisplayName) {
            emptyNameBlocked = false
            if draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                isUsingSystemDefault = false
            }
        }

#if os(iOS)
        field.textInputAutocapitalization(.words)
#else
        field
#endif
    }

    @ViewBuilder
    private var draftProfileImage: some View {
        if let draftImageData, let image = profileEditPlatformImage(from: draftImageData) {
            image
                .resizable()
                .scaledToFill()
                .frame(width: draftAvatarSize, height: draftAvatarSize)
                .clipShape(Circle())
                .accessibilityHidden(true)
        } else {
            Image(systemName: profile.kind == .apple ? "icloud" : "internaldrive")
                .font(.title2)
                .foregroundStyle(.boardifyInkSecondary)
                .frame(width: draftAvatarSize, height: draftAvatarSize)
                .background(.boardifySurface2, in: Circle())
                .accessibilityHidden(true)
        }
    }

    private func loadSelectedPhoto() async {
        guard let selectedPhoto else { return }
        do {
            guard let data = try await selectedPhoto.loadTransferable(type: Data.self) else {
                statusMessage = String(localized: "Das Profilbild konnte nicht geladen werden.")
                return
            }
            draftImageData = data
            statusMessage = nil
        } catch {
            statusMessage = String(localized: "Das Profilbild konnte nicht geladen werden.")
        }
    }

    private func save() async {
        let trimmed = draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if isLocalProfile && isUsingSystemDefault {
                emptyNameBlocked = false
            } else {
                emptyNameBlocked = true
                nameFieldFocused = true
                statusMessage = nil
                return
            }
        } else {
            emptyNameBlocked = false
        }
        isSaving = true
        statusMessage = nil
        defer { isSaving = false }
        do {
            _ = try await onSave(trimmed, draftImageData)
        } catch {
            statusMessage = profileEditErrorMessage(for: error)
        }
    }

    private func resetToSystemDefaultName() async {
        isResetting = true
        statusMessage = nil
        emptyNameBlocked = false
        defer { isResetting = false }
        do {
            _ = try await onResetLocalDisplayName()
            draftDisplayName = ""
            isUsingSystemDefault = true
            statusMessage = String(localized: "Der Standardname wird wieder verwendet.")
        } catch {
            statusMessage = profileEditErrorMessage(for: error)
        }
    }
}

private func profileEditErrorMessage(for error: Error) -> String {
    if let editError = error as? ProfileEditError {
        switch editError {
        case .emptyDisplayName:
            return String(localized: "Der Anzeigename darf nicht leer sein.")
        case .invalidProfileImage:
            return String(localized: "Das Profilbild konnte nicht verarbeitet werden.")
        case .transferInProgress:
            return String(
                localized: "Während einer laufenden Kopie kann das Profil nicht bearbeitet werden."
            )
        case .operationInProgress:
            return String(localized: "Ein Vorgang läuft bereits. Bitte warte einen Moment.")
        case .appleProfileNotReady, .appleWorkspaceNotActive, .appleWorkspaceMissing:
            return String(
                localized: "Das Apple-Profil ist gerade nicht bereit für Änderungen."
            )
        case .localProfileMissing, .multipleLocalProfiles:
            return String(
                localized: "Das lokale Profil konnte nicht gespeichert werden. Bitte starte Starboard erneut."
            )
        case .gateway(.serverRecordChanged), .updateOutcomeUnknown:
            return String(
                localized: "Das Profil wurde auf einem anderen Gerät geändert. Deine Eingabe bleibt erhalten — bitte speichere erneut."
            )
        case .gateway, .integrity, .other:
            return String(
                localized: "Das Profil konnte nicht gespeichert werden. Bitte versuche es erneut."
            )
        }
    }
    return String(
        localized: "Das Profil konnte nicht gespeichert werden. Bitte versuche es erneut."
    )
}

private func profileEditPlatformImage(from data: Data) -> Image? {
#if canImport(UIKit)
    guard let uiImage = UIImage(data: data) else { return nil }
    return Image(uiImage: uiImage)
#elseif canImport(AppKit)
    guard let nsImage = NSImage(data: data) else { return nil }
    return Image(nsImage: nsImage)
#else
    return nil
#endif
}

/// One of the two things the Apple profile needs: its symbol and name, and in words how it stands.
struct ProfileRequirementRow: View {
    let icon: String
    let title: String
    let detail: String

    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.boardifyInk)
                .frame(width: iconWidth, alignment: .leading)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.boardifyRowTitle)
                    .foregroundStyle(.boardifyInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.boardifyInkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(title): \(detail)", comment: "VoiceOver label of a titled value, in the form title: value."))
    }
}

/// A section of the profile: its label in capitals over the ink rule, with the gap above it.
struct ProfileSectionHeader: View {
    let title: Text

    var body: some View {
        SectionHeader(title: title)
            .padding(.top, BoardifyMetrics.sectionSpacing)
            .padding(.bottom, 4)
    }
}

/// A sentence that explains a state or an outcome, aligned with the rows around it. An error
/// stands in danger red and says in words what failed, so the colour is not the only sign.
struct ProfileNote: View {
    enum Tone {
        case secondary
        case ink
        case error
    }

    let text: String
    var tone: Tone = .secondary

    init(_ text: String, tone: Tone = .secondary) {
        self.text = text
        self.tone = tone
    }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(style)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(text)
    }

    private var style: Color {
        switch tone {
        case .secondary: .boardifyInkSecondary
        case .ink: .boardifyInk
        case .error: .boardifyDanger
        }
    }
}

/// A text button of the profile in ink; on iPhone and iPad it is at least 44 pt high to tap.
struct ProfileActionButton: View {
    let title: String
    var systemImage: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .multilineTextAlignment(.leading)
            }
            .font(.body.weight(.medium))
            #if os(iOS)
            .frame(minHeight: 44, alignment: .leading)
            #endif
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .tint(.boardifyInk)
        .accessibilityLabel(title)
    }
}
