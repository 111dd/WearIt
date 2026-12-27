import Testing
@testable import WearIt

/// The user's order of the wardrobe categories.
struct WardrobeShelfOrderTests {
    @Test func nothingSavedIsTheDefaultOrder() {
        #expect(WardrobeShelf.order(from: "") == WardrobeShelf.allCases)
    }

    @Test func savedOrderComesBack() {
        let order: [WardrobeShelf] = [.shoes, .accessories, .tops, .bottoms, .outer, .onePiece]
        #expect(WardrobeShelf.order(from: WardrobeShelf.save(order)) == order)
    }

    @Test func unknownAndRepeatedNamesAreDroppedAndMissingShelvesAdded() {
        let order = WardrobeShelf.order(from: "shoes,hats,shoes,tops")
        #expect(order == [.shoes, .tops, .outer, .onePiece, .bottoms, .accessories])
    }

    @Test func aStepSkipsShelvesThatAreNotOnScreen() {
        let order = WardrobeShelf.allCases // outer, tops, onePiece, bottoms, shoes, accessories
        let visible: [WardrobeShelf] = [.outer, .tops, .bottoms, .shoes]
        #expect(WardrobeShelf.moving(.bottoms, by: -1, visible: visible, in: order)
                == [.outer, .bottoms, .tops, .onePiece, .shoes, .accessories])
        #expect(WardrobeShelf.moving(.tops, by: 1, visible: visible, in: order)
                == [.outer, .onePiece, .bottoms, .tops, .shoes, .accessories])
    }

    @Test func theFirstCannotMoveUpNorTheLastDown() {
        let order = WardrobeShelf.allCases
        #expect(WardrobeShelf.moving(.outer, by: -1, visible: order, in: order) == order)
        #expect(WardrobeShelf.moving(.accessories, by: 1, visible: order, in: order) == order)
    }
}
