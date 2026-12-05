import BoardifyCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// The style layer of the design direction "Tinte & Signal" (M7, Design.md): measures, the three
// basic symbols and shared components. Colours and text styles live in BoardifyTokens.swift.
// Surfaces build on these instead of hard-coded values.

// MARK: - Measures

/// The 4 pt grid of Design.md; the Mac is denser than iPhone and iPad.
enum BoardifyMetrics {
    #if os(macOS)
    static let cardCornerRadius: CGFloat = 12
    static let signalCornerRadius: CGFloat = 16
    static let pageMargin: CGFloat = 28
    static let rowVerticalPadding: CGFloat = 10
    #else
    static let cardCornerRadius: CGFloat = 14
    static let signalCornerRadius: CGFloat = 18
    static let pageMargin: CGFloat = 20
    static let rowVerticalPadding: CGFloat = 12
    #endif
    /// Sidebar rows and banners.
    static let smallCornerRadius: CGFloat = 8
    static let cardPadding: CGFloat = 12
    static let sectionSpacing: CGFloat = 24
    static let hairline: CGFloat = 1
    /// The ink rule under section labels.
    static let sectionRule: CGFloat = 1.5
    /// Column headers and project markers.
    static let columnRule: CGFloat = 2
    static let progressLine: CGFloat = 2
}

// MARK: - Symbols

/// P1 is a full, P2 a half and P3 an outlined square. It stands next to the short name, so
/// priority never rests on the shape alone, and is hidden from VoiceOver.
struct PriorityMark: View {
    let priority: TaskPriority
    @ScaledMetric(relativeTo: .caption2) private var side: CGFloat = 9

    var body: some View {
        ZStack(alignment: .bottom) {
            Rectangle()
                .strokeBorder(priority == .low ? Color.boardifyInkSecondary : Color.boardifyInk, lineWidth: 1.5)
            Rectangle()
                .fill(.boardifyInk)
                .frame(height: side * fillShare)
        }
        .frame(width: side, height: side)
        .opacity(priority == .none ? 0 : 1)
        .accessibilityHidden(true)
    }

    private var fillShare: CGFloat {
        switch priority {
        case .high: 1
        case .medium: 0.5
        case .low, .none: 0
        }
    }
}

/// The check-off symbol: an ink ring, filled with ink and a check mark when done. The button
/// around it carries the label.
struct CheckCircle: View {
    let isDone: Bool
    @ScaledMetric private var diameter: CGFloat

    init(isDone: Bool, diameter: CGFloat = 22) {
        self.isDone = isDone
        _diameter = ScaledMetric(wrappedValue: diameter, relativeTo: .body)
    }

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(.boardifyInk, lineWidth: 1.5)
            Circle()
                .fill(.boardifyInk)
                .opacity(isDone ? 1 : 0)
            CheckShape()
                .stroke(.boardifyPaper, style: StrokeStyle(lineWidth: diameter * 0.1, lineCap: .round, lineJoin: .round))
                .opacity(isDone ? 1 : 0)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.29, y: rect.minY + rect.height * 0.52))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.67))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.72, y: rect.minY + rect.height * 0.36))
        return path
    }
}

/// A section label in capitals over a 1.5 pt ink rule, with an optional count at the trailing
/// edge. Alert sections such as overdue tasks use the danger colour for label and count.
struct SectionHeader: View {
    let title: Text
    var count: Text?
    var isAlert = false

    var body: some View {
        VStack(spacing: 8) {
            // At the largest text sizes the count moves under the label instead of breaking it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    label
                    Spacer(minLength: 0)
                    countLabel
                }
                VStack(alignment: .leading, spacing: 2) {
                    label
                    countLabel
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle()
                .fill(.boardifyInk)
                .frame(height: BoardifyMetrics.sectionRule)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var label: some View {
        title
            .font(.boardifySectionLabel)
            .tracking(0.8)
            .foregroundStyle(isAlert ? Color.boardifyDanger : Color.boardifyInk)
    }

    @ViewBuilder
    private var countLabel: some View {
        if let count {
            count
                .font(.boardifyMeta)
                .foregroundStyle(isAlert ? Color.boardifyDanger : Color.boardifyInkSecondary)
        }
    }
}

/// The big number of the day at the top of "Heute". It grows with Dynamic Type from its
/// design size instead of staying fixed.
struct DayNumber: View {
    let text: Text
    @ScaledMetric private var size: CGFloat

    init(_ text: Text) {
        self.text = text
        #if os(macOS)
        _size = ScaledMetric(wrappedValue: 88, relativeTo: .largeTitle)
        #else
        _size = ScaledMetric(wrappedValue: 72, relativeTo: .largeTitle)
        #endif
    }

    var body: some View {
        text
            .font(.system(size: size, weight: .light))
            .tracking(-2)
            .monospacedDigit()
    }
}

// MARK: - States and actions

/// The primary action: a signal capsule with "Auf Signal" lettering. At most one per screen.
struct BoardifyPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(isEnabled ? Color.boardifyOnSignal : Color.boardifyInkSecondary)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            #if os(iOS)
            .frame(minHeight: 44)
            #endif
            .background(isEnabled ? Color.boardifySignal : Color.boardifySurface2, in: .capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.capsule)
    }
}

