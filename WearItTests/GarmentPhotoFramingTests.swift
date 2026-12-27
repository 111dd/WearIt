import CoreGraphics
import Testing
@testable import WearIt

struct GarmentPhotoFramingTests {
    /// How much of the shown picture the garment takes on its longer side.
    private func share(_ box: CGRect, of frame: CGRect, photo: CGSize) -> CGFloat {
        max(box.width * photo.width, box.height * photo.height)
            / max(frame.width * photo.width, frame.height * photo.height)
    }

    @Test func garmentIsAsLargeAsACutout() throws {
        // A cutout keeps a 1.5% trim and 4% for its shadow on each side.
        let cutout = 1 / (1.03 * 1.08)
        let photo = CGSize(width: 1500, height: 2000)
        for box in [CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.3), CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.6)] {
            let frame = try #require(GarmentPhotoFraming.frame(around: box, photo: photo))
            #expect(abs(share(box, of: frame, photo: photo) - cutout) < 0.01)
            #expect(abs(frame.midX - box.midX) < 0.001 && abs(frame.midY - box.midY) < 0.001)
        }
    }

    @Test func frameStaysInsideThePhoto() throws {
        let box = CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        let frame = try #require(GarmentPhotoFraming.frame(around: box, photo: CGSize(width: 1000, height: 1000)))
        #expect(frame.minX == 0 && frame.maxY == 1)
        #expect(frame.contains(box))
    }

    @Test func garmentThatFillsThePhotoIsShownWhole() {
        let photo = CGSize(width: 1000, height: 1000)
        #expect(GarmentPhotoFraming.frame(around: CGRect(x: 0.03, y: 0.02, width: 0.94, height: 0.95), photo: photo) == nil)
        #expect(GarmentPhotoFraming.frame(around: .zero, photo: photo) == nil)
        #expect(GarmentPhotoFraming.frame(around: CGRect(x: 0, y: 0, width: 1, height: 1), photo: .zero) == nil)
    }
}
