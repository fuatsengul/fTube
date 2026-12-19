import UIKit

/// A release row: title on top, then quality / codec / size / health / indexer badges.
final class ReleaseCell: UICollectionViewCell {
    static let reuseID = "ReleaseCell"

    private let titleLabel = UILabel()
    private let badgeStack = UIStackView()
    private let container = UIView()
    /// Badges carry two tints: the focused plate is white, so their normal white-on-dark
    /// colouring would be invisible on it.
    private var badges: [(label: PaddedLabel, tint: UIColor, focusedTint: UIColor)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)

        container.backgroundColor = UIColor(white: 1, alpha: 0.06)
        container.layer.cornerRadius = 16
        container.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 26, weight: .medium)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        badgeStack.axis = .horizontal
        badgeStack.spacing = 10
        badgeStack.alignment = .center
        badgeStack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(container)
        container.addSubview(titleLabel)
        container.addSubview(badgeStack)

        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            container.topAnchor.constraint(equalTo: contentView.topAnchor),
            container.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 28),
            titleLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -28),
            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),

            badgeStack.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            badgeStack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            badgeStack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -18),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(with release: TorrentRelease, playable: Bool) {
        titleLabel.text = release.title
        badgeStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        badges = []

        addBadge(release.quality.rawValue, tint: .white, focused: .black)
        // The codec badge is the one that matters on this hardware, so it's tinted when the
        // Apple TV can't decode it directly.
        if playable {
            addBadge(release.codec.rawValue, tint: .white, focused: .black)
        } else {
            addBadge(release.codec.rawValue, tint: .systemOrange, focused: Self.darkOrange)
        }
        addBadge(release.sizeText, tint: .white, focused: .black)
        if release.isHealthy {
            addBadge(release.healthText, tint: .systemGreen, focused: Self.darkGreen)
        } else {
            addBadge(release.healthText, tint: .systemOrange, focused: Self.darkOrange)
        }
        addBadge(release.indexer,
                 tint: UIColor(white: 1, alpha: 0.5),
                 focused: UIColor(white: 0, alpha: 0.5))

        applyBadgeTints()
    }

    // Deeper shades that stay legible on the white focus plate.
    private static let darkGreen = UIColor(red: 0.09, green: 0.42, blue: 0.16, alpha: 1)
    private static let darkOrange = UIColor(red: 0.62, green: 0.32, blue: 0.00, alpha: 1)

    private func addBadge(_ text: String, tint: UIColor, focused: UIColor) {
        let label = PaddedLabel()
        label.text = text
        label.font = .systemFont(ofSize: 18, weight: .semibold)
        label.layer.cornerRadius = 8
        label.clipsToBounds = true
        badges.append((label, tint, focused))
        badgeStack.addArrangedSubview(label)
    }

    /// Repaints badges for the current focus state — on the white plate they need dark text on
    /// a dark wash, otherwise white-on-white makes the row unreadable.
    private func applyBadgeTints() {
        let focused = isFocused
        for badge in badges {
            badge.label.textColor = focused ? badge.focusedTint : badge.tint
            badge.label.backgroundColor = focused
                ? UIColor(white: 0, alpha: 0.08)
                : UIColor(white: 1, alpha: 0.10)
        }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        coordinator.addCoordinatedAnimations({
            if self.isFocused {
                self.container.backgroundColor = .white
                self.titleLabel.textColor = .black
                self.transform = CGAffineTransform(scaleX: 1.03, y: 1.03)
            } else {
                self.container.backgroundColor = UIColor(white: 1, alpha: 0.06)
                self.titleLabel.textColor = .white
                self.transform = .identity
            }
            self.applyBadgeTints()
        }, completion: nil)
    }
}

/// Which source the results are showing.
enum SearchScope: Int, CaseIterable {
    case all, videos, torrents

    var title: String {
        switch self {
        case .all: return "All"
        case .videos: return "YouTube"
        case .torrents: return "Torrents"
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .videos: return "play.rectangle"
        case .torrents: return "arrow.down.circle"
        }
    }
}

/// A scope chip.
final class ScopeCell: UICollectionViewCell {
    static let reuseID = "ScopeCell"

