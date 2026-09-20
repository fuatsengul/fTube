import SwiftUI
import UIKit

/// Remembers which card was focused in each grid, keyed by category.
///
/// Deliberately a reference type: focus moves several times a second, and recording where you
/// are must never invalidate a SwiftUI view. Holding this in `@State` stores the reference, and
/// mutating its contents doesn't trigger a re-render.
@MainActor
final class GridFocusMemory {
    private var ids: [String: String] = [:]

    func id(for key: String) -> String? { ids[key] }
    func set(_ id: String?, for key: String) { ids[key] = id }
    /// Drops positions for categories that no longer exist.
    func keep(only keys: Set<String>) { ids = ids.filter { keys.contains($0.key) } }
}

/// Card sizing for a grid. Defaults match the Home / Channels / History / Saved grids.
struct VideoGridMetrics {
    var targetCardWidth: CGFloat = 265
    var minimumColumns: Int = 3
    var interitemSpacing: CGFloat = 34
    var lineSpacing: CGFloat = 34
    var sideInset: CGFloat = 40
    var topInset: CGFloat = 20
    var bottomInset: CGFloat = 50
}

/// The video grid as a real UIKit collection view.
///
/// Not SwiftUI, for the same reason Search isn't: on this hardware a `LazyVGrid` of SwiftUI
/// cards rebuilds far too much. Every `@FocusState` change in the surrounding view invalidated
/// the grid's body, and because the cards capture closures SwiftUI couldn't compare them and
/// skip the work — so a single step down the category menu re-evaluated every visible card,
/// context menus and all. A collection view reuses a dozen cells, animates focus on the focus
/// engine's own timeline, and builds a long-press menu only when one is actually opened.
final class VideoGridCollectionViewController: UICollectionViewController {
    var onSelect: ((Video) -> Void)?
    var onReachEnd: (() -> Void)?
    var menuProvider: ((Video) -> UIMenu?)?
    /// Playback positions per video id, for the progress bars.
    var resumePositions: [String: Double] = [:]
    /// Reports the focused card so the caller can return here later.
    var onFocusChange: ((String) -> Void)?
    /// The card to focus and scroll to when this grid first appears.
    var restoreID: String?

    private(set) var videos: [Video] = []
    private let metrics: VideoGridMetrics
    private var hasRestored = false

    init(metrics: VideoGridMetrics) {
        self.metrics = metrics
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = metrics.interitemSpacing
        layout.minimumLineSpacing = metrics.lineSpacing
        layout.sectionInset = UIEdgeInsets(top: metrics.topInset, left: metrics.sideInset,
                                           bottom: metrics.bottomInset, right: metrics.sideInset)
        super.init(collectionViewLayout: layout)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .clear
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        // Keeps your place when the grid stays alive; `restoreID` covers the case where it
        // was rebuilt from scratch.
        collectionView.remembersLastFocusedIndexPath = true
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        guard let layout = collectionViewLayout as? UICollectionViewFlowLayout else { return }

        let available = collectionView.bounds.width - metrics.sideInset * 2
        guard available > 0 else { return }

        let fitting = Int((available + metrics.interitemSpacing)
                          / (metrics.targetCardWidth + metrics.interitemSpacing))
        let columns = max(metrics.minimumColumns, fitting)
        let width = ((available - metrics.interitemSpacing * CGFloat(columns - 1))
                     / CGFloat(columns)).rounded(.down)
        let size = CGSize(width: width, height: (width * 9 / 16).rounded(.down) + 100)

        if layout.itemSize != size {
            layout.itemSize = size
            layout.invalidateLayout()
        }
    }

