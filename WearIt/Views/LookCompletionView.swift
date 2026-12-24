import SwiftUI
import SwiftData

/// "Complete the look": where a planned look can grow, what the wardrobe already has for it,
/// and up to three real products, each shown on the user's own pieces.
struct LookCompletionView: View {
    let look: PurchaseScorer.PlannedLookRequest

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var weather: WeatherCenter
    @ObservedObject private var catalog = ShopCatalogService.shared
    @ObservedObject private var feedback = ShopFeedbackStore.shared
    @Query private var garments: [Garment]
    @Query private var users: [UserProfile]
    @Query private var wearEvents: [WearEvent]
    @Query private var recommendationEvents: [RecommendationEvent]

    @State private var completions: [PurchaseScorer.Completion] = []
    @State private var selectedSlot: OutfitSlot?
    @State private var isMatching = true
    /// Neither chosen nor clear from past shopping.
    @State private var needsDepartment = false
    @State private var details: PurchaseScorer.Pick?
    @State private var purchaseError = false
    @State private var boughtTitle: String?

    init(look: PurchaseScorer.PlannedLookRequest) {
        self.look = look
        _wearEvents = Query(ShopPicksEngine.wearDescriptor())
        _recommendationEvents = Query(ShopPicksEngine.recommendationDescriptor())
    }

    private struct MatchKey: Equatable {
        let revision: Int
        let department: ShopDepartment?
    }

    private var profile: UserProfile? {
        CurrentUser.activeProfile(from: users, userIdentifier: AuthManager.shared.userIdentifier)
    }

