import Foundation

/// One choice the user made about a look, with everything known at that moment:
/// the look on screen, what came out of it, the alternatives, the pieces' attributes,
/// the context, and what the recommender thought *before* it learned from the choice.
/// Values only, so a later model can train on it and be tested against it even after
/// garments were edited or deleted. Never holds photos, titles, notes or places.
struct LookDecision: Codable, Sendable, Equatable, Identifiable {
    enum Kind: String, Codable, Sendable {
        // Changed the look
        case userSwap          // the user picked the replacement
        case appSwap           // "replace this": the app picked the replacement
        case acceptedAdvice    // took a "better with" suggestion
        case refreshed, refreshedSimilar, refreshedDifferent
        case choseLook         // picked another whole look (widget)
        case removed           // took a piece off, or cleared the look
        case moved             // dragged between days or looks
        case corrected         // "what I actually wore" on today or a past day
        // Judged the look
        case loved, disliked, tooWarm, tooCold, justRight, tooFormal, tooCasual
        case swipeLiked, swipeDisliked
        /// "Which of these two?": `result` was preferred over `look`.
        case compared
        // What happened
        case worn, notWorn, wearCleared

        var changesLook: Bool {
            switch self {
            case .userSwap, .appSwap, .acceptedAdvice, .refreshed, .refreshedSimilar,
                 .refreshedDifferent, .choseLook, .removed, .moved, .corrected: return true
            default: return false
            }
        }
    }

    enum Source: String, Codable, Sendable { case planner, calendar, wardrobe, widget, styleSwipe, question }

    struct GarmentSnapshot: Codable, Sendable, Equatable {
        let id: UUID
        var category: String
        var itemType: String? = nil
        var colors: [String] = []
        var pattern: String? = nil
        var fit: String? = nil
        var styles: [String] = []
        var materials: [String] = []
        var brand: String? = nil
        var formality: Int = 3
        var insulation: Double = 3
        var coverage: Double? = nil
        var sleeve: String? = nil
        var loveScore: Int = 50
        var isFavorite: Bool = false
        var timesWorn: Int = 0
        /// Measured at the decision, not at the planned day. nil = never worn.
        var daysSinceWorn: Int? = nil
        var daysOwned: Int? = nil
        /// The recommender's score before learning. nil when the decision was made
        /// somewhere that doesn't have the planner's full context.
        var score: Double? = nil
    }

    struct Context: Codable, Sendable, Equatable {
        /// nil when no forecast was known; never a stand-in value.
        var temperatureC: Double? = nil
        var feelsLikeLowC: Double? = nil
        var feelsLikeHighC: Double? = nil
        var isRaining: Bool? = nil
        var desiredFormality: Int = 3
        /// `CalendarOccasionKind` raw values: the kind of day, never the event itself.
        var occasion: String = "none"
        var habitOccasion: String = "none"
        var isWeekend: Bool = false
        var warmthSensitivity: Int = 3
        var rainTolerance: Int = 3
        var layerChoice: String? = nil
    }

    var version = 1
    var id = UUID()
    var date = Date()
    let profileID: UUID
    /// Local calendar day the look was for, "yyyy-MM-dd".
    let plannedDay: String
    let lookTime: String
    let kind: Kind
    let source: Source
    /// The look the user reacted to, by slot.
    let look: [String: UUID]
    /// The look afterwards. nil when the look didn't change.
    var result: [String: UUID]? = nil
    /// Alternatives listed next to each other when the user picked one, best first.
    /// Some may have needed scrolling to see.
    var offered: [UUID] = []
    var garments: [GarmentSnapshot] = []
    /// Whole-look score of `look` before learning.
    var lookScore: Double? = nil
    var context = Context()
    /// The day was one where a less certain look may be suggested (`LookCuriosity`).
    var curious: Bool? = nil
    /// `RecoState.currentVersion` when the scores were taken.
    var modelVersion: Int = 0

    /// One look slot in the week: a profile's day or evening look on one date.
    var lookSlotKey: String { "\(profileID.uuidString)|\(plannedDay)|\(lookTime)" }

    var lookKey: String {
        look.keys.sorted().map { "\($0)=\(look[$0]!.uuidString)" }.joined(separator: "|")
    }

    /// A clothing piece, shoes or outer layer was changed or taken off. Adding a
    /// piece or changing accessories doesn't turn the suggested look down.
    var replacesCorePiece: Bool {
        guard kind.changesLook, let result else { return false }
        return look.contains { slot, id in
            !slot.hasPrefix("accessory") && result[slot] != id
        }
    }

    /// The piece the user picked out of `offered`.
    var pickedFromOffered: UUID? {
        guard kind == .userSwap, offered.count >= 2, let result else { return nil }
        let before = Set(look.values)
        return result.values.first { !before.contains($0) && offered.contains($0) }
    }
}
