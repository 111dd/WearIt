import Foundation

/// The user's stylist: a character with its own rules, tuned by the user. Characters are
/// ways of dressing, not real people. See `design-docs/Stylist-Research-2026-12-24.md`.
struct Stylist: Codable, Hashable, Sendable {
    enum Character: String, Codable, CaseIterable, Identifiable, Sendable {
        case classic, minimalist, tailored, street, colorful, romantic, easygoing, vintage
        var id: String { rawValue }
    }

    /// How far the stylist may go beyond the expected.
    enum Daring: String, Codable, CaseIterable, Identifiable, Sendable {
        case safe, balanced, bold
        var id: String { rawValue }
    }

    enum Fit: String, Codable, CaseIterable, Identifiable, Sendable {
        case fitted, regular, loose
        var id: String { rawValue }
    }

    var character: Character
    /// "Classic with a touch of street."
    var accent: Character?
    var daring: Daring = .balanced
    /// nil: the stylist decides.
    var fit: Fit?
    var avoidColors: [ColorTag] = []
    var avoidTypes: [ItemType] = []

    init(character: Character) { self.character = character }

    private enum CodingKeys: String, CodingKey { case character, accent, daring, fit, avoidColors, avoidTypes }

    /// The profile syncs between app versions: a value this version doesn't know is skipped.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func raw(_ key: CodingKeys) -> String? { try? values.decodeIfPresent(String.self, forKey: key) }
        func list(_ key: CodingKeys) -> [String] { (try? values.decodeIfPresent([String].self, forKey: key)) ?? [] }
        character = raw(.character).flatMap(Character.init(rawValue:)) ?? .classic
        accent = raw(.accent).flatMap(Character.init(rawValue:))
        daring = raw(.daring).flatMap(Daring.init(rawValue:)) ?? .balanced
        fit = raw(.fit).flatMap(Fit.init(rawValue:))
        avoidColors = list(.avoidColors).compactMap(ColorTag.init(rawValue:))
        avoidTypes = list(.avoidTypes).compactMap(ItemType.init(rawValue:))
    }
}

extension UserProfile {
    /// nil until the user picks one; looks are then ranked as before.
    var stylist: Stylist? {
        get { stylistRaw.flatMap { try? JSONDecoder().decode(Stylist.self, from: Data($0.utf8)) } }
        set {
            stylistRaw = newValue.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        }
    }
}

extension Stylist.Character {
    var title: String { NSLocalizedString("stylist_\(rawValue)_title", comment: "") }
    var detail: String { NSLocalizedString("stylist_\(rawValue)_detail", comment: "") }

    var icon: String {
        switch self {
        case .classic: return "checkmark.seal"
        case .minimalist: return "circle"
        case .tailored: return "scissors"
        case .street: return "building.2"
        case .colorful: return "paintpalette"
        case .romantic: return "leaf"
        case .easygoing: return "sun.max"
        case .vintage: return "clock.arrow.circlepath"
        }
    }
}

extension Stylist.Daring {
    var title: String { NSLocalizedString("stylist_daring_\(rawValue)", comment: "") }
}

extension Stylist.Fit {
    var title: String { NSLocalizedString("stylist_fit_\(rawValue)", comment: "") }
}
