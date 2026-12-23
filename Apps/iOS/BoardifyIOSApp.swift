import AppIntents
import BoardifyCore
import SwiftUI

@main
struct BoardifyIOSApp: App {
    private let composition: Result<M2AppleProfileLiveComposition, Error>
    private let integrations: IntegrationServices
    /// One for the app, so a running export or restore outlasts the settings page that began it.
    private let settingsSession: SettingsSession?
    /// Asks for an App Store rating; not with the sample workspace of design reviews.
    private let reviewPrompt: ReviewPromptController?

    init() {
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
            let completion = TodayTaskCompletion.live(composition: integrated)
            AppDependencyManager.shared.add(dependency: completion)
        } else {
            AppDependencyManager.shared.add(dependency: TodayTaskCompletion.unavailable)
        }
        // Siri and Shortcuts may start the app without a window; they need these right away.
        let services = IntegrationServices(composition: launch.integrated)
        integrations = services
        AppDependencyManager.shared.add(dependency: services)
        services.start()
    }

    var body: some Scene {
        WindowGroup {
            StarboardLaunchGate {
                switch composition {
                case let .success(composition):
                    OnboardingGate(composition: composition) {
                        BoardRootView(composition: composition, navigator: integrations.navigator, digest: integrations.digest,
                                      reviewPrompt: reviewPrompt, settingsSession: settingsSession,
                                      initialCompactTab: Self.initialCompactTab, initialProjectID: Self.initialProject(in: composition),
                                      initialTaskID: Self.initialTask(in: composition), initialSurface: Self.initialSurface)
                    }
                    .boardifyAppearance()
                case .failure:
                    Text(String(localized: "Das lokale Profil konnte nicht geöffnet werden. Bitte starte Starboard erneut."))
                        .padding()
                }
            }
            // Hot reload for coding agents: Debug simulator with the launch tool only, otherwise a no-op.
            .hotReloadHost()
        }
        .commands {
            BoardCommands()
        }
    }

    /// For design review, a Debug build on the simulator started with
    /// `-BoardifySampleWorkspace YES` opens the sample workspace instead of the stored one.
    private static var sampleWorkspace: (() throws -> M2AppleProfileLiveComposition)? {
        #if DEBUG && targetEnvironment(simulator)
        guard UserDefaults.standard.bool(forKey: "BoardifySampleWorkspace") else { return nil }
        return { try M2AppleProfileLiveComposition.makePreview(english: Bundle.main.preferredLocalizations.first == "en") }
        #else
        return nil
        #endif
    }

    /// A Debug build on the simulator started with `-BoardifyStartProject "<title>"` opens that
    /// project's board, so boards can be reviewed with sample data.
    private static func initialProject(in composition: M2AppleProfileLiveComposition) -> UUID? {
        #if DEBUG && targetEnvironment(simulator)
        guard let title = UserDefaults.standard.string(forKey: "BoardifyStartProject") else { return nil }
        return try? composition.profileSession.repositories.board.fetchProjects().first { $0.title == title }?.id
        #else
        return nil
        #endif
    }

    /// A Debug build on the simulator started with `-BoardifyStartTask "<title>"` opens that
    /// task's detail, so the task detail can be reviewed with sample data.
    private static func initialTask(in composition: M2AppleProfileLiveComposition) -> UUID? {
        #if DEBUG && targetEnvironment(simulator)
        UserDefaults.standard.string(forKey: "BoardifyStartTask").flatMap { composition.sampleTaskID(titled: $0) }
        #else
        nil
        #endif
    }

    /// A Debug build on the simulator started with `-BoardifyStartSurface notes` or `calendar`
    /// opens that part of the started project.
    private static var initialSurface: BoardProjectSurface {
        #if DEBUG && targetEnvironment(simulator)
        UserDefaults.standard.string(forKey: "BoardifyStartSurface").flatMap(BoardProjectSurface.init(rawValue:)) ?? .board
        #else
        .board
        #endif
    }

    /// The iPhone opens on Today. A Debug build on the simulator started with
    /// `-BoardifyStartTab projects` or `profile` opens that tab, so each tab can be reviewed.
    private static var initialCompactTab: CompactNavigationTab {
        #if DEBUG && targetEnvironment(simulator)
        UserDefaults.standard.string(forKey: "BoardifyStartTab").flatMap(CompactNavigationTab.init(rawValue:)) ?? .today
        #else
        .today
        #endif
    }
}
