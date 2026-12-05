import BoardifyCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// The tokens of the design direction "Tinte & Signal" (M7, Design.md): colours from the tested
// palette in BoardifyCore and text styles that grow with Dynamic Type. The apps and the widgets
// share this file; measures and components live in BoardifyStyle.swift.

// MARK: - Colours

extension ShapeStyle where Self == Color {
    /// Window and page background.
    static var boardifyPaper: Color { BoardifyPalette.paper }
    static var boardifyCard: Color { BoardifyPalette.card }
    static var boardifySurface2: Color { BoardifyPalette.surface2 }
    /// Track of progress lines.
    static var boardifySurface3: Color { BoardifyPalette.surface3 }
    /// Hairlines between rows and around cards.
    static var boardifyLine: Color { BoardifyPalette.line }
    /// Text, section rules, selection and done states.
    static var boardifyInk: Color { BoardifyPalette.ink }
    /// Secondary text; reaches 4.5:1 on every surface.
    static var boardifyInkSecondary: Color { BoardifyPalette.inkSecondary }
    /// Symbols and placeholders only, never text.
    static var boardifyInkTertiary: Color { BoardifyPalette.inkTertiary }
    /// Only as a surface with `boardifyOnSignal` on it: the one thing up next and the primary action.
    static var boardifySignal: Color { BoardifyPalette.signal }
    static var boardifyOnSignal: Color { BoardifyPalette.onSignal }
    static var boardifySignalSoft: Color { BoardifyPalette.signalSoft }
    /// Signal as a symbol, for the selected tab; darker in light mode so it reaches 3:1.
    static var boardifySignalSymbol: Color { BoardifyPalette.signalSymbol }
    /// Overdue dates, destructive actions and errors.
    static var boardifyDanger: Color { BoardifyPalette.danger }
    static var boardifyDangerSurface: Color { BoardifyPalette.dangerSurface }

    /// The line colour of a board column or project.
    static func boardifyColumn(_ column: DesignColumnColor) -> Color {
        BoardifyPalette.columns[column] ?? BoardifyPalette.ink
    }
}

/// Every colour is built once, so views compare stable values.
private enum BoardifyPalette {
    static let paper = Color(DesignColorRole.paper)
    static let card = Color(DesignColorRole.card)
    static let surface2 = Color(DesignColorRole.surface2)
    static let surface3 = Color(DesignColorRole.surface3)
    static let line = Color(DesignColorRole.line)
    static let ink = Color(DesignColorRole.ink)
    static let inkSecondary = Color(DesignColorRole.inkSecondary)
    static let inkTertiary = Color(DesignColorRole.inkTertiary)
    static let signal = Color(DesignColorRole.signal)
    static let onSignal = Color(DesignColorRole.onSignal)
    static let signalSoft = Color(DesignColorRole.signalSoft)
    static let signalSymbol = Color(DesignColorRole.signalSymbol)
    static let danger = Color(DesignColorRole.danger)
    static let dangerSurface = Color(DesignColorRole.dangerSurface)
    static let columns = Dictionary(
        uniqueKeysWithValues: DesignColumnColor.allCases.map { column in
            (column, Color(light: column.color(.light), dark: column.color(.dark)))
        }
    )
}

private extension Color {
    init(_ role: DesignColorRole) {
        self.init(light: role.color(.light), dark: role.color(.dark))
    }

    /// Follows light and dark mode like a system colour, also inside widgets.
    init(light: DesignColor, dark: DesignColor) {
        #if canImport(UIKit)
        self.init(uiColor: UIColor { traits in
            UIColor(designColor: traits.userInterfaceStyle == .dark ? dark : light)
        })
        #elseif canImport(AppKit)
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(designColor: isDark ? dark : light)
        })
        #endif
    }
}

#if canImport(UIKit)
private extension UIColor {
    convenience init(designColor color: DesignColor) {
        self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.opacity)
    }
}

extension UIColor {
    /// The signal symbol for images UIKit draws itself, such as the selected tab.
    static let boardifySignalSymbol = UIColor { traits in
        UIColor(designColor: DesignColorRole.signalSymbol.color(traits.userInterfaceStyle == .dark ? .dark : .light))
    }
}
#elseif canImport(AppKit)
private extension NSColor {
    convenience init(designColor color: DesignColor) {
        self.init(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.opacity)
    }
}
#endif

// MARK: - Text styles

/// Prose in SF Pro, everything countable (times, dates, progress, priority) in SF Mono. All
/// styles are text styles, so they grow with Dynamic Type; section labels are spelled in
/// capitals in the string catalog instead of being transformed at runtime.
extension Font {
    /// Section labels such as "ÜBERFÄLLIG".
    static let boardifySectionLabel = Font.caption.monospaced().bold()
    /// Dates, counts and short priority names in rows and cards.
    static let boardifyMeta = Font.caption2.monospaced()
    static let boardifyMetaEmphasis = Font.caption2.monospaced().bold()
    /// Start times in agenda rows.
    static let boardifyTime = Font.subheadline.monospaced().weight(.semibold)
    static let boardifyRowTitle = Font.body.weight(.medium)
    static let boardifyCardTitle = Font.callout.weight(.semibold)
    static let boardifyColumnTitle = Font.headline.weight(.bold)
    static let boardifySignalTitle = Font.title2.bold()
    static let boardifyPageTitle = Font.title.bold()
}
