import Foundation
import Testing
@testable import BoardifyCore

struct WorkspaceScopeTests {
    @Test("a scope survives its text form", arguments: [WorkspaceStoreKind.local, .cloud])
    func scopeRoundTrip(kind: WorkspaceStoreKind) {
        let scope = WorkspaceScope(kind: kind, workspaceID: UUID())

        #expect(WorkspaceScope(scope.stringValue) == scope)
    }

    @Test("the text form names the profile kind before the workspace id")
    func textFormNamesProfileKind() {
        let id = UUID()

        #expect(WorkspaceScope(kind: .local, workspaceID: id).stringValue == "local.\(id.uuidString)")
        #expect(WorkspaceScope(kind: .cloud, workspaceID: id).stringValue == "apple.\(id.uuidString)")
    }

    @Test(
        "malformed scope text yields no scope",
        arguments: ["", "local", "local.", "apple.nope", "team.\(UUID().uuidString)", "local.\(UUID().uuidString).x", " local.\(UUID().uuidString)"]
    )
    func malformedScopeTextIsRejected(_ text: String) {
        #expect(WorkspaceScope(text) == nil)
    }

    @Test("an entity id survives its text form and keeps its scope")
    func entityIDRoundTrip() {
        let scope = WorkspaceScope(kind: .cloud, workspaceID: UUID())
        let entityID = ScopedEntityID(scope: scope, id: UUID())

        let parsed = ScopedEntityID(entityID.stringValue)

        #expect(parsed == entityID)
        #expect(parsed?.scope == scope)
        #expect(entityID.stringValue == "\(scope.stringValue):\(entityID.id.uuidString)")
    }

    @Test(
        "malformed entity id text yields no id",
        arguments: [
            "",
            "apple.\(UUID().uuidString)",
            "apple.\(UUID().uuidString):",
            "apple.\(UUID().uuidString):nope",
            "apple.nope:\(UUID().uuidString)",
            "apple.\(UUID().uuidString):\(UUID().uuidString):\(UUID().uuidString)",
        ]
    )
    func malformedEntityIDTextIsRejected(_ text: String) {
        #expect(ScopedEntityID(text) == nil)
    }

    @Test("a session starts in the scope of its bootstrapped local profile")
    @MainActor
    func sessionStartsInLocalProfileScope() throws {
        let harness = try BoardSessionTestHarness()
        let localProfile = try harness.session.repositories.loadActiveLocalProfile()

        #expect(harness.session.activeScope == WorkspaceScope(kind: .local, workspaceID: localProfile.id))
    }

    @Test("opening the Apple workspace switches to the scope of its canonical profile")
    @MainActor
    func appleActivationRecordsCanonicalScope() async throws {
        let harness = try BoardSessionTestHarness()
        let profile = AppleWorkspaceProfile(displayName: "Apple")

        _ = try await harness.session.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: ScopeCanonicalGateway(profile: profile))
        )

        #expect(harness.session.activeScope == WorkspaceScope(kind: .cloud, workspaceID: profile.id))
    }

    @Test("returning to the local workspace restores the local profile scope")
    @MainActor
    func localActivationRestoresLocalScope() async throws {
        let harness = try BoardSessionTestHarness()
        let localScope = harness.session.activeScope
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        _ = try await harness.session.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: ScopeCanonicalGateway(profile: profile))
        )

        try harness.session.activateLocalWorkspace()

        #expect(localScope != nil)
        #expect(harness.session.activeScope == localScope)
    }
}

private actor ScopeCanonicalGateway: CanonicalAppleWorkspaceGateway {
    private var record: CanonicalAppleWorkspaceRecord

    init(profile: AppleWorkspaceProfile) {
        record = .from(profile)
    }

    func fetchCanonicalRecord() -> CanonicalAppleWorkspaceRecord? {
        record
    }

    func saveCanonicalRecord(
        _ record: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) throws -> CanonicalAppleWorkspaceRecord {
        throw CanonicalAppleWorkspaceGatewayError.other
    }

    func updateCanonicalTransferStatus(
        expectedProfileID: UUID,
        expectedStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        to newStatus: ProfileTransferStatus,
        transferSourceFingerprint: WorkspaceSnapshotFingerprint?,
        transferClaimID: UUID?,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord {
        guard record.profileID == expectedProfileID.uuidString,
              record.transferStatus == expectedStatus.rawValue,
              record.transferSourceFingerprint == expectedFingerprint?.rawValue,
              record.transferClaimID == expectedClaimID?.uuidString
        else {
            throw CanonicalAppleWorkspaceGatewayError.serverRecordChanged
        }
        record.transferStatus = newStatus.rawValue
        record.transferSourceFingerprint = transferSourceFingerprint?.rawValue
        record.transferClaimID = transferClaimID?.uuidString
        record.modifiedAt = modifiedAt
        return record
    }
}
