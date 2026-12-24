import SwiftUI
import UIKit

//
//  WardrobePhoto.swift
//  WearIt
//
//  A garment without a frame around it. The shadow is drawn into the image
//  off-main: a live shadow on every cutout would be recomputed while scrolling.
//

// MARK: - Loader

enum WardrobePhotoLoader {
    struct Source: Hashable {
        let garmentID: UUID
        let imagePath: String?
        let thumbnailPath: String?
        /// Only for old garments that have no photo file at all.
        let legacyData: Data?
        let icon: String

        init(_ garment: Garment) {
            garmentID = garment.id
            imagePath = garment.imagePath
            thumbnailPath = garment.thumbnailPath
            legacyData = garment.imagePath == nil && garment.thumbnailPath == nil ? garment.imageData : nil
            icon = garment.category.icon
        }
    }

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 40 * 1024 * 1024
        return cache
    }()

    static func removeAll() {
        cache.removeAllObjects()
    }

    private static func cacheKey(_ source: Source, isDark: Bool) -> NSString {
        "\(source.garmentID.uuidString)|\(source.imagePath ?? "-")|\(source.thumbnailPath ?? "-")|\(isDark)" as NSString
    }

    /// Memory only, safe on the main thread.
    static func cached(_ source: Source, isDark: Bool) -> UIImage? {
        cache.object(forKey: cacheKey(source, isDark: isDark))
    }

    /// Reads and decodes files: call off-main.
    static func load(_ source: Source, isDark: Bool) -> UIImage? {
        if let cached = cached(source, isDark: isDark) { return cached }
        let main = source.imagePath.flatMap { ImageStore.loadMiniature(path: $0, size: .wardrobe) }
        guard let photo = main
                ?? source.thumbnailPath.flatMap({ ImageStore.loadMiniature(path: $0, size: .wardrobe) })
                ?? source.legacyData.flatMap({
                    ImageStore.downsample(data: $0, maxPixelSize: ImageStore.Miniature.wardrobe.rawValue)
                })
        else { return nil }

        let image = styled(photo, isDark: isDark)
        // The stand-in for a photo that is still downloading isn't kept.
        if main != nil || source.imagePath == nil {
            let cost = Int(image.size.width * image.scale * image.size.height * image.scale) * 4
            cache.setObject(image, forKey: cacheKey(source, isDark: isDark), cost: cost)
        }
        return image
    }

    private static func styled(_ photo: UIImage, isDark: Bool) -> UIImage {
        let size = CGSize(width: photo.size.width * photo.scale, height: photo.size.height * photo.scale)
        let margin = (max(size.width, size.height) * 0.04).rounded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let canvas = CGSize(width: size.width + margin * 2, height: size.height + margin * 2)
        let isCutout = GarmentPhotoFraming.isCutout(photo)
        return UIGraphicsImageRenderer(size: canvas, format: format).image { renderer in
            let rect = CGRect(origin: CGPoint(x: margin, y: margin), size: size)
            if !isCutout {
                // A photo that was never cut out stays a rounded picture.
                UIBezierPath(roundedRect: rect, cornerRadius: min(size.width, size.height) * 0.07).addClip()
            } else if isDark {
                // A thin light edge, so black clothes don't sink into a dark background.
                renderer.cgContext.setShadow(offset: .zero, blur: margin * 0.45,
                                             color: UIColor.white.withAlphaComponent(0.7).cgColor)
            } else {
                renderer.cgContext.setShadow(offset: CGSize(width: 0, height: margin * 0.35), blur: margin * 0.9,
                                             color: UIColor.black.withAlphaComponent(0.28).cgColor)
            }
            photo.draw(in: rect)
        }
    }
}

// MARK: - View

struct WardrobePhoto: View {
    let source: WardrobePhotoLoader.Source
    var isUnavailable = false

    private struct TaskID: Hashable {
        let source: WardrobePhotoLoader.Source
        let isDark: Bool
    }

    @State private var image: UIImage?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            if let image = image ?? WardrobePhotoLoader.cached(source, isDark: isDark) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .opacity(isUnavailable ? 0.4 : 1)
                    .overlay(alignment: .topLeading) {
                        if isUnavailable { unavailableBadge }
                    }
                    .transition(.opacity)
            } else {
                Image(systemName: source.icon)
                    .font(.title2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: TaskID(source: source, isDark: isDark)) {
            let source = source
            let isDark = isDark
            let loaded = await Task.detached(priority: .userInitiated) {
                WardrobePhotoLoader.load(source, isDark: isDark)
            }.value
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion || image != nil ? nil : .easeOut(duration: 0.15)) { image = loaded }
        }
    }

    private var unavailableBadge: some View {
        Image(systemName: "moon.zzz.fill")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(6)
            .background(.regularMaterial, in: Circle())
    }
}
