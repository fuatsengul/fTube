import SwiftUI

/// Something that can appear in an in-view category menu.
protocol CategoryItem: Identifiable, Hashable {
    var title: String { get }
    var systemImage: String { get }
}

/// A group of menu entries, optionally under a heading — the "Genres" grouping in the TV app.
struct CategorySection<Item: CategoryItem>: Identifiable {
    let id = UUID()
    var title: String?
    var items: [Item]

    init(_ title: String? = nil, items: [Item]) {
        self.title = title
        self.items = items
    }
}

/// The Apple TV Library pattern: a slim menu down the left of the view itself, with the
/// selected category's content filling the rest. Moving right leaves the menu and enters the
/// content; the menu stays where it is so you always know where you are.
///
/// This is in-view navigation, distinct from the app sidebar that switches whole sections.
struct CategoryLayout<Item: CategoryItem, Content: View>: View {
    let title: String
    let systemImage: String
    let sections: [CategorySection<Item>]
    @Binding var selection: Item
    @ViewBuilder let content: (Item) -> Content

    @FocusState private var focusedItem: Item?
    private var menuHasFocus: Bool { focusedItem != nil }

    /// Flat list of entries.
    init(title: String,
         systemImage: String,
         items: [Item],
         selection: Binding<Item>,
         @ViewBuilder content: @escaping (Item) -> Content) {
        self.init(title: title, systemImage: systemImage,
                  sections: [CategorySection(items: items)],
                  selection: selection, content: content)
    }

    /// Grouped entries, each group optionally titled.
    init(title: String,
         systemImage: String,
         sections: [CategorySection<Item>],
         selection: Binding<Item>,
         @ViewBuilder content: @escaping (Item) -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.sections = sections
        self._selection = selection
        self.content = content
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            menu
            content(selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // Land on the category menu rather than the app sidebar, so the sidebar drops back to
        // its icon rail as soon as the screen appears.
        .defaultFocus($focusedItem, selection)
    }

    private var menu: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(sections) { section in
                    if let sectionTitle = section.title {
                        Text(sectionTitle)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(.white.opacity(0.35))
                            .padding(.leading, 18)
                            .padding(.top, 18)
                            .padding(.bottom, 4)
                    }
                    ForEach(section.items) { item in
                        CategoryRow(
                            item: item,
                            isSelected: item == selection,
                            isMenuFocused: menuHasFocus
                        ) {
                            selection = item
                        }
                        .focused($focusedItem, equals: item)
                    }
                }
            }
            .padding(.top, 40)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        // Just clears the app sidebar's collapsed icon rail — no further inset, so the menu
        // hugs the left edge and gives the grid its space back.
        .padding(.leading, 86)
        .frame(width: 400, alignment: .leading)
        // Keeps left/right predictable: one step right enters the content, one back returns.
        .focusSection()
    }

}

/// One row of the in-view menu.
private struct CategoryRow<Item: CategoryItem>: View {
    let item: Item
    let isSelected: Bool
    let isMenuFocused: Bool
    let action: () -> Void

    @FocusState private var focused: Bool

    private var background: Color {
        if focused { return .white }
        if isSelected { return .white.opacity(0.14) }
        return .clear
    }

    private var foreground: Color {
        if focused { return .black }
        if isSelected { return .white }
        return .white.opacity(menuDim)
    }

    private var menuDim: Double { isMenuFocused ? 0.75 : 0.5 }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 18))
                    .frame(width: 36, height: 36)
                    .background(
                        Circle().fill(focused ? .black.opacity(0.08) : .white.opacity(0.12))
                    )
                Text(item.title)
                    .font(.system(size: 22, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(background))
            .animation(.easeOut(duration: 0.15), value: focused)
            .animation(.easeOut(duration: 0.15), value: isSelected)
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .focused($focused)
        // Moving onto a row selects it, so the content follows as you browse the menu —
        // the same feel as the TV app's Library.
        .onChange(of: focused) { _, isFocused in
            if isFocused { action() }
        }
    }
}
