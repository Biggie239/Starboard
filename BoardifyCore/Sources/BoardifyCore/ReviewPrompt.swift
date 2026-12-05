import Foundation
import Observation

/// What this device remembers about asking for an App Store rating. It stays on the device:
/// a rating is asked for per device, never synced and never part of a backup.
public struct ReviewPromptState: Equatable, Sendable {
    /// When this device first used the version in `firstUseVersion`; the clock for the waiting time.
    public var firstUseAt: Date?
    /// The version whose first use `firstUseAt` records; a new version starts the clock again.
    public var firstUseVersion: String?
    /// Tasks completed in the app since the last request (or since the first use).
    public var completionsSinceRequest: Int
    /// The app version that last asked; each version asks at most once.
    public var lastRequestedVersion: String?

    public init(
        firstUseAt: Date? = nil,
        firstUseVersion: String? = nil,
        completionsSinceRequest: Int = 0,
        lastRequestedVersion: String? = nil
    ) {
        self.firstUseAt = firstUseAt
        self.firstUseVersion = firstUseVersion
        self.completionsSinceRequest = completionsSinceRequest
        self.lastRequestedVersion = lastRequestedVersion
    }
}

/// When Starboard asks for a rating: after a few tasks were done in the app, not in the first
/// days of a version and at most once per version. The system dialog decides itself whether it shows, and
/// shows at most three times a year (App Review Guideline 5.6.1).
public enum ReviewPromptPolicy {
    public static let completionsBeforeRequest = 5
    public static let minimumUse: TimeInterval = 3 * 24 * 60 * 60

    public static func isDue(_ state: ReviewPromptState, appVersion: String, now: Date) -> Bool {
        guard let firstUseAt = state.firstUseAt,
              state.firstUseVersion == appVersion,
              state.lastRequestedVersion != appVersion,
              state.completionsSinceRequest >= completionsBeforeRequest
        else {
            return false
        }
        return now.timeIntervalSince(firstUseAt) >= minimumUse
    }
}

@MainActor
public protocol ReviewPromptStoring: AnyObject {
    var state: ReviewPromptState { get set }
}

@MainActor
public final class MemoryReviewPromptStore: ReviewPromptStoring {
    public var state: ReviewPromptState

    public init(state: ReviewPromptState = ReviewPromptState()) {
        self.state = state
    }
}

@MainActor
public final class UserDefaultsReviewPromptStore: ReviewPromptStoring {
    private enum Key {
        static let firstUseAt = "boardify.review.firstUseAt"
        static let firstUseVersion = "boardify.review.firstUseVersion"
        static let completions = "boardify.review.completionsSinceRequest"
        static let lastRequestedVersion = "boardify.review.lastRequestedVersion"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var state: ReviewPromptState {
        get {
            ReviewPromptState(
                firstUseAt: defaults.object(forKey: Key.firstUseAt) as? Date,
                firstUseVersion: defaults.string(forKey: Key.firstUseVersion),
                completionsSinceRequest: defaults.integer(forKey: Key.completions),
                lastRequestedVersion: defaults.string(forKey: Key.lastRequestedVersion)
            )
        }
        set {
            defaults.set(newValue.firstUseAt, forKey: Key.firstUseAt)
            defaults.set(newValue.firstUseVersion, forKey: Key.firstUseVersion)
            defaults.set(newValue.completionsSinceRequest, forKey: Key.completions)
            defaults.set(newValue.lastRequestedVersion, forKey: Key.lastRequestedVersion)
        }
    }
}

/// Counts the tasks completed in the app and says when a window shall ask for a rating.
/// One for the app; the window that shows the request reports it as handled.
@MainActor
@Observable
public final class ReviewPromptController {
    /// A window shall ask the system for the rating dialog now.
    public private(set) var isRequestPending = false

    @ObservationIgnored private let store: ReviewPromptStoring
    @ObservationIgnored private let appVersion: String
    @ObservationIgnored private let now: () -> Date

    public init(store: ReviewPromptStoring, appVersion: String, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.appVersion = appVersion
        self.now = now
        // The first start of each version starts its waiting time; a later start keeps it.
        var state = store.state
        if state.firstUseAt == nil || state.firstUseVersion != appVersion {
            state.firstUseAt = now()
            state.firstUseVersion = appVersion
            store.state = state
        }
    }

    /// A task was completed by the user in the app: on the board, in its detail or in Today.
    /// Siri, widgets and shortcuts do not count, the app is not in front then.
    public func taskWasCompleted() {
        var state = store.state
        state.completionsSinceRequest += 1
        if ReviewPromptPolicy.isDue(state, appVersion: appVersion, now: now()) {
            // Marked before the dialog shows: an app quit in between does not ask twice.
            state.completionsSinceRequest = 0
            state.lastRequestedVersion = appVersion
            isRequestPending = true
        }
        store.state = state
    }

    /// A window has asked the system; the other windows do not ask again.
    public func requestWasHandled() {
        isRequestPending = false
    }
}
