import SwiftUI
import UIKit

//
//  CalendarLookThumbnail.swift
//  WearIt
//
//  One day's look as a tiny flat-lay in the month grid. A month holds about a
//  hundred garments, so each look is drawn off-main into a single small image
//  instead of putting every garment on screen as its own view.
//

// MARK: - Renderer

/// An actor so looks are drawn one after the other: the pieces that repeat
/// through the month are decoded once, and swiping months never piles up work.
actor CalendarLookRenderer {
    static let shared = CalendarLookRenderer()

    struct Output {
        let image: UIImage
        /// Garments whose main photo isn't on this device yet.
        let missingPhotoIDs: [UUID]
    }

    enum Size: String {
        /// A day in the month grid.
        case month
        /// A look on a garment's own page.
        case card

        /// Enough pixels for the widest place on every current screen.
        fileprivate var scale: CGFloat { self == .month ? 4 : 8 }
        fileprivate var photo: ImageStore.Miniature { self == .month ? .month : .wardrobe }
        fileprivate var maxWidth: CGFloat { self == .month ? 72 : .infinity }
    }

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        return cache
    }()

    /// Memory only, safe on the main thread.
    static func cached(_ pieces: [CalendarDayLook.Piece], size: Size) -> UIImage? {
        cache.object(forKey: cacheKey(pieces, size: size))
    }

    static func removeAll() {
        cache.removeAllObjects()
    }

    private static func cacheKey(_ pieces: [CalendarDayLook.Piece], size: Size) -> NSString {
        let parts = pieces.map { "\($0.role.rawValue):\($0.garmentID.uuidString):\($0.imagePath ?? "-"):\($0.thumbnailPath ?? "-")" }
        return ([size.rawValue] + parts).joined(separator: "|") as NSString
    }

    func render(_ pieces: [CalendarDayLook.Piece], size: Size) -> Output? {
        if let cached = Self.cached(pieces, size: size) { return Output(image: cached, missingPhotoIDs: []) }
        // The cell may have scrolled to another month while waiting its turn.
        guard !Task.isCancelled else { return nil }

        let frames = CalendarLookLayout.frames(for: pieces.map(\.role))
        var layers: [(piece: CalendarDayLook.Piece, frame: CGRect, photo: UIImage?)] = []
        var missing: [UUID] = []
        for role in CalendarDayLook.Role.allCases {
            guard let frame = frames[role], let piece = pieces.first(where: { $0.role == role }) else { continue }
            var photo = piece.imagePath.flatMap { ImageStore.loadMiniature(path: $0, size: size.photo) }
            if photo == nil {
                if piece.imagePath != nil { missing.append(piece.garmentID) }
                photo = piece.thumbnailPath.flatMap { ImageStore.loadMiniature(path: $0, size: size.photo, isStandIn: true) }
            }
            layers.append((piece, frame, photo))
        }
        guard !layers.isEmpty else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = size.scale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CalendarLookLayout.canvas, format: format).image { renderer in
            for layer in layers {
                Self.draw(layer.photo, icon: layer.piece.icon, role: layer.piece.role,
                          in: layer.frame, context: renderer.cgContext)
            }
        }
        // A look that still waits for a photo is drawn again once the photo arrives.
        if missing.isEmpty { Self.cache.setObject(image, forKey: Self.cacheKey(pieces, size: size)) }
        return Output(image: image, missingPhotoIDs: missing)
    }

    private static func draw(_ photo: UIImage?, icon: String, role: CalendarDayLook.Role,
                             in frame: CGRect, context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }

        guard let photo else {
            // Mid gray reads on both the light and the dark card.
            let symbol = UIImage(systemName: icon)?.withTintColor(.gray, renderingMode: .alwaysOriginal)
            let box = frame.insetBy(dx: frame.width * 0.2, dy: frame.height * 0.2)
            guard let symbol else { return }
            symbol.draw(in: CalendarLookLayout.fitted(symbol.size, in: box, role: role))
            return
        }

        let rect = CalendarLookLayout.fitted(photo.size, in: frame, role: role)
        if hasTransparency(photo) {
            // Keeps a white shirt visible on a white card.
            context.setShadow(offset: CGSize(width: 0, height: 0.6), blur: 1.8,
                              color: UIColor.black.withAlphaComponent(0.28).cgColor)
        } else {
            // A photo that was never cut out stays a small rounded tile.
            UIBezierPath(roundedRect: rect, cornerRadius: 3).addClip()
        }
        photo.draw(in: rect)
    }

    private static func hasTransparency(_ image: UIImage) -> Bool {
        switch image.cgImage?.alphaInfo {
        case .none?, .noneSkipFirst?, .noneSkipLast?, nil: return false
        default: return true
        }
    }
}

// MARK: - View

struct CalendarLookThumbnail: View {
    let look: CalendarDayLook
    var size: CalendarLookRenderer.Size = .month
    let onMissingPhotos: ([UUID]) -> Void

    private struct Rendered {
        let pieces: [CalendarDayLook.Piece]
        let image: UIImage
    }

    @State private var rendered: Rendered?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var image: UIImage? {
        if let cached = CalendarLookRenderer.cached(look.pieces, size: size) { return cached }
        // The grid reuses cells between months: never show the previous month's look.
        guard let rendered, rendered.pieces == look.pieces else { return nil }
        return rendered.image
    }

    /// Dark clothes need a lighter ground in dark mode. In light mode the card is enough.
    private var ground: Color {
        if image == nil { return Color.primary.opacity(0.05) }
        return colorScheme == .dark ? Color.white.opacity(0.2) : .clear
    }

    /// Planned looks step back. Dark mode needs a lighter touch or dark clothes disappear.
    private var strength: Double {
        if look.isWorn { return 1 }
        return colorScheme == .dark ? 0.6 : 0.45
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                .fill(ground)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .transition(.opacity)
            }
        }
        .aspectRatio(CalendarLookLayout.canvas.width / CalendarLookLayout.canvas.height, contentMode: .fit)
        .frame(maxWidth: size.maxWidth)
        .opacity(strength)
        .animation(reduceMotion ? nil : DS.Animation.standard, value: look.isWorn)
        .accessibilityHidden(true)
        .task(id: look.pieces) {
            let pieces = look.pieces
            if let cached = CalendarLookRenderer.cached(pieces, size: size) {
                // Held here too, so the cache may drop it while the day is on screen.
                rendered = Rendered(pieces: pieces, image: cached)
                return
            }
            guard let output = await CalendarLookRenderer.shared.render(pieces, size: size),
                  !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                rendered = Rendered(pieces: pieces, image: output.image)
            }
            if !output.missingPhotoIDs.isEmpty { onMissingPhotos(output.missingPhotoIDs) }
        }
    }
}
