import Foundation

/// The pages of the first-launch onboarding and how the user moves through them.
public struct OnboardingFlow: Equatable, Sendable {
    public enum Page: Int, CaseIterable, Sendable {
        case welcome
        case projects
        case today
        case notesAndCalendar
        case profile
    }

    /// Set once the onboarding has ended on this device, whichever way.
    public static let completedDefaultsKey = "BoardifyOnboardingCompleted"

    #if DEBUG
    public static let resetLaunchArgument = "BoardifyResetOnboarding"

    /// A debug build started with `-BoardifyResetOnboarding YES` forgets that the onboarding
    /// has ended, so it shows once more and can be ended for real. Overriding the stored value
    /// with a launch argument would not do: the argument outranks whatever the app stores, and
    /// the onboarding would never close.
    public static func resetIfRequested(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        defaults: UserDefaults = .standard
    ) {
        guard let index = arguments.firstIndex(of: "-\(resetLaunchArgument)"),
              arguments.indices.contains(index + 1),
              arguments[index + 1] == "YES"
        else { return }
        defaults.removeObject(forKey: completedDefaultsKey)
    }
    #endif

    public private(set) var page: Page

    public init(page: Page = .welcome) {
        self.page = page
    }

    public var pageCount: Int { Page.allCases.count }
    /// 1-based, for "page x of n".
    public var pageNumber: Int { page.rawValue + 1 }
    public var canGoBack: Bool { page != .welcome }
    /// The profile page is where skipping leads, so it offers none.
    public var canSkip: Bool { page != .profile }
    public var isLastPage: Bool { page == .profile }

    public mutating func next() {
        guard let following = Page(rawValue: page.rawValue + 1) else { return }
        page = following
    }

    public mutating func back() {
        guard let previous = Page(rawValue: page.rawValue - 1) else { return }
        page = previous
    }

    /// Skipping never skips the choice of where the data lives.
    public mutating func skip() {
        page = .profile
    }

    public mutating func show(_ page: Page) {
        self.page = page
    }
}
