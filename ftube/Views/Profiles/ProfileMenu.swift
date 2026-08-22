import SwiftUI

/// The corner profile button: shows who's watching and returns to the full-screen picker.
///
/// Deliberately not a dropdown. Apple (and Netflix, Disney+ and friends) switch users through a
/// full-screen chooser rather than a small menu, because picking from a list of big targets is
/// far easier with a remote than steering a popup. Each profile guards itself with its own PIN
/// on the way back in, so leaving needs no confirmation here.
struct ProfileMenu: View {
    @EnvironmentObject private var profiles: ProfileStore

    var diameter: CGFloat = 62
    @FocusState private var focused: Bool

    private var current: Profile? { profiles.current }

    var body: some View {
        Button {
            profiles.signOut()
        } label: {
            avatar
                .overlay(Circle().strokeBorder(.white, lineWidth: focused ? 4 : 0))
                .scaleEffect(focused ? 1.12 : 1)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .focused($focused)
    }

    @ViewBuilder
    private var avatar: some View {
        if let current {
            Circle()
                .fill(LinearGradient(colors: [current.color, current.color.opacity(0.6)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: diameter, height: diameter)
                .overlay(
                    Image(systemName: current.symbol)
                        .font(.system(size: diameter * 0.44))
                        .foregroundStyle(.white)
                )
                .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
        } else {
            Image(systemName: "person.crop.circle")
                .font(.system(size: diameter))
                .foregroundStyle(.white)
        }
    }
}
