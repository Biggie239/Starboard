import Foundation
import SwiftData

public enum ActiveWorkspaceProfileKind: Equatable, Sendable {
    case local
    case apple
}

public enum ActiveWorkspaceProfileDisplayName: Equatable, Sendable {
    case systemDefaultLocal
    case custom(String)
}

public struct ActiveWorkspaceProfile: Equatable, Sendable {
    public let kind: ActiveWorkspaceProfileKind
    public let id: UUID
    public let name: ActiveWorkspaceProfileDisplayName
    public let imageData: Data?

    public init(
        kind: ActiveWorkspaceProfileKind,
        id: UUID,
        name: ActiveWorkspaceProfileDisplayName,
        imageData: Data? = nil
    ) {
        self.kind = kind
        self.id = id
        self.name = name
        self.imageData = imageData
    }

    /// Presents the profile name for UI. Pass the localized system default from the app catalog.
    public func presentedDisplayName(localizedSystemDefault: String) -> String {
        switch name {
        case .systemDefaultLocal:
            localizedSystemDefault
        case let .custom(customName):
            customName
        }
    }
}

public enum ActiveWorkspaceProfileError: Error, Equatable, Sendable {
    case profileMissing
    case multipleProfiles(count: Int)
    case appleWorkspaceMissing
}

enum LocalProfileBootstrapDisplayName: Equatable, Sendable {
    case systemDefault
    case custom(String)
}

/// Compatibility for stores created before `usesSystemDefaultDisplayName` existed.
///
/// `nil` means the row predates the typed flag. Those rows are adopted as system default
/// only when the stored text matches the known bootstrap artifacts. An explicit `false`
/// keeps a deliberate custom name—even when it equals “Lokales Profil”.
enum LocalProfileDisplayNameCompatibility {
    static let legacyGermanBootstrapName = "Lokales Profil"
    static let legacySentinelBootstrapName = "boardify.system.localProfile"

    static func shouldAdoptAsSystemDefault(_ profile: Profile) -> Bool {
        guard profile.usesSystemDefaultDisplayName == nil else { return false }
        return profile.displayName == legacyGermanBootstrapName
            || profile.displayName == legacySentinelBootstrapName
            || profile.displayName.isEmpty
    }
}
