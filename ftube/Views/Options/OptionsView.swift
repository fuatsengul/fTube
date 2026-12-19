import SwiftUI

/// Settings areas, listed in the view's own left-hand menu.
enum OptionsSection: String, CaseIterable, CategoryItem {
    case server, playback, torrents, subtitles, sponsorBlock, remote, sync, parental, hidden, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .server: return "Server"
        case .playback: return "Playback"
        case .torrents: return "Torrent Streaming"
        case .subtitles: return "Subtitles"
        case .sponsorBlock: return "SponsorBlock"
        case .remote: return "Send from Phone"
        case .sync: return "Sync Across TVs"
        case .parental: return "Parental Controls"
        case .hidden: return "Hidden"
        case .about: return "About"
        }
    }

    var systemImage: String {
        switch self {
        case .server: return "server.rack"
        case .playback: return "play.rectangle"
        case .torrents: return "arrow.down.circle"
        case .subtitles: return "captions.bubble"
        case .sponsorBlock: return "forward.end.alt"
        case .remote: return "iphone"
        case .sync: return "arrow.triangle.2.circlepath"
        case .parental: return "lock.shield"
        case .hidden: return "nosign"
        case .about: return "info.circle"
        }
    }
}

struct OptionsView: View {
    @State private var section: OptionsSection = .server

    var body: some View {
        CategoryLayout(
            title: "Options",
            systemImage: "gearshape.fill",
            sections: [
                CategorySection(id: "general", items: [.server, .playback, .torrents, .remote, .sync]),
                CategorySection("Privacy & Family", items: [.sponsorBlock, .parental, .hidden]),
                CategorySection(id: "about", items: [.about]),
            ],
            selection: $section
        ) { section in
            switch section {
            case .server: ServerSettingsView()
            case .playback: PlaybackSettingsView()
            case .torrents: TorrentSettingsView()
            case .subtitles: SubtitleSettingsView()
            case .sponsorBlock: SponsorBlockSettingsView()
            case .remote: RemoteSettingsView()
            case .sync: SyncSettingsView()
            case .parental: ParentalControlsView()
            case .hidden: HiddenContentView()
            case .about: AboutSettingsView()
            }
        }
    }
}
