import Foundation
import Testing
@testable import WearIt

struct GarmentWearHistoryTests {

    private func look(_ day: Int, _ pieces: [UUID]) -> GarmentWearHistory.Look {
        .init(day: Date(timeIntervalSince1970: Double(day) * 86_400), garmentIDs: pieces)
    }

    @Test func newestLooksComeFirstAndRepeatsCountOnce() {
        let shirt = UUID(), jeans = UUID(), skirt = UUID()
        let looks = GarmentWearHistory.looks(from: [
            look(1, [shirt, jeans]),
            look(2, [shirt, skirt]),
            look(5, [jeans, shirt]),
        ])
        #expect(looks.map(\.garmentIDs) == [[jeans, shirt], [shirt, skirt]])
    }

    @Test func aPieceWornAloneIsNotALook() {
        #expect(GarmentWearHistory.looks(from: [look(1, [UUID()])]).isEmpty)
    }

    @Test func onlyTheLatestLooksAreKept() {
        let shirt = UUID()
        let looks = GarmentWearHistory.looks(from: (1...20).map { look($0, [shirt, UUID()]) }, limit: 3)
        #expect(looks.map { Int($0.day.timeIntervalSince1970 / 86_400) } == [20, 19, 18])
    }
}
