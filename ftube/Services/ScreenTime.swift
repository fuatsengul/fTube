import Foundation
import Combine

/// Daily screen-time budget for kids profiles, shared by every TV in the house.
///
/// Time is only consumed while a video is actually playing — browsing, pausing or walking away
/// costs nothing. The budget resets each calendar day.
///
/// Across TVs it's a grow-only counter: each TV only ever reports its own seconds for the day
/// (`screenUsed`, keyed by profile, day and device), so two TVs never overwrite each other, and
/// a parent's "fresh day" records how much of the day's total is forgiven (`screenReset`).
/// Used = everyone's seconds − forgiven.
final class ScreenTime: ObservableObject, SyncParticipant {
    /// Seconds used today by the active profile, across every TV.
    @Published private(set) var usedSeconds: Double = 0
    /// Daily limit in minutes for the active profile (0 = unlimited).
    @Published private(set) var limitMinutes: Int = 0

    private var profileID: UUID?
    private let defaults = UserDefaults.standard
    private var sync: SyncEngine { SyncEngine.shared }
    private var lastPublished = Date.distantPast

    /// Minute options a parent can pick from.
    static let limitChoices = [0, 15, 30, 45, 60, 90, 120]

    private static func limitKey(_ id: UUID) -> String { "ftube.screentime.limit.\(id.uuidString)" }
    private static func usedKey(_ id: UUID) -> String { "ftube.screentime.used.\(id.uuidString)" }
    private static func dayKey(_ id: UUID) -> String { "ftube.screentime.day.\(id.uuidString)" }
    private static func sharedKey(_ id: UUID) -> String { "ftube.screentime.shared.\(id.uuidString)" }

    /// Today's counts from other TVs, and what a parent forgave.
    private struct Shared: Codable {
        var day: String
        var others: [String: Double] = [:]
        var forgiven: Double = 0
        var othersTotal: Double { others.values.reduce(0, +) }
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private var today: String { Self.dayFormatter.string(from: Date()) }

    /// This TV's own seconds today.
    private func own(_ id: UUID) -> Double {
        defaults.string(forKey: Self.dayKey(id)) == today ? defaults.double(forKey: Self.usedKey(id)) : 0
    }

    private func setOwn(_ id: UUID, _ seconds: Double) {
        defaults.set(today, forKey: Self.dayKey(id))
        defaults.set(seconds, forKey: Self.usedKey(id))
    }

    private func shared(_ id: UUID) -> Shared {
        if let data = defaults.data(forKey: Self.sharedKey(id)),
           let s = try? JSONDecoder().decode(Shared.self, from: data), s.day == today {
            return s
        }
        return Shared(day: today)
    }

    private func saveShared(_ id: UUID, _ s: Shared) {
        if let data = try? JSONEncoder().encode(s) { defaults.set(data, forKey: Self.sharedKey(id)) }
    }

    /// Today's total for a profile across every TV, less what a parent forgave.
    func used(for id: UUID) -> Double {
        let s = shared(id)
        return max(0, own(id) + s.othersTotal - s.forgiven)
    }

    private func refresh() {
        guard let profileID else { return }
        let seconds = used(for: profileID)
        if seconds != usedSeconds { usedSeconds = seconds }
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
        if defaults.string(forKey: Self.dayKey(profile.id)) != today { setOwn(profile.id, 0) }
        usedSeconds = used(for: profile.id)
    }

    // MARK: - Limits

    func limit(for profileID: UUID) -> Int {
        defaults.integer(forKey: Self.limitKey(profileID))
    }

    func setLimit(_ minutes: Int, for profileID: UUID) {
        defaults.set(minutes, forKey: Self.limitKey(profileID))
        if profileID == self.profileID { limitMinutes = minutes }
        sync.put(SyncSchema.screenLimit, ProfileWireID.wire(profileID), SyncSchema.MinutesValue(minutes: minutes))
    }

