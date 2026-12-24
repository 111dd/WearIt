import Foundation
import SwiftData

/// "Which of these two?": two looks from the user's own wardrobe whose comparison would
/// teach the taste model the most. nil when it can already guess the answer, or already
/// knows enough about what sets the two apart; then nothing is asked.
struct TasteQuestion {
    let first: [Garment]
    let second: [Garment]
    let ctx: RecoContext

    var garmentIDs: Set<UUID> { Set((first + second).map(\.id)) }

    /// The answer must be open: neither look more than about 3 to 1 ahead.
    static let minimumDoubt = 0.18
    /// At least this share of what separates the looks must still be unknown.
    static let minimumUnknown = 0.6

    /// Expected learning from one comparison, or nil when it isn't worth asking.
    static func value(of difference: TasteFeatures.Vector, scoreGap: Double, model: TasteModel) -> Double? {
        let unknown = model.uncertainty(difference)
        let atFirst = TasteModel(muted: model.muted).uncertainty(difference)
        guard atFirst > 0, unknown / atFirst >= minimumUnknown else { return nil }
        let p = 1 / (1 + exp(-(TasteModel.baseScale * scoreGap + model.utility(difference))))
        guard p * (1 - p) >= minimumDoubt else { return nil }
        return 0.5 * log(1 + p * (1 - p) * unknown)
    }

    @MainActor
    static func best(garments: [Garment], profile: UserProfile?, modelContext: ModelContext) -> TasteQuestion? {
        guard let profile, StyleSwipeDeckBuilder.isEligible(garments) else { return nil }
        let ctx = StyleSwipeDeckBuilder.neutralContext(profile: profile, garments: garments)
        let looks = AIRecommender.shared.rankLooks(
            from: garments, ctx: ctx, modelContext: modelContext, limit: 10, includeOptionalLayers: false)
        let now = Date()
        let model = TasteModelStore.shared.entry(profileID: profile.id)?.model
            ?? TasteModel(muted: TasteModelStore.muted(profileID: profile.id))
        let scorer = TasteModel.Scorer(
            model: model, context: LookDecisionRecorder.context(ctx, weatherKnown: false), isEvening: false
        ) { LookDecisionRecorder.snapshot($0, now: now, score: nil) }
        let vectors = looks.map { scorer.vector($0.garments) }

        var best: (question: TasteQuestion, value: Double)?
        for i in looks.indices {
            for j in looks.indices where j > i {
                guard let value = value(of: TasteFeatures.difference(vectors[i], vectors[j]),
                                        scoreGap: looks[i].score - looks[j].score, model: model),
                      value > (best?.value ?? 0) else { continue }
                best = (TasteQuestion(first: looks[i].garments, second: looks[j].garments, ctx: ctx), value)
            }
        }
        return best?.question
    }

    @MainActor
    func answer(_ chosen: [Garment], modelContext: ModelContext) {
        let other = chosen.map(\.id) == first.map(\.id) ? second : first
        func slots(_ look: [Garment]) -> [OutfitSlot: UUID] {
            Dictionary(look.map { (OutfitSlot.from(garment: $0), $0.id) }, uniquingKeysWith: { first, _ in first })
        }
        let all = first + second
        LookDecisionRecorder.record(
            .compared, source: .question, look: slots(other), result: slots(chosen),
            plannedDate: Date(), ctx: ctx, weatherKnown: false, scores: true,
            garment: { id in all.first { $0.id == id } }, modelContext: modelContext)
    }
}
