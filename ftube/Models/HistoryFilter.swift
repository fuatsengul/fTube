import Foundation

/// Time windows for the History tab, shown as sidebar entries.
enum HistoryFilter: String, CaseIterable, CategoryItem {
    case today
    case week
    case month
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .week: return "Last 7 Days"
        case .month: return "Last 30 Days"
        case .all: return "All History"
        }
    }

    var systemImage: String {
        switch self {
        case .today: return "clock"
        case .week: return "calendar"
        case .month: return "calendar.badge.clock"
        case .all: return "clock.arrow.circlepath"
        }
    }

    /// How far back this window reaches; nil means everything.
    var cutoff: Date? {
        let calendar = Calendar.current
        switch self {
        case .today: return calendar.startOfDay(for: Date())
        case .week: return calendar.date(byAdding: .day, value: -7, to: Date())
        case .month: return calendar.date(byAdding: .day, value: -30, to: Date())
        case .all: return nil
        }
    }
}
