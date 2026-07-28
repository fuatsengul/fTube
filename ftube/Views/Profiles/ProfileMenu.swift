import SwiftUI

/// The corner profile button: a circular avatar pinned to the top-right of the app that opens
/// a dropdown to switch profiles. Leaving a kids profile asks for the parental PIN.
struct ProfileMenu: View {
    @EnvironmentObject private var profiles: ProfileStore

    var diameter: CGFloat = 58
    @State private var pinPrompt: PINPrompt?
    @FocusState private var focused: Bool

    private var current: Profile? { profiles.current }

    var body: some View {
        Menu {
            Section("Switch Profile") {
                ForEach(profiles.profiles) { profile in
                    Button {
                        switchTo(profile)
                    } label: {
                        if profile.id == current?.id {
                            Label("\(profile.name) (current)", systemImage: "checkmark")
                        } else if profile.isChild {
                            Label(profile.name, systemImage: "figure.child")
                        } else {
                            Label(profile.name, systemImage: "person.fill")
                        }
                    }
                }
            }
            Button {
                requestSignOut()
            } label: {
                Label("Manage Profiles…", systemImage: "square.and.pencil")
            }
        } label: {
            avatar
                .overlay(Circle().strokeBorder(.white, lineWidth: focused ? 4 : 0))
                .scaleEffect(focused ? 1.12 : 1)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
        .menuStyle(.automatic)
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .focused($focused)
        .sheet(item: $pinPrompt) { prompt in
            PINEntryView(title: prompt.title, subtitle: prompt.subtitle) { entered in
                guard prompt.verify(entered) else { return false }
                prompt.onSuccess()
                return true
            }
        }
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

    // MARK: - Actions

    /// Switching asks for the *target* profile's PIN, so a child can't get into a
    /// protected profile without a grown-up.
    private func switchTo(_ profile: Profile) {
        guard profile.id != current?.id else { return }
        guard profiles.hasPIN(profile) else {
            profiles.select(profile)
            return
        }
        pinPrompt = PINPrompt(
            title: profile.name,
            subtitle: "Enter this profile's PIN.",
            verify: { profiles.verify($0, for: profile) }
        ) { profiles.select(profile) }
    }

    /// Back to the picker — always allowed; each profile guards itself.
    private func requestSignOut() {
        profiles.signOut()
    }
}