/// An empty state: a large "0" in light secondary ink, a title, one sentence and at most two
/// actions, one of them primary.
struct BoardifyEmptyState<Actions: View>: View {
    let title: Text
    let detail: Text
    @ViewBuilder let actions: () -> Actions
    @ScaledMetric(relativeTo: .largeTitle) private var zeroSize: CGFloat = 56

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(0, format: .number)
                .font(.system(size: zeroSize, weight: .light))
                .foregroundStyle(.boardifyInkSecondary)
                .accessibilityHidden(true)
            title
                .font(.title3.weight(.semibold))
                .foregroundStyle(.boardifyInk)
                .accessibilityAddTraits(.isHeader)
            detail
                .font(.subheadline)
                .foregroundStyle(.boardifyInkSecondary)
            actions()
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An error message: a banner on the danger surface with a danger edge. It holds an "!", the
/// title, the explanation in secondary ink and the next step as a text button.
struct BoardifyErrorBanner: View {
    let title: Text
    let detail: Text
    let actionTitle: Text
    let actionSymbol: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "!")
                .font(.headline.monospaced())
                .foregroundStyle(.boardifyDanger)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                title
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.boardifyInk)
                detail
                    .font(.footnote)
                    .foregroundStyle(.boardifyInkSecondary)
                Button(action: action) {
                    Label {
                        actionTitle
                    } icon: {
                        Image(systemName: actionSymbol)
                            .accessibilityHidden(true)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.boardifyInk)
                    #if os(iOS)
                    .frame(minHeight: 44)
                    #endif
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(.boardifyDangerSurface, in: .rect(cornerRadius: BoardifyMetrics.smallCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: BoardifyMetrics.smallCornerRadius)
                .strokeBorder(.boardifyDanger, lineWidth: BoardifyMetrics.hairline)
        }
    }
}

