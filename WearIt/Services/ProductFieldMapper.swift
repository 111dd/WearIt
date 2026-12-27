import Foundation

/// Single source of truth for mapping free-text product metadata into WearIt taxonomy.
/// Used by barcode API, HTML scrape, Digimarc/DPID resolvers, and on-device AutoFill.
enum ProductFieldMapper {

    // MARK: - Category

    static func mapCategory(path: String, title: String?) -> Category? {
        let haystack = normalize("\(path) \(title ?? "")")
        guard !haystack.isEmpty else { return nil }
        if let title, onePieceType(in: title) != nil { return .top }

        // Scored phrases — longer / more specific wins within each bucket.
        let shoesScore = score(haystack, [
            "footwear", "sneaker", "loafer", "sandal", "boot", "heel", "shoe",
            "נעליים", "נעלי", "כפכפי", "כפכפים", "סניקרס", "מגפיים", "מגפי", "מגפוני", "סנדלים", "סנדלי", "לואפר", "מוקסין", "בלרינ"
        ])
        let outerScore = score(haystack, [
            "outerwear", "raincoat", "windbreaker", "puffer", "parka", "blazer", "jacket", "coat",
            "מעיל", "גקט", "ג'קט", "ז'קט", "בלייזר", "טרנץ", "פרקה"
        ])
        let topScore = max(onePieceType(inNormalized: haystack) == nil ? 0 : 9, score(haystack, [
            "t-shirt", "tshirt", "tshirts", "knit shirt", "crew neck", "short sleeve", "long sleeve",
            "blouse", "cardigan", "sweater", "hoodie", "polo", "tank", "shirt", "shirts", "top", "tee", "vest",
            "טי שרט", "טי-שרט", "טי שירט", "טי-שירט", "טישרט", "טישירט", "חולצה", "חולצת", "חולצות", "גופיה", "גופייה", "גופיית", "קפוצון", "קפוצ'ון", "סווטשירט", "סוויטשירט", "סוודר", "פולו", "קרדיגן"
        ]), bareTopName(haystack) ? 4 : 0)
        let bottomScore: Int = {
            let phrases = [
                "sweatpant", "legging", "trouser", "jogger", "chino", "skirt", "jean", "jeans", "pant", "pants", "bottom", "shorts",
                "מכנסיים", "מכנסי", "מכנס", "ג'ינס", "גינס", "ג'וגר", "ברמודה", "שורט", "חצאית", "טייץ", "טרנינג"
            ]
            if standaloneShorts(haystack) {
                return max(score(haystack, phrases), 8)
            }
            return score(haystack, phrases)
        }()
        // Match a jewelry ring as a word, never the substring in "spring" apparel.
        let isRing = mentionsRing(haystack)
        let accessoryScore = max(isRing ? 4 : 0, score(haystack, [
            "sunglass", "jewellery", "jewelry", "necklace", "bracelet", "earring", "pendant", "accessor", "scarf", "watch", "belt", "bag", "hat", "cap", "tie",
            "משקפיים", "צעיף", "חגורה", "תיק", "כובע", "שעון", "תכשיט", "שרשרת", "צמיד", "עגיל", "טבעת", "עניבה"
        ]))

        // Fixed priority when scores tie across buckets.
        struct Candidate { let category: Category; let score: Int; let priority: Int }
        let candidates: [Candidate] = [
            .init(category: .shoes, score: shoesScore, priority: 0),
            .init(category: .outer, score: outerScore, priority: 1),
            .init(category: .top, score: topScore, priority: 2),
            .init(category: .bottom, score: bottomScore, priority: 3),
            .init(category: .accessory, score: accessoryScore, priority: 4)
        ]
        .filter { $0.score > 0 }
        .sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.priority < $1.priority
        }

        if let best = candidates.first, best.score >= 3 {
            return best.category
        }

