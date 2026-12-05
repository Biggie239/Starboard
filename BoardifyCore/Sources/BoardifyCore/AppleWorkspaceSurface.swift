import Foundation

/// What the profile surface should offer while Sign in with Apple and device iCloud are ready
/// but the production Apple workspace is not yet fully open.
public enum AppleWorkspaceSurfacePrompt: Equatable, Sendable {
    case none
    case createWorkspace
    case offerFirstTransfer(localItemCount: Int)
    case resumeCopy(localItemCount: Int)
    case copySourceChanged
    /// Canonical transfer is already terminal, but the local session still has the local store open.
    case openConfirmedAppleWorkspace
    /// Canonical workspace exists as `undecided` with an empty local workspace; start-without-copy can be retried.
    case retryInitialEmptyWorkspace
    /// Transfer preflight needs a cloud snapshot that is temporarily unavailable; re-evaluate without copying yet.
    case retryTransferPreflight(localItemCount: Int)
}

public enum AppleWorkspaceSurfaceError: Error, Equatable, Sendable {
    case appleProfileNotReady
    case canonicalWorkspaceAlreadyExists
    case canonicalWorkspaceMissing
    case operationInProgress
    case transferNotAvailable
    /// This device holds no content of deleted Apple data that could be saved.
    case deletedWorkspaceCopyMissing
    /// This device still holds content of deleted Apple data; a new workspace waits until it
    /// was saved or removed.
    case deletedWorkspaceCopyPending
}

enum AppleWorkspaceSurfacePromptStage1: Equatable, Sendable {
    case none
    case createWorkspace
    case openConfirmedAppleWorkspace
    case needsTransferEvaluation(AppleWorkspaceProfile)
}

enum AppleWorkspaceSurfacePromptResolver {
    static func stage1(
        gateState: AppleProfileGateState,
        activeKind: WorkspaceStoreKind,
        appleProfile: AppleWorkspaceProfile?
    ) -> AppleWorkspaceSurfacePromptStage1 {
        guard gateState == .appleReady else {
            return .none
        }
        guard activeKind != .cloud else {
            return .none
        }
        guard let appleProfile else {
            return .createWorkspace
        }

        switch appleProfile.transferStatus {
        case .startedWithoutCopy, .copiedLocalWorkspace:
            return .openConfirmedAppleWorkspace
        case .undecided, .copyingLocalWorkspace:
            return .needsTransferEvaluation(appleProfile)
        }
    }

    static func prompt(
        gateState: AppleProfileGateState,
        activeKind: WorkspaceStoreKind,
        appleProfile: AppleWorkspaceProfile?,
        localSnapshot: WorkspaceSnapshot,
        cloudSnapshot: WorkspaceSnapshot
    ) throws -> AppleWorkspaceSurfacePrompt {
        switch stage1(
            gateState: gateState,
            activeKind: activeKind,
            appleProfile: appleProfile
        ) {
        case .none:
            return .none
        case .createWorkspace:
            return .createWorkspace
        case .openConfirmedAppleWorkspace:
            return .openConfirmedAppleWorkspace
        case let .needsTransferEvaluation(profile):
            let preflight = try WorkspaceTransferPreflight.evaluate(
                local: localSnapshot,
                cloud: cloudSnapshot,
                appleProfile: profile
            )
            return prompt(for: preflight.decision)
        }
    }

    static func prompt(
        for decision: WorkspaceTransferPreflightDecision
    ) -> AppleWorkspaceSurfacePrompt {
        switch decision {
        case let .offerCopy(localTotalCount, _):
            .offerFirstTransfer(localItemCount: localTotalCount)
        case let .resumeCopy(localTotalCount, _):
            .resumeCopy(localItemCount: localTotalCount)
        case .copySourceChanged:
            .copySourceChanged
        case .openEmptyCloud:
            .retryInitialEmptyWorkspace
        case .adoptExistingCloud, .alreadyCopied, .alreadyStartedWithoutCopy:
            .none
        }
    }
}
