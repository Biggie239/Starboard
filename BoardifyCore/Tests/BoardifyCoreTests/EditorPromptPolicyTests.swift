import Testing
@testable import BoardifyCore

struct EditorPromptPolicyTests {
    @Test("every kind has an explicit attachment")
    func everyKindIsMapped() {
        for kind in EditorPromptKind.allCases {
            _ = EditorPromptPolicy.attachment(for: kind)
        }
        #expect(EditorPromptKind.allCases.count == 3)
    }

    @Test("list deletes attach to root chrome")
    func listDeleteUsesRoot() {
        #expect(EditorPromptPolicy.attachment(for: .listDelete) == .root)
        #expect(EditorPromptPolicy.rootHostedKinds == [.listDelete])
    }

    @Test("sheet delete and editor discard attach to the sheet")
    func sheetHostedPrompts() {
        #expect(EditorPromptPolicy.attachment(for: .sheetDelete) == .sheet)
        #expect(EditorPromptPolicy.attachment(for: .editorDiscard) == .sheet)
        #expect(Set(EditorPromptPolicy.sheetHostedKinds) == [.sheetDelete, .editorDiscard])
    }

    @Test("root and sheet partitions cover all kinds without overlap")
    func partitionsCoverAllKinds() {
        let root = Set(EditorPromptPolicy.rootHostedKinds)
        let sheet = Set(EditorPromptPolicy.sheetHostedKinds)
        #expect(root.isDisjoint(with: sheet))
        #expect(root.union(sheet) == Set(EditorPromptKind.allCases))
    }
}
