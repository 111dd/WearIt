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

    /// The filled shelves in closet order. Items keep the order they came in.
    static func groups(_ garments: [Garment]) -> [WardrobeShelfGroup] {
        let byShelf = Dictionary(grouping: garments, by: WardrobeShelf.init(garment:))
        return allCases.compactMap { shelf in
            byShelf[shelf].map { WardrobeShelfGroup(shelf: shelf, garments: $0) }
        }
    }
}

struct WardrobeShelfGroup: Identifiable, Equatable {
    let shelf: WardrobeShelf
    let garments: [Garment]

    var id: WardrobeShelf { shelf }
}

// MARK: - Row

struct WardrobeShelfRow<Header: View, Item: View>: View {
    let group: WardrobeShelfGroup
    /// Larger clothes on iPad.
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
