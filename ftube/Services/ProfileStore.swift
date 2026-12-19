import Foundation
import Combine

/// Owns the list of viewer profiles, the active profile, and parental settings.
///
/// Persisted in `UserDefaults` (the durable local store on tvOS). Each profile's history and
/// saved videos live under keys namespaced by profile id — see `Library`. Profiles, PINs, the
/// approved channels and the kids' search switch are shared with the other TVs through sync.
final class ProfileStore: ObservableObject, SyncParticipant {
    @Published private(set) var profiles: [Profile] = []
    /// The profile currently in use. `nil` means "show the profile picker".
    @Published private(set) var current: Profile?

    /// Per-profile 4-digit PINs, keyed by profile id. A profile with a PIN asks for it before
    /// it can be entered or edited. Stored locally in the clear — a family convenience lock,
    /// not real security.
    @Published private(set) var pins: [String: String] = [:]

    /// Whether child profiles may use Search. On by default — kids' search only ever queries
    /// inside the approved channels, so it can't surface anything outside the allowlist.
    @Published var childSearchEnabled: Bool {
        didSet {
            defaults.set(childSearchEnabled, forKey: Keys.childSearch)
            guard !applyingRemote, oldValue != childSearchEnabled else { return }
            sync.put(SyncSchema.family, SyncSchema.childSearch, SyncSchema.BoolValue(value: childSearchEnabled))
        }
    }

    /// Set by the app: whether a profile has been used here (it has lists, or it's on screen).
    var hasData: (UUID) -> Bool = { _ in false }
    /// Set by the app: moves a profile's lists and screen time to another id.
    var adopt: (_ from: UUID, _ to: UUID) -> Void = { _, _ in }

    private var sync: SyncEngine { SyncEngine.shared }
    private var applyingRemote = false

