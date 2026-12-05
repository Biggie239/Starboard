import Testing
@testable import BoardifyCore

struct WorkspaceCloudOccupancyCheckerTests {
    @Test("an authoritative empty zone snapshot contains no workspace records")
    func emptyWorkspaceUsesCompleteZoneState() async throws {
        let fetcher = TestWorkspaceCloudZonePageFetcher(pages: [
            .success(.init()),
        ])
        let checker = CloudKitWorkspaceOccupancyChecker(
            fetchPage: { cursor in
                try await fetcher.fetch(after: cursor)
            }
        )

        let occupancy = try await checker.currentOccupancy()

        #expect(occupancy == .empty)
        #expect(await fetcher.requestedCursorIDs() == [nil])
    }

    @Test("workspace content on a later page proves remote occupancy")
    func laterPageWorkspaceContentIsDetected() async throws {
        let fetcher = TestWorkspaceCloudZonePageFetcher(pages: [
            .success(.init(
                modifications: ["profile": "CD_Profile"],
                nextCursor: .testing(1),
                moreComing: true
            )),
            .success(.init(
                modifications: ["task": "CD_BoardTask"]
            )),
        ])
        let checker = CloudKitWorkspaceOccupancyChecker(
            fetchPage: { cursor in
                try await fetcher.fetch(after: cursor)
            }
        )

        let occupancy = try await checker.currentOccupancy()

        #expect(occupancy == .occupied)
        #expect(await fetcher.requestedCursorIDs() == [nil, 1])
    }

    @Test("a later deletion removes an earlier workspace record from current state")
    func deletionAcrossPagesProducesCurrentEmptyState() async throws {
        let fetcher = TestWorkspaceCloudZonePageFetcher(pages: [
            .success(.init(
                modifications: ["task": "CD_BoardTask"],
                nextCursor: .testing(1),
                moreComing: true
            )),
            .success(.init(deletedRecordNames: ["task"])),
        ])
        let checker = CloudKitWorkspaceOccupancyChecker(
            fetchPage: { cursor in
                try await fetcher.fetch(after: cursor)
            }
        )

        let occupancy = try await checker.currentOccupancy()

        #expect(occupancy == .empty)
        #expect(await fetcher.requestedCursorIDs() == [nil, 1])
    }

    @Test("profile and canonical records do not count as workspace content")
    func nonContentRecordsDoNotOccupyWorkspace() async throws {
        let fetcher = TestWorkspaceCloudZonePageFetcher(pages: [
            .success(.init(modifications: [
                "profile": "CD_Profile",
                "canonical": CanonicalAppleWorkspaceRecordCodec.recordType,
            ])),
        ])
        let checker = CloudKitWorkspaceOccupancyChecker(
            fetchPage: { cursor in
                try await fetcher.fetch(after: cursor)
            }
        )

        let occupancy = try await checker.currentOccupancy()

        #expect(occupancy == .empty)
    }

    @Test("a failed later zone page never degrades to an empty result")
    func laterZonePageFailureIsPropagated() async {
        let fetcher = TestWorkspaceCloudZonePageFetcher(pages: [
            .success(.init(
                nextCursor: .testing(1),
                moreComing: true
            )),
            .failure(.networkUnavailable),
        ])
        let checker = CloudKitWorkspaceOccupancyChecker(
            fetchPage: { cursor in
                try await fetcher.fetch(after: cursor)
            }
        )

        await #expect(throws: CanonicalAppleWorkspaceGatewayError.networkUnavailable) {
            _ = try await checker.currentOccupancy()
        }
        #expect(await fetcher.requestedCursorIDs() == [nil, 1])
    }
}

private actor TestWorkspaceCloudZonePageFetcher {
    private let pages: [Result<WorkspaceCloudZoneChangePage, CanonicalAppleWorkspaceGatewayError>]
    private var index = 0
    private var cursorIDs: [Int?] = []

    init(
        pages: [Result<WorkspaceCloudZoneChangePage, CanonicalAppleWorkspaceGatewayError>]
    ) {
        self.pages = pages
    }

    func fetch(
        after cursor: WorkspaceCloudZoneChangeCursor?
    ) throws -> WorkspaceCloudZoneChangePage {
        cursorIDs.append(cursor?.testingIdentifier)
        let page = pages[index]
        index += 1
        return try page.get()
    }

    func requestedCursorIDs() -> [Int?] {
        cursorIDs
    }
}
