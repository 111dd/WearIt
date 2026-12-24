import CoreGraphics
import Foundation
import Testing
@testable import WearIt

struct CalendarDayLookTests {

    private func day(_ number: Int) -> Date {
        Date(timeIntervalSince1970: Double(number) * 86_400)
    }

    @Test func everyPieceStaysInsideTheCanvas() {
        let canvas = CGRect(origin: .zero, size: CalendarLookLayout.canvas)
        let looks: [[CalendarDayLook.Role]] = [
            [.top, .bottom, .shoes],
            [.outer, .top, .bottom, .shoes, .accessory],
            [.onePiece, .shoes],
            [.outer, .onePiece, .shoes],
            [.top],
        ]
        for roles in looks {
            for (_, frame) in CalendarLookLayout.frames(for: roles) {
                #expect(canvas.contains(frame))
            }
        }
    }

    @Test func accessoriesShowOnlyWhenNothingElseIsThere() {
        #expect(CalendarLookLayout.frames(for: [.top, .bottom, .accessory])[.accessory] == nil)
        #expect(CalendarLookLayout.frames(for: [.accessory])[.accessory] != nil)
    }

    @Test func shoesStandOnTheFloorAndClothesHangFromTheTop() {
        let frame = CGRect(x: 0, y: 10, width: 20, height: 20)
        let wide = CGSize(width: 200, height: 100)
        #expect(CalendarLookLayout.fitted(wide, in: frame, role: .shoes).maxY == frame.maxY)
        #expect(CalendarLookLayout.fitted(wide, in: frame, role: .top).minY == frame.minY)
    }

    @Test func mostWornCountsDaysAndNeedsTwo() {
        let coat = UUID(), jeans = UUID()
        #expect(CalendarMostWorn.find(in: [day(1): [coat]]) == nil)
        let best = CalendarMostWorn.find(in: [day(1): [coat, jeans], day(2): [coat], day(3): [coat, jeans]])
        #expect(best == CalendarMostWorn(garmentID: coat, days: 3))
    }

    @Test func mostWornTieGoesToTheOneWornLast() {
        let coat = UUID(), jeans = UUID()
        let best = CalendarMostWorn.find(in: [day(1): [coat], day(2): [coat], day(3): [jeans], day(4): [jeans]])
        #expect(best?.garmentID == jeans)
    }
}
