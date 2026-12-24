import Foundation

/// The exam the taste model must pass before it may touch a recommendation: replay the
/// user's history in order, train only on what came before each stretch, and predict the
/// choices in it next to the current recommender, whose guesses were saved at the time.
struct TasteTrial: Codable, Sendable, Equatable {
    var questions = 0
    /// Picks and reactions to daily looks. Style Swipe alone can't qualify a model for
    /// getting dressed.
    var dailyQuestions = 0
    /// Average score per question; guessing = 0.5.
    var current = 0.5
    var taste = 0.5
    /// Low end of the taste model's advantage (one-sided 90%). In simulation this let through
    /// up to 1 in 12 models with nothing to learn; those can't gain much and are dropped again.
    var certainGain = 0.0

    static let minimumQuestions = 30
    static let minimumDailyQuestions = 10

    /// To start, the advantage has to be more than luck. To stay, it has to still be there.
    func passes(wasActive: Bool) -> Bool {
        guard questions >= Self.minimumQuestions, dailyQuestions >= Self.minimumDailyQuestions else { return false }
        return wasActive ? taste > current : certainGain > 0
    }

    private struct Answer {
        let current: Double
        let taste: Double
        let isDaily: Bool
    }

    private struct Verdict {
        let decision: LookDecision
        let liked: Bool
        let score: Double
    }

    /// `decisions` in order, of one profile.
    static func run(_ decisions: [LookDecision], set: TasteModel.TrainingSet, options: TasteFeatures.Options) -> TasteTrial {
        // What can be asked, in order.
        var asked: [(order: Int, verdict: Verdict?)] = []
        var seen: Set<String> = []
        for (order, decision) in decisions.enumerated() {
            if decision.pickedFromOffered != nil {
                asked.append((order, nil))
                continue
            }
            let liked: Bool
            switch decision.kind {
            case .loved, .worn, .swipeLiked: liked = true
            case .disliked, .swipeDisliked: liked = false
            default: continue
            }
            // Only the first reaction to a look is a question; after it the answer is known.
            guard let score = decision.lookScore,
                  seen.insert("\(decision.lookSlotKey)|\(decision.lookKey)").inserted else { continue }
            asked.append((order, Verdict(decision: decision, liked: liked, score: score)))
        }

        let warmUp = 10
        guard asked.count > warmUp else { return TasteTrial() }
        let foldSize = max(10, Int((Double(asked.count - warmUp) / 10).rounded(.up)))
        var answers: [Answer] = []
        for start in stride(from: warmUp, to: asked.count, by: foldSize) {
            let fold = asked[start..<min(start + foldSize, asked.count)]
            guard let first = fold.first else { continue }
            let model = TasteModel.train(set, options: options, before: first.order, epochs: 15)
            for question in fold where question.verdict == nil {
                if let answer = answerPick(decisions[question.order], model: model) { answers.append(answer) }
            }
            let verdicts = fold.compactMap(\.verdict)
            answers += answerVerdicts(verdicts.filter { $0.decision.source == .styleSwipe }, model: model, isDaily: false)
            answers += answerVerdicts(verdicts.filter { $0.decision.source != .styleSwipe }, model: model, isDaily: true)
        }
        return summarize(answers)
    }

    /// The picked piece against the others in the strip.
    private static func answerPick(_ decision: LookDecision, model: TasteModel) -> Answer? {
        guard let picked = decision.pickedFromOffered, let result = decision.result,
              let slot = result.first(where: { $0.value == picked })?.key else { return nil }
        let garments = Dictionary(decision.garments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var current: [UUID: Double] = [:], taste: [UUID: Double] = [:]
        for id in decision.offered {
            guard let score = garments[id]?.score else { return nil }
            var look = result
            look[slot] = id
            let base = TasteModel.lookShare(itemScore: score, pieces: look.count)
            let utility = model.utility(TasteFeatures.vector(
                look, garments: garments, context: decision.context,
                isEvening: decision.lookTime == "evening", options: model.options))
            current[id] = base
            taste[id] = base + TasteModel.bonus(utility: utility)
        }
        func share(_ scores: [UUID: Double]) -> Double? {
            guard let own = scores[picked] else { return nil }
            let others = scores.filter { $0.key != picked }.values
            guard !others.isEmpty else { return nil }
            return others.reduce(0) { $0 + wins(own, over: $1) } / Double(others.count)
        }
        guard let currentShare = share(current), let tasteShare = share(taste) else { return nil }
        return Answer(current: currentShare, taste: tasteShare, isDaily: true)
    }

    /// Liked against disliked looks of the same stretch. The rarer side asks the question,
    /// so a hundred likes and two dislikes are two questions, not a hundred.
    private static func answerVerdicts(_ verdicts: [Verdict], model: TasteModel, isDaily: Bool) -> [Answer] {
        let scored = verdicts.map { verdict -> (liked: Bool, current: Double, taste: Double) in
            let decision = verdict.decision
            let garments = Dictionary(decision.garments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let utility = model.utility(TasteFeatures.vector(
                decision.look, garments: garments, context: decision.context,
                isEvening: decision.lookTime == "evening", options: model.options))
            return (verdict.liked, verdict.score, verdict.score + TasteModel.bonus(utility: utility))
        }
        let liked = scored.filter(\.liked), disliked = scored.filter { !$0.liked }
        guard !liked.isEmpty, !disliked.isEmpty else { return [] }
        let askLiked = liked.count <= disliked.count
        return (askLiked ? liked : disliked).map { one in
            let others = askLiked ? disliked : liked
            func share(_ value: KeyPath<(liked: Bool, current: Double, taste: Double), Double>) -> Double {
                others.reduce(0) { sum, other in
                    sum + (askLiked ? wins(one[keyPath: value], over: other[keyPath: value])
                                    : wins(other[keyPath: value], over: one[keyPath: value]))
                } / Double(others.count)
            }
            return Answer(current: share(\.current), taste: share(\.taste), isDaily: isDaily)
        }
    }

    private static func summarize(_ answers: [Answer]) -> TasteTrial {
        guard !answers.isEmpty else { return TasteTrial() }
        let count = Double(answers.count)
        let gains = answers.map { $0.taste - $0.current }
        let mean = gains.reduce(0, +) / count
        let variance = gains.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / max(count - 1, 1)
        return TasteTrial(
            questions: answers.count,
            dailyQuestions: answers.filter(\.isDaily).count,
            current: answers.reduce(0) { $0 + $1.current } / count,
            taste: answers.reduce(0) { $0 + $1.taste } / count,
            certainGain: mean - 1.28 * (variance / count).squareRoot()
        )
    }

    private static func wins(_ a: Double, over b: Double) -> Double { a > b ? 1 : (a == b ? 0.5 : 0) }
}
