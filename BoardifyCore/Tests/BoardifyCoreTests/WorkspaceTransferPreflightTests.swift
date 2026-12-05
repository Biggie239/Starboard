import Foundation
import Testing
@testable import BoardifyCore

struct WorkspaceTransferPreflightTests {
    @Test("counts every snapshot collection exactly and excludes attachment bytes")
    func contentSummaryCountsAllSnapshotCollections() {
        let snapshot = makeSnapshot(
            projects: 2,
            boardColumns: 3,
            tasks: 5,
            subtasks: 7,
            tags: 11,
            taskTags: 13,
            noteTags: 29,
            notes: 17,
            calendarEvents: 19,
            attachments: 23
        )

        let summary = WorkspaceContentSummary(snapshot: snapshot)

        #expect(summary.projects == 2)
        #expect(summary.boardColumns == 3)
        #expect(summary.tasks == 5)
        #expect(summary.subtasks == 7)
        #expect(summary.tags == 11)
        #expect(summary.taskTags == 13)
        #expect(summary.noteTags == 29)
        #expect(summary.notes == 17)
        #expect(summary.calendarEvents == 19)
        #expect(summary.attachments == 23)
        #expect(summary.totalCount == 129)
        #expect(summary.isEmpty == false)
        #expect(WorkspaceContentSummary(snapshot: makeSnapshot()).isEmpty)
        #expect(WorkspaceContentSummary(snapshot: makeSnapshot()).totalCount == 0)
    }