    private let label = UILabel()
    private let icon = UIImageView()
    private var selectedScope = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 22, weight: .semibold)
        icon.contentMode = .scaleAspectFit

        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .horizontal
        stack.spacing = 10
        stack.alignment = .center
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = .init(top: 10, left: 22, bottom: 10, right: 22)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
        ])
        contentView.clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        contentView.layer.cornerRadius = contentView.bounds.height / 2
    }

    func configure(scope: SearchScope, isSelected: Bool) {
        label.text = scope.title
        icon.image = UIImage(systemName: scope.systemImage)
        selectedScope = isSelected
        applyStyle()
    }

    private func applyStyle() {
        let focused = isFocused
        contentView.backgroundColor = focused ? .white
            : UIColor(white: 1, alpha: selectedScope ? 0.22 : 0.08)
        let tint: UIColor = focused ? .black : (selectedScope ? .white : UIColor(white: 1, alpha: 0.55))
        label.textColor = tint
        icon.tintColor = tint
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        coordinator.addCoordinatedAnimations({
            self.applyStyle()
            self.transform = self.isFocused ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
        }, completion: nil)
    }
}

/// A queued torrent, reachable by moving up from the results.
final class QueuedTorrentCell: UICollectionViewCell, UIContextMenuInteractionDelegate {
    static let reuseID = "QueuedTorrentCell"

    var menuProvider: (() -> UIMenu?)?
    private let title = UILabel()
    private let status = UILabel()
    private let icon = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 24, weight: .semibold)
        status.font = .monospacedDigitSystemFont(ofSize: 20, weight: .regular)
        icon.contentMode = .scaleAspectFit

        let text = UIStackView(arrangedSubviews: [title, status])
        text.axis = .horizontal
        text.spacing = 14
        text.alignment = .firstBaseline

        let row = UIStackView(arrangedSubviews: [icon, text])
        row.axis = .horizontal
        row.spacing = 14
        row.alignment = .center
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = .init(top: 12, left: 22, bottom: 12, right: 22)
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentView.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            icon.widthAnchor.constraint(equalToConstant: 26),
        ])
        contentView.layer.cornerRadius = 14
        contentView.clipsToBounds = true
        addInteraction(UIContextMenuInteraction(delegate: self))
        applyStyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let menu = menuProvider?() else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    func configure(item: QueuedTorrent) {
        title.text = item.title
        status.text = item.statusText
        switch item.state {
        case .resolving, .buffering: icon.image = UIImage(systemName: "arrow.down")
        case .ready: icon.image = UIImage(systemName: "play.fill")
        case .failed: icon.image = UIImage(systemName: "exclamationmark.triangle.fill")
        }
        applyStyle()
    }

    private func applyStyle() {
        let focused = isFocused
        contentView.backgroundColor = focused ? .white : UIColor(white: 1, alpha: 0.10)
        title.textColor = focused ? .black : .white
        status.textColor = focused ? UIColor(white: 0, alpha: 0.55) : UIColor(white: 1, alpha: 0.55)
        icon.tintColor = focused ? .black : .systemGreen
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        coordinator.addCoordinatedAnimations({
            self.applyStyle()
            self.transform = self.isFocused ? CGAffineTransform(scaleX: 1.02, y: 1.02) : .identity
        }, completion: nil)
    }
}

/// A past search term, offered when the field is empty.
final class RecentSearchCell: UICollectionViewCell, UIContextMenuInteractionDelegate {
    static let reuseID = "RecentSearchCell"

    /// Set by the controller; returns the menu for this term.
    var menuProvider: ((String) -> UIMenu?)?
    private var term: String?

    private let label = UILabel()
    private let icon = UIImageView(image: UIImage(systemName: "clock.arrow.circlepath"))
    private static let defaultSymbol = "clock.arrow.circlepath"

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 24, weight: .medium)
        label.textColor = .white
        icon.tintColor = UIColor(white: 1, alpha: 0.5)
        icon.contentMode = .scaleAspectFit

        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .horizontal
        stack.spacing = 14
        stack.alignment = .center
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = .init(top: 12, left: 22, bottom: 12, right: 22)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            icon.widthAnchor.constraint(equalToConstant: 26),
        ])
        contentView.layer.cornerRadius = 14
        contentView.backgroundColor = UIColor(white: 1, alpha: 0.06)
        contentView.clipsToBounds = true
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let term, let menu = menuProvider?(term) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(term: String, symbol: String? = nil) {
        self.term = term
        label.text = term
        icon.image = UIImage(systemName: symbol ?? Self.defaultSymbol)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        coordinator.addCoordinatedAnimations({
            let focused = self.isFocused
            self.contentView.backgroundColor = focused ? .white : UIColor(white: 1, alpha: 0.06)
            self.label.textColor = focused ? .black : .white
            self.icon.tintColor = focused ? UIColor(white: 0, alpha: 0.5) : UIColor(white: 1, alpha: 0.5)
            self.transform = focused ? CGAffineTransform(scaleX: 1.03, y: 1.03) : .identity
        }, completion: nil)
    }
}