    private var selected: PurchaseScorer.Completion? {
        completions.first { $0.slot == selectedSlot } ?? completions.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    lookRow
                    if needsDepartment { departmentQuestion }
                    if let boughtTitle {
                        Label("\(String(localized: "complete_look_bought")): \(boughtTitle)", systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.accentColor)
                    }
                    content
                    Text(String(localized: "complete_look_footer"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DS.Spacing.md)
                .padding(.vertical, DS.Spacing.sm)
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(String(localized: "complete_look_title"))
            .compactNavBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "action_done")) { dismiss() }
                }
            }
        }
        .withLocalAppBackdropPainted()
        .task { await catalog.refreshIfNeeded(department: profile?.shoppingPreferences.department ?? .automatic) }
        .task(id: MatchKey(revision: catalog.revision, department: profile?.shoppingPreferences.department)) { await match() }
        .sheet(item: $details) { pick in
            ShopProductDetailsView(
                pick: pick, isSaved: feedback.has(.saved, pick.id),
                onOpen: { open(pick) }, onToggleSave: { toggleSave(pick) },
                onDismiss: { details = nil; remove(pick, as: .dismissed) },
                onBought: { details = nil; buy(pick) }
            )
        }
        .alert(String(localized: "error_title"), isPresented: $purchaseError) {
            Button(String(localized: "action_ok"), role: .cancel) {}
        } message: { Text(String(localized: "shop_purchase_failed")) }
    }

    private var lookRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Spacing.xs) {
                ForEach(look.garmentIDs.compactMap(garment)) { DSGarmentThumbnail($0, size: .small) }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let selected {
            if completions.count > 1 { slotPicker }
            Text(headline(selected))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            if let owned = selected.ownedID.flatMap(garment) { ownedRow(owned) }
            ForEach(selected.suggestions) { suggestion in
                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    if let note = suggestion.note {
                        Label(noteText(note), systemImage: profile?.stylist?.character.icon ?? "sparkles")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    card(suggestion.pick)
                }
            }
        } else if isMatching || (catalog.isLoading && catalog.products.isEmpty) {
            HStack(spacing: DS.Spacing.sm) {
                ProgressView()
                Text(String(localized: "shop_loading"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DS.Spacing.xl)
        } else if catalog.products.isEmpty {
            message(icon: "bag", title: String(localized: "shop_empty_catalog"), detail: nil)
        } else {
            message(icon: "checkmark.seal", title: String(localized: "complete_look_done_title"),
                    detail: String(localized: "complete_look_done_detail"))
        }
    }

    private var slotPicker: some View {
        Picker(String(localized: "complete_look_title"), selection: Binding(
            get: { selected?.slot ?? .top }, set: { selectedSlot = $0 }
        )) {
            ForEach(completions) { Text(slotTitle($0.slot)).tag($0.slot) }
        }
        .pickerStyle(.segmented)
    }

    private var departmentQuestion: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text(String(localized: "stylist_department_question"))
                .font(.subheadline.weight(.semibold))
            Text(String(localized: "complete_look_department_detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: DS.Spacing.xs) {
                ForEach([ShopDepartment.women, .men, .all]) { option in
                    Button(option.stylistTitle) {
                        DS.haptic(0.3)
                        profile?.shoppingPreferences.department = option
                        try? context.save()
                    }
                    .buttonStyle(PlannerSuggestionActionStyle())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private func ownedRow(_ garment: Garment) -> some View {
        HStack(spacing: DS.Spacing.sm) {
            DSGarmentThumbnail(garment, size: .small)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "complete_look_owned_title"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text(garment.displayTitle)
                    .font(.subheadline.weight(.semibold))
                Text(String(localized: "complete_look_owned_detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .dsCard()
    }

    private func message(icon: String, title: String, detail: String?) -> some View {
        VStack(spacing: DS.Spacing.sm) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(.secondary)
            Text(title).font(.headline)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, DS.Spacing.xl)
    }

    private func card(_ pick: PurchaseScorer.Pick) -> some View {
        ShopPickCard(
            pick: pick,
            garments: garments,
            preferProductOnlyPhotos: profile?.shoppingPreferences.preferProductOnlyPhotos ?? true,
            isSaved: feedback.has(.saved, pick.id),
            onOpen: { open(pick) },
            onToggleSave: { toggleSave(pick) },
            onDismiss: { remove(pick, as: .dismissed) },
            onBought: { buy(pick) },
            // A completion is always a single product.
            onOpenCompanion: { _ in }, onToggleSaveCompanion: { _ in },
            onDismissCompanion: { _ in }, onBoughtCompanion: { _ in },
            isCompanionSaved: { _ in false },
            onShowDetails: { details = pick },
            onShowCompanionDetails: { _ in }
        )
    }

    // MARK: - Text

    private func garment(_ id: UUID) -> Garment? { garments.first { $0.id == id } }

    private func slotTitle(_ slot: OutfitSlot) -> String {
        slot == .onePiece ? String(localized: "taste_one_piece") : slot.allowedCategories[0].title
    }

    private func headline(_ completion: PurchaseScorer.Completion) -> String {
        let key = completion.replacedID == nil ? "complete_look_missing_format" : "complete_look_lift_format"
        return String(format: NSLocalizedString(key, comment: ""), slotTitle(completion.slot))
    }

    private func noteText(_ note: StylistRules.Note) -> String {
        let text = NSLocalizedString("stylist_note_\(note.rawValue)", comment: "")
        guard let character = profile?.stylist?.character else { return text }
        return String(format: NSLocalizedString("stylist_reason_format", comment: ""), character.title, text)
    }

    // MARK: - Actions

    @MainActor private func match() async {
        guard !catalog.products.isEmpty else {
            // Give the first load a chance to begin before saying the catalog is empty.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            isMatching = false
            return
        }
        isMatching = true
        needsDepartment = ShoppingPreferences.resolvedDepartment(
            profile: profile, garments: garments, feedback: feedback, products: catalog.products).needsChoice
        let result = await ShopPicksEngine.completions(
            for: look, products: catalog.products, garments: garments, wearEvents: wearEvents,
            recommendationEvents: recommendationEvents, forecasts: weather.forecasts, profile: profile,
            feedback: feedback, context: context
        )
        guard !Task.isCancelled else { return }
        completions = result
        isMatching = false
    }

    private func open(_ pick: PurchaseScorer.Pick) {
        DS.haptic(0.3)
        feedback.record(.opened, pick: pick)
        openURL(pick.product.url)
    }

    private func toggleSave(_ pick: PurchaseScorer.Pick) {
        DS.haptic(0.4)
        if feedback.has(.saved, pick.id) { feedback.unsave(pick.id) } else { feedback.record(.saved, pick: pick) }
    }

    private func buy(_ pick: PurchaseScorer.Pick) {
        guard !feedback.has(.bought, pick.id) else { return }
        do {
            _ = try ShopPurchaseImporter.shared.add(pick.product, profile: profile, context: context)
            boughtTitle = pick.product.title
            remove(pick, as: .bought)
        } catch { purchaseError = true }
    }

    /// Dismissed and bought products leave the list; the next ones move up on the next match.
    private func remove(_ pick: PurchaseScorer.Pick, as kind: ShopFeedbackKind) {
        DS.haptic(0.4)
        feedback.record(kind, pick: pick)
        if kind == .dismissed {
            ShopPersonalSelection.dismiss(pick.id, profileID: profile?.id,
                preferences: profile?.shoppingPreferences ?? ShoppingPreferences())
        }
        Task { await match() }
    }
}