    /// Pushes new data in, doing as little as possible.
    ///
    /// SwiftUI calls this on every surrounding re-render, which includes every step of focus
    /// through the category menu — so the common case, where nothing has actually changed, has
    /// to cost nothing and above all must not disturb focus.
    func update(videos newVideos: [Video], resumePositions newPositions: [String: Double]) {
        let sameList = videos.count == newVideos.count
            && zip(videos, newVideos).allSatisfy { $0.id == $1.id }
        let samePositions = newPositions == resumePositions
        videos = newVideos
        resumePositions = newPositions

        if sameList {
            guard !samePositions else { return }
            // Only the progress bars moved: reconfigure in place rather than reloading, which
            // would throw focus back to the top of the grid.
            let visible = collectionView.indexPathsForVisibleItems
            if !visible.isEmpty { collectionView.reconfigureItems(at: visible) }
            return
        }
        collectionView.reloadData()
        restoreIfNeeded()
    }

    /// Scrolls the remembered card into view. A collection view can't focus a cell it hasn't
    /// laid out, so this has to happen before the focus engine asks us where to go.
    private func restoreIfNeeded() {
        // Before the first layout there is nothing to scroll, so leave it for viewDidAppear.
        guard !hasRestored, collectionView.bounds.width > 0, let restoreID,
              let index = videos.firstIndex(where: { $0.id == restoreID }) else { return }
        hasRestored = true
        collectionView.layoutIfNeeded()
        let path = IndexPath(item: index, section: 0)
        guard index < collectionView.numberOfItems(inSection: 0) else { return }
        collectionView.scrollToItem(at: path, at: .centeredVertically, animated: false)
        setNeedsFocusUpdate()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        restoreIfNeeded()
    }

    private func fraction(for video: Video) -> Double? {
        guard let seconds = resumePositions[video.id], video.lengthSeconds > 0 else { return nil }
        return min(max(seconds / Double(video.lengthSeconds), 0), 1)
    }

    // MARK: - Data source

    override func collectionView(_ collectionView: UICollectionView,
                                 numberOfItemsInSection section: Int) -> Int {
        videos.count
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID,
                                                      for: indexPath)
        if let cell = cell as? VideoCell, indexPath.item < videos.count {
            let video = videos[indexPath.item]
            cell.menuProvider = menuProvider
            cell.configure(with: video, watched: fraction(for: video), showsViewCount: false)
        }
        // Page in more as the end comes into view.
        if indexPath.item >= videos.count - 4 { onReachEnd?() }
        return cell
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < videos.count else { return }
        onSelect?(videos[indexPath.item])
    }

    // MARK: - Focus

    /// Where focus should land when this grid is entered.
    override func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        guard let restoreID, let index = videos.firstIndex(where: { $0.id == restoreID }),
              index < collectionView.numberOfItems(inSection: 0) else { return nil }
        return IndexPath(item: index, section: 0)
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
                                 with coordinator: UIFocusAnimationCoordinator) {
        guard let path = context.nextFocusedIndexPath, path.item < videos.count else { return }
        let id = videos[path.item].id
        restoreID = id
        onFocusChange?(id)
    }
}

/// SwiftUI wrapper for the grid above.
struct VideoGridCollection: UIViewControllerRepresentable {
    let videos: [Video]
    /// Passed straight through rather than pre-computed per card, so building this view stays
    /// free no matter how often the surrounding view re-renders.
    let resumePositions: [String: Double]
    let menuProvider: (Video) -> UIMenu?
    var metrics = VideoGridMetrics()
    var focusMemory: GridFocusMemory?
    var focusKey: String = "default"
    var onReachEnd: (() -> Void)?
    let onSelect: (Video) -> Void

    func makeUIViewController(context: Context) -> VideoGridCollectionViewController {
        let controller = VideoGridCollectionViewController(metrics: metrics)
        controller.restoreID = focusMemory?.id(for: focusKey)
        let memory = focusMemory
        let key = focusKey
        controller.onFocusChange = { id in memory?.set(id, for: key) }
        apply(to: controller)
        return controller
    }

    func updateUIViewController(_ controller: VideoGridCollectionViewController, context: Context) {
        apply(to: controller)
    }

    private func apply(to controller: VideoGridCollectionViewController) {
        controller.onSelect = onSelect
        controller.onReachEnd = onReachEnd
        controller.menuProvider = menuProvider
        controller.update(videos: videos, resumePositions: resumePositions)
    }
}