        // Weak apparel signal only — still better than guessing bottoms from "short".
        if containsBytes(haystack, "clothing") || path.localizedCaseInsensitiveContains("Apparel") {
            return .top
        }
        return nil
    }

    // MARK: - Item type

    private static let itemTypeKeywords: [(ItemType, [String])] = [
        (.tshirt, ["t-shirt", "tshirt", "tshirts", "crew neck", "tee ", " tee", "טי שרט", "טי-שרט", "טי שירט", "טי-שירט", "חולצת טי", "טישרט", "טישירט"]),
        (.polo, ["polo", "פולו"]),
        (.shirt, ["dress shirt", "button-down", "button down", "oxford shirt", "poplin shirt", "linen shirt", "knit shirt", "חולצה מכופתרת", "מכופתרת", "shirts"]),
        (.blouse, ["blouse"]),
        (.tank, ["tank", "sleeveless", "גופיה", "גופייה", "גופיית", "סטרפלס"]),
        (.hoodie, ["hoodie", "hooded", "קפוצון", "קפוצ'ון"]),
        (.cardigan, ["cardigan", "קרדיגן"]),
        (.sweater, ["sweater", "sweatshirt", "jumper", "pullover", "סוודר", "סריג", "סווטשירט", "סוויטשירט", "סווטשרט", "פוטר"]),
        (.vest, ["vest", "וסט"]),
        (.jeans, ["jean", "jeans", "denim pant", "ג'ינס", "גינס"]),
        (.chinos, ["chino", "chinno", "צ'ינו"]),
        (.trousers, ["trouser", "slack", "מכנסיים ארוכים"]),
        (.shorts, ["shorts", "short pant", "short trouser", "chino short", "jean short", "bermuda", "boardshort", "מכנסיים קצרים", "מכנס קצר", "שורטס", "שורט", "ברמודה"]),
        (.skirt, ["skirt", "חצאית"]),
        (.leggings, ["legging", "טייץ"]),
        (.joggers, ["jogger", "ג'וגר"]),
        (.sweatpants, ["sweatpant", "sweat pant", "טרנינג", "מכנסי פוטר"]),
        (.sneakers, ["sneaker", "trainer", "running shoe", "סניקרס", "נעלי ספורט", "נעלי ריצה", "נעלי אימון", "נעלי הליכה", "נעלי טניס", "נעלי כדורסל"]),
        (.boots, ["boot", "מגף", "מגפיים", "מגפי", "מגפוני"]),
        (.loafers, ["loafer", "לואפר", "מוקסין"]),
        (.sandals, ["sandal", "סנדל", "כפכפ", "קלוגס", "clog"]),
        (.heels, ["heel", "pump", "עקב", "נעלי עקב", "סטילטו"]),
        (.flats, ["flat", "בלרינ", "נעליים שטוחות", "נעלי בובה"]),
        (.oxfords, ["oxford", "אוקספורד", "נעלי עור אלגנטיות", "נעליים אלגנטיות"]),
        (.slippers, ["slipper", "נעלי בית"]),
        (.denim_jacket, ["denim jacket", "jean jacket", "ג'קט ג'ינס", "ז'קט ג'ינס", "ג'קט דנים"]),
        (.raincoat, ["raincoat", "rain coat", "מעיל גשם"]),
        (.windbreaker, ["windbreaker", "wind breaker", "מעיל רוח"]),
        (.puffer, ["puffer", "down jacket", "פאפר", "מעיל פוך"]),
        (.parka, ["parka", "פרקה"]),
        (.blazer, ["blazer", "בלייזר"]),
        (.jacket, ["jacket", "גקט", "ג'קט", "ז'קט", "בומבר"]),
        (.coat, ["coat", "מעיל"]),
        (.sunglasses, ["sunglass", "משקפי שמש", "משקפי"]),
        (.jewelry, ["jewel", "necklace", "bracelet", "earring", "pendant", "תכשיט", "שרשרת", "צמיד", "עגיל", "טבעת"]),
        (.scarf, ["scarf", "צעיף"]),
        (.belt, ["belt", "חגורה"]),
        (.watch, ["watch", "שעון"]),
        (.bag, ["bag", "backpack", "tote", "תיק"]),
        (.hat, ["hat", "beanie", "כובע"]),
        (.cap, ["cap", "baseball cap", "כובע מצחייה", "כובע מצחיה"]),
        (.tie, ["tie", "necktie", "עניבה"])
    ]

    static func mapItemType(path: String, title: String?, category: Category?) -> ItemType? {
        // The product's own name says what it is; shop paths are broad
        // ("sweatshirts-hoodies" contains "tshirts"). Title first, then everything.
        if let title, !path.isEmpty,
           let fromTitle = mapItemType(path: "", title: title, category: category) {
            return fromTitle
        }
        let haystack = normalize("\(path) \(title ?? "")")
        guard !haystack.isEmpty else { return nil }
        if category == nil || category == .top, let onePiece = onePieceType(inNormalized: haystack) {
            return onePiece
        }
        if category == .accessory, mentionsRing(haystack) { return .jewelry }

        // "מכנסי צ'ינו קצרים" are shorts first.
        if category == .bottom, containsBytes(haystack, "מכנס"), path.isEmpty, containsBytes(haystack, "קצר") { return .shorts }

        var best: (type: ItemType, score: Int)?
        for (type, keywords) in itemTypeKeywords {
            if let category, !category.itemTypes.contains(type), type != .other {
                continue
            }
            let score = score(haystack, keywords)
            if score > 0, best == nil || score > best!.score {
                best = (type, score)
            }
        }

        if let best, best.score >= 3 {
            return best.type
        }

        if category == .bottom, standaloneShorts(haystack) {
            return .shorts
        }
        // Hebrew trousers carry their kind in a separate word: "מכנסי ניילון קצרים".
        if category == .bottom, containsBytes(haystack, "מכנס") {
            return containsBytes(haystack, "קצר") ? .shorts : .trousers
        }
        if category == .top, bareTopName(haystack) {
            if containsBytes(haystack, "סריג") { return .sweater }
            return ["קרופ", "כתף אחת", "קולר", "כתפיות", "סטרפלס", "אימון"].contains { containsBytes(haystack, $0) } ? .tank : .blouse
        }

        // Pants without a more specific type — only when "pant" is present (not bare defaults).
        if category == .bottom || category == nil {
            if score(haystack, ["pant"]) >= 4, score(haystack, ["jean", "chino", "jogger", "sweat"]) == 0 {
                if category == nil || category == .bottom {
                    return .trousers
                }
            }
        }

        // No low-confidence category defaults (.tshirt / .trousers) — leave nil for the user/AI.
        return nil
    }

    /// True for garment shorts, false for "short sleeve" tops.
    static func hasStandaloneShorts(_ haystack: String) -> Bool {
        standaloneShorts(normalize(haystack))
    }

    /// "טופ" and "סריג" name a top only as a word of their own and with no clearer noun around:
    /// a laptop bag, a knit hat and a knit skirt contain them too.
    private static func bareTopName(_ text: String) -> Bool {
        guard containsBytes(text, "טופ") || containsBytes(text, "סריג") else { return false }
        let words = text.split { !$0.isLetter && $0 != "'" }
        return words.contains { $0 == "טופ" || $0 == "סריג" }
            && !["כובע", "צעיף", "תיק", "חצאית", "מכנס", "נעל", "גרב"].contains { containsBytes(text, $0) }
    }

    /// `text` is already normalized.
    private static func standaloneShorts(_ text: String) -> Bool {
        if containsBytes(text, "shorts") { return true }
        guard containsBytes(text, "short") else { return false }
        if containsBytes(text, "short sleeve") || containsBytes(text, "short-sleeve") || containsBytes(text, "shortsleeve") {
            return false
        }
        return score(text, [
            "short pant", "bermuda", "boardshort", "chino short", "jean short"
        ]) >= 3
            || (containsBytes(text, "short") && score(text, ["pant", "bottom", "trouser", "chino", "jean"]) >= 3)
    }

    // MARK: - Colors

    /// Each color's stored name and its name in the app's language, ready for searching.
    private static let knownColorNames: [(ColorTag, [String])] = ColorTag.allCases.map {
        ($0, [$0.rawValue, $0.title].map(normalize).filter { !$0.isEmpty })
    }

    static func mapColors(colorField: String?, title: String?) -> [ColorTag] {
        var tokens: [String] = []
        if let colorField, !colorField.isEmpty {
            tokens += splitColorTokens(colorField)
        }
        // The shop's own color wins; a title like "Black Label" only helps when there is none.
        if let title, !tokens.contains(where: { matchColor($0) != nil }) {
            let parts = title.split(separator: "-").map(String.init)
            if let last = parts.last, last.count <= 24 {
                tokens += splitColorTokens(parts.dropLast().last ?? last)
            }
            // Only append an explicit color token when matchColor would resolve it —
            // avoids flooding with weak title substring hits.
            let text = normalize(title)
            let words = Set(text.split { !$0.isLetter })
            for (tag, names) in knownColorNames
            where names.contains(where: { $0.count <= 3 ? words.contains(Substring($0)) : containsBytes(text, $0) }) {
                tokens.append(tag.rawValue)
            }
        }

        var result: [ColorTag] = []
        for token in tokens {
            if let tag = matchColor(token), !result.contains(tag) {
                result.append(tag)
            }
            if result.count >= 3 { break }
        }
        return result
    }

    private static let colorAliases: [(ColorTag, [String])] = [
        (.black, ["black", "noir", "blac", "שחור"]),
        (.white, ["white", "ivory", "לבן"]),
        (.gray, ["gray", "grey", "charcoal", "heather", "silver", "אפור", "פחם", "כסף", "כסוף", "אנטרציט", "נירוסטה", "גרייג"]),
        (.navy, ["navy", "נייבי", "כחול כהה", "כחול נייבי"]),
        (.lightBlue, ["light blue", "baby blue", "cornflower", "sky blue", "powder blue", "lightblue", "תכלת", "כחול בהיר", "שמיים בהירים"]),
        (.blue, ["blue", "cobalt", "royal", "teal", "turquoise", "petrol", "כחול", "טורקיז", "פטרול"]),
        (.red, ["red", "אדום", "חמרה", "דובדבן"]),
        (.pink, ["pink", "rose", "ורוד", "פוקסיה", "קורל", "בלאש"]),
        (.orange, ["orange", "כתום", "אפרסק", "טרה קוטה"]),
        (.yellow, ["yellow", "gold", "mustard", "צהוב", "זהב", "חרדל", "בננה"]),
        (.green, ["green", "mint", "ירוק", "מנטה", "ליים"]),
        (.olive, ["olive", "khaki", "זית", "חאקי", "קמופלאז"]),
        (.brown, ["brown", "chocolate", "mocha", "camel", "cognac", "havana", "espresso", "חום", "קאמל", "שוקולד", "מוקה", "אספרסו", "קוניאק", "קפה", "אגוז", "ברונזה", "טבק", "קרמל", "דבש"]),
        (.beige, ["beige", "tan", "sand", "stone", "nude", "taupe", "בז", "אבן", "ניוד", "חול", "טאופ", "לאטה", "גוון גוף"]),
        (.cream, ["cream", "off-white", "off white", "alabaster", "שמנת", "אוף ווייט", "אופוויט", "אוף וייט", "שנהב", "קרם", "קרים", "פנינה", "חמאה"]),
        (.burgundy, ["burgundy", "maroon", "wine", "בורדו", "יין", "ארגמן"]),
        (.purple, ["purple", "violet", "lilac", "lavender", "סגול", "לילך", "לבנדר", "שזיף"]),
        (.denim, ["denim", "דנים", "ג'ינס", "אינדיגו"]),
        (.multicolor, ["multi-color", "multicolor", "multi", "מולטי", "צבעוני", "פסים", "משבצות", "משובץ", "מנומר", "נמר", "פרחים", "מודפס"])
    ]

    static func matchColor(_ raw: String) -> ColorTag? {
        let token = normalize(raw)
        guard !token.isEmpty else { return nil }


        var best: (tag: ColorTag, score: Int)?
        // "חול" (sand) sits inside "חולצה" and "red" inside "tailored": short names must stand alone.
        let words = Set(token.split { !$0.isLetter })
        for (tag, aliases) in colorAliases {
            for word in aliases where word.count <= 3 ? words.contains(Substring(word)) : containsBytes(token, word) {
                if best == nil || word.count > best!.score {
                    best = (tag, word.count)
                }
            }
        }
        return best?.tag
    }

    // MARK: - Size

    static func mapSize(_ raw: String?, category: Category?) -> SizeOption? {
        guard let raw, !raw.isEmpty else { return nil }
        let normalized = raw
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")

        let apparel: [(SizeOption, [String])] = [
            (.xs, ["xs", "xsmall", "extrasmall"]),
            (.s, ["s", "small"]),
            (.m, ["m", "medium", "med"]),
            (.l, ["l", "large"]),
            (.xl, ["xl", "xlarge", "extralarge"]),
            (.xxl, ["xxl", "2xl", "xxlarge"])
        ]

        // Factory 54 writes "(S) FR 36" or "(M) US 8": the letter is the size, the number a national
        // size that must not be read as a waist or a shoe size.
        if category != .shoes, raw.hasPrefix("("), let close = raw.firstIndex(of: ")") {
            let letter = raw[raw.index(after: raw.startIndex)..<close].lowercased().replacingOccurrences(of: " ", with: "")
            return apparel.first { $0.1.contains(letter) }?.0
        }

        if category == .bottom {
            let widths: [(SizeOption, [String])] = [
                (.w24, ["w24", "24"]), (.w26, ["w26", "26"]), (.w28, ["w28", "28"]), (.w30, ["w30", "30"]), (.w32, ["w32", "32"]),
                (.w34, ["w34", "34"]), (.w36, ["w36", "36"]), (.w38, ["w38", "38"]), (.w40, ["w40", "40"])
            ]
            // Prefer exact / prefixed matches over bare digit contains.
            for (size, keys) in widths {
                if keys.contains(where: { normalized == $0 || normalized.hasPrefix($0) || normalized.hasSuffix($0) }) {
                    return size
                }
            }
        }

        if category == .shoes {
            let eu: [(SizeOption, String)] = [
                (.eu35, "35"), (.eu36, "36"), (.eu37, "37"), (.eu38, "38"), (.eu39, "39"), (.eu40, "40"), (.eu41, "41"), (.eu42, "42"),
                (.eu43, "43"), (.eu44, "44"), (.eu45, "45"), (.eu46, "46"), (.eu47, "47")
            ]
            for (size, key) in eu {
                if normalized == key || normalized == "eu\(key)" || normalized.hasPrefix("eu\(key)") {
                    return size
                }
            }
        }

        // Exact letter sizes only (avoid "s" inside "xs").
        for (size, keys) in apparel.sorted(by: { $0.1.map(\.count).max()! > $1.1.map(\.count).max()! }) {
            if keys.contains(normalized) { return size }
        }
        return nil
    }

    // MARK: - Style

    /// Explicit retailer style language supplements type defaults (which cannot describe boho/minimal/vintage).
    static func mapStyles(_ raw: String?) -> [StyleTag] {
        guard let raw else { return [] }
        let text = normalize(raw)
        let aliases: [(StyleTag, [String], [String])] = [
            (.casual, ["casual"], ["יומיומי", "קזואל", "קז'ואל"]),
            (.smart_casual, ["smart casual", "smart-casual"], ["קזואל אלגנט", "קז'ואל אלגנט"]),
            (.business, ["business", "officewear"], ["עסקי"]),
            (.formal, ["formal", "black tie"], ["רשמי"]),
            (.sporty, ["sport", "sports", "sporty", "athletic", "activewear"], ["ספורט"]),
            (.streetwear, ["streetwear", "street wear"], ["סטריט", "אופנת רחוב"]),
            (.bohemian, ["bohemian", "boho"], ["בוהמ", "בוהו"]),
            (.minimalist, ["minimalist", "minimalism"], ["מינימליסט"]),
            (.vintage, ["vintage", "retro"], ["וינטג", "רטרו"])
        ]
        return aliases.compactMap { tag, english, hebrew in
            let matched = english.contains { phrase in
                // The word-boundary check is needed only where the phrase occurs at all.
                containsBytes(text, phrase)
                    && text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: phrase) + "\\b", options: .regularExpression) != nil
            } || hebrew.contains { containsBytes(text, $0) }
            return matched ? tag : nil
        }
    }

    // MARK: - Materials

    static func mapMaterials(_ raw: String?) -> [MaterialTag] {
        guard let raw, !raw.isEmpty else { return [] }
        let haystack = normalize(raw)
        // Hebrew shop pages ("92% כותנה, 8% פוליאסטר") and common synonyms.
        let aliases: [MaterialTag: [String]] = [
            .cotton: ["כותנה"], .linen: ["פשתן"], .wool: ["צמר"], .cashmere: ["קשמיר"],
            .silk: ["משי"], .polyester: ["פוליאסטר"], .nylon: ["ניילון", "polyamide", "פוליאמיד"],
            .spandex: ["elastane", "lycra", "אלסטן", "ספנדקס", "לייקרה"], .suede: ["זמש"],
            .fleece: ["פליז"], .velvet: ["קטיפה"], .corduroy: ["קורדרוי"]
        ]
        var result: [MaterialTag] = []
        for tag in MaterialTag.allCases
        where containsBytes(haystack, tag.rawValue) || (aliases[tag] ?? []).contains(where: { containsBytes(haystack, $0) }) {
            if !result.contains(tag) {
                result.append(tag)
            }
        }
        return result
    }

    // MARK: - Description phrases

    /// "Relaxed fit", "גזרה רחבה"… from a product title or description.
    static func mapFit(_ raw: String?) -> FitTag? {
        guard let raw, !raw.isEmpty else { return nil }
        let pairs: [(FitTag, [String])] = [
            (.oversized, ["oversize", "אוברסייז"]),
            (.relaxed, ["relaxed fit", "loose fit", "wide fit", "baggy", "גזרה רחבה", "גזרה רפויה", "גזרה משוחררת"]),
            (.skinny, ["skinny", "סקיני"]),
            (.slim, ["slim fit", "slim-fit", "גזרה צרה", "סלים"]),
            (.regular, ["regular fit", "classic fit", "straight fit", "גזרה רגילה", "גזרה ישרה"])
        ]
        let text = normalize(raw)
        return pairs.first { $0.1.contains(where: { containsBytes(text, $0) }) }?.0
    }

    /// Single words that are reliable in a product's name but not in a sentence about it.
    static func mapFitInTitle(_ raw: String) -> FitTag? {
        if let fit = mapFit(raw) { return fit }
        let words = Set(normalize(raw).split { !$0.isLetter }.map(String.init))
        let pairs: [(FitTag, Set<String>)] = [
            (.oversized, ["oversized"]),
            (.relaxed, ["relaxed", "loose", "wide", "barrel", "רחב", "רחבה", "רחבים", "משוחררת", "רפויה"]),
            (.slim, ["slim", "fitted", "tapered", "צמוד", "צמודה", "צרה"]),
            (.regular, ["straight", "regular", "ישר", "ישרה"])
        ]
        return pairs.first { !$0.1.isDisjoint(with: words) }?.0
    }

    static func mapSleeve(_ raw: String?) -> SleeveLength? {
        guard let raw, !raw.isEmpty else { return nil }
        let text = normalize(raw)
        if ["long sleeve", "long-sleeve", "שרוול ארוך", "שרוולים ארוכים"].contains(where: { containsBytes(text, $0) }) {
            return .long
        }
        if ["short sleeve", "short-sleeve", "שרוול קצר", "שרוולים קצרים"].contains(where: { containsBytes(text, $0) }) {
            return .short
        }
        return nil
    }

    static func mapPattern(_ raw: String?) -> PatternTag? {
        guard let raw, !raw.isEmpty else { return nil }
        let pairs: [(PatternTag, [String])] = [
            (.striped, ["striped", "stripe", "פסים"]),
            (.plaid, ["plaid", "tartan", "flannel check"]),
            (.checkered, ["checked", "checkered", "gingham", "משבצות"]),
            (.floral, ["floral", "flower print", "פרחוני", "פרחים"]),
            (.polkaDot, ["polka dot", "נקודות"]),
            (.camouflage, ["camo", "הסוואה"]),
            (.animalPrint, ["leopard", "zebra", "animal print", "נמר"])
        ]
        let text = normalize(raw)
        return pairs.first { $0.1.contains(where: { containsBytes(text, $0) }) }?.0
    }

    // MARK: - Apparel gate

    /// Rejects non-wardrobe products (candles, food, electronics, etc.) before form fill.
    static func requireApparel(_ product: BarcodeProduct) throws {
        guard isLikelyApparel(
            path: product.categoryPath,
            title: product.title,
            brand: product.brand,
            mappedCategory: product.category
        ) else {
            throw BarcodeLookupError.notApparel
        }
    }

    static func isLikelyApparel(
        path: String?,
        title: String?,
        brand: String? = nil,
        mappedCategory: Category? = nil
    ) -> Bool {
        let haystack = normalize("\(path ?? "") \(title ?? "") \(brand ?? "")")
        guard !haystack.isEmpty else { return false }

        // Explicit non-clothing — deny even if a keyword accidentally scores.
        let denied = [
            "candle", "candles", "wax melt", "incense",
            "perfume", "cologne", "fragrance", "eau de toilette", "eau de parfum",
            "grocery", "food", "snack", "beverage", "soft drink", "energy drink",
            "electronics", "phone case", "charger", "hdmi", "usb-c",
            "toy", "puzzle", "board game", "video game",
            "book", "magazine", "paperback",
            "detergent", "dishwasher", "laundry pod",
            "furniture", "mattress", "home & garden", "home and garden", "household",
            "pet food", "dog treat", "cat litter",
            "vitamin", "supplement", "pharmacy",
            "tool kit", "hardware", "paint can",
            "kitchen", "cookware", "cutlery"
        ]
        if score(haystack, denied) >= 4 { return false }
        // Hebrew common non-apparel
        if containsBytes(haystack, "נר ") || haystack.hasSuffix(" נר") || haystack == "נר"
            || containsBytes(haystack, "נרות") {
            return false
        }

        if mappedCategory != nil { return true }

        // Mapped category may be nil if we only have a retailer breadcrumb — check allow phrases.
        let allowed = [
            "apparel", "clothing", "garment", "fashion", "ready-to-wear",
            "menswear", "womenswear", "activewear", "sportswear", "footwear",
            "lingerie", "underwear", "hosiery", "outerwear",
            "t-shirt", "tshirt", "tshirts", "shirt", "shirts", "hoodie", "sweater", "jacket", "coat",
            "jean", "trouser", "pant", "shorts", "skirt", "dress",
            "sneaker", "boot", "loafer", "sandal", "heel",
            "scarf", "belt", "handbag", "backpack",
            "טי שרט", "טישרט", "חולצה", "מכנסיים", "נעליים", "מעיל", "גקט"
        ]
        if score(haystack, allowed) >= 4 { return true }

        // Re-run taxonomy on the combined text in case path alone lacked signal.
        if mapCategory(path: path ?? "", title: title) != nil { return true }

        return false
    }

    // MARK: - Scoring helpers

    /// "Dress" used as an adjective before another garment ("dress loafers", "dress watch").
    /// Nouns that also follow a real dress ("dress tie waist") are left out on purpose.
    private static let dressQualifierPattern = #"\bdress[\s-]+(?:"# + [
        "shirts?", "pants?", "trousers?", "slacks", "chinos?", "shorts",
        "shoes?", "loafers?", "oxfords?", "derby", "derbies", "brogues?", "sneakers?",
        "sandals?", "heels", "pumps", "flats", "boots?", "socks?", "belts?",
        "watch", "watches", "coats?", "jackets?", "blazers?", "vests?", "code"
    ].joined(separator: "|") + #")\b"#

    /// A dress shirt/shoe is still a shirt/shoe; one-piece silhouettes need
    /// explicit words rather than the substring in "dressing" or "address".
    private static func onePieceType(in raw: String) -> ItemType? {
        onePieceType(inNormalized: normalize(raw))
    }

    private static func onePieceType(inNormalized text: String) -> ItemType? {
        // Each pattern can match only where one of these stems occurs, so most products
        // (and their long shop paths) skip the regular expressions altogether.
        if ["jumpsuit", "playsuit", "romper", "אוברול"].contains(where: { containsBytes(text, $0) }),
           text.range(of: #"\b(?:jumpsuits?|playsuits?|rompers?|אוברול(?:ים)?)\b"#, options: .regularExpression) != nil {
            return .jumpsuit
        }
        guard containsBytes(text, "dress") || containsBytes(text, "שמל") else { return nil }
        let withoutDressQualifiers = text.replacingOccurrences(
            of: dressQualifierPattern, with: "", options: .regularExpression
        )
        if withoutDressQualifiers.range(of: #"\b(?:dress|dresses|sundress|sundresses|שמלה|שמלות|שמלת)\b"#,
            options: .regularExpression) != nil {
            return .dress
        }
        return nil
    }

    /// A jewelry ring as a word, never the substring in "spring" apparel. `text` is normalized.
    private static func mentionsRing(_ text: String) -> Bool {
        containsBytes(text, "ring") && text.range(of: #"\brings?\b"#, options: .regularExpression) != nil
    }

    /// Score = longest matching phrase length. 0 if nothing matches.
    static func bestScore(_ haystack: String, _ phrases: [String]) -> Int {
        score(normalize(haystack), phrases)
    }

    /// `bestScore` for text that is already normalized. Mapping one catalog product scores its
    /// text against a few hundred phrases; normalizing a 2 KB shop path each time made the
    /// catalog take most of a minute to load.
    private static func score(_ text: String, _ phrases: [String]) -> Int {
        var best = 0
        for phrase in phrases {
            let needle = isNormalized(phrase) ? phrase : normalize(phrase)
            guard !needle.isEmpty, containsBytes(text, needle) else { continue }
            best = max(best, needle.count)
        }
        return best
    }

    /// Substring search on the UTF-8 bytes. `String.contains` goes through Foundation and
    /// was most of the mapping time on long shop paths.
    private static func containsBytes(_ text: String, _ needle: String) -> Bool {
        let found = text.utf8.withContiguousStorageIfAvailable { haystack -> Bool? in
            needle.utf8.withContiguousStorageIfAvailable { pattern -> Bool in
                guard let start = haystack.baseAddress, let patternStart = pattern.baseAddress else {
                    return pattern.isEmpty
                }
                return memmem(start, haystack.count, patternStart, pattern.count) != nil
            }
        }
        if let found, let result = found { return result }
        return text.contains(needle)
    }

    /// True when `normalize` would return the phrase unchanged, decided without building a
    /// string: plain ASCII, no capitals, single spaces only inside. Anything else is normalized.
    private static func isNormalized(_ phrase: String) -> Bool {
        var previousWasSpace = true
        for byte in phrase.utf8 {
            if byte == 0x20 {
                if previousWasSpace { return false }
                previousWasSpace = true
            } else {
                // Hebrew letters (0xD7 0x90...0xAA) have no case, so they are already normal.
                let isHebrew = byte == 0xD7 || (0x90...0xAA).contains(byte)
                guard isHebrew || (byte > 0x20 && byte < 0x7F && !(0x41...0x5A).contains(byte)) else { return false }
                previousWasSpace = false
            }
        }
        return !previousWasSpace
    }

    /// Lowercase, with every run of whitespace as one space and none at the ends.
    /// Works on Unicode scalars: a regular expression, or splitting by `Character`, costs
    /// several times more on the long shop paths this runs on for every catalog product.
    static func normalize(_ raw: String) -> String {
        var result = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in raw.lowercased().unicodeScalars {
            let isSpace = scalar.value < 0x80
                ? (scalar.value == 0x20 || (0x09...0x0D).contains(scalar.value))
                : scalar.properties.isWhitespace
            if isSpace {
                pendingSpace = !result.isEmpty
            } else {
                if pendingSpace { result.append(" "); pendingSpace = false }
                // Shops write ג'ינס with a geresh or any kind of apostrophe.
                result.append([0x05F3, 0x2018, 0x2019, 0x00B4, 0x60].contains(scalar.value) ? "'" : scalar)
            }
        }
        return String(result)
    }

    private static func splitColorTokens(_ value: String) -> [String] {
        value
            .replacingOccurrences(of: "/", with: ",")
            .replacingOccurrences(of: "&", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
