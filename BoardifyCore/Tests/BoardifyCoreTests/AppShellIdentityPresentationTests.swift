import Foundation
import Testing

struct AppShellIdentityPresentationTests {
    @Test("both app shells keep logout visible through temporary identity outages")
    func bothAppShellsUseStableLogoutAvailability() throws {
        let projectRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let shellPaths = [
            "Apps/Shared/ProfileHomeView.swift",
        ]

        for path in shellPaths {
            let source = try String(
                contentsOf: projectRootURL.appendingPathComponent(path),
                encoding: .utf8
            )
            #expect(source.contains("if controller.isAppleProfileLogoutAvailable"))
            #expect(!source.contains("if controller.appleSession == .valid"))
        }
    }

    @Test("both app shells assemble the M2 profile surface")
    func bothAppShellsUseM2Composition() throws {
        let projectRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let shellPaths = [
            "Apps/iOS/BoardifyIOSApp.swift",
            "Apps/macOS/BoardifyMacApp.swift",
        ]

        for path in shellPaths {
            let source = try String(
                contentsOf: projectRootURL.appendingPathComponent(path),
                encoding: .utf8
            )
            #expect(source.contains("M2AppleProfileLiveComposition"))
            #expect(source.contains("BoardRootView(composition:"))
            #expect(!source.contains("M1AppleProfileLiveComposition"))
            #expect(!source.contains("ProbeSyncLabView"))
        }

        let boardRoot = try String(
            contentsOf: projectRootURL.appendingPathComponent("Apps/Shared/BoardRootView.swift"),
            encoding: .utf8
        )
        #expect(boardRoot.contains("ProfileHomeView(composition:"))
    }

    @Test("both app shells give the system integrations only the workspace the launch integrates")
    func bothAppShellsIntegrateOnlyTheLaunchWorkspace() throws {
        let projectRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for path in ["Apps/iOS/BoardifyIOSApp.swift", "Apps/macOS/BoardifyMacApp.swift"] {
            let source = try String(contentsOf: projectRootURL.appendingPathComponent(path), encoding: .utf8)
            #expect(source.contains("WorkspaceLaunch.open(sampleWorkspace:"))
            #expect(source.contains("IntegrationServices(composition: launch.integrated)"))
            #expect(source.contains("TodayWidgetUpdates.start(composition: integrated)"))
            // The sample workspace is for the simulator in Debug builds only.
            if source.contains("makePreview()") {
                #expect(source.contains("#if DEBUG && targetEnvironment(simulator)"))
            }
        }

        let widgetUpdates = try String(
            contentsOf: projectRootURL.appendingPathComponent("Apps/Shared/TodayWidgetUpdates.swift"),
            encoding: .utf8
        )
        // Starting the updates and publishing now both stop at a workspace that stays apart.
        #expect(widgetUpdates.components(separatedBy: "guard composition.integratesWithSystem else { return }").count == 3)
    }

    @Test("board commands expose a keyboard-reachable column move")
    func boardCommandsExposeKeyboardColumnMove() throws {
        let projectRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let commands = try String(
            contentsOf: projectRootURL.appendingPathComponent("Apps/Shared/BoardRootView.swift"),
            encoding: .utf8
        )
        #expect(commands.contains("Menu(\"In Spalte verschieben\")"))
        #expect(commands.contains("moveTaskToColumn(id:"))
        #expect(commands.contains("keyboardShortcut(\"m\", modifiers: [.command, .option])"))
        #expect(commands.contains("shiftColumn(id:"))
        #expect(commands.contains("keyboardShortcut(\"[\", modifiers: [.command])"))
        #expect(commands.contains("keyboardShortcut(\"]\", modifiers: [.command])"))
        #expect(commands.contains("boardFocusedColumnID"))

        let boardViews = try ["Apps/Shared/BoardCanvasViews.swift", "Apps/Shared/BoardTaskCard.swift"]
            .map { try String(contentsOf: projectRootURL.appendingPathComponent($0), encoding: .utf8) }
            .joined(separator: "\n")
        #expect(boardViews.contains(".focusable()"))
        #expect(boardViews.contains("TaskMoveMenu("))
    }

    @Test("column heads offer VoiceOver moves only where the column can move")
    func columnMoveActionsFollowAvailability() throws {
        let projectRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let card = try String(
            contentsOf: projectRootURL.appendingPathComponent("Apps/Shared/BoardTaskCard.swift"),
            encoding: .utf8
        )
        #expect(card.contains(".accessibilityActions {"))
        #expect(card.contains("if canMoveLeft {"))
        #expect(card.contains("if canMoveRight {"))
        #expect(!card.contains(".accessibilityAction(named: \"Spalte nach links\""))
        #expect(!card.contains(".accessibilityAction(named: \"Spalte nach rechts\""))
    }

    @Test("board drag uses the system JSON transfer type that SwiftUI reorder accepts")
    func boardDragUsesSystemJSONTransferType() throws {
        let projectRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let snapshot = try String(
            contentsOf: projectRootURL.appendingPathComponent(
                "BoardifyCore/Sources/BoardifyCore/WorkspaceSnapshot.swift"
            ),
            encoding: .utf8
        )
        #expect(snapshot.contains("Sendable, Transferable {"))
        #expect(snapshot.contains("DataRepresentation(contentType: .json)"))
        #expect(snapshot.contains("dragPayloadData(for:"))
        #expect(!snapshot.contains("CodableRepresentation(contentType: .json)"))
        #expect(!snapshot.contains("exportedAs:"))
        #expect(!snapshot.contains("public struct WorkspaceTaskValue: Codable"))

        let canvas = try String(
            contentsOf: projectRootURL.appendingPathComponent("Apps/Shared/BoardCanvasViews.swift"),
            encoding: .utf8
        )
        #expect(canvas.contains("dragContainer(for: WorkspaceTaskValue.self)"))
        #expect(canvas.contains("dropDestination(for: WorkspaceTaskValue.self"))
        #expect(!canvas.contains("struct BoardDragToken"))
        #expect(!canvas.contains("dragContainer(for: BoardDragToken.self)"))
    }

    @Test("Mac column scrollbar polish stops at the owning vertical scroller")
    func macColumnScrollbarPolishDoesNotWalkEveryAncestor() throws {
        let projectRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let canvas = try String(
            contentsOf: projectRootURL.appendingPathComponent("Apps/Shared/BoardCanvasViews.swift"),
            encoding: .utf8
        )
        #expect(canvas.contains("owningColumnScrollView(startingAt:"))
        #expect(canvas.contains("hideVerticalScroller("))
        #expect(!canvas.contains("hasHorizontalScroller = false"))
        #expect(!canvas.contains("horizontalScroller?.isHidden = true"))
    }
}