    @Test("evaluation returns both summaries and diagnostic total counts")
    func evaluationReturnsSummariesAndDecisionCounts() throws {
        let local = makeSnapshot(projects: 2, notes: 1)
        let cloud = makeSnapshot(attachments: 3)
        let profile = makeProfile(status: .undecided)

        let result = try WorkspaceTransferPreflight.evaluate(
            local: local,
            cloud: cloud,
            appleProfile: profile
        )

        #expect(result.localSummary == WorkspaceContentSummary(
            projects: 2,
            boardColumns: 0,
            tasks: 0,
            subtasks: 0,
            tags: 0,
            taskTags: 0,
            noteTags: 0,
            notes: 1,
            calendarEvents: 0,
            attachments: 0
        ))
        #expect(result.cloudSummary == WorkspaceContentSummary(
            projects: 0,
            boardColumns: 0,
            tasks: 0,
            subtasks: 0,
            tags: 0,
            taskTags: 0,
            noteTags: 0,
            notes: 0,
            calendarEvents: 0,
            attachments: 3
        ))
        #expect(result.decision == .adoptExistingCloud(
            localTotalCount: 3,
            cloudTotalCount: 3
        ))
    }

    @Test(
        "the complete local-cloud-status matrix follows the decision order",
        arguments: transferPreflightMatrix
    )
    fileprivate func completeDecisionMatrix(matrix: TransferPreflightMatrixCase) throws {
        let result = try evaluate(matrix)

        #expect(result.localSummary.isEmpty == matrix.localIsEmpty)
        #expect(result.cloudSummary.isEmpty == matrix.cloudIsEmpty)
        #expect(decisionKind(result.decision) == matrix.expectedDecision)

        let counts = decisionCounts(result.decision)
        #expect(counts.local == (matrix.localIsEmpty ? 0 : 1))
        #expect(counts.cloud == (matrix.cloudIsEmpty ? 0 : 1))
    }

    @Test("exactly one matrix state offers to copy the local workspace")
    func offerCopyOccursOnlyForUndecidedLocalContentAndEmptyCloud() throws {
        let offerCopyCases = try transferPreflightMatrix.filter { matrix in
            decisionKind(try evaluate(matrix).decision) == .offerCopy
        }

        #expect(offerCopyCases.count == 1)
        #expect(offerCopyCases.first?.localIsEmpty == false)
        #expect(offerCopyCases.first?.cloudIsEmpty == true)
        #expect(offerCopyCases.first?.status == ProfileTransferStatus.undecided)
    }

    @Test("a changed local source cannot resume an existing copy claim")
    func changedLocalSourceRequiresRepair() throws {
        let claimedSource = makeSnapshot(projects: 1)
        let changedLocal = makeSnapshot(projects: 1, notes: 1)
        let fingerprint = try WorkspaceSnapshotFingerprint(for: claimedSource)
        let profile = AppleWorkspaceProfile(
            displayName: "Apple-Workspace",
            transferStatus: .copyingLocalWorkspace,
            transferSourceFingerprint: fingerprint,
            createdAt: Date(timeIntervalSinceReferenceDate: 1_000),
            modifiedAt: Date(timeIntervalSinceReferenceDate: 2_000)
        )

        let result = try WorkspaceTransferPreflight.evaluate(
            local: changedLocal,
            cloud: makeSnapshot(),
            appleProfile: profile
        )

        #expect(result.decision == .copySourceChanged(localTotalCount: 2, cloudTotalCount: 0))
    }

    @Test("a stored v1 fingerprint still resumes an unchanged local source")
    func legacyV1FingerprintResumesUnchangedSource() throws {
        let local = makeSnapshot(projects: 1, notes: 1)
        let fingerprint = try WorkspaceSnapshotFingerprint.hash(
            local,
            formatVersion: WorkspaceSnapshotFingerprint.legacyFormatVersion
        )
        let profile = AppleWorkspaceProfile(
            displayName: "Apple-Workspace",
            transferStatus: .copyingLocalWorkspace,
            transferSourceFingerprint: fingerprint,
            createdAt: Date(timeIntervalSinceReferenceDate: 1_000),
            modifiedAt: Date(timeIntervalSinceReferenceDate: 2_000)
        )

        let result = try WorkspaceTransferPreflight.evaluate(
            local: local,
            cloud: makeSnapshot(attachments: 1),
            appleProfile: profile
        )

        #expect(result.decision == .resumeCopy(localTotalCount: 2, cloudTotalCount: 1))
        #expect(fingerprint.rawValue.hasPrefix("v1:"))
    }

    @Test("an unchanged local source resumes its exact copy claim")
    func unchangedLocalSourceResumesCopy() throws {
        let local = makeSnapshot(projects: 1, notes: 1)
        let fingerprint = try WorkspaceSnapshotFingerprint(for: local)
        let profile = AppleWorkspaceProfile(
            displayName: "Apple-Workspace",
            transferStatus: .copyingLocalWorkspace,
            transferSourceFingerprint: fingerprint,
            createdAt: Date(timeIntervalSinceReferenceDate: 1_000),
            modifiedAt: Date(timeIntervalSinceReferenceDate: 2_000)
        )

        let result = try WorkspaceTransferPreflight.evaluate(
            local: local,
            cloud: makeSnapshot(attachments: 1),
            appleProfile: profile
        )

        #expect(result.decision == .resumeCopy(localTotalCount: 2, cloudTotalCount: 1))
    }

    @Test("an invalid local snapshot is surfaced instead of being treated as a changed source")
    func invalidLocalSnapshotIsPropagated() {
        let duplicate = UUID()
        let date = Date(timeIntervalSinceReferenceDate: 1)
        let invalid = WorkspaceSnapshot(
            projects: [
                .init(id: duplicate, title: "A", details: nil, sortOrder: 0, isArchived: false, createdAt: date, modifiedAt: date),
                .init(id: duplicate, title: "B", details: nil, sortOrder: 1, isArchived: false, createdAt: date, modifiedAt: date),
            ],
            boardColumns: [], tasks: [], subtasks: [], tags: [], taskTags: [], noteTags: [], notes: [], calendarEvents: [], attachments: []
        )
        let profile = AppleWorkspaceProfile(displayName: "Apple", transferStatus: .copyingLocalWorkspace, transferSourceFingerprint: WorkspaceSnapshotFingerprint(rawValue: "v1:d3f44374267a287edd61f73ba96b9f889400fdb363f0c0e84cd1f3e202e5897d"))

        #expect(throws: WorkspaceSnapshotRepositoryError.duplicateID(entity: .project, id: duplicate)) {
            _ = try WorkspaceTransferPreflight.evaluate(local: invalid, cloud: makeSnapshot(), appleProfile: profile)
        }
    }
}

