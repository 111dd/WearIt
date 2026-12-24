import Foundation

/// How each stylist judges a look. Opinions, not measurements: they only reorder looks
/// that already suit the weather and the day, and what is learned from the user counts more.
struct StylistRules {
    /// The most a stylist can move a look, in look score.
    static let maximumBonus = 0.10
    /// "I don't wear yellow" is an answer, not an opinion.
    static let avoidPenalty = 0.15

    let stylist: Stylist
    /// `.automatic` and `.all` draw on both departments.
    var department: ShopDepartment = .automatic

    /// What one character likes, every number -1...1.
    struct Taste {
        var styles: [StyleTag: Double]
        var palettes: [LookDNA.Palette: Double]
        var silhouettes: [LookDNA.Silhouette: Double]
        /// -1 neutrals only ... 1 strong colors.
        var color: Double
        /// -1 plain only ... 1 loves a print.
        var pattern: Double
        /// What to point out first when explaining a look.
        var notes: [Note]
    }

    /// One thing a stylist would say about why a look works.
    enum Note: String, CaseIterable {
        case unexpectedShoe, colorSandwich, tonal, statement, layer, balance
    }

    // MARK: - Characters

    /// Built once: a planning pass judges thousands of looks.
    private static let tastes = Dictionary(uniqueKeysWithValues: Stylist.Character.allCases.map { ($0, makeTaste($0)) })
    private static let signaturePieces = Dictionary(uniqueKeysWithValues: ShopDepartment.allCases.map { department in
        (department, Dictionary(uniqueKeysWithValues: Stylist.Character.allCases.map {
            ($0, makeSignatures($0, department: department))
        }))
    })

    static func taste(_ character: Stylist.Character) -> Taste { tastes[character] ?? makeTaste(character) }

    /// The pieces a character reaches for, per department.
    static func signatures(_ character: Stylist.Character, department: ShopDepartment) -> Set<ItemType> {
        signaturePieces[department]?[character] ?? []
    }