/// A section heading.
final class SectionHeaderView: UICollectionReusableView {
    static let reuseID = "SectionHeader"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 28, weight: .semibold)
        label.textColor = UIColor(white: 1, alpha: 0.55)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(title: String) { label.text = title }
}

/// Search results from both sources in one list.
///
/// One collection view with a per-section layout rather than two controllers: the results have
/// genuinely different shapes — a video is a 16:9 card, a release is a row of text and badges —
/// and forcing either into the other's form loses information. Compositional layout lets each
/// section keep its own rules while the focus engine still sees a single, coherent list.
final class CombinedResultsCollectionViewController: UICollectionViewController {
    enum Kind: Int, CaseIterable { case queue, scope, watchlist, recents, videos, releases }

    var onSelectVideo: ((Video) -> Void)?
    var onSelectRelease: ((TorrentRelease) -> Void)?
    var onSelectRecent: ((String) -> Void)?
    var onRemoveRecent: ((String) -> Void)?
    var onSelectWatchItem: ((WatchItem) -> Void)?
    var onScopeChange: ((SearchScope) -> Void)?
    var onSelectQueued: ((QueuedTorrent) -> Void)?
    var onRemoveQueued: ((QueuedTorrent) -> Void)?
    /// Which sources are shown. Stacking both meant scrolling past every video to reach a
    /// release, which is the wrong default when you came looking for one.
    var scope: SearchScope = .all
    var onResultsFocused: (() -> Void)?
    var onReachEnd: (() -> Void)?
    var videoMenu: ((Video) -> UIMenu?)?
    var isPlayable: ((TorrentRelease) -> Bool) = { _ in true }
    var watchedFractions: [String: Double] = [:]

    /// Queued torrents live in the collection on this screen, not in the floating banner.
    ///
    /// `UISearchContainerViewController` presents its search controller, and a presented view
    /// controller owns focus exclusively — so an overlay outside it is simply unreachable.
    /// Putting the queue in the collection is what gives it a focus route at all.
    private(set) var queued: [QueuedTorrent] = []
    private(set) var watchlist: [WatchItem] = []
    private(set) var recents: [String] = []
    private(set) var videos: [Video] = []
    private(set) var releases: [TorrentRelease] = []
    /// Only worth showing once there's something to filter, and only when both sources are
    /// actually in play.
    var showsScopeBar = false
    /// Drives the in-flight cue. The background status label only appears when the whole
    /// collection is empty, so with recents on screen a search showed no sign of running.
    var isSearching = false
    private let statusLabel = UILabel()

    private static let sideInset: CGFloat = 60
    private static let targetCardWidth: CGFloat = 340

