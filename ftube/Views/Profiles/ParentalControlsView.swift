import SwiftUI

/// Parental controls: the PIN, whether kids may search, and — most importantly — the list of
/// channels kids profiles are allowed to watch. Channels can be found by searching, or picked
/// from what this profile has already watched.
struct ParentalControlsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var screenTime: ScreenTime
    @Environment(\.dismiss) private var dismiss

    @State private var settingPIN = false
    @State private var query = ""
    @State private var found: [Channel] = []
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Kids profiles can only watch the channels you approve here — on Home, in the Channels tab, and in search results. Approve a few to get started.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                // MARK: Find channels
                Section("Find Channels to Approve") {
                    HStack(spacing: 16) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search channels (e.g. Numberblocks)", text: $query)
                            .autocorrectionDisabled()
                            .onChange(of: query) { _, text in scheduleSearch(text) }
                    }

                    if isSearching {
                        HStack(spacing: 12) { ProgressView(); Text("Searching…") }
                    } else if let searchError {
                        Label(searchError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }

                    ForEach(found) { channel in
                        channelRow(channel, approved: isApproved(channel))
                    }
                }

                // MARK: Approved
                Section("Approved Channels (\(profiles.approvedChannels.count))") {
                    if profiles.approvedChannels.isEmpty {
                        Text("None yet — kids profiles will be empty until you approve at least one channel.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(profiles.approvedChannels) { channel in
                        HStack(spacing: 16) {
                            channelAvatar(channel)
                            Text(channel.name)
                            Spacer()
                            Button(role: .destructive) {
                                profiles.removeApproved(channel)
                            } label: {
                                Label("Remove", systemImage: "minus.circle")
                            }
                        }
                    }
                }

                // MARK: From history
                if !addableFromHistory.isEmpty {
                    Section("From Your Watch History") {
                        ForEach(addableFromHistory) { channel in
                            channelRow(channel, approved: false)
                        }
                    }
                }

                // MARK: PIN
                Section("Parental PIN") {
                    if profiles.hasPIN {
                        Label("PIN is set", systemImage: "lock.fill").foregroundStyle(.green)
                        Button { settingPIN = true } label: { Label("Change PIN", systemImage: "pencil") }
                        Button(role: .destructive) { profiles.pin = nil } label: {
                            Label("Remove PIN", systemImage: "lock.open")
                        }
                    } else {
                        Label("No PIN set", systemImage: "lock.open").foregroundStyle(.secondary)
                        Button { settingPIN = true } label: { Label("Set PIN", systemImage: "lock") }
                    }
                    Text("Required to leave a kids profile and to manage profiles. Stored on this device only — a family convenience lock, not strong security.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Daily Screen Time") {
                    if childProfiles.isEmpty {
                        Text("No kids profiles yet.").foregroundStyle(.secondary)
                    }
                    ForEach(childProfiles) { profile in
                        Picker(profile.name, selection: limitBinding(for: profile)) {
                            ForEach(ScreenTime.limitChoices, id: \.self) { minutes in
                                Text(minutes == 0 ? "Unlimited" : "\(minutes) min").tag(minutes)
                            }
                        }
                        Button {
                            screenTime.resetToday(for: profile.id)
                        } label: {
                            Label("Give \(profile.name) a fresh day", systemImage: "arrow.clockwise")
                        }
                    }
                    Text("The countdown only runs while a video is actually playing — browsing, pausing or walking away costs nothing. It resets each day.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Kids Profiles") {
                    Toggle(isOn: $profiles.childSearchEnabled) {
                        VStack(alignment: .leading) {
                            Text("Allow search")
                            Text("Kids' search only looks inside the approved channels, so it can't surface anything else. Turn off for the youngest viewers.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Parental Controls")
        }
        .sheet(isPresented: $settingPIN) {
            PINEntryView(title: "Set a 4-digit PIN", subtitle: "You'll need this to leave kids profiles.") { entered in
                profiles.pin = entered
                return true
            }
        }
    }

    // MARK: - Rows

    private func channelRow(_ channel: Channel, approved: Bool) -> some View {
        Button {
            if !approved { profiles.approve(channel: channel) }
        } label: {
            HStack(spacing: 16) {
                channelAvatar(channel)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.name)
                    if let subs = channel.subCountText {
                        Text(subs).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: approved ? "checkmark.circle.fill" : "plus.circle")
                    .foregroundStyle(approved ? .green : .accentColor)
            }
        }
        .disabled(approved)
    }

    private func channelAvatar(_ channel: Channel) -> some View {
        Group {
            if let url = channel.thumbnailURL {
                AsyncThumbnail(url: url)
            } else {
                Circle().fill(.gray.opacity(0.4))
                    .overlay(Image(systemName: "person.fill").foregroundStyle(.white))
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(Circle())
    }

    // MARK: - Data

    private var childProfiles: [Profile] {
        profiles.profiles.filter(\.isChild)
    }

    /// Reads/writes the per-profile daily limit through the ScreenTime store.
    private func limitBinding(for profile: Profile) -> Binding<Int> {
        Binding(
            get: { screenTime.limit(for: profile.id) },
            set: { screenTime.setLimit($0, for: profile.id) }
        )
    }

    private func isApproved(_ channel: Channel) -> Bool {
        profiles.approvedChannels.contains { $0.id == channel.id }
    }

    private var addableFromHistory: [Channel] {
        let approved = Set(profiles.approvedChannels.map(\.id))
        return library.watchedChannels.filter { !approved.contains($0.id) }.prefix(12).map { $0 }
    }

    private func scheduleSearch(_ text: String) {
        searchTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else {
            found = []
            searchError = nil
            return
        }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return }
            await runSearch(trimmed)
        }
    }

    private func runSearch(_ text: String) async {
        guard let api = settings.api else {
            searchError = "Set an Invidious server in Options."
            return
        }
        isSearching = true
        searchError = nil
        defer { isSearching = false }
        do {
            let channels = try await api.searchChannels(text)
            if !Task.isCancelled {
                found = Array(channels.prefix(12))
                if found.isEmpty { searchError = "No channels found for “\(text)”." }
            }
        } catch {
            if !Task.isCancelled { searchError = error.localizedDescription }
        }
    }
}