    private static func makeTaste(_ character: Stylist.Character) -> Taste {
        switch character {
        case .classic:
            return Taste(styles: [.smart_casual: 1, .business: 0.6, .casual: 0.3, .minimalist: 0.4, .streetwear: -0.6, .sporty: -0.5, .bohemian: -0.3],
                         palettes: [.neutral: 0.7, .neutralPlusPop: 1, .tonal: 0.5, .complementary: -0.2, .bold: -1],
                         silhouettes: [.balanced: 1, .sleek: 0.4, .relaxed: -0.5], color: -0.3, pattern: -0.1,
                         notes: [.colorSandwich, .balance, .layer, .tonal, .statement])
        case .minimalist:
            return Taste(styles: [.minimalist: 1, .smart_casual: 0.5, .casual: 0.2, .bohemian: -0.8, .vintage: -0.2, .streetwear: -0.2],
                         palettes: [.neutral: 1, .tonal: 0.9, .neutralPlusPop: 0.2, .analogous: -0.2, .complementary: -0.7, .bold: -1],
                         silhouettes: [.balanced: 0.7, .relaxed: 0.5, .sleek: 0.5], color: -1, pattern: -1,
                         notes: [.tonal, .balance, .layer, .colorSandwich])
        case .tailored:
            return Taste(styles: [.business: 1, .formal: 0.9, .smart_casual: 0.7, .minimalist: 0.2, .casual: -0.3, .sporty: -0.9, .streetwear: -0.8],
                         palettes: [.tonal: 1, .neutral: 0.8, .neutralPlusPop: 0.6, .complementary: -0.3, .bold: -1],
                         silhouettes: [.sleek: 1, .balanced: 0.7, .relaxed: -0.8], color: -0.4, pattern: -0.2,
                         notes: [.tonal, .layer, .colorSandwich, .balance, .statement])
        case .street:
            return Taste(styles: [.streetwear: 1, .sporty: 0.6, .casual: 0.5, .vintage: 0.3, .business: -0.7, .formal: -0.9],
                         palettes: [.neutralPlusPop: 0.9, .neutral: 0.6, .complementary: 0.4, .bold: 0.2],
                         silhouettes: [.relaxed: 1, .balanced: 0.6, .sleek: -0.8], color: 0.1, pattern: 0.3,
                         notes: [.unexpectedShoe, .layer, .statement, .colorSandwich, .balance])
        case .colorful:
            return Taste(styles: [.bohemian: 0.3, .vintage: 0.3, .streetwear: 0.3, .minimalist: -0.6],
                         palettes: [.complementary: 1, .analogous: 0.8, .tonal: 0.7, .neutralPlusPop: 0.6, .bold: 0.2, .neutral: -1],
                         silhouettes: [.balanced: 0.8, .sleek: 0.2, .relaxed: 0.2], color: 1, pattern: 0.6,
                         notes: [.statement, .colorSandwich, .tonal, .unexpectedShoe, .balance])
        case .romantic:
            return Taste(styles: [.bohemian: 1, .vintage: 0.6, .casual: 0.1, .sporty: -0.8, .streetwear: -0.6, .business: -0.3],
                         palettes: [.tonal: 0.9, .analogous: 0.8, .neutralPlusPop: 0.6, .neutral: 0.2, .bold: -0.6],
                         silhouettes: [.balanced: 1, .relaxed: 0.5, .sleek: -0.2], color: 0.2, pattern: 0.7,
                         notes: [.statement, .tonal, .balance, .layer, .colorSandwich])
        case .easygoing:
            return Taste(styles: [.casual: 1, .sporty: 0.4, .smart_casual: 0.2, .minimalist: 0.2, .business: -0.7, .formal: -1],
                         palettes: [.neutral: 0.7, .neutralPlusPop: 0.8, .tonal: 0.6, .analogous: 0.3, .bold: -0.5],
                         silhouettes: [.relaxed: 0.9, .balanced: 0.9, .sleek: -0.7], color: -0.1, pattern: 0,
                         notes: [.balance, .colorSandwich, .layer, .statement, .tonal])
        case .vintage:
            return Taste(styles: [.vintage: 1, .bohemian: 0.4, .smart_casual: 0.4, .casual: 0.2, .sporty: -0.6, .minimalist: -0.2],
                         palettes: [.analogous: 1, .tonal: 0.8, .neutralPlusPop: 0.6, .complementary: 0.3, .neutral: 0.1, .bold: -0.5],
                         silhouettes: [.balanced: 1, .relaxed: 0.4, .sleek: 0], color: 0.2, pattern: 0.5,
                         notes: [.statement, .colorSandwich, .layer, .balance, .tonal])
        }
    }

    private static func makeSignatures(_ character: Stylist.Character, department: ShopDepartment) -> Set<ItemType> {
        let shared: Set<ItemType>, men: Set<ItemType>, women: Set<ItemType>
        switch character {
        case .classic:
            (shared, men, women) = ([.shirt, .chinos, .loafers, .blazer, .coat, .sweater, .watch], [.polo, .oxfords, .belt], [.blouse, .flats, .skirt, .trousers])
        case .minimalist:
            (shared, men, women) = ([.tshirt, .trousers, .sweater, .coat, .sneakers, .loafers], [.shirt], [.dress, .flats, .tank])
        case .tailored:
            (shared, men, women) = ([.blazer, .trousers, .shirt, .coat, .loafers], [.oxfords, .tie, .watch, .vest], [.heels, .blouse, .skirt, .jumpsuit])
        case .street:
            (shared, men, women) = ([.hoodie, .sneakers, .jeans, .joggers, .cap, .denim_jacket, .puffer, .tshirt, .windbreaker], [], [.leggings, .skirt])
        case .colorful:
            (shared, men, women) = ([.cardigan, .sweater, .scarf, .sneakers, .bag], [.polo, .shirt], [.dress, .skirt, .blouse, .jumpsuit])
        case .romantic:
            (shared, men, women) = ([.cardigan, .scarf, .boots, .jewelry], [.shirt, .chinos, .vest], [.dress, .skirt, .blouse, .flats])
        case .easygoing:
            (shared, men, women) = ([.tshirt, .jeans, .sneakers, .hoodie, .cardigan, .sandals], [.shorts, .polo], [.dress, .leggings])
        case .vintage:
            (shared, men, women) = ([.denim_jacket, .cardigan, .boots, .loafers, .jeans, .hat, .vest], [.shirt, .oxfords], [.dress, .skirt, .blouse])
        }
        switch department {
        case .men: return shared.union(men)
        case .women: return shared.union(women)
        case .automatic, .all: return shared.union(men).union(women)
        }
    }

