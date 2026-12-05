import Foundation

public enum BoardRecurrence: Equatable, Sendable {
    case none
    case daily
    case weekly
    case monthly
    case yearly
    case unknown(raw: String)

    public static func parse(_ raw: String?) -> BoardRecurrence {
        guard let raw else { return .none }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return .none }
        switch trimmed {
        case KnownPersistence.daily:
            return .daily
        case KnownPersistence.weekly:
            return .weekly
        case KnownPersistence.monthly:
            return .monthly
        case KnownPersistence.yearly:
            return .yearly
        default:
            return .unknown(raw: trimmed)
        }
    }

    public var persistenceValue: String? {
        switch self {
        case .none:
            nil
        case .daily:
            KnownPersistence.daily
        case .weekly:
            KnownPersistence.weekly
        case .monthly:
            KnownPersistence.monthly
        case .yearly:
            KnownPersistence.yearly
        case .unknown(let raw):
            raw
        }
    }

    public var isKnownRepeating: Bool {
        switch self {
        case .daily, .weekly, .monthly, .yearly:
            true
        case .none, .unknown:
            false
        }
    }

    private enum KnownPersistence {
        static let daily = "daily"
        static let weekly = "weekly"
        static let monthly = "monthly"
        static let yearly = "yearly"
    }
}

public enum BoardRecurrenceUpdate: Equatable, Sendable {
    case unchanged
    case set(BoardRecurrence)
    case clear
}
