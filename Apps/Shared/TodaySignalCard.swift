import BoardifyCore
import SwiftUI

/// The signal card, recomputed every full minute for the time left and at the exact start and end
/// of each event, so it turns to "JETZT" and gives way on time. `gap` separates it from the
/// header only while it is shown.
struct TodayNextUpCard: View {
    let sections: BoardTodayAggregationResult
    let gap: CGFloat
    let canMutate: Bool
    let onOpenProject: (UUID) -> Void
    let onOpenEvent: (UUID) -> Void

    var body: some View {
        TimelineView(TodayNextUpSchedule(boundaries: TodayNextUp.boundaries(in: sections))) { context in
            if let nextUp = TodayNextUp.resolve(in: sections, now: context.date, calendar: .current) {
                TodaySignalCard(
                    nextUp: nextUp,
                    canMutate: canMutate,
                    onOpenProject: onOpenProject,
                    onOpenEvent: onOpenEvent
                )
                .padding(.top, gap)
            }
        }
    }
}

/// Every full minute and each event boundary, in the order `TodayRefreshDates` gives them.
private struct TodayNextUpSchedule: TimelineSchedule {
    let boundaries: [Date]

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> TodayRefreshDates {
        TodayRefreshDates(from: startDate, boundaries: boundaries, calendar: .current)
    }
}

/// The signal card "Als Nächstes": the event with the time left, or the most urgent task.
/// It opens what it shows, like the rows below.
struct TodaySignalCard: View {
    let nextUp: TodayNextUp
    let canMutate: Bool
    let onOpenProject: (UUID) -> Void
    let onOpenEvent: (UUID) -> Void

    var body: some View {
        if let action {
            Button(action: action) {
                card
            }
            .buttonStyle(.plain)
            .accessibilityHint(hint)
        } else {
            card
                .accessibilityElement(children: .combine)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    label
                    Spacer(minLength: 8)
                    trailing
                }
                VStack(alignment: .leading, spacing: 2) {
                    label
                    trailing
                }
            }
            .font(.boardifySectionLabel)
            .tracking(0.6)
            Text(title)
                .font(.boardifySignalTitle)
                .multilineTextAlignment(.leading)
            Text(verbatim: line.visual)
                .font(.subheadline.weight(.medium))
                .accessibilityLabel(Text(verbatim: line.spoken))
        }
        .foregroundStyle(.boardifyOnSignal)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.boardifySignal, in: .rect(cornerRadius: BoardifyMetrics.signalCornerRadius))
        .contentShape(.rect(cornerRadius: BoardifyMetrics.signalCornerRadius))
    }

    private var label: Text {
        if case .event(_, .endsIn) = nextUp {
            Text("JETZT", comment: "Signal card label in Today while its event is running, in capitals like every section label.")
        } else {
            Text("ALS NÄCHSTES", comment: "Signal card label in Today for what comes next, in capitals like every section label.")
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch nextUp {
        case let .event(_, timing):
            Text(verbatim: Self.timeLeft(timing))
                .accessibilityLabel(Text(verbatim: Self.spokenTimeLeft(timing)))
        case .task(_, isOverdue: true):
            Text("ÜBERFÄLLIG", comment: "Today section label for overdue tasks, in capitals like every section label.")
        case .task(_, isOverdue: false):
            Text("FÄLLIG HEUTE", comment: "Today section label for tasks due today, in capitals like every section label.")
        }
    }

    private var title: String {
        switch nextUp {
        case let .event(item, _): item.occurrence.title
        case let .task(item, _): item.task.title
        }
    }

    /// The start time with the first line of the event's notes, or priority and project of the task.
    private var line: (visual: String, spoken: String) {
        switch nextUp {
        case let .event(item, _):
            let time = item.occurrence.startsAt.formatted(.dateTime.hour().minute())
            let detail = item.occurrence.details?
                .split(whereSeparator: \.isNewline)
                .first
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .flatMap { $0.isEmpty ? nil : $0 }
            let parts = [time, detail ?? item.projectTitle].compactMap { $0 }
            return (parts.joined(separator: " · "), parts.joined(separator: ", "))
        case let .task(item, _):
            let priority = item.task.priority
            let visual = [priority.shortLabel, item.projectTitle].compactMap { $0 }
            let spoken = [priority.spokenLabel, item.projectTitle].compactMap { $0 }
            return (visual.joined(separator: " · "), spoken.joined(separator: ", "))
        }
    }

    private var action: (() -> Void)? {
        switch nextUp {
        case let .event(item, _):
            // Opening an event edits it, which a read-only workspace does not allow.
            guard canMutate else { return nil }
            let eventID = item.occurrence.eventID
            return { onOpenEvent(eventID) }
        case let .task(item, _):
            guard let projectID = item.task.projectID else { return nil }
            return { onOpenProject(projectID) }
        }
    }

    private var hint: Text {
        switch nextUp {
        case .event:
            Text("Öffnet den Termin zum Bearbeiten")
        case .task:
            Text("Wechselt zum Board des Projekts")
        }
    }

    static func timeLeft(_ timing: TodayEventTiming) -> String {
        switch timing {
        case let .startsIn(minutes):
            let hours = minutes / 60
            let rest = minutes % 60
            if hours == 0 {
                return String(localized: "IN \(rest) MIN.", comment: "Signal card in Today: minutes until the event starts, in capitals like every section label.")
            } else if rest == 0 {
                return String(localized: "IN \(hours) STD.", comment: "Signal card in Today: hours until the event starts, in capitals like every section label.")
            } else {
                return String(localized: "IN \(hours) STD. \(rest) MIN.", comment: "Signal card in Today: hours and minutes until the event starts, in capitals like every section label.")
            }
        case let .endsIn(minutes):
            let hours = minutes / 60
            let rest = minutes % 60
            if hours == 0 {
                return String(localized: "NOCH \(rest) MIN.", comment: "Signal card in Today: minutes until the running event ends, in capitals like every section label.")
            } else if rest == 0 {
                return String(localized: "NOCH \(hours) STD.", comment: "Signal card in Today: hours until the running event ends, in capitals like every section label.")
            } else {
                return String(localized: "NOCH \(hours) STD. \(rest) MIN.", comment: "Signal card in Today: hours and minutes until the running event ends, in capitals like every section label.")
            }
        }
    }

    static func spokenTimeLeft(_ timing: TodayEventTiming) -> String {
        switch timing {
        case let .startsIn(minutes):
            String(localized: "in \(Self.spokenDuration(minutes))", comment: "VoiceOver for the time until the next event in Today, for example “in 40 minutes”.")
        case let .endsIn(minutes):
            String(localized: "noch \(Self.spokenDuration(minutes))", comment: "VoiceOver for the time until the running event in Today ends, for example “40 minutes left”.")
        }
    }

    private static func spokenDuration(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }
}
