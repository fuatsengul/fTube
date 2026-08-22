import UIKit

/// Small in-memory thumbnail cache for the UIKit results grid.
enum ThumbnailCache {
    private static let cache = NSCache<NSURL, UIImage>()

    static func image(for url: URL) async -> UIImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

/// A video cell that behaves like a native tvOS poster: lifts and brightens on focus.
final class VideoCell: UICollectionViewCell, UIContextMenuInteractionDelegate {
    static let reuseID = "VideoCell"

    /// Long-press menu, supplied by the shared VideoActionsProvider.
    var menuProvider: ((Video) -> UIMenu?)?
    private var video: Video?

    private let thumbnail = UIImageView()
    private let durationLabel = PaddedLabel()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let progress = UIView()
    private let progressFill = UIView()
    private var imageTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)

        thumbnail.contentMode = .scaleAspectFill
        thumbnail.clipsToBounds = true
        thumbnail.layer.cornerRadius = 12
        thumbnail.backgroundColor = UIColor(white: 0.15, alpha: 1)
        thumbnail.translatesAutoresizingMaskIntoConstraints = false

        durationLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        durationLabel.textColor = .white
        durationLabel.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        durationLabel.layer.cornerRadius = 8
        durationLabel.clipsToBounds = true
        durationLabel.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 22, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 18)
        subtitleLabel.textColor = UIColor(white: 1, alpha: 0.55)
        subtitleLabel.numberOfLines = 1
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        progress.backgroundColor = UIColor(white: 1, alpha: 0.3)
        progress.layer.cornerRadius = 3
        progress.clipsToBounds = true
        progress.isHidden = true
        progress.translatesAutoresizingMaskIntoConstraints = false
        progressFill.backgroundColor = .systemRed
        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progress.addSubview(progressFill)

        let stack = UIStackView(arrangedSubviews: [thumbnail, titleLabel, subtitleLabel])
        stack.axis = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(12, after: thumbnail)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        contentView.addSubview(durationLabel)
        contentView.addSubview(progress)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            thumbnail.heightAnchor.constraint(equalTo: thumbnail.widthAnchor, multiplier: 9.0 / 16.0),

            durationLabel.trailingAnchor.constraint(equalTo: thumbnail.trailingAnchor, constant: -10),
            durationLabel.bottomAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: -10),

            progress.leadingAnchor.constraint(equalTo: thumbnail.leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: thumbnail.trailingAnchor),
            progress.bottomAnchor.constraint(equalTo: thumbnail.bottomAnchor),
            progress.heightAnchor.constraint(equalToConstant: 6),
            progressFill.leadingAnchor.constraint(equalTo: progress.leadingAnchor),
            progressFill.topAnchor.constraint(equalTo: progress.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progress.bottomAnchor),
        ])
        progressFillWidth = progressFill.widthAnchor.constraint(equalToConstant: 0)
        progressFillWidth?.isActive = true

        // tvOS has no collection-view context-menu delegate method, so the cell hosts the
        // interaction itself. Long-press on the remote opens it while the cell is focused.
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    private var progressFillWidth: NSLayoutConstraint?

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageTask?.cancel()
        thumbnail.image = nil
        progress.isHidden = true
    }

    func configure(with video: Video, watched fraction: Double?) {
        self.video = video
        titleLabel.text = video.title
        subtitleLabel.text = [video.author, video.viewCountText].compactMap { $0 }.joined(separator: " · ")
        durationLabel.text = video.durationText
        durationLabel.isHidden = video.durationText.isEmpty

        if let fraction, fraction > 0 {
            progress.isHidden = false
            progressFillWidth?.constant = bounds.width * fraction
        } else {
            progress.isHidden = true
        }

        imageTask?.cancel()
        guard let url = video.thumbnailURL else { return }
        imageTask = Task { [weak self] in
            let image = await ThumbnailCache.image(for: url)
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.thumbnail.image = image }
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let video, let menu = menuProvider?(video) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    // Native focus treatment — the focus engine drives this, so it always matches where focus
    // actually is.
    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        coordinator.addCoordinatedAnimations({
            if self.isFocused {
                self.transform = CGAffineTransform(scaleX: 1.1, y: 1.1)
                self.layer.shadowColor = UIColor.black.cgColor
                self.layer.shadowOpacity = 0.5
                self.layer.shadowRadius = 20
                self.layer.shadowOffset = CGSize(width: 0, height: 10)
                self.titleLabel.textColor = .white
            } else {
                self.transform = .identity
                self.layer.shadowOpacity = 0
                self.titleLabel.textColor = UIColor(white: 1, alpha: 0.9)
            }
        }, completion: nil)
    }
}

