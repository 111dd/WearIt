import UIKit

/// Display-only framing. Never edits the stored photograph or guesses from colors where
/// an opaque background ends: pale clothes on a pale backdrop must stay intact.
enum GarmentPhotoFraming {
    /// A bounded, upright working copy for native subject analysis. Off-main.
    static func workingImage(_ image: UIImage, maxPixel: CGFloat = 2400) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return image }
        let scale = min(1, maxPixel / (longest * image.scale))
        if scale == 1, image.imageOrientation == .up { return image }
        let size = CGSize(width: image.size.width * image.scale * scale,
                          height: image.size.height * image.scale * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    struct Advice {
        let canIsolateSubject: Bool
        let isLowResolution: Bool
        var suggestsImprovement: Bool { canIsolateSubject || isLowResolution }
    }

    static func advice(for image: UIImage) -> Advice {
        Advice(canIsolateSubject: alphaBounds(image)?.hasTransparency != true,
               isLowResolution: max(image.size.width * image.scale, image.size.height * image.scale) < 600)
    }

    /// Remove transparent padding already present in a cutout, with a small
    /// safety margin. Opaque photos keep their full frame here; see `tileFrame(around:photo:)`.
    static func trimmed(_ image: UIImage) -> UIImage {
        guard image.imageOrientation == .up, let cg = image.cgImage,
              let result = alphaBounds(image), result.hasTransparency,
              result.bounds.width > 0.03, result.bounds.height > 0.03 else { return image }
        let box = result.bounds.insetBy(dx: -0.015, dy: -0.015)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixels = CGRect(x: box.minX * CGFloat(cg.width), y: box.minY * CGFloat(cg.height),
                            width: box.width * CGFloat(cg.width), height: box.height * CGFloat(cg.height)).integral
        guard let cropped = cg.cropping(to: pixels) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: .up)
    }

    /// Width / height of every picture in the wardrobe.
    static let tileAspect: CGFloat = 4.0 / 5.0

    /// The part of a photo with a background that a tile shows: the garment in the middle, as
    /// large as a cutout on its own tile. `box` is where the garment is; both are normalized,
    /// top-left origin. The result may reach outside the photo when there is little photo
    /// around the garment, mostly when its edges are plain and can go on without a visible seam.
    /// Without a box the middle of the photo fills the tile.
    static func tileFrame(around box: CGRect?, photo: CGSize, plainEdges: Bool) -> CGRect {
        guard photo.width > 0, photo.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        /// The tallest tile that stays inside the photo.
        let inside = min(photo.height, photo.width / tileAspect)
        var height = inside
        var center = CGPoint(x: photo.width / 2, y: photo.height / 2)
        if let box, box.width > 0, box.height > 0 {
            let width = box.width * photo.width, length = box.height * photo.height
            let margin = max(width, length) * 0.08
            let needed = max(length + margin * 2, (width + margin * 2) / tileAspect)
            // Losing a strip looks better than a background that isn't in the photo.
            height = max(min(needed, inside), needed * (plainEdges ? 0.85 : 0.68))
            center = CGPoint(x: box.midX * photo.width, y: box.midY * photo.height)
        }
        let width = height * tileAspect
        return CGRect(x: start(center: center.x, length: width, limit: photo.width) / photo.width,
                      y: start(center: center.y, length: height, limit: photo.height) / photo.height,
                      width: width / photo.width, height: height / photo.height)
    }

    /// Moves a span that fits into the photo; a longer one stays centered on the garment.
    private static func start(center: CGFloat, length: CGFloat, limit: CGFloat) -> CGFloat {
        let start = center - length / 2
        return length <= limit + 0.5 ? max(0, min(start, limit - length)) : start
    }

    /// Whether the two edges a tile would have to go past are one color each, like a studio
    /// background: top and bottom for a wide photo, the sides for a narrow one.
    static func hasPlainEdges(_ photo: UIImage) -> Bool {
        guard let cg = photo.cgImage, cg.width > 50, cg.height > 50 else { return false }
        let width = CGFloat(cg.width), height = CGFloat(cg.height)
        let isWide = width / height > tileAspect
        let edge = isWide ? CGSize(width: width, height: height * 0.02) : CGSize(width: width * 0.02, height: height)
        let origins = [CGPoint.zero, CGPoint(x: width - edge.width, y: height - edge.height)]
        return origins.allSatisfy { origin in
            let samples = 16
            guard let part = cg.cropping(to: CGRect(origin: origin, size: edge).integral),
                  let context = CGContext(data: nil, width: isWide ? samples : 1, height: isWide ? 1 : samples,
                                          bitsPerComponent: 8, bytesPerRow: isWide ? samples * 4 : 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = context.data else { return false }
            context.interpolationQuality = .high
            context.draw(part, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
            let bytes = data.bindMemory(to: UInt8.self, capacity: samples * 4)
            return (0..<3).allSatisfy { channel in
                let values = (0..<samples).map { Int(bytes[$0 * 4 + channel]) }
                return (values.max() ?? 0) - (values.min() ?? 0) <= 36
            }
        }
    }

    /// Draws `frame` of the photo as a tile, `height` pixels high. Off-main.
    static func tile(_ photo: UIImage, frame: CGRect, height: CGFloat) -> UIImage {
        guard photo.imageOrientation == .up, let cg = photo.cgImage, frame.width > 0, frame.height > 0 else { return photo }
        let size = CGSize(width: (height * tileAspect).rounded(), height: height.rounded())
        let whole = CGRect(x: -frame.minX / frame.width * size.width, y: -frame.minY / frame.height * size.height,
                           width: size.width / frame.width, height: size.height / frame.height)
        // Where the photo ends, its edge goes on: a plain studio background has no visible seam.
        let strip = CGSize(width: max(1, CGFloat(cg.width) * 0.02), height: max(1, CGFloat(cg.height) * 0.02))
        let right = CGFloat(cg.width) - strip.width, bottom = CGFloat(cg.height) - strip.height
        var edges: [(part: CGRect, target: CGRect)] = []
        if whole.minY > 0.5 {
            edges.append((CGRect(x: 0, y: 0, width: CGFloat(cg.width), height: strip.height),
                          CGRect(x: whole.minX, y: 0, width: whole.width, height: whole.minY + 1)))
        }
        if whole.maxY < size.height - 0.5 {
            edges.append((CGRect(x: 0, y: bottom, width: CGFloat(cg.width), height: strip.height),
                          CGRect(x: whole.minX, y: whole.maxY - 1, width: whole.width, height: size.height - whole.maxY + 1)))
        }
        if whole.minX > 0.5 {
            edges.append((CGRect(x: 0, y: 0, width: strip.width, height: CGFloat(cg.height)),
                          CGRect(x: 0, y: whole.minY, width: whole.minX + 1, height: whole.height)))
        }
        if whole.maxX < size.width - 0.5 {
            edges.append((CGRect(x: right, y: 0, width: strip.width, height: CGFloat(cg.height)),
                          CGRect(x: whole.maxX - 1, y: whole.minY, width: size.width - whole.maxX + 1, height: whole.height)))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        // Down to a few colors, so a busy edge becomes soft and not streaks.
        let extensions = edges.compactMap { edge -> (image: UIImage, target: CGRect)? in
            guard let part = cg.cropping(to: edge.part.integral) else { return nil }
            let isRow = edge.part.width > edge.part.height
            let few = isRow ? CGSize(width: 8, height: 1) : CGSize(width: 1, height: 8)
            let soft = UIGraphicsImageRenderer(size: few, format: format).image { _ in
                UIImage(cgImage: part).draw(in: CGRect(origin: .zero, size: few))
            }
            return (soft, edge.target)
        }
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            renderer.cgContext.interpolationQuality = .high
            UIColor.white.setFill()
            renderer.fill(CGRect(origin: .zero, size: size))
            for item in extensions { item.image.draw(in: item.target) }
            photo.draw(in: whole)
        }
    }

    /// Whether the background around the garment is really transparent.
    static func isCutout(_ image: UIImage) -> Bool {
        alphaBounds(image)?.hasTransparency == true
    }

    private static func alphaBounds(_ image: UIImage) -> (bounds: CGRect, hasTransparency: Bool)? {
        guard let cg = image.cgImage else { return nil }
        let side = 96
        let bytesPerRow = side * 4
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = context.data else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        let bytes = data.bindMemory(to: UInt8.self, capacity: side * bytesPerRow)
        var minX = side, minY = side, maxX = -1, maxY = -1
        var transparent = 0
        for y in 0..<side {
            for x in 0..<side {
                let alpha = bytes[y * bytesPerRow + x * 4 + 3]
                if alpha < 16 { transparent += 1; continue }
                minX = min(minX, x); minY = min(minY, y)
                maxX = max(maxX, x); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return (CGRect(x: CGFloat(minX) / CGFloat(side), y: CGFloat(minY) / CGFloat(side),
                       width: CGFloat(maxX - minX + 1) / CGFloat(side), height: CGFloat(maxY - minY + 1) / CGFloat(side)),
                transparent > side * side / 100)
    }
}
