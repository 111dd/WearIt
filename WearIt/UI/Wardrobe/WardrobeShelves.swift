import SwiftUI

//
//  WardrobeShelves.swift
//  WearIt
//
//  The wardrobe as a closet: one rail per kind of clothing. Clothes hang from
//  the rail, shoes and accessories stand on it. No card around each item.
//

// MARK: - Shelf

enum WardrobeShelf: String, CaseIterable, Identifiable {
    case outer, tops, onePiece, bottoms, shoes, accessories

    var id: String { rawValue }

    init(garment: Garment) {
        switch garment.category {
        case .top: self = garment.itemType?.isOnePiece == true ? .onePiece : .tops
        case .bottom: self = .bottoms
        case .shoes: self = .shoes
        case .outer: self = .outer
        case .accessory: self = .accessories
        }
    }

    var title: String {
        switch self {
        case .outer: return Category.outer.title
        case .tops: return Category.top.title
        case .onePiece: return String(localized: "wardrobe_shelf_one_piece")
        case .bottoms: return Category.bottom.title
        case .shoes: return Category.shoes.title
        case .accessories: return Category.accessory.title
        }
    }

    var icon: String {
        switch self {
        case .outer: return Category.outer.icon
        case .tops: return Category.top.icon
        case .onePiece: return "figure.stand.dress"
        case .bottoms: return Category.bottom.icon
        case .shoes: return Category.shoes.icon
        case .accessories: return Category.accessory.icon
        }
    }

    /// Room for one item, so a coat stays longer than a shirt and trousers stay narrow.
    var slot: CGSize {
        switch self {
        case .outer: return CGSize(width: 112, height: 150)
        case .tops: return CGSize(width: 108, height: 116)
        case .onePiece: return CGSize(width: 100, height: 168)
        case .bottoms: return CGSize(width: 78, height: 156)
        case .shoes: return CGSize(width: 104, height: 78)
        case .accessories: return CGSize(width: 84, height: 84)
        }
    }

    var hangs: Bool { self != .shoes && self != .accessories }

    /// The filled shelves in the given order. Items keep the order they came in.
    static func groups(_ garments: [Garment], order: [WardrobeShelf]) -> [WardrobeShelfGroup] {
        let byShelf = Dictionary(grouping: garments, by: WardrobeShelf.init(garment:))
        return order.compactMap { shelf in
            byShelf[shelf].map { WardrobeShelfGroup(shelf: shelf, garments: $0) }
        }
    }
}

// MARK: - The user's order

extension WardrobeShelf {
    static let orderKey = "wardrobe.shelfOrder"

    /// Every shelf once: the saved order first, then any shelf it doesn't know.
    static func order(from saved: String) -> [WardrobeShelf] {
        var order: [WardrobeShelf] = []
        for name in saved.split(separator: ",") {
            if let shelf = WardrobeShelf(rawValue: String(name)), !order.contains(shelf) { order.append(shelf) }
        }
        return order + allCases.filter { !order.contains($0) }
    }

    static func save(_ order: [WardrobeShelf]) -> String {
        order.map(\.rawValue).joined(separator: ",")
    }

    /// One step up (-1) or down (1) among the shelves on screen. Empty shelves are skipped,
    /// or a step could change nothing the user can see.
    static func moving(_ shelf: WardrobeShelf, by step: Int, visible: [WardrobeShelf],
                       in order: [WardrobeShelf]) -> [WardrobeShelf] {
        guard let index = visible.firstIndex(of: shelf), visible.indices.contains(index + step),
              let target = order.firstIndex(of: visible[index + step]) else { return order }
        var result = order.filter { $0 != shelf }
        result.insert(shelf, at: target)
        return result
    }
}

struct WardrobeShelfGroup: Identifiable, Equatable {
    let shelf: WardrobeShelf
    let garments: [Garment]

    var id: WardrobeShelf { shelf }
}

// MARK: - Rails

