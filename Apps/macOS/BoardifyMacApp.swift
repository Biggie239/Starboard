import AppIntents
import BoardifyCore
import SwiftUI

@main
struct BoardifyMacApp: App {
    private let composition: Result<M2AppleProfileLiveComposition, Error>
    private let integrations: IntegrationServices
    /// Shared by the windows and the settings window.
    private let settingsSession: SettingsSession?
    /// Asks for an App Store rating; not with the sample workspace of design reviews.
    private let reviewPrompt: ReviewPromptController?

    /// Shown unless switched off in the profile surface (M6 decision 5e).
    @AppStorage(MenuBarCapturePreference.isVisibleKey) private var showsMenuBarCapture = true

    init() {
        #if DEBUG
        // A failed schema run may still hold its store; the cloud store must not open beside it.
        guard CloudKitDevelopmentSchema.initializeIfRequested() else { exit(EXIT_FAILURE) }
        OnboardingFlow.resetIfRequested()
        #endif
        let launch = WorkspaceLaunch.open(sampleWorkspace: Self.sampleWorkspace) {
            try M2AppleProfileLiveComposition.makeLive(
                additionalAppleArtifactCleaners: [DigestNotificationCleaner()]
            )
        }
        composition = launch.composition
        settingsSession = (try? launch.composition.get()).map(SettingsSession.init(composition:))
        reviewPrompt = Self.sampleWorkspace == nil
            ? ReviewPromptController(
                store: UserDefaultsReviewPromptStore(),
                appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            )
            : nil
        // Only the stored workspace reaches the widget, Siri, Spotlight and the digest.
        if let integrated = launch.integrated {
            TodayWidgetUpdates.start(composition: integrated)
        }
        // Siri and Shortcuts may start the app without a window; they need these right away.
        let services = IntegrationServices(composition: launch.integrated)
        integrations = services
        AppDependencyManager.shared.add(dependency: services)
        services.start()
    }

    /// For design review and store screenshots, a Debug build started with
    /// `-BoardifySampleWorkspace YES` opens the sample workspace instead of the stored one.
    private static var sampleWorkspace: (() throws -> M2AppleProfileLiveComposition)? {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-BoardifySampleWorkspace"),
              UserDefaults.standard.bool(forKey: "BoardifySampleWorkspace") else { return nil }
        return { try M2AppleProfileLiveComposition.makePreview(english: Bundle.main.preferredLocalizations.first == "en") }
        #else
        return nil
        #endif
    }

    /// With the sample workspace, `-BoardifyStartProject "<title>"` opens that project's board.
    private static func initialProject(in composition: M2AppleProfileLiveComposition) -> UUID? {
        #if DEBUG
        guard sampleWorkspace != nil, let title = UserDefaults.standard.string(forKey: "BoardifyStartProject") else { return nil }
        return try? composition.profileSession.repositories.board.fetchProjects().first { $0.title == title }?.id
        #else
        return nil
        #endif
    }

    /// With the sample workspace, `-BoardifyStartTask "<title>"` opens that task's detail.
    private static func initialTask(in composition: M2AppleProfileLiveComposition) -> UUID? {
        #if DEBUG
        guard sampleWorkspace != nil else { return nil }
        return UserDefaults.standard.string(forKey: "BoardifyStartTask").flatMap { composition.sampleTaskID(titled: $0) }
        #else
        return nil
        #endif
    }

    /// With the sample workspace, `-BoardifyStartSurface notes` or `calendar` opens that part of
    /// the started project.
    private static var initialSurface: BoardProjectSurface {
        #if DEBUG
        guard sampleWorkspace != nil else { return .board }
        return UserDefaults.standard.string(forKey: "BoardifyStartSurface").flatMap(BoardProjectSurface.init(rawValue:)) ?? .board
        #else
        return .board
        #endif
    }

    var body: some Scene {
        WindowGroup {
            switch composition {
            case let .success(composition):
                OnboardingGate(composition: composition) {
                    BoardRootView(composition: composition, navigator: integrations.navigator, digest: integrations.digest,
                                  reviewPrompt: reviewPrompt, settingsSession: settingsSession,
                                  initialProjectID: Self.initialProject(in: composition), initialTaskID: Self.initialTask(in: composition),
                                  initialSurface: Self.initialSurface)
                }
                .boardifyAppearance()
            case .failure:
                Text(String(localized: "Das lokale Profil konnte nicht geöffnet werden. Bitte starte Starboard erneut."))
                    .padding()
            }
        }
        // Starboard opens filling the screen, every time: no remembered small window.
        .defaultWindowPlacement { _, context in
            WindowPlacement(size: context.defaultDisplay.visibleRect.size)
        }
        .restorationBehavior(.disabled)
        .commands {
            BoardCommands()
        }

        Settings {
            if case let .success(composition) = composition, let settingsSession {
                SettingsWindow(context: SettingsContext(composition: composition, digest: integrations.digest, session: settingsSession))
                    .boardifyAppearance()
            } else {
                Text(String(localized: "Das lokale Profil konnte nicht geöffnet werden. Bitte starte Starboard erneut."))
                    .padding()
            }
        }

        MenuBarExtra(isInserted: menuBarCaptureInserted) {
            if let quickCapture = integrations.quickCapture {
                MenuBarCaptureView(model: quickCapture)
                    .boardifyAppearance()
            } else {
                Text(String(localized: "Das lokale Profil konnte nicht geöffnet werden. Bitte starte Starboard erneut."))
                    .padding()
            }
        } label: {
            Label {
                Text(verbatim: "Starboard")
            } icon: {
                Image(systemName: "checklist")
            }
        }
        .menuBarExtraStyle(.window)
    }

    /// The menu bar writes the unchanged value back; bound straight to `@AppStorage`, every such
    /// write updated the scene again and the app spun at full load (macOS 27.2). Only a change
    /// is stored now.
    private var menuBarCaptureInserted: Binding<Bool> {
        Binding(
            get: { showsMenuBarCapture },
            set: { isInserted in
                if isInserted != showsMenuBarCapture {
                    showsMenuBarCapture = isInserted
                }
            }
        )
    }
}