    /// Gives back today's budget (a parent letting them watch a bit more) — on every TV.
    func resetToday(for profileID: UUID) {
        var s = shared(profileID)
        s.forgiven = own(profileID) + s.othersTotal
        saveShared(profileID, s)
        if profileID == self.profileID { refresh() }
        sync.put(SyncSchema.screenReset, SyncSchema.item(profileID, today), SyncSchema.SecondsValue(seconds: s.forgiven))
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
        refresh()   // a day can roll over mid-session, and other TVs' time may have come in
        let add = min(seconds, remainingSeconds)
        guard add > 0 else { return }
        setOwn(profileID, own(profileID) + add)
        refresh()
        // Other TVs pick this up on their next sync; every few seconds is plenty.
        if Date().timeIntervalSince(lastPublished) >= 10 || isExhausted { publishOwn() }
    }

    private func publishOwn() {
        guard let profileID else { return }
        let seconds = own(profileID)
        guard seconds > 0 else { return }
        lastPublished = Date()
        sync.put(SyncSchema.screenUsed, Self.usedRecordKey(profileID, today, sync.deviceID),
                 SyncSchema.SecondsValue(seconds: seconds), soon: false)
    }

    private static func usedRecordKey(_ profile: UUID, _ day: String, _ device: String) -> String {
        SyncSchema.item(profile, "\(day)/\(device)")
    }

    /// Moves a profile's limit and today's time to another id.
    func moveData(from: UUID, to: UUID) {
        let minutes = limit(for: from)
        if minutes > 0, limit(for: to) == 0 { defaults.set(minutes, forKey: Self.limitKey(to)) }
        let seconds = own(from)
        if seconds > own(to) { setOwn(to, seconds) }
        for key in [Self.limitKey(from), Self.usedKey(from), Self.dayKey(from), Self.sharedKey(from)] {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: - Sync

    func applyRemote(_ records: [SyncRecord]) {
        var touched = false
        for r in records {
            switch r.ns {
            case SyncSchema.screenLimit:
                guard let id = ProfileWireID.remember(r.key) else { continue }
                let minutes = r.deleted ? 0 : (r.decode(SyncSchema.MinutesValue.self)?.minutes ?? 0)
                defaults.set(minutes, forKey: Self.limitKey(id))
                if id == profileID { limitMinutes = minutes }
            case SyncSchema.screenUsed:
                guard !r.deleted, let (id, rest) = SyncSchema.split(r.key) else { continue }
                let parts = rest.split(separator: "/", maxSplits: 1).map(String.init)
                guard parts.count == 2, parts[0] == today,
                      let seconds = r.decode(SyncSchema.SecondsValue.self)?.seconds else { continue }
                let device = parts[1]
                // Counts only grow, so the larger one is the latest.
                if device == sync.deviceID {
                    if seconds > own(id) { setOwn(id, seconds) }
                } else {
                    var s = shared(id)
                    if seconds > (s.others[device] ?? 0) {
                        s.others[device] = seconds
                        saveShared(id, s)
                    }
                }
                touched = true
            case SyncSchema.screenReset:
                guard let (id, day) = SyncSchema.split(r.key), day == today else { continue }
                var s = shared(id)
                s.forgiven = r.deleted ? 0 : (r.decode(SyncSchema.SecondsValue.self)?.seconds ?? s.forgiven)
                saveShared(id, s)
                touched = true
            default:
                break
            }
        }
        if touched { refresh() }
    }

    /// Limits, and this TV's time today. The server's limits win over this TV's.
    func seed(server: [SyncRecord]) -> [SyncRecord] {
        let prefix = "ftube.screentime.limit."
        var out: [SyncRecord] = []
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(prefix) {
            guard let id = UUID(uuidString: String(key.dropFirst(prefix.count))) else { continue }
            let minutes = (value as? NSNumber)?.intValue ?? 0
            if minutes > 0 {
                out.append(SyncRecord(SyncSchema.screenLimit, ProfileWireID.wire(id),
                                      SyncSchema.MinutesValue(minutes: minutes), at: SyncSchema.seedTime))
            }
            let seconds = own(id)
            if seconds > 0 {
                out.append(SyncRecord(SyncSchema.screenUsed, Self.usedRecordKey(id, today, sync.deviceID),
                                      SyncSchema.SecondsValue(seconds: seconds), at: SyncSchema.nowMillis))
            }
        }
        return out
    }

    /// "24:31" style remaining time.
    var remainingText: String {
        guard isTracked else { return "" }
        let total = Int(remainingSeconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
