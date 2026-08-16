import SwiftUI
import UIKit

/// Results shared between the UIKit search controller and the hosted SwiftUI grid.
@MainActor
final class SearchResultsModel: ObservableObject {
    @Published var videos: [Video] = []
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
    /// Set by SearchView; called when the grid reaches its last card.
    var loadMore: (() -> Void)?

    /// Identifies the newest search, so a slower earlier one can't write over it.
    private(set) var searchGeneration = 0

    func beginSearch() -> Int {
        searchGeneration += 1
        message = nil
        isSearching = true
        return searchGeneration
    }

    /// Only the newest search is allowed to put the spinner away.
    func finishSearch(_ token: Int) {
        guard token == searchGeneration else { return }
        isSearching = false
    }
}

/// Apple TV's native search: the system keyboard down the left, results to the right.
///
/// This wraps `UISearchContainerViewController`, which is what Apple's own Search app uses.
/// The important part is that the results live in their *own* view controller — updating them
/// can't relayout the search bar or keyboard, which is what corrupted typing when the whole
/// screen was one SwiftUI view driven by `.searchable`.
/// Note: this deliberately does *not* observe the results model. Observing it would re-render
/// the representable on every keystroke, replacing the hosted results view and knocking the
/// keyboard's focus back to the first key.
struct TVSearchContainer<Results: View>: UIViewControllerRepresentable {
    let placeholder: String
    /// Called (debounced) as the query changes.
    let onQueryChanged: (String) -> Void
    @ViewBuilder let results: () -> Results

    func makeCoordinator() -> Coordinator {
        Coordinator(onQueryChanged: onQueryChanged)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let resultsController = UIHostingController(rootView: results())
        resultsController.view.backgroundColor = .clear

        let searchController = UISearchController(searchResultsController: resultsController)
        searchController.searchResultsUpdater = context.coordinator
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = placeholder
        searchController.searchBar.keyboardType = .default

        context.coordinator.resultsController = resultsController

        // UISearchContainerViewController is designed to be the root of a navigation
        // controller; that's the structure Apple's own Search screen uses, and it's what gives
        // the keyboard a proper focus environment.
        let container = UISearchContainerViewController(searchController: searchController)
        let navigation = UINavigationController(rootViewController: container)
        navigation.isNavigationBarHidden = true
        return navigation
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        // Deliberately empty. The hosted results view observes `SearchResultsModel`, so SwiftUI
        // re-renders it from the inside. Reassigning `rootView` here (the obvious thing to do)
        // invalidates the hosting controller's focus environment, and tvOS then resets focus to
        // the keyboard's first key — which made the keyboard unnavigable with a touchpad remote.
    }

    @MainActor
    final class Coordinator: NSObject, UISearchResultsUpdating {
        var resultsController: UIHostingController<Results>?
        private let onQueryChanged: (String) -> Void

        init(onQueryChanged: @escaping (String) -> Void) {
            self.onQueryChanged = onQueryChanged
        }

        func updateSearchResults(for searchController: UISearchController) {
            onQueryChanged(searchController.searchBar.text ?? "")
        }
    }
}
