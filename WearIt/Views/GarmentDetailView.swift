import SwiftUI
import SwiftData

/// An item's own page: the garment, how it was worn and what it is good for.
/// Editing is one tap away; opening an item no longer means opening a form.
struct GarmentDetailView: View {
    let garment: Garment
    let onEdit: () -> Void
    let onAction: (WardrobeItemAction) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var looks: [WornLook] = []
    @State private var occasionCounts: [GarmentOccasion: Int] = [:]
    @State private var visiblePhoto: String?
    @State private var showsPurchase = false

    private struct WornLook: Identifiable {
        let id: String
        let day: Date
        let look: CalendarDayLook
        let garments: [Garment]
    }

    var body: some View {
        // While the page of a deleted item slides away there is nothing left to read.
        if garment.modelContext != nil { page }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.xl) {
                photos
                VStack(alignment: .leading, spacing: DS.Spacing.xl) {
                    title
                    if garment.isCurrentlyUnavailable { unavailableNote }
                    stats
                }
                .padding(.horizontal, DS.Spacing.lg)
                if !looks.isEmpty { wornLooks }
                facts
                    .padding(.horizontal, DS.Spacing.lg)
            }
            .padding(.bottom, DS.Spacing.xl)
            .scrollsFromEmptySpace()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { buildLookButton }
        .background(alignment: .top) { tint }
        .withLocalAppBackdropPainted()
        .navigationTitle(Text(verbatim: ""))
        .compactNavBar()
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    WardrobeItemMenu(garment: garment, onAction: onAction)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel(String(localized: "photo_tool_item_actions"))
                Button(String(localized: "action_edit"), action: onEdit)
            }
        }
        .sheet(isPresented: $showsPurchase) { GarmentPurchaseView(garment: garment) }
        .task { await loadHistory() }
    }

    /// The top of the page takes a little of the garment's own color.
    @ViewBuilder private var tint: some View {
        if let color = garment.safeColorTags.first?.color {
            LinearGradient(colors: [color.opacity(0.16), color.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 460)
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }

    // MARK: - Photos

    private var photos: some View {
        let paths = garment.galleryPhotoPaths
        return VStack(spacing: DS.Spacing.sm) {
            Group {
                if paths.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 0) {
                            ForEach(paths, id: \.self) { path in
                                photo(.init(garment, photoPath: path))
                                    .containerRelativeFrame(.horizontal)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $visiblePhoto)
                } else {
                    photo(.init(garment))
                }
            }
            .containerRelativeFrame(.vertical) { height, _ in max(220, height * 0.44) }
            if paths.count > 1 { pageDots(paths) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(garment.displayTitle)
        .accessibilityAddTraits(.isImage)
    }

    private func photo(_ source: WardrobePhotoLoader.Source) -> some View {
        WardrobePhoto(source: source, detail: .page) {
            CloudKitImageSyncService.shared.ensureLocalMainImage(for: garment)
        }
        .padding(.horizontal, DS.Spacing.xxxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pageDots(_ paths: [String]) -> some View {
        let current = visiblePhoto ?? paths.first
        return HStack(spacing: 6) {
            ForEach(paths, id: \.self) { path in
                Circle()
                    .fill(Color.primary.opacity(path == current ? 0.7 : 0.2))
                    .frame(width: 6, height: 6)
            }
        }
    }

    // MARK: - Title

    private var title: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
            Text(garment.displayTitle)
                .font(.title.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let brand = garment.brand, !brand.isEmpty, !garment.displayTitle.localizedCaseInsensitiveContains(brand) {
            parts.append(brand)
        }
        if let type = garment.itemType?.title { parts.append(type) }
        if let size = garment.sizeOption?.title {
            parts.append(String(format: String(localized: "garment_page_size_format"), size))
        }
        return parts.joined(separator: " · ")
    }

    private var unavailableNote: some View {
        HStack(spacing: DS.Spacing.sm) {
            Label(unavailableText, systemImage: "moon.zzz")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(String(localized: "unavailable_mark_available")) { onAction(.makeAvailable) }
                .font(.subheadline.weight(.semibold))
        }
        .padding(DS.Spacing.md)
        .contentSurface()
    }

    private var unavailableText: String {
        guard !garment.isBlocked, let until = garment.unavailableUntil else {
            return String(localized: "unavailable_segment_unavailable")
        }
        return String(format: String(localized: "unavailable_until_format"),
                      until.formatted(.dateTime.day().month(.defaultDigits)))
    }

    // MARK: - Stats

    private var stats: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Spacing.md))
            : AnyLayout(HStackLayout(alignment: .top, spacing: DS.Spacing.sm))
        return layout {
            stat(garment.timesWorn.formatted(), String(localized: "garment_page_times_worn"))
            stat(lastWornText, String(localized: "garment_page_last_worn"))
            if let price = garment.purchasePrice {
                let isWorn = garment.timesWorn > 0
                stat(priceText(price / Double(max(1, garment.timesWorn))),
                     String(localized: isWorn ? "garment_page_per_wear" : "purchase_price"))
            } else {
                Button { showsPurchase = true } label: {
                    stat("+", String(localized: "garment_page_add_price"))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "garment_page_add_price"))
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xxxs) {
            Text(value)
                .font(.title2.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var lastWornText: String {
        guard let date = garment.lastWorn else { return String(localized: "garment_page_not_yet") }
        let isThisYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        return isThisYear
            ? date.formatted(.dateTime.day().month(.defaultDigits))
            : date.formatted(.dateTime.month(.defaultDigits).year(.twoDigits))
    }

    private func priceText(_ amount: Double) -> String {
        amount.formatted(.currency(code: garment.priceCurrency)
            .precision(.fractionLength(amount < 10 && amount.rounded() != amount ? 1 : 0)))
    }

    // MARK: - Looks

    private var wornLooks: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text(String(localized: "garment_page_looks_title"))
                .font(.headline)
                .padding(.horizontal, DS.Spacing.lg)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: DS.Spacing.sm) {
                    ForEach(looks) { worn in lookCard(worn) }
                }
                .padding(.horizontal, DS.Spacing.lg)
            }
            .frame(height: 186)
        }
    }

    private func lookCard(_ worn: WornLook) -> some View {
        VStack(spacing: DS.Spacing.xs) {
            CalendarLookThumbnail(look: worn.look, size: .card) { missing in
                for item in worn.garments where missing.contains(item.id) {
                    CloudKitImageSyncService.shared.ensureLocalMainImage(for: item)
                }
            }
            .padding(DS.Spacing.xs)
            .frame(width: 116, height: 156)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
            Text(worn.day, format: .dateTime.day().month(.defaultDigits))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            worn.day.formatted(.dateTime.day().month(.wide)) + ", " + worn.look.pieces.map(\.title).joined(separator: ", ")
        )
    }

    // MARK: - Facts

    private struct Fact: Identifiable {
        let label: String
        let value: String

        var id: String { label }
    }

    private var factRows: [Fact] {
        var rows: [Fact] = []
        func add(_ key: String.LocalizationValue, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            rows.append(Fact(label: String(localized: key), value: value))
        }
        let occasions = GarmentOccasion.allCases.filter {
            GarmentOccasionProfile.fits(garment, $0, wornFor: occasionCounts[$0] ?? 0)
        }
        add("fits_title", occasions.map(\.title).joined(separator: ", "))
        add("garment_season", SeasonSuitability.label(for: garment.seasons))
        let range = garment.effectiveTempRange
        add("garment_page_comfortable", "\u{2066}\(Int(range.min.rounded()))°–\(Int(range.max.rounded()))°\u{2069}")
        add("garment_detail_colors", garment.safeColorTags.map(\.title).joined(separator: ", "))
        add("garment_detail_fit", garment.fitTag?.title)
        add("purchase_store", garment.purchaseStore)
        add("garment_page_bought", garment.purchasedAt?.formatted(.dateTime.day().month().year()))
        add("garment_detail_notes", garment.notes)
        return rows
    }

    private var facts: some View {
        VStack(spacing: 0) {
            let rows = factRows
            ForEach(rows) { row in
                LabeledContent {
                    Text(row.value)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.trailing)
                } label: {
                    Text(row.label)
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .padding(.vertical, DS.Spacing.sm)
                if row.id != rows.last?.id { Divider() }
            }
        }
        .padding(.horizontal, DS.Spacing.md)
        .contentSurface()
    }

    // MARK: - Build a look

    private var buildLookButton: some View {
        Button {
            DS.haptic(0.6)
            NotificationCenter.default.post(name: .buildLookAroundGarment, object: nil,
                                            userInfo: ["garmentID": garment.id])
        } label: {
            Text(String(localized: "garment_page_build_look"))
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .dsPrimaryButton()
        .disabled(garment.isCurrentlyUnavailable)
        .padding(.horizontal, DS.Spacing.lg)
        .padding(.vertical, DS.Spacing.sm)
    }

    // MARK: - History

    private func loadHistory() async {
        let start = ContinuousClock.now
        let history = await GarmentWearHistory.load(for: garment.id, in: context.container)
        // Adding a section while the page zooms open lays the page out again on every frame.
        do { try await Task.sleep(until: start + WardrobeNavigation.transition, clock: .continuous) } catch { return }
        guard garment.modelContext != nil else { return }

        let ids = Array(Set(history.looks.flatMap(\.garmentIDs)))
        let pieces = (try? context.fetch(FetchDescriptor<Garment>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
        let lookup = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let worn = history.looks.compactMap { worn -> WornLook? in
            let garments = worn.garmentIDs.compactMap { lookup[$0] }
            // Pieces deleted since then can leave a look with this garment alone.
            guard garments.count > 1 else { return nil }
            return WornLook(
                id: worn.id, day: worn.day,
                look: CalendarDayLook(pieces: garments.map { .init(slot: OutfitSlot.from(garment: $0), garment: $0) }, isWorn: true),
                garments: garments
            )
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            occasionCounts = history.occasionCounts
            looks = worn
        }
    }
}
