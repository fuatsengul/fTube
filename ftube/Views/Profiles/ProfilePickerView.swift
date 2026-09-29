import SwiftUI

/// "Who's watching?" — the first screen. Circular avatars in the style of Swiftfin / Apple TV
/// user selection, with an editing mode for renaming, restyling, adding and removing profiles.
struct ProfilePickerView: View {
    @EnvironmentObject private var profiles: ProfileStore
    /// Called once a profile is chosen — including the current one, which changes nothing and
    /// so wouldn't otherwise lead anywhere when the picker is shown inside the app.
    var onChosen: (() -> Void)? = nil

    @State private var isEditing = false
    @State private var editingProfile: Profile?
    @State private var creatingProfile: Profile?
    @State private var pinPrompt: PINPrompt?

    var body: some View {
        ZStack {
            backdrop

            VStack(spacing: 0) {
                FTubeLogo(height: 44)
                    .padding(.top, 70)

                Text(isEditing ? "Manage Profiles" : "Who’s watching?")
                    .font(.system(size: 46, weight: .semibold))
                    .padding(.top, 40)

                Spacer(minLength: 0)

                // Up to six profiles fit across the screen, so a centred row beats a scroller.
                HStack(spacing: 50) {
                    ForEach(profiles.profiles) { profile in
                        ProfileAvatarButton(profile: profile, isEditing: isEditing) {
                            choose(profile)
                        }
                    }
                    if isEditing && profiles.canAddProfile {
                        AddProfileButton { creatingProfile = newProfileTemplate() }
                    }
                }
                .padding(.vertical, 50)

                Spacer(minLength: 0)

                Button {
                    toggleEditing()
                } label: {
                    Label(isEditing ? "Done" : "Manage Profiles",
                          systemImage: isEditing ? "checkmark" : "square.and.pencil")
                        .padding(.horizontal, 26)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.card)
                .padding(.bottom, 70)
            }
        }
        .onAppear {
            // Debug: `-editprofile` opens the editor straight away for screenshots.
            if ProcessInfo.processInfo.arguments.contains("-editprofile") {
                editingProfile = profiles.profiles.first
            }
        }
        .sheet(item: $editingProfile) { profile in
            ProfileEditorView(profile: profile, isNew: false)
        }
        .sheet(item: $creatingProfile) { profile in
            ProfileEditorView(profile: profile, isNew: true)
        }
        .sheet(item: $pinPrompt) { prompt in
            PINEntryView(title: prompt.title, subtitle: prompt.subtitle) { entered in
                guard prompt.verify(entered) else { return false }
                prompt.onSuccess()
                return true
            }
        }
    }

    private var backdrop: some View {
        LinearGradient(
            colors: [Color(white: 0.10), .black],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    // MARK: - Actions

    private func choose(_ profile: Profile) {
        // A profile with its own PIN asks for it straight away, whether entering or editing.
        guard profiles.hasPIN(profile) else {
            if isEditing { editingProfile = profile } else { profiles.select(profile); onChosen?() }
            return
        }
        pinPrompt = PINPrompt(
            title: profile.name,
            subtitle: isEditing ? "Enter this profile's PIN to edit it." : "Enter this profile's PIN.",
            verify: { profiles.verify($0, for: profile) }
        ) {
            if isEditing { editingProfile = profile } else { profiles.select(profile); onChosen?() }
        }
    }

    private func toggleEditing() {
        // Entering edit mode is open; individual profiles are protected by their own PIN.
        isEditing.toggle()
    }

    private func newProfileTemplate() -> Profile {
        let used = Set(profiles.profiles.map(\.colorIndex))
        let color = (0 ..< Profile.palette.count).first { !used.contains($0) } ?? profiles.profiles.count
        return Profile(name: "", kind: .adult, colorIndex: color, symbol: "person.fill")
    }
}

/// Draws only the label — no system background or focus card, so views can render their own
/// focus treatment (tvOS's `.plain` style still paints a white focus plate).
struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// A PIN request: how to check the entered code, and what to do once it's accepted.
struct PINPrompt: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let verify: (String) -> Bool
    let onSuccess: () -> Void
}

// MARK: - Avatar

/// Circular profile avatar that scales and rings on focus.
struct ProfileAvatarButton: View {
    let profile: Profile
    var isEditing: Bool = false
    var diameter: CGFloat = 220
    let action: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            VStack(spacing: 20) {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [profile.color, profile.color.opacity(0.55)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: diameter, height: diameter)
                    .overlay(
                        Image(systemName: profile.symbol)
                            .font(.system(size: diameter * 0.42))
                            .foregroundStyle(.white)
                    )
                    .overlay(
                        Circle().strokeBorder(.white, lineWidth: focused ? 6 : 0)
                    )
                    // Badges sit on the lower edge of the circle.
                    .overlay(alignment: .bottom) {
                        if isEditing {
                            badge { Image(systemName: "pencil").font(.system(size: 22, weight: .bold)) }
                        } else if profile.isChild {
                            badge { Text("KIDS").font(.system(size: 18, weight: .heavy)) }
                        }
                    }
                    .shadow(color: .black.opacity(0.55), radius: focused ? 24 : 10, y: 8)

                Text(profile.name.isEmpty ? "Unnamed" : profile.name)
                    .font(.title3.weight(focused ? .semibold : .regular))
                    .foregroundStyle(focused ? .white : .white.opacity(0.6))
                    .lineLimit(1)
                    .frame(width: diameter + 30)
            }
            .scaleEffect(focused ? 1.10 : 1.0)
            .animation(.easeOut(duration: 0.18), value: focused)
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()          // we draw our own ring/scale
        .focused($focused)
    }

    private func badge<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(.black.opacity(0.85)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            .offset(y: 14)
    }
}

/// Dashed "add profile" tile shown while editing.
struct AddProfileButton: View {
    var diameter: CGFloat = 220
    let action: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            VStack(spacing: 22) {
                Circle()
                    .strokeBorder(style: StrokeStyle(lineWidth: focused ? 6 : 4, dash: [14, 10]))
                    .foregroundStyle(focused ? .white : .white.opacity(0.5))
                    .frame(width: diameter, height: diameter)
                    .overlay(
                        Image(systemName: "plus")
                            .font(.system(size: diameter * 0.34, weight: .light))
                            .foregroundStyle(focused ? .white : .white.opacity(0.5))
                    )
                Text("Add Profile")
                    .font(.title3)
                    .foregroundStyle(focused ? .white : .white.opacity(0.6))
                    .frame(width: diameter + 30)
            }
            .scaleEffect(focused ? 1.10 : 1.0)
            .animation(.easeOut(duration: 0.18), value: focused)
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .focused($focused)
    }
}
