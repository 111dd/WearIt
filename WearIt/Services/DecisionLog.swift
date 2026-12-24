import Foundation
import SwiftData
import os

/// Append-only file of `LookDecision`s, one JSON object per line, in Application Support.
/// Local on purpose (like `ExposureLog`): the format will still change, and a field added
/// to a CloudKit model can't be removed. Appending never rewrites the history.
/// All file access is on `queue`; no live SwiftData object crosses into it.
final class DecisionLog: @unchecked Sendable {
    struct Snapshot {
        /// In the order the decisions were made.
        var decisions: [LookDecision] = []
        /// Lines this version can't read (cut off by a crash, or from a newer version).
        var unreadableLines = 0
    }

    static let shared = DecisionLog(fileURL: FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask
    )[0].appendingPathComponent("WearItDecisionLog/decisions.jsonl"))

    private let queue = DispatchQueue(label: "com.dordavid.WearIt.decision-log", qos: .utility)
    private let fileURL: URL
    private let maximumBytes: Int
    private let logger = Logger(subsystem: "com.dordavid.WearIt", category: "DecisionLog")

    init(fileURL: URL, maximumBytes: Int = 16_000_000) {
        self.fileURL = fileURL
        self.maximumBytes = maximumBytes
    }

    func append(_ decision: LookDecision) {
        queue.async {
            do { try self.write(decision) } catch {
                self.logger.error("Decision log write failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Includes every append made before the call. A missing file is empty history;
    /// a file that can't be read throws.
    func snapshot() throws -> Snapshot {
        try queue.sync {
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return Snapshot() }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var snapshot = Snapshot()
            for line in try Data(contentsOf: fileURL).split(separator: Self.newline) {
                if let decision = try? decoder.decode(LookDecision.self, from: Data(line)) {
                    snapshot.decisions.append(decision)
                } else {
                    snapshot.unreadableLines += 1
                }
            }
            return snapshot
        }
    }

    /// Grows with every decision; unchanged means there is nothing new to learn.
    func byteCount() -> Int {
        queue.sync {
            (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
        }
    }

    /// "Start over" for one profile; others keep their history.
    func remove(profileID: UUID) throws {
        try queue.sync {
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var kept = Data()
            for line in try Data(contentsOf: fileURL).split(separator: Self.newline)
            where (try? decoder.decode(LookDecision.self, from: Data(line)))?.profileID != profileID {
                kept.append(contentsOf: line)
                kept.append(Self.newline)
            }
            try kept.write(to: fileURL, options: .atomic)
        }
    }

    /// Synchronous: appends already queued run first and are deleted with the file.
    func reset() throws {
        try queue.sync {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
        }
    }

    private static let newline = UInt8(ascii: "\n")

    private func write(_ decision: LookDecision) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        var line = try encoder.encode(decision)
        line.append(Self.newline)

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try line.write(to: fileURL, options: .atomic)
            return
        }
        let handle = try FileHandle(forUpdating: fileURL)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
            // A line cut off by a crash must not swallow this one.
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1)?.first != Self.newline {
                line.insert(Self.newline, at: line.startIndex)
            }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: line)
        if Int(end) + line.count > maximumBytes { try dropOldestHalf() }
    }

    private func dropOldestHalf() throws {
        let lines = try Data(contentsOf: fileURL).split(separator: Self.newline)
        var kept = Data()
        for line in lines.suffix(max(1, lines.count / 2)) {
            kept.append(contentsOf: line)
            kept.append(Self.newline)
        }
        try kept.write(to: fileURL, options: .atomic)
    }
}

/// Turns live models into a `LookDecision` and logs it. Changes no model, look or save.
/// Call it before the feedback is learned or love scores and wear dates move, or the
/// recorded score already contains the answer.
@MainActor
enum LookDecisionRecorder {
    /// - Parameters:
    ///   - weatherKnown: false when `ctx` holds an assumed temperature.
    ///   - scores: true only where `ctx` is the full context looks are ranked with.
    static func record(
        _ kind: LookDecision.Kind,
        source: LookDecision.Source,
        look: [OutfitSlot: UUID],
        result: [OutfitSlot: UUID]? = nil,
        offered: [UUID] = [],
        plannedDate: Date,
        ctx: RecoContext,
        weatherKnown: Bool,
        scores: Bool,
        curious: Bool? = nil,
        garment: (UUID) -> Garment?,
        modelContext: ModelContext
    ) {
        guard let profileID = ctx.profileID, !look.isEmpty || result?.isEmpty == false else { return }
        if kind.changesLook, result == nil || result == look { return }

        let recommender = AIRecommender.shared
        let ids = Set(look.values).union((result ?? [:]).values).union(offered)
        let now = Date()
        let snapshots = ids.compactMap(garment)
            .sorted { $0.id.uuidString < $1.id.uuidString }
            .map { piece in
                snapshot(piece, now: now,
                         score: scores ? recommender.score(piece, ctx: ctx, modelContext: modelContext) : nil)
            }
        let lookPieces = OutfitSlot.displayOrder.compactMap { look[$0].flatMap(garment) }

        DecisionLog.shared.append(LookDecision(
            date: now,
            profileID: profileID,
            plannedDay: LookExposure.dayKey(plannedDate, timeZone: .current),
            lookTime: ctx.lookTime.rawValue,
            kind: kind,
            source: source,
            look: slotNames(look, garment: garment),
            result: result.map { slotNames($0, garment: garment) },
            offered: offered,
            garments: snapshots,
            lookScore: scores && !lookPieces.isEmpty
                ? recommender.currentLookScore(lookPieces, ctx: ctx, modelContext: modelContext) : nil,
            context: context(ctx, weatherKnown: weatherKnown),
            curious: curious,
            modelVersion: RecoState.currentVersion
        ))
    }

