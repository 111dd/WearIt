import Foundation
import Testing
@testable import WearIt

struct TasteModelTests {
    private typealias Snapshot = LookDecision.GarmentSnapshot
    private let profile = UUID()
    private let bottom = UUID(), shoes = UUID()
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    private func garment(_ id: UUID, _ category: String, color: String, fit: String? = nil, score: Double? = nil) -> Snapshot {
        var result = Snapshot(id: id, category: category)
        result.colors = [color]
        result.fit = fit
        result.score = score
        return result
    }

    private var basics: [Snapshot] {
        [garment(bottom, "bottom", color: "navy", fit: "regular"), garment(shoes, "shoes", color: "white")]
    }

    private func look(_ top: UUID) -> [String: UUID] { ["top": top, "bottom": bottom, "shoes": shoes] }

    /// Every day the blue top is picked over a black and a red one, which score higher.
    private func bluePicks(_ days: Int, blue: UUID = UUID(), occasion: String = "none") -> [LookDecision] {
        let black = UUID(), red = UUID(), shown = UUID()
        return (0..<days).map { day in
            var context = LookDecision.Context()
            context.occasion = occasion
            context.habitOccasion = occasion
            return LookDecision(
                date: start.addingTimeInterval(Double(day) * 86_400), profileID: profile,
                plannedDay: "day\(day)", lookTime: "day", kind: .userSwap, source: .planner,
                look: look(shown), result: look(blue), offered: [black, blue, red],
                garments: basics + [
                    garment(shown, "top", color: "gray", score: 0.8), garment(blue, "top", color: "blue", score: 0.55),
                    garment(black, "top", color: "black", score: 0.6), garment(red, "top", color: "red", score: 0.58)
                ],
                context: context)
        }
    }

    private func train(_ decisions: [LookDecision], options: TasteFeatures.Options = .init()) -> TasteModel {
        TasteModel.train(.init(TasteModel.examples(decisions, options: options)), options: options)
    }

    // MARK: Model

    @Test func noHistoryChangesNothing() {
        let model = train([])
        let vector = TasteFeatures.vector(look(UUID()), garments: [:], context: .init(), isEvening: false)
        #expect(model.weights.isEmpty)
        #expect(TasteModel.bonus(utility: model.utility(vector)) == 0)
        #expect(TasteInsight.all(from: model).isEmpty)
    }

    @Test func repeatedPicksTeachTheColorAndLowerTheDoubt() {
        let few = train(bluePicks(3)), many = train(bluePicks(30))
        #expect(few.weights["a:color=blue"]!.mean > 0)
        #expect(many.weights["a:color=blue"]!.mean > few.weights["a:color=blue"]!.mean)
        #expect(many.weights["a:color=blue"]!.variance < few.weights["a:color=blue"]!.variance)
        #expect(many.weights["a:color=black"]!.mean < 0)
    }

    @Test func trainingIsRepeatable() {
        let decisions = bluePicks(12)
        #expect(train(decisions) == train(decisions))
    }

    @Test func aChoiceAtWorkIsRememberedForWork() {
        let model = train(bluePicks(20, occasion: "work"))
        #expect(model.weights["c:occ=work:color=blue"]!.mean > 0)
        #expect(model.weights["c:occ=sport:color=blue"] == nil)
    }

    @Test func warmthFeedbackIsNotTaste() {
        let decision = LookDecision(date: start, profileID: profile, plannedDay: "d", lookTime: "day", kind: .tooWarm,
                                    source: .planner, look: look(UUID()), garments: basics, lookScore: 0.6)
        #expect(TasteModel.examples([decision], options: .init()).isEmpty)
    }

    @Test func aWearTakenBackTeachesNothing() {
        func decision(_ kind: LookDecision.Kind) -> LookDecision {
            LookDecision(date: start, profileID: profile, plannedDay: "d", lookTime: "day", kind: kind,
                         source: .planner, look: look(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!),
                         garments: basics, lookScore: 0.6)
        }
        #expect(TasteModel.examples([decision(.worn)], options: .init()).count == 1)
        #expect(TasteModel.examples([decision(.worn), decision(.wearCleared)], options: .init()).isEmpty)
    }

    @Test func theBonusStaysSmall() {
        #expect(TasteModel.bonus(utility: 100) == TasteModel.maximumBonus)
        #expect(TasteModel.bonus(utility: -100) == -TasteModel.maximumBonus)
    }

    // MARK: Corrections and look-alikes

    @Test func aMutedTraitIsGoneEverywhere() {
        let options = TasteFeatures.Options(muted: ["a:color=blue"])
        let model = train(bluePicks(20, occasion: "work"), options: options)
        #expect(!model.weights.keys.contains { $0.hasSuffix(":color=blue") })
    }

    @Test func aMutedPairIsGoneInEveryContext() {
        let top = garment(UUID(), "top", color: "blue", fit: "slim")
        let name = "p:top+bottom:fit=slim+regular"
        func names(_ muted: Set<String>) -> [String] {
            TasteFeatures.pair((role: "top", garment: top), (role: "bottom", garment: basics[0]),
                               contexts: ["occ=work"], options: .init(muted: muted)).keys.filter { $0.contains("fit=") }
        }
        #expect(names([]).count == 2)
        #expect(names([name]).isEmpty)
        #expect(names(["q:occ=work:top+bottom:fit=slim+regular"]) == [name])
    }

