import UIKit
import ImageIO

/// Shared thumbnail cache for the whole app — both the SwiftUI cards and the UIKit search grid.
///
/// SwiftUI's `AsyncImage` keeps nothing: scrolling a row away and back refetches, and a request
/// that fails (very common right after the box wakes and the network is still coming up) is
/// never retried, which is why thumbnails came back blank. This caches decoded images in memory
/// and retries a failed fetch.
///
/// Images are **downsampled and fully decoded off the main thread** before they are cached.
/// `UIImage(data:)` only wraps the bytes — the JPEG is decoded lazily on the main thread the
/// first time it is drawn, so a grid of full-size thumbnails paid for ~30 decodes during the
/// exact frames the focus engine was animating. Decoding up front, at the size a card actually
/// draws, is what keeps category switches smooth.
final class ThumbnailStore {
    static let shared = ThumbnailStore()

    /// The widest a card ever draws is ~380pt; beyond this is detail nobody can see that still
    /// costs full-size decoding and ~6x the memory per image.
    private let maxPixelSize: CGFloat = 720

    private let cache = NSCache<NSURL, UIImage>()
    /// In-flight requests, so ten cells asking for the same image make one call.
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()
    private let session: URLSession

    private init() {
        cache.countLimit = 500
        // Downsampled thumbnails are ~1MB decoded instead of ~3.7MB, so the same budget holds
        // several times as many — the difference between a category re-fetching on every visit
        // and it coming back instantly.
        cache.totalCostLimit = 96 * 1024 * 1024

        // A disk cache so a thumbnail survives eviction and relaunch: revisiting a category is
        // then a local read rather than a round trip to the server.
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024,
                                   diskCapacity: 320 * 1024 * 1024,
                                   diskPath: "ftube.thumbnails")
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: config)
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
        // Detached so the decode never inherits the MainActor from the view that asked for it.
        let task = Task<UIImage?, Never>.detached(priority: .utility) { [weak self] in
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

    /// Warms images we expect to need shortly (the next category, the rest of a grid) without
    /// anyone waiting on the result.
    func prefetch(_ urls: [URL]) {
        for url in urls where cached(url) == nil {
            Task.detached(priority: .background) { [weak self] in
                _ = await self?.image(for: url)
            }
        }
    }

    /// Drops an image from memory and from the disk cache, so an erased or private watch
    /// doesn't leave its artwork behind on the box.
    func forget(_ url: URL) {
        cache.removeObject(forKey: url as NSURL)
        session.configuration.urlCache?.removeCachedResponse(for: URLRequest(url: url))
    }

    /// One retry with a short pause — covers the window just after wake where the first
    /// request fails because networking isn't up yet.
    private func fetch(_ url: URL) async -> UIImage? {
        for attempt in 0 ..< 2 {
            if Task.isCancelled { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            // Let the disk cache help too, but never serve a stale failure.
            request.cachePolicy = .returnCacheDataElseLoad
            if let (data, response) = try? await session.data(for: request),
               (response as? HTTPURLResponse).map({ (200 ..< 300).contains($0.statusCode) }) ?? true,
               let image = Self.decode(data, maxPixelSize: maxPixelSize) {
                let cost = image.cgImage.map { $0.bytesPerRow * $0.height }
                    ?? Int(image.size.width * image.size.height * 4)
                cache.setObject(image, forKey: url as NSURL, cost: cost)
                return image
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 700_000_000) }
        }
        return nil
    }

    /// Decodes and downsamples in one pass, on the calling (background) thread.
    ///
    /// `kCGImageSourceShouldCacheImmediately` is the important part: it forces the pixel work
    /// to happen here instead of on the main thread at draw time.
    private static func decode(_ data: Data, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return UIImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }
}
