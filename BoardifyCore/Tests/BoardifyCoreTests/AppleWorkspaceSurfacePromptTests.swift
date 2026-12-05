import Foundation
import Testing
@testable import BoardifyCore

struct AppleWorkspaceSurfacePromptTests {
    @Test("appleReady without a canonical workspace asks to create one")
    func missingCanonicalOffersCreate() throws {
        let prompt = try AppleWorkspaceSurfacePromptResolver.prompt(
            gateState: .appleReady,
            activeKind: .local,
            appleProfile: nil,
            localSnapshot: emptySnapshot,
            cloudSnapshot: emptySnapshot
        )
        #expect(prompt == .createWorkspace)
    }

    @Test("undecided with local content offers the first-transfer choice")
    func undecidedWithLocalContentOffersTransfer() throws {
        let prompt = try AppleWorkspaceSurfacePromptResolver.prompt(
            gateState: .appleReady,
            activeKind: .local,
            appleProfile: AppleWorkspaceProfile(displayName: "Apple-Profil"),
            localSnapshot: makeNonEmptyLocalSnapshot(),
            cloudSnapshot: emptySnapshot
        )
        #expect(prompt == .offerFirstTransfer(localItemCount: 1))
    }

    @Test("undecided with an empty local workspace offers an initial empty-workspace retry")
    func undecidedEmptyLocalOffersRetry() throws {
        let prompt = try AppleWorkspaceSurfacePromptResolver.prompt(
            gateState: .appleReady,
            activeKind: .local,
            appleProfile: AppleWorkspaceProfile(displayName: "Apple-Profil"),
            localSnapshot: emptySnapshot,
            cloudSnapshot: emptySnapshot
        )
        #expect(prompt == .retryInitialEmptyWorkspace)
    }

    @Test("stage1 create and terminal prompts do not require snapshots")
    func stage1AvoidsTransferSnapshots() {
        #expect(
            AppleWorkspaceSurfacePromptResolver.stage1(
                gateState: .appleReady,
                activeKind: .local,
                appleProfile: nil
            ) == .createWorkspace
        )
        #expect(
            AppleWorkspaceSurfacePromptResolver.stage1(
                gateState: .appleReady,
                activeKind: .local,
                appleProfile: AppleWorkspaceProfile(
                    displayName: "Apple-Profil",
                    transferStatus: .startedWithoutCopy
                )
            ) == .openConfirmedAppleWorkspace
        )
    }

    @Test("a confirmed Apple workspace that is still local asks to reopen")
    func confirmedButLocalOffersReopen() throws {
        let prompt = try AppleWorkspaceSurfacePromptResolver.prompt(
            gateState: .appleReady,
            activeKind: .local,
            appleProfile: AppleWorkspaceProfile(
                displayName: "Apple-Profil",
                transferStatus: .startedWithoutCopy
            ),
            localSnapshot: emptySnapshot,
            cloudSnapshot: emptySnapshot
        )
        #expect(prompt == .openConfirmedAppleWorkspace)

        let copiedPrompt = try AppleWorkspaceSurfacePromptResolver.prompt(
            gateState: .appleReady,
            activeKind: .local,
            appleProfile: AppleWorkspaceProfile(
                displayName: "Apple-Profil",
                transferStatus: .copiedLocalWorkspace,
                transferSourceFingerprint: WorkspaceSnapshotFingerprint(
                    rawValue: "v1:" + String(repeating: "a", count: 64)
                )!,
                transferClaimID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
            ),
            localSnapshot: makeNonEmptyLocalSnapshot(),
            cloudSnapshot: emptySnapshot
        )
        #expect(copiedPrompt == .openConfirmedAppleWorkspace)
    }

    @Test("an already open cloud workspace shows no onboarding prompt")
    func openCloudShowsNone() throws {
        let prompt = try AppleWorkspaceSurfacePromptResolver.prompt(
            gateState: .appleReady,
            activeKind: .cloud,
            appleProfile: AppleWorkspaceProfile(
                displayName: "Apple-Profil",
                transferStatus: .startedWithoutCopy
            ),
            localSnapshot: emptySnapshot,
            cloudSnapshot: emptySnapshot
        )
        #expect(prompt == .none)
    }

    @Test("gate states other than appleReady hide create and transfer prompts")
    func nonReadyGateHidesPrompts() throws {
        let prompt = try AppleWorkspaceSurfacePromptResolver.prompt(
            gateState: .appleNeedsSignIn,
            activeKind: .local,
            appleProfile: nil,
            localSnapshot: makeNonEmptyLocalSnapshot(),
            cloudSnapshot: emptySnapshot
        )
        #expect(prompt == .none)
    }
}

private var emptySnapshot: WorkspaceSnapshot {
    WorkspaceSnapshot(
        projects: [],
        boardColumns: [],
        tasks: [],
        subtasks: [],
        tags: [],
        taskTags: [],
        noteTags: [],
        notes: [],
        calendarEvents: [],
        attachments: []
    )
}

private func makeNonEmptyLocalSnapshot() -> WorkspaceSnapshot {
    WorkspaceSnapshot(
        projects: [
            ProjectValue(
                id: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!,
                title: "Projekt",
                details: "",
                sortOrder: 0,
                isArchived: false,
                createdAt: .now,
                modifiedAt: .now
            )
        ],
        boardColumns: [],
        tasks: [],
        subtasks: [],
        tags: [],
        taskTags: [],
        noteTags: [],
        notes: [],
        calendarEvents: [],
        attachments: []
    )
}
