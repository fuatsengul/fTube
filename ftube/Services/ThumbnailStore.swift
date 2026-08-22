import UIKit

/// Shared thumbnail cache for the whole app — both the SwiftUI cards and the UIKit search grid.
///
/// SwiftUI's `AsyncImage` keeps nothing: scrolling a row away and back refetches, and a request
/// that fails (very common right after the box wakes and the network is still coming up) is
/// never retried, which is why thumbnails came back blank. This caches decoded images in memory
/// and retries a failed fetch.
final class ThumbnailStore {
    static let shared = ThumbnailStore()

    private let cache = NSCache<NSURL, UIImage>()
    /// In-flight requests, so ten cells asking for the same image make one call.
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()

    private init() {
        cache.countLimit = 600
        // Roughly 100MB of decoded thumbnails; the system evicts under pressure anyway.
        cache.totalCostLimit = 100 * 1024 * 1024
    }

    /// Already-decoded image, if we have it — lets views show something immediately.
    func cached(_ url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }

        lock.lock()
        if let existing = inFlight[url] {
            lock.unlock()
            return await existing.value
        }
        let task = Task<UIImage?, Never> { [weak self] in
            await self?.fetch(url) ?? nil
        }
        inFlight[url] = task
        lock.unlock()

        let image = await task.value
        lock.lock()
        inFlight[url] = nil
        lock.unlock()
        return image
    }

    /// One retry with a short pause — covers the window just after wake where the first
    /// request fails because networking isn't up yet.
    private func fetch(_ url: URL) async -> UIImage? {
        for attempt in 0 ..< 2 {
            if Task.isCancelled { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            // Let URLSession's own cache help too, but never serve a stale failure.
            request.cachePolicy = .returnCacheDataElseLoad
            if let (data, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse).map({ (200 ..< 300).contains($0.statusCode) }) ?? true,
               let image = UIImage(data: data) {
                let cost = Int(image.size.width * image.size.height * 4)
                cache.setObject(image, forKey: url as NSURL, cost: cost)
                return image
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 700_000_000) }
        }
        return nil
    }
}
