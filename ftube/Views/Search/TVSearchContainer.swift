import SwiftUI
import UIKit

/// Results shared between the search screen and the UIKit results grid.
@MainActor
final class SearchResultsModel: ObservableObject {
    @Published var videos: [Video] = []
    /// Torrent releases for the same query, shown in their own section.
    @Published var releases: [TorrentRelease] = []
    @Published var recents: [String] = []
    /// The household's movies and shows, offered as ready-made searches in an empty box.
    @Published var watchlist: [WatchItem] = []
    /// The last query written to history, so browsing the results doesn't rewrite it on
    /// every focus move.
    var lastCommitted = ""
    /// Which sources the viewer has chosen to search. Published so changing it can re-run the
    /// current query rather than only filtering what's already on screen.
    @Published var scope: SearchScope = .all
    @Published var isSearching = false
    @Published var message: String?
    @Published var query = ""

    /// Held here rather than in `@State` so starting a search doesn't re-render the search
    /// screen — that reassigns the results controller and resets keyboard focus.
    var searchTask: Task<Void, Never>?

    /// Paging state for "load more as you scroll".
    var page = 1
    var canLoadMore = false
    var isLoadingMore = false
    /// Set by SearchView; called when the grid nears its end.
    var loadMore: (() -> Void)?

    /// Identifies the newest search, so a slower earlier one can't write over it.
    private(set) var searchGeneration = 0

    func beginSearch() -> Int {
        searchGeneration += 1
        isSearching = true
        message = nil
        return searchGeneration
    }

    func finishSearch(_ token: Int) {
        guard token == searchGeneration else { return }
        isSearching = false
    }
}

/// Apple TV's native search: the system keyboard alongside results.
///
/// Both halves are UIKit. The results are a `UICollectionViewController` rather than hosted
/// SwiftUI because on tvOS, SwiftUI inside a UIKit focus container hits a known focus-engine
/// bug — items are reported as disappearing and focus lands on arbitrary neighbours, which is
/// exactly the "grid jumps around" behaviour. Apple's own tvOS search samples use a collection
/// view for this reason.
struct TVSearchContainer: UIViewControllerRepresentable {
    @ObservedObject var model: SearchResultsModel
    let placeholder: String
    let onQueryChanged: (String) -> Void
    let onSelect: (Video) -> Void
    /// Fraction watched per video id, for progress bars on the cards.
    let watchedFractions: [String: Double]
    /// Message to show when there are no results.
    let emptyMessage: String
    /// Long-press menu for a result, from the shared VideoActionsProvider.
    let menuProvider: (Video) -> UIMenu?
    let onSelectRelease: (TorrentRelease) -> Void
    /// Focus moved into the results — the point a query counts as committed.
    let onResultsFocused: () -> Void
    let onSelectRecent: (String) -> Void
    let onRemoveRecent: (String) -> Void
    let isPlayable: (TorrentRelease) -> Bool
    /// Whether both sources are in play, which is the only time a scope switch means anything.
    let showsScopeBar: Bool
    let onScopeChange: (SearchScope) -> Void
    /// Queued torrents, shown in the collection rather than the floating banner: a presented
    /// search controller owns focus, so an overlay outside it can't be reached.
    let queued: [QueuedTorrent]
    let onSelectQueued: (QueuedTorrent) -> Void
    let onRemoveQueued: (QueuedTorrent) -> Void
    /// Debug only: pre-fills the search bar so results can be inspected without the keyboard.
    var initialQuery: String?

    func makeCoordinator() -> Coordinator {
        Coordinator(onQueryChanged: onQueryChanged)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let results = CombinedResultsCollectionViewController()
        results.onSelectVideo = onSelect
        results.onSelectRelease = onSelectRelease
        results.onRemoveRecent = onRemoveRecent
        results.isPlayable = isPlayable
        results.onScopeChange = onScopeChange
        results.onSelectQueued = onSelectQueued
        results.onRemoveQueued = onRemoveQueued
        results.onReachEnd = { [weak model] in model?.loadMore?() }
        results.watchedFractions = watchedFractions
        results.videoMenu = menuProvider

        let searchController = UISearchController(searchResultsController: results)
        searchController.searchResultsUpdater = context.coordinator
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = placeholder

        // Stepping into the results puts the keyboard away so the grid gets the full window;
        // it comes back when focus returns to the search bar.
        results.onResultsFocused = { [weak searchController] in
            onResultsFocused()
            searchController?.searchBar.resignFirstResponder()
        }

        // Setting `text` only takes effect before the controller is presented — afterwards
        // tvOS owns the field and the change neither shows nor fires searchResultsUpdater. So
        // the field is updated for display, and the search is run explicitly.
        results.onSelectRecent = { [weak searchController] term in
            // `searchTextField` is iOS-only; `text` is all tvOS exposes, and it only takes
            // effect before presentation — so the search is run explicitly below regardless.
            searchController?.searchBar.text = term
            onSelectRecent(term)
        }
        results.onSelectWatchItem = { [weak searchController] item in
            searchController?.searchBar.text = item.query
            onSelectRecent(item.query)
        }

        // Setting the text drives searchResultsUpdater exactly as typing would.
        if let initialQuery, !initialQuery.isEmpty {
            searchController.searchBar.text = initialQuery
        }
        context.coordinator.results = results

        // The search container has to be the root of a navigation controller — that's the
        // structure Apple's own Search screen uses, and what gives the keyboard a working
        // focus environment.
        let container = UISearchContainerViewController(searchController: searchController)
        let navigation = UINavigationController(rootViewController: container)
        navigation.isNavigationBarHidden = true
        // The tab bar's section pill floats over the top-left corner; without this the search
        // field renders underneath it.
        navigation.additionalSafeAreaInsets.top = 60
        return navigation
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        // Push data into the collection view directly. Nothing is rebuilt, so focus is
        // untouched — the collection view diffs and keeps its focused cell.
        context.coordinator.results?.watchedFractions = watchedFractions
        context.coordinator.results?.videoMenu = menuProvider
        context.coordinator.results?.isPlayable = isPlayable
        // Recent searches are for an empty box. Once there's a query they'd only push the
        // results further down, so they give way to them.
        context.coordinator.results?.update(queued: queued,
                                            watchlist: model.query.isEmpty ? model.watchlist : [],
                                            recents: model.query.isEmpty ? model.recents : [],
                                            videos: model.videos,
                                            releases: model.releases,
                                            showsScopeBar: showsScopeBar,
                                            isSearching: model.isSearching,
                                            status: emptyMessage)
    }

    @MainActor
    final class Coordinator: NSObject, UISearchResultsUpdating {
        var results: CombinedResultsCollectionViewController?
        private let onQueryChanged: (String) -> Void

        init(onQueryChanged: @escaping (String) -> Void) {
            self.onQueryChanged = onQueryChanged
        }

        func updateSearchResults(for searchController: UISearchController) {
            onQueryChanged(searchController.searchBar.text ?? "")
        }
    }
}