    /// For places that only have the saved plan (calendar, wardrobe, widget).
    static func record(
        _ kind: LookDecision.Kind,
        source: LookDecision.Source,
        plan: DayPlan,
        lookTime: LookTime,
        look: [OutfitSlot: UUID],
        result: [OutfitSlot: UUID]? = nil,
        profile: UserProfile?,
        garment: (UUID) -> Garment?,
        modelContext: ModelContext
    ) {
        guard let profile else { return }
        let dayMean: Double? = {
            guard let high = plan.contextTempHigh, let low = plan.contextTempLow else { return nil }
            return (high + low) / 2
        }()
        let temperatureC = lookTime == .evening
            ? plan.contextEveningTemp ?? dayMean
            : dayMean ?? plan.contextAfternoonTemp ?? plan.contextTempHigh
        let ctx = RecoContext(
            desiredFormality: profile.preferredFormality,
            temperatureC: temperatureC ?? 20,
            isRaining: plan.contextWasRaining ?? false,
            now: plan.date,
            profileID: profile.id,
            warmthSensitivity: profile.warmthSensitivity,
            rainTolerance: profile.rainTolerance,
            lookTime: lookTime
        )
        record(kind, source: source, look: look, result: result, plannedDate: plan.date, ctx: ctx,
               weatherKnown: temperatureC != nil, scores: false, garment: garment, modelContext: modelContext)
    }

    /// Older looks keep a dress in the top slot; the record names it as what it is.
    private static func slotNames(_ slots: [OutfitSlot: UUID], garment: (UUID) -> Garment?) -> [String: UUID] {
        var names = Dictionary(uniqueKeysWithValues: slots.map { ($0.key.rawValue, $0.value) })
        if let top = slots[.top], garment(top)?.itemType?.isOnePiece == true {
            names[OutfitSlot.top.rawValue] = nil
            names[OutfitSlot.onePiece.rawValue] = top
        }
        return names
    }

    nonisolated static func snapshot(_ piece: Garment, now: Date, score: Double?) -> LookDecision.GarmentSnapshot {
        func days(since date: Date?) -> Int? {
            date.map { max(0, Int(now.timeIntervalSince($0) / 86_400)) }
        }
        let thermal = piece.thermalProfile
        let brand = piece.brand.map(BrandStore.normalizeBrandKey).flatMap { $0.isEmpty ? nil : $0 }
        return LookDecision.GarmentSnapshot(
            id: piece.id,
            category: piece.category.rawValue,
            itemType: piece.itemType?.rawValue,
            colors: piece.safeColorTags.map(\.rawValue),
            pattern: piece.patternTag?.rawValue,
            fit: piece.fitTag?.rawValue,
            styles: (piece.styleTags ?? []).map(\.rawValue),
            materials: (piece.materialTags ?? []).map(\.rawValue),
            brand: brand,
            formality: piece.formality,
            insulation: thermal.insulation,
            coverage: thermal.coverage,
            sleeve: piece.sleeveLength?.rawValue,
            loveScore: piece.loveScore,
            isFavorite: piece.isFavorite,
            timesWorn: piece.timesWorn,
            daysSinceWorn: days(since: piece.lastWorn),
            daysOwned: days(since: piece.createdAt),
            score: finite(score)
        )
    }

    nonisolated static func context(_ ctx: RecoContext, weatherKnown: Bool) -> LookDecision.Context {
        let feels = weatherKnown ? ctx.thermalSamples.map(\.comfortTemperatureC).filter(\.isFinite) : []
        return LookDecision.Context(
            temperatureC: weatherKnown ? finite(ctx.temperatureC) : nil,
            feelsLikeLowC: feels.min(),
            feelsLikeHighC: feels.max(),
            isRaining: weatherKnown ? ctx.isRaining : nil,
            desiredFormality: ctx.desiredFormality,
            occasion: ctx.occasionKind.rawValue,
            habitOccasion: ctx.habitOccasion.rawValue,
            isWeekend: ctx.isWeekend,
            warmthSensitivity: ctx.warmthSensitivity,
            rainTolerance: ctx.rainTolerance,
            layerChoice: ctx.layerChoice?.rawValue
        )
    }

    /// JSON has no NaN or infinity; one bad number would drop the whole decision.
    private nonisolated static func finite(_ value: Double?) -> Double? {
        value.flatMap { $0.isFinite ? $0 : nil }
    }
}
