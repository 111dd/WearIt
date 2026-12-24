import Foundation

/// A look that was on screen or worn: which day, which pieces.
struct RecentLook: Codable, Equatable, Sendable {
    /// "yyyy-MM-dd" of the day it was for.
    let day: String
    let garmentIDs: Set<UUID>
}

/// Variety between days. Pulls a look down a little for pieces, pairs and whole looks
/// that already filled nearby days. A nudge among good looks, never a ban: with a small
/// wardrobe everything is pulled down alike and the best look still wins.
struct LookRotation {
    static let windowDays = 14
    static let maximumPenalty = 0.12

    private var itemLoad: [UUID: Double] = [:]
    private var nearby: [(garmentIDs: Set<UUID>, weight: Double)] = []

    /// Looks for the target day itself don't count: seeing today's look twice isn't repetition.
    init(recent: [RecentLook], targetDay: String) {
        guard let target = Self.dayNumber(targetDay) else { return }
        var byDay: [Int: Set<Set<UUID>>] = [:]
        for look in recent {
            guard let day = Self.dayNumber(look.day), day != target, abs(day - target) <= Self.windowDays else { continue }
            byDay[day, default: []].insert(look.garmentIDs)
        }
        for (day, looks) in byDay {
            let weight = 1 - Double(abs(day - target) - 1) / Double(Self.windowDays)
            // Trying five looks on one day is still one day with this shirt.
            for id in looks.reduce(into: Set<UUID>(), { $0.formUnion($1) }) { itemLoad[id, default: 0] += weight }
            for look in looks { nearby.append((look, weight)) }
        }
    }

    func isRested(_ id: UUID) -> Bool { itemLoad[id] == nil }

    func penalty(_ garments: [Garment], locked: UUID? = nil) -> Double {
        penalty(garments.filter { $0.id != locked }.map { ($0.id, $0.category) })
    }

    func penalty(_ pieces: [(id: UUID, category: Category)]) -> Double {
        var total = 0.0
        for piece in pieces {
            let load = min(2, itemLoad[piece.id] ?? 0)
            switch piece.category {
            case .top, .bottom: total += 0.02 * load
            // The same shoes or coat all week is normal.
            case .shoes, .outer: total += 0.005 * load
            default: continue
            }
        }
        let clothes = Set(pieces.filter { $0.category == .top || $0.category == .bottom }.map(\.id))
        // A dress is a whole look by itself.
        if !clothes.isEmpty {
            let core = clothes.union(pieces.filter { $0.category == .shoes }.map(\.id))
            var pair = 0.0, whole = 0.0
            for look in nearby where clothes.isSubset(of: look.garmentIDs) {
                pair = max(pair, look.weight)
                if core.isSubset(of: look.garmentIDs) { whole = max(whole, look.weight) }
            }
            total += 0.03 * pair + 0.03 * whole
        }
        return min(Self.maximumPenalty, total)
    }

    private static func dayNumber(_ day: String) -> Int? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
            .map { Int($0.timeIntervalSince1970 / 86_400) }
    }
}

/// About one look in five may be a nearly-as-good one the taste model knows less about,
/// because only trying it can teach anything. Fixed per date, so the suggestion doesn't
/// change between openings, and never on a day that matters.
enum LookCuriosity {
    /// How far below the best look (in look score) a curious pick may be.
    static let qualityBand = 0.05
    static let minimumExamples = 10

    static func isCurious(profileID: UUID, day: String, lookTime: LookTime, occasion: CalendarOccasionKind) -> Bool {
        switch occasion {
        case .formal, .blackTie, .mourning, .holiday, .shabbat, .sport: return false
        default: break
        }
        // FNV-1a: `hashValue` changes on every launch.
        let hash = "\(profileID.uuidString)|\(day)|\(lookTime.rawValue)".utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) {
            ($0 ^ UInt64($1)) &* 0x100_0000_01b3
        }
        return (hash >> 20) % 5 == 0
    }
}

/// What the planner adds on top of the recommender's own score when it picks a look.
struct LookSelection {
    /// Set once the taste model passed its exam.
    var taste: TasteModel.Scorer?
    /// Set on a curious day. Knows what is still unknown, whether or not it may rank.
    var curiosity: TasteModel.Scorer?
    var rotation: LookRotation?
    /// The stylist the user chose.
    var stylist: StylistRules?
    var occasion: CalendarOccasionKind = .none

    func adjustment(_ garments: [Garment], locked: UUID?) -> Double {
        (taste?.bonus(garments) ?? 0)
            + (stylist?.bonus(garments, occasion: occasion, learned: taste != nil, locked: locked) ?? 0)
            - (rotation?.penalty(garments, locked: locked) ?? 0)
    }
}
