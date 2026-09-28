import SwiftUI

/// Settings are split into focused pages so the sidebar can list them as categories, rather
/// than one long form the viewer has to scroll through.

// MARK: - Server

struct ServerSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var serverDraft = ""
    @State private var connectionState: ConnectionState = .unknown

    enum ConnectionState: Equatable {
        case unknown, checking, ok(String), failed(String)
    }

    var body: some View {
        Form {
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
        }
        .navigationTitle("Server")
        .onAppear { serverDraft = settings.serverURLString }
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

// MARK: - Playback

struct PlaybackSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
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
        }
        .navigationTitle("Playback")
    }
}

// MARK: - SponsorBlock

struct SponsorBlockSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.sponsorBlockEnabled) {
                    VStack(alignment: .leading) {
                        Text("Skip sponsor segments")
                        Text("Community-submitted timestamps from sponsor.ajay.app. fTube asks using a hashed prefix of the video id, so the server is never told which video you're watching.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if settings.sponsorBlockEnabled {
                Section("Categories to skip") {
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
        }
        .navigationTitle("SponsorBlock")
    }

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
}

// MARK: - Remote

struct RemoteSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var remote = RemoteServer.shared

    var body: some View {
        Form {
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
        }
        .navigationTitle("Send from Phone")
    }
}

// MARK: - About

