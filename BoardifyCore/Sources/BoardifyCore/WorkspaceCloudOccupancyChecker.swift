import CloudKit
import Foundation

public enum WorkspaceCloudOccupancy: Equatable, Sendable {
    case empty
    case occupied
}

public protocol WorkspaceCloudOccupancyChecking: Sendable {
    func currentOccupancy() async throws -> WorkspaceCloudOccupancy
}

struct WorkspaceCloudZoneChangeCursor: @unchecked Sendable {
    fileprivate let cloudKitToken: CKServerChangeToken?
    let testingIdentifier: Int?

    fileprivate init(cloudKitToken: CKServerChangeToken) {
        self.cloudKitToken = cloudKitToken
        testingIdentifier = nil
    }

    static func testing(_ identifier: Int) -> Self {
        Self(cloudKitToken: nil, testingIdentifier: identifier)
    }

    private init(
        cloudKitToken: CKServerChangeToken?,
        testingIdentifier: Int?
    ) {
        self.cloudKitToken = cloudKitToken
        self.testingIdentifier = testingIdentifier
    }
}

struct WorkspaceCloudZoneChangePage: Sendable {
    let modifications: [String: String]
    let deletedRecordNames: [String]
    let nextCursor: WorkspaceCloudZoneChangeCursor?
    let moreComing: Bool

    init(
        modifications: [String: String] = [:],
        deletedRecordNames: [String] = [],
        nextCursor: WorkspaceCloudZoneChangeCursor? = nil,
        moreComing: Bool = false
    ) {
        self.modifications = modifications
        self.deletedRecordNames = deletedRecordNames
        self.nextCursor = nextCursor
        self.moreComing = moreComing
    }
}

public actor CloudKitWorkspaceOccupancyChecker:
    WorkspaceCloudOccupancyChecking
{
    static let defaultContainerIdentifier =
        BuildInfo.cloudKitContainerIdentifier
    static let coreDataZoneName = "com.apple.coredata.cloudkit.zone"

    static let workspaceRecordTypes: Set<String> = [
        "CD_Project",
        "CD_BoardColumn",
        "CD_BoardTask",
        "CD_Subtask",
        "CD_Tag",
        "CD_TaskTag",
        "CD_NoteTag",
        "CD_Note",
        "CD_CalendarEvent",
        "CD_Attachment",
    ]

    private let fetchPage: @Sendable (
        WorkspaceCloudZoneChangeCursor?
    ) async throws -> WorkspaceCloudZoneChangePage

    public init() {
        let database = CKContainer(
            identifier: Self.defaultContainerIdentifier
        ).privateCloudDatabase
        let zoneID = CKRecordZone.ID(
            zoneName: Self.coreDataZoneName,
            ownerName: CKCurrentUserDefaultName
        )
        fetchPage = { cursor in
            do {
                let result = try await database.recordZoneChanges(
                    inZoneWith: zoneID,
                    since: cursor?.cloudKitToken,
                    desiredKeys: []
                )
                var modifications: [String: String] = [:]
                for (recordID, modificationResult) in
                    result.modificationResultsByID
                {
                    let modification = try modificationResult.get()
                    modifications[recordID.recordName] =
                        modification.record.recordType
                }
                return WorkspaceCloudZoneChangePage(
                    modifications: modifications,
                    deletedRecordNames: result.deletions.map {
                        $0.recordID.recordName
                    },
                    nextCursor: WorkspaceCloudZoneChangeCursor(
                        cloudKitToken: result.changeToken
                    ),
                    moreComing: result.moreComing
                )
            } catch let error as CanonicalAppleWorkspaceGatewayError {
                throw error
            } catch let error as CKError {
                throw CloudKitCanonicalAppleWorkspaceGateway.classify(
                    error.code
                )
            } catch {
                throw CanonicalAppleWorkspaceGatewayError.other
            }
        }
    }

    init(
        fetchPage: @escaping @Sendable (
            WorkspaceCloudZoneChangeCursor?
        ) async throws -> WorkspaceCloudZoneChangePage
    ) {
        self.fetchPage = fetchPage
    }

    public func currentOccupancy() async throws -> WorkspaceCloudOccupancy {
        let currentRecordTypes = try await fetchCurrentRecordTypes()
        return currentRecordTypes.isDisjoint(with: Self.workspaceRecordTypes)
            ? .empty
            : .occupied
    }

    private func fetchCurrentRecordTypes() async throws -> Set<String> {
        // Starting without a token rebuilds the complete current server state
        // instead of trusting a local SwiftData cache or a CloudKit query index.
        var recordsByName: [String: String] = [:]
        var cursor: WorkspaceCloudZoneChangeCursor?

        while true {
            let page = try await fetchPage(cursor)
            for (recordName, recordType) in page.modifications {
                recordsByName[recordName] = recordType
            }
            for recordName in page.deletedRecordNames {
                recordsByName[recordName] = nil
            }
            guard page.moreComing else { break }
            guard let nextCursor = page.nextCursor else {
                throw CanonicalAppleWorkspaceGatewayError.other
            }
            cursor = nextCursor
        }

        return Set(recordsByName.values)
    }
}
