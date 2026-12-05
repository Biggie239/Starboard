import Foundation

/// Where an editor confirmation prompt (notes, events) must be attached in the view hierarchy.
/// Also selects chrome: `.sheet` → macOS `.alert` / iOS action sheet on the sheet host;
/// `.root` → root `confirmationDialog` (with the iOS 27 compact-stack workaround).
public enum EditorPromptAttachment: Equatable, Sendable {
    /// Root / list chrome — safe when no sheet covers the window.
    case root
    /// Sheet content — required on macOS so the prompt is not drawn under the sheet.
    case sheet
}

/// Editor confirmation kinds that share a presentation host policy.
public enum EditorPromptKind: Equatable, Hashable, Sendable, CaseIterable {
    case listDelete
    case sheetDelete
    case editorDiscard
}

/// Pure attachment policy for editor confirmations (unit-testable; UI chooses chrome from this).
public enum EditorPromptPolicy {
    public static func attachment(for kind: EditorPromptKind) -> EditorPromptAttachment {
        switch kind {
        case .listDelete:
            .root
        case .sheetDelete, .editorDiscard:
            .sheet
        }
    }

    /// Kinds that must present on the sheet host (Mac alert above the sheet).
    public static var sheetHostedKinds: [EditorPromptKind] {
        EditorPromptKind.allCases.filter { attachment(for: $0) == .sheet }
    }

    /// Kinds that must present on root chrome.
    public static var rootHostedKinds: [EditorPromptKind] {
        EditorPromptKind.allCases.filter { attachment(for: $0) == .root }
    }
}