/// All the rails. Compared by the clothes on them, so a chip, the search field or a
/// question card doesn't draw the rails again.
/// The closures aren't compared, so they must not rely on values that change with the screen.
struct WardrobeRails: View, Equatable {
    let groups: [WardrobeShelfGroup]
    let namespace: Namespace.ID
    let onAction: (WardrobeItemAction, Garment) -> Void
    let onMove: (WardrobeShelf, Int) -> Void
    let onArrange: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    static func == (lhs: WardrobeRails, rhs: WardrobeRails) -> Bool {
        lhs.groups == rhs.groups && lhs.namespace == rhs.namespace
    }

    var body: some View {
        // Not lazy: there are six rails at most, and a rail that is built in the middle of a
        // scroll can drop frames. The clothes on each rail are lazy.
        VStack(spacing: DS.Spacing.lg) {
            ForEach(groups) { group in
                rail(group)
            }
        }
        .padding(.top, DS.Spacing.xs)
        .padding(.bottom, 100)
    }

    private func rail(_ group: WardrobeShelfGroup) -> some View {
        // Larger clothes on iPad.
        WardrobeShelfRow(group: group, scale: horizontalSizeClass == .regular ? 1.35 : 1) {
            WardrobeShelfHeader(
                shelf: group.shelf,
                count: group.garments.count,
                canMoveUp: group.id != groups.first?.id,
                canMoveDown: group.id != groups.last?.id,
                onMove: { onMove(group.shelf, $0) },
                onArrange: onArrange
            )
        } item: { garment, slot in
            WardrobeShelfItem(garment: garment, slot: slot, hangs: group.shelf.hangs, namespace: namespace) {
                onAction($0, garment)
            }
            .equatable()
        }
    }
}

/// The name of a rail. A tap opens everything on it, a long press moves it.
private struct WardrobeShelfHeader: View {
    let shelf: WardrobeShelf
    let count: Int
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMove: (Int) -> Void
    let onArrange: () -> Void

    var body: some View {
        NavigationLink(value: WardrobeRoute.shelf(shelf)) {
            HStack(spacing: DS.Spacing.xs) {
                Text(shelf.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                HStack(spacing: DS.Spacing.xxs) {
                    Text(String(format: String(localized: "wardrobe_shelf_open_format"), count))
                    Image(systemName: "chevron.forward").imageScale(.small)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, DS.Spacing.sm)
                .padding(.vertical, DS.Spacing.xxs)
                .background(DS.Surface.content, in: Capsule())
            }
            .padding(.horizontal, DS.Spacing.md)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(WardrobePressStyle(scale: 0.98))
        .contextMenu {
            if canMoveUp {
                Button { onMove(-1) } label: {
                    Label(String(localized: "wardrobe_shelf_move_up"), systemImage: "arrow.up")
                }
            }
            if canMoveDown {
                Button { onMove(1) } label: {
                    Label(String(localized: "wardrobe_shelf_move_down"), systemImage: "arrow.down")
                }
            }
            Button(action: onArrange) {
                Label(String(localized: "wardrobe_arrange_title"), systemImage: "arrow.up.arrow.down")
            }
        }
        .accessibilityLabel(String(format: String(localized: "wardrobe_shelf_a11y_format"), shelf.title, count))
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Row

struct WardrobeShelfRow<Header: View, Item: View>: View {
    let group: WardrobeShelfGroup
    let scale: CGFloat
    @ViewBuilder let header: () -> Header
    @ViewBuilder let item: (Garment, CGSize) -> Item

    private var slot: CGSize {
        CGSize(width: group.shelf.slot.width * scale, height: group.shelf.slot.height * scale)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header()
            if group.shelf.hangs { rail }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: DS.Spacing.sm) {
                    ForEach(group.garments) { garment in
                        item(garment, slot)
                    }
                }
                .padding(.horizontal, DS.Spacing.md)
                .scrollsFromEmptySpace()
            }
            .frame(height: slot.height)
            if !group.shelf.hangs { rail }
        }
    }

    private var rail: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.18))
            .frame(height: 2)
            .accessibilityHidden(true)
    }
}
