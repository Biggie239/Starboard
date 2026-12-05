import Foundation

/// Which Starboard installation is running: the App Store app or the development variant
/// "Starboard Dev" that only Debug builds use (M9, decision E9). The variant keeps its own app
/// group and keychain items, so a probe build never reads or changes the data of the App Store
/// app on the same device. Both use the same CloudKit container; the Debug entitlements pick its
/// Development environment.
public enum BuildIdentity: Equatable, Sendable {
    case store
    case development

    static let storeBundlePrefix = "com.buildingvibes.boardify"
    static let developmentBundlePrefix = "com.buildingvibes.boardify.dev"

    /// The identity of the running app or widget.
    public static let current = resolve(bundleIdentifier: Bundle.main.bundleIdentifier)

    /// Only the two development bundles count as the variant; anything else, such as a test
    /// runner, stays on the store identifiers that 1.x installations already use.
    public static func resolve(bundleIdentifier: String?) -> BuildIdentity {
        switch bundleIdentifier {
        case developmentBundlePrefix, developmentBundlePrefix + ".widget":
            .development
        default:
            .store
        }
    }

    public var appGroupIdentifier: String {
        "group." + bundlePrefix
    }

    /// The URL scheme the app registers for links from outside; `BOARDIFY_PUBLIC_URL_SCHEME` in
    /// the project carries the same values.
    public var publicURLScheme: String {
        switch self {
        case .store: "starboard"
        case .development: "starboard-dev"
        }
    }

    /// The keychain service for `name`, separate per identity.
    public func keychainService(_ name: String) -> String {
        bundlePrefix + "." + name
    }

    private var bundlePrefix: String {
        switch self {
        case .store: Self.storeBundlePrefix
        case .development: Self.developmentBundlePrefix
        }
    }
}
