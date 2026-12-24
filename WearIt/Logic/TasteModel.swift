import Foundation

/// What one user likes, learned from all their logged choices at once. A Bayesian
/// logistic model over `TasteFeatures`: every statement starts at "no opinion", moves
/// only as far as the evidence carries it, and keeps how unsure it still is. The
/// existing recommender's score is the starting point, so with no evidence the ranking
/// is exactly today's. Retrained from scratch, so a mistake never gets baked in.
struct TasteModel: Codable, Sendable, Equatable {
    struct Weight: Codable, Sendable, Equatable {
        let mean: Double
        let variance: Double
        /// Choices that had something to say about this.
        let support: Int
    }

    /// One point of look score is worth this many logits, and the reverse.
    static let baseScale = 10.0
    /// Taste can reorder good looks; it can't outvote the weather or the occasion.
    static let maximumBonus = 0.15

    var weights: [String: Weight] = [:]
    var neighbors: [UUID: [TasteFeatures.Neighbor]] = [:]
    var muted: Set<String> = []
    var exampleCount = 0

    var options: TasteFeatures.Options { .init(neighbors: neighbors, muted: muted) }

    func utility(_ vector: TasteFeatures.Vector) -> Double {
        vector.reduce(0) { $0 + $1.value * (weights[$1.key]?.mean ?? 0) }
    }

    /// How little is known about this look (or about the difference between two).
    func uncertainty(_ vector: TasteFeatures.Vector) -> Double {
        vector.reduce(0) { sum, entry in
            sum + entry.value * entry.value * (weights[entry.key]?.variance ?? TasteFeatures.priorVariance(entry.key))
        }
    }

    static func bonus(utility: Double) -> Double {
        max(-maximumBonus, min(maximumBonus, utility / baseScale))
    }

    /// A piece's own score on the scale of the whole look it is in (see `lookScore`).
    static func lookShare(itemScore: Double, pieces: Int) -> Double {
        0.6 * itemScore / Double(max(pieces, 1))
    }

    // MARK: - Examples

    struct Example: Sendable {
        /// Index of the decision that revealed this, for training on the past only.
        let order: Int
        let date: Date
        let features: TasteFeatures.Vector
        /// What the existing recommender already says, in logits.
        let offset: Double
        let liked: Bool
        let weight: Double
    }

