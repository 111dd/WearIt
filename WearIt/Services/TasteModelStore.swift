import Foundation
import SwiftData
import os

/// Keeps each profile's taste model: trains it in the background from the decision log,
/// examines it against the current recommender, and hands it to the planner only while it
/// wins. Also holds the looks shown lately, for variety. Everything stays on the device.
final class TasteModelStore: @unchecked Sendable {
    struct Entry: Codable, Sendable, Equatable {
        var model = TasteModel()
        var trial = TasteTrial()
        /// The model is ahead and may adjust recommendations.
        var isActive = false
        var decisionCount = 0
        var trainedAt = Date()
    }

    static let shared = TasteModelStore(fileURL: FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask
    )[0].appendingPathComponent("WearItTasteModel/models.json"))

    private let fileURL: URL
    private let logger = Logger(subsystem: "com.dordavid.WearIt", category: "TasteModel")
    private let lock = NSLock()
    private var entries: [UUID: Entry] = [:]
    private var recent: [UUID: [RecentLook]] = [:]
    private var isLoaded = false
    private var isTraining = false
    /// A correction made while training must not be lost.
    private var needsAnotherPass = false
    private var trainedLogBytes: Int?
    /// Changes on reset, so training that started before a delete can't bring data back.
    private var generation = UUID()

    init(fileURL: URL) { self.fileURL = fileURL }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    // MARK: Reading

    func entry(profileID: UUID?) -> Entry? {
        guard let profileID else { return nil }
        return locked { entries[profileID] }
    }

    func recentLooks(profileID: UUID) -> [RecentLook] { locked { recent[profileID] ?? [] } }

    /// Loads the saved models (once) and the looks shown lately, off the main thread.
    func prepare() async {
        let session = locked { generation }
        await Task.detached(priority: .userInitiated) { [self] in
            if !locked({ isLoaded }) {
                let decoder = JSONDecoder()
                let saved = (try? Data(contentsOf: fileURL)).flatMap { try? decoder.decode([UUID: Entry].self, from: $0) }
                locked {
                    guard generation == session, !isLoaded else { return }
                    entries = (saved ?? [:]).merging(entries) { $1 }
                    isLoaded = true
                }
            }
            guard let exposures = try? ExposureLog.shared.snapshot() else { return }
            let cutoff = Date().addingTimeInterval(-Double(LookRotation.windowDays + 7) * 86_400)
            var looks: [UUID: [RecentLook]] = [:]
            // Looks the user put together are their choice, not the app repeating itself.
            for exposure in exposures.records
            where exposure.firstShownAt >= cutoff && exposure.evidence == .visibleDwell && exposure.origin != .manual {
                looks[exposure.profileID, default: []].append(
                    RecentLook(day: exposure.plannedDay, garmentIDs: Set(exposure.slots.values)))
            }
            locked { if generation == session { recent = looks } }
        }.value
    }

    // MARK: Training

    /// Trains again when there are new decisions (or `force`). Cheap when there are none.
    @MainActor
    func refresh(context: ModelContext, force: Bool = false) async {
        guard let profileID = CurrentUser.activeProfile(in: context, createIfNeeded: false)?.id,
              locked({
                  guard !isTraining else {
                      if force { needsAnotherPass = true }
                      return false
                  }
                  isTraining = true
                  return true
              }) else { return }
        await trainOnce(profileID: profileID, context: context, force: force)
        while locked({
            defer { needsAnotherPass = false }
            if !needsAnotherPass { isTraining = false }
            return needsAnotherPass
        }) {
            await trainOnce(profileID: profileID, context: context, force: true)
        }
    }

    @MainActor
    private func trainOnce(profileID: UUID, context: ModelContext, force: Bool) async {
        await prepare()
        let session = locked { generation }
        let bytes = await Task.detached(priority: .utility) { DecisionLog.shared.byteCount() }.value
        guard bytes > 0, force || locked({ trainedLogBytes }) != bytes else { return }

        let wardrobe = ((try? context.fetch(FetchDescriptor<Garment>())) ?? []).map { ($0.id, $0.category.rawValue) }
        let muted = Self.muted(profileID: profileID)
        let previous = entry(profileID: profileID)
        let trained = await Task.detached(priority: .utility) { () -> Entry? in
            guard let log = try? DecisionLog.shared.snapshot() else { return nil }
            let decisions = log.decisions.filter { $0.profileID == profileID }
            // A few more taps don't change a model; wait until there is something to learn.
            if !force, let previous, abs(decisions.count - previous.decisionCount) < 5 { return nil }
            let options = TasteFeatures.Options(neighbors: Self.lookAlikes(wardrobe), muted: muted)
            return Self.train(decisions, options: options, wasActive: previous?.isActive ?? false)
        }.value
        locked { trainedLogBytes = bytes }
        guard let trained else { return }
        let snapshot: [UUID: Entry]? = locked {
            guard generation == session else { return nil }
            entries[profileID] = trained
            return entries
        }
        if let snapshot { save(snapshot, session: session) }
    }

    static func train(_ decisions: [LookDecision], options: TasteFeatures.Options, wasActive: Bool) -> Entry {
        let set = TasteModel.TrainingSet(TasteModel.examples(decisions, options: options))
        let trial = TasteTrial.run(decisions, set: set, options: options)
        return Entry(
            model: TasteModel.train(set, options: options),
            trial: trial,
            isActive: trial.passes(wasActive: wasActive),
            decisionCount: decisions.count,
            trainedAt: Date()
        )
    }

    /// Pieces of the same category whose photos look alike share what is learned about them.
    private static func lookAlikes(_ wardrobe: [(id: UUID, category: String)]) -> [UUID: [TasteFeatures.Neighbor]] {
        guard !GarmentVisualSimilarity.shared.isEmpty else { return [:] }
        var result: [UUID: [TasteFeatures.Neighbor]] = [:]
        for group in Dictionary(grouping: wardrobe, by: \.category).values {
            for piece in group {
                let alike = group.compactMap { other -> TasteFeatures.Neighbor? in
                    guard other.id != piece.id,
                          let similarity = GarmentVisualSimilarity.shared.similarity(piece.id, other.id),
                          similarity >= 0.6 else { return nil }
                    return TasteFeatures.Neighbor(id: other.id, weight: similarity * similarity)
                }
                let closest = alike.sorted { ($0.weight, $0.id.uuidString) > ($1.weight, $1.id.uuidString) }.prefix(3)
                if !closest.isEmpty { result[piece.id] = Array(closest) }
            }
        }
        return result
    }

    private func save(_ entries: [UUID: Entry], session: UUID) {
        Task.detached(priority: .utility) { [self] in
            do {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(entries)
                // Inside the lock: a reset either comes first and stops this, or deletes the file after it.
                try locked {
                    Result { if generation == session { try data.write(to: fileURL, options: .atomic) } }
                }.get()
            } catch {
                logger.error("Taste model save failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: Corrections and reset

    private static func mutedKey(_ profileID: UUID) -> String { "tasteModel.muted.\(profileID.uuidString)" }

    static func muted(profileID: UUID) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: mutedKey(profileID)) ?? [])
    }

    static func setMuted(_ name: String, _ isMuted: Bool, profileID: UUID) {
        var names = muted(profileID: profileID)
        if isMuted { names.insert(name) } else { names.remove(name) }
        UserDefaults.standard.set(names.sorted(), forKey: mutedKey(profileID))
    }

    /// Forgets everything learned (all profiles, or one). The caller also clears the log.
    func reset(profileID: UUID? = nil) throws {
        try locked {
            Result {
                generation = UUID()
                trainedLogBytes = nil
                if let profileID {
                    if !isLoaded, let data = try? Data(contentsOf: fileURL) {
                        entries = (try? JSONDecoder().decode([UUID: Entry].self, from: data)) ?? [:]
                    }
                    entries[profileID] = nil
                    recent[profileID] = nil
                    UserDefaults.standard.removeObject(forKey: Self.mutedKey(profileID))
                } else {
                    entries = [:]
                    recent = [:]
                }
                isLoaded = true
                guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
                if entries.isEmpty {
                    try FileManager.default.removeItem(at: fileURL)
                } else {
                    try JSONEncoder().encode(entries).write(to: fileURL, options: .atomic)
                }
            }
        }.get()
    }
}
