//
//  ShopFeedback.swift
//  WearIt
//
//  What the user did with shop picks (saved, opened in the shop, not for me, bought) and the small
//  logistic model that learns from it on top of `PurchaseScorer`'s wardrobe-based prior.
//  UserDefaults only: nothing here syncs or leaves the device ("Delete all my data" wipes it).
//

import Foundation

enum ShopFeedbackKind: String, Codable {
    case saved, opened, dismissed, bought

    /// Training label for the preference model.
    var label: Double {
        switch self {
        case .dismissed: return 0
        case .opened: return 0.55
        case .saved: return 1
        case .bought: return 1
        }
    }
}

/// Why a product was dismissed, when the user says. Without a reason every attribute of the
/// product shares the blame; with one, only what the user named does.
enum ShopDismissReason: String, Codable, CaseIterable, Sendable {
    case price, color, style, type, brand, alreadyOwn

    /// Prefixes of the attribute keys (`Signals.keys`) this reason is evidence against.
    /// Price and "I have one like it" say nothing against the product's look.
    var blamedPrefixes: [String] {
        switch self {
        case .color: return ["color:"]
        case .style: return ["style:", "fit:", "pattern:"]
        case .type: return ["type:"]
        case .brand: return ["brand:"]
        case .price, .alreadyOwn: return []
        }
    }
}

/// Learned on-device: which kinds of picks this user actually acts on.
struct ShopPreferenceModel: Codable {
    var weights: [Double] = []
    var bias: Double = 0
    var interactions: Int = 0

    static let learningRate = 0.15

    func predict(_ x: [Double]) -> Double {
        var s = bias
        for i in 0..<min(weights.count, x.count) { s += weights[i] * x[i] }
        return 1 / (1 + exp(-s))
    }

    mutating func learn(_ x: [Double], label: Double, weight: Double = 1) {
        if weights.count < x.count { weights += Array(repeating: 0, count: x.count - weights.count) }
        let error = label - predict(x)
        for i in 0..<x.count {
            // Light L2 so one strong reaction doesn't swamp the wardrobe prior.
            weights[i] += Self.learningRate * weight * (error * x[i] - 0.01 * weights[i])
        }
        bias += Self.learningRate * weight * error
        interactions += 1
    }
}

@MainActor
final class ShopFeedbackStore: ObservableObject {
    static let shared = ShopFeedbackStore()

    struct State: Codable {
        /// Product id → kind → when.
        var actions: [String: [ShopFeedbackKind: Date]] = [:]
        var model = ShopPreferenceModel()
        /// Saved / bought products, kept so they still show after they leave the catalog.
        var keptItems: [String: ShopCatalogItem] = [:]
        /// Optional for decoding the original v1 state. Dismissals and visits also teach attributes.
        var observedItems: [String: ShopCatalogItem]?
        /// Product id → `ShopDismissReason` raw value, for dismissals the user explained.
        /// Stored as text so a reason this version does not know cannot fail the whole decode.
        var dismissReasons: [String: String]?
    }

    @Published private(set) var state: State
    @Published private(set) var revision = 0

