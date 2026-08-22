import SwiftUI

/// Everything this profile has chosen never to see again. Its own page because the list grows
/// long — a channel per row, plus the individually hidden videos.
struct HiddenContentView: View {
    @EnvironmentObject private var library: Library

    var body: some View {
        Form {
            if library.blockedChannels.isEmpty && library.blockedVideoIDs.isEmpty {
                Section {
                    Text("Nothing hidden yet. Long-press any video and choose “Never show this video” or “Never show <channel>”.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if !library.blockedChannels.isEmpty {
                Section("Hidden Channels (\(library.blockedChannels.count))") {
                    ForEach(library.blockedChannels) { channel in
                        HStack {
                            Label(channel.name, systemImage: "nosign")
                            Spacer()
                            Button {
                                library.unblockChannel(id: channel.id)
                            } label: {
                                Label("Unhide", systemImage: "arrow.uturn.backward")
                            }
                        }
                    }
                }
            }

            if !library.blockedVideoIDs.isEmpty {
                Section("Hidden Videos (\(library.blockedVideoIDs.count))") {
                    Button {
                        for id in library.blockedVideoIDs { library.unblockVideo(id: id) }
                    } label: {
                        Label("Unhide them all", systemImage: "eye")
                    }
                    Text("Individually hidden videos aren't listed by name — they're only stored as ids.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Hidden")
    }
}
