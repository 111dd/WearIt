import SwiftUI
import SwiftData
import UIKit

struct WardrobeView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var weather: WeatherCenter
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var searchText = ""
    @AppStorage("wardrobe.layout") private var layout: WardrobeLayout = .shelves

    @Query(sort: \Garment.createdAt, order: .reverse) private var allGarments: [Garment]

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

    private enum WardrobeLayout: String, CaseIterable, Identifiable {
        case shelves
        case large
        case small

        var id: String { rawValue }

        var title: String {
            switch self {
            case .shelves: return String(localized: "wardrobe_layout_shelves")
            case .large: return String(localized: "wardrobe_layout_large")
            case .small: return String(localized: "wardrobe_layout_small")
            }
        }

        var icon: String {
            switch self {
            case .shelves: return "rectangle.grid.1x2"
            case .large: return "square.grid.2x2"
            case .small: return "square.grid.3x3"
            }
        }
    }

    @State private var navigation = WardrobeNavigation()
    @Namespace private var zoom

    // Filter States
    /// Used by the grid. The shelves already separate the kinds.
    @State private var selectedShelf: WardrobeShelf? = nil
    @State private var selectedSeasons: Set<SeasonSuitability> = []
    @State private var seasonScope: SeasonScope = .current
    @State private var showTempSuitable: Bool = false
    @State private var showUnwornOnly: Bool = false
    @State private var showForgottenOnly: Bool = false
    @State private var showUnavailableOnly: Bool = false

    @State private var selectedSort: WardrobeSort = .newest
    @State private var visibleGarments: [Garment] = []
    @State private var shelfGroups: [WardrobeShelfGroup] = []
    /// Resolved with the garments, so the screen never shows one layout with the other's items.
    @State private var showsShelves = true
    @State private var unavailableCount = 0
    
    @State private var showDeleteAlert = false
    @State private var pendingDelete: Garment?
    @State private var currentDate: Date = Date()
    @State private var rebuildDebouncer = Debouncer(interval: 0.2)

    /// Micro-question nudge: at most one tiny data-completion question a day.
    @AppStorage("wardrobeMicroQuestionLastDay") private var microQuestionLastDay = ""
    @State private var microQuestionDismissed = false
    @State private var microQuestion: WardrobeMicroQuestion?
    /// Prepared while the wardrobe is open, shown the next time it appears: a card
    /// that slides in late would move the clothes under the finger.
    @State private var preparedQuestion: WardrobeMicroQuestion?
    /// The day the question was last looked for. nil = look again.
    @State private var questionPreparedOn: String?
    @State private var scrollActivity = ScrollActivity()

    /// Not observed: a scroll that starts or stops must not redraw the screen.
    private final class ScrollActivity {
        var isActive = false { didSet { lastChange = Date() } }
        private(set) var lastChange = Date()

        func isQuiet(for seconds: TimeInterval) -> Bool {
            !isActive && Date().timeIntervalSince(lastChange) >= seconds
        }
    }
    /// Earliest time to ask the next "which look?" question.
    @AppStorage("tasteQuestionNextDate") private var tasteQuestionNextDate = 0.0
    @State private var tasteQuestion: TasteQuestion?

    private var forgottenCutoff: Date {
        Calendar.current.date(byAdding: .day, value: -21, to: currentDate) ?? currentDate
    }

    private var needsWearHistory: Bool {
        showUnwornOnly || showForgottenOnly || selectedSort == .lastWorn
    }

    private func fetchWearEvents() -> [WearEvent] {
        (try? context.fetch(FetchDescriptor<WearEvent>())) ?? []
    }

    // Filtered results. `latestWearMap` is passed in and built once per rebuild:
    // as a computed property it walked every wear event inside each filter and
    // sort comparison.
    private func filtered(latestWearMap: [UUID: Date]) -> [Garment] {
        // An item deleted a moment ago is still in the query's results.
        var result = allGarments.filter { $0.modelContext != nil }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            result = result.filter { garment in
                [garment.displayTitle, garment.brand ?? "", garment.itemType?.title ?? "", garment.notes ?? ""]
                    .joined(separator: " ").localizedCaseInsensitiveContains(query)
            }
        }
        
        if !wantsShelves, let selectedShelf {
            result = result.filter { WardrobeShelf(garment: $0) == selectedShelf }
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

        if showUnavailableOnly {
            result = result.filter(\.isCurrentlyUnavailable)
        }
        
        return result
    }

    /// Search results are a flat list of matches, whatever the chosen layout.
    private var wantsShelves: Bool {
        layout == .shelves && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func rebuildVisibleGarments() {
        // Reading the whole wear history is slow: only for a filter or an order that needs it.
        let latestWearMap = needsWearHistory ? WearHistoryService.latestWearMap(events: fetchWearEvents()) : [:]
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
        // Coming back from an item usually changes nothing, so nothing is redrawn.
        let groups = WardrobeShelf.groups(result)
        let unavailable = allGarments.filter(\.isCurrentlyUnavailable).count
        if visibleGarments != result { visibleGarments = result }
        if shelfGroups != groups { shelfGroups = groups }
        if showsShelves != wantsShelves { showsShelves = wantsShelves }
        if unavailableCount != unavailable { unavailableCount = unavailable }
    }

    private func scheduleRebuildVisibleGarments() {
        rebuildDebouncer.schedule {
            NotificationCenter.default.post(name: .wardrobeRebuildVisible, object: nil)
        }
    }

    private var activeFilterCount: Int {
        var count = 0
        if !wantsShelves, selectedShelf != nil { count += 1 }
        if !selectedSeasons.isEmpty { count += selectedSeasons.count }
        if showTempSuitable { count += 1 }
        if showUnwornOnly { count += 1 }
        if showForgottenOnly { count += 1 }
        if showUnavailableOnly { count += 1 }
        return count
    }

    var body: some View {
        WardrobeNavigationStack(navigation: navigation) {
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
                // The bar stays: hiding it while scrolling laid out every rail again, and
                // opening an item brought it back in the middle of the zoom.
                .compactNavBar()
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        optionsMenu(choosesLayout: true)
                        addButton
                    }
                }
                .navigationDestination(for: WardrobeRoute.self) { destination(for: $0) }
                .onAppear {
                    refreshCurrentDate()
                    guard !navigation.returnsFromPage else { return }
                    rebuildVisibleGarments()
                    showPreparedQuestion()
                }
                .onDisappear { navigation.returnsFromPage = !navigation.path.isEmpty }
                .task {
                    if navigation.returnsFromPage {
                        // After the page has zoomed back into its place.
                        do { try await Task.sleep(for: WardrobeNavigation.transition) } catch { return }
                        navigation.returnsFromPage = false
                        rebuildVisibleGarments()
                    }
                    await prepareQuestion()
                }
                .onReceive(NotificationCenter.default.publisher(for: .garmentUpdated)) { _ in
                    forgetQuestion()
                    scheduleRebuildVisibleGarments()
                }
                .onChange(of: allGarments.count) { _, _ in
                    // The question may be about an item that is gone.
                    forgetQuestion()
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
        // On the stack, not on the first screen: a shelf's own page deletes items too.
        .alert(String(localized: "wardrobe_delete_confirm_title"), isPresented: $showDeleteAlert) {
            Button(String(localized: "action_cancel"), role: .cancel) { pendingDelete = nil }
            Button(String(localized: "action_delete"), role: .destructive) {
                if let g = pendingDelete {
                    // Its own page can't stay open.
                    navigation.path.removeAll(where: \.showsGarment)
                    context.delete(g)
                    try? context.save()
                    pendingDelete = nil
                    rebuildVisibleGarments()
                }
            }
        } message: {
            Text(String(localized: "wardrobe_delete_confirm_message"))
        }
    }

    @ViewBuilder
    private func destination(for route: WardrobeRoute) -> some View {
        switch route {
        case .garment(let garment, let source):
            GarmentDetailView(
                garment: garment,
                onEdit: { navigation.path.append(.edit(garment)) },
                onAction: { perform($0, on: garment) }
            )
            .navigationTransition(.zoom(sourceID: source, in: zoom))
        case .edit(let garment):
            EditGarmentView(garment: garment, onDelete: closeDeletedGarment)
        case .photo(let garment, let tool):
            EditGarmentView(garment: garment, initialPhotoTool: tool, onDelete: closeDeletedGarment)
        case .shelf(let shelf):
            shelfPage(shelf)
        case .unavailable:
            UnavailableItemsView()
        }
    }

    /// Leaves the editor and the item's page in one step.
    private func closeDeletedGarment() {
        navigation.path.removeAll(where: \.showsGarment)
    }

    // Built in typed steps: as one array literal it is slow to type-check.
    private var wardrobeFilterSignature: String {
        let toggles: [Bool] = [seasonScope == .current, showTempSuitable, showUnwornOnly,
                               showForgottenOnly, showUnavailableOnly]
        var parts: [String] = toggles.map { $0 ? "1" : "0" }
        parts.append(String(allGarments.count))
        parts.append(searchText)
        parts.append(selectedShelf?.rawValue ?? "-")
        parts.append(layout.rawValue)
        parts.append(selectedSeasons.map(\.rawValue).sorted().joined(separator: ","))
        parts.append(selectedSort.rawValue)
        parts.append(weather.currentTempC.map { String(Int($0)) } ?? "-")
        return parts.joined(separator: "|")
    }

    private var wardrobeScrollContent: some View {
        ScrollView {
            VStack(spacing: 0) {
                if !showsShelves { shelfFilter }
                filterChips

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
                    emptyState
                } else if showsShelves {
                    shelves
                } else {
                    garmentGrid(visibleGarments, screen: "grid")
                }
            }
        }
        .onScrollPhaseChange { _, phase in scrollActivity.isActive = phase != .idle }
    }

    private var emptyState: some View {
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
    }

    // MARK: - Shelves

    private var shelves: some View {
        LazyVStack(spacing: DS.Spacing.lg) {
            ForEach(shelfGroups) { group in
                WardrobeShelfRow(group: group, scale: horizontalSizeClass == .regular ? 1.35 : 1) {
                    shelfHeader(group)
                } item: { garment, slot in
                    WardrobeShelfItem(garment: garment, slot: slot, hangs: group.shelf.hangs, namespace: zoom) {
                        perform($0, on: garment)
                    }
                    .equatable()
                }
            }
        }
        .padding(.top, DS.Spacing.xs)
        .padding(.bottom, 100)
    }

    private func shelfHeader(_ group: WardrobeShelfGroup) -> some View {
        NavigationLink(value: WardrobeRoute.shelf(group.shelf)) {
            HStack(spacing: DS.Spacing.xs) {
                Text(group.shelf.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(group.garments.count.formatted())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, DS.Spacing.md)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: String(localized: "wardrobe_shelf_a11y_format"),
                                   group.shelf.title, group.garments.count))
        .accessibilityAddTraits(.isHeader)
    }

    /// Everything on one shelf, with names.
    private func shelfPage(_ shelf: WardrobeShelf) -> some View {
        let garments = shelfGroups.first { $0.shelf == shelf }?.garments ?? []
        return ScrollView {
            VStack(spacing: 0) {
                filterChips
                if garments.isEmpty {
                    emptyState
                } else {
                    garmentGrid(garments, screen: "page")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .withLocalAppBackdrop()
        .navigationTitle(shelf.title)
        .compactNavBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { optionsMenu(choosesLayout: false) }
        }
    }

    // MARK: - Grid

    private func garmentGrid(_ garments: [Garment], screen: String) -> some View {
        LazyVGrid(columns: wardrobeColumns, spacing: DS.Spacing.md) {
            ForEach(garments) { garment in
                WardrobeGridItem(garment: garment, screen: screen, namespace: zoom) {
                    perform($0, on: garment)
                }
                .equatable()
            }
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.top, DS.Spacing.xs)
        .padding(.bottom, 100)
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

    private func showPreparedQuestion() {
        guard let preparedQuestion, !microQuestionDismissed else { return }
        microQuestion = preparedQuestion
        self.preparedQuestion = nil
    }

    /// An edited item may have answered it.
    private func forgetQuestion() {
        microQuestion = nil
        preparedQuestion = nil
        questionPreparedOn = nil
    }

    /// Finding a question ranks looks and reads the wear history on the main thread,
    /// so it waits until nobody has scrolled for a while. A tap opens a page and cancels it.
    private func prepareQuestion() async {
        guard questionPreparedOn != todayKey else { return }
        repeat {
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
        } while !scrollActivity.isQuiet(for: 5)
        questionPreparedOn = todayKey
        preparedQuestion = resolveMicroQuestion()
    }

    /// The single question the wardrobe may ask today, picked in priority order:
    /// sleeve length (it changes what the planner picks), then an occasion the
    /// user keeps dressing for, then a missing brand.
    private func resolveMicroQuestion() -> WardrobeMicroQuestion? {
        guard !microQuestionDismissed, microQuestionLastDay != todayKey else { return nil }

        // Goes first when due, or a wardrobe full of missing details would never let it in.
        if let question = resolveTasteQuestion() { return .taste(question) }

        if let sleeve = allGarments
            .filter({ $0.needsSleeveAnswer && !$0.isCurrentlyUnavailable && $0.timesWorn > 0 })
            .max(by: { $0.timesWorn < $1.timesWorn }) {
            return .sleeve(sleeve)
        }

        let counts = GarmentOccasionProfile.wearCounts(from: fetchWearEvents())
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

    // MARK: - Item actions

    /// Called from items that outlive a redraw of this screen, so it reads the store
    /// and the state, never `allGarments`.
    private func perform(_ action: WardrobeItemAction, on garment: Garment) {
        switch action {
        case .replaceInPlanner:
            replaceInPlanner(with: garment)
            return
        case .photo(let tool):
            navigation.path.append(.photo(garment, tool))
            return
        case .delete:
            pendingDelete = garment
            showDeleteAlert = true
            return
        case .makeAvailable:
            garment.markAvailable()
        case .makeUnavailable(let days):
            let until = days.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: Date()) }
            garment.markUnavailable(until: until)
            DS.haptic(0.4)
        }
        try? context.save()
        scheduleRebuildVisibleGarments()
    }

    // MARK: - Toolbar

    private var addButton: some View {
        Button {
            DS.haptic(0.3)
            WearItAppIntentRouter.shared.request(.addGarment)
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel(String(localized: "tab_add"))
    }

    /// Layout, order and the rarer filters. The common filters are the chips.
    private func optionsMenu(choosesLayout: Bool) -> some View {
        Menu {
            if choosesLayout {
                Picker(String(localized: "wardrobe_layout_title"), selection: $layout) {
                    ForEach(WardrobeLayout.allCases) { option in
                        Label(option.title, systemImage: option.icon).tag(option)
                    }
                }
            }

            Picker(selection: $selectedSort) {
                ForEach(WardrobeSort.allCases) { sort in
                    Text(sort.title).tag(sort)
                }
            } label: {
                Label(String(localized: "wardrobe_sort_title"), systemImage: "arrow.up.arrow.down")
            }
            .pickerStyle(.menu)

            Menu {
                ForEach(SeasonSuitability.concrete, id: \.self) { season in
                    Toggle(isOn: seasonBinding(season)) {
                        Label(season.shortTitle, systemImage: season.icon)
                    }
                }
            } label: {
                Label(String(localized: "wardrobe_manual_season_filter"), systemImage: "leaf")
            }
            .menuActionDismissBehavior(.disabled)

            Button {
                navigation.path.append(.unavailable)
            } label: {
                Label(String(localized: "unavailable_title"), systemImage: "moon.zzz")
            }

            if activeFilterCount > 0 {
                Button {
                    clearAllFilters()
                } label: {
                    Label(String(localized: "wardrobe_clear_filters"), systemImage: "xmark.circle")
                }
            }
        } label: {
            Image(systemName: activeFilterCount > 0
                  ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel(String(localized: "wardrobe_options"))
    }

    private func seasonBinding(_ season: SeasonSuitability) -> Binding<Bool> {
        Binding(
            get: { selectedSeasons.contains(season) },
            set: { _ in toggleSeason(season) }
        )
    }

    // MARK: - Filters

    /// Kinds of clothing, for the grid and for search results.
    private var shelfFilter: some View {
        chipRow {
            WardrobeChip(String(localized: "wardrobe_all_categories"), isSelected: selectedShelf == nil) {
                selectedShelf = nil
            }
            ForEach(WardrobeShelf.allCases) { shelf in
                WardrobeChip(shelf.title, isSelected: selectedShelf == shelf) {
                    selectedShelf = shelf
                }
            }
        }
    }

    private var filterChips: some View {
        chipRow {
            WardrobeChip(
                String(format: String(localized: "wardrobe_current_season_filter"), currentSeason.shortTitle),
                icon: currentSeason.icon,
                isSelected: seasonScope == .current && selectedSeasons.isEmpty,
                color: currentSeason.color
            ) {
                selectedSeasons.removeAll()
                seasonScope = .current
            }

            WardrobeChip(
                String(localized: "wardrobe_show_all_seasons"),
                isSelected: seasonScope == .all && selectedSeasons.isEmpty
            ) {
                selectedSeasons.removeAll()
                seasonScope = .all
            }

            if let label = SeasonSuitability.label(for: selectedSeasons) {
                WardrobeChip(label, icon: "xmark", isSelected: true) {
                    selectedSeasons.removeAll()
                }
            }

            WardrobeChip(
                String(localized: "wardrobe_filter_forgotten_chip"),
                icon: "clock.arrow.circlepath",
                isSelected: showForgottenOnly
            ) {
                showForgottenOnly.toggle()
                if showForgottenOnly {
                    showUnwornOnly = false
                    showUnavailableOnly = false
                }
            }

            WardrobeChip(
                String(localized: "wardrobe_filter_unworn_chip"),
                icon: "sparkles",
                isSelected: showUnwornOnly
            ) {
                showUnwornOnly.toggle()
                if showUnwornOnly { showForgottenOnly = false }
            }

            WardrobeChip(
                String(localized: "wardrobe_filter_weather_chip"),
                icon: "thermometer.medium",
                isSelected: showTempSuitable
            ) {
                showTempSuitable.toggle()
            }

            if unavailableCount > 0 || showUnavailableOnly {
                WardrobeChip(
                    String(format: String(localized: "wardrobe_filter_unavailable_format"), unavailableCount),
                    icon: "moon.zzz",
                    isSelected: showUnavailableOnly
                ) {
                    showUnavailableOnly.toggle()
                    if showUnavailableOnly {
                        // The count covers every season, and forgotten items are available by definition.
                        selectedSeasons.removeAll()
                        seasonScope = .all
                        showForgottenOnly = false
                    }
                }
            }
        }
    }

    private func chipRow<Chips: View>(@ViewBuilder _ chips: () -> Chips) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Spacing.xs) { chips() }
                .padding(.horizontal, DS.Spacing.md)
                .padding(.vertical, DS.Spacing.xs)
        }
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
            selectedShelf = nil
            selectedSeasons.removeAll()
            seasonScope = .current
            showTempSuitable = false
            showUnwornOnly = false
            showForgottenOnly = false
            showUnavailableOnly = false
        }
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
            return [GridItem(.adaptive(minimum: layout == .small ? 140 : 180,
                                       maximum: layout == .small ? 200 : 260),
                             spacing: DS.Grid.columnSpacing, alignment: .top)]
        }
        return Array(repeating: GridItem(.flexible(minimum: 0), spacing: DS.Grid.columnSpacing, alignment: .top),
                     count: layout == .small ? 3 : 2)
    }

    private func normalizedBrand(_ brand: String?) -> String {
        let value = (brand ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "zzzz" : value
    }

    /// Only when the day changed: setting it redraws the screen.
    private func refreshCurrentDate() {
        let now = Date()
        if !Calendar.current.isDate(now, inSameDayAs: currentDate) { currentDate = now }
    }

    private func replaceInPlanner(with garment: Garment) {
        let garments = (try? context.fetch(FetchDescriptor<Garment>())) ?? []
        let today = Calendar.current.startOfDay(for: Date())
        let dates = (0..<3).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
        let plans = dates.map { DayPlanService.shared.planFor(date: $0, context: context) }

        guard let target = plans.first else { return }
        var targetAssignments = existingAssignments(for: target, garments: garments)
        let before = targetAssignments
        let targetLocks = existingLockedSlots(for: target, assignments: targetAssignments)
        guard let slot = OutfitSlot.allocationSlot(for: garment, assignments: targetAssignments) else { return }
        var conflicts = slot.conflictingSlots
        if slot == .bottom, let topID = targetAssignments[.top],
           garments.first(where: { $0.id == topID })?.itemType?.isOnePiece == true {
            conflicts.insert(.top)
        }
        guard !targetLocks.contains(slot) || targetAssignments[slot] == garment.id,
              !conflicts.contains(where: { targetAssignments[$0] != nil && targetLocks.contains($0) })
        else { return }

        // Check all locks before mutating any day, including legacy garment locks.
        for plan in plans {
            let assignments = existingAssignments(for: plan, garments: garments)
            let locked = existingLockedSlots(for: plan, assignments: assignments)
            if assignments.contains(where: { $0.value == garment.id && locked.contains($0.key) }) {
                return
            }
        }

        // Remove from other days (if present and not locked)
        for plan in plans.dropFirst() {
            var assignments = existingAssignments(for: plan, garments: garments)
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
                garment: { id in garments.first { $0.id == id } },
                modelContext: context
            )
        }
        try? context.save()
    }

    private func existingAssignments(for plan: DayPlan, garments: [Garment]) -> [OutfitSlot: UUID] {
        if !plan.slotAssignments.isEmpty {
            return plan.slotAssignments
        }
        var assignments: [OutfitSlot: UUID] = [:]
        let ids = plan.selectedGarmentIDs
        for id in ids {
            if let garment = garments.first(where: { $0.id == id }) {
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

}

/// The one data-completion question the wardrobe may show today.
private enum WardrobeMicroQuestion {
    case sleeve(Garment)
    case occasionFit(Garment, GarmentOccasion)
    case brand(Garment)
    case taste(TasteQuestion)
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
