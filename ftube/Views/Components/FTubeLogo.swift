import SwiftUI

/// YouTube-style brand mark: a rounded black box with a white play glyph, then "fTube".
struct FTubeLogo: View {
    var height: CGFloat = 44

    var body: some View {
        HStack(spacing: height * 0.34) {
            RoundedRectangle(cornerRadius: height * 0.3, style: .continuous)
                .fill(.black)
                .frame(width: height * 1.42, height: height)
                .overlay(
                    Image(systemName: "play.fill")
                        .font(.system(size: height * 0.48))
                        .foregroundStyle(.white)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: height * 0.3, style: .continuous)
                        .stroke(.white.opacity(0.18), lineWidth: 1)
                )

            Text("fTube")
                .font(.system(size: height * 0.95, weight: .heavy))
                .foregroundStyle(.white)
        }
    }
}