    // MARK: - Judging

    /// The main character, and a third of the say for the accent.
    private var voices: [(character: Stylist.Character, share: Double)] {
        guard let accent = stylist.accent, accent != stylist.character else { return [(stylist.character, 1)] }
        return [(stylist.character, 0.7), (accent, 0.3)]
    }

    private func blended(_ value: (Stylist.Character) -> Double) -> Double {
        voices.reduce(0) { $0 + $1.share * value($1.character) }
    }

    /// How much one piece is this stylist's kind of piece, about -1...1.
    func pieceScore(_ garment: Garment) -> Double {
        blended { Self.pieceScore(garment, character: $0, department: department) }
    }

    static func pieceScore(_ garment: Garment, character: Stylist.Character, department: ShopDepartment) -> Double {
        let taste = taste(character)
        let tags = garment.styleTags ?? []
        let style = tags.isEmpty ? 0 : tags.reduce(0) { $0 + (taste.styles[$1] ?? 0) } / Double(tags.count)
        let signature = garment.itemType.map { signatures(character, department: department).contains($0) ? 1.0 : 0 } ?? 0
        var color = 0.0
        if let tag = garment.safeColorTags.first {
            let info = ColorHarmony.info(tag)
            let strength = info.isNeutral ? 0 : min(1, info.chroma / 50)
            color = taste.color * (2 * strength - 1)
        }
        let pattern = Self.isPatterned(garment) ? taste.pattern : 0
        return 0.45 * style + 0.25 * signature + 0.2 * color + 0.1 * pattern
    }

    /// The whole look, about -1...1.
    func lookScore(_ garments: [Garment]) -> Double {
        guard !garments.isEmpty else { return 0 }
        let dna = LookDNA(garments: garments)
        let pieces = garments.reduce(0) { $0 + pieceScore($1) } / Double(garments.count)
        let palette = blended { Self.taste($0).palettes[dna.scheme] ?? 0 }
        let shape = fitScore(garments)
            ?? dna.silhouette.map { silhouette in blended { Self.taste($0).silhouettes[silhouette] ?? 0 } } ?? 0
        return 0.45 * pieces + 0.25 * palette + 0.18 * shape + 0.12 * daringScore(garments, dna: dna)
    }

    /// What to add to a look's score. The day outranks the stylist: little say at a formal
    /// event or a workout, none in mourning.
    func bonus(_ garments: [Garment], occasion: CalendarOccasionKind, learned: Bool, locked: UUID? = nil) -> Double {
        let say: Double
        switch occasion {
        case .mourning: say = 0
        case .formal, .blackTie, .sport: say = 0.4
        default: say = 1
        }
        let opinion = max(-1, min(1, 1.6 * lookScore(garments))) * Self.maximumBonus * say * (learned ? 0.7 : 1)
        let avoided = garments.filter { $0.id != locked && avoids($0) }.count
        return opinion - Self.avoidPenalty * Double(avoided)
    }

    func avoids(_ garment: Garment) -> Bool {
        avoids(color: garment.safeColorTags.first, type: garment.itemType)
    }

    func avoids(color: ColorTag?, type: ItemType?) -> Bool {
        color.map(stylist.avoidColors.contains) == true || type.map(stylist.avoidTypes.contains) == true
    }

    /// nil when the user left the fit to the stylist, or nothing is tagged.
    private func fitScore(_ garments: [Garment]) -> Double? {
        guard let wanted = stylist.fit else { return nil }
        let fits = garments.filter { $0.category == .top || $0.category == .bottom }.compactMap(\.fitTag)
        guard !fits.isEmpty else { return nil }
        func position(_ fit: FitTag) -> Double {
            switch fit {
            case .skinny: return -1.3
            case .slim: return -1
            case .regular: return 0
            case .relaxed: return 1
            case .oversized: return 1.3
            }
        }
        let target: Double = wanted == .fitted ? -1 : wanted == .loose ? 1 : 0
        return fits.reduce(0) { $0 + 1 - abs(position($1) - target) } / Double(fits.count)
    }

