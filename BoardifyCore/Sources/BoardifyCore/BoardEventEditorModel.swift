import Foundation
import Observation

public enum BoardEventEditorMode: Equatable, Sendable {
    case create(projectID: UUID)
    case edit(eventID: UUID)
}

/// Editor-facing recurrence. `unsupported` keeps a raw value this version cannot expand.
public enum BoardEventRecurrenceChoice: Hashable, Sendable {
    case none
    case daily
    case weekly
    case monthly
    case yearly
    case unsupported(raw: String)

    init(_ recurrence: BoardRecurrence) {
        switch recurrence {
        case .none: self = .none
        case .daily: self = .daily
        case .weekly: self = .weekly
        case .monthly: self = .monthly
        case .yearly: self = .yearly
        case .unknown(let raw): self = .unsupported(raw: raw)
        }
    }

    var recurrence: BoardRecurrence {
        switch self {
        case .none: .none
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        case .unsupported(let raw): .unknown(raw: raw)
        }
    }

    static let supported: [BoardEventRecurrenceChoice] = [.none, .daily, .weekly, .monthly, .yearly]
}

/// Every editable field of an event draft, compared to detect unsaved changes.
private struct BoardEventDraft: Equatable {
    let title: String
    let details: String
    let startsAt: Date
    let endsAt: Date
    let isAllDay: Bool
    let recurrenceChoice: BoardEventRecurrenceChoice
}

private struct RememberedTimedSpan {
    /// The exact timed range; it returns as it was while the all-day days stay untouched.
    let start: Date
    let end: Date
    /// The all-day days the switch produced.
    let firstDay: Date
    let lastDay: Date
    /// Wall-clock time and duration for days that were moved while all-day.
    let timeOfDay: DateComponents
    let duration: TimeInterval
}

private struct RememberedDaySpan {
    let firstDay: Date
    let lastDay: Date
    /// The timed range the switch produced; the day span only returns while it is untouched.
    let timedStart: Date
    let timedEnd: Date
}

/// Draft state and rules for creating or editing one calendar event (a whole series).
/// Shared by the calendar surface and Today.
@MainActor
@Observable
public final class BoardEventEditorModel {
    public private(set) var mode: BoardEventEditorMode?
    public var title = ""
    public var details = ""
    public private(set) var startsAt: Date
    public private(set) var endsAt: Date
    public private(set) var isAllDay = false
    public var recurrenceChoice: BoardEventRecurrenceChoice = .none
    public private(set) var lastMutationError: BoardRepositoryError?

    private var original: CalendarEventValue?
    private var initialRecurrenceChoice: BoardEventRecurrenceChoice = .none
    /// Draft as opened; create and edit share one unsaved-changes rule.
    private var initialDraft: BoardEventDraft?
    /// The timed range the draft had when it last became all-day, and the days that replaced it.
    private var rememberedTimedSpan: RememberedTimedSpan?
    /// Day span the draft had when it last became timed, and the timed range that replaced it.
    private var rememberedDaySpan: RememberedDaySpan?

    private let session: ProfileSession
    private let calendar: Calendar
    private let now: () -> Date

    public init(session: ProfileSession, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.session = session
        self.calendar = calendar
        self.now = now
        let reference = now()
        startsAt = reference
        endsAt = reference
    }

    public var isEditing: Bool { mode != nil }

    public var presentsMutationError: Bool {
        get { lastMutationError != nil }
        set {
            if newValue == false {
                lastMutationError = nil
            }
        }
    }

    /// Supported choices plus the kept raw value when the stored recurrence is unknown.
    public var recurrenceChoices: [BoardEventRecurrenceChoice] {
        if case .unsupported = initialRecurrenceChoice {
            return BoardEventRecurrenceChoice.supported + [initialRecurrenceChoice]
        }
        return BoardEventRecurrenceChoice.supported
    }

    /// True when the edited record is a known repeating series (edits apply to every occurrence).
    public var isEditingSeries: Bool {
        guard let original else { return false }
        return BoardRecurrence.parse(original.recurrenceValue).isKnownRepeating
    }

    public var seriesStart: Date? {
        isEditingSeries ? original?.startsAt : nil
    }

    /// The stored event being edited (nil while creating).
    public var editedEvent: CalendarEventValue? { original }

    public var hasUnsavedChanges: Bool {
        guard mode != nil else { return false }
        guard let initialDraft else { return true }
        return currentDraft != initialDraft
    }

    private var currentDraft: BoardEventDraft {
        BoardEventDraft(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            details: details,
            startsAt: startsAt,
            endsAt: endsAt,
            isAllDay: isAllDay,
            recurrenceChoice: recurrenceChoice
        )
    }

    public func beginCreate(projectID: UUID) {
        let start = nextFullHour(after: now())
        mode = .create(projectID: projectID)
        original = nil
        title = ""
        details = ""
        isAllDay = false
        startsAt = start
        endsAt = start.addingTimeInterval(3_600)
        initialRecurrenceChoice = .none
        recurrenceChoice = .none
        lastMutationError = nil
        forgetRememberedSpans()
        initialDraft = currentDraft
    }

    public func beginEdit(event: CalendarEventValue) {
        mode = .edit(eventID: event.id)
        original = event
        title = event.title
        details = event.details ?? ""
        isAllDay = event.isAllDay
        startsAt = event.startsAt
        endsAt = max(event.startsAt, event.endsAt)
        initialRecurrenceChoice = BoardEventRecurrenceChoice(BoardRecurrence.parse(event.recurrenceValue))
        recurrenceChoice = initialRecurrenceChoice
        lastMutationError = nil
        forgetRememberedSpans()
        initialDraft = currentDraft
    }

