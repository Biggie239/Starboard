import Foundation

public struct WorkspaceContentSummary: Equatable, Sendable {
    public let projects: Int
    public let boardColumns: Int
    public let tasks: Int
    public let subtasks: Int
    public let tags: Int
    public let taskTags: Int
    public let noteTags: Int
    public let notes: Int
    public let calendarEvents: Int
    public let attachments: Int

    public init(
        projects: Int,
        boardColumns: Int,
        tasks: Int,
        subtasks: Int,
        tags: Int,
        taskTags: Int,
        noteTags: Int,
        notes: Int,
        calendarEvents: Int,
        attachments: Int
    ) {
        self.projects = projects
        self.boardColumns = boardColumns
        self.tasks = tasks
        self.subtasks = subtasks
        self.tags = tags
        self.taskTags = taskTags
        self.noteTags = noteTags
        self.notes = notes
        self.calendarEvents = calendarEvents
        self.attachments = attachments
    }

    public init(snapshot: WorkspaceSnapshot) {
        self.init(
            projects: snapshot.projects.count,
            boardColumns: snapshot.boardColumns.count,
            tasks: snapshot.tasks.count,
            subtasks: snapshot.subtasks.count,
            tags: snapshot.tags.count,
            taskTags: snapshot.taskTags.count,
            noteTags: snapshot.noteTags.count,
            notes: snapshot.notes.count,
            calendarEvents: snapshot.calendarEvents.count,
            attachments: snapshot.attachments.count
        )
    }

    public var totalCount: Int {
        projects
            + boardColumns
            + tasks
            + subtasks
            + tags
            + taskTags
            + noteTags
            + notes
            + calendarEvents
            + attachments
    }

    public var isEmpty: Bool {
        totalCount == 0
    }
}

public enum WorkspaceTransferPreflightDecision: Equatable, Sendable {
    case resumeCopy(localTotalCount: Int, cloudTotalCount: Int)
    case copySourceChanged(localTotalCount: Int, cloudTotalCount: Int)
    case alreadyCopied(localTotalCount: Int, cloudTotalCount: Int)
    case alreadyStartedWithoutCopy(localTotalCount: Int, cloudTotalCount: Int)
    case adoptExistingCloud(localTotalCount: Int, cloudTotalCount: Int)
    case openEmptyCloud(localTotalCount: Int, cloudTotalCount: Int)
    case offerCopy(localTotalCount: Int, cloudTotalCount: Int)
}

public struct WorkspaceTransferPreflight: Equatable, Sendable {
    public let localSummary: WorkspaceContentSummary
    public let cloudSummary: WorkspaceContentSummary
    public let decision: WorkspaceTransferPreflightDecision

    public init(
        localSummary: WorkspaceContentSummary,
        cloudSummary: WorkspaceContentSummary,
        decision: WorkspaceTransferPreflightDecision
    ) {
        self.localSummary = localSummary
        self.cloudSummary = cloudSummary
        self.decision = decision
    }

    public static func evaluate(
        local: WorkspaceSnapshot,
        cloud: WorkspaceSnapshot,
        appleProfile: AppleWorkspaceProfile
    ) throws -> Self {
        let localSummary = WorkspaceContentSummary(snapshot: local)
        let cloudSummary = WorkspaceContentSummary(snapshot: cloud)
        let localTotalCount = localSummary.totalCount
        let cloudTotalCount = cloudSummary.totalCount

        let decision: WorkspaceTransferPreflightDecision
        switch appleProfile.transferStatus {
        case .copyingLocalWorkspace:
            if let fingerprint = appleProfile.transferSourceFingerprint,
               try fingerprint.matches(local) {
                decision = .resumeCopy(localTotalCount: localTotalCount, cloudTotalCount: cloudTotalCount)
            } else {
                decision = .copySourceChanged(localTotalCount: localTotalCount, cloudTotalCount: cloudTotalCount)
            }
        case .copiedLocalWorkspace:
            decision = .alreadyCopied(
                localTotalCount: localTotalCount,
                cloudTotalCount: cloudTotalCount
            )
        case .startedWithoutCopy:
            decision = .alreadyStartedWithoutCopy(
                localTotalCount: localTotalCount,
                cloudTotalCount: cloudTotalCount
            )
        case .undecided:
            if cloudSummary.isEmpty == false {
                decision = .adoptExistingCloud(
                    localTotalCount: localTotalCount,
                    cloudTotalCount: cloudTotalCount
                )
            } else if localSummary.isEmpty {
                decision = .openEmptyCloud(
                    localTotalCount: localTotalCount,
                    cloudTotalCount: cloudTotalCount
                )
            } else {
                decision = .offerCopy(
                    localTotalCount: localTotalCount,
                    cloudTotalCount: cloudTotalCount
                )
            }
        }

        return Self(
            localSummary: localSummary,
            cloudSummary: cloudSummary,
            decision: decision
        )
    }
}