#if os(macOS)
extension View {
    /// Marks the edge of a column the pointer can drag to resize it (Design.md): a short grip
    /// in the symbol colour. It only shows where to drag; the system's edge does the resizing.
    func resizeGrip(on edge: HorizontalEdge) -> some View {
        overlay(alignment: edge == .leading ? .leading : .trailing) {
            Capsule()
                .fill(.boardifyInkTertiary)
                .frame(width: 4, height: 36)
                // Flush with the border that is dragged; further out it would be cut off.
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
#endif

#if DEBUG
/// The token sheet of Design.md, rendered with the real tokens for light and dark review.
private struct BoardifyTokenSheet: View {
    enum Part {
        case colorsAndType
        case components
    }

    let part: Part

    private let roles: [(String, Color)] = [
        ("Papier", .boardifyPaper), ("Karte", .boardifyCard), ("Fläche 2", .boardifySurface2),
        ("Fläche 3", .boardifySurface3), ("Tinte", .boardifyInk), ("Nebentext", .boardifyInkSecondary),
        ("Symbole", .boardifyInkTertiary), ("Signal", .boardifySignal), ("Auf Signal", .boardifyOnSignal),
        ("Signal-Symbol", .boardifySignalSymbol), ("Gefahr", .boardifyDanger),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: BoardifyMetrics.sectionSpacing) {
            switch part {
            case .colorsAndType:
                colors
                typeSamples
            case .components:
                rows
                signalCard
                chipsAndButtons
            }
        }
        .padding(BoardifyMetrics.pageMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.boardifyInk)
        .background(.boardifyPaper)
    }

    private var colors: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: Text(verbatim: "FARBEN"))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(roles, id: \.0) { name, color in
                    VStack(alignment: .leading, spacing: 4) {
                        RoundedRectangle(cornerRadius: BoardifyMetrics.smallCornerRadius)
                            .fill(color)
                            .frame(height: 36)
                            .overlay {
                                RoundedRectangle(cornerRadius: BoardifyMetrics.smallCornerRadius)
                                    .strokeBorder(.boardifyLine, lineWidth: BoardifyMetrics.hairline)
                            }
                        Text(verbatim: name).font(.boardifyMeta).foregroundStyle(.boardifyInkSecondary)
                    }
                }
            }
            HStack(spacing: 6) {
                ForEach(DesignColumnColor.allCases, id: \.self) { column in
                    Rectangle().fill(Color.boardifyColumn(column)).frame(height: BoardifyMetrics.columnRule)
                }
            }
        }
    }

    private var typeSamples: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: Text(verbatim: "SCHRIFT"))
            HStack(alignment: .lastTextBaseline, spacing: 14) {
                DayNumber(Text(verbatim: "27"))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "Sonntag").font(.title3.weight(.semibold))
                    Text(verbatim: "September 2026").font(.subheadline).foregroundStyle(.boardifyInkSecondary)
                }
            }
            Text(verbatim: "Starboard Launch").font(.boardifyPageTitle)
            Text(verbatim: "In Arbeit").font(.boardifyColumnTitle)
            Text(verbatim: "App-Store-Screenshots finalisieren").font(.boardifyRowTitle)
            Text(verbatim: "Onboarding-Texte kürzen").font(.boardifyCardTitle)
            Text(verbatim: "45 Min. · FaceTime").font(.footnote).foregroundStyle(.boardifyInkSecondary)
            Text(verbatim: "P1 · DI 30.09. · 2/5").font(.boardifyMeta).foregroundStyle(.boardifyInkSecondary)
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: Text(verbatim: "ÜBERFÄLLIG"), count: Text(verbatim: "2"), isAlert: true)
            row(title: "App-Store-Screenshots finalisieren", priority: .high, isDone: false, meta: "P1 · Starboard Launch", overdue: "−1 T")
            Divider().overlay(.boardifyLine)
            row(title: "Rechnung an Nordlicht senden", priority: .medium, isDone: false, meta: "P2 · Nordlicht", overdue: "−2 T")
            SectionHeader(title: Text(verbatim: "FÄLLIG HEUTE"), count: Text(verbatim: "1 / 2"))
                .padding(.top, 20)
            row(title: "Pressetext Korrektur lesen", priority: .none, isDone: true, meta: nil, overdue: nil)
            Divider().overlay(.boardifyLine)
            row(title: "Backup-Strategie testen", priority: .low, isDone: false, meta: "P3 · Starboard Launch", overdue: nil)
        }
    }

    private var signalCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: "ALS NÄCHSTES")
                Spacer()
                Text(verbatim: "IN 40 MIN.")
            }
            .font(.boardifySectionLabel)
            .tracking(0.6)
            Text(verbatim: "Call mit Steuerberaterin").font(.boardifySignalTitle)
            Text(verbatim: "09:30 · FaceTime · Belege Q3 bereitlegen").font(.subheadline.weight(.medium))
        }
        .foregroundStyle(.boardifyOnSignal)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.boardifySignal, in: .rect(cornerRadius: BoardifyMetrics.signalCornerRadius))
    }

    private var chipsAndButtons: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(verbatim: "ALLE")
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .foregroundStyle(.boardifyPaper)
                    .background(.boardifyInk, in: .capsule)
                Text(verbatim: "P1")
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .overlay { Capsule().strokeBorder(.boardifyLine, lineWidth: BoardifyMetrics.hairline) }
                Text(verbatim: "#launch")
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.boardifyCard, in: .capsule)
                    .overlay { Capsule().strokeBorder(.boardifyLine, lineWidth: BoardifyMetrics.hairline) }
            }
            .font(.boardifyMetaEmphasis)
            HStack(spacing: 8) {
                Text(verbatim: "Aufgabe sichern")
                    .padding(.horizontal, 18).padding(.vertical, 9)
                    .foregroundStyle(.boardifyOnSignal)
                    .background(.boardifySignal, in: .capsule)
                Text(verbatim: "Abbrechen")
                    .padding(.horizontal, 18).padding(.vertical, 8)
                    .overlay { Capsule().strokeBorder(.boardifyInk, lineWidth: BoardifyMetrics.sectionRule) }
            }
            .font(.callout.weight(.semibold))
            Text(verbatim: "Aufgabe löschen …")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.boardifyDanger)
        }
    }

    private func row(title: String, priority: TaskPriority, isDone: Bool, meta: String?, overdue: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            CheckCircle(isDone: isDone)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title)
                    .font(.boardifyRowTitle)
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? Color.boardifyInkSecondary : Color.boardifyInk)
                if let meta {
                    HStack(spacing: 6) {
                        PriorityMark(priority: priority)
                        Text(verbatim: meta).font(.boardifyMeta).foregroundStyle(.boardifyInkSecondary)
                        Spacer(minLength: 8)
                        if let overdue {
                            Text(verbatim: overdue).font(.boardifyMetaEmphasis).foregroundStyle(.boardifyDanger)
                        }
                    }
                }
            }
        }
        .padding(.vertical, BoardifyMetrics.rowVerticalPadding)
    }
}

#Preview("Tokenblatt – Farben und Schrift, hell") {
    BoardifyTokenSheet(part: .colorsAndType)
        .preferredColorScheme(.light)
}

#Preview("Tokenblatt – Farben und Schrift, dunkel") {
    BoardifyTokenSheet(part: .colorsAndType)
        .preferredColorScheme(.dark)
}

#Preview("Tokenblatt – Bausteine, hell") {
    BoardifyTokenSheet(part: .components)
        .preferredColorScheme(.light)
}

#Preview("Tokenblatt – Bausteine, dunkel") {
    BoardifyTokenSheet(part: .components)
        .preferredColorScheme(.dark)
}
#endif
