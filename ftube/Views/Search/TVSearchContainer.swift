import SwiftUI
import UIKit

/// Results shared between the UIKit search controller and the hosted SwiftUI grid.
@MainActor
final class SearchResultsModel: ObservableObject {
    @Published var videos: [Video] = []
    @Published var isSearching = false
    @Published var message: String?
    @Published var query = ""
}

/// Apple TV's native search: the system keyboard down the left, results to the right.
///
/// This wraps `UISearchContainerViewController`, which is what Apple's own Search app uses.
/// The important part is that the results live in their *own* view controller — updating them
/// can't relayout the search bar or keyboard, which is what corrupted typing when the whole
/// screen was one SwiftUI view driven by `.searchable`.
struct TVSearchContainer<Results: View>: UIViewControllerRepresentable {
    @ObservedObject var model: SearchResultsModel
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
        return UISearchContainerViewController(searchController: searchController)
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        // Only the results controller's content changes; the search bar is left alone.
        context.coordinator.resultsController?.rootView = results()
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
