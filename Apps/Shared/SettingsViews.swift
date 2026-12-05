import BoardifyCore
import SwiftUI

/// What outlasts a settings page or window: the one backup model and the two things only one
/// page knows while it is on screen. The app creates it once per start. A page that comes back
/// finds the running export, restore, profile step or file dialog still in place, and the
/// pages lock each other out through it.
@MainActor
@Observable
final class SettingsSession {
    let backupModel: WorkspaceBackupModel
    /// The profile page is creating, opening or copying the Apple workspace. Its feedback and
    /// follow-up questions live in that page, so the page stays until the step has ended.
    var isProfileBusy = false
    /// A Mac open or save panel for a backup file is on screen. The panels do not block the
    /// window, so both backup actions wait until the panel is gone.
    var isFilePanelOpen = false
    /// What the last profile step said and asked. Kept here, because the page that started the
    /// step is rebuilt when the step switches the workspace.
    var profileFeedback = ProfileStepFeedback()
    /// The pages open on top of the overview on iPhone and iPad; survives that rebuild too.
    var path: [SettingsPage] = []
    /// The Mac settings window shall show the profile page, even when it is already open on
    /// another one: set when the onboarding ended with a sign-in.
    var wantsProfilePage = false

    init(composition: M2AppleProfileLiveComposition) {
        backupModel = WorkspaceBackupModel(
            session: composition.profileSession,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        )
    }

    /// Leaving the page or window now would lose a result the user must see, or a question
    /// that a profile step has just asked.
    var holdsThePage: Bool {
        backupModel.isWorking || isProfileBusy
            || profileFeedback.confirmCreateWorkspace || profileFeedback.confirmFirstTransfer
    }
}

/// The outcome of a step on the profile page and the question that follows it.
struct ProfileStepFeedback {
    var signInMessage: String?
    var surfaceMessage: String?
    var confirmCreateWorkspace = false
    var confirmFirstTransfer = false
    /// What deleting the Apple data, or saving and removing a copy of deleted data, ended with.
    var appleDataMessage: String?
}

/// What the settings need from the app: the workspace, the reminders of this device and what
/// outlasts a page.
struct SettingsContext {
    let composition: M2AppleProfileLiveComposition
    let digest: DailyDigestController?
    let session: SettingsSession

    var backupModel: WorkspaceBackupModel { session.backupModel }
}

/// The pages of the settings, in the order they are listed.
enum SettingsPage: String, Hashable, CaseIterable, Identifiable {
    case profile
    case backup
    case reminders
    case quickCapture
    case appearance
    case privacy
    case about

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .profile: LocalizedStringResource("Profil", comment: "Settings page with the active profile and the Apple sign-in.")
        case .backup: LocalizedStringResource("Backup", comment: "Settings page for exporting and restoring a ZIP backup.")
        case .reminders: LocalizedStringResource("Erinnerungen", comment: "Settings page for the daily digest notification.")
        case .quickCapture: LocalizedStringResource("Schnellerfassung", comment: "Settings page on the Mac for the menu bar quick capture.")
        case .appearance: LocalizedStringResource("Erscheinungsbild", comment: "Settings page for light or dark appearance.")
        case .privacy: LocalizedStringResource("Datenschutz", comment: "Settings page with the privacy summary.")
        case .about: LocalizedStringResource("Über Starboard", comment: "Settings page with the app's version.")
        }
    }

    var systemImage: String {
        switch self {
        case .profile: "person.crop.circle"
        case .backup: "externaldrive"
        case .reminders: "bell"
        case .quickCapture: "menubar.rectangle"
        case .appearance: "circle.lefthalf.filled"
        case .privacy: "hand.raised"
        case .about: "info.circle"
        }
    }

    /// The pages this device offers: reminders need the stored workspace, the quick capture
    /// exists on the Mac only.
    static func available(hasReminders: Bool) -> [SettingsPage] {
        allCases.filter { page in
            switch page {
            case .reminders:
                hasReminders
            case .quickCapture:
                #if os(macOS)
                true
                #else
                false
                #endif
            default:
                true
            }
        }
    }
}

