import Foundation
import SwiftData
import UIKit

@Model
final class Garment {
    // MARK: - Identity
    var id: UUID = Foundation.UUID()

    // MARK: - Core Classification (Structured)
    var category: Category = Category.top
    var itemType: ItemType?
    var brand: String?
    
    // MARK: - Color Tags (Multi-select)
    /// New structured color tags. Optional for migration compatibility.
    var colorTags: [ColorTag]?
    
    // MARK: - Legacy Fields (for backward compatibility)
    /// Legacy name field - migrated to userTitleOverride
    var legacyName: String?
    /// Legacy colors as strings
    var legacyColors: [String]?
    
    // MARK: - Title System
    /// User-provided title override. If set, this is displayed instead of auto-generated title.
    var userTitleOverride: String?
    
    // MARK: - Optional Tags
    var materialTags: [MaterialTag]?
    var patternTag: PatternTag?
    var styleTags: [StyleTag]?
    var fitTag: FitTag?
    var sizeOption: SizeOption?
    var layerRole: LayerRole?
    var weatherTags: [WeatherSuitability]?
    var occasionTags: [OccasionTag]?
    
    // MARK: - Season & Temperature
    /// Legacy single label. Still written (older app versions, type defaults, AI);
    /// read seasons through `seasons`.
    var seasonSuitability: SeasonSuitability?
    /// Explicit multi-season choice (`SeasonSuitability` raw values). nil = derive from
    /// the legacy label. Optional and additive for CloudKit.
    var seasonsRaw: [String]?
    var minTempC: Double?
    var maxTempC: Double?

    // MARK: - Attributes (User-rated)
    var warmth: Int = 3          // 1..5
    /// Optional user corrections; nil means automatic. Additive/CloudKit-safe.
    var thermalWarmthOverride: Int?
    var thermalBreathabilityOverride: Int?
    var formality: Int = 3       // 1..5
    var loveScore: Int = 50      // 0..100
    /// Sleeve length the user confirmed (`SleeveLength` raw value); nil = derived from the type.
    var sleeveLengthRaw: String?
    /// Situations the user said the item is / is not for (`GarmentOccasion` raw values).
    var occasionFitsRaw: [String]?
    var occasionNotFitsRaw: [String]?

    // MARK: - Image Storage
    var imagePath: String?
    var thumbnailPath: String?
    var originalImagePath: String?
    var additionalImagePaths: [String]?
    /// Per-photo roles and source paths. Optional JSON for additive CloudKit compatibility.
    var photoMetadataRaw: String?
    var imageData: Data?  // Legacy

    // MARK: - AI Metadata (Phase 3 - unused in Phase 1)
    var aiSuggestedCategory: Category?
    var aiSuggestedItemType: ItemType?
    var aiSuggestedColors: [ColorTag]?
    var aiConfidence: Float?
    var aiProcessedAt: Date?

    /// Provenance: attribute fields filled by defaults/AI enrichment rather
    /// than by the user (keys from `ItemTypeDefaults.FieldKey`). A manual edit
    /// removes the key, making the user's value authoritative. Lets future
    /// consumers (e.g. shopping recommendations) weight data reliability.
    var aiEnrichedFieldsRaw: [String]?

    // MARK: - Usage/Meta
    var isFavorite: Bool = false
    var isWorn: Bool = false
    var lastWorn: Date?
    var timesWorn: Int = 0
    var isBlocked: Bool = false
    var unavailableUntil: Date?
    var createdAt: Date?
    var notes: String?

    // Purchase facts are separate from creation time and photo-source metadata.
    var shopProductID: String?
    var shopProductURL: String?
    var purchasedAt: Date?
    var purchaseStore: String?
    /// What the user paid, for cost per wear. Optional and additive for CloudKit.
    var purchasePrice: Double?
    /// ISO code from the shop. nil = the device's own currency.
    var purchaseCurrency: String?
    /// appConfirmation / manual; reserved for a future user-reviewed receipt import.
    var purchaseSourceRaw: String?
    @Attribute(.externalStorage) var purchaseReceiptData: Data?
    
