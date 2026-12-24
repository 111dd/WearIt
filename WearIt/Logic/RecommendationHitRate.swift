import Foundation

/// How often a suggested look was worn as it was offered. Counts from `LookDecision`s:
/// "love" is not a wear, and asking for another look is a miss.
enum RecommendationHitRate {
    struct Result: Equatable {
        let wornLooks: Int
        let wornAsSuggested: Int

        var rate: Double? {
            wornLooks > 0 ? Double(wornAsSuggested) / Double(wornLooks) : nil
        }
    }

    /// `decisions` in the order they were made. A look counts once per profile, date
    /// and look time, by its final wear status.
    static func compute(
        decisions: [LookDecision],
        profileID: UUID? = nil,
        now: Date = Date(),
        windowDays: Int = 28
    ) -> Result {
        let cutoff = now.addingTimeInterval(-Double(windowDays) * 86_400)
        var worn: Set<String> = []
        var changed: Set<String> = []
        for decision in decisions where decision.source != .styleSwipe {
            guard profileID == nil || decision.profileID == profileID else { continue }
            let key = decision.lookSlotKey
            // A look worn now may have been changed before the window opened.
            if decision.replacesCorePiece { changed.insert(key) }
            guard decision.date >= cutoff else { continue }
            switch decision.kind {
            case .worn: worn.insert(key)
            case .notWorn, .wearCleared: worn.remove(key)
            default: continue
            }
        }
        return Result(wornLooks: worn.count, wornAsSuggested: worn.subtracting(changed).count)
    }
}
