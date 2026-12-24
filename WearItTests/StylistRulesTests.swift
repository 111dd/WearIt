import Foundation
import Testing
@testable import WearIt

struct StylistRulesTests {
    private func garment(
        _ category: WearIt.Category, _ type: ItemType, _ color: ColorTag, style: StyleTag? = nil,
        fit: FitTag? = nil, formality: Int = 3
    ) -> Garment {
        let result = Garment(category: category, colorTags: [color])
        result.itemType = type
        result.styleTags = style.map { [$0] }
        result.fitTag = fit
        result.formality = formality
        return result
    }

    private var tailoredLook: [Garment] {
        [garment(.top, .shirt, .white, style: .business, fit: .slim, formality: 4),
         garment(.bottom, .trousers, .navy, style: .business, fit: .slim, formality: 4),
         garment(.shoes, .loafers, .brown, style: .smart_casual, formality: 4)]
    }

    private var streetLook: [Garment] {
        [garment(.top, .hoodie, .black, style: .streetwear, fit: .oversized, formality: 1),
         garment(.bottom, .jeans, .denim, style: .streetwear, fit: .relaxed, formality: 2),
         garment(.shoes, .sneakers, .red, style: .streetwear, formality: 1)]
    }

    private func rules(_ character: Stylist.Character, _ change: (inout Stylist) -> Void = { _ in }) -> StylistRules {
        var stylist = Stylist(character: character)
        change(&stylist)
        return StylistRules(stylist: stylist)
    }

    @Test func stylistsDisagree() {
        #expect(rules(.tailored).lookScore(tailoredLook) > rules(.tailored).lookScore(streetLook))
        #expect(rules(.street).lookScore(streetLook) > rules(.street).lookScore(tailoredLook))
    }

    @Test func theAccentPullsALittle() {
        let plain = rules(.tailored).lookScore(streetLook)
        let touched = rules(.tailored) { $0.accent = .street }.lookScore(streetLook)
        #expect(touched > plain)
        #expect(touched < rules(.street).lookScore(streetLook))
    }

    @Test func theOpinionIsBoundedAndTheDayComesFirst() {
        for character in Stylist.Character.allCases {
            for look in [tailoredLook, streetLook] {
                let rules = rules(character)
                let everyday = rules.bonus(look, occasion: .none, learned: false)
                #expect(abs(everyday) <= StylistRules.maximumBonus)
                #expect(abs(rules.bonus(look, occasion: .formal, learned: false)) <= abs(everyday))
                #expect(abs(rules.bonus(look, occasion: .none, learned: true)) <= abs(everyday))
                #expect(rules.bonus(look, occasion: .mourning, learned: false) == 0)
            }
        }
    }

    @Test func ruledOutPiecesCostMoreThanAnyOpinion() {
        let rules = rules(.street) { $0.avoidColors = [.red] }
        #expect(rules.bonus(streetLook, occasion: .none, learned: false) < 0)
        // A piece the user locked themself is not held against the look.
        let look = streetLook
        #expect(rules.bonus(look, occasion: .none, learned: false, locked: look[2].id) > 0)
        #expect(rules.avoids(color: .red, type: .sneakers) && !rules.avoids(color: .black, type: .sneakers))
    }

    @Test func aChosenFitReplacesTheStylistsOwn() {
        let loose = rules(.tailored) { $0.fit = .loose }
        #expect(loose.lookScore(streetLook) > rules(.tailored).lookScore(streetLook))
    }

    @Test func daringDecidesWhatASurpriseIsWorth() {
        let surprise = [garment(.top, .shirt, .white), garment(.bottom, .trousers, .black), garment(.shoes, .sneakers, .white)]
        let safe = rules(.classic) { $0.daring = .safe }, bold = rules(.classic) { $0.daring = .bold }
        #expect(bold.lookScore(surprise) > safe.lookScore(surprise))
    }

    @Test func notesDescribeWhatIsThere() {
        let sandwich = [garment(.top, .tshirt, .white), garment(.bottom, .jeans, .denim), garment(.shoes, .sneakers, .white)]
        #expect(rules(.classic).note(for: sandwich) == .colorSandwich)
        let plain = [garment(.top, .tshirt, .black), garment(.bottom, .jeans, .denim), garment(.shoes, .loafers, .white)]
        #expect(rules(.classic).note(for: plain) == nil)
    }

    @Test func theSuggestionFollowsTheWardrobe() {
        let street = (0..<4).flatMap { _ in streetLook }, business = (0..<4).flatMap { _ in tailoredLook }
        #expect(StylistRules.closest(to: street, department: .men) == .street)
        #expect(StylistRules.closest(to: business, department: .women) == .tailored)
        #expect(StylistRules.closest(to: streetLook, department: .men) == nil)
    }

    @Test func aStylistFromANewerVersionStillOpens() throws {
        let json = #"{"character":"classic","accent":"futurist","daring":"wild","avoidColors":["red","ultraviolet"],"new":1}"#
        let stylist = try JSONDecoder().decode(Stylist.self, from: Data(json.utf8))
        #expect(stylist.character == .classic && stylist.accent == nil && stylist.daring == .balanced)
        #expect(stylist.avoidColors == [.red])
        var tuned = Stylist(character: .street)
        tuned.fit = .loose
        tuned.avoidTypes = [.tie]
        #expect(try JSONDecoder().decode(Stylist.self, from: JSONEncoder().encode(tuned)) == tuned)
    }
}
