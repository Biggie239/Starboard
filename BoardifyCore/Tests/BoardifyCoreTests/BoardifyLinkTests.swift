import Foundation
import Testing
@testable import BoardifyCore

struct BoardifyLinkTests {
    private let scope = WorkspaceScope(kind: .cloud, workspaceID: UUID())
    private let taskID = UUID()

    @Test("the Today link reads back as Today")
    func todayLinkRoundTrips() throws {
        let url = try #require(BoardifyLink.today.url)

        #expect(url.absoluteString == "boardify://today")
        #expect(BoardifyLink(url: url) == .today)
    }

    @Test("a task link carries the task and its workspace and reads back unchanged")
    func taskLinkRoundTrips() throws {
        let url = try #require(BoardifyLink.task(id: taskID, scope: scope).url)

        #expect(url.absoluteString == "boardify://task/\(taskID.uuidString)?scope=\(scope.stringValue)")
        #expect(BoardifyLink(url: url) == .task(id: taskID, scope: scope))
    }

    @Test("the public starboard links read like the widget links", arguments: ["starboard://today", "STARBOARD://today"])
    func publicTodayLinkOpensToday(text: String) throws {
        let url = try #require(URL(string: text))

        #expect(BoardifyLink(url: url) == .today)
    }

    @Test("a public starboard task link leads to the task")
    func publicTaskLinkReadsBack() throws {
        let url = try #require(URL(string: "starboard://task/\(taskID.uuidString)?scope=\(scope.stringValue)"))

        #expect(BoardifyLink(url: url) == .task(id: taskID, scope: scope))
    }

    /// "Starboard Dev" registers its own public scheme (M9, decision E9); its links must reach
    /// the task like those of the App Store app.
    @Test("a task link of the development variant leads to the task")
    func developmentTaskLinkReadsBack() throws {
        let scheme = BuildIdentity.development.publicURLScheme
        let url = try #require(URL(string: "\(scheme)://task/\(taskID.uuidString)?scope=\(scope.stringValue)"))

        #expect(BoardifyLink(url: url) == .task(id: taskID, scope: scope))
    }

    @Test("links with a wrong scheme, path, id or scope open Today", arguments: [
        "https://today",
        "boardify://task",
        "boardify://task/not-a-uuid?scope=local.8B2C2F4E-4F4B-4E8E-9D55-3E3C1A7F4B10",
        "boardify://task/8B2C2F4E-4F4B-4E8E-9D55-3E3C1A7F4B10",
        "boardify://task/8B2C2F4E-4F4B-4E8E-9D55-3E3C1A7F4B10?scope=elsewhere.8B2C2F4E-4F4B-4E8E-9D55-3E3C1A7F4B10",
        "boardify://task/8B2C2F4E-4F4B-4E8E-9D55-3E3C1A7F4B10/extra?scope=local.8B2C2F4E-4F4B-4E8E-9D55-3E3C1A7F4B10",
        "boardify://project/8B2C2F4E-4F4B-4E8E-9D55-3E3C1A7F4B10",
        "starboard-dev://task/not-a-uuid?scope=local.8B2C2F4E-4F4B-4E8E-9D55-3E3C1A7F4B10",
        "starboard-devx://task/8B2C2F4E-4F4B-4E8E-9D55-3E3C1A7F4B10?scope=local.8B2C2F4E-4F4B-4E8E-9D55-3E3C1A7F4B10",
    ])
    func unknownLinksOpenToday(text: String) throws {
        let url = try #require(URL(string: text))

        #expect(BoardifyLink(url: url) == .today)
    }

    @Test("a task link leads to the task only in the workspace it came from")
    func taskLinkLeadsToTaskOnlyInItsWorkspace() {
        let link = BoardifyLink.task(id: taskID, scope: scope)
        let otherWorkspace = WorkspaceScope(kind: .local, workspaceID: scope.workspaceID)

        #expect(link.destination(in: scope) == .task(taskID))
        #expect(link.destination(in: otherWorkspace) == .today)
        #expect(link.destination(in: nil) == .today)
        #expect(BoardifyLink.today.destination(in: scope) == .today)
    }
}
