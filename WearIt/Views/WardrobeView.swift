import SwiftUI
import SwiftData
import UIKit

struct WardrobeView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var weather: WeatherCenter
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var searchText = ""
    @AppStorage("wardrobe.gridColumns") private var gridColumnCount = 2

    @Query(sort: \Garment.createdAt, order: .reverse) private var allGarments: [Garment]
    @Query private var wearEvents: [WearEvent]

    enum WardrobeSort: String, CaseIterable, Identifiable {
        case newest
        case oldest
        case name
        case brand
        case category
        case lastWorn

        var id: String { rawValue }

        var title: String {
            switch self {
            case .newest: return String(localized: "wardrobe_sort_newest")
            case .oldest: return String(localized: "wardrobe_sort_oldest")
            case .name: return String(localized: "wardrobe_sort_name")
            case .brand: return String(localized: "wardrobe_sort_brand")
            case .category: return String(localized: "wardrobe_sort_category")
            case .lastWorn: return String(localized: "wardrobe_sort_last_worn")
            }
        }
    }

    private enum SeasonScope {
        case current
        case all
    }
    
    // Filter States
    @State private var selectedCategory: Category? = nil
    @State private var selectedSeasons: Set<SeasonSuitability> = []
    @State private var seasonScope: SeasonScope = .current
    @State private var showTempSuitable: Bool = false
    @State private var showUnwornOnly: Bool = false
    @State private var showForgottenOnly: Bool = false
    @State private var showFilters: Bool = false

    @State private var selectedSort: WardrobeSort = .newest
    @State private var visibleGarments: [Garment] = []
    
    @State private var showDeleteAlert = false
    @State private var pendingDelete: Garment?
    @State private var currentDate: Date = Date()
    @State private var rebuildDebouncer = Debouncer(interval: 0.2)

    /// Micro-question nudge: at most one tiny data-completion question a day.
    @AppStorage("wardrobeMicroQuestionLastDay") private var microQuestionLastDay = ""
    @State private var microQuestionDismissed = false
    @State private var microQuestion: WardrobeMicroQuestion?
    /// Earliest time to ask the next "which look?" question.
    @AppStorage("tasteQuestionNextDate") private var tasteQuestionNextDate = 0.0
    @State private var tasteQuestion: TasteQuestion?

    private var forgottenCutoff: Date {
        Calendar.current.date(byAdding: .day, value: -21, to: currentDate) ?? currentDate
    }

    // Filtered results. `latestWearMap` is passed in and built once per rebuild:
    // as a computed property it walked every wear event inside each filter and
    // sort comparison.
    private func filtered(latestWearMap: [UUID: Date]) -> [Garment] {
        var result = allGarments
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            result = result.filter { garment in
                [garment.displayTitle, garment.brand ?? "", garment.itemType?.title ?? "", garment.notes ?? ""]
                    .joined(separator: " ").localizedCaseInsensitiveContains(query)
            }
        }
        
        if let category = selectedCategory {
            result = result.filter { $0.category == category }
        }
        
        if !selectedSeasons.isEmpty {
            result = result.filter { garment in
                seasonMatches(garment, allowedSeasons: selectedSeasons)
            }
        } else if seasonScope == .current && query.isEmpty {
            result = result.filter {
                seasonMatches($0, allowedSeasons: [currentSeason])
            }
        }
        
        if showTempSuitable {
            let temp = weather.currentTempC
                ?? weather.forecasts.first.map { DayTemperatureProfile(from: $0).effectiveTemp }
            if let temp {
                result = result.filter { $0.isSuitableFor(temperature: temp) }
            }
        }

        if showUnwornOnly {
            result = result.filter { garment in
                AvailabilityService.lastWearDate(for: garment, latestWearMap: latestWearMap) == nil
            }
        }

        if showForgottenOnly {
            result = result.filter { garment in
                guard !garment.isCurrentlyUnavailable else { return false }
                let last = AvailabilityService.lastWearDate(for: garment, latestWearMap: latestWearMap)
                if let last { return last < forgottenCutoff }
                return garment.loveScore >= 40 || garment.isFavorite
            }
        }
        
        return result
    }

    private func rebuildVisibleGarments() {
        let latestWearMap = WearHistoryService.latestWearMap(events: wearEvents)
        var result = filtered(latestWearMap: latestWearMap)
        switch selectedSort {
        case .newest:
            result.sort { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        case .oldest:
            result.sort { ($0.createdAt ?? .distantFuture) < ($1.createdAt ?? .distantFuture) }
        case .name:
            result.sort {
                $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending
            }
        case .brand:
            result.sort {
                normalizedBrand($0.brand).localizedCaseInsensitiveCompare(normalizedBrand($1.brand)) == .orderedAscending
            }
        case .category:
            result.sort {
                $0.category.title.localizedCaseInsensitiveCompare($1.category.title) == .orderedAscending
            }
        case .lastWorn:
            result.sort {
                let left = AvailabilityService.lastWearDate(for: $0, latestWearMap: latestWearMap) ?? .distantPast
                let right = AvailabilityService.lastWearDate(for: $1, latestWearMap: latestWearMap) ?? .distantPast
                return left < right
            }
        }
        visibleGarments = result
        microQuestion = resolveMicroQuestion()
    }

    private func scheduleRebuildVisibleGarments() {
        rebuildDebouncer.schedule {
            NotificationCenter.default.post(name: .wardrobeRebuildVisible, object: nil)
        }
    }

    private var activeFilterCount: Int {
        var count = 0
        if selectedCategory != nil { count += 1 }
        if !selectedSeasons.isEmpty { count += selectedSeasons.count }
        if showTempSuitable { count += 1 }
        if showUnwornOnly { count += 1 }
        if showForgottenOnly { count += 1 }
        return count
    }

    var body: some View {
        NavigationStack {
            wardrobeScrollContent
                .scrollContentBackground(.hidden)
                .refreshable {
                    refreshCurrentDate()
                    rebuildVisibleGarments()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .withLocalAppBackdrop()
                .navigationTitle(String(localized: "nav_wardrobe"))
                .searchable(text: $searchText, prompt: Text(String(localized: "wardrobe_search_prompt")))
                .minimalCollapsingNavBar()
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        NavigationLink {
                            UnavailableItemsView()
                        } label: {
                            Image(systemName: "exclamationmark.triangle")
                        }
                        gridDensityMenu
                        sortMenu
                        filterButton
                    }
                }
                .alert(String(localized: "wardrobe_delete_confirm_title"), isPresented: $showDeleteAlert) {
                    Button(String(localized: "action_cancel"), role: .cancel) { pendingDelete = nil }
                    Button(String(localized: "action_delete"), role: .destructive) {
                        if let g = pendingDelete {
                            context.delete(g)
                            try? context.save()
                            pendingDelete = nil
                            rebuildVisibleGarments()
                        }
                    }
                } message: {
                    Text(String(localized: "wardrobe_delete_confirm_message"))
                }
                .onAppear {
                    rebuildVisibleGarments()
                    refreshCurrentDate()
                }
                .onReceive(NotificationCenter.default.publisher(for: .garmentUpdated)) { _ in
                    scheduleRebuildVisibleGarments()
                }
                .onReceive(NotificationCenter.default.publisher(for: .wardrobeRebuildVisible)) { _ in
                    rebuildVisibleGarments()
                }
                .modifier(WardrobeRebuildTriggers(
                    filterSignature: wardrobeFilterSignature,
                    onRebuild: scheduleRebuildVisibleGarments,
                    onForeground: {
                        refreshCurrentDate()
                        scheduleRebuildVisibleGarments()
                    }
                ))
        }
    }

    private var wardrobeFilterSignature: String {
        [
            String(allGarments.count),
            String(wearEvents.count),
            searchText,
            selectedCategory?.rawValue ?? "-",
            selectedSeasons.map(\.rawValue).sorted().joined(separator: ","),
            seasonScope == .current ? "current" : "all",
            showTempSuitable ? "1" : "0",
            showUnwornOnly ? "1" : "0",
            showForgottenOnly ? "1" : "0",
            selectedSort.rawValue,
            weather.currentTempC.map { String(Int($0)) } ?? "-"
        ].joined(separator: "|")
    }

    private var wardrobeScrollContent: some View {
        ScrollView {
            VStack(spacing: 0) {
                categoryFilter
                seasonScopeFilter
                smartFilterChips

                if showFilters {
                    advancedFilters
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                switch microQuestion {
                case .sleeve(let garment):
                    SleeveQuestionCard(garment: garment) {
                        completeMicroQuestion()
                    }
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.top, DS.Spacing.sm)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                case .occasionFit(let garment, let occasion):
                    OccasionFitQuestionCard(garment: garment, occasion: occasion) {
                        completeMicroQuestion()
                    }
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.top, DS.Spacing.sm)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                case .brand(let garment):
                    MicroQuestionCard(garment: garment) {
                        completeMicroQuestion()
                    }
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.top, DS.Spacing.sm)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                case .taste(let question):
                    TasteQuestionCard(question: question) { chosen in
                        question.answer(chosen, modelContext: context)
                        completeTasteQuestion(nextInDays: 3)
                    } onDismiss: {
                        completeTasteQuestion(nextInDays: 10)
                    }
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.top, DS.Spacing.sm)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                case nil:
                    EmptyView()
                }

                if visibleGarments.isEmpty {
                    Group {
                        if allGarments.isEmpty {
                            EmptyWardrobeState(
                                title: String(localized: "wardrobe_empty_title"),
                                message: String(localized: "wardrobe_empty_message")
                            )
                        } else {
                            DSEmptyState(
                                icon: "tshirt",
                                title: String(localized: "wardrobe_search_empty_title"),
                                message: String(localized: "wardrobe_search_empty_message")
                            )
                            Button(String(localized: "wardrobe_clear_filters")) {
                                searchText = ""
                                clearAllFilters()
                                seasonScope = .all
                            }.buttonStyle(.bordered)
                        }
                    }
                    .padding(DS.Spacing.lg)
                    .contentSurface()
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.top, DS.Spacing.lg)
                    .padding(.bottom, 100)
                } else {
                    LazyVGrid(
                        columns: wardrobeColumns,
                        spacing: DS.Grid.rowSpacing
                    ) {
                        ForEach(visibleGarments) { garment in
                            ZStack(alignment: .topTrailing) {
                                NavigationLink {
                                    EditGarmentView(garment: garment)
                                } label: {
                                    wardrobeTile(garment)
                                }
                                .buttonStyle(.plain)
                                Menu {
                                    NavigationLink {
                                        EditGarmentView(garment: garment, initialPhotoTool: .subject)
                                    } label: {
                                        Label(String(localized: "photo_tool_select_subject"), systemImage: "person.crop.rectangle")
                                    }
                                    NavigationLink {
                                        EditGarmentView(garment: garment, initialPhotoTool: .findPhoto)
                                    } label: {
                                        Label(String(localized: "photo_tool_find_photo"), systemImage: "photo.badge.magnifyingglass")
                                    }
                                    NavigationLink {
                                        EditGarmentView(garment: garment, initialPhotoTool: .polish)
                                    } label: {
                                        Label(String(localized: "photo_tool_polish"), systemImage: "face.dashed")
                                    }
                                    Divider()
                                    wardrobeContextMenu(for: garment)
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .frame(width: 36, height: 36)
                                        .background(.regularMaterial, in: Circle())
                                        .frame(width: 44, height: 44)
                                }
                                .padding(DS.Spacing.xxs)
                                .accessibilityLabel(String(localized: "photo_tool_item_actions"))
                            }
                            .frame(maxWidth: .infinity)
                            .contextMenu { wardrobeContextMenu(for: garment) }
                        }
                    }
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.top, DS.Spacing.xs)
                    .padding(.bottom, 100)
                }
            }
        }
    }

    // MARK: - Micro questions

    private static let dayKeyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private var todayKey: String {
        Self.dayKeyFormatter.string(from: currentDate)
    }

    /// The single question the wardrobe may ask today, picked in priority order:
    /// sleeve length (it changes what the planner picks), then an occasion the
    /// user keeps dressing for, then a missing brand. Resolved once per rebuild —
    /// as computed properties these walked the whole wear history on every body
    /// evaluation.
    private func resolveMicroQuestion() -> WardrobeMicroQuestion? {
        guard !microQuestionDismissed, microQuestionLastDay != todayKey else { return nil }

        // Goes first when due, or a wardrobe full of missing details would never let it in.
        if let question = resolveTasteQuestion() { return .taste(question) }

        if let sleeve = allGarments
            .filter({ $0.needsSleeveAnswer && !$0.isCurrentlyUnavailable && $0.timesWorn > 0 })
            .max(by: { $0.timesWorn < $1.timesWorn }) {
            return .sleeve(sleeve)
        }

        let counts = GarmentOccasionProfile.wearCounts(from: wearEvents)
        var best: (garment: Garment, occasion: GarmentOccasion, count: Int)?
        for garment in allGarments where !garment.isCurrentlyUnavailable {
            guard let perOccasion = counts[garment.id] else { continue }
            for (occasion, count) in perOccasion where count >= 3 {
                guard !garment.occasionFits.contains(occasion),
                      !garment.occasionNotFits.contains(occasion),
                      !GarmentOccasionProfile.fits(garment, occasion),
                      count > (best?.count ?? 0) else { continue }
                best = (garment, occasion, count)
            }
        }
        if let best {
            return .occasionFit(best.garment, best.occasion)
        }

        if let brandless = allGarments
            .filter({ ($0.brand ?? "").isEmpty && !$0.isCurrentlyUnavailable })
            .max(by: { $0.timesWorn < $1.timesWorn }),
           brandless.timesWorn > 0 {
            return .brand(brandless)
        }

        return nil
    }

    /// Ranking looks is real work: it runs only when a question is due, and once.
    private func resolveTasteQuestion() -> TasteQuestion? {
        let now = Date().timeIntervalSince1970
        guard now >= tasteQuestionNextDate else { return nil }
        if let tasteQuestion, tasteQuestion.garmentIDs.isSubset(of: Set(allGarments.map(\.id))) { return tasteQuestion }
        tasteQuestion = TasteQuestion.best(
            garments: allGarments,
            profile: CurrentUser.activeProfile(in: context, createIfNeeded: false),
            modelContext: context
        )
        // Nothing worth asking today.
        if tasteQuestion == nil { tasteQuestionNextDate = now + 86_400 }
        return tasteQuestion
    }

    private func completeTasteQuestion(nextInDays days: Double) {
        tasteQuestionNextDate = Date().timeIntervalSince1970 + days * 86_400
        tasteQuestion = nil
        completeMicroQuestion()
    }

    private func completeMicroQuestion() {
        microQuestionLastDay = todayKey
        withAnimation(DS.Animation.standard) {
            microQuestionDismissed = true
            microQuestion = nil
        }
    }

    @ViewBuilder
    private func wardrobeContextMenu(for garment: Garment) -> some View {
        // No "open item" entry: tapping the tile already pushes the item, and
        // two routes to one screen (push here, sheet there) felt inconsistent.
        Button {
            replaceInPlanner(with: garment)
        } label: {
            Label(String(localized: "planner_replace_single_item"), systemImage: "arrow.triangle.2.circlepath")
        }

        if garment.isCurrentlyUnavailable {
            Button {
                garment.markAvailable()
                try? context.save()
                rebuildVisibleGarments()
            } label: {
                Label(String(localized: "planner_mark_available_now"), systemImage: "checkmark.circle")
            }
        } else {
            Menu {
                Button(String(localized: "planner_unavailable_1d")) {
                    snoozeGarment(garment, days: 1)
                }
                Button(String(localized: "planner_unavailable_2d")) {
                    snoozeGarment(garment, days: 2)
                }
                Button(String(localized: "planner_unavailable_1w")) {
                    snoozeGarment(garment, days: 7)
                }
                Button(String(localized: "wardrobe_snooze_2w")) {
                    snoozeGarment(garment, days: 14)
                }
                Button(String(localized: "wardrobe_snooze_1m")) {
                    snoozeGarment(garment, days: 30)
                }
                Divider()
                Button(String(localized: "planner_mark_unavailable_now"), role: .destructive) {
                    garment.markUnavailable()
                    try? context.save()
                    rebuildVisibleGarments()
                }
            } label: {
                Label(String(localized: "wardrobe_snooze_menu"), systemImage: "moon.zzz")
            }
        }

        Button {} label: {
            Label(lastWornText(for: garment), systemImage: "clock")
        }
        .disabled(true)

        Button(role: .destructive) {
            pendingDelete = garment
            showDeleteAlert = true
        } label: {
            Label(String(localized: "action_delete"), systemImage: "trash")
        }
    }
    
    // MARK: - Filter Button
    
    private var filterButton: some View {
        Button {
            DS.haptic(0.3)
            withAnimation(DS.Animation.standard) {
                showFilters.toggle()
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: showFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                
                if activeFilterCount > 0 && !showFilters {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 8, height: 8)
                        .offset(x: 2, y: -2)
                }
            }
        }
    }
    
    // MARK: - Category Filter
    
    private var categoryFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LiquidGlassGroup(spacing: DS.Spacing.xs) {
                HStack(spacing: DS.Spacing.xs) {
                    DSChip(String(localized: "wardrobe_all_categories"), isSelected: selectedCategory == nil) {
                        selectedCategory = nil
                    }
                    ForEach(Category.allCases) { cat in
                        DSChip(cat.title, isSelected: selectedCategory == cat) {
                            selectedCategory = cat
                        }
                    }
                }
            }
            .padding(.horizontal, DS.Spacing.md)
            .padding(.vertical, DS.Spacing.sm)
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.top, DS.Spacing.sm)
    }

    private var seasonScopeFilter: some View {
        LiquidGlassGroup(spacing: DS.Spacing.xs) {
            HStack(spacing: DS.Spacing.xs) {
                DSChip(
                    String(format: NSLocalizedString("wardrobe_current_season_filter", comment: ""), currentSeason.shortTitle),
                    icon: currentSeason.icon,
                    isSelected: seasonScope == .current && selectedSeasons.isEmpty,
                    color: currentSeason.color
                ) {
                    selectedSeasons.removeAll()
                    seasonScope = .current
                }

                DSChip(
                    String(localized: "wardrobe_show_all_seasons"),
                    icon: "square.grid.2x2",
                    isSelected: seasonScope == .all && selectedSeasons.isEmpty,
                    color: .accentColor
                ) {
                    selectedSeasons.removeAll()
                    seasonScope = .all
                }

                Spacer()
            }
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.top, DS.Spacing.xs)
    }
    
    // MARK: - Advanced Filters
    
    private var advancedFilters: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            // Season filter
            DSSectionHeader(String(localized: "wardrobe_manual_season_filter"))
            
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Spacing.xs) {
                    ForEach(SeasonSuitability.concrete, id: \.self) { season in
                        DSChip(
                            season.shortTitle,
                            icon: season.icon,
                            isSelected: selectedSeasons.contains(season),
                            color: season.color
                        ) {
                            toggleSeason(season)
                        }
                    }
                }
            }
            
            // Temperature toggle
            if let temp = weather.currentTempC
                ?? weather.forecasts.first.map({ DayTemperatureProfile(from: $0).effectiveTemp }) {
                HStack {
                    Toggle(isOn: $showTempSuitable) {
                        Label(
                            String(format: NSLocalizedString("wardrobe_filter_temp_format", comment: ""), Int(temp)),
                            systemImage: "thermometer.medium"
                        )
                        .font(.subheadline)
                    }
                    .tint(.accentColor)
                }
            }

            Toggle(isOn: $showUnwornOnly) {
                Label(String(localized: "wardrobe_filter_unworn"), systemImage: "sparkles")
                    .font(.subheadline)
            }
            .tint(.accentColor)

            Toggle(isOn: $showForgottenOnly) {
                Label(String(localized: "wardrobe_filter_forgotten"), systemImage: "clock.arrow.circlepath")
                    .font(.subheadline)
            }
            .tint(.accentColor)
            
            // Clear button
            if activeFilterCount > 0 {
                Button {
                    DS.haptic(0.3)
                    clearAllFilters()
                } label: {
                    Label(String(localized: "wardrobe_clear_filters"), systemImage: "xmark.circle")
                        .font(.caption.weight(.semibold))
                }
                .dsSecondaryButton()
            }
        }
        .padding(DS.Spacing.md)
        .contentSurface()
        .padding(.horizontal, DS.Spacing.md)
        .padding(.bottom, DS.Spacing.sm)
    }
    
    // MARK: - Actions
    
    private func toggleSeason(_ season: SeasonSuitability) {
        withAnimation(DS.Animation.fast) {
            if selectedSeasons.contains(season) {
                selectedSeasons.remove(season)
            } else {
                selectedSeasons.insert(season)
                seasonScope = .all
            }
        }
    }
    
    private func clearAllFilters() {
        withAnimation(DS.Animation.standard) {
            selectedCategory = nil
            selectedSeasons.removeAll()
            seasonScope = .current
            showTempSuitable = false
            showUnwornOnly = false
            showForgottenOnly = false
        }
    }

    private var smartFilterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Spacing.xs) {
                DSChip(
                    String(localized: "wardrobe_filter_weather_chip"),
                    icon: "thermometer.medium",
                    isSelected: showTempSuitable
                ) {
                    showTempSuitable.toggle()
                    scheduleRebuildVisibleGarments()
                }
                DSChip(
                    String(localized: "wardrobe_filter_unworn_chip"),
                    icon: "sparkles",
                    isSelected: showUnwornOnly
                ) {
                    showUnwornOnly.toggle()
                    if showUnwornOnly { showForgottenOnly = false }
                    scheduleRebuildVisibleGarments()
                }
                DSChip(
                    String(localized: "wardrobe_filter_forgotten_chip"),
                    icon: "clock.arrow.circlepath",
                    isSelected: showForgottenOnly
                ) {
                    showForgottenOnly.toggle()
                    if showForgottenOnly { showUnwornOnly = false }
                    scheduleRebuildVisibleGarments()
                }
            }
            .padding(.horizontal, DS.Spacing.md)
        }
        .padding(.top, DS.Spacing.xs)
        .padding(.bottom, DS.Spacing.xxs)
    }

    private var currentSeason: SeasonSuitability {
        let month = Calendar.current.component(.month, from: currentDate)
        switch month {
        case 6...9:
            return .summer
        case 12, 1, 2:
            return .winter
        default:
            return .transitional
        }
    }

    private func seasonMatches(_ garment: Garment, allowedSeasons: Set<SeasonSuitability>) -> Bool {
        let seasons = garment.seasons
        return seasons.isEmpty || !seasons.isDisjoint(with: allowedSeasons)
    }

    private var wardrobeColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize { return [GridItem(.flexible())] }
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: gridColumnCount == 3 ? 140 : 180,
                                       maximum: gridColumnCount == 3 ? 200 : 260),
                             spacing: DS.Grid.columnSpacing, alignment: .top)]
        }
        return Array(repeating: GridItem(.flexible(minimum: 0), spacing: DS.Grid.columnSpacing, alignment: .top),
                     count: gridColumnCount == 3 ? 3 : 2)
    }

    private var gridDensityMenu: some View {
        Menu {
            Picker(String(localized: "wardrobe_grid_density"), selection: $gridColumnCount) {
                Text(String(localized: "wardrobe_grid_comfortable")).tag(2)
                Text(String(localized: "wardrobe_grid_compact")).tag(3)
            }
        } label: {
            Image(systemName: gridColumnCount == 3 ? "square.grid.3x3" : "square.grid.2x2")
        }
        .accessibilityLabel(String(localized: "wardrobe_grid_density"))
    }

    private var sortMenu: some View {
        Menu {
            Picker(String(localized: "wardrobe_sort_title"), selection: $selectedSort) {
                ForEach(WardrobeSort.allCases) { sort in
                    Text(sort.title).tag(sort)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
    }

    private func normalizedBrand(_ brand: String?) -> String {
        let value = (brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "zzzz" : value
    }

    private func lastWornText(for garment: Garment) -> String {
        if let date = garment.lastWorn {
            let days = max(0, Calendar.current.dateComponents([.day], from: date, to: currentDate).day ?? 0)
            let daysText = String(format: NSLocalizedString("planner_days_ago_format", comment: ""), days)
            return String(format: NSLocalizedString("planner_last_worn_format", comment: ""), daysText)
        }
        return String(localized: "planner_never_worn")
    }

    private func refreshCurrentDate() {
        currentDate = Date()
    }

    private func replaceInPlanner(with garment: Garment) {
        let today = Calendar.current.startOfDay(for: Date())
        let dates = (0..<3).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
        let plans = dates.map { DayPlanService.shared.planFor(date: $0, context: context) }

        guard let target = plans.first else { return }
        var targetAssignments = existingAssignments(for: target)
        let before = targetAssignments
        let targetLocks = existingLockedSlots(for: target, assignments: targetAssignments)
        guard let slot = OutfitSlot.allocationSlot(for: garment, assignments: targetAssignments) else { return }
        var conflicts = slot.conflictingSlots
        if slot == .bottom, let topID = targetAssignments[.top],
           allGarments.first(where: { $0.id == topID })?.itemType?.isOnePiece == true {
            conflicts.insert(.top)
        }
        guard !targetLocks.contains(slot) || targetAssignments[slot] == garment.id,
              !conflicts.contains(where: { targetAssignments[$0] != nil && targetLocks.contains($0) })
        else { return }

        // Check all locks before mutating any day, including legacy garment locks.
        for plan in plans {
            let assignments = existingAssignments(for: plan)
            let locked = existingLockedSlots(for: plan, assignments: assignments)
            if assignments.contains(where: { $0.value == garment.id && locked.contains($0.key) }) {
                return
            }
        }

        // Remove from other days (if present and not locked)
        for plan in plans.dropFirst() {
            var assignments = existingAssignments(for: plan)
            let locked = existingLockedSlots(for: plan, assignments: assignments)
            let matchingSlots = assignments.filter { $0.value == garment.id }.map(\.key)
            if !matchingSlots.isEmpty {
                for matching in matchingSlots { assignments[matching] = nil }
                plan.setSlotAssignments(assignments.mapValues { Optional($0) }, lockedSlots: locked)
            }
        }

        // Set on today
        for conflict in conflicts { targetAssignments[conflict] = nil }
        targetAssignments[slot] = garment.id
        target.setSlotAssignments(targetAssignments.mapValues { Optional($0) }, lockedSlots: targetLocks)
        if targetAssignments != before {
            target.applyDayLookWearStatus(nil)
            LookDecisionRecorder.record(
                .userSwap, source: .wardrobe, plan: target, lookTime: .day,
                look: before, result: targetAssignments,
                profile: CurrentUser.activeProfile(in: context, createIfNeeded: false),
                garment: { id in allGarments.first { $0.id == id } },
                modelContext: context
            )
        }
        try? context.save()
    }

    private func existingAssignments(for plan: DayPlan) -> [OutfitSlot: UUID] {
        if !plan.slotAssignments.isEmpty {
            return plan.slotAssignments
        }
        var assignments: [OutfitSlot: UUID] = [:]
        let ids = plan.selectedGarmentIDs
        for id in ids {
            if let garment = allGarments.first(where: { $0.id == id }) {
                guard let slot = OutfitSlot.allocationSlot(for: garment, assignments: assignments) else { continue }
                if assignments[slot] == nil {
                    assignments[slot] = garment.id
                }
            }
        }
        return assignments
    }

    private func existingLockedSlots(for plan: DayPlan, assignments: [OutfitSlot: UUID]) -> Set<OutfitSlot> {
        plan.lockedSlots.union(assignments.compactMap { slot, id in
            plan.lockedGarmentIDs.contains(id) ? slot : nil
        })
    }

    private func wardrobeTile(_ garment: Garment) -> some View {
        let model = WardrobeTileModel(
            id: garment.id,
            displayTitle: garment.displayTitle,
            metaLine: wardrobeMetaLine(for: garment),
            categoryIcon: garment.category.icon,
            thumbnailPath: garment.thumbnailPath,
            imagePath: garment.imagePath,
            legacyData: garment.imageData,
            photoCount: garment.galleryPhotoPaths.count,
            colors: Array(garment.safeColorTags.prefix(3))
        )
        return WardrobeTileView(model: model)
            .equatable()
    }

    private func wardrobeMetaLine(for garment: Garment) -> String {
        var parts: [String] = []
        if let season = SeasonSuitability.label(for: garment.seasons) { parts.append(season) }
        if let fit = garment.fitTag?.title { parts.append(fit) }
        if let size = garment.sizeOption?.title { parts.append(size) }
        return parts.isEmpty ? String(localized: "garment_meta_default") : parts.joined(separator: " · ")
    }

    private func snoozeGarment(_ garment: Garment, days: Int) {
        let until = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
        garment.markUnavailable(until: until)
        try? context.save()
        rebuildVisibleGarments()
        DS.haptic(0.4)
    }
}

/// The one data-completion question the wardrobe may show today.
private enum WardrobeMicroQuestion {
    case sleeve(Garment)
    case occasionFit(Garment, GarmentOccasion)
    case brand(Garment)
    case taste(TasteQuestion)
}

private struct WardrobeTileModel: Equatable {
    let id: UUID
    let displayTitle: String
    let metaLine: String
    let categoryIcon: String
    let thumbnailPath: String?
    let imagePath: String?
    let legacyData: Data?
    let photoCount: Int
    let colors: [ColorTag]
}

private struct WardrobeTileView: View, Equatable {
    let model: WardrobeTileModel
    @State private var image: UIImage?

    static func == (lhs: WardrobeTileView, rhs: WardrobeTileView) -> Bool {
        lhs.model == rhs.model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            GarmentPhotoCanvas(image: image, placeholder: model.categoryIcon)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    if model.photoCount > 1 {
                        Label(model.photoCount.formatted(), systemImage: "square.on.square")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(.regularMaterial, in: Capsule())
                            .padding(6)
                            .accessibilityLabel(String(format: String(localized: "photo_tool_photo_count_format"), model.photoCount))
                    }
                }
            VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                Text(model.displayTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                Text(model.metaLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    ForEach(model.colors) { color in
                        Circle().fill(color.color)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                            .accessibilityLabel(color.title)
                    }
                }.frame(height: 8)
            }
            .padding(.horizontal, DS.Spacing.xs)
            .padding(.bottom, DS.Spacing.sm)
        }
        .contentSurface(cornerRadius: DS.Radius.tile)
        .contentShape(RoundedRectangle(cornerRadius: DS.Radius.tile))
        .task(id: "\(model.id.uuidString)|\(model.thumbnailPath ?? "")|\(model.imagePath ?? "")") {
            image = nil
            let path = model.imagePath
            let thumb = model.thumbnailPath
            let legacy = model.legacyData
            let loaded = await Task.detached(priority: .utility) {
                ImageStore.loadGarmentPreview(imagePath: path, thumbnailPath: thumb, legacyData: legacy, maxPixelSize: 600)
            }.value
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}

// MARK: - SeasonSuitability UI Extensions

extension SeasonSuitability {
    var shortTitle: String {
        switch self {
        case .summer: return String(localized: "season_summer_short")
        case .winter: return String(localized: "season_winter_short")
        case .transitional: return String(localized: "season_transitional_short")
        case .allSeason: return String(localized: "season_all_short")
        }
    }

    /// "Summer + Spring/Fall", or the all-season title when every season is selected.
    static func label(for seasons: Set<SeasonSuitability>) -> String? {
        let real = concrete.filter(seasons.contains)
        if real.isEmpty { return nil }
        if real.count == concrete.count { return String(localized: "season_all_season") }
        return real.map(\.shortTitle).joined(separator: " + ")
    }

    var color: Color {
        switch self {
        case .summer: return .orange
        case .winter: return .blue
        case .transitional: return .green
        case .allSeason: return .purple
        }
    }
}

private struct WardrobeRebuildTriggers: ViewModifier {
    let filterSignature: String
    let onRebuild: () -> Void
    let onForeground: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: filterSignature) { _, _ in onRebuild() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                onForeground()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                onForeground()
            }
    }
}

// MARK: - Legacy Components (for compatibility)

struct GarmentTile: View {
    let g: Garment
    
    var body: some View {
        DSGarmentTile(g)
    }
}

struct Chip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    
    var body: some View {
        DSChip(title, isSelected: isOn, action: action)
    }
}

struct SeasonChip: View {
    let season: SeasonSuitability
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        DSChip(
            season.shortTitle,
            icon: season.icon,
            isSelected: isSelected,
            color: season.color,
            action: action
        )
    }
}
