import UIKit

/// Puts the item in the middle of a product card. Shops leave different margins around their
/// photos, so the same shirt can look small and off-center from one card to the next. On a plain
/// studio background the empty margins are cropped away and the background color fills the rest of
/// the card. Any other photo, usually one on a model, loses a thin strip at most to fill the card.
enum ShopPhotoFraming {
    /// Width / height of the photo on a card. The shops' photos are 3:4, so they almost fill it.
    static let cardAspect: CGFloat = 4.0 / 5.0
    /// Small items (earrings, a belt) are not enlarged past this, so they stay sharp.
    private static let maxZoom = 1.8
    private static let margin = 0.06
    /// The most a photo may lose to fill the card. One that would lose more is shown whole.
    private static let maxLoss = 0.08
    private static let sampleSide = 96

    struct Frame: Equatable {
        /// The part of the photo the card shows, where the photo is (0, 0, 1, 1).
        /// It may reach outside the photo; `background` fills that part.
        var rect: CGRect
        var background: [UInt8]
    }

    /// Off the main thread only.
    static func framed(_ image: UIImage) -> UIImage {
        guard let photo = image.cgImage, photo.width > 0, photo.height > 0, let pixels = sample(photo) else { return image }
        let photoAspect = Double(photo.width) / Double(photo.height)
        guard let crop = frame(pixels: pixels, side: sampleSide, photoAspect: photoAspect) ?? filling(photoAspect: photoAspect)
        else { return image }
        let height = min(1200, (crop.rect.height * CGFloat(photo.height)).rounded())
        let size = CGSize(width: (height * cardAspect).rounded(), height: height)
        guard size.width >= 1, size.height >= 1 else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let scaleX = size.width / crop.rect.width
        let scaleY = size.height / crop.rect.height
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: CGFloat(crop.background[0]) / 255, green: CGFloat(crop.background[1]) / 255,
                    blue: CGFloat(crop.background[2]) / 255, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: photo).draw(in: CGRect(x: -crop.rect.minX * scaleX, y: -crop.rect.minY * scaleY,
                                                    width: scaleX, height: scaleY))
        }
    }

    /// `pixels` is an RGBA copy of the photo squeezed into a `side` x `side` square.
    /// Returns nil when the background is not plain, no item stands out from it, or the item (or the
    /// person wearing it) reaches from one edge of the photo to the other.
    static func frame(pixels: [UInt8], side: Int, photoAspect: Double) -> Frame? {
        guard side > 8, pixels.count >= side * side * 4, photoAspect > 0 else { return nil }
        var border: [Int] = []
        for y in 0..<side {
            for x in 0..<side where x < 2 || y < 2 || x >= side - 2 || y >= side - 2 {
                border.append((y * side + x) * 4)
            }
        }
        let background = (0..<3).map { channel in
            border.map { pixels[$0 + channel] }.sorted()[border.count / 2]
        }
        func distance(_ index: Int) -> Int {
            max(abs(Int(pixels[index]) - Int(background[0])), abs(Int(pixels[index + 1]) - Int(background[1])),
                abs(Int(pixels[index + 2]) - Int(background[2])))
        }
        // A model cut off by the bottom edge still leaves most of the border empty.
        let plain = border.filter { distance($0) <= 14 }.count
        guard Double(plain) >= Double(border.count) * 0.7 else { return nil }

        // A low limit keeps the edges of a white shirt on a white background.
        var columns = [Int](repeating: 0, count: side)
        var rows = [Int](repeating: 0, count: side)
        for y in 0..<side {
            for x in 0..<side where distance((y * side + x) * 4) > 8 {
                columns[x] += 1
                rows[y] += 1
            }
        }
        guard let left = columns.firstIndex(where: { $0 > 1 }), let right = columns.lastIndex(where: { $0 > 1 }),
              let top = rows.firstIndex(where: { $0 > 1 }), let bottom = rows.lastIndex(where: { $0 > 1 }),
              (right - left + 1) * (bottom - top + 1) * 25 >= side * side else { return nil }

        // Units: the photo is `photoAspect` wide and 1 high.
        let step = 1 / Double(side)
        let itemWidth = Double(right - left + 1) * step * photoAspect
        let itemHeight = Double(bottom - top + 1) * step
        var horizontal = Span(start: Double(left) * step * photoAspect, end: Double(right + 1) * step * photoAspect,
                              limit: photoAspect, tolerance: step * photoAspect)
        var vertical = Span(start: Double(top) * step, end: Double(bottom + 1) * step, limit: 1, tolerance: step)
        guard !(horizontal.cutAtStart && horizontal.cutAtEnd), !(vertical.cutAtStart && vertical.cutAtEnd) else { return nil }
        let space = max(itemWidth, itemHeight) * margin
        horizontal.addMargin(space)
        vertical.addMargin(space)

        let aspect = Double(cardAspect)
        let wholePhotoHeight = max(1, photoAspect / aspect)
        let height = max(vertical.length, horizontal.length / aspect, wholePhotoHeight / maxZoom)
        horizontal.grow(to: height * aspect)
        vertical.grow(to: height)
        return Frame(rect: CGRect(x: horizontal.start / photoAspect, y: vertical.start,
                                  width: horizontal.length / photoAspect, height: vertical.length),
                     background: background)
    }

    /// The middle of the photo in the shape of the card.
    static func filling(photoAspect: Double) -> Frame? {
        guard photoAspect > 0 else { return nil }
        let aspect = Double(cardAspect)
        let kept = min(photoAspect / aspect, aspect / photoAspect)
        guard kept >= 1 - maxLoss else { return nil }
        let inset = (1 - kept) / 2
        let rect = photoAspect < aspect
            ? CGRect(x: 0, y: inset, width: 1, height: kept)
            : CGRect(x: inset, y: 0, width: kept, height: 1)
        return Frame(rect: rect, background: [255, 255, 255])
    }

    /// One axis of the crop. A side where the photo cuts the item off stays on the photo's edge,
    /// so no empty strip appears next to the cut.
    private struct Span {
        var start: Double
        var end: Double
        let cutAtStart: Bool
        let cutAtEnd: Bool
        var length: Double { end - start }

        init(start: Double, end: Double, limit: Double, tolerance: Double) {
            cutAtStart = start <= tolerance
            cutAtEnd = end >= limit - tolerance
            self.start = cutAtStart ? 0 : start
            self.end = cutAtEnd ? limit : end
        }

        mutating func addMargin(_ margin: Double) {
            if !cutAtStart { start -= margin }
            if !cutAtEnd { end += margin }
        }

        mutating func grow(to target: Double) {
            let extra = target - length
            guard extra > 0 else { return }
            if cutAtStart == cutAtEnd {
                start -= extra / 2
                end += extra / 2
            } else if cutAtStart {
                end += extra
            } else {
                start -= extra
            }
        }
    }

    private static func sample(_ photo: CGImage) -> [UInt8]? {
        let side = sampleSide
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let square = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(square)
        context.interpolationQuality = .medium
        context.draw(photo, in: square)
        guard let data = context.data else { return nil }
        return Array(UnsafeRawBufferPointer(start: data, count: side * side * 4))
    }
}