    // MARK: - Migration Flag
    var migrationVersion: Int?

    // MARK: - Ownership
    var ownerID: UUID? = nil
    var outfitIDs: [UUID] = []
    /// Legacy (migration-only): stored outfit IDs as strings
    var outfitIDStrings: [String] = []

    // MARK: - Computed Properties

    /// The currency `purchasePrice` is written in.
    @Transient
    var priceCurrency: String {
        purchaseCurrency ?? Locale.current.currency?.identifier ?? "ILS"
    }
    
    /// Safe accessor for colorTags that handles nil (legacy data)
    @Transient
    var safeColorTags: [ColorTag] {
        get {
            // Once colorTags has been written (even as empty), it is authoritative.
            if let tags = colorTags {
                return tags
            }
            // Legacy-only records: convert string colors once for display/scoring.
            if let legacy = legacyColors {
                return legacy.compactMap { colorString in
                    ColorTag.allCases.first { $0.title.lowercased() == colorString.lowercased() }
                }
            }
            return []
        }
        set {
            colorTags = newValue
            // Prevent cleared colors from resurrecting via legacy fallback.
            legacyColors = nil
        }
    }
    
    /// The display title for this garment
    @Transient
    var displayTitle: String {
        // 1. Check for explicit user override
        if let override = userTitleOverride, !override.isEmpty {
            return override
        }
        // 2. Check for legacy name (from old data)
        if let legacy = legacyName, !legacy.isEmpty {
            return legacy
        }
        // 3. Generate title from structured fields
        return autoGeneratedTitle
    }
    
    /// Auto-generated title based on structured fields
    @Transient
    var autoGeneratedTitle: String {
        var parts: [String] = []
        
        // 1. Primary color
        if let primaryColor = safeColorTags.first {
            parts.append(primaryColor.title)
        }
        
        // 2. Item type (or category fallback)
        if let type = itemType {
            parts.append(type.title.lowercased())
        } else {
            parts.append(category.title.lowercased())
        }
        
        // Join color + type
        var title = parts.joined(separator: " ")
        
        // Capitalize first letter
        if let first = title.first {
            title = first.uppercased() + title.dropFirst()
        }
        
        // 3. Brand suffix
        if let brand = brand, !brand.isEmpty {
            title += " — \(brand)"
        }
        
        // Fallback if completely empty
        if title.trimmingCharacters(in: .whitespaces).isEmpty {
            return "Garment"
        }
        
        return title
    }
    
    /// Legacy name accessor for backward compatibility
    @Transient
    var name: String {
        get { displayTitle }
        set {
            userTitleOverride = newValue
            // Clear legacy name once user explicitly sets a new name
            legacyName = nil
        }
    }
    
    /// Legacy colors accessor (converts string array to/from ColorTags)
    @Transient
    var colors: [String] {
        get { safeColorTags.map { $0.title.lowercased() } }
        set {
            colorTags = newValue.compactMap { colorString in
                ColorTag.allCases.first { $0.title.lowercased() == colorString.lowercased() }
            }
            // Also store as legacy for safety
            legacyColors = newValue
        }
    }

    /// Synchronous full-resolution image accessor for compatibility paths.
    /// Do **not** call from SwiftUI `body` or grid-cell render paths — use
    /// `ImageStore.loadThumbnail` / async `.task` loaders instead.
    @Transient
    var resolvedImage: UIImage? {
        if let p = imagePath, let img = ImageStore.loadImage(path: p) { return img }
        if let d = imageData { return UIImage(data: d) }
        return nil
    }
    
    /// Effective temperature range (user-set or default from warmth)
    @Transient
    var effectiveTempRange: (min: Double, max: Double) {
        if let min = minTempC, let max = maxTempC {
            return (min, max)
        }
        // Default based on warmth (always works, even for legacy data)
        return Self.defaultTempRange(forWarmth: recommendationWarmth)
    }