    /// All-day on keeps the covered local days. Off returns to the time and duration the draft
    /// had before it became all-day, on its current first day; without such a time it starts at
    /// the next full hour for one hour. Switching straight back restores exactly what was there.
    public func setAllDay(_ newValue: Bool) {
        guard newValue != isAllDay else { return }
        let firstDay = calendar.startOfDay(for: startsAt)
        if newValue {
            let timedStart = startsAt
            let timedEnd = endsAt
            if let rememberedDaySpan, rememberedDaySpan.timedStart == startsAt, rememberedDaySpan.timedEnd == endsAt {
                startsAt = rememberedDaySpan.firstDay
                endsAt = rememberedDaySpan.lastDay
            } else {
                let lastDay = max(firstDay, lastCoveredDay(start: startsAt, end: endsAt))
                startsAt = firstDay
                endsAt = lastDay
            }
            rememberedTimedSpan = RememberedTimedSpan(
                start: timedStart,
                end: timedEnd,
                firstDay: startsAt,
                lastDay: endsAt,
                timeOfDay: calendar.dateComponents([.hour, .minute, .second], from: timedStart),
                duration: max(0, timedEnd.timeIntervalSince(timedStart))
            )
        } else {
            let lastDay = endsAt
            let start: Date
            let end: Date
            if let rememberedTimedSpan, rememberedTimedSpan.firstDay == startsAt, rememberedTimedSpan.lastDay == endsAt {
                start = rememberedTimedSpan.start
                end = rememberedTimedSpan.end
            } else if let rememberedTimedSpan {
                let time = rememberedTimedSpan.timeOfDay
                start = calendar.date(
                    bySettingHour: time.hour ?? 0,
                    minute: time.minute ?? 0,
                    second: time.second ?? 0,
                    of: firstDay
                ) ?? firstDay
                end = start.addingTimeInterval(rememberedTimedSpan.duration)
            } else {
                let hour = calendar.component(.hour, from: nextFullHour(after: now()))
                start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: firstDay) ?? firstDay
                end = start.addingTimeInterval(3_600)
            }
            rememberedDaySpan = RememberedDaySpan(firstDay: firstDay, lastDay: lastDay, timedStart: start, timedEnd: end)
            startsAt = start
            endsAt = end
        }
        isAllDay = newValue
    }

    /// Moves the start and keeps the duration (timed) or the day span (all-day).
    public func setStart(_ newValue: Date) {
        if isAllDay {
            let span = calendar.dateComponents([.day], from: startsAt, to: endsAt).day ?? 0
            let newStart = calendar.startOfDay(for: newValue)
            startsAt = newStart
            endsAt = calendar.date(byAdding: .day, value: max(0, span), to: newStart) ?? newStart
        } else {
            let duration = max(0, endsAt.timeIntervalSince(startsAt))
            startsAt = newValue
            endsAt = newValue.addingTimeInterval(duration)
        }
    }

    /// For all-day events the end is the last covered day (inclusive). Never precedes the start.
    public func setEnd(_ newValue: Date) {
        let candidate = isAllDay ? calendar.startOfDay(for: newValue) : newValue
        endsAt = max(startsAt, candidate)
    }

    @discardableResult
    public func save() -> CalendarEventValue? {
        guard let mode else { return nil }
        let board = session.repositories.board
        do {
            let saved: CalendarEventValue
            switch mode {
            case .create(let projectID):
                saved = try board.createEvent(
                    projectID: projectID,
                    title: title,
                    details: details,
                    startsAt: startsAt,
                    endsAt: endsAt,
                    isAllDay: isAllDay,
                    recurrence: recurrenceChoice.recurrence
                )
            case .edit(let eventID):
                saved = try board.updateEvent(
                    id: eventID,
                    title: title,
                    details: details,
                    startsAt: startsAt,
                    endsAt: endsAt,
                    isAllDay: isAllDay,
                    recurrence: recurrenceUpdate
                )
            }
            clear()
            return saved
        } catch let error as BoardRepositoryError {
            lastMutationError = error
            return nil
        } catch {
            lastMutationError = .invalidEventTitle
            return nil
        }
    }

    /// Deletes the edited record — for a series that is every occurrence.
    @discardableResult
    public func deleteEditedEvent() -> Bool {
        guard case .edit(let eventID) = mode else { return false }
        do {
            try session.repositories.board.deleteEvent(id: eventID)
            clear()
            return true
        } catch let error as BoardRepositoryError {
            lastMutationError = error
            return false
        } catch {
            lastMutationError = .eventNotFound(eventID)
            return false
        }
    }

    public func clear() {
        mode = nil
        original = nil
        title = ""
        details = ""
        isAllDay = false
        initialRecurrenceChoice = .none
        recurrenceChoice = .none
        forgetRememberedSpans()
        initialDraft = nil
    }

    private func forgetRememberedSpans() {
        rememberedTimedSpan = nil
        rememberedDaySpan = nil
    }

    private var recurrenceUpdate: BoardRecurrenceUpdate {
        if recurrenceChoice == initialRecurrenceChoice {
            return .unchanged
        }
        if recurrenceChoice == .none {
            return .clear
        }
        return .set(recurrenceChoice.recurrence)
    }

    private func nextFullHour(after date: Date) -> Date {
        let hourStart = calendar.dateInterval(of: .hour, for: date)?.start ?? date
        return calendar.date(byAdding: .hour, value: 1, to: hourStart) ?? date
    }

    /// A timed span ending exactly at midnight does not cover the following day.
    private func lastCoveredDay(start: Date, end: Date) -> Date {
        let endDay = calendar.startOfDay(for: end)
        if end > start, endDay == end {
            return calendar.date(byAdding: .day, value: -1, to: endDay) ?? endDay
        }
        return endDay
    }
}
