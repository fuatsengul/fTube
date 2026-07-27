import SwiftUI

/// The Profile tab on a kids profile: shows who's watching and offers a way out.
/// Leaving a kids profile requires the parental PIN when one is set.
struct SwitchProfileView: View {
    @EnvironmentObject private var profiles: ProfileStore
    @State private var pinPrompt: PINPrompt?

    var body: some View {
        VStack(spacing: 34) {
            Spacer()

            if let profile = profiles.current {
                Circle()
                    .fill(
                        LinearGradient(colors: [profile.color, profile.color.opacity(0.55)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .frame(width: 210, height: 210)
                    .overlay(
                        Image(systemName: profile.symbol)
                            .font(.system(size: 88))
                            .foregroundStyle(.white)
                    )
                    .shadow(color: .black.opacity(0.5), radius: 14, y: 8)

                Text(profile.name).font(.system(size: 40, weight: .semibold))

                if profile.isChild {
                    Label("Kids profile", systemImage: "figure.child")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                requestSwitch()
            } label: {
                Label("Switch Profile", systemImage: "arrow.left.arrow.right")
                    .padding(.horizontal, 30)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.card)
            .padding(.top, 10)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $pinPrompt) { prompt in
            PINEntryView(title: prompt.title, subtitle: prompt.subtitle) { entered in
                guard profiles.verify(pin: entered) else { return false }
                prompt.onSuccess()
                return true
            }
        }
    }

    private func requestSwitch() {
        let isChild = profiles.current?.isChild ?? false
        if isChild, profiles.hasPIN {
            pinPrompt = PINPrompt(title: "Enter PIN", subtitle: "Ask a grown-up to switch profiles.") {
                profiles.signOut()
            }
        } else {
            profiles.signOut()
        }
    }
}
