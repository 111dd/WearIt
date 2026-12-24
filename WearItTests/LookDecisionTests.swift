import Foundation
import Testing
@testable import WearIt

struct LookDecisionTests {
    private let profile = UUID()
    private let top = UUID(), otherTop = UUID(), bottom = UUID(), shoes = UUID(), belt = UUID()
    private var look: [String: UUID] { ["top": top, "bottom": bottom, "shoes": shoes] }

    private func decision(
        _ kind: LookDecision.Kind, day: String = "2026-12-20", lookTime: String = "day",
        source: LookDecision.Source = .planner, look: [String: UUID]? = nil, result: [String: UUID]? = nil,
        offered: [UUID] = [], garments: [LookDecision.GarmentSnapshot] = [], lookScore: Double? = nil,
        date: Date = Date()
    ) -> LookDecision {
        LookDecision(date: date, profileID: profile, plannedDay: day, lookTime: lookTime, kind: kind, source: source,
                     look: look ?? self.look, result: result, offered: offered, garments: garments, lookScore: lookScore)
    }

    private func swapped(_ slot: String, _ id: UUID) -> [String: UUID] {
        look.merging([slot: id]) { $1 }
    }

    // MARK: Hit rate

    @Test func lovingALookIsNotWearingIt() {
        #expect(RecommendationHitRate.compute(decisions: [decision(.loved)]).rate == nil)
    }

    @Test func aChangedLookIsNotWornAsSuggested() {
        let decisions = [
            decision(.worn, day: "2026-12-18"),
            decision(.refreshed, day: "2026-12-19", result: ["top": otherTop, "bottom": UUID(), "shoes": shoes]),
            decision(.worn, day: "2026-12-19"),
            // The evening look of that day was not touched.
            decision(.worn, day: "2026-12-19", lookTime: "evening")
        ]
        let result = RecommendationHitRate.compute(decisions: decisions)
        #expect(result == .init(wornLooks: 3, wornAsSuggested: 2))
    }

    @Test func addingAnAccessoryKeepsTheSuggestion() {
        let decisions = [decision(.userSwap, result: swapped("accessory", belt)), decision(.worn)]
        #expect(RecommendationHitRate.compute(decisions: decisions).rate == 1)
    }

    @Test func theFinalWearStatusCounts() {
        #expect(RecommendationHitRate.compute(decisions: [decision(.worn), decision(.wearCleared)]).wornLooks == 0)
        let again = [decision(.worn), decision(.wearCleared), decision(.worn), decision(.worn)]
        #expect(RecommendationHitRate.compute(decisions: again).wornLooks == 1)
    }

    @Test func aChangeBeforeTheWindowStillCounts() {
        let decisions = [
            decision(.userSwap, result: swapped("top", otherTop), date: Date().addingTimeInterval(-30 * 86_400)),
            decision(.worn)
        ]
        #expect(RecommendationHitRate.compute(decisions: decisions) == .init(wornLooks: 1, wornAsSuggested: 0))
    }

    // MARK: Prediction test

    private func garment(_ id: UUID, score: Double?, love: Int = 50) -> LookDecision.GarmentSnapshot {
        LookDecision.GarmentSnapshot(id: id, category: "top", loveScore: love, score: score)
    }

    @Test func picksAreComparedOnlyWithWhatWasOffered() {
        let a = UUID(), b = UUID()
        // The replaced top scored highest; it must not count.
        let pick = decision(.userSwap, result: swapped("top", otherTop), offered: [a, otherTop, b],
                            garments: [garment(top, score: 0.9), garment(a, score: 0.7),
                                       garment(otherTop, score: 0.6, love: 90), garment(b, score: 0.2)])
        let model = TastePredictionTest.choices([pick])
        #expect(model.answers == 1)
        #expect(model.ranking == 0.5)
        #expect(model.topPick == 0)
        #expect(!model.isReliable)
        // Another scorer answers the same question.
        let love = TastePredictionTest.choices([pick]) { garment, _ in Double(garment.loveScore) }
        #expect(love.ranking == 1)
        #expect(love.topPick == 1)
    }

    @Test func aPartlyScoredListIsSkipped() {
        let a = UUID()
        let pick = decision(.userSwap, result: swapped("top", otherTop), offered: [a, otherTop],
                            garments: [garment(a, score: nil), garment(otherTop, score: 0.6)])
        #expect(TastePredictionTest.choices([pick]).answers == 0)
    }

    @Test func likedLooksShouldScoreAboveDislikedOnes() {
        let other = swapped("top", otherTop)
        let decisions = [decision(.loved, lookScore: 0.8), decision(.disliked, look: other, lookScore: 0.3)]
        let result = TastePredictionTest.verdicts(decisions, styleSwipe: false)
        #expect(result.separation == 1)
        #expect(!result.isReliable)
        #expect(TastePredictionTest.verdicts(decisions, styleSwipe: true).liked == 0)
    }

    @Test func aRepeatedVerdictKeepsTheScoreFromBeforeLearning() {
        let other = swapped("top", otherTop)
        let decisions = [
            decision(.loved, lookScore: 0.4),
            decision(.disliked, look: other, lookScore: 0.5),
            decision(.worn, lookScore: 0.9)
        ]
        let result = TastePredictionTest.verdicts(decisions, styleSwipe: false)
        #expect(result.liked == 1)
        #expect(result.separation == 0)
    }

    @Test func aCorrectedLookWasNotWorn() {
        let decisions = [decision(.worn, lookScore: 0.8), decision(.corrected, result: swapped("top", otherTop))]
        #expect(TastePredictionTest.verdicts(decisions, styleSwipe: false).liked == 0)
    }

    // MARK: Log

    private func temporaryLog(maximumBytes: Int = 16_000_000) -> (DecisionLog, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DecisionLogTests-\(UUID().uuidString)/decisions.jsonl")
        return (DecisionLog(fileURL: url, maximumBytes: maximumBytes), url)
    }

    @Test func logKeepsOrderAndSurvivesACutOffLine() throws {
        let (log, url) = temporaryLog()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(try log.snapshot().decisions.isEmpty)
        let first = decision(.loved), second = decision(.worn)
        log.append(first)
        _ = try log.snapshot()
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"kind":"wo"#.utf8))
        try handle.close()
        log.append(second)

        let reopened = DecisionLog(fileURL: url)
        _ = try log.snapshot() // waits for the append
        let snapshot = try reopened.snapshot()
        #expect(snapshot.decisions.map(\.id) == [first.id, second.id])
        #expect(snapshot.unreadableLines == 1)

        log.append(decision(.worn))
        try log.reset()
        #expect(try log.snapshot().decisions.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aFullLogDropsTheOldest() throws {
        let (log, url) = temporaryLog(maximumBytes: 4_000)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let all = (0..<30).map { _ in decision(.worn) }
        all.forEach(log.append)
        let kept = try log.snapshot().decisions.map(\.id)
        #expect(kept.count < all.count)
        #expect(kept == Array(all.map(\.id).suffix(kept.count)))
    }
}
