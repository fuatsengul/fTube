import SwiftUI

struct OptionsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @ObservedObject private var remote = RemoteServer.shared
    @State private var serverDraft = ""
    @State private var connectionState: ConnectionState = .unknown
    @State private var showParental = false

    enum ConnectionState: Equatable {
        case unknown, checking, ok(String), failed(String)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Profile") {
                    if let profile = profiles.current {
                        HStack(spacing: 18) {
                            Circle()
                                .fill(profile.color)
                                .frame(width: 54, height: 54)
                                .overlay(
                                    Image(systemName: profile.symbol)
                                        .font(.system(size: 24))
                                        .foregroundStyle(.white)
                                )
                            VStack(alignment: .leading) {
                                Text(profile.name).font(.headline)
                                Text(profile.isChild ? "Kids profile" : "Adult profile")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button {
                        profiles.signOut()
                    } label: {
                        Label("Switch Profile", systemImage: "arrow.left.arrow.right")
                    }
                    Button {
                        showParental = true
                    } label: {
                        Label("Parental Controls", systemImage: "lock.shield")
                    }
                }

                Section("Invidious Server") {
                    TextField("https://invidious.example.com", text: $serverDraft)
                        .textContentType(.URL)
                        .autocorrectionDisabled()

                    Button {
                        settings.serverURLString = serverDraft.trimmingCharacters(in: .whitespaces)
                        Task { await testConnection() }
                    } label: {
                        Label("Save & Test Connection", systemImage: "checkmark.circle")
                    }

                    connectionStatusRow

                    Picker("Quick pick", selection: $serverDraft) {
                        ForEach(AppSettings.suggestedServers, id: \.self) { server in
                            Text(server).tag(server)
                        }
                    }
                }

                Section("Playback") {
                    Picker("Preferred resolution", selection: $settings.preferredHeight) {
                        ForEach(AppSettings.resolutionChoices, id: \.self) { h in
                            Text(settings.resolutionLabel(h)).tag(h)
                        }
                    }

                    Toggle(isOn: $settings.proxyStreams) {
                        VStack(alignment: .leading) {
                            Text("Proxy video through server")
                            Text("Off (recommended): play directly from YouTube — faster and more reliable on a home network. On: route through your server if direct playback is blocked.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                }

                Section("Send from Phone or Browser") {
                    Toggle(isOn: $settings.remoteEnabled) {
                        VStack(alignment: .leading) {
                            Text("Accept links over the network")
                            Text("Open the address below on any device on this network and paste a YouTube link to play it here. Only works while fTube is on screen, and never on a kids profile.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if settings.remoteEnabled {
                        if let address = remote.addressText, remote.isRunning {
                            LabeledContent("Address") {
                                Text(address).font(.system(.body, design: .monospaced))
                            }
                        } else {
                            Text("Starting…").foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Hidden") {
                    if library.blockedChannels.isEmpty && library.blockedVideoIDs.isEmpty {
                        Text("Nothing hidden. Long-press any video to never show it — or its channel — again.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(library.blockedChannels) { channel in
                        HStack {
                            Label(channel.name, systemImage: "nosign")
                            Spacer()
                            Button { library.unblockChannel(id: channel.id) } label: {
                                Label("Unhide", systemImage: "arrow.uturn.backward")
                            }
                        }
                    }
                    if !library.blockedVideoIDs.isEmpty {
                        Button {
                            for id in library.blockedVideoIDs { library.unblockVideo(id: id) }
                        } label: {
                            Label("Unhide \(library.blockedVideoIDs.count) hidden video(s)",
                                  systemImage: "eye")
                        }
                    }
                }

                Section("SponsorBlock") {
                    Toggle(isOn: $settings.sponsorBlockEnabled) {
                        VStack(alignment: .leading) {
                            Text("Skip sponsor segments")
                            Text("Community-submitted timestamps from sponsor.ajay.app. fTube asks using a hashed prefix of the video id, so the server is never told which video you're watching.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if settings.sponsorBlockEnabled {
                        ForEach(SponsorCategory.allCases, id: \.self) { category in
                            Toggle(isOn: binding(for: category)) {
                                VStack(alignment: .leading) {
                                    Text(category.title)
                                    Text(category.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Section("About") {
                    LabeledContent("App", value: "fTube")
                    LabeledContent("Version", value: "1.0")
                    Text("A clean YouTube front-end for Apple TV, powered by Invidious. No ads, no tracking.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Options")
        }
        .onAppear { serverDraft = settings.serverURLString }
        .sheet(isPresented: $showParental) { ParentalControlsView() }
    }

    /// Toggle for one SponsorBlock category.
    private func binding(for category: SponsorCategory) -> Binding<Bool> {
        Binding(
            get: { settings.sponsorCategories.contains(category) },
            set: { isOn in
                if isOn {
                    settings.sponsorCategories.insert(category)
                } else {
                    settings.sponsorCategories.remove(category)
                }
            }
        )
    }

    @ViewBuilder
    private var connectionStatusRow: some View {
        switch connectionState {
        case .unknown:
            EmptyView()
        case .checking:
            Label("Testing…", systemImage: "hourglass").foregroundStyle(.secondary)
        case let .ok(detail):
            Label(detail, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case let .failed(detail):
            Label(detail, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }

    private func testConnection() async {
        guard let api = settings.api else {
            connectionState = .failed("Invalid server URL")
            return
        }
        connectionState = .checking
        do {
            let videos = try await api.trending()
            connectionState = .ok("Connected — \(videos.count) trending videos")
        } catch {
            // Trending may be disabled; try popular before declaring failure.
            do {
                _ = try await api.popular()
                connectionState = .ok("Connected")
            } catch {
                connectionState = .failed(error.localizedDescription)
            }
        }
    }
}
