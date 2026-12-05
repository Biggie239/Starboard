import SwiftUI

// The pieces a sheet on paper is built from (Design.md): a text field on the card surface,
// rows with a hairline below, and the destructive text button of the task detail.

extension View {
    /// The card surface with a hairline border that holds a field's text.
    func boardifyFieldSurface() -> some View {
        padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.boardifyCard, in: .rect(cornerRadius: BoardifyMetrics.smallCornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: BoardifyMetrics.smallCornerRadius)
                    .strokeBorder(.boardifyLine, lineWidth: BoardifyMetrics.hairline)
            }
    }

    /// A text field in body text on the card surface.
    func boardifyField() -> some View {
        textFieldStyle(.plain)
            .font(.body)
            .foregroundStyle(.boardifyInk)
            .boardifyFieldSurface()
    }

    /// A row of a sheet: a control with its label, tall enough to tap, and a hairline below.
    func boardifySheetRow() -> some View {
        foregroundStyle(.boardifyInk)
            #if os(iOS)
            .frame(minHeight: 44)
            #endif
            .taskDetailRow(separator: .visible, top: 6, bottom: 6)
    }
}

/// A label on the left and a menu with the chosen value on the right.
struct BoardifyMenuPickerRow<Selection: Hashable, Options: View>: View {
    let title: LocalizedStringKey
    @Binding var selection: Selection
    @ViewBuilder let options: () -> Options

    var body: some View {
        // At the largest text sizes the menu moves under its label instead of squeezing it.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text(title)
                Spacer(minLength: 8)
                picker
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                picker
            }
        }
        .boardifySheetRow()
    }

    private var picker: some View {
        Picker(title, selection: $selection, content: options)
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(.boardifyInk)
    }
}

/// Deletes what the sheet edits: red text without a surface, as "Aufgabe löschen …" in the task.
struct BoardifyDestructiveButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(role: .destructive, action: action) {
            label()
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.leading)
                .foregroundStyle(isEnabled ? Color.boardifyDanger : Color.boardifyInkSecondary)
                #if os(iOS)
                // The whole row takes the tap, not only the words.
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
                #endif
        }
        .buttonStyle(.borderless)
        .padding(.top, BoardifyMetrics.sectionSpacing)
    }
}
