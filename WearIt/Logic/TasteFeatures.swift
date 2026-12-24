import Foundation

/// Describes a look to the taste model as named numbers: what each piece is, what each
/// piece is *in this context* (work, a cold day, an evening), and how two pieces go
/// together. Built from `LookDecision` values only, so training and ranking see the
/// same thing. Warmth and comfort are left out: they are learned elsewhere, and a look
/// that was too hot is not a look the user finds ugly.
///
/// Names: `a:fit=relaxed`, `s:bottom:fit=relaxed`, `c:occ=work:fit=relaxed`,
/// `p:top+bottom:fit=slim+relaxed`, `q:occ=work:top+bottom:fit=slim+relaxed`, `i:<garment>`.
enum TasteFeatures {
    typealias Snapshot = LookDecision.GarmentSnapshot
    typealias Vector = [String: Double]

    struct Neighbor: Codable, Equatable, Sendable {
        let id: UUID
        /// How alike the photos look, 0...1.
        let weight: Double
    }

    /// Everything about the reader that isn't the look: photo look-alikes, and traits the
    /// user said are not true about them.
    struct Options: Equatable, Sendable {
        var neighbors: [UUID: [Neighbor]] = [:]
        var muted: Set<String> = []
    }

    private static let roleOrder = ["outer", "top", "onePiece", "bottom", "shoes", "accessory"]

    static func role(_ slot: String) -> String { slot.hasPrefix("accessory") ? "accessory" : slot }

    /// Prior spread of each family. Specific statements start closer to "no opinion"
    /// than general ones, so a habit at work needs more proof than a favorite color.
    static func priorVariance(_ name: String) -> Double {
        switch name.prefix(2) {
        case "a:": return 0.20
        case "s:": return 0.12
        case "c:": return 0.08
        case "p:": return 0.10
        case "q:": return 0.06
        case "i:": return 0.15
        default: return 4 // bias
        }
    }

    // MARK: Whole look

    static func vector(
        _ look: [String: UUID],
        garments: [UUID: Snapshot],
        context: LookDecision.Context,
        isEvening: Bool,
        options: Options = Options()
    ) -> Vector {
        let pieces = look.compactMap { slot, id in garments[id].map { (role: role(slot), garment: $0) } }
        return vector(pieces, contexts: contexts(context, isEvening: isEvening), options: options)
    }

    static func vector(_ pieces: [(role: String, garment: Snapshot)], contexts: [String], options: Options) -> Vector {
        guard !pieces.isEmpty else { return [:] }
        var result: Vector = [:]
        let scale = pieceScale(count: pieces.count)
        for piece in pieces {
            for (name, value) in self.piece(piece.role, piece.garment, contexts: contexts, options: options) {
                result[name, default: 0] += value * scale
            }
        }
        let clothes = ordered(pieces)
        let pairScale = pairScale(count: clothes.count)
        for i in clothes.indices {
            for j in clothes.indices where j > i {
                for (name, value) in pair(clothes[i], clothes[j], contexts: contexts, options: options) {
                    result[name, default: 0] += value * pairScale
                }
            }
        }
        return result
    }

    /// A three-piece look counts each piece once; more pieces don't make a look better.
    static func pieceScale(count: Int) -> Double { 3 / Double(max(count, 1)) }

    static func pairScale(count: Int) -> Double { count < 2 ? 0 : 6 / Double(count * (count - 1)) }

    /// Clothes from outside in; accessories don't form pairs.
    static func ordered(_ pieces: [(role: String, garment: Snapshot)]) -> [(role: String, garment: Snapshot)] {
        pieces.filter { $0.role != "accessory" }.sorted {
            (roleOrder.firstIndex(of: $0.role) ?? 9, $0.garment.id.uuidString)
                < (roleOrder.firstIndex(of: $1.role) ?? 9, $1.garment.id.uuidString)
        }
    }

    static func difference(_ a: Vector, _ b: Vector) -> Vector {
        a.merging(b.mapValues { -$0 }, uniquingKeysWith: +).filter { abs($0.value) > 1e-9 }
    }

    // MARK: Parts

    static func contexts(_ context: LookDecision.Context, isEvening: Bool) -> [String] {
        var result: [String] = []
        let occasion = context.habitOccasion != "none" ? context.habitOccasion : context.occasion
        if occasion != "none" { result.append("occ=\(occasion)") }
        if let temperature = context.temperatureC {
            result.append(temperature < 13 ? "temp=cold" : temperature < 22 ? "temp=mild" : "temp=warm")
        }
        if isEvening { result.append("time=evening") }
        if context.isWeekend { result.append("day=weekend") }
        return result
    }