    /// `decisions` in order, of one profile.
    static func examples(_ decisions: [LookDecision], options: TasteFeatures.Options) -> [Example] {
        typealias Rejected = (features: TasteFeatures.Vector, key: String)
        var examples: [Example] = []
        var setAside: [String: [Rejected]] = [:]
        var seenVerdicts: Set<String> = []
        let undoneWears = undoneWears(decisions)

        for (order, decision) in decisions.enumerated() {
            let garments = Dictionary(decision.garments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            func features(_ look: [String: UUID]) -> TasteFeatures.Vector {
                TasteFeatures.vector(look, garments: garments, context: decision.context,
                                     isEvening: decision.lookTime == "evening", options: options)
            }
            func add(_ vector: TasteFeatures.Vector, offset: Double = 0, liked: Bool = true, weight: Double) {
                guard !vector.isEmpty else { return }
                examples.append(Example(order: order, date: decision.date, features: vector,
                                        offset: offset, liked: liked, weight: weight))
            }
            func prefer(_ better: [String: UUID], over worse: [String: UUID], weight: Double) {
                // No offset: the look on screen had the higher score by construction.
                add(TasteFeatures.difference(features(better), features(worse)), weight: weight)
            }
            func verdict(liked: Bool, weight: Double) {
                guard let score = decision.lookScore,
                      seenVerdicts.insert("\(decision.lookSlotKey)|\(decision.lookKey)|\(liked)").inserted else { return }
                var vector = features(decision.look)
                vector[decision.source == .styleSwipe ? "bias:swipe" : "bias:daily"] = 1
                add(vector, offset: baseScale * (score - 0.5), liked: liked, weight: weight)
            }

            switch decision.kind {
            case .userSwap:
                guard let result = decision.result else { continue }
                prefer(result, over: decision.look, weight: 0.7)
                if let picked = decision.pickedFromOffered,
                   let slot = result.first(where: { $0.value == picked })?.key {
                    let others = decision.offered.filter { $0 != picked && garments[$0] != nil }
                    for other in others {
                        var alternative = result
                        alternative[slot] = other
                        let offset = [picked, other].compactMap { garments[$0]?.score }
                        add(TasteFeatures.difference(features(result), features(alternative)),
                            offset: offset.count == 2
                                ? baseScale * lookShare(itemScore: offset[0] - offset[1], pieces: result.count) : 0,
                            weight: 1 / Double(others.count))
                    }
                }
            case .corrected, .compared:
                if let result = decision.result { prefer(result, over: decision.look, weight: 1) }
            case .choseLook:
                if let result = decision.result { prefer(result, over: decision.look, weight: 0.8) }
            case .acceptedAdvice:
                if let result = decision.result { prefer(result, over: decision.look, weight: 0.5) }
            case .refreshed, .refreshedDifferent:
                // Only "not today": it counts against what the user then went on to wear.
                setAside[decision.lookSlotKey, default: []].append((features(decision.look), decision.lookKey))
                verdict(liked: false, weight: 0.15)
            case .loved: verdict(liked: true, weight: 1)
            case .disliked: verdict(liked: false, weight: 1)
            case .swipeLiked: verdict(liked: true, weight: 0.5)
            case .swipeDisliked: verdict(liked: false, weight: 0.5)
            case .worn:
                guard !undoneWears.contains(order) else { continue }
                verdict(liked: true, weight: 0.7)
                let worn = features(decision.look)
                for rejected in setAside.removeValue(forKey: decision.lookSlotKey) ?? [] where rejected.key != decision.lookKey {
                    add(TasteFeatures.difference(worn, rejected.features), weight: 0.5)
                }
            // The app chose what came instead, or nothing was said about taste.
            case .appSwap, .refreshedSimilar, .removed, .moved, .notWorn, .wearCleared,
                 .tooWarm, .tooCold, .justRight, .tooFormal, .tooCasual: continue
            }
        }
        return examples
    }

    /// Wears that were later taken back or corrected.
    private static func undoneWears(_ decisions: [LookDecision]) -> Set<Int> {
        var lastWear: [String: Int] = [:]
        var undone: Set<Int> = []
        for (order, decision) in decisions.enumerated() {
            switch decision.kind {
            case .worn: lastWear[decision.lookSlotKey] = order
            case .wearCleared, .corrected:
                if let wear = lastWear.removeValue(forKey: decision.lookSlotKey) { undone.insert(wear) }
            default: continue
            }
        }
        return undone
    }

    // MARK: - Training

    /// Examples with numbered features, encoded once and fitted many times.
    struct TrainingSet: Sendable {
        fileprivate struct Row: Sendable {
            let order: Int
            let columns: [Int]
            let values: [Double]
            let offset: Double
            let target: Double
            let weight: Double
        }
        fileprivate let names: [String]
        fileprivate let rows: [Row]
        var count: Int { rows.count }

        /// Tastes change: a choice counts half after six months.
        static let halfLife = 180.0 * 86_400
        static let maximumExamples = 1_200

        init(_ examples: [Example]) {
            let examples = examples.suffix(Self.maximumExamples)
            let newest = examples.map(\.date).max() ?? Date()
            var index: [String: Int] = [:]
            var names: [String] = []
            rows = examples.map { example in
                let features = example.features.sorted { $0.key < $1.key }
                return Row(
                    order: example.order,
                    columns: features.map { feature in
                        if let known = index[feature.key] { return known }
                        index[feature.key] = names.count
                        names.append(feature.key)
                        return names.count - 1
                    },
                    values: features.map(\.value),
                    offset: example.offset,
                    target: example.liked ? 1 : 0,
                    weight: example.weight * pow(0.5, max(0, newest.timeIntervalSince(example.date)) / Self.halfLife)
                )
            }
            self.names = names
        }
    }

    /// - Parameter before: train only on decisions made before this one.
    static func train(_ set: TrainingSet, options: TasteFeatures.Options, before: Int = .max, epochs: Int = 40) -> TasteModel {
        let rows = set.rows.filter { $0.order < before }
        var model = TasteModel(neighbors: options.neighbors, muted: options.muted, exampleCount: rows.count)
        guard !rows.isEmpty else { return model }

        let size = set.names.count
        var support = [Int](repeating: 0, count: size)
        for row in rows { for column in row.columns { support[column] += 1 } }
        let precision = set.names.map { 1 / TasteFeatures.priorVariance($0) }
        // Each example carries its share of the pull back toward "no opinion".
        let shrink = (0..<size).map { support[$0] > 0 ? precision[$0] / Double(support[$0]) : 0 }

        var mean = [Double](repeating: 0, count: size)
        var squared = [Double](repeating: 1e-6, count: size)
        func probability(_ row: TrainingSet.Row) -> Double {
            var logit = row.offset
            for i in row.columns.indices { logit += mean[row.columns[i]] * row.values[i] }
            return 1 / (1 + exp(-logit))
        }

        // AdaGrad in a fixed shuffled order: the same history always gives the same model.
        var order = Array(rows.indices)
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        for i in stride(from: order.count - 1, to: 0, by: -1) {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            order.swapAt(i, Int((seed >> 33) % UInt64(i + 1)))
        }
        for epoch in 0..<epochs {
            let rate = 0.12 / (1 + 0.1 * Double(epoch))
            for index in order {
                let row = rows[index]
                let error = row.weight * (probability(row) - row.target)
                for i in row.columns.indices {
                    let column = row.columns[i]
                    let gradient = error * row.values[i] + shrink[column] * mean[column]
                    squared[column] += gradient * gradient
                    mean[column] -= rate * gradient / squared[column].squareRoot()
                }
            }
        }

        var information = precision
        for row in rows {
            let p = probability(row)
            for i in row.columns.indices {
                information[row.columns[i]] += row.weight * p * (1 - p) * row.values[i] * row.values[i]
            }
        }
        for column in 0..<size where support[column] > 0 {
            model.weights[set.names[column]] = Weight(mean: mean[column], variance: 1 / information[column], support: support[column])
        }
        return model
    }

    // MARK: - Ranking

    /// Scores many looks in one context. Pieces and pairs repeat across candidate looks,
    /// so each is worked out once. Use from one thread.
    final class Scorer {
        private struct PairKey: Hashable { let first: UUID, second: UUID }

        let model: TasteModel
        private let contexts: [String]
        private let snapshot: (Garment) -> LookDecision.GarmentSnapshot
        private var snapshots: [UUID: LookDecision.GarmentSnapshot] = [:]
        private var pieces: [UUID: Double] = [:]
        private var pairs: [PairKey: Double] = [:]

        init(model: TasteModel, context: LookDecision.Context, isEvening: Bool,
             snapshot: @escaping (Garment) -> LookDecision.GarmentSnapshot) {
            self.model = model
            contexts = TasteFeatures.contexts(context, isEvening: isEvening)
            self.snapshot = snapshot
        }

        private func parts(_ garments: [Garment]) -> [(role: String, garment: LookDecision.GarmentSnapshot)] {
            garments.map { garment in
                let value = snapshots[garment.id] ?? snapshot(garment)
                snapshots[garment.id] = value
                return (TasteFeatures.role(OutfitSlot.from(garment: garment).rawValue), value)
            }
        }

        func utility(_ garments: [Garment]) -> Double {
            let parts = parts(garments)
            var pieceTotal = 0.0, pairTotal = 0.0
            for part in parts { pieceTotal += piece(part) }
            let clothes = TasteFeatures.ordered(parts)
            for i in clothes.indices {
                for j in clothes.indices where j > i {
                    let key = PairKey(first: clothes[i].garment.id, second: clothes[j].garment.id)
                    let value = pairs[key] ?? model.utility(
                        TasteFeatures.pair(clothes[i], clothes[j], contexts: contexts, options: model.options))
                    pairs[key] = value
                    pairTotal += value
                }
            }
            return pieceTotal * TasteFeatures.pieceScale(count: parts.count)
                + pairTotal * TasteFeatures.pairScale(count: clothes.count)
        }

        func pieceUtility(_ garment: Garment) -> Double { parts([garment]).first.map(piece) ?? 0 }

        func bonus(_ garments: [Garment]) -> Double { TasteModel.bonus(utility: utility(garments)) }

        func vector(_ garments: [Garment]) -> TasteFeatures.Vector {
            TasteFeatures.vector(parts(garments), contexts: contexts, options: model.options)
        }

        func uncertainty(_ garments: [Garment]) -> Double { model.uncertainty(vector(garments)) }

        private func piece(_ part: (role: String, garment: LookDecision.GarmentSnapshot)) -> Double {
            if let known = pieces[part.garment.id] { return known }
            let value = model.utility(
                TasteFeatures.piece(part.role, part.garment, contexts: contexts, options: model.options))
            pieces[part.garment.id] = value
            return value
        }
    }
}
