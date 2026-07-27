import SwiftUI

/// Compact profile control for the main UI: shows who's watching and opens a dropdown to
/// switch profiles. Leaving a kids profile asks for the parental PIN.
struct ProfileMenu: View {
    @EnvironmentObject private var profiles: ProfileStore

    var showsName: Bool = true
    @State private var pinPrompt: PINPrompt?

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
            HStack(spacing: 12) {
                avatar
                if showsName, let current {
                    Text(current.name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        .menuStyle(.automatic)
        .sheet(item: $pinPrompt) { prompt in
            PINEntryView(title: prompt.title, subtitle: prompt.subtitle) { entered in
                guard profiles.verify(pin: entered) else { return false }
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
                .frame(width: 44, height: 44)
                .overlay(
                    Image(systemName: current.symbol)
                        .font(.system(size: 20))
                        .foregroundStyle(.white)
                )
        } else {
            Image(systemName: "person.crop.circle").font(.title2)
        }
    }

    // MARK: - Actions

    private func switchTo(_ profile: Profile) {
        guard profile.id != current?.id else { return }
        guarded { profiles.select(profile) }
    }

    private func requestSignOut() {
        guarded { profiles.signOut() }
    }

    /// Leaving a kids profile needs the PIN; adult profiles switch straight away.
    private func guarded(_ action: @escaping () -> Void) {
        if current?.isChild == true, profiles.hasPIN {
            pinPrompt = PINPrompt(title: "Enter PIN", subtitle: "Ask a grown-up to switch profiles.", onSuccess: action)
        } else {
            action()
        }
    }
}