    private func daringScore(_ garments: [Garment], dna: LookDNA) -> Double {
        // One surprise is style; two compete.
        let surprises = (Self.hasUnexpectedShoe(garments) ? 1 : 0) + dna.patternLoad
            + (dna.scheme == .complementary || dna.scheme == .bold ? 1 : 0)
        switch stylist.daring {
        case .safe: return surprises == 0 ? 0.5 : -0.5 * Double(min(2, surprises))
        case .balanced: return surprises <= 1 ? 0.3 : -0.4
        case .bold: return surprises == 0 ? -0.6 : surprises == 1 ? 1 : 0.4
        }
    }

    // MARK: - Explaining

    /// The first thing this stylist would point out, if there is something to point out.
    func note(for garments: [Garment]) -> Note? {
        let present = Set(Note.allCases.filter { Self.applies($0, to: garments) })
        return Self.taste(stylist.character).notes.first(where: present.contains)
    }

    /// What a change added to a look, in the stylist's order of priorities.
    static func note(for look: [Garment], changedFrom before: [Garment], character: Stylist.Character?) -> Note? {
        (character.map { taste($0).notes } ?? Note.allCases).first { applies($0, to: look) && !applies($0, to: before) }
    }

    static func applies(_ note: Note, to garments: [Garment]) -> Bool {
        let dna = LookDNA(garments: garments)
        func color(_ category: Category) -> ColorTag? {
            garments.first { $0.category == category }?.safeColorTags.first
        }
        switch note {
        case .unexpectedShoe: return hasUnexpectedShoe(garments)
        case .colorSandwich:
            guard let top = color(.top), let bottom = color(.bottom), let shoes = color(.shoes) else { return false }
            return top == shoes && top != bottom && top != .multicolor
        case .tonal: return dna.scheme == .tonal
        case .statement: return dna.scheme == .neutralPlusPop && dna.patternLoad <= 1
        case .layer: return garments.contains { $0.category == .outer || $0.itemType == .cardigan || $0.itemType == .vest }
        case .balance: return dna.silhouette == .balanced
            && garments.contains { $0.fitTag == .relaxed || $0.fitTag == .oversized }
        }
    }

    /// Sneakers under tailoring, or boots and sneakers with a dress or a skirt.
    static func hasUnexpectedShoe(_ garments: [Garment]) -> Bool {
        guard let shoe = garments.first(where: { $0.category == .shoes })?.itemType else { return false }
        let types = Set(garments.compactMap(\.itemType))
        let dressy = !types.isDisjoint(with: [.blazer, .trousers])
        let airy = !types.isDisjoint(with: [.dress, .skirt])
        return (shoe == .sneakers && (dressy || airy)) || (shoe == .boots && airy)
    }

    private static func isPatterned(_ garment: Garment) -> Bool {
        garment.patternTag.map { $0 != .solid } ?? (garment.safeColorTags.first == .multicolor)
    }

    // MARK: - Shopping

    /// Style tags to look for in stores, 0...1.
    var shoppingStyles: [StyleTag: Double] {
        var result: [StyleTag: Double] = [:]
        for tag in StyleTag.allCases {
            let value = blended { Self.taste($0).styles[tag] ?? 0 }
            if value > 0 { result[tag] = value }
        }
        return result
    }

    // MARK: - Matchmaking

    /// The character closest to what the user already owns and wears. nil without enough to go on.
    static func closest(to garments: [Garment], department: ShopDepartment) -> Stylist.Character? {
        let known = garments.filter { !$0.isBlocked && !($0.styleTags ?? []).isEmpty }
        guard known.count >= 8 else { return nil }
        func total(_ character: Stylist.Character) -> Double {
            known.reduce(0) { sum, garment in
                sum + Double(1 + min(10, garment.timesWorn)) * pieceScore(garment, character: character, department: department)
            }
        }
        return Stylist.Character.allCases.map { ($0, total($0)) }.max { $0.1 < $1.1 }?.0
    }
}
