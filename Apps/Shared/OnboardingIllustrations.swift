import BoardifyCore
import SwiftUI

// The pictures of the onboarding: small, fixed-size sketches of a board, the Today view, notes
// and the calendar. They are drawn, not screenshots, so they follow light and dark and the
// language. Their sample content is placeholder text. VoiceOver reads each as one image.

private extension Font {
    static func onboarding(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    static func onboardingMono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// A panel on surface 2 that holds one sketch.
private struct OnboardingPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: 420, alignment: .leading)
            .background(.boardifySurface2, in: .rect(cornerRadius: 18, style: .continuous))
    }
}

/// A section label in mono capitals with a count and an ink rule, as in the app.
private struct OnboardingSectionHeader: View {
    let title: Text
    let count: Int
    var tint: Color = .boardifyInk

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                title
                Spacer()
                Text(count, format: .number)
            }
            .font(.onboardingMono(10, .bold))
            .foregroundStyle(tint)
            Rectangle().fill(tint).frame(height: 1)
        }
    }
}

private struct OnboardingCheckCircle: View {
    var isDone = false
    var size: CGFloat = 14

    var body: some View {
        ZStack {
            Circle().strokeBorder(Color.boardifyInk, lineWidth: 1.2)
            if isDone {
                Circle().fill(Color.boardifyInk)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(.boardifyCard)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Board

struct OnboardingBoardIllustration: View {
    var body: some View {
        OnboardingPanel {
            HStack(alignment: .top, spacing: 10) {
                column(Text("Offen"), count: 2, color: .blue) {
                    card(Text("Preisseite entwerfen", comment: "Onboarding picture: title of a sample task."), meta: "P2")
                    card(Text("Beta-Feedback sammeln", comment: "Onboarding picture: title of a sample task."), meta: "#launch")
                }
                column(Text("In Arbeit"), count: 1, color: .purple) {
                    card(
                        Text("Landingpage-Text", comment: "Onboarding picture: title of a sample task."),
                        meta: "P1 · 2/5",
                        isSelected: true
                    )
                }
                column(Text("Erledigt"), count: 2, color: .green) {
                    card(Text("Domain sichern", comment: "Onboarding picture: title of a sample task."), meta: nil, isDone: true)
                    card(Text("Logo finalisieren", comment: "Onboarding picture: title of a sample task."), meta: nil, isDone: true)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Text(
                "Beispiel-Board mit den Spalten Offen, In Arbeit und Erledigt",
                comment: "Onboarding: VoiceOver description of the picture of a sample board."
            )
        )
        .accessibilityAddTraits(.isImage)
    }

    private func column(
        _ title: Text, count: Int, color: DesignColumnColor, @ViewBuilder cards: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                title
                    .font(.onboarding(12, .bold))
                    .foregroundStyle(.boardifyInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(count, format: .number)
                    .font(.onboardingMono(10))
                    .foregroundStyle(.boardifyInkSecondary)
            }
            Rectangle().fill(Color.boardifyColumn(color)).frame(height: 2)
            cards()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func card(_ title: Text, meta: String?, isDone: Bool = false, isSelected: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 5) {
                OnboardingCheckCircle(isDone: isDone, size: 12)
                    .padding(.top, 1)
                title
                    .font(.onboarding(11, .semibold))
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? Color.boardifyInkSecondary : Color.boardifyInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let meta {
                Text(verbatim: meta)
                    .font(.onboardingMono(9))
                    .foregroundStyle(.boardifyInkSecondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.boardifyCard, in: .rect(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? Color.boardifyInk : Color.boardifyLine, lineWidth: isSelected ? 1.5 : 1)
        )
    }
}

// MARK: - Today

struct OnboardingTodayIllustration: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                Text(Date.now, format: .dateTime.day())
                    .font(.onboarding(52, .light))
                    .foregroundStyle(.boardifyInk)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Date.now, format: .dateTime.weekday(.wide))
                    Text(Date.now, format: .dateTime.month(.wide))
                }
                .font(.onboardingMono(10, .bold))
                .textCase(.uppercase)
                .foregroundStyle(.boardifyInkSecondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("1 überfällig", comment: "Onboarding picture of the Today view: sample counter of overdue tasks.")
                        .font(.onboardingMono(10, .bold))
                        .foregroundStyle(.boardifyDanger)
                    Text("2 Termine · 3 fällig", comment: "Onboarding picture of the Today view: sample counters of events and due tasks.")
                        .font(.onboardingMono(10))
                        .foregroundStyle(.boardifyInkSecondary)
                }
            }
            signalCard
            OnboardingSectionHeader(title: Text("ÜBERFÄLLIG"), count: 1, tint: .boardifyDanger)
            taskRow(
                Text("Rechnung an Kunden senden", comment: "Onboarding picture: title of a sample task."),
                meta: "P1 · Freelance"
            )
            OnboardingSectionHeader(title: Text("FÄLLIG HEUTE"), count: 3)
            taskRow(Text("Landingpage-Text"), meta: "P1 · Website Relaunch")
        }
        .frame(maxWidth: 420)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Text(
                "Beispiel der Heute-Ansicht mit der Karte „Als Nächstes“ und fälligen Aufgaben",
                comment: "Onboarding: VoiceOver description of the picture of the Today view."
            )
        )
        .accessibilityAddTraits(.isImage)
    }

    private var signalCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("ALS NÄCHSTES")
                Spacer()
                Text("IN 40 MIN.", comment: "Onboarding picture of the Today view: sample time left until the next event, in capitals.")
            }
            .font(.onboardingMono(10, .bold))
            Text("Call mit der Steuerberaterin", comment: "Onboarding picture: title of a sample event.")
                .font(.onboarding(17, .bold))
            Text("Belege Q3 bereitlegen", comment: "Onboarding picture: note of a sample event.")
                .font(.onboardingMono(10))
        }
        .foregroundStyle(.boardifyOnSignal)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.boardifySignal, in: .rect(cornerRadius: 16, style: .continuous))
    }

    private func taskRow(_ title: Text, meta: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            OnboardingCheckCircle(size: 18)
            VStack(alignment: .leading, spacing: 2) {
                title
                    .font(.onboarding(14, .medium))
                    .foregroundStyle(.boardifyInk)
                Text(verbatim: meta)
                    .font(.onboardingMono(9))
                    .foregroundStyle(.boardifyInkSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Notes and calendar

struct OnboardingNotesCalendarIllustration: View {
    private let calendar = Calendar.current

    var body: some View {
        VStack(spacing: 12) {
            notes
            week
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Text(
                "Beispiel mit zwei Notizen und einem Wochenkalender",
                comment: "Onboarding: VoiceOver description of the picture of notes and the calendar."
            )
        )
        .accessibilityAddTraits(.isImage)
    }

    private var notes: some View {
        OnboardingPanel {
            VStack(alignment: .leading, spacing: 9) {
                OnboardingSectionHeader(
                    title: Text("NOTIZEN", comment: "Onboarding picture: section label above sample notes, in capitals."),
                    count: 2
                )
                note(
                    Text("Launch-Checkliste", comment: "Onboarding picture: title of a sample note."),
                    preview: Text("App-Store-Texte, Screenshots, Presskit", comment: "Onboarding picture: first line of a sample note."),
                    meta: "1/4 · #launch"
                )
                Rectangle().fill(Color.boardifyLine).frame(height: 1)
                note(
                    Text("Ideen Preismodell", comment: "Onboarding picture: title of a sample note."),
                    preview: Text("Einmalkauf oder Abo? Vergleich der Optionen", comment: "Onboarding picture: first line of a sample note."),
                    meta: nil
                )
            }
        }
    }

    private func note(_ title: Text, preview: Text, meta: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title
                .font(.onboarding(14, .semibold))
                .foregroundStyle(.boardifyInk)
            preview
                .font(.onboarding(12))
                .foregroundStyle(.boardifyInkSecondary)
                .lineLimit(1)
            if let meta {
                Text(verbatim: meta)
                    .font(.onboardingMono(9))
                    .foregroundStyle(.boardifyInkSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The days of the current week; the first one stands for "today" in the picture.
    private var weekDays: [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private var week: some View {
        OnboardingPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(weekDays.first ?? .now, format: .dateTime.month(.wide).year())
                        .font(.onboarding(14, .bold))
                        .foregroundStyle(.boardifyInk)
                    Spacer()
                    Text("WOCHE", comment: "Onboarding picture of the calendar: label of the week view, in capitals.")
                        .font(.onboardingMono(10, .bold))
                        .foregroundStyle(.boardifyInkSecondary)
                }
                HStack(spacing: 0) {
                    ForEach(Array(weekDays.enumerated()), id: \.offset) { index, day in
                        dayCell(day, isSelected: index == 0, hasEvent: [0, 2, 4].contains(index), hasDue: [0, 3, 4].contains(index))
                    }
                }
                Rectangle().fill(Color.boardifyInk).frame(height: 1)
                HStack(alignment: .top, spacing: 10) {
                    OnboardingCheckCircle(size: 16)
                    Text("Landingpage-Text")
                        .font(.onboarding(13, .medium))
                        .foregroundStyle(.boardifyInk)
                }
            }
        }
    }

    private func dayCell(_ day: Date, isSelected: Bool, hasEvent: Bool, hasDue: Bool) -> some View {
        VStack(spacing: 4) {
            Text(day, format: .dateTime.weekday(.short))
                .font(.onboardingMono(9))
                .textCase(.uppercase)
                .foregroundStyle(.boardifyInkSecondary)
            Text(day, format: .dateTime.day())
                .font(.onboarding(13, isSelected ? .bold : .regular))
                .foregroundStyle(isSelected ? Color.boardifyPaper : Color.boardifyInk)
                .frame(width: 26, height: 26)
                .background(isSelected ? Color.boardifyInk : .clear, in: .circle)
            HStack(spacing: 3) {
                // A dot is an event, a ring is something due.
                if hasEvent { Circle().fill(Color.boardifyInk).frame(width: 4, height: 4) }
                if hasDue { Circle().strokeBorder(Color.boardifyInk, lineWidth: 1).frame(width: 4, height: 4) }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity)
    }
}

#Preview("Onboarding – Bilder") {
    ScrollView {
        VStack(spacing: 24) {
            OnboardingBoardIllustration()
            OnboardingTodayIllustration()
            OnboardingNotesCalendarIllustration()
        }
        .padding(20)
    }
    .background(.boardifyPaper)
}
