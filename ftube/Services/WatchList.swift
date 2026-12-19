import Foundation
import Combine

/// A movie or show on the household's watch list.
struct WatchItem: Identifiable, Codable, Equatable {
    /// "movie/<tmdb id>" or "show/<tmdb id>".
    let id: String
    let isShow: Bool
    let tmdbID: Int
    let title: String
    let year: String?
    let addedAt: Int64

    var label: String {
        guard let year, !year.isEmpty else { return title }
        return "\(title) (\(year))"
    }

    /// What to search the indexers for. A show's year is when it started, which release names
    /// don't carry — so shows go by name alone.
    var query: String {
        guard !isShow, let year, !year.isEmpty else { return title }
        return "\(title) \(year)"
    }
}

/// The household's movies and shows, added from the web page (`movie` and `show` records), and
/// which of them each profile has marked watched (`mediaWatched`).
///
/// The TV only reads these: the list is curated on the web page, and here it offers each entry
/// as a ready-made torrent search.
final class WatchList: ObservableObject, SyncParticipant {
    @Published private(set) var items: [WatchItem] = []
    /// `mediaWatched` keys: "<profile>/movie:<id>" or "<profile>/tv:<id>:s<n>e<m>".
    private var watched: Set<String> = []

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let items = "ftube.watchList"
        static let watched = "ftube.mediaWatched"
    }

    init() {
        if let data = defaults.data(forKey: Keys.items),
           let decoded = try? JSONDecoder().decode([WatchItem].self, from: data) {
            items = decoded
        }
        watched = Set(defaults.stringArray(forKey: Keys.watched) ?? [])
    }

    /// What's left for a profile: everything, less the movies it has already seen.
    func unwatched(for profile: UUID?) -> [WatchItem] {
        guard let profile else { return items }
        let prefix = ProfileWireID.wire(profile) + "/movie:"
        return items.filter { $0.isShow || !watched.contains(prefix + String($0.tmdbID)) }
    }

    private struct MediaValue: Decodable {
        var tmdbId: Int
        var title: String?
        var name: String?
        var year: String?
        var addedAt: Int64?
    }

    func applyRemote(_ records: [SyncRecord]) {
        var list = items
        var marks = watched
        for r in records {
            switch r.ns {
            case SyncSchema.movie, SyncSchema.show:
                let id = "\(r.ns)/\(r.key)"
                list.removeAll { $0.id == id }
                guard let v = r.decode(MediaValue.self), let title = v.title ?? v.name else { continue }
                list.append(WatchItem(id: id, isShow: r.ns == SyncSchema.show, tmdbID: v.tmdbId, title: title,
                                      year: v.year, addedAt: v.addedAt ?? r.updatedAt))
            case "mediaWatched":
                if r.deleted { marks.remove(r.key) } else { marks.insert(r.key) }
            default:
                break
            }
        }
        list.sort { $0.addedAt > $1.addedAt }
        if list != items {
            items = list
            if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: Keys.items) }
        }
        if marks != watched {
            watched = marks
            defaults.set(Array(marks), forKey: Keys.watched)
            objectWillChange.send()
        }
    }

    /// Nothing to offer: the list lives on the server.
    func seed(server: [SyncRecord]) -> [SyncRecord] { [] }
}
