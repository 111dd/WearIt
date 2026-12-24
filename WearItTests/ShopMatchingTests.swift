import Foundation
import Testing
@testable import WearIt

struct ShopMatchingTests {
    private func garment(_ category: WearIt.Category, _ type: ItemType, _ color: ColorTag, worn: Int = 8) -> Garment {
        let result = Garment(category: category, itemType: type, colorTags: [color], fitTag: .regular)
        _ = ItemTypeDefaults.apply(to: result)
        result.styleTags = [.casual]
        result.timesWorn = worn
        return result
    }

    private var wardrobe: [Garment] {
        [garment(.top, .tshirt, .white), garment(.top, .tshirt, .navy), garment(.top, .hoodie, .gray), garment(.top, .shirt, .lightBlue),
         garment(.bottom, .jeans, .denim), garment(.bottom, .jeans, .black), garment(.bottom, .chinos, .beige),
         garment(.shoes, .sneakers, .white), garment(.shoes, .sneakers, .black)]
    }

    private func item(_ title: String, _ color: String, id: String, brand: String? = nil) -> ShopCatalogItem {
        var item = ShopCatalogItem(id: id, store: "test", url: "https://shop.example/\(id)")
        item.title = title
        item.color = color
        item.gender = "men"
        item.brand = brand
        item.price = 150
        item.available = true
        return item
    }

    private func rank(_ items: [ShopCatalogItem], garments custom: [Garment]? = nil) -> [PurchaseScorer.Pick] {
        let garments = custom ?? wardrobe
        return PurchaseScorer.rank(items.compactMap { ShopCatalogService.map($0, storeName: "Test") },
            input: PurchaseScorer.Input(
                garments: garments, wearCounts: Dictionary(uniqueKeysWithValues: garments.map { ($0.id, 8) }),
                taste: TasteAffinityBuilder.build(from: garments), gaps: [],
                profile: PurchaseScorer.Profile(id: UUID(), warmthSensitivity: 3, rainTolerance: 3, sizes: [:]),
                model: ShopPreferenceModel(), lookState: RecoState(size: 0), department: .men),
            isHidden: { _ in false })
    }

    @Test func hebrewShopNamesGetATypeAndAColor() {
        let expected: [(String, ItemType)] = [
            ("ג׳קט עם קשירה", .jacket), ("גופיית ריב", .tank), ("מכנסי ניילון קצרים", .shorts), ("מכנסי צ'ינו ארוכים", .chinos),
            ("חולצת פשתן מכופתרת", .shirt), ("נעלי מוקסין מעור", .loafers), ("כפכפי רצועות", .sandals), ("סריג עם צעיף", .sweater)
        ]
        for (title, type) in expected {
            #expect(ShopCatalogService.map(item(title, "שחור", id: "x"), storeName: "Test")?.itemType == type)
        }
        #expect(ProductFieldMapper.matchColor("אוף ווייט") == .cream)
        #expect(ProductFieldMapper.matchColor("ג׳ינס בהיר") == .denim)
        #expect(ProductFieldMapper.matchColor("קאמל") == .brown)
    }

    @Test func shortColorNamesNeedToStandAlone() {
        // "חול" (sand) is inside "חולצה", "red" inside "tailored".
        #expect(ProductFieldMapper.matchColor("חולצה") == nil)
        #expect(ProductFieldMapper.matchColor("tailored") == nil)
        #expect(ProductFieldMapper.matchColor("חול") == .beige)
        #expect(ProductFieldMapper.mapColors(colorField: "לבן", title: "Black Label shirt") == [.white])
    }

    @Test func oneIdeaIsShownOnce() {
        let picks = rank((0..<5).map { item("ג'ינס SLIM", ["כחול", "שחור", "אפור", "לבן", "ירוק"][$0], id: "jeans\($0)", brand: "Acme") })
        #expect(picks.count == 1)
    }

    @Test func theFirstPicksAreNotOneSearchResult() {
        let jeans = (0..<12).map { item("ג'ינס דגם \($0)", "כחול", id: "jeans\($0)", brand: "Acme") }
        let others = [item("טי שירט חלקה", "לבן", id: "tee"), item("סניקרס קלאסיים", "לבן", id: "shoes"),
                      item("קפוצ'ון", "אפור", id: "hoodie"), item("חולצה מכופתרת", "תכלת", id: "shirt")]
        // Twelve pairs of jeans score higher than anything else here, and still take one place in three.
        let first = rank(jeans + others).prefix(3)
        #expect(Set(first.compactMap(\.product.itemType)).count == 3)
    }

    @Test func underwearAndPitchShoesStayOutOfForYou() {
        let picks = rank([item("נעלי כדורגל", "לבן", id: "pitch"), item("מכנסי פיג'מה", "כחול", id: "sleep"),
                          item("סניקרס קלאסיים", "לבן", id: "shoes")])
        #expect(!picks.contains { ["pitch", "sleep"].contains($0.id) })
    }

    @Test func aLovedColorIsOneTheUserWears() {
        let picks = rank([item("טי שירט חלקה", "שמנת", id: "cream")])
        #expect(!picks.flatMap(\.reasons).contains(.lovedColor(.cream)))
    }

    /// The more someone owned of what they love, the lower it used to score.
    @Test func aWardrobeFullOfBlackSweatersStillGetsBlackSweaters() {
        var garments = (0..<7).map { _ in garment(.top, .sweater, .black, worn: 2) }
        garments += [garment(.bottom, .jeans, .black), garment(.bottom, .jeans, .gray), garment(.bottom, .jeans, .black),
                     garment(.shoes, .sneakers, .black)]
        let picks = rank([item("סוודר חלק", "שחור", id: "sweater"), item("ג'ינס ישר", "כחול", id: "blueJeans"),
                          item("ג'ינס ישר שחור", "שחור", id: "blackJeans"), item("מכנסיים מחוייטים", "שחור", id: "trousers")],
                         garments: garments)
        #expect(picks.contains { $0.id == "sweater" })
        #expect(!picks.contains { $0.id == "trousers" })
        let black = picks.firstIndex { $0.id == "blackJeans" }, blue = picks.firstIndex { $0.id == "blueJeans" }
        #expect(black != nil && (blue == nil || black! < blue!))
    }
}
