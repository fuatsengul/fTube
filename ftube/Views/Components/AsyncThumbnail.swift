import SwiftUI

/// Thumbnail image backed by the shared cache, with a placeholder and automatic retry.
///
/// Not `AsyncImage`: that caches nothing and never retries, so scrolling back to a row — or
/// coming back after the box has slept — left blank tiles behind.
struct AsyncThumbnail: View {
    let url: URL?

    @Environment(\.scenePhase) private var scenePhase
    @State private var image: UIImage?
    @State private var isLoading = false

    init(url: URL?) {
        self.url = url
        // Seed from the cache *synchronously*, so an image we already hold draws in the very
        // first frame. Going through `.task` instead cost a frame of grey placeholder on every
        // card each time a category was reopened, which read as the whole screen flickering.
        _image = State(initialValue: url.flatMap { ThumbnailStore.shared.cached($0) })
    }

    var body: some View {
        ZStack {
            placeholder
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else if isLoading {
                ProgressView()
            } else if url != nil {
                Image(systemName: "photo")
                    .font(.largeTitle)
                    .foregroundStyle(.white.opacity(0.25))
            }
        }
        .task(id: url) { await load() }
        // Coming back from sleep, retry anything that never arrived.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, image == nil { Task { await load() } }
        }
    }

    private func load() async {
        guard let url else { return }
        // Show a cached image immediately — no flash of placeholder when scrolling back.
        if let hit = ThumbnailStore.shared.cached(url) {
            if image !== hit { image = hit }
            return
        }
        isLoading = true
        let loaded = await ThumbnailStore.shared.image(for: url)
        guard !Task.isCancelled else { return }
        isLoading = false
        withAnimation(.easeOut(duration: 0.15)) { image = loaded }
    }

    private var placeholder: some View {
        LinearGradient(
            colors: [Color(white: 0.18), Color(white: 0.10)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