/// What one settings page shows, without scrolling: the caller decides how it scrolls.
struct SettingsPageBody: View {
    let page: SettingsPage
    let context: SettingsContext

    var body: some View {
        switch page {
        case .profile:
            // Brings its own margins, as the profile page always did.
            ProfileHomeView(composition: context.composition, session: context.session, scrolls: false)
        case .backup:
            ProfileBackupSection(model: context.backupModel, session: context.session)
                .settingsPageMargins()
        case .reminders:
            if let digest = context.digest {
                ProfileRemindersSection(controller: digest)
                    .settingsPageMargins()
            }
        case .quickCapture:
            #if os(macOS)
            ProfileMenuBarSection()
                .settingsPageMargins()
            #endif
        case .appearance:
            SettingsAppearanceSection()
                .settingsPageMargins()
        case .privacy:
            ProfilePrivacySection()
                .settingsPageMargins()
        case .about:
            SettingsAboutSection()
                .settingsPageMargins()
        }
    }
}

private extension View {
    /// The margins of the profile page, for the pages that are a single section.
    func settingsPageMargins() -> some View {
        padding(.horizontal, BoardifyMetrics.pageMargin)
            .padding(.top, 8)
            .padding(.bottom, BoardifyMetrics.sectionSpacing)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if os(iOS)
/// The settings on iPhone and iPad in their navigation stack. The open pages are kept in the
/// session, so a step that switches the workspace comes back to the page it was started on.
struct SettingsStack: View {
    let context: SettingsContext
    let profile: SidebarProfileModel
    /// The iPad's sheet closes with "Fertig"; the iPhone's tab has nothing to close.
    var onDone: (() -> Void)?

    var body: some View {
        @Bindable var session = context.session
        NavigationStack(path: $session.path) {
            SettingsOverview(context: context, profile: profile)
                .navigationTitle(Text("Einstellungen", comment: "Tab and title of the settings."))
                .navigationBarTitleDisplayMode(onDone == nil ? .automatic : .inline)
                .toolbar {
                    if let onDone {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(action: onDone) {
                                Text("Fertig", comment: "Dismisses the profile sheet and returns to the board.")
                            }
                            // A running backup or profile step ends with a result in this sheet.
                            .disabled(context.session.holdsThePage)
                        }
                    }
                }
        }
        .onChange(of: context.session.path) { old, new in
            // Left the profile page on purpose: its last outcome has been read.
            if old.contains(.profile), new.contains(.profile) == false, context.session.isProfileBusy == false {
                context.session.profileFeedback = ProfileStepFeedback()
            }
        }
    }
}

/// The settings on iPhone and iPad: the active profile on top, then one row per page. Each row
/// opens its page in the navigation stack around this view.
struct SettingsOverview: View {
    let context: SettingsContext
    let profile: SidebarProfileModel
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                NavigationLink(value: SettingsPage.profile) {
                    SettingsProfileRow(model: profile)
                }
                .buttonStyle(.plain)

                ForEach(pages) { page in
                    NavigationLink(value: page) {
                        SettingsOverviewRow(page: page, value: value(for: page))
                    }
                    .buttonStyle(.plain)
                    .boardifySheetRow()
                }
            }
            .padding(.horizontal, BoardifyMetrics.pageMargin)
            .padding(.top, 8)
            .padding(.bottom, BoardifyMetrics.sectionSpacing)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.boardifyPaper.ignoresSafeArea())
        .tint(.boardifyInk)
        .navigationDestination(for: SettingsPage.self) { page in
            ScrollView {
                SettingsPageBody(page: page, context: context)
            }
            .background(Color.boardifyPaper.ignoresSafeArea())
            .tint(.boardifyInk)
                .navigationTitle(Text(page.title))
                .navigationBarTitleDisplayMode(.inline)
                // A backup or profile step ends with a result the user must see on its page.
                .navigationBarBackButtonHidden(
                    (page == .backup && context.backupModel.isWorking) || (page == .profile && context.session.isProfileBusy)
                )
        }
        .task {
            await profile.refresh()
        }
    }

    /// The profile has its own row on top.
    private var pages: [SettingsPage] {
        SettingsPage.available(hasReminders: context.digest != nil).filter { $0 != .profile }
    }

    private func value(for page: SettingsPage) -> Text? {
        switch page {
        case .reminders:
            guard let digest = context.digest else { return nil }
            return digest.isEnabled
                ? Text("Ein", comment: "Value of the reminders row in the settings: the daily digest is switched on.")
                : Text("Aus", comment: "Value of the reminders row in the settings: the daily digest is switched off.")
        case .appearance:
            return Text(appearance.title)
        default:
            return nil
        }
    }
}

