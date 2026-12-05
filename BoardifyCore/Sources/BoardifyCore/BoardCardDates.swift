import Foundation

/// When a task on a board card is due, as its meta line names it.
public enum BoardCardDue: Equatable, Sendable {
    /// Whole calendar days past the due date, at least 1.
    case overdue(days: Int)
    case today
    case tomorrow
    /// A later day; `showsYear` when it falls in another year than today.
    case day(Date, showsYear: Bool)

    public init?(dueAt: Date?, now: Date, calendar: Calendar) {
        guard let dueAt else { return nil }
        let daysPast = calendar.wholeDays(from: dueAt, to: now)
        switch daysPast {
        case 1...:
            self = .overdue(days: daysPast)
        case 0:
            self = .today
        case -1:
            self = .tomorrow
        default:
            self = .day(dueAt, showsYear: calendar.isDate(dueAt, differentYearFrom: now))
        }
    }
}

/// When a done task on a board card was completed.
public enum BoardCardCompletion: Equatable, Sendable {
    /// Today, with the time of completion.
    case today(Date)
    case yesterday
    /// An earlier day; `showsYear` when it falls in another year than today.
    case day(Date, showsYear: Bool)

    public init?(completedAt: Date?, now: Date, calendar: Calendar) {
        guard let completedAt else { return nil }
        switch calendar.wholeDays(from: completedAt, to: now) {
        case 0:
            self = .today(completedAt)
        case 1:
            self = .yesterday
        default:
            self = .day(completedAt, showsYear: calendar.isDate(completedAt, differentYearFrom: now))
        }
    }
}

extension Calendar {
    /// Calendar days from `start` to `end`, counted between the starts of both days, so a
    /// daylight saving change in between does not shift the count.
    func wholeDays(from start: Date, to end: Date) -> Int {
        dateComponents([.day], from: startOfDay(for: start), to: startOfDay(for: end)).day ?? 0
    }

    func isDate(_ date: Date, differentYearFrom reference: Date) -> Bool {
        component(.year, from: date) != component(.year, from: reference)
    }
}
