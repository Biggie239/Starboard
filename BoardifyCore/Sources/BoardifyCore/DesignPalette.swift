import Foundation

/// The colours of the design direction "Tinte & Signal" as plain values, shared by both apps
/// and their widgets. The app layer turns them into SwiftUI colours; the rules they keep
/// (text at least 4.5:1, meaningful symbols and lines at least 3:1) are tested here.
public enum DesignAppearance: Sendable, CaseIterable {
    case light
    case dark
}

/// An sRGB colour with opacity.
public struct DesignColor: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let opacity: Double

    public init(hex: UInt32, opacity: Double = 1) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
        self.opacity = opacity
    }

    private init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        opacity = 1
    }

    /// The colour as it looks on an opaque background.
    public func composited(over background: DesignColor) -> DesignColor {
        DesignColor(
            red: red * opacity + background.red * (1 - opacity),
            green: green * opacity + background.green * (1 - opacity),
            blue: blue * opacity + background.blue * (1 - opacity)
        )
    }

    /// The contrast ratio of WCAG 2.1, from 1 to 21. Both colours are taken as opaque; composite
    /// a translucent one over its background first.
    public func contrastRatio(to other: DesignColor) -> Double {
        let lighter = max(relativeLuminance, other.relativeLuminance)
        let darker = min(relativeLuminance, other.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    private var relativeLuminance: Double {
        0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue)
    }

    private static func linear(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
}

/// What a colour is for. Signal orange appears only as a surface with `onSignal` text on it,
/// never as text or line colour on paper, where it reaches just 2.5:1.
public enum DesignColorRole: Sendable, CaseIterable {
    /// Window and page background: warm paper, warm anthracite in dark mode.
    case paper
    case card
    case surface2
    /// Tracks of progress lines.
    case surface3
    /// Hairlines between rows and around cards.
    case line
    /// Text, section rules, selection and done states.
    case ink
    /// Secondary text such as projects, dates and counts.
    case inkSecondary
    /// Symbols and placeholders only, never text.
    case inkTertiary
    /// The one thing that is up next, and the primary action.
    case signal
    case onSignal
    case signalSoft
    /// Signal as a symbol, for the selected tab. Darker than `signal` in light mode, so the
    /// symbol reaches 3:1 on paper and on the tab bar's selection.
    case signalSymbol
    /// Overdue dates, destructive actions and errors.
    case danger
    case dangerSurface

    public func color(_ appearance: DesignAppearance) -> DesignColor {
        let (light, dark) = values
        return appearance == .light ? light : dark
    }

    private var values: (DesignColor, DesignColor) {
        switch self {
        case .paper: (DesignColor(hex: 0xF5F1EA), DesignColor(hex: 0x161412))
        case .card: (DesignColor(hex: 0xFCFAF6), DesignColor(hex: 0x1E1B18))
        case .surface2: (DesignColor(hex: 0xECE6DC), DesignColor(hex: 0x29251F))
        case .surface3: (DesignColor(hex: 0xDED6C9), DesignColor(hex: 0x363028))
        case .line: (DesignColor(hex: 0x281E0F, opacity: 0.14), DesignColor(hex: 0xF5EEE1, opacity: 0.13))
        case .ink: (DesignColor(hex: 0x1A1612), DesignColor(hex: 0xF4EFE7))
        case .inkSecondary: (DesignColor(hex: 0x5F574D), DesignColor(hex: 0xB7AFA4))
        case .inkTertiary: (DesignColor(hex: 0x8A8177), DesignColor(hex: 0x857D72))
        case .signal: (DesignColor(hex: 0xE0821A), DesignColor(hex: 0xF09A2E))
        case .onSignal: (DesignColor(hex: 0x3A2604), DesignColor(hex: 0x3A2604))
        case .signalSoft: (DesignColor(hex: 0xE0821A, opacity: 0.12), DesignColor(hex: 0xF09A2E, opacity: 0.14))
        case .signalSymbol: (DesignColor(hex: 0xB76A15), DesignColor(hex: 0xF09A2E))
        case .danger: (DesignColor(hex: 0xB8291F), DesignColor(hex: 0xFF7066))
        case .dangerSurface: (DesignColor(hex: 0xB8291F, opacity: 0.10), DesignColor(hex: 0xFF7066, opacity: 0.14))
        }
    }
}

/// The line colours of board columns and projects, darkened in light mode so a 2 pt line
/// reaches 3:1 on paper.
public enum DesignColumnColor: Sendable, CaseIterable {
    case blue
    case orange
    case purple
    case green
    case pink
    case cyan
    case yellow
    case indigo
    case mint
    case red

    /// The completion column is green; every other column rotates through the remaining
    /// colours, so no open column looks finished. Orange is the signal colour, so it comes
    /// last and a board rarely shows it on a line (decision of 12 Nov 2026). The colour
    /// follows the position and is not stored.
    public static func forColumn(at index: Int, isCompletion: Bool) -> DesignColumnColor {
        if isCompletion { return .green }
        return openRotation[((index % openRotation.count) + openRotation.count) % openRotation.count]
    }

    private static let openRotation: [DesignColumnColor] =
        [.blue, .purple, .pink, .cyan, .yellow, .indigo, .mint, .red, .orange]

    public func color(_ appearance: DesignAppearance) -> DesignColor {
        let (light, dark) = values
        return appearance == .light ? light : dark
    }

    private var values: (DesignColor, DesignColor) {
        switch self {
        case .blue: (DesignColor(hex: 0x0A6FD6), DesignColor(hex: 0x5AA9FF))
        case .orange: (DesignColor(hex: 0xB85F05), DesignColor(hex: 0xFFB340))
        case .purple: (DesignColor(hex: 0x9A3FD6), DesignColor(hex: 0xCD84F7))
        case .green: (DesignColor(hex: 0x1E8039), DesignColor(hex: 0x62D47E))
        case .pink: (DesignColor(hex: 0xC72552), DesignColor(hex: 0xFF5C7E))
        case .cyan: (DesignColor(hex: 0x16808F), DesignColor(hex: 0x40C8E0))
        case .yellow: (DesignColor(hex: 0x8A6D00), DesignColor(hex: 0xFFD60A))
        case .indigo: (DesignColor(hex: 0x5452D6), DesignColor(hex: 0x8584F0))
        case .mint: (DesignColor(hex: 0x1F807B), DesignColor(hex: 0x66D4CF))
        case .red: (DesignColor(hex: 0xC4351F), DesignColor(hex: 0xFF6B5E))
        }
    }
}
