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
    @StateObject private var watchList = WatchList()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(profiles)
                .environmentObject(library)
                .environmentObject(screenTime)
                .environmentObject(coordinator)
                .environmentObject(torrentQueue)
                .environmentObject(watchList)
                .environment(\.torrentQueue, torrentQueue)
                .preferredColorScheme(.dark)
        }
    }
}

/// Shows the profile picker until a profile is chosen, then the main tabs.
struct RootView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var watchList: WatchList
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
            case .background:
                if leftAt == nil { leftAt = Date() }
                SyncEngine.shared.stop()
            case .inactive:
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
                SyncEngine.shared.start()
            @unknown default:
                break
            }
        }
        .onChange(of: profiles.current) { _, profile in
            library.load(profile: profile?.id)
            screenTime.configure(profile: profile)
            SyncEngine.shared.requestSync()
        }
        .onAppear {
            startSync()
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

    // MARK: - Sync

    /// Hands the stores to the sync engine and starts it. Profiles go before libraries, so a
    /// new profile exists before its history arrives.
    private func startSync() {
        let sync = SyncEngine.shared
        let profiles = self.profiles
        let library = self.library
        let screenTime = self.screenTime
        library.profileIDs = { [weak profiles] in profiles?.profiles.map(\.id) ?? [] }
        profiles.hasData = { [weak library, weak profiles] id in
            (library?.hasData(id) ?? false) || profiles?.lastUsedProfile?.id == id
        }
        profiles.adopt = { [weak library, weak screenTime] from, to in
            library?.moveData(from: from, to: to)
            screenTime?.moveData(from: from, to: to)
        }
        sync.participants = [settings, profiles, library, screenTime, watchList]
        sync.onCommand = { command in handle(command) }
        TVRemote.shared.profileID = { [weak profiles] in profiles?.current.map { ProfileWireID.wire($0.id) } }
        sync.start()
    }

    /// "Play on this TV" from the web page: switch to the profile it was sent for, then play
    /// as if the link came from a phone — except that a torrent starts by itself once ready.
    private func handle(_ command: RemoteCommand) {
        if command.kind == "control" {
            TVRemote.shared.handle(command)
            return
        }
        let kind: RemotePlayRequest.Kind
        switch command.kind {
        case "youtube":
            guard let id = command.videoId else { return }
            kind = .youtube(videoID: id, startSeconds: command.startSeconds.map { Int($0) })
        case "magnet":
            guard let magnet = command.magnet else { return }
            kind = .magnet(magnet)
        default:
            return
        }
        // A hand-off from the web page leaves its resume point just before; fetch it now rather
        // than at the next scheduled sync, so a torrent starts where it was left.
        SyncEngine.shared.requestSync()
        var request = RemotePlayRequest(kind: kind)
        request.title = command.title
        request.autoPlay = true

        let target = command.profile.flatMap(UUID.init(uuidString:))
            .flatMap { id in profiles.profiles.first { $0.id == id } }
            ?? (profiles.current == nil ? profiles.lastUsedProfile ?? profiles.profiles.first : nil)
        if let target, profiles.current?.id != target.id {
            profiles.select(target)
            // The tabs are rebuilt for the new profile; they pick the request up when they appear.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { RemoteServer.shared.request = request }
        } else {
            RemoteServer.shared.request = request
        }
    }
}
