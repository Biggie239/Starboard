import Testing
@testable import BoardifyCore

/// The palette of "Tinte & Signal" (M7 Slice 0c) keeps the contrast rules of `Design.md`
/// in light and dark: text at least 4.5:1, symbols and lines that carry meaning at least 3:1.
struct DesignPaletteTests {
    private static let surfaces: [DesignColorRole] = [.paper, .card, .surface2]
    private static let appearances: [DesignAppearance] = [.light, .dark]

    @Test("the contrast ratio follows WCAG 2.1")
    func contrastRatioFollowsWCAG() {
        let black = DesignColor(hex: 0x000000)
        let white = DesignColor(hex: 0xFFFFFF)

        #expect(abs(black.contrastRatio(to: white) - 21) < 0.001)
        #expect(abs(white.contrastRatio(to: black) - 21) < 0.001)
        #expect(abs(DesignColor(hex: 0x767676).contrastRatio(to: white) - 4.54) < 0.01)
    }

    @Test("a translucent colour is judged as it looks on its background")
    func translucentColourIsComposited() {
        let halfBlack = DesignColor(hex: 0x000000, opacity: 0.5)

        let seen = halfBlack.composited(over: DesignColor(hex: 0xFFFFFF))

        #expect(abs(seen.red - 0.5) < 0.001)
        #expect(seen.opacity == 1)
    }

    @Test(
        "text reads at 4.5:1 or more on every surface",
        arguments: [DesignColorRole.ink, .inkSecondary, .danger], appearances
    )
    func textReadsOnEverySurface(role: DesignColorRole, appearance: DesignAppearance) {
        for surface in Self.surfaces {
            let ratio = role.color(appearance).contrastRatio(to: surface.color(appearance))
            #expect(ratio >= 4.5, "\(role) on \(surface), \(appearance): \(ratio)")
        }
    }

    @Test("text on the signal surface and on tinted surfaces reads at 4.5:1 or more", arguments: appearances)
    func textReadsOnSignalAndTints(appearance: DesignAppearance) {
        let card = DesignColorRole.card.color(appearance)
        let signalSoft = DesignColorRole.signalSoft.color(appearance).composited(over: card)
        let dangerSurface = DesignColorRole.dangerSurface.color(appearance).composited(over: card)

        #expect(DesignColorRole.onSignal.color(appearance).contrastRatio(to: DesignColorRole.signal.color(appearance)) >= 4.5)
        #expect(DesignColorRole.ink.color(appearance).contrastRatio(to: signalSoft) >= 4.5)
        #expect(DesignColorRole.inkSecondary.color(appearance).contrastRatio(to: dangerSurface) >= 4.5)
        #expect(DesignColorRole.danger.color(appearance).contrastRatio(to: dangerSurface) >= 4.5)
        // Selected sidebar rows and filter chips invert ink and paper.
        #expect(DesignColorRole.paper.color(appearance).contrastRatio(to: DesignColorRole.ink.color(appearance)) >= 4.5)
    }

    @Test("symbols and column lines stand out at 3:1 or more", arguments: appearances)
    func symbolsStandOut(appearance: DesignAppearance) {
        for surface in Self.surfaces {
            let background = surface.color(appearance)
            let tertiary = DesignColorRole.inkTertiary.color(appearance).contrastRatio(to: background)
            #expect(tertiary >= 3, "tertiary ink on \(surface), \(appearance): \(tertiary)")
            for column in DesignColumnColor.allCases {
                let ratio = column.color(appearance).contrastRatio(to: background)
                #expect(ratio >= 3, "\(column) on \(surface), \(appearance): \(ratio)")
            }
        }
    }

    @Test("the signal symbol of the selected tab stands out at 3:1 or more", arguments: appearances)
    func signalSymbolStandsOut(appearance: DesignAppearance) {
        for surface in Self.surfaces {
            let ratio = DesignColorRole.signalSymbol.color(appearance).contrastRatio(to: surface.color(appearance))
            #expect(ratio >= 3, "signal symbol on \(surface), \(appearance): \(ratio)")
        }
    }

    @Test("the completion column is green and the other columns rotate through the rest")
    func columnColoursRotate() {
        #expect(DesignColumnColor.forColumn(at: 0, isCompletion: false) == .blue)
        #expect(DesignColumnColor.forColumn(at: 1, isCompletion: false) == .purple)
        #expect(DesignColumnColor.forColumn(at: 2, isCompletion: true) == .green)
        #expect(DesignColumnColor.forColumn(at: 2, isCompletion: false) == .pink)
        #expect(DesignColumnColor.forColumn(at: 3, isCompletion: false) == .cyan)
        // Nine colours rotate without green, so no open column looks finished.
        #expect(DesignColumnColor.forColumn(at: 9, isCompletion: false) == .blue)
        #expect((0..<40).allSatisfy { DesignColumnColor.forColumn(at: $0, isCompletion: false) != .green })
    }

    @Test("orange, the signal colour, comes last in the rotation, so a board meets it late")
    func orangeComesLast() {
        let rotation = (0..<9).map { DesignColumnColor.forColumn(at: $0, isCompletion: false) }
        #expect(rotation == [.blue, .purple, .pink, .cyan, .yellow, .indigo, .mint, .red, .orange])
        // Orange stays one of the colours; only its place moves (decision of 12 Nov 2026).
        #expect(Set(rotation).count == 9)
    }
}
