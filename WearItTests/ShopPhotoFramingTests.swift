import Foundation
import Testing
@testable import WearIt

struct ShopPhotoFramingTests {
    private let side = 96

    /// A plain photo with one dark rectangle, given in samples.
    private func photo(background: UInt8 = 255, item: UInt8 = 60, x: Range<Int>, y: Range<Int>) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for row in 0..<side {
            for column in 0..<side {
                let value = x.contains(column) && y.contains(row) ? item : background
                for channel in 0..<3 { pixels[(row * side + column) * 4 + channel] = value }
            }
        }
        return pixels
    }

    @Test func itemOffToOneSideEndsUpInTheMiddle() throws {
        let frame = try #require(ShopPhotoFraming.frame(pixels: photo(x: 10..<50, y: 20..<60), side: side, photoAspect: 0.75))
        #expect(abs(frame.rect.midX - 30.0 / 96) < 0.001)
        #expect(abs(frame.rect.midY - 40.0 / 96) < 0.001)
        #expect(frame.rect.height < 1)
        #expect(frame.background == [255, 255, 255])
    }

    @Test func cropKeepsTheCardShapeAndTheWholeItem() throws {
        let aspect = 0.75
        let frame = try #require(ShopPhotoFraming.frame(pixels: photo(x: 5..<90, y: 30..<60), side: side, photoAspect: aspect))
        #expect(abs(frame.rect.width * aspect / frame.rect.height - ShopPhotoFraming.cardAspect) < 0.001)
        #expect(frame.rect.minX <= 5.0 / 96 && frame.rect.maxX >= 90.0 / 96)
        #expect(frame.rect.minY <= 30.0 / 96 && frame.rect.maxY >= 60.0 / 96)
    }

    @Test func itemCutByThePhotoStaysOnThatEdge() throws {
        let frame = try #require(ShopPhotoFraming.frame(pixels: photo(x: 30..<66, y: 25..<96), side: side, photoAspect: 0.75))
        #expect(abs(frame.rect.maxY - 1) < 0.001)
    }

    @Test func smallItemIsNotEnlargedTooMuch() throws {
        let frame = try #require(ShopPhotoFraming.frame(pixels: photo(x: 38..<58, y: 38..<58), side: side, photoAspect: 0.75))
        #expect(frame.rect.height >= 1 / 1.8 - 0.001)
    }

    @Test func paleItemOnWhiteIsFound() throws {
        let frame = try #require(ShopPhotoFraming.frame(pixels: photo(item: 244, x: 20..<70, y: 20..<70), side: side, photoAspect: 0.75))
        #expect(frame.rect.minX <= 20.0 / 96 && frame.rect.maxX >= 70.0 / 96)
    }

    @Test func shopPhotoLosesOnlyAThinStrip() throws {
        let frame = try #require(ShopPhotoFraming.filling(photoAspect: 0.75))
        #expect(frame.rect.width == 1)
        #expect(abs(frame.rect.height - 0.9375) < 0.001)
        #expect(abs(frame.rect.midY - 0.5) < 0.001)
        #expect(ShopPhotoFraming.filling(photoAspect: 0.5) == nil)
        #expect(ShopPhotoFraming.filling(photoAspect: 1.5) == nil)
    }

    @Test func personFromEdgeToEdgeIsNotCroppedCloser() {
        #expect(ShopPhotoFraming.frame(pixels: photo(x: 35..<60, y: 0..<96), side: side, photoAspect: 0.75) == nil)
    }

    @Test func busyBackgroundOrEmptyPhotoHasNoFrame() {
        var busy = photo(x: 20..<70, y: 20..<70)
        for index in 0..<(side * side) where (index / side + index) % 2 == 0 {
            for channel in 0..<3 { busy[index * 4 + channel] = 0 }
        }
        #expect(ShopPhotoFraming.frame(pixels: busy, side: side, photoAspect: 0.75) == nil)
        #expect(ShopPhotoFraming.frame(pixels: photo(x: 0..<0, y: 0..<0), side: side, photoAspect: 0.75) == nil)
    }
}
