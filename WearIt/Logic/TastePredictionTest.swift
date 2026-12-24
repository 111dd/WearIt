import Foundation

/// Would a scorer have predicted what the user chose? The default scorers read the
/// score saved with each decision before the app learned from it, so the current model
/// is never graded on answers it has already seen. A new model must be trained only on
/// earlier decisions to be compared fairly on the same questions.
enum TastePredictionTest {
    typealias ItemScorer = (LookDecision.GarmentSnapshot, LookDecision.Context) -> Double?
    typealias LookScorer = (LookDecision) -> Double?

    /// Below this many answers the numbers are mostly noise.
    static let minimumAnswers = 20

    struct Choices: Equatable {
        let answers: Int
        /// Average share of the other offered pieces scored below the picked one. Guessing = 0.5.
        let ranking: Double?
        /// How often the picked piece had the top score.
        let topPick: Double?
        /// What `topPick` would be by guessing.
        let topPickByChance: Double?
        var isReliable: Bool { answers >= minimumAnswers }
    }

    struct Verdicts: Equatable {
        let liked: Int
        let disliked: Int
        /// Chance that a liked look scores above a disliked one. Guessing = 0.5.
        let separation: Double?
        /// Needs enough of both kinds: twenty likes and one dislike prove nothing.
        var isReliable: Bool { min(liked, disliked) >= minimumAnswers / 2 }
    }

    /// Item choices from a visible list. The replaced piece is left out: it was on screen
    /// because the model ranked it first, so every swap would count against the model.
    static func choices(
        _ decisions: [LookDecision],
        profileID: UUID? = nil,
        score: ItemScorer = { garment, _ in garment.score }
    ) -> Choices {
        var answers = 0
        var ranking = 0.0, top = 0.0, chance = 0.0
        for decision in decisions where profileID == nil || decision.profileID == profileID {
            guard let picked = decision.pickedFromOffered else { continue }
            let snapshots = Dictionary(decision.garments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let offered = Set(decision.offered)
            let scores = offered.reduce(into: [UUID: Double]()) { result, id in
                result[id] = snapshots[id].flatMap { score($0, decision.context) }
            }
            // A partly scored list would make the question easier than it was.
            guard scores.count == offered.count, offered.count >= 2, let pickedScore = scores[picked] else { continue }
            let others = scores.filter { $0.key != picked }.values
            ranking += others.reduce(0) { $0 + wins(pickedScore, over: $1) } / Double(others.count)
            if others.allSatisfy({ $0 <= pickedScore }) {
                top += 1 / Double(1 + others.filter { $0 == pickedScore }.count)
            }
            chance += 1 / Double(offered.count)
            answers += 1
        }
        guard answers > 0 else { return Choices(answers: 0, ranking: nil, topPick: nil, topPickByChance: nil) }
        let count = Double(answers)
        return Choices(answers: answers, ranking: ranking / count, topPick: top / count, topPickByChance: chance / count)
    }

    /// Liked against disliked looks. Style Swipe is asked separately from daily looks:
    /// its decks are varied on purpose, daily looks were already the model's favorites.
    static func verdicts(
        _ decisions: [LookDecision],
        styleSwipe: Bool,
        profileID: UUID? = nil,
        score: LookScorer = { $0.lookScore }
    ) -> Verdicts {
        // The last word on each look counts, once.
        var latest: [String: (liked: Bool, fromWear: Bool, score: Double)] = [:]
        for decision in decisions where (decision.source == .styleSwipe) == styleSwipe {
            guard profileID == nil || decision.profileID == profileID else { continue }
            let key = "\(decision.lookSlotKey)|\(decision.lookKey)"
            // Changed after it was marked worn: it wasn't what the user wore.
            if decision.replacesCorePiece, latest[key]?.fromWear == true { latest[key] = nil }
            let liked: Bool
            switch decision.kind {
            case .loved, .worn, .swipeLiked: liked = true
            case .disliked, .swipeDisliked: liked = false
            case .wearCleared:
                if latest[key]?.fromWear == true { latest[key] = nil }
                continue
            default: continue
            }
            guard let value = score(decision) else { continue }
            // Changing one's mind keeps the first score: later ones have learned from the first answer.
            let fromWear = decision.kind == .worn && latest[key]?.liked != true
            latest[key] = (liked, fromWear, latest[key]?.score ?? value)
        }
        let liked = latest.values.filter(\.liked).map(\.score)
        let disliked = latest.values.filter { !$0.liked }.map(\.score)
        guard !liked.isEmpty, !disliked.isEmpty else {
            return Verdicts(liked: liked.count, disliked: disliked.count, separation: nil)
        }
        var total = 0.0
        for positive in liked {
            for negative in disliked { total += wins(positive, over: negative) }
        }
        return Verdicts(liked: liked.count, disliked: disliked.count,
                        separation: total / Double(liked.count * disliked.count))
    }

    private static func wins(_ a: Double, over b: Double) -> Double {
        a > b ? 1 : (a == b ? 0.5 : 0)
    }
}
