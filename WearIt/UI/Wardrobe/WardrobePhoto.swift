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
    /// A place on a rail or in the grid, or the large photo on the item's own page.
    enum Detail: String {
        case tile, page
    }

    struct Output {
        let image: UIImage?
        /// The main photo isn't on this device yet.
        let isMissingPhoto: Bool
    }

    struct Source: Hashable {
        let garmentID: UUID
        let imagePath: String?
        let thumbnailPath: String?
        /// Only for old garments that have no photo file at all.
        let legacyData: Data?
        let icon: String
        /// Only the main photo is framed around the garment. A label or a detail stays whole.
        let isMainPhoto: Bool

        init(_ garment: Garment) {
            garmentID = garment.id
            imagePath = garment.imagePath
            thumbnailPath = garment.thumbnailPath
            legacyData = garment.imagePath == nil && garment.thumbnailPath == nil ? garment.imageData : nil
            icon = garment.category.icon
            isMainPhoto = true
        }

        /// One of the garment's other photos.
        init(_ garment: Garment, photoPath: String) {
            garmentID = garment.id
            imagePath = photoPath
            thumbnailPath = photoPath == garment.imagePath ? garment.thumbnailPath : nil
            legacyData = nil
            icon = garment.category.icon
            isMainPhoto = photoPath == garment.imagePath
        }
    }

    /// Loads one photo after the other. A fast scroll asks for dozens at once, and
    /// decoding them all together takes the cores that scrolling itself needs.
    private actor Lane {
        func load(_ source: Source, detail: Detail, isDark: Bool) -> Output? {
            // The item may have scrolled away while it waited.
            guard !Task.isCancelled else { return nil }
            return WardrobePhotoLoader.load(source, detail: detail, isDark: isDark)
        }
    }

    private static let tileLanes = [Lane(), Lane()]
    /// Its own lane, so an opened item never waits for the rails.
    private static let pageLane = Lane()

    static func photo(_ source: Source, detail: Detail, isDark: Bool) async -> Output? {
        let lane = detail == .page ? pageLane : tileLanes[Int(source.garmentID.uuid.0) % tileLanes.count]
        return await lane.load(source, detail: detail, isDark: isDark)
    }

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        // About a hundred tiles: enough to scroll back without decoding again.
        cache.totalCostLimit = 120 * 1024 * 1024
        return cache
    }()

    static func removeAll() {
        cache.removeAllObjects()
    }

    private static func cacheKey(_ source: Source, detail: Detail, isDark: Bool) -> NSString {
        "\(detail.rawValue)|\(source.garmentID.uuidString)|\(source.imagePath ?? "-")|\(source.thumbnailPath ?? "-")|\(isDark)" as NSString
    }

    /// Memory only, safe on the main thread.
    static func cached(_ source: Source, detail: Detail, isDark: Bool) -> UIImage? {
        cache.object(forKey: cacheKey(source, detail: detail, isDark: isDark))
    }

    /// Reads and decodes files.
    private static func load(_ source: Source, detail: Detail, isDark: Bool) -> Output {
        if let cached = cached(source, detail: detail, isDark: isDark) {
            return Output(image: cached, isMissingPhoto: false)
        }
        let main = source.imagePath.flatMap { stored(path: $0, isMain: source.isMainPhoto, detail: detail) }
        let isMissing = main == nil && source.imagePath != nil
        guard let photo = main
                ?? source.thumbnailPath.flatMap({ ImageStore.loadMiniature(path: $0, size: .wardrobe, isStandIn: true) })
                ?? source.legacyData.flatMap({ ImageStore.downsample(data: $0, maxPixelSize: maxPixelSize(detail)) })
        else { return Output(image: nil, isMissingPhoto: isMissing) }

        let image = styled(photo, isDark: isDark)
        // The stand-in for a photo that is still downloading isn't kept.
        if !isMissing {
            let cost = Int(image.size.width * image.scale * image.size.height * image.scale) * 4
            cache.setObject(image, forKey: cacheKey(source, detail: detail, isDark: isDark), cost: cost)
        }
        return Output(image: image, isMissingPhoto: isMissing)
    }

    private static func maxPixelSize(_ detail: Detail) -> CGFloat {
        detail == .page ? 1200 : ImageStore.Miniature.wardrobe.rawValue
    }

    private static func stored(path: String, isMain: Bool, detail: Detail) -> UIImage? {
        guard detail == .page else { return ImageStore.loadMiniature(path: path, size: .wardrobe) }
        if isMain { return ImageStore.loadGarment(path: path, maxPixelSize: maxPixelSize(detail))?.image }
        return ImageStore.fileURL(path: path)
            .flatMap { ImageStore.downsample(url: $0, maxPixelSize: maxPixelSize(detail)) }
            .map(GarmentPhotoFraming.trimmed)
    }

    private static func styled(_ photo: UIImage, isDark: Bool) -> UIImage {
        let size = CGSize(width: photo.size.width * photo.scale, height: photo.size.height * photo.scale)
        let isCutout = GarmentPhotoFraming.isCutout(photo)
        // Room for the shadow. A picture has none, and a margin would make it smaller than a cutout.
        let margin = isCutout ? (max(size.width, size.height) * 0.04).rounded() : 0
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let canvas = CGSize(width: size.width + margin * 2, height: size.height + margin * 2)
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
    var detail: WardrobePhotoLoader.Detail = .tile
    var isUnavailable = false
    /// The photo is only in iCloud so far.
    var onMissingPhoto: () -> Void = {}

    private struct TaskID: Hashable {
        let source: WardrobePhotoLoader.Source
        let isDark: Bool
    }

    @State private var loaded: UIImage?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDark: Bool { colorScheme == .dark }

    private var image: UIImage? {
        if let current = WardrobePhotoLoader.cached(source, detail: detail, isDark: isDark) ?? loaded { return current }
        // The page opens with the tile's image and sharpens a moment later.
        return detail == .page ? WardrobePhotoLoader.cached(source, detail: .tile, isDark: isDark) : nil
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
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
            if let cached = WardrobePhotoLoader.cached(source, detail: detail, isDark: isDark) {
                // Held here too, so the cache may drop it while the item is on screen.
                loaded = cached
                return
            }
            let start = ContinuousClock.now
            guard let output = await WardrobePhotoLoader.photo(source, detail: detail, isDark: isDark) else { return }
            if detail == .page, image != nil {
                // The tile's image is enough while the page zooms open.
                try? await Task.sleep(until: start + WardrobeNavigation.transition, clock: .continuous)
            }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion || image != nil ? nil : .easeOut(duration: 0.15)) { loaded = output.image }
            if output.isMissingPhoto { onMissingPhoto() }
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
