import Foundation
import CoreGraphics

//
//  CalendarDayLook.swift
//  WearIt
//
//  What the month grid shows for one day: the look itself, reduced to plain
//  values, and where each piece sits in the tiny flat-lay. No UI in this file.
//

// MARK: - Day Look

struct CalendarDayLook: Equatable {
    enum Role: String, CaseIterable, Hashable {
        // Drawing order, back to front: the shirt falls over the trousers.
        case outer, onePiece, bottom, top, shoes, accessory
    }

    struct Piece: Hashable {
        let garmentID: UUID
        let role: Role
        let imagePath: String?
        let thumbnailPath: String?
        let icon: String
        let title: String

        init(slot: OutfitSlot, garment: Garment) {
            garmentID = garment.id
            role = Self.role(slot: slot, garment: garment)
            imagePath = garment.imagePath
            thumbnailPath = garment.thumbnailPath
            icon = garment.category.icon
            title = garment.displayTitle
        }

        private static func role(slot: OutfitSlot, garment: Garment) -> Role {
            if garment.itemType?.isOnePiece == true { return .onePiece }
            switch slot {
            case .top: return .top
            case .bottom: return .bottom
            case .shoes: return .shoes
            case .outer: return .outer
            case .onePiece: return .onePiece
            case .accessory, .accessory2, .accessory3, .accessory4, .accessory5, .accessory6: return .accessory
            }
        }
    }

    let pieces: [Piece]
    /// false = only planned. Planned looks are drawn faded.
    let isWorn: Bool
}

// MARK: - Layout

/// A look at month-cell size, in the proportions the clothes really have.
enum CalendarLookLayout {
    static let canvas = CGSize(width: 47, height: 62)

    /// Accessories are too small to read here, so they appear only when the look has nothing else.
    static func frames(for roles: some Sequence<CalendarDayLook.Role>) -> [CalendarDayLook.Role: CGRect] {
        let present = Set(roles)
        let clothes = present.subtracting([.accessory])
        guard clothes.count > 1 else {
            guard let only = clothes.first ?? present.first else { return [:] }
            return [only: CGRect(origin: .zero, size: canvas).insetBy(dx: 3, dy: 3)]
        }

        let all: [CalendarDayLook.Role: CGRect]
        if clothes.contains(.outer) {
            all = [
                .outer: CGRect(x: 0, y: 0, width: 27, height: 41),
                .onePiece: CGRect(x: 24, y: 2, width: 23, height: 58),
                .top: CGRect(x: 21, y: 2, width: 26, height: 25),
                .bottom: CGRect(x: 25, y: 22, width: 21, height: 40),
                .shoes: CGRect(x: 3, y: 43, width: 19, height: 19),
            ]
        } else {
            all = [
                .onePiece: CGRect(x: 17, y: 0, width: 30, height: 62),
                .top: CGRect(x: 8, y: 0, width: 31, height: 28),
                .bottom: CGRect(x: 15, y: 22, width: 23, height: 40),
                .shoes: CGRect(x: 0, y: 45, width: 18, height: 17),
            ]
        }
        return all.filter { clothes.contains($0.key) }
    }

    /// Aspect-fits a photo: clothes hang from the top of their place, shoes stand on the floor.
    static func fitted(_ size: CGSize, in frame: CGRect, role: CalendarDayLook.Role) -> CGRect {
        guard size.width > 0, size.height > 0 else { return frame }
        let scale = min(frame.width / size.width, frame.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        let y = role == .shoes ? frame.maxY - height : frame.minY
        return CGRect(x: frame.midX - width / 2, y: y, width: width, height: height)
    }
}

// MARK: - Most Worn

struct CalendarMostWorn: Equatable {
    let garmentID: UUID
    let days: Int

    /// The piece worn on the most different days, from two days up. A tie goes to the one worn last.
    static func find(in wornDays: [Date: Set<UUID>]) -> CalendarMostWorn? {
        var count: [UUID: Int] = [:]
        var lastDay: [UUID: Date] = [:]
        for (day, ids) in wornDays {
            for id in ids {
                count[id, default: 0] += 1
                lastDay[id] = max(lastDay[id] ?? day, day)
            }
        }
        let best = count.max { a, b in
            if a.value != b.value { return a.value < b.value }
            let lastA = lastDay[a.key] ?? .distantPast
            let lastB = lastDay[b.key] ?? .distantPast
            if lastA != lastB { return lastA < lastB }
            return a.key.uuidString < b.key.uuidString
        }
        guard let best, best.value >= 2 else { return nil }
        return CalendarMostWorn(garmentID: best.key, days: best.value)
    }
}