/// The active profile as the first row of the settings: picture or initials, kind and name.
private struct SettingsProfileRow: View {
    let model: SidebarProfileModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title3) private var scaledAvatarSize: CGFloat = 52

    /// Grows with the text, but stays a picture beside a name.
    private var avatarSize: CGFloat { min(scaledAvatarSize, 80) }

    var body: some View {
        HStack(spacing: 14) {
            // At the largest text sizes the picture stands above the name instead of beside it.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(spacing: 14))
            layout {
                avatar
                VStack(alignment: .leading, spacing: 3) {
                    model.kindLabel
                        .font(.boardifyMeta)
                        .foregroundStyle(.boardifyInkSecondary)
                    Text(verbatim: model.presentedName)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.boardifyInk)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            SettingsRowChevron()
        }
        .padding(.vertical, 14)
        .contentShape(.rect)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.boardifyLine)
                .frame(height: BoardifyMetrics.hairline)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Profil", comment: "Settings page with the active profile and the Apple sign-in."))
        .accessibilityValue(Text(verbatim: model.presentedName == model.kindName ? model.presentedName : "\(model.presentedName), \(model.kindName)"))
        .accessibilityHint(Text("Zeigt Anmeldung, iCloud-Status und Profilbearbeitung"))
    }
}

private extension SettingsProfileRow {
    /// The picture, or the symbol of the profile's kind as on the profile page.
    @ViewBuilder
    var avatar: some View {
        if model.profile?.imageData != nil {
            SidebarProfileAvatar(imageData: model.profile?.imageData, name: model.presentedName, size: avatarSize)
        } else {
            Image(systemName: model.kind == .apple ? "icloud" : "internaldrive")
                .font(.title2)
                .foregroundStyle(.boardifyInkSecondary)
                .frame(width: avatarSize, height: avatarSize)
                .background(.boardifySurface2, in: .circle)
                .accessibilityHidden(true)
        }
    }
}

/// A page of the settings as a row: symbol, title, the current value where there is one.
private struct SettingsOverviewRow: View {
    let page: SettingsPage
    let value: Text?

    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: page.systemImage)
                .frame(width: iconWidth, alignment: .leading)
                .accessibilityHidden(true)
            // Side by side while both fit; otherwise the value moves under its title.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    title
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    valueText
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        valueText
                    }
                    Spacer(minLength: 8)
                }
            }
            SettingsRowChevron()
        }
        .foregroundStyle(.boardifyInk)
        .contentShape(.rect)
        // Title and value apart, so VoiceOver says which is which.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(page.title))
        .accessibilityValue(value ?? Text(verbatim: ""))
    }

    private var title: some View {
        Text(page.title)
            .font(.boardifyRowTitle)
            .multilineTextAlignment(.leading)
    }

    @ViewBuilder
    private var valueText: some View {
        if let value {
            value
                .font(.callout)
                .foregroundStyle(.boardifyInkSecondary)
                .multilineTextAlignment(.leading)
        }
    }
}

private struct SettingsRowChevron: View {
    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.boardifyInkSecondary)
            .accessibilityHidden(true)
    }
}
#endif

#if os(macOS)
/// The Mac's settings window (⌘,): the pages as a list on the left, the chosen page on the
/// right (user decision of 11.10.2026). The window is as high as the page needs; a page that
/// would not fit on the screen scrolls on the right while the list stays.
struct SettingsWindow: View {
    let context: SettingsContext
    @State private var page: SettingsPage? = .profile
    @State private var pageHeight: CGFloat = 0

