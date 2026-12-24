import Foundation
import Testing
@testable import WearIt

struct LookCompletionTests {
    private let profile = UUID()

    private func garment(_ category: WearIt.Category, _ type: ItemType, _ color: ColorTag) -> Garment {
        let result = Garment(category: category, itemType: type, colorTags: [color], styleTags: [.casual], fitTag: .regular)
        _ = ItemTypeDefaults.apply(to: result)
        result.timesWorn = 5
        result.isFavorite = true
        return result
    }

    private func product(_ title: String, _ color: String, gender: String = "men", id: String? = nil, available: Bool = true) -> ShopProduct? {
        let id = id ?? "\(title)-\(color)"
        var item = ShopCatalogItem(id: id, store: "test", url: "https://shop.example/\(id.replacingOccurrences(of: " ", with: "-"))")
        item.title = title
        item.color = color
        item.gender = gender
        item.price = 200
        item.available = available
        return ShopCatalogService.map(item, storeName: "Test")
    }

    private func complete(
        _ look: [Garment], wardrobe: [Garment]? = nil, products: [ShopProduct?], department: ShopDepartment = .men,
        temperature: Double = 27, hidden: Set<String> = [], stylist: Stylist? = nil
    ) -> [PurchaseScorer.Completion] {
        let wardrobe = wardrobe ?? look
        let input = PurchaseScorer.Input(
            garments: wardrobe, wearCounts: [:], taste: TasteAffinityBuilder.build(from: wardrobe), gaps: [],
            profile: PurchaseScorer.Profile(id: profile, warmthSensitivity: 3, rainTolerance: 3, sizes: [:]),
            model: ShopPreferenceModel(), lookState: RecoState(size: 0), department: department,
            stylist: stylist.map { StylistRules(stylist: $0, department: department) })
        let request = PurchaseScorer.PlannedLookRequest(
            garmentIDs: look.map(\.id), date: Date(), isEvening: false,
            ctx: RecoContext(desiredFormality: 2, temperatureC: temperature, isRaining: false, now: Date(), profileID: profile),
            hasWeather: true)
        return PurchaseScorer.completions(for: request, products: products.compactMap { $0 }, input: input,
            isHidden: { hidden.contains($0) }, taste: nil)
    }

    private var topAndBottom: [Garment] { [garment(.top, .tshirt, .white), garment(.bottom, .jeans, .navy)] }

    @Test func theMissingPieceComesFirst() {
        let look = topAndBottom
        let result = complete(look, products: [product("Sneakers", "white"), product("Leather belt", "brown")])
        #expect(result.first?.slot == .shoes)
        #expect(result.first?.replacedID == nil)
        // Shown on the user's own pieces.
        #expect(result.first?.suggestions.first?.pick.preview?.ownedGarmentIDs == look.map(\.id))
    }

    @Test func productsThatDoNotFitThePersonAreNeverOffered() {
        let products = [
            product("Sneakers", "white", gender: "women", id: "women"), product("Sneakers", "white", id: "sold-out", available: false),
            product("Sneakers", "white", id: "hidden"), product("Sneakers", "red", id: "avoided")
        ]
        // Sold out never becomes a product at all.
        #expect(products.compactMap { $0 }.count == 3)
        var stylist = Stylist(character: .classic)
        stylist.avoidColors = [.red]
        let result = complete(topAndBottom, products: products, hidden: ["hidden"], stylist: stylist)
        #expect(result.flatMap(\.suggestions).isEmpty)
    }

    @Test func theWardrobeIsTriedFirst() {
        let look = topAndBottom, owned = garment(.shoes, .sneakers, .white)
        let result = complete(look, wardrobe: look + [owned], products: [])
        #expect(result.first?.slot == .shoes)
        #expect(result.first?.ownedID == owned.id)
        #expect(result.first?.suggestions.isEmpty == true)
    }

    @Test func aDressLeavesNoRoomForTrousers() {
        let dress = garment(.top, .dress, .black), shoes = garment(.shoes, .flats, .black)
        let slots = PurchaseScorer.openSlots(in: [dress, shoes], allowsOuter: false)
        #expect(slots == [.onePiece, .shoes, .accessory])
        let full = [dress, shoes] + [ItemType.belt, .watch, .bag].map { garment(.accessory, $0, .black) }
        #expect(!PurchaseScorer.openSlots(in: full, allowsOuter: true).contains(.accessory))
    }

    @Test func nothingWarmOnAHotDay() {
        let look = topAndBottom + [garment(.shoes, .sneakers, .white)]
        let result = complete(look, products: [product("Puffer jacket", "black"), product("Wool coat", "navy")], temperature: 32)
        #expect(!result.contains { $0.slot == .outer })
    }

    @Test func sneakersAreNotSwappedForSneakers() {
        let look = topAndBottom + [garment(.shoes, .sneakers, .white)]
        let result = complete(look, products: [product("Sneakers", "navy"), product("Sneakers", "black")])
        #expect(!result.contains { $0.slot == .shoes })
    }

    @Test func clothesAreNotSoldAsShoesOrBelts() {
        #expect(ProductFieldMapper.mapCategory(path: "", title: "טי שירט NSW SWOOSH") == .top)
        #expect(ProductFieldMapper.mapCategory(path: "", title: "נעלי כדורגל TIEMPO") == .shoes)
        var vest = ShopCatalogItem(id: "vest", store: "test", url: "https://shop.example/vest")
        vest.title = "וסט עם חגורה"
        vest.sizes = ["XS", "S", "M", "L", "XL"]
        #expect(ShopCatalogService.map(vest, storeName: "Test") == nil)
        var coat = vest
        coat.title = "מעיל טרנץ' עם חגורה"
        #expect(ShopCatalogService.map(coat, storeName: "Test")?.category == .outer)
        var belt = vest
        belt.title = "חגורה"
        belt.sizes = ["S", "M", "L"]
        #expect(ShopCatalogService.map(belt, storeName: "Test")?.itemType == .belt)
    }

    @Test func skiCoatsStayOnTheSlope() {
        let look = topAndBottom + [garment(.shoes, .sneakers, .white)]
        let result = complete(look, products: [product("מעיל סקי", "navy")], temperature: 9)
        #expect(!result.flatMap(\.suggestions).contains { $0.pick.product.title.contains("סקי") })
    }

    @Test func threeChoicesAreThreeDifferentThings() {
        let products = (0..<6).map { product("Sneakers", "white", id: "white\($0)") } + [product("Loafers", "brown"), product("Sneakers", "black")]
        let picks = complete(topAndBottom, products: products).first { $0.slot == .shoes }?.suggestions.map(\.pick.product) ?? []
        #expect(picks.count <= 3 && picks.count >= 2)
        #expect(Set(picks.map { "\($0.itemType?.rawValue ?? "")\($0.colors)" }).count == picks.count)
    }
}
