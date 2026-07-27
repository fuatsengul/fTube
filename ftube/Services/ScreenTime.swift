import Foundation
import Combine

/// Daily screen-time budget for kids profiles.
///
/// Time is only consumed while a video is actually playing — browsing, pausing or walking away
/// costs nothing. The budget resets each calendar day.
final class ScreenTime: ObservableObject {
    /// Seconds used today by the active profile.
    @Published private(set) var usedSeconds: Double = 0
    /// Daily limit in minutes for the active profile (0 = unlimited).
    @Published private(set) var limitMinutes: Int = 0

    private var profileID: UUID?
    private let defaults = UserDefaults.standard

    /// Minute options a parent can pick from.
    static let limitChoices = [0, 15, 30, 45, 60, 90, 120]

    private static func limitKey(_ id: UUID) -> String { "ftube.screentime.limit.\(id.uuidString)" }
    private static func usedKey(_ id: UUID) -> String { "ftube.screentime.used.\(id.uuidString)" }
    private static func dayKey(_ id: UUID) -> String { "ftube.screentime.day.\(id.uuidString)" }

    private var today: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    // MARK: - Profile switching

    /// Points the tracker at a profile, rolling the day over if needed.
    func configure(profile: Profile?) {
        guard let profile else {
            profileID = nil
            usedSeconds = 0
            limitMinutes = 0
            return
        }
        profileID = profile.id
        limitMinutes = defaults.integer(forKey: Self.limitKey(profile.id))

        // New day → fresh budget.
        let storedDay = defaults.string(forKey: Self.dayKey(profile.id))
        if storedDay != today {
            defaults.set(today, forKey: Self.dayKey(profile.id))
            defaults.set(0.0, forKey: Self.usedKey(profile.id))
            usedSeconds = 0
        } else {
            usedSeconds = defaults.double(forKey: Self.usedKey(profile.id))
        }
    }

    // MARK: - Limits

    func limit(for profileID: UUID) -> Int {
        defaults.integer(forKey: Self.limitKey(profileID))
    }

    func setLimit(_ minutes: Int, for profileID: UUID) {
        defaults.set(minutes, forKey: Self.limitKey(profileID))
        if profileID == self.profileID { limitMinutes = minutes }
    }

    /// Gives back today's budget (a parent letting them watch a bit more).
    func resetToday(for profileID: UUID) {
        defaults.set(0.0, forKey: Self.usedKey(profileID))
        defaults.set(today, forKey: Self.dayKey(profileID))
        if profileID == self.profileID { usedSeconds = 0 }
    }

    // MARK: - Counting

    var isTracked: Bool { profileID != nil && limitMinutes > 0 }

    var remainingSeconds: Double {
        guard isTracked else { return .infinity }
        return max(0, Double(limitMinutes * 60) - usedSeconds)
    }

    var isExhausted: Bool { isTracked && remainingSeconds <= 0 }

    /// Called by the player on each tick while video is actually playing.
    func addPlaybackTime(_ seconds: Double) {
        guard isTracked, let profileID else { return }
        usedSeconds = min(usedSeconds + seconds, Double(limitMinutes * 60))
        defaults.set(usedSeconds, forKey: Self.usedKey(profileID))
    }

    /// "24:31" style remaining time.
    var remainingText: String {
        guard isTracked else { return "" }
        let total = Int(remainingSeconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
