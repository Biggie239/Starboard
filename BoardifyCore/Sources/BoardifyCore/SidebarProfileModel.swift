import Foundation
import Observation

/// The profile at the foot of the sidebar. The newest request wins: an answer that arrives after
/// a newer request, or after the workspace changed, is dropped, so the footer never shows a
/// profile that is no longer active. Loading changes nothing in the workspace.
@MainActor
@Observable
public final class SidebarProfileModel {
    /// `nil` while loading or when the profile cannot be read, for example offline.
    public private(set) var profile: ActiveWorkspaceProfile?
    /// Known at once from the session, so the footer names the kind even without a profile.
    public private(set) var kind: ActiveWorkspaceProfileKind

    @ObservationIgnored private let load: @MainActor () async throws -> ActiveWorkspaceProfile
    @ObservationIgnored private let currentKind: @MainActor () -> ActiveWorkspaceProfileKind
    @ObservationIgnored private var latestRequest = 0

    public convenience init(composition: M2AppleProfileLiveComposition) {
        let session = composition.profileSession
        self.init(
            load: { try await composition.loadActiveProfileSummary() },
            currentKind: { session.activeKind == .local ? .local : .apple }
        )
    }

    init(
        load: @escaping @MainActor () async throws -> ActiveWorkspaceProfile,
        currentKind: @escaping @MainActor () -> ActiveWorkspaceProfileKind
    ) {
        self.load = load
        self.currentKind = currentKind
        kind = currentKind()
    }

    public func refresh() async {
        latestRequest += 1
        let request = latestRequest
        kind = currentKind()
        if profile?.kind != kind {
            // No name of the other workspace while this one loads.
            profile = nil
        }
        let loaded = try? await load()
        guard request == latestRequest else { return }
        profile = loaded
    }
}