    static func piece(_ role: String, _ garment: Snapshot, contexts: [String], options: Options) -> Vector {
        var result: Vector = [:]
        func add(_ name: String, _ value: Double) {
            guard !isMuted(name, options.muted) else { return }
            result[name, default: 0] += value
        }
        for (attribute, value) in attributes(garment) {
            add("a:\(attribute)", value)
            add("s:\(role):\(attribute)", value)
            guard isContextual(attribute) else { continue }
            for context in contexts { add("c:\(context):\(attribute)", value) }
        }
        // The piece itself, and a share of what was learned about its look-alikes.
        add("i:\(garment.id.uuidString)", 1)
        for neighbor in options.neighbors[garment.id] ?? [] where neighbor.id != garment.id {
            add("i:\(neighbor.id.uuidString)", neighbor.weight)
        }
        return result
    }

    static func pair(
        _ first: (role: String, garment: Snapshot),
        _ second: (role: String, garment: Snapshot),
        contexts: [String],
        options: Options
    ) -> Vector {
        var names: [(name: String, value: Double, contextual: Bool)] = []
        let a = first.garment, b = second.garment
        if let x = a.fit, let y = b.fit { names.append(("fit=\(x)+\(y)", 1, true)) }
        if let harmony = harmony(a, b) { names.append(("harmony=\(harmony)", 1, true)) }
        let styles = a.styles.prefix(2).flatMap { x in b.styles.prefix(2).map { "style=\(x)+\($0)" } }
        for style in styles { names.append((style, 1 / Double(styles.count).squareRoot(), false)) }
        if isPatterned(a) && isPatterned(b) { names.append(("patterns=both", 1, false)) }
        if abs(a.formality - b.formality) >= 2 { names.append(("formality=apart", 1, false)) }

        var result: Vector = [:]
        let roles = "\(first.role)+\(second.role)"
        for item in names {
            let name = "p:\(roles):\(item.name)"
            // Not true in general means not true at work either.
            guard !options.muted.contains(name) else { continue }
            result[name] = item.value
            guard item.contextual else { continue }
            for context in contexts {
                let contextual = "q:\(context):\(roles):\(item.name)"
                if !options.muted.contains(contextual) { result[contextual] = item.value }
            }
        }
        return result
    }

    private static func attributes(_ garment: Snapshot) -> [(String, Double)] {
        var result: [(String, Double)] = [("type=\(garment.itemType ?? garment.category)", 1)]
        if let color = garment.colors.first { result.append(("color=\(color)", 1)) }
        if let pattern = garment.pattern { result.append(("pattern=\(pattern)", 1)) }
        if let fit = garment.fit { result.append(("fit=\(fit)", 1)) }
        if let sleeve = garment.sleeve { result.append(("sleeve=\(sleeve)", 1)) }
        if let brand = garment.brand { result.append(("brand=\(brand)", 1)) }
        result.append(("formality=\(garment.formality)", 1))
        for style in garment.styles { result.append(("style=\(style)", 1 / Double(garment.styles.count).squareRoot())) }
        for material in garment.materials {
            result.append(("material=\(material)", 1 / Double(garment.materials.count).squareRoot()))
        }
        return result
    }

    private static func isContextual(_ attribute: String) -> Bool {
        ["type=", "color=", "fit=", "style=", "pattern="].contains { attribute.hasPrefix($0) }
    }

    private static func isPatterned(_ garment: Snapshot) -> Bool {
        garment.pattern.map { $0 != PatternTag.solid.rawValue } ?? false
    }

    private static func harmony(_ a: Snapshot, _ b: Snapshot) -> String? {
        guard let x = a.colors.first.flatMap(ColorTag.init(rawValue:)).map(ColorHarmony.info),
              let y = b.colors.first.flatMap(ColorTag.init(rawValue:)).map(ColorHarmony.info) else { return nil }
        if x.isNeutral && y.isNeutral { return abs(x.lightness - y.lightness) > 45 ? "neutralContrast" : "neutral" }
        if x.isNeutral || y.isNeutral { return "pop" }
        guard let h1 = x.hue, let h2 = y.hue else { return "bold" }
        let distance = ColorHarmony.hueDistance(h1, h2)
        return distance <= 45 ? "tonal" : distance >= 150 ? "opposite" : "bold"
    }

    /// "Not true: I don't prefer black" also silences black tops and black at work.
    private static func isMuted(_ name: String, _ muted: Set<String>) -> Bool {
        guard !muted.isEmpty else { return false }
        if muted.contains(name) { return true }
        guard name.hasPrefix("s:") || name.hasPrefix("c:"), let attribute = name.split(separator: ":").last else { return false }
        return muted.contains("a:\(attribute)")
    }
}
