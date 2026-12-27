import SwiftUI
import UIKit

//
//  WardrobePhoto.swift
//  WearIt
//
//  A garment on its tile, or without a frame on its own page. The shadow is drawn
//  into the image off-main: a live shadow on every cutout would be recomputed
//  while scrolling.
//

/// The same tile for every item, on every rail and in the grid: a cutout lies on it, a photo
/// with a background fills it.
enum WardrobeTile {
    static let size = CGSize(width: 112, height: 112 / GarmentPhotoFraming.tileAspect)

    /// Light in both appearances, like the background of a shop photo, so black clothes stay visible.
    static let surface = LinearGradient(colors: [Color(white: 0.97), Color(white: 0.91)], startPoint: .top, endPoint: .bottom)
}

// MARK: - Loader

enum WardrobePhotoLoader {
    /// A place on a rail or in the grid, or the large photo on the item's own page.
    enum Detail: String {
        case tile, page
    }

    final class Photo {
        let image: UIImage
        /// The background around the garment is transparent.
        let isCutout: Bool

        init(image: UIImage, isCutout: Bool) {
            self.image = image
            self.isCutout = isCutout
        }
    }

    struct Output {
        let photo: Photo?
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

    private static let cache: NSCache<NSString, Photo> = {
        let cache = NSCache<NSString, Photo>()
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
    static func cached(_ source: Source, detail: Detail, isDark: Bool) -> Photo? {
        cache.object(forKey: cacheKey(source, detail: detail, isDark: isDark))
    }

    /// Reads and decodes files.
    private static func load(_ source: Source, detail: Detail, isDark: Bool) -> Output {
        if let cached = cached(source, detail: detail, isDark: isDark) {
            return Output(photo: cached, isMissingPhoto: false)
        }
        let main = source.imagePath.flatMap { stored(path: $0, isMain: source.isMainPhoto, detail: detail) }
        let isMissing = main == nil && source.imagePath != nil
        guard let image = main
                ?? source.thumbnailPath.flatMap({ ImageStore.loadMiniature(path: $0, size: .wardrobe, isStandIn: true) })
                ?? source.legacyData.flatMap({ ImageStore.downsample(data: $0, maxPixelSize: maxPixelSize(detail)) })
        else { return Output(photo: nil, isMissingPhoto: isMissing) }

        let photo = styled(image, detail: detail, isDark: isDark)
        // The stand-in for a photo that is still downloading isn't kept.
        if !isMissing {
            let size = photo.image.size, scale = photo.image.scale
            let cost = Int(size.width * scale * size.height * scale) * 4
            cache.setObject(photo, forKey: cacheKey(source, detail: detail, isDark: isDark), cost: cost)
        }
        return Output(photo: photo, isMissingPhoto: isMissing)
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

    private static func styled(_ photo: UIImage, detail: Detail, isDark: Bool) -> Photo {
        guard GarmentPhotoFraming.isCutout(photo) else { return Photo(image: photo, isCutout: false) }
        let size = CGSize(width: photo.size.width * photo.scale, height: photo.size.height * photo.scale)
        // Room for the shadow.
        let margin = (max(size.width, size.height) * 0.04).rounded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let canvas = CGSize(width: size.width + margin * 2, height: size.height + margin * 2)
        let image = UIGraphicsImageRenderer(size: canvas, format: format).image { renderer in
            let rect = CGRect(origin: CGPoint(x: margin, y: margin), size: size)
            // A tile is light in both appearances.
            if isDark, detail == .page {
                // A thin light edge, so black clothes don't sink into a dark background.
                renderer.cgContext.setShadow(offset: .zero, blur: margin * 0.45,
                                             color: UIColor.white.withAlphaComponent(0.7).cgColor)
            } else {
                renderer.cgContext.setShadow(offset: CGSize(width: 0, height: margin * 0.35), blur: margin * 0.9,
                                             color: UIColor.black.withAlphaComponent(0.28).cgColor)
            }
            photo.draw(in: rect)
        }
        return Photo(image: image, isCutout: true)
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

    @State private var loaded: WardrobePhotoLoader.Photo?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDark: Bool { colorScheme == .dark }

    private var photo: WardrobePhotoLoader.Photo? {
        if let current = WardrobePhotoLoader.cached(source, detail: detail, isDark: isDark) ?? loaded { return current }
        // The page opens with the tile's image and sharpens a moment later.
        return detail == .page ? WardrobePhotoLoader.cached(source, detail: .tile, isDark: isDark) : nil
    }

    var body: some View {
        Group {
            switch detail {
            case .tile: tile
            case .page: frameless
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
            if detail == .page, photo != nil {
                // The tile's image is enough while the page zooms open.
                try? await Task.sleep(until: start + WardrobeNavigation.transition, clock: .continuous)
            }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion || photo != nil ? nil : .easeOut(duration: 0.15)) { loaded = output.photo }
            if output.isMissingPhoto { onMissingPhoto() }
        }
    }

    private var tile: some View {
        WardrobeTile.surface
            .overlay {
                if let photo {
                    Image(uiImage: photo.image)
                        .resizable()
                        .aspectRatio(contentMode: photo.isCutout ? .fit : .fill)
                        .padding(photo.isCutout ? DS.Spacing.xxs : 0)
                        .opacity(isUnavailable ? 0.4 : 1)
                        .transition(.opacity)
                } else {
                    // Not a semantic color: the tile is light in both appearances.
                    placeholder.foregroundStyle(Color.black.opacity(0.25))
                }
            }
            .overlay(alignment: .topLeading) {
                if isUnavailable { unavailableBadge.padding(DS.Spacing.xs) }
            }
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
    }

    private var frameless: some View {
        ZStack {
            if let photo {
                Image(uiImage: photo.image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: photo.isCutout ? 0 : DS.Radius.card, style: .continuous))
                    .transition(.opacity)
            } else {
                placeholder
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var placeholder: some View {
        Image(systemName: source.icon).font(.title2)
    }

    private var unavailableBadge: some View {
        Image(systemName: "moon.zzz.fill")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(6)
            .background(.regularMaterial, in: Circle())
    }
}
