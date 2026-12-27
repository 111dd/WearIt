import SwiftUI

//
//  WardrobeShelfPage.swift
//  WearIt
//
//  One category of the wardrobe with everything in it, and the sheet that
//  changes the order of the categories.
//

/// The title switches to another category in place. The chips are the kinds inside this one.
struct WardrobeShelfPage<Options: View>: View {
    let groups: [WardrobeShelfGroup]
    /// How many items each category has when nothing is filtered.
    let totals: [WardrobeShelf: Int]
    let namespace: Namespace.ID
    let onAction: (WardrobeItemAction, Garment) -> Void
    let onShowAll: () -> Void
    let options: Options

    @State private var shelf: WardrobeShelf
    @State private var chosenType: ItemType?

    init(shelf: WardrobeShelf, groups: [WardrobeShelfGroup], totals: [WardrobeShelf: Int],
         namespace: Namespace.ID, onAction: @escaping (WardrobeItemAction, Garment) -> Void,
         onShowAll: @escaping () -> Void, @ViewBuilder options: () -> Options) {
        _shelf = State(initialValue: shelf)
        self.groups = groups
        self.totals = totals
        self.namespace = namespace
        self.onAction = onAction
        self.onShowAll = onShowAll
        self.options = options()
    }

    private struct TypeCount: Identifiable {
        let type: ItemType
        let count: Int
        var id: ItemType { type }
    }

    /// The most common kind first.
    private static func types(in garments: [Garment]) -> [TypeCount] {
        // In typed steps: as one expression it is slow to type-check.
        let byType: [ItemType: [Garment]] = Dictionary(grouping: garments) { $0.itemType ?? .other }
        let types: [TypeCount] = byType.map { TypeCount(type: $0.key, count: $0.value.count) }
        return types.sorted { left, right in
            if left.count != right.count { return left.count > right.count }
            return left.type.rawValue < right.type.rawValue
        }
    }

    var body: some View {
        let garments = groups.first { $0.shelf == shelf }?.garments ?? []
        let types = Self.types(in: garments)
        // Its last item may have been deleted or filtered out.
        let type = types.contains { $0.type == chosenType } ? chosenType : nil
        ScrollView {
            VStack(spacing: 0) {
                if types.count > 1 { typeChips(types, total: garments.count, selected: type) }
                if garments.isEmpty {
                    emptyState
                } else {
                    if type == nil { filterNote(shown: garments.count) }
                    WardrobeGarmentGrid(
                        garments: type.map { type in garments.filter { ($0.itemType ?? .other) == type } } ?? garments,
                        isSmall: false,
                        screen: "page",
                        namespace: namespace,
                        onAction: onAction
                    )
                    .equatable()
                }
            }
            .scrollsFromEmptySpace()
        }
        // Another category starts from its top.
        .id(shelf)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .withLocalAppBackdrop()
        .navigationTitle(shelf.title)
        .compactNavBar()
        .toolbarTitleMenu {
            Picker(String(localized: "wardrobe_sort_category"), selection: $shelf) {
                ForEach(groups) { group in
                    Label(group.shelf.title, systemImage: group.shelf.icon).tag(group.shelf)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { options }
        }
        .onChange(of: shelf) { _, _ in chosenType = nil }
    }

    private func typeChips(_ types: [TypeCount], total: Int, selected: ItemType?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Spacing.xs) {
                WardrobeChip(chipTitle(String(localized: "wardrobe_all_categories"), total), isSelected: selected == nil) {
                    chosenType = nil
                }
                ForEach(types) { entry in
                    WardrobeChip(chipTitle(entry.type.title, entry.count), isSelected: selected == entry.type) {
                        chosenType = entry.type
                    }
                }
            }
            .padding(.horizontal, DS.Spacing.md)
            .padding(.vertical, DS.Spacing.xs)
        }
    }

    private func chipTitle(_ title: String, _ count: Int) -> String { "\(title) · \(count)" }

    /// Says why some of the category is missing: the season or another filter of the wardrobe.
    @ViewBuilder private func filterNote(shown: Int) -> some View {
        if let total = totals[shelf], total > shown {
            HStack(spacing: DS.Spacing.xs) {
                Text(String(format: String(localized: "wardrobe_shelf_shown_format"), shown, total))
                    .foregroundStyle(.secondary)
                Button(action: onShowAll) {
                    Text(String(localized: "wardrobe_shelf_show_all"))
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                Spacer(minLength: 0)
            }
            .font(.footnote)
            .buttonStyle(.plain)
            .padding(.horizontal, DS.Spacing.md)
        }
    }

    private var emptyState: some View {
        VStack(spacing: DS.Spacing.sm) {
            DSEmptyState(
                icon: shelf.icon,
                title: String(localized: "wardrobe_search_empty_title"),
                message: String(localized: "wardrobe_search_empty_message")
            )
            Button(String(localized: "wardrobe_clear_filters"), action: onShowAll).buttonStyle(.bordered)
        }
        .padding(DS.Spacing.lg)
        .contentSurface()
        .padding(.horizontal, DS.Spacing.md)
        .padding(.top, DS.Spacing.lg)
    }
}

// MARK: - Order

/// Drag the categories into another order. Closing the sheet saves it.
struct WardrobeArrangeSheet: View {
    let totals: [WardrobeShelf: Int]
    let onSave: ([WardrobeShelf]) -> Void

    @State private var order: [WardrobeShelf]
    @Environment(\.dismiss) private var dismiss

    init(order: [WardrobeShelf], totals: [WardrobeShelf: Int], onSave: @escaping ([WardrobeShelf]) -> Void) {
        _order = State(initialValue: order)
        self.totals = totals
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(order) { shelf in
                        HStack {
                            Label(shelf.title, systemImage: shelf.icon)
                            Spacer(minLength: DS.Spacing.sm)
                            Text((totals[shelf] ?? 0).formatted()).foregroundStyle(.secondary)
                        }
                    }
                    .onMove { order.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text(String(localized: "wardrobe_arrange_hint"))
                }
            }
            // The drag handles are always there.
            .environment(\.editMode, .constant(.active))
            .navigationTitle(String(localized: "wardrobe_arrange_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "wardrobe_arrange_reset")) {
                        withAnimation(DS.Animation.standard) { order = WardrobeShelf.allCases }
                    }
                    .disabled(order == WardrobeShelf.allCases)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "action_done")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear { onSave(order) }
    }
}