    @Test func lookAlikesShareTaste() {
        let blue = UUID(), twin = UUID()
        let options = TasteFeatures.Options(neighbors: [twin: [.init(id: blue, weight: 0.8)]])
        let model = train(bluePicks(20, blue: blue), options: options)
        // Nothing in common but the photo.
        let plain = Snapshot(id: twin, category: "top")
        let alike = TasteFeatures.piece("top", plain, contexts: [], options: options)
        let alone = TasteFeatures.piece("top", plain, contexts: [], options: .init())
        #expect(model.utility(alike) > model.utility(alone))
    }

    // MARK: Exam

    @Test func aClearTasteWinsTheExam() {
        let decisions = bluePicks(60)
        let trial = TasteTrial.run(decisions, set: .init(TasteModel.examples(decisions, options: .init())), options: .init())
        #expect(trial.questions == 50)
        #expect(trial.taste > trial.current)
        #expect(trial.passes(wasActive: false))
    }

    @Test func aShortHistoryCannotPass() {
        let decisions = bluePicks(25)
        let trial = TasteTrial.run(decisions, set: .init(TasteModel.examples(decisions, options: .init())), options: .init())
        #expect(!trial.passes(wasActive: true))
    }

    @Test func swipesAloneCannotPass() {
        var trial = TasteTrial()
        trial.questions = 200
        trial.taste = 0.9
        trial.certainGain = 0.3
        #expect(!trial.passes(wasActive: false))
        trial.dailyQuestions = TasteTrial.minimumDailyQuestions
        #expect(trial.passes(wasActive: false))
    }

    // MARK: Questions

    @Test func onlyAnOpenQuestionIsAsked() {
        let difference: TasteFeatures.Vector = ["a:color=blue": 1, "a:color=black": -1]
        let fresh = TasteModel()
        #expect(TasteQuestion.value(of: difference, scoreGap: 0, model: fresh) != nil)
        // The answer is obvious.
        #expect(TasteQuestion.value(of: difference, scoreGap: 0.5, model: fresh) == nil)
        // The answer is known.
        var known = TasteModel()
        for name in difference.keys { known.weights[name] = .init(mean: 0, variance: 0.02, support: 40) }
        #expect(TasteQuestion.value(of: difference, scoreGap: 0, model: known) == nil)
        #expect(TasteQuestion.value(of: [:], scoreGap: 0, model: fresh) == nil)
    }

    // MARK: Insights

    @Test func insightsAreSureReadableAndToldOnce() {
        var model = TasteModel()
        model.weights["a:color=blue"] = .init(mean: 0.6, variance: 0.04, support: 30)
        model.weights["s:top:color=blue"] = .init(mean: 0.3, variance: 0.04, support: 30)
        model.weights["a:color=black"] = .init(mean: -0.5, variance: 0.04, support: 30)
        model.weights["a:color=red"] = .init(mean: 0.1, variance: 0.2, support: 30)
        model.weights["a:formality=3"] = .init(mean: 0.9, variance: 0.01, support: 30)
        model.weights["i:\(UUID().uuidString)"] = .init(mean: 0.9, variance: 0.01, support: 30)
        let insights = TasteInsight.all(from: model)
        #expect(insights.map(\.name) == ["a:color=blue", "a:color=black"])
        #expect(insights.map(\.isLiked) == [true, false])
    }

    // MARK: Variety and curiosity

    @Test func recentLooksArePulledDownALittle() {
        let top = UUID(), fresh = UUID()
        func pieces(_ top: UUID) -> [(id: UUID, category: WearIt.Category)] { [(top, .top), (bottom, .bottom), (shoes, .shoes)] }
        let recent = [RecentLook(day: "2026-12-19", garmentIDs: [top, bottom, shoes])]
        let rotation = LookRotation(recent: recent, targetDay: "2026-12-20")
        #expect(rotation.penalty(pieces(top)) > rotation.penalty(pieces(fresh)))
        #expect(rotation.penalty(pieces(top)) <= LookRotation.maximumPenalty)
        #expect(rotation.isRested(fresh) && !rotation.isRested(top))
        // The day's own look, and one from last month, are not repetition.
        #expect(LookRotation(recent: recent, targetDay: "2026-12-19").penalty(pieces(top)) == 0)
        #expect(LookRotation(recent: recent, targetDay: "2027-01-19").penalty(pieces(top)) == 0)
    }

    @Test func curiosityIsStableAndRareAndSkipsImportantDays() {
        let days = (0..<1_000).map { "day\($0)" }
        func curious(_ occasion: CalendarOccasionKind) -> [String] {
            days.filter { LookCuriosity.isCurious(profileID: profile, day: $0, lookTime: .day, occasion: occasion) }
        }
        let ordinary = curious(.none)
        #expect((120...280).contains(ordinary.count))
        #expect(ordinary == curious(.none))
        #expect(curious(.formal).isEmpty && curious(.mourning).isEmpty)
    }
}