    init() {
        super.init(collectionViewLayout: Self.makeLayout())
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .clear
        collectionView.remembersLastFocusedIndexPath = true
        collectionView.setCollectionViewLayout(makeInstanceLayout(), animated: false)
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: VideoCell.reuseID)
        collectionView.register(ReleaseCell.self, forCellWithReuseIdentifier: ReleaseCell.reuseID)
        collectionView.register(RecentSearchCell.self, forCellWithReuseIdentifier: RecentSearchCell.reuseID)
        collectionView.register(ScopeCell.self, forCellWithReuseIdentifier: ScopeCell.reuseID)
        collectionView.register(QueuedTorrentCell.self,
                                forCellWithReuseIdentifier: QueuedTorrentCell.reuseID)
        collectionView.register(SectionHeaderView.self,
                                forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                                withReuseIdentifier: SectionHeaderView.reuseID)

        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.textColor = UIColor(white: 1, alpha: 0.6)
        statusLabel.font = .systemFont(ofSize: 30, weight: .medium)
        collectionView.backgroundView = statusLabel
    }

    func update(queued: [QueuedTorrent], watchlist: [WatchItem], recents: [String], videos: [Video],
                releases: [TorrentRelease], showsScopeBar: Bool, isSearching: Bool,
                status: String?) {
        // A download's status changes every couple of seconds. Reloading the whole collection
        // for that reset focus mid-navigation, so when only queue *content* changed, the
        // visible queue rows are refreshed in place instead.
        let structural = queued.map(\.id) != self.queued.map(\.id)
            || recents != self.recents
            || watchlist != self.watchlist
            || videos.map(\.id) != self.videos.map(\.id)
            || releases.map(\.id) != self.releases.map(\.id)
            || showsScopeBar != self.showsScopeBar
            || isSearching != self.isSearching

        self.isSearching = isSearching
        self.queued = queued
        self.recents = recents
        self.watchlist = watchlist
        self.videos = videos
        self.releases = releases
        self.showsScopeBar = showsScopeBar
        let empty = queued.isEmpty && watchlist.isEmpty && recents.isEmpty && videos.isEmpty && releases.isEmpty
        statusLabel.text = empty ? status : nil

        if structural {
            collectionView.reloadData()
        } else {
            refreshVisibleQueueRows()
        }
    }

    private func refreshVisibleQueueRows() {
        for indexPath in collectionView.indexPathsForVisibleItems
        where indexPath.section == Kind.queue.rawValue && indexPath.item < queued.count {
            (collectionView.cellForItem(at: indexPath) as? QueuedTorrentCell)?
                .configure(item: queued[indexPath.item])
        }
    }

    // MARK: - Layout

    private static func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { index, environment in
            section(for: Kind(rawValue: index), isEmpty: false, environment: environment)
        }
    }

    /// The layout that's actually used, installed once the controller exists so it can see
    /// which sections are empty. An empty section otherwise still reserves its heading and
    /// insets — a hundred-odd points of blank space per section above the results.
    private func makeInstanceLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self else { return nil }
            let count = self.collectionView(self.collectionView, numberOfItemsInSection: index)
            return Self.section(for: Kind(rawValue: index), isEmpty: count == 0,
                                environment: environment)
        }
    }

    private static func section(for kind: Kind?, isEmpty: Bool,
                                environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection? {
        guard let kind else { return nil }
        if isEmpty { return collapsedSection() }
        switch kind {
        case .queue:    return listSection(height: 74)
        case .scope:    return scopeSection()
        case .watchlist, .recents: return listSection(height: 74)
        case .videos:   return gridSection(environment: environment)
        case .releases: return listSection(height: 150)
        }
    }

    /// Zero height: no heading, no insets.
    private static func collapsedSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1),
                                          heightDimension: .absolute(1))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size,
                                                     subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = .zero
        return section
    }

    private static func header() -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(56)),
            elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .top
        )
    }

    /// A left-aligned row of chips that scrolls with the content.
    private static func scopeSection() -> NSCollectionLayoutSection {
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .estimated(180),
                                                            heightDimension: .absolute(56)))
        // One subitem in an estimated-width group fits a single chip per line, which stacks
        // them vertically. Passing one item per scope lays them out as a row.
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(56)),
            subitems: Array(repeating: item, count: SearchScope.allCases.count))
        group.interItemSpacing = .fixed(16)
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = .init(top: 20, leading: sideInset, bottom: 24, trailing: sideInset)
        return section      // deliberately no header
    }

    private static func listSection(height: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1),
                                          heightDimension: .estimated(height))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size,
                                                     subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 16
        section.contentInsets = .init(top: 8, leading: Self.sideInset, bottom: 50, trailing: Self.sideInset)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    private static func gridSection(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let available = environment.container.effectiveContentSize.width - sideInset * 2
        let columns = max(3, Int(available / targetCardWidth))
        let spacing: CGFloat = 40
        let width = (available - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        let height = width * 9 / 16 + 100

        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(width),
                                                            heightDimension: .absolute(height)))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
            subitems: Array(repeating: item, count: columns)
        )
        group.interItemSpacing = .fixed(spacing)

        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 34
        section.contentInsets = .init(top: 8, leading: Self.sideInset, bottom: 50, trailing: Self.sideInset)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    // MARK: - Data

    override func numberOfSections(in collectionView: UICollectionView) -> Int { Kind.allCases.count }

    override func collectionView(_ collectionView: UICollectionView,
                                 numberOfItemsInSection section: Int) -> Int {
        switch Kind(rawValue: section) {
        case .queue:    return queued.count
        case .scope:    return showsScopeBar ? SearchScope.allCases.count : 0
        case .watchlist: return watchlist.count
        case .recents:  return recents.count
        case .videos:   return scope == .torrents ? 0 : videos.count
        case .releases: return scope == .videos ? 0 : releases.count
        case .none:     return 0
        }
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 viewForSupplementaryElementOfKind kind: String,
                                 at indexPath: IndexPath) -> UICollectionReusableView {
        let view = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind, withReuseIdentifier: SectionHeaderView.reuseID, for: indexPath)
        let titles: [Kind: String] = [.queue: "Downloading", .scope: "",
                                      .watchlist: "Movies & Shows", .recents: "Recent Searches",
                                      .videos: "Videos", .releases: "Torrents"]
        if let header = view as? SectionHeaderView, let section = Kind(rawValue: indexPath.section) {
            let count = self.collectionView(collectionView, numberOfItemsInSection: indexPath.section)
            if count == 0, isSearching, section == .videos || section == .releases {
                // An empty section that's still waiting says so, rather than looking finished.
                let inScope = (section == .videos && scope != .torrents)
                    || (section == .releases && scope != .videos)
                header.configure(title: inScope ? "\(titles[section] ?? "") — searching…" : "")
            } else {
                // Hide the heading when its section is empty, rather than a floating label.
                header.configure(title: count == 0 ? "" : (titles[section] ?? ""))
            }
        }
        return view
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch Kind(rawValue: indexPath.section) {
        case .scope:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ScopeCell.reuseID, for: indexPath)
            if let scopeValue = SearchScope(rawValue: indexPath.item) {
                (cell as? ScopeCell)?.configure(scope: scopeValue, isSelected: scopeValue == scope)
            }
            return cell

        case .queue:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: QueuedTorrentCell.reuseID, for: indexPath)
            let item = queued[indexPath.item]
            (cell as? QueuedTorrentCell)?.configure(item: item)
            (cell as? QueuedTorrentCell)?.menuProvider = { [weak self] in
                UIMenu(children: [
                    UIAction(title: "Remove from queue", image: UIImage(systemName: "trash"),
                             attributes: .destructive) { _ in self?.onRemoveQueued?(item) },
                ])
            }
            return cell

        case .watchlist:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: RecentSearchCell.reuseID, for: indexPath)
            let item = watchlist[indexPath.item]
            (cell as? RecentSearchCell)?.configure(term: item.label, symbol: item.isShow ? "tv" : "film")
            (cell as? RecentSearchCell)?.menuProvider = nil
            return cell

        case .recents:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: RecentSearchCell.reuseID, for: indexPath)
            (cell as? RecentSearchCell)?.configure(term: recents[indexPath.item])
            // Long-press removes a past search — the same "leave no trace" handling that
            // watch history gets.
            (cell as? RecentSearchCell)?.menuProvider = { [weak self] term in
                UIMenu(children: [
                    UIAction(title: "Remove", image: UIImage(systemName: "trash"),
                             attributes: .destructive) { _ in self?.onRemoveRecent?(term) },
                ])
            }
            return cell

        case .videos:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: VideoCell.reuseID, for: indexPath)
            let video = videos[indexPath.item]
            (cell as? VideoCell)?.configure(with: video, watched: watchedFractions[video.id])
            (cell as? VideoCell)?.menuProvider = videoMenu
            if indexPath.item >= videos.count - 4 { onReachEnd?() }
            return cell

        case .releases:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ReleaseCell.reuseID, for: indexPath)
            let release = releases[indexPath.item]
            (cell as? ReleaseCell)?.configure(with: release, playable: isPlayable(release))
            return cell

        case .none:
            return UICollectionViewCell()
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch Kind(rawValue: indexPath.section) {
        case .queue:
            onSelectQueued?(queued[indexPath.item])
        case .scope:
            guard let picked = SearchScope(rawValue: indexPath.item) else { return }
            scope = picked
            onScopeChange?(picked)
            collectionView.reloadData()
        case .watchlist: onSelectWatchItem?(watchlist[indexPath.item])
        case .recents:  onSelectRecent?(recents[indexPath.item])
        case .videos:   onSelectVideo?(videos[indexPath.item])
        case .releases: onSelectRelease?(releases[indexPath.item])
        case .none:     break
        }
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
                                 with coordinator: UIFocusAnimationCoordinator) {
        if context.nextFocusedIndexPath != nil { onResultsFocused?() }
    }
}
