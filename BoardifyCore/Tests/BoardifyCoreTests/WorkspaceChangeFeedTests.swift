import Foundation
import Testing
@testable import BoardifyCore

private let defaultColumnTitles = BoardDefaultColumnTitles(first: "Offen", second: "In Arbeit", completion: "Erledigt")

struct WorkspaceChangeFeedTests {
    @Test("a saved board change is reported once, in the active scope")
    @MainActor
    func savedChangeIsReportedOnce() throws {
        let harness = try BoardSessionTestHarness()
        let feed = harness.session.changeFeed
        let before = feed.revision

        _ = try harness.createProject(title: "Projekt")

        #expect(feed.revision == before + 1)
        #expect(feed.lastEvent == WorkspaceChangeEvent(
            scope: harness.session.activeScope,
            kind: .contentChanged,
            source: .app
        ))
    }

    @Test("a refused change reports nothing")
    @MainActor
    func refusedChangeIsNotReported() throws {
        let harness = try BoardSessionTestHarness()
        let feed = harness.session.changeFeed
        let before = feed.revision

        #expect(throws: BoardRepositoryError.invalidProjectTitle) {
            try harness.board.createProject(title: "   ", details: nil, columnTitles: defaultColumnTitles)
        }

        #expect(feed.revision == before)
    }

    @Test("a change made for an integration carries that source, later changes do not")
    @MainActor
    func integrationSourceIsReportedOnlyInside() throws {
        let harness = try BoardSessionTestHarness()
        let feed = harness.session.changeFeed

        try feed.performing(as: .integration) {
            _ = try harness.createProject(title: "Aus Siri")
        }
        #expect(feed.lastEvent?.source == .integration)

        _ = try harness.createProject(title: "Aus der App")
        #expect(feed.lastEvent?.source == .app)
    }

    @Test("the source resets even when the integration change fails")
    @MainActor
    func integrationSourceResetsAfterFailure() throws {
        let harness = try BoardSessionTestHarness()
        let feed = harness.session.changeFeed

        #expect(throws: BoardRepositoryError.invalidProjectTitle) {
            try feed.performing(as: .integration) {
                _ = try harness.board.createProject(title: "", details: nil, columnTitles: defaultColumnTitles)
            }
        }
        _ = try harness.createProject(title: "Aus der App")

        #expect(feed.lastEvent?.source == .app)
    }

    @Test("switching the workspace reports a rebuild in the new scope")
    @MainActor
    func workspaceSwitchReportsRebuild() async throws {
        let harness = try BoardSessionTestHarness()
        let feed = harness.session.changeFeed
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        let before = feed.revision

        _ = try await harness.session.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: FeedCanonicalGateway(profile: profile))
        )

        #expect(feed.revision == before + 1)
        #expect(feed.lastEvent == WorkspaceChangeEvent(
            scope: WorkspaceScope(kind: .cloud, workspaceID: profile.id),
            kind: .rebuilt,
            source: .app
        ))
    }

    @Test("a finished iCloud import is reported once as a change of the cloud workspace")
    @MainActor
    func cloudImportIsReported() async throws {
        let harness = try BoardSessionTestHarness()
        let feed = harness.session.changeFeed
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        _ = try await harness.session.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: FeedCanonicalGateway(profile: profile))
        )
        let before = feed.revision

        harness.session.reportFinishedCloudImport()

        #expect(feed.revision == before + 1)
        #expect(feed.lastEvent == WorkspaceChangeEvent(
            scope: WorkspaceScope(kind: .cloud, workspaceID: profile.id),
            kind: .contentChanged,
            source: .cloudImport
        ))
    }

    @Test("an iCloud import while the local workspace is active reports nothing")
    @MainActor
    func cloudImportInLocalWorkspaceIsIgnored() throws {
        let harness = try BoardSessionTestHarness()
        let feed = harness.session.changeFeed
        let before = feed.revision

        harness.session.reportFinishedCloudImport()

        #expect(feed.revision == before)
    }

    @Test("a change through the repositories of a replaced workspace keeps that workspace's scope")
    @MainActor
    func staleRepositoriesKeepTheirScope() async throws {
        let harness = try BoardSessionTestHarness()
        let localScope = harness.session.activeScope
        let localBoard = harness.board
        let profile = AppleWorkspaceProfile(displayName: "Apple")
        _ = try await harness.session.activateCloudWorkspaceWithoutCopy(
            forProfileID: profile.id,
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: FeedCanonicalGateway(profile: profile))
        )

        _ = try localBoard.createProject(title: "Spät", details: nil, columnTitles: defaultColumnTitles)

        #expect(localScope != nil)
        #expect(harness.session.changeFeed.lastEvent?.scope == localScope)
    }

    @Test("subscribers receive every event in order")
    @MainActor
    func subscribersReceiveEventsInOrder() async throws {
        let harness = try BoardSessionTestHarness()
        let feed = harness.session.changeFeed
        var events = feed.events().makeAsyncIterator()

        _ = try harness.createProject(title: "Eins")
        try feed.performing(as: .integration) {
            _ = try harness.createProject(title: "Zwei")
        }

        #expect(await events.next()?.source == .app)
        #expect(await events.next()?.source == .integration)
    }

    @Test("a subscriber keeping only the newest event gets one event for a burst")
    @MainActor
    func newestOnlySubscriberCoalescesBursts() async throws {
        let harness = try BoardSessionTestHarness()
        let feed = harness.session.changeFeed
        var events = feed.events(bufferingPolicy: .bufferingNewest(1)).makeAsyncIterator()

        _ = try harness.createProject(title: "Eins")
        _ = try harness.createProject(title: "Zwei")
        try feed.performing(as: .integration) {
            _ = try harness.createProject(title: "Drei")
        }
        #expect(await events.next()?.source == .integration)

        _ = try harness.createProject(title: "Vier")
        #expect(await events.next()?.source == .app)
    }
}

private actor FeedCanonicalGateway: CanonicalAppleWorkspaceGateway {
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