    private static let key = "shop.feedback.v1"
    /// "Not for me" hides a product for this long.
    private static let dismissDays: Double = 120

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode(State.self, from: data) {
            state = decoded
        } else {
            state = State()
        }
    }

    func has(_ kind: ShopFeedbackKind, _ productID: String) -> Bool {
        state.actions[productID]?[kind] != nil
    }

    func isHidden(_ productID: String, now: Date = Date()) -> Bool {
        if has(.bought, productID) { return true }
        guard let dismissed = state.actions[productID]?[.dismissed] else { return false }
        return now.timeIntervalSince(dismissed) < Self.dismissDays * 86_400
    }

    var savedIDs: [String] {
        state.actions.filter { $0.value[.saved] != nil && $0.value[.bought] == nil }
            .sorted { ($0.value[.saved] ?? .distantPast) > ($1.value[.saved] ?? .distantPast) }
            .map(\.key)
    }

    func keptItem(_ id: String) -> ShopCatalogItem? { state.keptItems[id] }

    /// The last time the user opened or saved this product, if ever.
    func lastReaction(_ productID: String) -> Date? {
        guard let actions = state.actions[productID] else { return nil }
        return [actions[.opened], actions[.saved]].compactMap { $0 }.max()
    }

    func dismissReason(_ productID: String) -> ShopDismissReason? {
        state.dismissReasons?[productID].flatMap(ShopDismissReason.init(rawValue:))
    }

    /// The answer to "why not?" after a dismissal. It narrows what that dismissal teaches.
    func setDismissReason(_ reason: ShopDismissReason, for productID: String) {
        guard state.actions[productID]?[.dismissed] != nil else { return }
        if state.dismissReasons == nil { state.dismissReasons = [:] }
        state.dismissReasons?[productID] = reason.rawValue
        persist()
    }

    /// Clear the in-memory signals too when the account's defaults are deleted.
    func reset() {
        state = State()
        revision += 1
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    /// Attribute evidence supplements the numeric model: reacting to one brand/color/type
    /// can change similar products, rather than just learning a global preference for shopping.
    struct Signals {
        var affinity: [String: Double] = [:]
        /// Bought lately, or dismissed as "I have one like it": similar products are redundant.
        var recentPurchases: [ShopProduct] = []
        /// Lowest price the user called too high, per category. A saved or bought product in
        /// that category at that price or more cancels it: the price was not the real limit.
        var priceLimits: [Category: Double] = [:]
        static let empty = Signals()

        /// Ordering only: 0 up to 15% below the limit, 0.06 at it, 0.12 from 15% above it.
        /// A sale that brings the price under the limit removes the penalty by itself.
        func pricePenalty(for product: ShopProduct) -> Double {
            guard let price = product.price, let limit = priceLimits[product.category], limit > 0 else { return 0 }
            return 0.12 * min(1, max(0, (price / limit - 0.85) / 0.3))
        }

        func recentPurchasePenalty(for product: ShopProduct) -> Double {
            let matches = recentPurchases.filter {
                $0.category == product.category && $0.itemType == product.itemType
                    && !Set($0.colors).isDisjoint(with: product.colors)
            }
            guard !matches.isEmpty else { return 0 }
            let brand = product.item.brand.map(BrandStore.normalizeBrandKey)
            return matches.contains { $0.item.brand.map(BrandStore.normalizeBrandKey) == brand && brand != nil } ? 0.3 : 0.15
        }

        func score(for product: ShopProduct) -> Double {
            let values = Self.keys(for: product).compactMap { affinity[$0] }
            guard !values.isEmpty else { return 0 }
            return values.reduce(0, +) / Double(values.count)
        }

        static func keys(for product: ShopProduct) -> [String] {
            var keys = product.colors.map { "color:\($0.rawValue)" }
            if let brand = product.item.brand { keys.append("brand:\(BrandStore.normalizeBrandKey(brand))") }
            if let type = product.itemType {
                keys.append("type:\(type.rawValue)")
            }
            keys += product.styleTags.map { "style:\($0.rawValue)" }
            if let fit = product.fit { keys.append("fit:\(fit.rawValue)") }
            if let pattern = product.pattern { keys.append("pattern:\(pattern.rawValue)") }
            return keys
        }
    }

    var signals: Signals {
        var mass: [String: Double] = [:]
        var exposure: [String: Double] = [:]
        var recentPurchases: [ShopProduct] = []
        var rejectedPrices: [Category: [Double]] = [:]
        var acceptedPrice: [Category: Double] = [:]
        let now = Date()
        for (id, actions) in state.actions {
            guard let item = state.observedItems?[id] ?? state.keptItems[id],
                  let product = ShopCatalogService.map(item, storeName: item.store) else { continue }
            let kind: ShopFeedbackKind
            if actions[.bought] != nil { kind = .bought }
            else if let dismissed = actions[.dismissed], dismissed >= (actions[.saved] ?? .distantPast) { kind = .dismissed }
            else if actions[.saved] != nil { kind = .saved }
            else { kind = .opened }
            guard let date = actions[kind] else { continue }
            let age = max(0, now.timeIntervalSince(date) / 86_400)
            if kind == .bought && age <= 90 { recentPurchases.append(product) }
            let reason = kind == .dismissed ? dismissReason(id) : nil
            if reason == .alreadyOwn && age <= 180 { recentPurchases.append(product) }
            if let price = product.price {
                if reason == .price {
                    if age <= 365 { rejectedPrices[product.category, default: []].append(price) }
                } else if kind == .bought || kind == .saved {
                    acceptedPrice[product.category] = max(acceptedPrice[product.category] ?? 0, price)
                }
            }
            let strength: Double
            switch kind {
            case .bought: strength = 3
            case .saved: strength = 2
            case .dismissed: strength = -2
            case .opened: strength = 0.15
            }
            let value = strength * pow(0.5, age / 180)
            // An explained dismissal counts only against the attribute the user named.
            let blamed = reason?.blamedPrefixes
            for key in Signals.keys(for: product) {
                if let blamed, !blamed.contains(where: { key.hasPrefix($0) }) { continue }
                mass[key, default: 0] += value
                exposure[key, default: 0] += abs(value)
            }
        }
        let affinity: [String: Double] = mass.reduce(into: [:]) { result, entry in
            result[entry.key] = entry.value / max(4, exposure[entry.key] ?? 0)
        }
        var priceLimits: [Category: Double] = [:]
        for (category, prices) in rejectedPrices {
            let accepted = acceptedPrice[category] ?? 0
            if let limit = prices.filter({ $0 > accepted }).min() { priceLimits[category] = limit }
        }
        return Signals(affinity: affinity, recentPurchases: recentPurchases, priceLimits: priceLimits)
    }

    /// Records the action and trains the model on the pick's features.
    func record(_ kind: ShopFeedbackKind, pick: PurchaseScorer.Pick) {
        let id = pick.product.id
        var actions = state.actions[id] ?? [:]
        // Train once per kind, so tapping "open" five times isn't five lessons.
        let isNew = actions[kind] == nil
        actions[kind] = Date()
        if kind == .dismissed {
            actions[.saved] = nil
            // A new dismissal is a new question; an earlier answer may no longer apply.
            state.dismissReasons?[id] = nil
        }
        state.actions[id] = actions
        if state.observedItems == nil { state.observedItems = [:] }
        state.observedItems?[id] = pick.product.item
        if kind == .saved || kind == .bought {
            state.keptItems[id] = pick.product.item
        }
        if isNew && !pick.features.isEmpty {
            state.model.learn(pick.features, label: kind.label, weight: kind == .opened ? 0.2 : 1)
        }
        // Keep snapshots bounded; action dates remain for saved/bought/hidden semantics.
        if (state.observedItems?.count ?? 0) > 400 {
            let oldest = (state.observedItems ?? [:]).keys.sorted {
                (state.actions[$0]?.values.max() ?? .distantPast) < (state.actions[$1]?.values.max() ?? .distantPast)
            }
            for stale in oldest.prefix((state.observedItems?.count ?? 0) - 400) { state.observedItems?[stale] = nil }
        }
        persist()
    }

    struct PurchaseUndo {
        let id: String
        let actions: [ShopFeedbackKind: Date]?
        let kept: ShopCatalogItem?
        let observed: ShopCatalogItem?
        let weightDelta: [Double]
        let biasDelta: Double
        let interactionDelta: Int
    }

    func recordPurchase(_ pick: PurchaseScorer.Pick) -> PurchaseUndo {
        let id = pick.id
        let previous = state
        record(.bought, pick: pick)
        let delta = state.model.weights.enumerated().map { index, weight in
            weight - (index < previous.model.weights.count ? previous.model.weights[index] : 0)
        }
        return PurchaseUndo(id: id, actions: previous.actions[id], kept: previous.keptItems[id], observed: previous.observedItems?[id],
            weightDelta: delta, biasDelta: state.model.bias - previous.model.bias,
            interactionDelta: state.model.interactions - previous.model.interactions)
    }

    func undoPurchase(_ undo: PurchaseUndo) {
        state.actions[undo.id] = undo.actions
        state.keptItems[undo.id] = undo.kept
        state.observedItems?[undo.id] = undo.observed
        for index in 0..<min(state.model.weights.count, undo.weightDelta.count) { state.model.weights[index] -= undo.weightDelta[index] }
        state.model.bias -= undo.biasDelta
        state.model.interactions = max(0, state.model.interactions - undo.interactionDelta)
        persist()
    }

    func unsave(_ productID: String) {
        state.actions[productID]?[.saved] = nil
        if state.actions[productID]?[.bought] == nil { state.keptItems[productID] = nil }
        persist()
    }

    private func persist() {
        revision += 1
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
