import Foundation
import Combine

/// Owns the list of viewer profiles, the active profile, and parental settings.
///
/// Persisted in `UserDefaults` (the durable local store on tvOS). Each profile's history and
/// saved videos live under keys namespaced by profile id — see `Library`.
final class ProfileStore: ObservableObject {
    @Published private(set) var profiles: [Profile] = []
    /// The profile currently in use. `nil` means "show the profile picker".
    @Published private(set) var current: Profile?

    /// Parental PIN (4 digits). When set, leaving a child profile and opening parental
    /// controls require it. Stored locally in the clear — this is a family convenience lock,
    /// not real security.
    @Published var pin: String? {
        didSet { defaults.set(pin, forKey: Keys.pin) }
    }

    /// Whether child profiles may use Search. On by default — kids' search only ever queries
    /// inside the approved channels, so it can't surface anything outside the allowlist.
    @Published var childSearchEnabled: Bool {
        didSet { defaults.set(childSearchEnabled, forKey: Keys.childSearch) }
    }

    /// Channel IDs a parent has approved for child profiles.
    @Published private(set) var approvedChannels: [Channel] = []

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let profiles = "ftube.profiles"
        static let lastProfile = "ftube.lastProfileID"
        static let pin = "ftube.parentalPIN"
        static let childSearch = "ftube.childSearchEnabled"
        static let approved = "ftube.approvedChannels"
        static let migratedV1 = "ftube.profilesMigratedV1"
    }

    var maxProfiles: Int { 6 }
    var canAddProfile: Bool { profiles.count < maxProfiles }

    init() {
        pin = defaults.string(forKey: Keys.pin)
        childSearchEnabled = defaults.object(forKey: Keys.childSearch) as? Bool ?? true

        if let data = defaults.data(forKey: Keys.profiles),
           let decoded = try? JSONDecoder().decode([Profile].self, from: data),
           !decoded.isEmpty {
            profiles = decoded
        } else {
            profiles = Self.defaultProfiles()
            persistProfiles()
        }

        if let data = defaults.data(forKey: Keys.approved),
           let decoded = try? JSONDecoder().decode([Channel].self, from: data) {
            approvedChannels = decoded
        }

        migrateLegacyLibraryIfNeeded()
    }

    /// Two adults and one child to start with — all renamable.
    private static func defaultProfiles() -> [Profile] {
        [
            Profile(name: "Profile 1", kind: .adult, colorIndex: 0, symbol: "person.fill"),
            Profile(name: "Profile 2", kind: .adult, colorIndex: 1, symbol: "person.crop.circle.fill"),
            Profile(name: "Kids", kind: .child, colorIndex: 2, symbol: "teddybear.fill"),
        ]
    }

    /// Moves pre-profiles history/saved data onto the first profile so nothing is lost.
    private func migrateLegacyLibraryIfNeeded() {
        guard !defaults.bool(forKey: Keys.migratedV1), let first = profiles.first else { return }
        if let history = defaults.data(forKey: "futube.history") {
            defaults.set(history, forKey: "ftube.history.\(first.id.uuidString)")
        }
        if let saved = defaults.data(forKey: "futube.saved") {
            defaults.set(saved, forKey: "ftube.saved.\(first.id.uuidString)")
        }
        defaults.set(true, forKey: Keys.migratedV1)
    }

    // MARK: - Selection

    func select(_ profile: Profile) {
        current = profile
        defaults.set(profile.id.uuidString, forKey: Keys.lastProfile)
    }

    /// Returns to the profile picker.
    func signOut() {
        current = nil
    }

    var lastUsedProfile: Profile? {
        guard let raw = defaults.string(forKey: Keys.lastProfile), let id = UUID(uuidString: raw) else { return nil }
        return profiles.first { $0.id == id }
    }

    // MARK: - CRUD

    func add(_ profile: Profile) {
        guard canAddProfile else { return }
        profiles.append(profile)
        persistProfiles()
    }

    func update(_ profile: Profile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index] = profile
        if current?.id == profile.id { current = profile }
        persistProfiles()
    }

    func delete(_ profile: Profile) {
        // Always keep at least one profile.
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == profile.id }
        Library.eraseData(for: profile.id)
        if current?.id == profile.id { current = nil }
        persistProfiles()
    }

    // MARK: - Parental controls

    func verify(pin candidate: String) -> Bool {
        guard let pin, !pin.isEmpty else { return true } // no PIN set → unlocked
        return candidate == pin
    }

    var hasPIN: Bool { !(pin ?? "").isEmpty }

    func approve(channel: Channel) {
        guard !approvedChannels.contains(where: { $0.id == channel.id }) else { return }
        approvedChannels.append(channel)
        persistApproved()
    }

    func removeApproved(_ channel: Channel) {
        approvedChannels.removeAll { $0.id == channel.id }
        persistApproved()
    }

    // MARK: - Persistence

    private func persistProfiles() {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: Keys.profiles)
    }

    private func persistApproved() {
        guard let data = try? JSONEncoder().encode(approvedChannels) else { return }
        defaults.set(data, forKey: Keys.approved)
    }
}