    private static let listWidth: CGFloat = 210
    private static let pageWidth: CGFloat = 540
    /// Room for the whole list of pages.
    private static let minimumHeight: CGFloat = 320

    var body: some View {
        HStack(spacing: 0) {
            SettingsPageList(pages: SettingsPage.available(hasReminders: context.digest != nil), selection: $page)
                .onChange(of: context.session.wantsProfilePage, initial: true) {
                    guard context.session.wantsProfilePage else { return }
                    context.session.wantsProfilePage = false
                    page = .profile
                }
                .onChange(of: page) { old, new in
                    // Left the profile page on purpose: its last outcome has been read.
                    if old == .profile, new != .profile {
                        context.session.profileFeedback = ProfileStepFeedback()
                    }
                }
                .frame(width: Self.listWidth)
                // The profile page keeps the feedback of its running step; it stays until then.
                .disabled(context.session.isProfileBusy)
            Rectangle()
                .fill(.boardifyLine)
                .frame(width: BoardifyMetrics.hairline)
                .accessibilityHidden(true)
            ScrollView {
                SettingsPageBody(page: page ?? .profile, context: context)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
                    // Named, so VoiceOver says which page the list on the left opened.
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(Text(page?.title ?? SettingsPage.profile.title))
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: Self.pageWidth)
            .tint(.boardifyInk)
        }
        .frame(height: min(max(pageHeight, Self.minimumHeight), maximumHeight))
        .background(.boardifyPaper)
        .background(MacWindowCloseLock(isLocked: context.session.isProfileBusy))
        .navigationTitle(Text(page?.title ?? SettingsPage.profile.title))
    }

    /// What fits on the screen below the title bar, with some air around the window.
    private var maximumHeight: CGFloat {
        max(Self.minimumHeight, (NSScreen.main?.visibleFrame.height ?? 800) - 120)
    }
}

/// Keeps the settings window open while a profile step runs: the close button and ⌘W wait.
private struct MacWindowCloseLock: NSViewRepresentable {
    let isLocked: Bool

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // The window is known a moment after the view is in place.
        DispatchQueue.main.async { [isLocked] in
            nsView.window?.standardWindowButton(.closeButton)?.isEnabled = isLocked == false
        }
    }
}

/// The pages of the settings as the list on the left, selected in ink like the sidebar.
private struct SettingsPageList: View {
    let pages: [SettingsPage]
    @Binding var selection: SettingsPage?

    var body: some View {
        List(selection: $selection) {
            ForEach(pages) { page in
                SettingsPageListRow(page: page, isSelected: selection == page)
                    .tag(page)
                    .listRowSeparator(.hidden)
                    .sidebarSelection(selection == page)
            }
        }
        .tint(.clear)
        .scrollContentBackground(.hidden)
        .background(.boardifyPaper)
        .accessibilityLabel(Text("Einstellungen", comment: "Tab and title of the settings."))
    }
}

private struct SettingsPageListRow: View {
    let page: SettingsPage
    let isSelected: Bool

    var body: some View {
        Label {
            Text(page.title)
                .fontWeight(isSelected ? .semibold : nil)
        } icon: {
            Image(systemName: page.systemImage)
                .accessibilityHidden(true)
        }
        .foregroundStyle(isSelected ? Color.boardifyPaper : Color.boardifyInk)
    }
}
#endif

// MARK: - Appearance

/// Light, dark or as the system says; kept per device.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    static let storageKey = "appearance.preference"

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .system: LocalizedStringResource("Wie das System", comment: "Appearance choice in the settings: follow the device's light or dark mode.")
        case .light: LocalizedStringResource("Hell", comment: "Appearance choice in the settings: always light.")
        case .dark: LocalizedStringResource("Dunkel", comment: "Appearance choice in the settings: always dark.")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

extension View {
    /// Shows the scene in the appearance chosen in the settings.
    func boardifyAppearance() -> some View {
        modifier(BoardifyAppearanceModifier())
    }
}

private struct BoardifyAppearanceModifier: ViewModifier {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    func body(content: Content) -> some View {
        content.preferredColorScheme(appearance.colorScheme)
    }
}