/// Label with padding, used for the duration badge.
final class PaddedLabel: UILabel {
    private let insets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: insets)) }
    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right,
                      height: size.height + insets.top + insets.bottom)
    }
}

/// The search results grid, as a real UIKit collection view.
///
/// Deliberately not SwiftUI: on tvOS, SwiftUI content hosted inside a UIKit focus container
/// (here, `UISearchController`'s results controller) has a well-known focus-engine bug where
/// items are reported as disappearing and focus lands on arbitrary neighbours. Apple's own
/// tvOS search samples use a collection view for exactly this reason.
final class SearchResultsCollectionViewController: UICollectionViewController {
    var onSelect: ((Video) -> Void)?
    var onReachEnd: (() -> Void)?
    /// Called when focus first lands on a result, so the keyboard can step out of the way.
    var onResultsFocused: (() -> Void)?
    /// Long-press menu for a result — supplied by the shared VideoActionsProvider.
    var menuProvider: ((Video) -> UIMenu?)?
    /// Fraction watched per video id, for the progress bars.
    var watchedFractions: [String: Double] = [:]

    private(set) var videos: [Video] = []
    private let statusLabel = UILabel()

    /// Cards are sized to fill the width available, so the grid gains a column (and the cards
    /// grow) once the keyboard collapses and the results have the whole window.
    private let targetCardWidth: CGFloat = 340
    private let minimumColumns = 3
    private let interitemSpacing: CGFloat = 50
    private let sideInset: CGFloat = 50

    init() {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = interitemSpacing
        layout.minimumLineSpacing = 64
        layout.sectionInset = UIEdgeInsets(top: 40, left: sideInset, bottom: 60, right: sideInset)
        super.init(collectionViewLayout: layout)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        guard let layout = collectionViewLayout as? UICollectionViewFlowLayout else { return }

        let available = collectionView.bounds.width - sideInset * 2
        guard available > 0 else { return }

        // As many cards as fit at roughly the target width, never fewer than three.
        let fitting = Int((available + interitemSpacing) / (targetCardWidth + interitemSpacing))
        let columns = max(minimumColumns, fitting)
        let width = ((available - interitemSpacing * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down)
        let size = CGSize(width: width, height: (width * 9 / 16).rounded(.down) + 100)

        if layout.itemSize != size {
            layout.itemSize = size
            layout.invalidateLayout()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .clear
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        collectionView.remembersLastFocusedIndexPath = true

        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.textColor = UIColor(white: 1, alpha: 0.6)
        statusLabel.font = .systemFont(ofSize: 30, weight: .medium)
        collectionView.backgroundView = statusLabel
    }

    func update(videos: [Video], status: String?) {
        self.videos = videos
        statusLabel.text = videos.isEmpty ? status : nil
        collectionView.reloadData()
    }

    // MARK: - Data source

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        videos.count
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: VideoCell.reuseID, for: indexPath)
        if let cell = cell as? VideoCell, indexPath.item < videos.count {
            let video = videos[indexPath.item]
            cell.menuProvider = menuProvider
            cell.configure(with: video, watched: watchedFractions[video.id])
        }
        // Page in more as the end comes into view.
        if indexPath.item >= videos.count - 4 { onReachEnd?() }
        return cell
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < videos.count else { return }
        onSelect?(videos[indexPath.item])
    }

    /// Moving into the results dismisses the keyboard, handing the whole window to the grid.
    override func collectionView(_ collectionView: UICollectionView,
                                 didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
                                 with coordinator: UIFocusAnimationCoordinator) {
        if context.nextFocusedIndexPath != nil {
            onResultsFocused?()
        }
    }
}