    /// Channel IDs a parent has approved for child profiles.
    @Published private(set) var approvedChannels: [Channel] = []

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let profiles = "ftube.profiles"
        static let lastProfile = "ftube.lastProfileID"
        static let pins = "ftube.profilePINs"
        static let legacyPIN = "ftube.parentalPIN"
        static let childSearch = "ftube.childSearchEnabled"
        static let approved = "ftube.approvedChannels"
        static let migratedV1 = "ftube.profilesMigratedV1"
    }

    var maxProfiles: Int { 6 }
    var canAddProfile: Bool { profiles.count < maxProfiles }

    init() {
        pins = defaults.dictionary(forKey: Keys.pins) as? [String: String] ?? [:]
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
        migrateLegacyPINIfNeeded()
    }

    /// The old single parental PIN becomes each adult profile's own PIN.
    private func migrateLegacyPINIfNeeded() {
        guard let legacy = defaults.string(forKey: Keys.legacyPIN), !legacy.isEmpty else { return }
        for profile in profiles where !profile.isChild {
            pins[profile.id.uuidString] = legacy
        }
        persistPINs()
        defaults.removeObject(forKey: Keys.legacyPIN)
    }

    /// Two adults and one child to start with — all renamable.
    static func defaultProfiles() -> [Profile] {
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
        publish(profile)
    }

    func update(_ profile: Profile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index] = profile
        if current?.id == profile.id { current = profile }
        persistProfiles()
        publish(profile)
    }

    func delete(_ profile: Profile) {
        // Always keep at least one profile.
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == profile.id }
        pins.removeValue(forKey: profile.id.uuidString)
        persistPINs()
        Library.eraseData(for: profile.id)
        if current?.id == profile.id { current = nil }
        persistProfiles()
        sync.delete(SyncSchema.profile, ProfileWireID.wire(profile.id))
    }

    // MARK: - Parental controls

    /// Whether this profile is protected by its own PIN.
    func hasPIN(_ profile: Profile) -> Bool {
        !(pins[profile.id.uuidString] ?? "").isEmpty
    }

    func verify(_ candidate: String, for profile: Profile) -> Bool {
        guard hasPIN(profile) else { return true }
        return candidate == pins[profile.id.uuidString]
    }

    func setPIN(_ pin: String?, for profile: Profile) {
        if let pin, !pin.isEmpty {
            pins[profile.id.uuidString] = pin
        } else {
            pins.removeValue(forKey: profile.id.uuidString)
        }
        persistPINs()
        publish(profile)
    }

    private func persistPINs() {
        defaults.set(pins, forKey: Keys.pins)
    }

    func approve(channel: Channel) {
        guard !approvedChannels.contains(where: { $0.id == channel.id }) else { return }
        approvedChannels.append(channel)
        persistApproved()
        sync.put(SyncSchema.approved, channel.id, SyncSchema.ChannelValue(channel: WireChannel(channel)))
    }

    func removeApproved(_ channel: Channel) {
        approvedChannels.removeAll { $0.id == channel.id }
        persistApproved()
        sync.delete(SyncSchema.approved, channel.id)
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

    // MARK: - Sync

    private func value(_ p: Profile) -> SyncSchema.ProfileValue {
        let pin = pins[p.id.uuidString]
        return SyncSchema.ProfileValue(id: ProfileWireID.wire(p.id), name: p.name, kind: p.isChild ? "CHILD" : "ADULT",
                                       colorIndex: p.colorIndex, symbol: p.symbol,
                                       pin: (pin ?? "").isEmpty ? nil : pin)
    }

    private func publish(_ profile: Profile) {
        guard let stored = profiles.first(where: { $0.id == profile.id }) else { return }
        sync.put(SyncSchema.profile, ProfileWireID.wire(stored.id), value(stored))
    }

    func applyRemote(_ records: [SyncRecord]) {
        var profilesChanged = false, pinsChanged = false, approvedChanged = false
        for r in records {
            switch r.ns {
            case SyncSchema.profile:
                guard let id = ProfileWireID.remember(r.key) else { continue }
                if r.deleted {
                    guard profiles.contains(where: { $0.id == id }) else { continue }
                    profiles.removeAll { $0.id == id }
                    pins.removeValue(forKey: id.uuidString)
                    Library.eraseData(for: id)
                    if current?.id == id { current = nil }
                    profilesChanged = true
                    pinsChanged = true
                } else if let v = r.decode(SyncSchema.ProfileValue.self) {
                    let profile = Profile(id: id, name: v.name, kind: v.kind.uppercased() == "CHILD" ? .child : .adult,
                                          colorIndex: v.colorIndex, symbol: v.symbol)
                    if let index = profiles.firstIndex(where: { $0.id == id }) {
                        profiles[index] = profile
                    } else {
                        profiles.append(profile)
                    }
                    if current?.id == id { current = profile }
                    if let pin = v.pin, !pin.isEmpty { pins[id.uuidString] = pin } else { pins.removeValue(forKey: id.uuidString) }
                    profilesChanged = true
                    pinsChanged = true
                }
            case SyncSchema.approved:
                approvedChannels.removeAll { $0.id == r.key }
                if let channel = r.decode(SyncSchema.ChannelValue.self)?.channel.channel {
                    approvedChannels.append(channel)
                }
                approvedChanged = true
            case SyncSchema.family where r.key == SyncSchema.childSearch:
                if let value = r.decode(SyncSchema.BoolValue.self)?.value, value != childSearchEnabled {
                    applyingRemote = true
                    childSearchEnabled = value
                    applyingRemote = false
                }
            default:
                break
            }
        }
        if profilesChanged { persistProfiles() }
        if pinsChanged { persistPINs() }
        if approvedChanged { persistApproved() }
    }

    /// On joining a server that already has profiles, this TV's profiles that were never used
    /// (the defaults a fresh install makes) are dropped rather than added to everyone's picker,
    /// and a local profile with the same name and kind as one of the family's is merged into it.
    /// Everything else goes up, dated so the server's own copy wins any clash.
    func seed(server: [SyncRecord]) -> [SyncRecord] {
        var onServer: [UUID: SyncRecord] = [:]
        for r in server where r.ns == SyncSchema.profile {
            if let id = ProfileWireID.remember(r.key) { onServer[id] = r }
        }
        if onServer.values.contains(where: { !$0.deleted }) {
            let family: [(UUID, SyncSchema.ProfileValue)] = onServer.compactMap { id, r in
                r.decode(SyncSchema.ProfileValue.self).map { (id, $0) }
            }
            for local in profiles where onServer[local.id] == nil {
                let kind = local.isChild ? "CHILD" : "ADULT"
                guard let match = family.first(where: { id, v in
                    v.kind.uppercased() == kind
                        && v.name.trimmingCharacters(in: .whitespaces).lowercased()
                            == local.name.trimmingCharacters(in: .whitespaces).lowercased()
                        && !profiles.contains(where: { $0.id == id })
                }) else { continue }
                adopt(local.id, match.0)
                profiles.removeAll { $0.id == local.id }
                pins.removeValue(forKey: local.id.uuidString)
                if current?.id == local.id { current = nil }
                if defaults.string(forKey: Keys.lastProfile) == local.id.uuidString {
                    defaults.set(match.0.uuidString, forKey: Keys.lastProfile)
                }
            }
            let defaultNames = Set(Self.defaultProfiles().map(\.name))
            let unused = profiles.filter {
                onServer[$0.id] == nil && defaultNames.contains($0.name) && !hasPIN($0)
                    && !hasData($0.id) && current?.id != $0.id
            }
            if !unused.isEmpty {
                let ids = Set(unused.map(\.id))
                profiles.removeAll { ids.contains($0.id) }
            }
            persistProfiles()
            persistPINs()
        }
        var out = profiles.map { SyncRecord(SyncSchema.profile, ProfileWireID.wire($0.id), value($0), at: SyncSchema.seedTime) }
        out += approvedChannels.map {
            SyncRecord(SyncSchema.approved, $0.id, SyncSchema.ChannelValue(channel: WireChannel($0)), at: SyncSchema.seedTime)
        }
        out.append(SyncRecord(SyncSchema.family, SyncSchema.childSearch,
                              SyncSchema.BoolValue(value: childSearchEnabled), at: SyncSchema.seedTime))
        return out
    }
}
