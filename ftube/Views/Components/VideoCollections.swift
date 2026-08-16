import SwiftUI

/// Shared horizontal edge margin, clear of tvOS overscan.
let screenMargin: CGFloat = 60

/// Fixed title bar for a tab. Rendered as a sibling ABOVE the scrolling content
/// (never overlapping it), with an optional trailing action.
struct ScreenHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center) {
            Text(title)
                .font(.system(size: 52, weight: .bold))
            Spacer(minLength: 40)
            trailing()
        }
        .padding(.horizontal, screenMargin)
        .padding(.top, 30)
        .padding(.bottom, 20)
    }
}

/// A horizontal, titled shelf of video cards (Home rows).
struct VideoShelf: View {
    let title: String
    let videos: [Video]
    let onSelect: (Video) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title2.weight(.semibold))
                .padding(.leading, screenMargin)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 44) {
                    ForEach(videos) { video in
                        VideoCard(video: video, width: 380) { onSelect(video) }
                    }
                }
                .padding(.horizontal, screenMargin)
                // Vertical room so a focused card can scale without being clipped.
                .padding(.vertical, 40)
            }
            // Let focus scaling overflow the scroll bounds instead of clipping it.
            .scrollClipDisabled()
        }
    }
}

/// A responsive grid of video cards (Channels / History / Saved).
struct VideoGrid: View {
    let videos: [Video]
    /// Called when the last card appears, so more can be paged in.
    var onReachEnd: (() -> Void)?
    let onSelect: (Video) -> Void

    private let columns = [GridItem(.adaptive(minimum: 420, maximum: 520), spacing: 60)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 60) {
                ForEach(videos) { video in
                    VideoCard(video: video, width: 420) { onSelect(video) }
                        .onAppear {
                            if video.id == videos.last?.id { onReachEnd?() }
                        }
                }
            }
            .padding(.horizontal, screenMargin)
            // Top/bottom room so first- and last-row focus scaling isn't clipped.
            .padding(.vertical, 50)
        }
    }
}

/// Standard placeholder for loading / empty / error states.
struct StatusView: View {
    let systemImage: String
    let title: String
    var message: String? = nil
    var isLoading: Bool = false

    var body: some View {
        VStack(spacing: 20) {
            if isLoading {
                ProgressView().scaleEffect(1.5)
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: 70))
                    .foregroundStyle(.secondary)
            }
            Text(title).font(.title2.weight(.semibold))
            if let message {
                Text(message)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 700)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
