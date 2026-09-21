import Foundation

/// OpenSubtitles' file hash.
///
/// A 64-bit sum of the file size plus every 64-bit little-endian word of the first and last
/// 64 KiB. Matching on it finds subtitles cut for this exact file, which matters because
/// release names are unreliable — the same film appears under a dozen different ones.
///
/// Only 128 KiB is read, so this works over HTTP range requests against a stream without
/// downloading anything substantial.
enum MovieHash {
    private static let chunkSize = 65536

    static func compute(url: URL, fileSize: Int64) async -> String? {
        guard fileSize >= Int64(chunkSize) else { return nil }

        async let head = readRange(url: url, from: 0, to: Int64(chunkSize) - 1)
        async let tail = readRange(url: url, from: fileSize - Int64(chunkSize), to: fileSize - 1)
        guard let headData = await head, let tailData = await tail,
              headData.count >= chunkSize, tailData.count >= chunkSize else { return nil }

        var value = UInt64(bitPattern: Int64(fileSize))
        for block in [headData, tailData] {
            block.withUnsafeBytes { raw in
                for offset in stride(from: 0, to: chunkSize, by: 8) {
                    // &+ is the point: the hash is defined as a wrapping 64-bit sum.
                    value = value &+ raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
                }
            }
        }
        return String(format: "%016lx", value)
    }

    private static func readRange(url: URL, from: Int64, to: Int64) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("bytes=\(from)-\(to)", forHTTPHeaderField: "Range")
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return data
    }
}
