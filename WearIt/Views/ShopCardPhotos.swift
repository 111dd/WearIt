import SwiftUI

/// The photos of one product on its card. A swipe moves between them, a tap opens the details.
struct ShopCardPhotos: View {
    let product: ShopProduct
    let preferProductOnly: Bool
    /// The long side of the decoded photo, in pixels.
    let side: Int
    let onOpen: () -> Void

    @State private var visiblePage: Int?
    @State private var isTouched = false
    /// Which photo the first page ended up showing, so it does not come up again further on.
    @State private var firstURL: URL?

    /// The details page has the rest.
    private static let maxPages = 10

    var body: some View {
        let urls = ShopProductPhotoService.photoURLs(of: product)
        let others = Array(urls.filter { $0 != (firstURL ?? urls.first) }.prefix(Self.maxPages - 1))
        let count = others.count + 1
        let current = min(visiblePage ?? 0, count - 1)
        Color.clear
            .aspectRatio(ShopPhotoFraming.cardAspect, contentMode: .fit)
            .overlay {
                if count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(0..<count, id: \.self) { index in
                                page(index, url: index == 0 ? nil : others[index - 1], current: current)
                                    .containerRelativeFrame(.horizontal)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $visiblePage)
                    .onScrollPhaseChange { _, phase in
                        if phase != .idle { isTouched = true }
                    }
                } else {
                    page(0, url: nil, current: 0)
                }
            }
            .overlay(alignment: .bottom) {
                if count > 1 { position(current, of: count) }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(product.title + ", " + String(localized: "shop_details_title"))
            .accessibilityValue(count > 1
                ? String(format: String(localized: "shop_details_photos_format"), current + 1, count) : "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onOpen() }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: visiblePage = min(current + 1, count - 1)
                case .decrement: visiblePage = max(current - 1, 0)
                @unknown default: break
                }
            }
    }

    private func page(_ index: Int, url: URL?, current: Int) -> some View {
        ShopCardPhoto(product: product, preferProductOnly: preferProductOnly, url: url, side: side,
                      isNear: abs(index - current) <= 1, isUrgent: index == current || isTouched) { shown in
            // Once the user has moved on, a new order would swap the photo under the finger.
            if index == 0, !isTouched { firstURL = shown }
        }
    }

    private func position(_ current: Int, of count: Int) -> some View {
        Group {
            if count <= 7 {
                HStack(spacing: 5) {
                    ForEach(0..<count, id: \.self) { index in
                        Circle()
                            .fill(Color.primary.opacity(index == current ? 0.8 : 0.25))
                            .frame(width: 6, height: 6)
                    }
                }
            } else {
                Text(verbatim: "\(current + 1)/\(count)").font(.caption2.weight(.semibold)).monospacedDigit()
            }
        }
        .padding(.horizontal, DS.Spacing.xs)
        .padding(.vertical, 5)
        .background(DS.Surface.content.opacity(0.8), in: Capsule())
        .padding(.bottom, DS.Spacing.xs)
        .allowsHitTesting(false)
    }
}

/// One page: the best photo of the product, or the photo at `url`.
private struct ShopCardPhoto: View {
    let product: ShopProduct
    let preferProductOnly: Bool
    let url: URL?
    let side: Int
    /// On screen or next to it. Other pages hold no image.
    let isNear: Bool
    /// The neighbor of a card nobody touched waits, so it does not slow down the cards around it.
    let isUrgent: Bool
    let onShown: (URL) -> Void

    private struct Source: Hashable {
        let productID: String
        let url: URL?
        let firstURL: URL?
        let preferProductOnly: Bool
        let side: Int
    }
    private struct Request: Hashable {
        let source: Source
        let isNear: Bool
        let isUrgent: Bool
    }

    @State private var image: UIImage?
    @State private var isLoading = true
    /// What `image` shows, and whether nothing better is still on its way.
    @State private var shown: Source?
    @State private var isComplete = false

    private var source: Source {
        Source(productID: product.id, url: url, firstURL: product.imageURL, preferProductOnly: preferProductOnly, side: side)
    }

    var body: some View {
        ZStack {
            Color(.secondarySystemBackground)
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if isLoading {
                ProgressView()
            } else {
                Image(systemName: product.category.icon).font(.title).foregroundStyle(.secondary)
            }
        }
        .task(id: Request(source: source, isNear: isNear, isUrgent: isUrgent)) { await load() }
        // A long list of large photos would fill the memory; the service still has the recent ones.
        .onDisappear { clear() }
    }

    private func clear() {
        image = nil
        shown = nil
        isComplete = false
        isLoading = true
    }

    private func load() async {
        let source = source
        guard isNear else { clear(); return }
        if shown != source { clear() }
        guard !isComplete else { return }
        if !isUrgent { try? await Task.sleep(for: .milliseconds(1200)) }
        for attempt in 0..<2 {
            guard !Task.isCancelled else { return }
            let service = ShopProductPhotoService.shared
            let stream: AsyncStream<ShopProductPhotoService.Photo>
            if let url {
                stream = await service.images(for: url, maxSide: side, framed: true)
            } else {
                stream = await service.images(for: product, preferProductOnly: preferProductOnly, cardSide: side)
            }
            for await photo in stream {
                guard !Task.isCancelled else { return }
                image = photo.image
                shown = source
                onShown(photo.url)
            }
            guard !Task.isCancelled else { return }
            if image != nil { isComplete = true; return }
            if attempt == 0 { try? await Task.sleep(for: .seconds(3)) }
        }
        if !Task.isCancelled { isLoading = false }
    }
}