struct AboutSettingsView: View {
    var body: some View {
        Form {
            Section("About") {
                LabeledContent("App", value: "fTube")
                LabeledContent("Version", value: "1.0")
                Text("A clean YouTube front-end for Apple TV, powered by Invidious. No ads, no tracking.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("About")
    }
}

// MARK: - Torrent streaming

struct TorrentSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    @State private var torrDraft = ""
    @State private var prowlarrDraft = ""
    @State private var keyDraft = ""
    @State private var torrStatus: TestResult = .untested
    @State private var prowlarrStatus: TestResult = .untested
    @State private var indexers: [String] = []
    @State private var tmdbDraft = ""

    /// Per-service so one failure can't hide the other's result — a single joined string went
    /// blank whenever both clients failed to build, which just looked like an empty box.
    enum TestResult {
        case untested, testing, ok(String), failed(String)
    }

    var body: some View {
        Form {
            Section("TorrServer") {
                TextField("e.g. 192.168.1.50:8090", text: $torrDraft)
                    .autocorrectionDisabled()
                Button {
                    settings.torrServerURL = torrDraft
                    Task { await testTorrServer() }
                } label: {
                    Label("Save & Test", systemImage: "checkmark.circle")
                }
                statusRow(torrStatus)
                Text("Streams a torrent over HTTP so it plays without downloading the whole file first. http:// is assumed if you leave it out.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Prowlarr") {
                TextField("e.g. 192.168.1.50:9696", text: $prowlarrDraft)
                    .autocorrectionDisabled()
                TextField("Paste the Prowlarr API key", text: $keyDraft)
                    .autocorrectionDisabled()
                Button {
                    settings.prowlarrURL = prowlarrDraft
                    settings.prowlarrAPIKey = keyDraft
                    Task { await testProwlarr() }
                } label: {
                    Label("Save & Test", systemImage: "checkmark.circle")
                }
                statusRow(prowlarrStatus)
                if !indexers.isEmpty {
                    LabeledContent("Indexers", value: indexers.joined(separator: ", "))
                }
                Text("Search uses whatever indexers Prowlarr has configured — fTube doesn't add any of its own.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Artwork") {
                TextField("TMDb API key", text: $tmdbDraft).autocorrectionDisabled()
                Button {
                    settings.tmdbAPIKey = tmdbDraft.trimmingCharacters(in: .whitespaces)
                } label: {
                    Label("Save", systemImage: "checkmark.circle")
                }
                Text("Torrent releases carry only a name, so posters are looked up on TMDb to stop them looking bare next to YouTube thumbnails. Free key from themoviedb.org.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Compatibility") {
                Toggle(isOn: $settings.hideUnplayableReleases) {
                    VStack(alignment: .leading) {
                        Text("Only show releases this Apple TV can play")
                        Text("Hides HEVC/x265, AV1 and 4K. This Apple TV has no hardware HEVC decode, so those either stutter or don't play at all.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Torrent Streaming")
        .onAppear {
            torrDraft = settings.torrServerURL
            prowlarrDraft = settings.prowlarrURL
            keyDraft = settings.prowlarrAPIKey
            tmdbDraft = settings.tmdbAPIKey
        }
    }

    @ViewBuilder
    private func statusRow(_ result: TestResult) -> some View {
        switch result {
        case .untested:
            EmptyView()
        case .testing:
            Label("Testing…", systemImage: "hourglass").foregroundStyle(.secondary)
        case let .ok(detail):
            Label(detail, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case let .failed(detail):
            Label(detail, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }

    private func testTorrServer() async {
        torrStatus = .testing
        guard let api = TorrServerAPI(urlString: settings.torrServerURL) else {
            torrStatus = .failed("That doesn't look like an address — try 192.168.1.105:8090")
            return
        }
        do {
            torrStatus = .ok("Connected — TorrServer \(try await api.version())")
        } catch {
            torrStatus = .failed("Couldn't reach it: \(error.localizedDescription)")
        }
    }

    private func testProwlarr() async {
        prowlarrStatus = .testing
        indexers = []
        guard !settings.prowlarrAPIKey.isEmpty else {
            prowlarrStatus = .failed("Add the API key from Prowlarr → Settings → General.")
            return
        }
        guard let api = ProwlarrAPI(urlString: settings.prowlarrURL, apiKey: settings.prowlarrAPIKey) else {
            prowlarrStatus = .failed("That doesn't look like an address — try 192.168.1.105:9696")
            return
        }
        do {
            let found = try await api.indexers()
            indexers = found
            prowlarrStatus = found.isEmpty
                ? .failed("Connected, but no indexers are enabled in Prowlarr.")
                : .ok("Connected — \(found.count) indexer\(found.count == 1 ? "" : "s")")
        } catch {
            prowlarrStatus = .failed(error.localizedDescription)
        }
    }
}

// MARK: - Subtitles

struct SubtitleSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    @State private var keyDraft = ""
    @State private var userDraft = ""
    @State private var passDraft = ""

    var body: some View {
        Form {
            Section("Preferred Languages") {
                Text("A subtitle track in one of these is turned on automatically when a file carries it, and searches ask for them in this order.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(AppSettings.subtitleLanguageChoices, id: \.code) { choice in
                    Toggle(isOn: binding(for: choice.code)) {
                        HStack {
                            Text(choice.name)
                            if let rank = settings.subtitleLanguages.firstIndex(of: choice.code) {
                                Spacer()
                                Text(rank == 0 ? "First choice" : "Then")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section("OpenSubtitles") {
                if settings.subtitleSearchConfigured {
                    Label("API key set", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label("No API key — search is unavailable", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                TextField("API key", text: $keyDraft).autocorrectionDisabled()
                TextField("Username", text: $userDraft).autocorrectionDisabled()
                TextField("Password", text: $passDraft).autocorrectionDisabled()
                Button {
                    settings.openSubtitlesAPIKey = keyDraft.trimmingCharacters(in: .whitespaces)
                    settings.openSubtitlesUsername = userDraft.trimmingCharacters(in: .whitespaces)
                    settings.openSubtitlesPassword = passDraft
                } label: {
                    Label("Save", systemImage: "checkmark.circle")
                }
                Text("OpenSubtitles requires a per-application key for every request — there's no anonymous access. Register a free one at opensubtitles.com under your profile → API consumers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Subtitles")
        .onAppear {
            keyDraft = settings.openSubtitlesAPIKey
            userDraft = settings.openSubtitlesUsername
            passDraft = settings.openSubtitlesPassword
        }
    }

    /// Toggling keeps the list ordered by the picker's own order, so "first choice" is stable.
    private func binding(for code: String) -> Binding<Bool> {
        Binding(
            get: { settings.subtitleLanguages.contains(code) },
            set: { isOn in
                var chosen = Set(settings.subtitleLanguages)
                if isOn { chosen.insert(code) } else { chosen.remove(code) }
                settings.subtitleLanguages = AppSettings.subtitleLanguageChoices
                    .map(\.code)
                    .filter { chosen.contains($0) }
            }
        )
    }
}
