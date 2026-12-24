import Foundation
import SwiftData

/// One garment's past, for its own page: the looks it was worn in and what for.
struct GarmentWearHistory: Equatable {
    struct Look: Identifiable, Hashable {
        let day: Date
        let garmentIDs: [UUID]

        var id: String { "\(day.timeIntervalSince1970)|\(garmentIDs.map(\.uuidString).joined(separator: ","))" }
    }

    /// Newest first. The same pieces worn again count once, on the last day.
    var looks: [Look] = []
    var occasionCounts: [GarmentOccasion: Int] = [:]

    static func looks(from worn: [Look], limit: Int = 10) -> [Look] {
        var seen: Set<Set<UUID>> = []
        let newestFirst = worn.sorted { $0.day > $1.day }
        return Array(newestFirst.filter { look in
            let pieces = Set(look.garmentIDs)
            // A single piece says nothing about how it was worn.
            return pieces.count > 1 && seen.insert(pieces).inserted
        }.prefix(limit))
    }

    /// Every wear event is decoded to find the garment's own, so this runs off-main.
    static func load(for garmentID: UUID, in container: ModelContainer) async -> GarmentWearHistory {
        await Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            let events = ((try? context.fetch(FetchDescriptor<WearEvent>())) ?? []).filter {
                $0.source != .calendarBlock && $0.garmentIDs.contains(garmentID)
            }
            return GarmentWearHistory(
                looks: looks(from: events.map { Look(day: $0.date, garmentIDs: $0.garmentIDs) }),
                occasionCounts: GarmentOccasionProfile.wearCounts(from: events)[garmentID] ?? [:]
            )
        }.value
    }
}