/// „Erscheinungsbild“: one choice out of three, each a row with a check mark.
struct SettingsAppearanceSection: View {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Gilt für Starboard auf diesem Gerät. Widgets folgen weiter dem System.")
                .font(.footnote)
                .foregroundStyle(.boardifyInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
            ForEach(AppAppearance.allCases) { choice in
                Button {
                    appearance = choice
                } label: {
                    HStack(spacing: 10) {
                        Text(choice.title)
                            .font(.boardifyRowTitle)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: "checkmark")
                            .font(.body.weight(.semibold))
                            .opacity(appearance == choice ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .boardifySheetRow()
                .accessibilityAddTraits(appearance == choice ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - About

/// „Über Starboard“: the version and build of this app, to name when something is asked, and
/// the ways to rate Starboard or write to its developer.
struct SettingsAboutSection: View {
    static let supportAddress = "support@buildingvibes.de"
    @State private var showsLicenses = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsValueRow(
                title: Text("Version", comment: "Row on the About page of the settings: the app's version number."),
                value: Self.info("CFBundleShortVersionString")
            )
            SettingsValueRow(
                title: Text("Build", comment: "Row on the About page of the settings: the app's build number."),
                value: Self.info("CFBundleVersion")
            )
            if let reviewURL = Self.reviewURL {
                SettingsLinkRow(
                    title: Text("Im App Store bewerten", comment: "Link on the About page of the settings: opens the App Store to write a rating."),
                    detail: nil,
                    destination: reviewURL
                )
            }
            if let feedbackURL = Self.feedbackURL {
                SettingsLinkRow(
                    title: Text("Feedback senden", comment: "Link on the About page of the settings: writes an email to the developer."),
                    // Shown, so the address can be copied where no mail app is set up.
                    detail: Self.supportAddress,
                    destination: feedbackURL
                )
            }
            SettingsSheetRow(
                title: Text("Open-Source-Lizenzen", comment: "Row on the About page of the settings: opens the license of the app and the open-source licenses of the code inside it.")
            ) {
                showsLicenses = true
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .sheet(isPresented: $showsLicenses) {
            ThirdPartyLicensesView()
        }
    }

    private static func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "–"
    }

    /// The App Store page of Starboard, opened at its rating form.
    static let reviewURL = URL(string: "https://apps.apple.com/app/id\(BuildInfo.appStoreID)?action=write-review")

    /// A mail to the developer whose subject names this version and build.
    static var feedbackURL: URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = supportAddress
        components.queryItems = [
            URLQueryItem(name: "subject", value: "Starboard \(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))")
        ]
        return components.url
    }
}

#if DEBUG
#Preview("Über Starboard") {
    SettingsAboutSection()
        .padding()
        .frame(width: 420)
        .background(.boardifyPaper)
}

#Preview("About Starboard – English, large text") {
    SettingsAboutSection()
        .padding()
        .frame(width: 390)
        .background(.boardifyPaper)
        .environment(\.locale, Locale(identifier: "en"))
        .dynamicTypeSize(.accessibility2)
}
#endif

/// A row that leaves the app: to the App Store or to the mail app.
private struct SettingsLinkRow: View {
    let title: Text
    let detail: String?
    let destination: URL

    var body: some View {
        Link(destination: destination) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    title
                        .font(.boardifyRowTitle)
                    if let detail {
                        Text(verbatim: detail)
                            .font(.footnote)
                            .foregroundStyle(.boardifyInkSecondary)
                            .textSelection(.enabled)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.boardifyInkSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .boardifySheetRow()
        #if os(macOS)
        .pointerStyle(.link)
        #endif
    }
}

/// A row that opens a sheet inside the app.
private struct SettingsSheetRow: View {
    let title: Text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                title
                    .font(.boardifyRowTitle)
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.boardifyInkSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .boardifySheetRow()
    }
}

private struct SettingsValueRow: View {
    let title: Text
    let value: String

    var body: some View {
        HStack(spacing: 10) {
            title
                .font(.boardifyRowTitle)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.boardifyInkSecondary)
                .textSelection(.enabled)
        }
        .boardifySheetRow()
        .accessibilityElement(children: .combine)
    }
}
