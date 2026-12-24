//
//  ShopImpressionLog.swift
//  WearIt
//
//  The days on which each For You product was really on screen. A pick that keeps being seen
//  without a reaction gives up its place (`ShopPersonalSelection`). UserDefaults only, like
//  `ShopFeedbackStore`: nothing here syncs or leaves the device.
//

import Foundation

/// Not observable on purpose: recording that a card was seen must not redraw or re-rank the list.
@MainActor
final class ShopImpressionLog {
    static let shared = ShopImpressionLog()

    /// Seen on this many different days with no open or save since: the pick rests.
    nonisolated static let staleDays = 5
    /// Only days this recent count.
    nonisolated static let windowDays = 30
    private static let key = "shop.impressions.v1"
    private static let productLimit = 600

    /// Product id → ascending local day numbers.
    private var days: [String: [Int]]

    private init() {
        let stored = UserDefaults.standard.data(forKey: Self.key)
        days = stored.flatMap { try? JSONDecoder().decode([String: [Int]].self, from: $0) } ?? [:]
    }

    /// Whole local days since 1970, so "a different day" follows the user's own midnight.
    nonisolated static func dayNumber(_ date: Date, timeZone: TimeZone = .current) -> Int {
        let seconds = date.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: date))
        return Int((seconds / 86_400).rounded(.down))
    }

    /// Called once a card has really been visible; at most one entry per product and day.
    func recordSeen(_ productID: String, now: Date = Date()) {
        let today = Self.dayNumber(now)
        var list = days[productID] ?? []
        guard list.last != today else { return }
        list.append(today)
        days[productID] = list.filter { $0 > today - Self.windowDays }
        if days.count > Self.productLimit {
            let oldest = days.sorted { ($0.value.last ?? 0) < ($1.value.last ?? 0) }
                .prefix(days.count - Self.productLimit).map(\.key)
            for id in oldest { days[id] = nil }
        }
        if let data = try? JSONEncoder().encode(days) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    func isStale(_ productID: String, lastReaction: Date?, now: Date = Date()) -> Bool {
        Self.isStale(seenDays: days[productID] ?? [], lastReactionDay: lastReaction.map { Self.dayNumber($0) },
            today: Self.dayNumber(now))
    }

    /// Counts days after the last open or save. Today never counts, so a pick is replaced
    /// between visits and never while the user is looking at it.
    nonisolated static func isStale(seenDays: [Int], lastReactionDay: Int?, today: Int) -> Bool {
        let counted = seenDays.filter { day in
            day < today && day > today - windowDays && day > (lastReactionDay ?? Int.min)
        }
        return Set(counted).count >= staleDays
    }

    /// Clear the in-memory days too when the account's defaults are deleted.
    func reset() {
        days = [:]
        UserDefaults.standard.removeObject(forKey: Self.key)
    }
}
