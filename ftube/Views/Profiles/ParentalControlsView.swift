import SwiftUI

/// Parental controls: the PIN, whether kids may search, and the list of channels kids profiles
/// are allowed to browse.
struct ParentalControlsView: View {
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss

    @State private var settingPIN = false
    @State private var newPIN = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Parental PIN") {
                    if profiles.hasPIN {
                        Label("PIN is set", systemImage: "lock.fill").foregroundStyle(.green)
                        Button { settingPIN = true } label: {
                            Label("Change PIN", systemImage: "pencil")
                        }
                        Button(role: .destructive) { profiles.pin = nil } label: {
                            Label("Remove PIN", systemImage: "lock.open")
                        }
                    } else {
                        Label("No PIN set", systemImage: "lock.open").foregroundStyle(.secondary)
                        Button { settingPIN = true } label: {
                            Label("Set PIN", systemImage: "lock")
                        }
                    }
                    Text("The PIN is required to leave a kids profile and to manage profiles. It's stored on this device only — a family convenience lock, not strong security.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Kids Profiles") {
                    Toggle(isOn: $profiles.childSearchEnabled) {
                        VStack(alignment: .leading) {
                            Text("Allow search")
                            Text("Kids' search only looks inside the approved channels below, so it can't surface anything else. Turn off for the youngest viewers.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Approved Channels") {
                    if profiles.approvedChannels.isEmpty {
                        Text("No channels approved yet. Add from the channels you've watched below — kids profiles will only see videos from these.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(profiles.approvedChannels) { channel in
                        HStack {
                            Label(channel.name, systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Spacer()
                            Button(role: .destructive) {
                                profiles.removeApproved(channel)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                        }
                    }
                }

                if !addableChannels.isEmpty {
                    Section("Add from Your History") {
                        ForEach(addableChannels) { channel in
                            Button {
                                profiles.approve(channel: channel)
                            } label: {
                                Label(channel.name, systemImage: "plus.circle")
                            }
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

    /// Watched channels that aren't approved yet.
    private var addableChannels: [Channel] {
        let approved = Set(profiles.approvedChannels.map(\.id))
        return library.watchedChannels.filter { !approved.contains($0.id) }.prefix(15).map { $0 }
    }
}
