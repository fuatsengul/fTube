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
/// Cards are sized to fill the width available, so the grid gains columns where there's room —
/// four beside an in-view category menu, five across a full-width screen.
struct VideoGrid: View {
    let videos: [Video]
    /// Called when the last card appears, so more can be paged in.
    var onReachEnd: (() -> Void)?
    let onSelect: (Video) -> Void

    private let targetWidth: CGFloat = 265
    private let spacing: CGFloat = 34
    private let margin: CGFloat = 40
    private let minimumColumns = 3

    var body: some View {
        GeometryReader { geometry in
            let layout = layout(for: geometry.size.width)
            ScrollView {
                LazyVGrid(columns: layout.columns, alignment: .leading, spacing: 34) {
                    ForEach(videos) { video in
                        VideoCard(video: video, width: layout.cardWidth) { onSelect(video) }
                            .onAppear {
                                if video.id == videos.last?.id { onReachEnd?() }
                            }
                    }
                }
                .padding(.horizontal, margin)
                .padding(.top, 20)
                .padding(.bottom, 50)
            }
        }
    }

    /// Snapped to a coarse step so a few points of width change can't reflow the grid under
    /// the focus engine.
    private func layout(for width: CGFloat) -> (columns: [GridItem], cardWidth: CGFloat) {
        let settled = max((width / 20).rounded(.down) * 20, targetWidth)
        let available = max(settled - margin * 2, targetWidth)
        let fitting = Int((available + spacing) / (targetWidth + spacing))
        let count = max(minimumColumns, fitting)
        let card = ((available - spacing * CGFloat(count - 1)) / CGFloat(count)).rounded(.down)
        return (Array(repeating: GridItem(.fixed(card), spacing: spacing, alignment: .topLeading),
                      count: count), card)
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
