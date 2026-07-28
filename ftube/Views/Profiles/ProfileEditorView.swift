import SwiftUI

/// Create or edit a profile. Laid out for a TV: a live avatar preview on the left and large,
/// directly-selectable chips on the right (rather than a Form full of drill-down pickers).
struct ProfileEditorView: View {
    @EnvironmentObject private var profiles: ProfileStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Profile
    @State private var settingPIN = false
    private let isNew: Bool

    init(profile: Profile, isNew: Bool) {
        _draft = State(initialValue: profile)
        self.isNew = isNew
    }

    private var symbols: [String] { draft.isChild ? Profile.childSymbols : Profile.adultSymbols }
    private var canSave: Bool { !draft.name.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.10), .black], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            HStack(alignment: .center, spacing: 90) {
                preview
                ScrollView {
                    VStack(alignment: .leading, spacing: 40) {
                        nameField
                        typeChips
                        colorChips
                        symbolChips
                        pinSection
                        actions
                    }
                    .padding(.vertical, 40)
                }
                .scrollClipDisabled()
            }
            .padding(.horizontal, 90)
        }
        .sheet(isPresented: $settingPIN) {
            PINEntryView(title: "Set a PIN for \(draft.name.isEmpty ? "this profile" : draft.name)",
                         subtitle: "You'll need it to open or edit this profile.") { entered in
                profiles.setPIN(entered, for: draft)
                return true
            }
        }
    }

    // MARK: - Preview

    private var preview: some View {
        VStack(spacing: 26) {
            Circle()
                .fill(LinearGradient(colors: [draft.color, draft.color.opacity(0.55)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 260, height: 260)
                .overlay(
                    Image(systemName: draft.symbol)
                        .font(.system(size: 110))
                        .foregroundStyle(.white)
                )
                .overlay(alignment: .bottom) {
                    if draft.isChild {
                        Text("KIDS")
                            .font(.system(size: 18, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Capsule().fill(.black.opacity(0.85)))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
                            .offset(y: 14)
                    }
                }
                .shadow(color: .black.opacity(0.55), radius: 18, y: 10)
                .animation(.easeOut(duration: 0.2), value: draft.colorIndex)
                .animation(.easeOut(duration: 0.2), value: draft.symbol)

            Text(draft.name.isEmpty ? "Unnamed" : draft.name)
                .font(.title2.weight(.semibold))
                .lineLimit(1)
                .frame(width: 300)

            Text(isNew ? "New profile" : "Editing profile")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(width: 320)
    }

    // MARK: - Fields

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 12) {
            fieldLabel("Name")
            TextField("Profile name", text: $draft.name)
                .textFieldStyle(.plain)
                .font(.title3)
                .padding(.horizontal, 26).padding(.vertical, 18)
                .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.10)))
                .frame(maxWidth: 620)
                .autocorrectionDisabled()
        }
    }

    private var typeChips: some View {
        VStack(alignment: .leading, spacing: 12) {
            fieldLabel("Type")
            HStack(spacing: 18) {
                typeChip(.adult, title: "Adult", icon: "person.fill")
                typeChip(.child, title: "Kids", icon: "figure.child")
            }
            if draft.isChild {
                Text("Kids profiles see only approved channels, can search within them, hide Options, and need the PIN to exit.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 620, alignment: .leading)
            }
        }
    }

    private func typeChip(_ kind: Profile.Kind, title: String, icon: String) -> some View {
        SelectableChip(isSelected: draft.kind == kind) {
            draft.kind = kind
            if !symbols.contains(draft.symbol) { draft.symbol = symbols[0] }
        } content: {
            Label(title, systemImage: icon)
                .font(.title3.weight(.medium))
                .padding(.horizontal, 30).padding(.vertical, 16)
        }
    }

    private var colorChips: some View {
        VStack(alignment: .leading, spacing: 12) {
            fieldLabel("Colour")
            HStack(spacing: 20) {
                ForEach(0 ..< Profile.palette.count, id: \.self) { index in
                    SelectableChip(isSelected: draft.colorIndex == index, shape: .circle) {
                        draft.colorIndex = index
                    } content: {
                        Circle()
                            .fill(Profile.palette[index])
                            .frame(width: 66, height: 66)
                            .padding(6)
                    }
                }
            }
        }
    }

    private var symbolChips: some View {
        VStack(alignment: .leading, spacing: 12) {
            fieldLabel("Avatar")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(symbols, id: \.self) { symbol in
                        SelectableChip(isSelected: draft.symbol == symbol, shape: .circle) {
                            draft.symbol = symbol
                        } content: {
                            Image(systemName: symbol)
                                .font(.system(size: 34))
                                .frame(width: 66, height: 66)
                                .padding(6)
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .scrollClipDisabled()
            .frame(maxWidth: 760)
        }
    }

    /// Each profile carries its own PIN — there's no shared password.
    private var pinSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            fieldLabel("PIN")
            HStack(spacing: 18) {
                SelectableChip(isSelected: hasPIN) { settingPIN = true } content: {
                    Label(hasPIN ? "Change PIN" : "Set PIN", systemImage: "lock")
                        .font(.title3.weight(.medium))
                        .padding(.horizontal, 30).padding(.vertical, 16)
                }
                if hasPIN {
                    SelectableChip(isSelected: false) {
                        profiles.setPIN(nil, for: draft)
                    } content: {
                        Label("Remove", systemImage: "lock.open")
                            .font(.title3.weight(.medium))
                            .padding(.horizontal, 30).padding(.vertical, 16)
                    }
                }
            }
            Text(hasPIN
                 ? "This profile asks for its PIN before it can be opened or edited."
                 : "Without a PIN, anyone can open this profile.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 620, alignment: .leading)
        }
    }

    private var hasPIN: Bool { profiles.hasPIN(draft) }

    private var actions: some View {
        HStack(spacing: 20) {
            Button {
                save()
            } label: {
                Label(isNew ? "Create" : "Save", systemImage: "checkmark")
                    .padding(.horizontal, 30).padding(.vertical, 14)
            }
            .buttonStyle(.card)
            .disabled(!canSave)

            Button { dismiss() } label: {
                Text("Cancel").padding(.horizontal, 30).padding(.vertical, 14)
            }
            .buttonStyle(.card)

            if !isNew && profiles.profiles.count > 1 {
                Button(role: .destructive) {
                    profiles.delete(draft)
                    dismiss()
                } label: {
                    Label("Delete", systemImage: "trash")
                        .padding(.horizontal, 30).padding(.vertical, 14)
                }
                .buttonStyle(.card)
            }
        }
        .padding(.top, 10)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
            .tracking(1.5)
    }

    private func save() {
        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
        if isNew { profiles.add(draft) } else { profiles.update(draft) }
        dismiss()
    }
}

/// A chip that shows selection with a filled background and focus with a white ring.
struct SelectableChip<Content: View>: View {
    enum Shape { case capsule, circle }

    let isSelected: Bool
    var shape: Shape = .capsule
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            content()
                .foregroundStyle(isSelected ? .black : .white)
                .background {
                    if shape == .capsule {
                        Capsule().fill(isSelected ? Color.white : Color.white.opacity(0.12))
                    } else {
                        Circle().fill(isSelected ? Color.white : Color.white.opacity(0.12))
                    }
                }
                .overlay {
                    if shape == .capsule {
                        Capsule().strokeBorder(.white, lineWidth: focused ? 5 : 0)
                    } else {
                        Circle().strokeBorder(.white, lineWidth: focused ? 5 : 0)
                    }
                }
                .scaleEffect(focused ? 1.08 : 1)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .focused($focused)
    }
}