    @Transient
    var thermalProfile: GarmentThermalProfile {
        GarmentThermalProfile(
            warmth: warmth, itemType: itemType, materials: materialTags ?? [],
            fit: fitTag, weatherTags: weatherTags ?? [], estimatedFields: aiEnrichedFields,
            warmthOverride: thermalWarmthOverride,
            breathabilityOverride: thermalBreathabilityOverride
        )
    }

    @Transient
    var recommendationWarmth: Int { Int(thermalProfile.insulation.rounded()) }
    
    /// Check if garment is suitable for a given temperature
    func isSuitableFor(temperature: Double) -> Bool {
        let range = effectiveTempRange
        return temperature >= range.min && temperature <= range.max
    }
    
    /// Default temperature ranges based on warmth level
    static func defaultTempRange(forWarmth warmth: Int) -> (min: Double, max: Double) {
        switch warmth {
        case 1: return (22, 40)   // Very light - hot weather
        case 2: return (18, 30)   // Light
        case 3: return (12, 24)   // Medium
        case 4: return (5, 18)    // Warm
        case 5: return (-5, 12)   // Very warm - cold weather
        default: return (10, 25)
        }
    }
    
    /// Seasons this garment suits (subset of `SeasonSuitability.concrete`); empty = unknown.
    /// An explicit choice wins. Otherwise the legacy label is used as-is when the user set
    /// it, and widened by warmth when defaults/AI filled it, so nothing needs re-tagging.
    @Transient
    var seasons: Set<SeasonSuitability> {
        get {
            if let raw = seasonsRaw {
                return Set(raw.compactMap(SeasonSuitability.init(rawValue:)).flatMap(\.expanded))
            }
            guard let label = seasonSuitability else { return [] }
            if (aiEnrichedFieldsRaw ?? []).contains(ItemTypeDefaults.FieldKey.season) {
                return SeasonSuitability.automatic(label: label, warmth: warmth, itemType: itemType)
            }
            return label.expanded
        }
        set {
            let real = SeasonSuitability.concrete.filter(newValue.contains)
            seasonsRaw = real.isEmpty ? nil : real.map(\.rawValue)
            seasonSuitability = SeasonSuitability.legacyLabel(for: Set(real))
        }
    }

    /// Check if this garment needs migration
    @Transient
    var needsMigration: Bool {
        migrationVersion == nil || migrationVersion! < 2
    }
    
    /// Check if garment is currently unavailable (blocked or temporarily unavailable)
    @Transient
    var isCurrentlyUnavailable: Bool {
        if isBlocked { return true }
        if let until = unavailableUntil, until > Date() { return true }
        return false
    }

    // MARK: - Enrichment provenance

    /// Fields whose values came from defaults/AI enrichment (not the user).
    @Transient
    var aiEnrichedFields: Set<String> {
        Set(aiEnrichedFieldsRaw ?? [])
    }

    /// Record that enrichment (defaults or AI) filled these fields.
    func markEnriched(_ fields: [String]) {
        guard !fields.isEmpty else { return }
        aiEnrichedFieldsRaw = Array(aiEnrichedFields.union(fields)).sorted()
    }

    /// Record a manual edit — the user's value becomes authoritative and
    /// enrichment must never overwrite it again.
    func markUserEdited(_ field: String) {
        guard var fields = aiEnrichedFieldsRaw, fields.contains(field) else { return }
        fields.removeAll { $0 == field }
        aiEnrichedFieldsRaw = fields.isEmpty ? nil : fields
    }
    
    /// Mark garment as unavailable
    func markUnavailable(until: Date? = nil, reason: String? = nil) {
        if let until = until {
            unavailableUntil = until
        } else {
            isBlocked = true
        }
        if let reason = reason {
            notes = (notes ?? "") + "\n[Unavailable: \(reason)]"
        }
    }
    
    /// Mark garment as available again
    func markAvailable() {
        isBlocked = false
        unavailableUntil = nil
    }
    
