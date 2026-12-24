import Foundation

/// One thing the taste model believes about the user, in words they can check.
struct TasteInsight: Identifiable, Equatable {
    /// Feature name (see `TasteFeatures`).
    let name: String
    let isLiked: Bool
    /// How sure the model is about the direction, 0.5...1.
    let confidence: Double

    var id: String { name }

    static let minimumConfidence = 0.8
    static let minimumSupport = 8

    /// Surest first. Each trait is told once, in its clearest form.
    static func all(from model: TasteModel) -> [TasteInsight] {
        let ranked = model.weights.compactMap { name, weight -> (insight: TasteInsight, strength: Double)? in
            guard weight.support >= minimumSupport, abs(weight.mean) >= 0.05, text(for: name) != nil else { return nil }
            let strength = abs(weight.mean) / weight.variance.squareRoot()
            let confidence = 0.5 * (1 + erf(strength / 2.0.squareRoot()))
            guard confidence >= minimumConfidence else { return nil }
            return (TasteInsight(name: name, isLiked: weight.mean > 0, confidence: confidence), strength)
        }.sorted { ($0.strength, $1.insight.name) > ($1.strength, $0.insight.name) }
        var told: Set<String> = []
        return ranked.compactMap { entry in
            let trait = entry.insight.name.split(separator: ":").last.map(String.init) ?? entry.insight.name
            return told.insert("\(trait)|\(entry.insight.isLiked)").inserted ? entry.insight : nil
        }
    }

    var text: String { Self.text(for: name) ?? name }

    /// nil for things that can't be said simply (a single garment, a formality number).
    static func text(for name: String) -> String? {
        let parts = name.split(separator: ":").map(String.init)
        switch (parts.first, parts.count) {
        case ("a", 2): return trait(parts[1], subject: nil)
        case ("s", 3): return trait(parts[2], subject: roleTitle(parts[1]))
        case ("c", 3): return joined(trait(parts[2], subject: nil), contextTitle(parts[1]))
        case ("p", 3): return pair(roles: parts[1], parts[2])
        case ("q", 4): return joined(pair(roles: parts[2], parts[3]), contextTitle(parts[1]))
        default: return nil
        }
    }

    private static func joined(_ trait: String?, _ context: String?) -> String? {
        guard let trait, let context else { return nil }
        return "\(trait) · \(context)"
    }

    private static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: NSLocalizedString(key, comment: ""), arguments: arguments)
    }

    private static func split(_ text: String) -> (key: String, value: String)? {
        guard let index = text.firstIndex(of: "=") else { return nil }
        return (String(text[..<index]), String(text[text.index(after: index)...]))
    }

    private static func trait(_ text: String, subject: String?) -> String? {
        guard let (key, value) = split(text), let title = valueTitle(key, value) else { return nil }
        return subject.map { format("taste_trait_format", $0, title) } ?? title
    }

    private static func valueTitle(_ key: String, _ value: String) -> String? {
        switch key {
        case "type": return ItemType(rawValue: value)?.title
        case "color": return ColorTag(rawValue: value)?.title
        case "fit": return FitTag(rawValue: value).map { format("taste_trait_format", String(localized: "taste_fit"), $0.title) }
        case "style": return StyleTag(rawValue: value).map { format("taste_trait_format", String(localized: "taste_style"), $0.title) }
        case "pattern": return PatternTag(rawValue: value).map { format("taste_trait_format", String(localized: "taste_pattern"), $0.title) }
        case "sleeve": return SleeveLength(rawValue: value)?.title
        case "brand": return value.capitalized
        default: return nil
        }
    }

    private static func roleTitle(_ role: String) -> String? {
        switch role {
        case "top": return Category.top.title
        case "bottom": return Category.bottom.title
        case "shoes": return Category.shoes.title
        case "outer": return Category.outer.title
        case "accessory": return Category.accessory.title
        case "onePiece": return String(localized: "taste_one_piece")
        default: return nil
        }
    }

    private static func pair(roles: String, _ text: String) -> String? {
        let roles = roles.split(separator: "+").compactMap { roleTitle(String($0)) }
        guard roles.count == 2, let (key, value) = split(text) else { return nil }
        switch key {
        case "fit":
            let fits = value.split(separator: "+").compactMap { FitTag(rawValue: String($0))?.title }
            guard fits.count == 2 else { return nil }
            return "\(format("taste_trait_format", roles[0], fits[0])) + \(format("taste_trait_format", roles[1], fits[1]))"
        case "harmony":
            return format("taste_trait_format", "\(roles[0]) + \(roles[1])", NSLocalizedString("taste_harmony_\(value)", comment: ""))
        default: return nil
        }
    }

    private static func contextTitle(_ text: String) -> String? {
        guard let (key, value) = split(text) else { return nil }
        switch (key, value) {
        case ("occ", _):
            switch CalendarOccasionKind(rawValue: value) {
            case .shabbat: return String(localized: "look_occasion_shabbat")
            case .holiday: return String(localized: "look_occasion_holiday")
            case .formal, .blackTie: return String(localized: "look_occasion_formal")
            case .socialEvening: return String(localized: "look_occasion_evening_out")
            case .work: return String(localized: "look_occasion_work")
            case .sport: return String(localized: "look_occasion_sport")
            case .travel: return String(localized: "look_occasion_travel")
            case .outdoor: return String(localized: "look_occasion_outdoor")
            case .mourning, .socialDay, .some(.none), nil: return nil
            }
        case ("temp", "cold"): return String(localized: "taste_when_cold")
        case ("temp", "mild"): return String(localized: "taste_when_mild")
        case ("temp", "warm"): return String(localized: "taste_when_warm")
        case ("time", _): return String(localized: "taste_when_evening")
        case ("day", _): return String(localized: "taste_when_weekend")
        default: return nil
        }
    }
}
