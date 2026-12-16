import SwiftUI
import UIKit // HARNESS

@main
struct FTubeApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var profiles = ProfileStore()
    @StateObject private var library = Library()
    @StateObject private var screenTime = ScreenTime()
    @StateObject private var coordinator = PlaybackCoordinator()
    @StateObject private var torrentQueue = TorrentQueue()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(profiles)
                .environmentObject(library)
                .environmentObject(screenTime)
                .environmentObject(coordinator)
                .environmentObject(torrentQueue)
                .environment(\.torrentQueue, torrentQueue)
                .preferredColorScheme(.dark)
        }
    }
}

/// Shows the profile picker until a profile is chosen, then the main tabs.
struct RootView: View {
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var screenTime: ScreenTime
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @Environment(\.scenePhase) private var scenePhase

    /// When the app last went away, so we can ask who's watching after a real absence.
    @State private var leftAt: Date?
    /// Away longer than this and the profile picker comes back — someone else may be watching.
    private let reaskAfter: TimeInterval = 10 * 60

    private var args: [String] { ProcessInfo.processInfo.arguments }

    var body: some View {
        Group {
            if args.contains("-sleepdemo") {
                SleepingAnimalView()
            } else if let current = profiles.current {
                RootTabView()
                    .id(current.id) // rebuild tabs when switching profiles
            } else {
                ProfilePickerView()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background, .inactive:
                if leftAt == nil { leftAt = Date() }
            case .active:
                // Coming back after a while, return to "Who's watching?" rather than dropping
                // straight into whoever was last using it — unless a video is open, in which
                // case the viewer clearly just stepped out of the app and wants to carry on.
                if let leftAt, Date().timeIntervalSince(leftAt) > reaskAfter,
                   profiles.current != nil, coordinator.session == nil {
                    profiles.signOut()
                }
                leftAt = nil
            @unknown default:
                break
            }
        }
        .onChange(of: profiles.current) { _, profile in
            library.load(profile: profile?.id)
            screenTime.configure(profile: profile)
        }
        .onAppear {
            // Debug: `-autoprofile` skips the picker; `-kidsdemo` enters the kids profile with
            // a 30-minute budget so the countdown pill can be inspected.
            let kids = args.contains("-kidsdemo")
            guard args.contains("-autoprofile") || kids, profiles.current == nil else { return }
            let target = kids ? profiles.profiles.first(where: \.isChild) : profiles.profiles.first
            guard let target else { return }
            if kids { screenTime.setLimit(30, for: target.id) }
            profiles.select(target)
            library.load(profile: target.id)
            screenTime.configure(profile: target)
            // HARNESS-BEGIN
            if args.contains("-torrenterase") {
                let ref = TorrentRef(magnet: "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567",
                                     infoHash: "0123456789abcdef0123456789abcdef01234567", fileIndex: 1,
                                     fileName: "Some.Movie.2024.1080p.WEB-DL.x264-GRP.mkv", fileSizeBytes: 1_000_000)
                let item = Video.forTorrent(ref, title: "Some Movie", durationSeconds: 6000)
                library.recordWatch(item)
                Task {
                    try? await Task.sleep(for: .seconds(9))
                    func cells(_ v: UIView) -> [VideoCell] { (v as? VideoCell).map { [$0] } ?? v.subviews.flatMap(cells) }
                    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
                    let all = windows.flatMap { cells($0) }.filter { $0.window != nil && !$0.isHidden }
                    guard let cell = all.min(by: { $0.convert(CGPoint.zero, to: nil).x < $1.convert(CGPoint.zero, to: nil).x }),
                          let interaction = cell.interactions.compactMap({ $0 as? UIContextMenuInteraction }).first else { FTLog("HARNESS no cell \(all.count)"); return }
                    let sel = NSSelectorFromString("_presentMenuAtLocation:")
                    FTLog("HARNESS presenting menu responds=\(interaction.responds(to: sel))")
                    typealias Fn = @convention(c) (AnyObject, Selector, CGPoint) -> Void
                    unsafeBitCast(interaction.method(for: sel), to: Fn.self)(interaction, sel, CGPoint(x: 20, y: 20))
                    try? await Task.sleep(for: .seconds(3))
                    func views(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(views) }
                    let wins = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
                    let all2 = wins.flatMap { views($0) }
                    let cvs = all2.compactMap { $0 as? UICollectionView }.filter { !($0.delegate is VideoGridCollectionViewController) }
                    for cv in cvs {
                        FTLog("HARNESS cv \(type(of: cv)) delegate=\(cv.delegate.map { String(describing: type(of: $0)) } ?? "nil") items=\(cv.numberOfSections > 0 ? cv.numberOfItems(inSection: 0) : -1)")
                    }
                    let labels = all2.compactMap { $0 as? UILabel }.filter { $0.text == "Remove from History" }
                    FTLog("HARNESS labels=\(labels.count) windows=\(wins.map { String(describing: type(of: $0)) })")
                    if let label = labels.first {
                        var v: UIView? = label
                        while let cur = v, !(cur is UICollectionViewCell) { v = cur.superview }
                        if let cell = v as? UICollectionViewCell, let cv = cell.superview as? UICollectionView ?? cell.superview?.superview as? UICollectionView,
                           let ip = cv.indexPath(for: cell) {
                            FTLog("HARNESS selecting \(ip) in \(type(of: cv))")
                            cv.delegate?.collectionView?(cv, didSelectItemAt: ip)
                        } else {
                            var chain: [String] = []; var w: UIView? = label
                            while let c = w { chain.append(String(describing: type(of: c))); w = c.superview }
                            FTLog("HARNESS chain \(chain.prefix(12))")
                        }
                    }
                }
            }
            // HARNESS-END
        }
    }
}
