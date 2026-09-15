import UIKit

/// A release row: title on top, then quality / codec / size / health / indexer badges.
final class ReleaseCell: UICollectionViewCell {
    static let reuseID = "ReleaseCell"

    private let titleLabel = UILabel()
    private let badgeStack = UIStackView()
    private let container = UIView()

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

        badgeStack.addArrangedSubview(badge(release.quality.rawValue, tint: .white))
        // The codec badge is the one that matters on this hardware, so it's tinted when the
        // Apple TV can't decode it directly.
        badgeStack.addArrangedSubview(
            badge(release.codec.rawValue, tint: playable ? .white : .systemOrange)
        )
        badgeStack.addArrangedSubview(badge(release.sizeText, tint: .white))
        badgeStack.addArrangedSubview(
            badge(release.healthText, tint: release.isHealthy ? .systemGreen : .systemOrange)
        )
        badgeStack.addArrangedSubview(badge(release.indexer, tint: UIColor(white: 1, alpha: 0.5)))
    }

    private func badge(_ text: String, tint: UIColor) -> UIView {
        let label = PaddedLabel()
        label.text = text
        label.font = .systemFont(ofSize: 18, weight: .semibold)
        label.textColor = tint
        label.backgroundColor = UIColor(white: 1, alpha: 0.10)
        label.layer.cornerRadius = 8
        label.clipsToBounds = true
        return label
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
            // Badges keep their own tints; only the plate and title invert.
        }, completion: nil)
    }
}

/// Search results as a real UIKit collection view.
///
/// Same reason as the video search grid: on tvOS, SwiftUI hosted inside a UIKit focus container
/// hits a focus-engine bug where items are reported as disappearing and focus lands on arbitrary
/// neighbours. UIKit all the way down avoids it.
final class TorrentResultsCollectionViewController: UICollectionViewController {
    var onSelect: ((TorrentRelease) -> Void)?
    var onResultsFocused: (() -> Void)?
    /// Whether a release is directly playable, so the cell can flag it.
    var isPlayable: ((TorrentRelease) -> Bool) = { _ in true }

    private(set) var releases: [TorrentRelease] = []
    private let statusLabel = UILabel()

    init() {
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                            heightDimension: .estimated(150)))
        let group = NSCollectionLayoutGroup.vertical(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(150)),
            subitems: [item]
        )
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 20
        section.contentInsets = .init(top: 40, leading: 60, bottom: 60, trailing: 60)
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout(section: section))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .clear
        collectionView.register(ReleaseCell.self, forCellWithReuseIdentifier: ReleaseCell.reuseID)
        collectionView.remembersLastFocusedIndexPath = true

        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.textColor = UIColor(white: 1, alpha: 0.6)
        statusLabel.font = .systemFont(ofSize: 30, weight: .medium)
        collectionView.backgroundView = statusLabel
    }

    func update(releases: [TorrentRelease], status: String?) {
        self.releases = releases
        statusLabel.text = releases.isEmpty ? status : nil
        collectionView.reloadData()
    }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        releases.count
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ReleaseCell.reuseID, for: indexPath)
        if let cell = cell as? ReleaseCell, indexPath.item < releases.count {
            let release = releases[indexPath.item]
            cell.configure(with: release, playable: isPlayable(release))
        }
        return cell
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < releases.count else { return }
        onSelect?(releases[indexPath.item])
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
                                 with coordinator: UIFocusAnimationCoordinator) {
        if context.nextFocusedIndexPath != nil { onResultsFocused?() }
    }
}
