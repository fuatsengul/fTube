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

/// A responsive grid of video cards (Home / Channels / History / Saved).
///
/// A thin SwiftUI face over a UIKit collection view — see `VideoGridCollection` for why.
/// Building this view does no per-card work at all, so the grid costs nothing when the
/// surrounding view re-renders (which, with a focus-driven category menu, is constantly).
struct VideoGrid: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    let videos: [Video]
    /// Called as the end of the list comes into view, so more can be paged in.
    var onReachEnd: (() -> Void)?
    /// Where to record the focused card, so returning to this grid lands back on it.
    var focusMemory: GridFocusMemory?
    /// Identifies this grid within that memory — a Home category id, say.
    var focusKey: String = "default"
    let onSelect: (Video) -> Void

    var body: some View {
        VideoGridCollection(
            videos: videos,
            resumePositions: library.resumePositions,
            menuProvider: { video in
                VideoActionsProvider(library: library, profiles: profiles, coordinator: coordinator)
                    .menu(for: video)
            },
            focusMemory: focusMemory,
            focusKey: focusKey,
            onReachEnd: onReachEnd,
            onSelect: onSelect
        )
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
