import SwiftUI
import UIKit

/// State shared between the SwiftUI screen and the UIKit results list.
@MainActor
final class TorrentSearchModel: ObservableObject {
    @Published var releases: [TorrentRelease] = []
    @Published var isSearching = false
    @Published var message: String?
    @Published var query = ""

    /// Kept off `@State` so starting a search doesn't re-render the representable, which would
    /// reassign the results controller and knock the keyboard's focus back to the first key.
    var searchTask: Task<Void, Never>?

    private(set) var generation = 0

    func beginSearch() -> Int {
        generation += 1
        isSearching = true
        message = nil
        return generation
    }

    func finishSearch(_ token: Int) {
        guard token == generation else { return }
        isSearching = false
    }
}

/// tvOS's native search screen, with a UIKit release list as the results controller.
struct TorrentSearchContainer: UIViewControllerRepresentable {
    @ObservedObject var model: TorrentSearchModel
    let onQueryChanged: (String) -> Void
    let onSelect: (TorrentRelease) -> Void
    let isPlayable: (TorrentRelease) -> Bool
    let emptyMessage: String
    /// Debug only: pre-fills the search bar so results can be inspected without the keyboard.
    var initialQuery: String?

    func makeCoordinator() -> Coordinator { Coordinator(onQueryChanged: onQueryChanged) }

    func makeUIViewController(context: Context) -> UIViewController {
        let results = TorrentResultsCollectionViewController()
        results.onSelect = onSelect
        results.isPlayable = isPlayable

        let searchController = UISearchController(searchResultsController: results)
        searchController.searchResultsUpdater = context.coordinator
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "Search releases"

        // Moving into the results puts the keyboard away so the list gets the full window.
        results.onResultsFocused = { [weak searchController] in
            searchController?.searchBar.resignFirstResponder()
        }
        // Setting the text drives searchResultsUpdater exactly as typing would.
        if let initialQuery, !initialQuery.isEmpty {
            searchController.searchBar.text = initialQuery
        }
        context.coordinator.results = results

        // The search container must be a navigation controller's root — that's the structure
        // Apple's own search screen uses, and what gives the keyboard a working focus
        // environment.
        let container = UISearchContainerViewController(searchController: searchController)
        let navigation = UINavigationController(rootViewController: container)
        navigation.isNavigationBarHidden = true
        // The tab bar's section pill floats over the top-left corner; without this the search
        // field renders underneath it.
        navigation.additionalSafeAreaInsets.top = 60
        return navigation
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.results?.isPlayable = isPlayable
        context.coordinator.results?.update(releases: model.releases, status: emptyMessage)
    }

    @MainActor
    final class Coordinator: NSObject, UISearchResultsUpdating {
        var results: TorrentResultsCollectionViewController?
        private let onQueryChanged: (String) -> Void

        init(onQueryChanged: @escaping (String) -> Void) { self.onQueryChanged = onQueryChanged }

        func updateSearchResults(for searchController: UISearchController) {
            onQueryChanged(searchController.searchBar.text ?? "")
        }
    }
}
