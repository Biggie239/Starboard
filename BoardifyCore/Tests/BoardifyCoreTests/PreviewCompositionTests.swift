import Foundation
import Testing
@testable import BoardifyCore

/// The preview workspace used for design review stays in its own temporary folder and in the
/// local profile, and holds the content the Today and board surfaces need to show every state.
@MainActor
struct PreviewCompositionTests {
    @Test("the preview workspace is local, in its own folder and filled around today")
    func previewWorkspaceIsFilled() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviewCompositionTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let composition = try M2AppleProfileLiveComposition.makePreview(rootDirectory: root)
        let board = composition.profileSession.repositories.board

        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Local.store").path))

        #expect(composition.profileSession.activeKind == .local)
        #expect(try board.fetchProjects().map(\.title) == [
            "Starboard Launch", "Website Relaunch", "Kundenprojekt Nordlicht", "Steuer 2026",
        ])

        let today = BoardTodayAggregator.aggregate(
            input: try board.fetchTodayInput(),
            referenceDay: Calendar.current.startOfDay(for: Date()),
            calendar: .current
        )
        #expect(today.overdue.isEmpty == false)
        #expect(today.dueToday.isEmpty == false)
        #expect(today.eventsToday.isEmpty == false)
        #expect(try board.fetchAllNotes().count == 4)
        let launchID = try #require(try board.fetchProjects().first?.id)
        #expect(try board.countTaskAttachments(inProject: launchID).values.sorted() == [1, 2])

        await composition.controller.currentRefreshTask?.value
        #expect(composition.controller.isAppleWorkspaceAccessGranted == false)
    }

    @Test("the preview workspace is filled in English on request, with the same shape")
    func previewWorkspaceInEnglish() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviewCompositionTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let board = try M2AppleProfileLiveComposition.makePreview(english: true, rootDirectory: root)
            .profileSession.repositories.board

        #expect(try board.fetchProjects().map(\.title) == [
            "Starboard Launch", "Website Relaunch", "Client Project Northlight", "Taxes 2026",
        ])
        #expect(try board.fetchAllNotes().count == 4)
        #expect(try board.fetchAllNotes().contains { $0.title == "Launch checklist" })
    }
}