private struct TransferPreflightMatrixCase: CustomTestStringConvertible, Sendable {
    let localIsEmpty: Bool
    let cloudIsEmpty: Bool
    let status: ProfileTransferStatus
    let expectedDecision: ExpectedDecision

    var testDescription: String {
        "localEmpty=\(localIsEmpty),cloudEmpty=\(cloudIsEmpty),status=\(status)"
    }
}

private enum ExpectedDecision: Equatable, Sendable {
    case resumeCopy
    case copySourceChanged
    case alreadyCopied
    case alreadyStartedWithoutCopy
    case adoptExistingCloud
    case openEmptyCloud
    case offerCopy
}

private let transferPreflightMatrix: [TransferPreflightMatrixCase] = [
    .init(localIsEmpty: true, cloudIsEmpty: true, status: .copyingLocalWorkspace, expectedDecision: .copySourceChanged),
    .init(localIsEmpty: true, cloudIsEmpty: true, status: .undecided, expectedDecision: .openEmptyCloud),
    .init(localIsEmpty: true, cloudIsEmpty: true, status: .copiedLocalWorkspace, expectedDecision: .alreadyCopied),
    .init(localIsEmpty: true, cloudIsEmpty: true, status: .startedWithoutCopy, expectedDecision: .alreadyStartedWithoutCopy),
    .init(localIsEmpty: false, cloudIsEmpty: true, status: .undecided, expectedDecision: .offerCopy),
    .init(localIsEmpty: false, cloudIsEmpty: true, status: .copiedLocalWorkspace, expectedDecision: .alreadyCopied),
    .init(localIsEmpty: false, cloudIsEmpty: true, status: .startedWithoutCopy, expectedDecision: .alreadyStartedWithoutCopy),
    .init(localIsEmpty: true, cloudIsEmpty: false, status: .undecided, expectedDecision: .adoptExistingCloud),
    .init(localIsEmpty: true, cloudIsEmpty: false, status: .copiedLocalWorkspace, expectedDecision: .alreadyCopied),
    .init(localIsEmpty: true, cloudIsEmpty: false, status: .startedWithoutCopy, expectedDecision: .alreadyStartedWithoutCopy),
    .init(localIsEmpty: false, cloudIsEmpty: false, status: .undecided, expectedDecision: .adoptExistingCloud),
    .init(localIsEmpty: false, cloudIsEmpty: false, status: .copiedLocalWorkspace, expectedDecision: .alreadyCopied),
    .init(localIsEmpty: false, cloudIsEmpty: false, status: .startedWithoutCopy, expectedDecision: .alreadyStartedWithoutCopy),
]

private func evaluate(_ matrix: TransferPreflightMatrixCase) throws -> WorkspaceTransferPreflight {
    try WorkspaceTransferPreflight.evaluate(
        local: matrix.localIsEmpty ? makeSnapshot() : makeSnapshot(projects: 1),
        cloud: matrix.cloudIsEmpty ? makeSnapshot() : makeSnapshot(attachments: 1),
        appleProfile: makeProfile(status: matrix.status)
    )
}

private func decisionKind(_ decision: WorkspaceTransferPreflightDecision) -> ExpectedDecision {
    switch decision {
    case .resumeCopy:
        .resumeCopy
    case .copySourceChanged:
        .copySourceChanged
    case .alreadyCopied:
        .alreadyCopied
    case .alreadyStartedWithoutCopy:
        .alreadyStartedWithoutCopy
    case .adoptExistingCloud:
        .adoptExistingCloud
    case .openEmptyCloud:
        .openEmptyCloud
    case .offerCopy:
        .offerCopy
    }
}

private struct DecisionCounts: Equatable, Sendable {
    let local: Int
    let cloud: Int
}

private func decisionCounts(_ decision: WorkspaceTransferPreflightDecision) -> DecisionCounts {
    switch decision {
    case let .resumeCopy(localTotalCount: local, cloudTotalCount: cloud),
        let .copySourceChanged(localTotalCount: local, cloudTotalCount: cloud),
        let .alreadyCopied(localTotalCount: local, cloudTotalCount: cloud),
        let .alreadyStartedWithoutCopy(localTotalCount: local, cloudTotalCount: cloud),
        let .adoptExistingCloud(localTotalCount: local, cloudTotalCount: cloud),
        let .openEmptyCloud(localTotalCount: local, cloudTotalCount: cloud),
        let .offerCopy(localTotalCount: local, cloudTotalCount: cloud):
        DecisionCounts(local: local, cloud: cloud)
    }
}

