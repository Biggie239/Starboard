import AuthenticationServices
import BoardifyCore
import SwiftUI

/// How the onboarding ended.
enum OnboardingOutcome {
    /// The user stays in the local profile.
    case local
    /// The user signed in with Apple; the profile page carries on from there.
    case apple
}

/// Shows the onboarding once per device, on the very first launch: over the app on iPhone and
/// iPad, as a sheet on the Mac.
struct OnboardingGate<Content: View>: View {
    let composition: M2AppleProfileLiveComposition
    @ViewBuilder var content: Content

    @AppStorage(OnboardingFlow.completedDefaultsKey) private var isCompleted = false
    /// The window this gate belongs to shall open the profile page. Kept here and not in a
    /// shared place, so that with several windows only the one that showed the sign-in reacts.
    @State private var wantsProfilePage = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        #if os(macOS)
        content
            .environment(\.onboardingProfileRequest, $wantsProfilePage)
            .sheet(isPresented: showsOnboarding) {
                OnboardingView(composition: composition, onFinished: finish)
                    .frame(width: 940, height: 620)
                    .interactiveDismissDisabled()
            }
        #else
        ZStack {
            content
                .environment(\.onboardingProfileRequest, $wantsProfilePage)
                .accessibilityHidden(isCompleted == false)
            if isCompleted == false {
                OnboardingView(composition: composition, onFinished: finish)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        #endif
    }

    private var showsOnboarding: Binding<Bool> {
        Binding(get: { isCompleted == false }, set: { _ in })
    }

    private func finish(_ outcome: OnboardingOutcome) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
            isCompleted = true
        }
        // After a sign-in the profile page takes over.
        if outcome == .apple {
            wantsProfilePage = true
        }
    }
}

/// The five pages: what Starboard is, boards, Today, notes and calendar, and where the data lives.
struct OnboardingView: View {
    let composition: M2AppleProfileLiveComposition
    let onFinished: (OnboardingOutcome) -> Void

    @State private var flow = OnboardingFlow(page: OnboardingView.initialPage)
    /// The direction of the last page change, for the transition.
    @State private var movesForward = true
    @State private var signInMessage: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    #if os(macOS)
    @Environment(\.authorizationController) private var authorizationController
    #endif
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// VoiceOver follows a page change to the headline of the new page.
    @AccessibilityFocusState private var focusedHeadline: OnboardingFlow.Page?

    var body: some View {
        GeometryReader { window in
            // Picture and words side by side once there is room for both, whatever the device.
            // At accessibility sizes the words keep the full width.
            let isWide = window.size.width >= Self.wideLayoutWidth && dynamicTypeSize.isAccessibilitySize == false
            VStack(spacing: 0) {
                topBar
                GeometryReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            page
                                .padding(.horizontal, isWide ? 48 : 20)
                                .frame(maxWidth: isWide ? 1040 : 560)
                            // At accessibility sizes the bar would leave the words too little
                            // room, so it scrolls with them.
                            if pinsBottomBar == false {
                                bottomBar
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: isWide ? .center : .bottom)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .id(flow.page)
                .transition(pageTransition)
                if pinsBottomBar {
                    bottomBar
                }
            }
            .environment(\.onboardingIsWide, isWide)
        }
        .background(.boardifyPaper)
        #if os(iOS)
        .gesture(pageSwipe)
        #endif
    }

    /// For design review, a Debug build on the simulator started with `-BoardifyOnboardingPage 3`
    /// opens that page (1 to 5).
    private static var initialPage: OnboardingFlow.Page {
        #if DEBUG && targetEnvironment(simulator)
        OnboardingFlow.Page(rawValue: UserDefaults.standard.integer(forKey: "BoardifyOnboardingPage") - 1) ?? .welcome
        #else
        .welcome
        #endif
    }

    private var pinsBottomBar: Bool { dynamicTypeSize.isAccessibilitySize == false }

    /// From this width on a page shows picture and words side by side, like Today does.
    private static let wideLayoutWidth: CGFloat = 720

    // MARK: - Chrome

