import CoreGraphics
import Testing
@testable import WearIt

struct GarmentPhotoFramingTests {
    private let portrait = CGSize(width: 1500, height: 2000)
    private let landscape = CGSize(width: 1800, height: 1200)

    private func aspect(_ frame: CGRect, _ photo: CGSize) -> CGFloat {
        frame.width * photo.width / (frame.height * photo.height)
    }

    /// How much of the tile the garment takes on the side that limits it.
    private func share(_ box: CGRect, of frame: CGRect) -> CGFloat {
        max(box.width / frame.width, box.height / frame.height)
    }

    @Test func everyTileHasTheSameShape() {
        let boxes: [CGRect?] = [nil, CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.3), CGRect(x: 0, y: 0, width: 1, height: 1),
                                CGRect(x: 0.4, y: 0.1, width: 0.2, height: 0.8), CGRect(x: 0.05, y: 0.4, width: 0.9, height: 0.4)]
        for photo in [portrait, landscape, CGSize(width: 900, height: 1600)] {
            for box in boxes {
                let frame = GarmentPhotoFraming.tileFrame(around: box, photo: photo, plainEdges: true)
                #expect(abs(aspect(frame, photo) - GarmentPhotoFraming.tileAspect) < 0.001)
            }
        }
    }

    @Test func garmentsAreTheSameSizeAndInTheMiddle() {
        for box in [CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.3), CGRect(x: 0.42, y: 0.25, width: 0.16, height: 0.5)] {
            let frame = GarmentPhotoFraming.tileFrame(around: box, photo: portrait, plainEdges: true)
            #expect(abs(share(box, of: frame) - 0.86) < 0.02)
            #expect(abs(frame.midX - box.midX) < 0.001 && abs(frame.midY - box.midY) < 0.001)
        }
    }

    @Test func tileStaysInsideThePhotoWhenItCan() {
        let box = CGRect(x: 0, y: 0.6, width: 0.4, height: 0.4)
        let frame = GarmentPhotoFraming.tileFrame(around: box, photo: portrait, plainEdges: true)
        #expect(frame.minX >= 0 && frame.maxY <= 1.001)
        #expect(frame.minX <= box.minX + 0.001 && frame.maxX >= box.maxX && frame.minY <= box.minY && frame.maxY >= box.maxY - 0.001)
    }

    @Test func wideShoeIsNotCutOff() {
        let shoe = CGRect(x: 0.05, y: 0.25, width: 0.9, height: 0.5)
        let frame = GarmentPhotoFraming.tileFrame(around: shoe, photo: landscape, plainEdges: true)
        #expect(frame.minX <= shoe.minX + 0.02 && frame.maxX >= shoe.maxX - 0.02)
        // Taller than the photo: its edges go on above and below.
        #expect(frame.minY < 0 && frame.maxY > 1)
    }

    @Test func busyBackgroundIsCroppedInsteadOfExtended() {
        // A jacket that fills a square photo.
        let frame = GarmentPhotoFraming.tileFrame(around: CGRect(x: 0, y: 0, width: 1, height: 1),
                                                  photo: CGSize(width: 1000, height: 1000), plainEdges: false)
        #expect(frame.minY > -0.01 && frame.maxY < 1.01)
        #expect(frame.minX > 0.05 && frame.maxX < 0.95)
    }

    @Test func photoWithoutAGarmentFillsTheTile() {
        let frame = GarmentPhotoFraming.tileFrame(around: nil, photo: landscape, plainEdges: true)
        #expect(frame.minX >= 0 && frame.maxX <= 1 && abs(frame.height - 1) < 0.001)
        #expect(abs(frame.midX - 0.5) < 0.001)
    }
}