private func makeProfile(status: ProfileTransferStatus) -> AppleWorkspaceProfile {
    AppleWorkspaceProfile(
        displayName: "Apple-Workspace",
        transferStatus: status,
        createdAt: Date(timeIntervalSinceReferenceDate: 1_000),
        modifiedAt: Date(timeIntervalSinceReferenceDate: 2_000)
    )
}

private func makeSnapshot(
    projects: Int = 0,
    boardColumns: Int = 0,
    tasks: Int = 0,
    subtasks: Int = 0,
    tags: Int = 0,
    taskTags: Int = 0,
    noteTags: Int = 0,
    notes: Int = 0,
    calendarEvents: Int = 0,
    attachments: Int = 0
) -> WorkspaceSnapshot {
    let date = Date(timeIntervalSinceReferenceDate: 100)
    let changed = Date(timeIntervalSinceReferenceDate: 200)

    return WorkspaceSnapshot(
        projects: repeated(
            ProjectValue(
                id: UUID(),
                title: "Projekt",
                details: nil,
                sortOrder: 0,
                isArchived: false,
                createdAt: date,
                modifiedAt: changed
            ),
            count: projects
        ),
        boardColumns: repeated(
            BoardColumnValue(
                id: UUID(),
                title: "Spalte",
                sortOrder: 0,
                createdAt: date,
                modifiedAt: changed,
                projectID: nil
            ),
            count: boardColumns
        ),
        tasks: repeated(
            WorkspaceTaskValue(
                id: UUID(),
                title: "Aufgabe",
                details: nil,
                priority: .none,
                dueAt: nil,
                completedAt: nil,
                sortOrder: 0,
                createdAt: date,
                modifiedAt: changed,
                projectID: nil,
                columnID: nil
            ),
            count: tasks
        ),
        subtasks: repeated(
            SubtaskValue(
                id: UUID(),
                title: "Teilaufgabe",
                isCompleted: false,
                sortOrder: 0,
                createdAt: date,
                modifiedAt: changed,
                taskID: nil
            ),
            count: subtasks
        ),
        tags: repeated(
            TagValue(
                id: UUID(),
                name: "Tag",
                colorValue: "#000000",
                createdAt: date,
                modifiedAt: changed
            ),
            count: tags
        ),
        taskTags: repeated(
            TaskTagValue(
                id: UUID(),
                createdAt: date,
                modifiedAt: changed,
                taskID: nil,
                tagID: nil
            ),
            count: taskTags
        ),
        noteTags: repeated(
            NoteTagValue(id: UUID(), createdAt: date, modifiedAt: changed, noteID: nil, tagID: nil),
            count: noteTags
        ),
        notes: repeated(
            NoteValue(
                id: UUID(),
                title: "Notiz",
                markdown: "",
                createdAt: date,
                modifiedAt: changed,
                projectID: nil
            ),
            count: notes
        ),
        calendarEvents: repeated(
            CalendarEventValue(
                id: UUID(),
                title: "Termin",
                details: nil,
                startsAt: date,
                endsAt: changed,
                isAllDay: false,
                recurrenceValue: nil,
                createdAt: date,
                modifiedAt: changed,
                projectID: nil
            ),
            count: calendarEvents
        ),
        attachments: repeated(
            AttachmentValue(
                id: UUID(),
                fileName: "datei.bin",
                mediaType: "application/octet-stream",
                byteCount: 1_024,
                checksum: "checksum",
                data: Data(repeating: 7, count: 1_024),
                createdAt: date,
                modifiedAt: changed,
                projectID: nil,
                taskID: nil,
                noteID: nil
            ),
            count: attachments
        )
    )
}

private func repeated<Value>(_ value: Value, count: Int) -> [Value] {
    Array(repeating: value, count: count)
}