    private var topBar: some View {
        HStack {
            if flow.canGoBack {
                Button(action: goBack) {
                    Image(systemName: "chevron.backward")
                        .font(.title3.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Zurück", comment: "Onboarding: button that returns to the previous page."))
            }
            Spacer()
            if flow.canSkip {
                Button(action: skip) {
                    Text("Überspringen", comment: "Onboarding: button that jumps to the last page, where the profile is chosen.")
                        .font(.body)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.boardifyInk)
        .frame(minHeight: 44)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        // Navigation chrome: "Überspringen" cannot wrap, so it stops growing before it is cut.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var bottomBar: some View {
        VStack(spacing: 18) {
            pageDots
            if flow.isLastPage {
                profileActions
            } else {
                Button(action: goForward) {
                    Text("Weiter", comment: "Onboarding: primary button that shows the next page.")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(BoardifyPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 16)
    }

    private var pageDots: some View {
        HStack(spacing: 8) {
            ForEach(OnboardingFlow.Page.allCases, id: \.self) { page in
                Capsule()
                    .fill(page == flow.page ? Color.boardifyInk : Color.boardifyInkTertiary)
                    .frame(width: page == flow.page ? 22 : 8, height: 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Text("Seite \(flow.pageNumber) von \(flow.pageCount)", comment: "Onboarding: page indicator, for example \"Seite 2 von 5\".")
        )
    }

    private var profileActions: some View {
        VStack(spacing: 12) {
            if let signInMessage {
                Text(signInMessage)
                    .font(.footnote)
                    .foregroundStyle(.boardifyDanger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            #if os(macOS)
            // SwiftUI's system button keeps a height of its own on the Mac. The AppKit button
            // behind it draws Apple's own mark and wording at any size, so it takes the capsule
            // of "Lokal starten" below.
            OnboardingMacSignInButton(isDark: colorScheme == .dark, height: Self.macButtonHeight) {
                Task { await signInWithApple() }
            }
            .frame(height: Self.macButtonHeight)
            #else
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = []
            } onCompletion: { result in
                switch result {
                case let .success(authorization):
                    guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                        report(String(localized: "Die Anmeldung konnte nicht abgeschlossen werden."))
                        return
                    }
                    finishSignIn(with: credential)
                case let .failure(error):
                    reportSignInFailure(error)
                }
            }
            // Ink on paper in both appearances: black when light, white when dark.
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .id(colorScheme)
            .frame(height: 50)
            .clipShape(.capsule)
            #endif

            Button {
                onFinished(.local)
            } label: {
                Text("Lokal starten", comment: "Onboarding: button that starts with the local profile, without an account.")
                    #if os(macOS)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.boardifyInk)
                    .frame(maxWidth: .infinity, minHeight: Self.macButtonHeight)
                    .overlay(Capsule().strokeBorder(Color.boardifyInk, lineWidth: 1))
                    #else
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.boardifyInk)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .overlay(Capsule().strokeBorder(Color.boardifyInk, lineWidth: 1.5))
                    #endif
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
        }
        #if os(macOS)
        .frame(maxWidth: 320)
        #endif
    }

    #if os(macOS)
    private static let macButtonHeight: CGFloat = 40

    /// Runs the system sign-in for the Mac's button.
    private func signInWithApple() async {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = []
        do {
            guard case let .appleID(credential) = try await authorizationController.performRequest(request) else {
                report(String(localized: "Die Anmeldung konnte nicht abgeschlossen werden."))
                return
            }
            finishSignIn(with: credential)
        } catch {
            reportSignInFailure(error)
        }
    }
    #endif

    /// Closing the system dialog is a decision, not a failure: it stays silent.
    private func reportSignInFailure(_ error: Error) {
        if error is CancellationError { return }
        if let error = error as? ASAuthorizationError, error.code == .canceled { return }
        report(String(localized: "Die Anmeldung konnte nicht abgeschlossen werden."))
    }

    private func finishSignIn(with credential: ASAuthorizationAppleIDCredential) {
        do {
            try composition.completeSignIn(userIdentifier: credential.user)
            onFinished(.apple)
        } catch {
            report(String(localized: "Die Anmeldung konnte nicht sicher gespeichert werden. Bitte erneut versuchen."))
        }
    }

    /// Shows the message and has VoiceOver read it, since it appears away from the focus.
    private func report(_ message: String) {
        signInMessage = message
        AccessibilityNotification.Announcement(message).post()
    }

    // MARK: - Pages

    @ViewBuilder private var page: some View {
        switch flow.page {
        case .welcome:
            OnboardingPage(
                label: Text("WILLKOMMEN BEI STARBOARD", comment: "Onboarding, first page: small label in capitals under the logo."),
                title: Text("Was jetzt dran ist – auf einen Blick.", comment: "Onboarding, first page: headline."),
                detail: Text(
                    "Projekte, Aufgaben, Notizen und Termine an einem ruhigen Ort. Gebaut für alle, die allein gründen und selbst planen.",
                    comment: "Onboarding, first page: explanation under the headline."
                ),
                headline: $focusedHeadline, page: .welcome
            ) {
                StarboardMark(size: 132)
                    .accessibilityHidden(true)
            }
        case .projects:
            OnboardingPage(
                title: Text("Jedes Projekt ist ein Board.", comment: "Onboarding, page about projects: headline."),
                detail: Text(
                    "Spalten legst du selbst fest. Aufgaben bekommen Schritte, Tags, Fälligkeit und Anhänge bis 25 MB.",
                    comment: "Onboarding, page about projects: explanation under the headline."
                ),
                headline: $focusedHeadline, page: .projects
            ) {
                OnboardingBoardIllustration()
            }
        case .today:
            OnboardingPage(
                title: Text("Heute zeigt dir das Eine.", comment: "Onboarding, page about the Today view: headline. \"Heute\" is the name of the view."),
                detail: Text(
                    "Überfälliges, Termine und Fälliges aus allen Projekten auf einer Seite. Die orange Karte nennt, was als Nächstes kommt.",
                    comment: "Onboarding, page about the Today view: explanation under the headline."
                ),
                headline: $focusedHeadline, page: .today
            ) {
                OnboardingTodayIllustration()
            }
        case .notesAndCalendar:
            OnboardingPage(
                title: Text("Notizen und Termine gleich im Projekt.", comment: "Onboarding, page about notes and calendar: headline."),
                detail: Text(
                    "Schreib Notizen in Markdown, mit Checklisten und Tags. Der Kalender zeigt Termine und fällige Aufgaben nach Woche oder Monat.",
                    comment: "Onboarding, page about notes and calendar: explanation under the headline."
                ),
                headline: $focusedHeadline, page: .notesAndCalendar
            ) {
                OnboardingNotesCalendarIllustration()
            }
        case .profile:
            OnboardingProfilePage(headline: $focusedHeadline)
        }
    }

    // MARK: - Moving

    private var pageTransition: AnyTransition {
        guard reduceMotion == false else { return .opacity }
        return .asymmetric(
            insertion: .move(edge: movesForward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: movesForward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    private func move(forward: Bool, _ change: (inout OnboardingFlow) -> Void) {
        movesForward = forward
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.3)) {
            change(&flow)
        }
        // Once the new page is in place; before that its headline does not exist yet.
        let page = flow.page
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            focusedHeadline = page
        }
    }

    private func goForward() { move(forward: true) { $0.next() } }
    private func goBack() { move(forward: false) { $0.back() } }
    private func skip() { move(forward: true) { $0.skip() } }

    #if os(iOS)
    /// A horizontal swipe turns the page, like the buttons.
    private var pageSwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.5,
                      abs(value.translation.width) > 50 else { return }
                let forward = (value.translation.width < 0) == (layoutDirection == .leftToRight)
                if forward {
                    if flow.isLastPage == false { goForward() }
                } else if flow.canGoBack {
                    goBack()
                }
            }
    }

    @Environment(\.layoutDirection) private var layoutDirection
    #endif
}

/// One page: an illustration on top, then headline and explanation at the foot of the page.
private struct OnboardingPage<Illustration: View>: View {
    var label: Text?
    let title: Text
    let detail: Text
    let headline: AccessibilityFocusState<OnboardingFlow.Page?>.Binding
    let page: OnboardingFlow.Page
    @ViewBuilder var illustration: Illustration

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.onboardingIsWide) private var isWide

    var body: some View {
        if isWide {
            HStack(alignment: .center, spacing: 56) {
                VStack(spacing: 22) {
                    illustration
                    if let label {
                        label
                            .font(.boardifySectionLabel)
                            .foregroundStyle(.boardifyInkSecondary)
                    }
                }
                .frame(maxWidth: .infinity)
                words
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 24)
        } else {
            stacked
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
                .font(.largeTitle.bold())
                .foregroundStyle(.boardifyInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(headline, equals: page)
            detail
                .font(.title3)
                .foregroundStyle(.boardifyInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 0) {
            // At accessibility sizes the words need the room.
            if dynamicTypeSize.isAccessibilitySize == false {
                Spacer(minLength: 12)
                VStack(spacing: 22) {
                    illustration
                    if let label {
                        label
                            .font(.boardifySectionLabel)
                            .foregroundStyle(.boardifyInkSecondary)
                    }
                }
                .frame(maxWidth: .infinity)
                Spacer(minLength: 28)
            } else if let label {
                label
                    .font(.boardifySectionLabel)
                    .foregroundStyle(.boardifyInkSecondary)
                    .padding(.bottom, 8)
            }
            words
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 8)
    }
}

/// The last page: local profile or Apple profile. The buttons sit in the bar below.
private struct OnboardingProfilePage: View {
    let headline: AccessibilityFocusState<OnboardingFlow.Page?>.Binding

    @Environment(\.onboardingIsWide) private var isWide

    var body: some View {
        if isWide {
            HStack(alignment: .center, spacing: 56) {
                headlineBlock
                    .frame(maxWidth: .infinity, alignment: .leading)
                choices
                    .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 24)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                headlineBlock
                choices
                    .padding(.top, 26)
                Spacer(minLength: 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    private var headlineBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("PROFIL WÄHLEN", comment: "Onboarding, last page: small label in capitals above the headline.")
                .font(.boardifySectionLabel)
                .foregroundStyle(.boardifyInkSecondary)
            Text("Wo sollen deine Daten liegen?", comment: "Onboarding, last page: headline above the choice between local profile and Apple profile.")
                .font(.largeTitle.bold())
                .foregroundStyle(.boardifyInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(headline, equals: .profile)
                .padding(.top, 8)
            Text("Du kannst später in den Einstellungen wechseln.", comment: "Onboarding, last page: note under the headline; the profile can be changed later in the settings.")
                .font(.title3)
                .foregroundStyle(.boardifyInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
    }

    private var choices: some View {
        VStack(spacing: 0) {
            Divider().overlay(Color.boardifyLine)
            row(
                icon: "iphone",
                label: Text("LOKALES PROFIL"),
                title: Text("Nur auf diesem Gerät", comment: "Onboarding, last page: what the local profile means."),
                detail: Text("Kein Konto nötig. Gesichert wird per ZIP-Backup.", comment: "Onboarding, last page: explanation of the local profile.")
            )
            Divider().overlay(Color.boardifyLine)
            row(
                icon: "icloud",
                label: Text("APPLE-PROFIL"),
                title: Text("Auf all deinen Geräten", comment: "Onboarding, last page: what the Apple profile means."),
                detail: Text(
                    "Braucht zweierlei: die Anmeldung mit Apple und ein iCloud-Konto auf dem Gerät.",
                    comment: "Onboarding, last page: the two requirements of the Apple profile."
                )
            )
            Divider().overlay(Color.boardifyLine)
        }
    }

    private func row(icon: String, label: Text, title: Text, detail: Text) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.boardifyInk)
                .frame(width: 44, height: 44)
                .background(.boardifySurface2, in: .rect(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                label
                    .font(.boardifyMetaEmphasis)
                    .foregroundStyle(.boardifyInkSecondary)
                title
                    .font(.headline)
                    .foregroundStyle(.boardifyInk)
                detail
                    .font(.subheadline)
                    .foregroundStyle(.boardifyInkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }
}

/// Opens the profile page once the onboarding has asked for it: after a sign-in the Apple
/// workspace is created or opened there, as for a sign-in from the settings.
struct OnboardingProfileHandoff: ViewModifier {
    let session: SettingsSession
    let prefersSplitNavigation: Bool
    @Binding var compactNavigation: CompactNavigationState
    @Binding var showProfile: Bool
    /// The request of this window's own onboarding.
    @Environment(\.onboardingProfileRequest) private var request
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    func body(content: Content) -> some View {
        content.onChange(of: request.wrappedValue, initial: true) {
            guard request.wrappedValue else { return }
            request.wrappedValue = false
            #if os(macOS)
            // One settings window for the whole app: it selects the profile page itself.
            session.wantsProfilePage = true
            openSettings()
            #else
            session.path = [.profile]
            if prefersSplitNavigation {
                showProfile = true
            } else {
                compactNavigation.tab = .profile
            }
            #endif
        }
    }
}

extension EnvironmentValues {
    /// Set by the onboarding of a window once it ended with a sign-in; the root view of that
    /// window opens the profile page and clears it.
    @Entry var onboardingProfileRequest: Binding<Bool> = .constant(false)
}

extension EnvironmentValues {
    /// The onboarding has room for picture and words side by side.
    @Entry var onboardingIsWide = false
}

#if os(macOS)
/// The system's Sign in with Apple button from AppKit, as a capsule of the given height: black
/// on light, white on dark, wording in the app's language.
private struct OnboardingMacSignInButton: NSViewRepresentable {
    let isDark: Bool
    let height: CGFloat
    let action: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        install(in: container, context: context)
        return container
    }

    /// The style is fixed when the button is made, so a change of appearance makes a new one.
    func updateNSView(_ container: NSView, context: Context) {
        context.coordinator.action = action
        guard context.coordinator.isDark != isDark else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        install(in: container, context: context)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 240, height: height)
    }

    private func install(in container: NSView, context: Context) {
        let button = ASAuthorizationAppleIDButton(
            authorizationButtonType: .signIn,
            authorizationButtonStyle: isDark ? .white : .black
        )
        button.cornerRadius = height / 2
        button.target = context.coordinator
        button.action = #selector(Coordinator.pressed)
        button.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            button.topAnchor.constraint(equalTo: container.topAnchor),
            button.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        context.coordinator.isDark = isDark
    }

    @MainActor final class Coordinator: NSObject {
        var action: () -> Void
        var isDark = false

        init(action: @escaping () -> Void) {
            self.action = action
        }

        @objc func pressed() {
            action()
        }
    }
}
#endif