    /// Perform one-time migration of legacy fields
    func migrateIfNeeded() {
        guard needsMigration else { return }
        
        // Migrate legacy colors to colorTags
        if colorTags == nil || colorTags!.isEmpty {
            if let legacy = legacyColors, !legacy.isEmpty {
                colorTags = legacy.compactMap { colorString in
                    ColorTag.allCases.first { $0.title.lowercased() == colorString.lowercased() }
                }
            }
        }
        
        // Auto-derive season from warmth if not set
        if seasonSuitability == nil {
            switch warmth {
            case 1...2: seasonSuitability = .summer
            case 3: seasonSuitability = .transitional
            case 4...5: seasonSuitability = .winter
            default: seasonSuitability = .allSeason
            }
        }
        
        migrationVersion = 2
    }

    // MARK: - Init
    init(
        id: UUID? = nil,
        category: Category? = nil,
        itemType: ItemType? = nil,
        brand: String? = nil,
        colorTags: [ColorTag]? = nil,
        legacyName: String? = nil,
        legacyColors: [String]? = nil,
        userTitleOverride: String? = nil,
        materialTags: [MaterialTag]? = nil,
        patternTag: PatternTag? = nil,
        styleTags: [StyleTag]? = nil,
        fitTag: FitTag? = nil,
        sizeOption: SizeOption? = nil,
        layerRole: LayerRole? = nil,
        weatherTags: [WeatherSuitability]? = nil,
        occasionTags: [OccasionTag]? = nil,
        seasonSuitability: SeasonSuitability? = nil,
        minTempC: Double? = nil,
        maxTempC: Double? = nil,
        warmth: Int = 3,
        formality: Int = 3,
        loveScore: Int = 50,
        imagePath: String? = nil,
        thumbnailPath: String? = nil,
        originalImagePath: String? = nil,
        additionalImagePaths: [String]? = nil,
        imageData: Data? = nil,
        aiSuggestedCategory: Category? = nil,
        aiSuggestedItemType: ItemType? = nil,
        aiSuggestedColors: [ColorTag]? = nil,
        aiConfidence: Float? = nil,
        aiProcessedAt: Date? = nil,
        isFavorite: Bool = false,
        isWorn: Bool = false,
        lastWorn: Date? = nil,
        timesWorn: Int = 0,
        isBlocked: Bool = false,
        unavailableUntil: Date? = nil,
        createdAt: Date? = nil,
        notes: String? = nil,
        migrationVersion: Int? = 2,
        ownerID: UUID? = nil,
        outfitIDs: [UUID] = [],
        legacyOutfitIDStrings: [String] = []
    ) {
        self.id = id ?? Foundation.UUID()
        self.category = category ?? Category.top
        self.itemType = itemType
        self.brand = brand
        self.colorTags = colorTags
        self.legacyName = legacyName
        self.legacyColors = legacyColors
        self.userTitleOverride = userTitleOverride
        self.materialTags = materialTags
        self.patternTag = patternTag
        self.styleTags = styleTags
        self.fitTag = fitTag
        self.sizeOption = sizeOption
        self.layerRole = layerRole
        self.weatherTags = weatherTags
        self.occasionTags = occasionTags
        self.seasonSuitability = seasonSuitability
        self.minTempC = minTempC
        self.maxTempC = maxTempC
        self.warmth = warmth
        self.formality = formality
        self.loveScore = loveScore
        self.imagePath = imagePath
        self.thumbnailPath = thumbnailPath
        self.originalImagePath = originalImagePath
        self.additionalImagePaths = additionalImagePaths
        self.imageData = imageData
        self.aiSuggestedCategory = aiSuggestedCategory
        self.aiSuggestedItemType = aiSuggestedItemType
        self.aiSuggestedColors = aiSuggestedColors
        self.aiConfidence = aiConfidence
        self.aiProcessedAt = aiProcessedAt
        self.isFavorite = isFavorite
        self.isWorn = isWorn
        self.lastWorn = lastWorn
        self.timesWorn = timesWorn
        self.isBlocked = isBlocked
        self.unavailableUntil = unavailableUntil
        self.createdAt = createdAt ?? Foundation.Date()
        self.notes = notes
        self.migrationVersion = migrationVersion
        self.ownerID = ownerID
        self.outfitIDs = outfitIDs
        self.outfitIDStrings = legacyOutfitIDStrings
    }
}
