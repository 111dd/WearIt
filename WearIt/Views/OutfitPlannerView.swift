//
//  OutfitPlannerView.swift
//  WearIt
//
//  3-day outfit planner board with drag & swap

import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit
import EventKit
import os

struct OutfitPlannerView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.exposureSurfaceActive) private var exposureSurfaceActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var weather: WeatherCenter
    @EnvironmentObject private var auth: AuthManager

    @Query(sort: \Garment.createdAt, order: .reverse) private var allGarments: [Garment]
    @Query(sort: \UserProfile.createdAt, order: .reverse) private var profiles: [UserProfile]
    @Query private var dayPlans: [DayPlan]
    @Query private var wearEvents: [WearEvent]
    @Query(sort: \LookPost.lookDate, order: .reverse) private var lookPosts: [LookPost]
    @Query private var dismissedOutfits: [DismissedOutfit]
    @Query(sort: \RecommendationEvent.createdAt, order: .reverse) private var recommendationEvents: [RecommendationEvent]
    
    @State private var boardState = PlannerBoardState()
    @State private var showFeedbackAlert = false
    @State private var alertMessage = ""
    @State private var activeSheet: PlannerSheet?
    /// Single hover target — cheaper than a Set that churns on every drag frame.
    @State private var targetedSlot: SlotTarget?
    @AppStorage("planner.allowRepeatedItems") private var allowRepeatedItems = true
    @AppStorage("planner.changeSuggestions.hiddenLooks") private var hiddenChangeSuggestionLooks = ""
    @State private var garmentActionTarget: SlotTarget?
    /// Item whose inline alternatives strip is open (tap a tile to toggle).
    @State private var quickSwapTarget: SlotTarget?
    @AppStorage("plannerGestureHintSeen") private var gestureHintSeen = false
    @State private var lastForecastSignature: String = ""
    /// Ready alternatives for the widget's ↻, keyed by day + current look + forecast.
    @State private var widgetAlternativesMemo: [String: [[OutfitSlot: UUID]]] = [:]
    @State private var expandedDayDetails: Set<Int> = []
    /// Presentation only, keyed by date so tomorrow never inherits today's expansion.
    @State private var expandedWornDayDates: Set<Date> = []
    @State private var selectedDayIndex: Int = 0
    @State private var preferredSuggestion: PlannerSuggestionKind?
    @State private var rediscoveryDismissed = false
    @State private var availableGarmentsCache: [Garment] = []
    @State private var currentDate: Date = Date()
    @State private var availableGarmentsSignature: String = ""
    @State private var didRunWearHistoryDebug = false
    @State private var dirtyDayIndices: Set<Int> = []
    @State private var plannerSaveDebouncer = Debouncer(interval: 15.0)
    @State private var appIntentRouter = WearItAppIntentRouter.shared
    @State private var cachedWeatherHistory = GarmentWeatherHistory()
    @State private var cachedTaste = TasteAffinityBuilder.Profile.empty
    @State private var cachedCombination = CombinationAffinity.empty
    @State private var cachedOccasionStyle = OccasionStyleProfile.empty
    /// Bumped when `OccasionMemory` tags history, so the affinity caches rebuild.
    @State private var occasionTagVersion = 0
    @State private var cachedLatestWearByGarmentID: [UUID: Date] = [:]
    @State private var affinityCacheSignature: String = ""
    @State private var cachedCalendarContexts: [Int: DayCalendarContext] = [:]
    /// Brief non-error status after a successful neutral look replacement.
    @State private var statusToast: String?
    @State private var showStyleSwipe = false
    @State private var styleSwipeOffered = StyleSwipeSchedule.shouldOfferToday()
    @State private var styleSwipeDeckSize = StyleSwipeSchedule.nextDeckSize
    /// Prevents concurrent action commits on the same day/look row.
    @State private var swipeBusyKeys: Set<String> = []
    /// Memoized advisor/availability results — plain class so body-time writes
    /// don't invalidate the view tree.
    @State private var advisorMemo = AdvisorMemo()
    /// Fast garment lookup for hot paths (signatures, tiles, hints).
    @State private var garmentsByID: [UUID: Garment] = [:]
    /// Bumped whenever calendar contexts are recomputed; advisor memo dependency.
    @State private var calendarContextsVersion = 0
    /// Bumped when a work day's "work clothes only / my own clothes" answer changes.
    @State private var workAttireVersion = 0
    /// Bumped when the "your wardrobe is missing" nudge is snoozed.
    @State private var gapNudgeVersion = 0
    /// Days to re-plan on the next generation pass (dress code / correction changed).
    @State private var pendingCalendarReplan: Set<Int> = []
    /// Forecasts at tagged calendar places, keyed by place + day.
    @State private var eventPlaceForecasts: [String: DayForecast] = [:]
    @State private var calendarConnectDismissed = UserDefaults.standard.bool(forKey: "calendar.connectCardDismissed")
    @State private var workQuestionDismissedDay = UserDefaults.standard.double(forKey: "calendar.workQuestionDismissedDay")
    /// Answers to "short with a jacket, or long?", for the learned thresholds.
    @State private var comfortSamples = ComfortPreferences.samples()
    /// Answers to "cool evening, take a jacket?" (when this user wants one).
    @State private var coolHourSamples = ComfortPreferences.coolHourSamples()
    /// Days whose jacket tip was answered (start-of-day timestamps).
    @State private var layerTipAnsweredDays = OutfitPlannerView.storedLayerTipDays()
    /// Day (start-of-day stamp) a planner question was last answered or closed: one a day.
    @State private var plannerQuestionDay = UserDefaults.standard.double(forKey: "planner.questionDay")
    @State private var calendarRefreshTask: Task<Void, Never>?
    /// In-flight chunked outfit generation; cancelled when a newer request arrives.
    @State private var outfitGenerationTask: Task<Void, Never>?
    /// AI look explanations keyed by LookExplanationRequest.cacheKey.
    @State private var lookExplanations: [String: LookExplanationResult] = [:]
    /// Session memory of items the user already cycled past per day/look/slot,
    /// so repeated "replace" taps don't alternate between the same two pieces.
    @State private var replacementRotation: [String: [UUID]] = [:]
    @AppStorage(LookExplanationKeys.enabled) private var aiLookExplanationsEnabled = true

    init() {
        var plans = FetchDescriptor<DayPlan>(
            sortBy: [SortDescriptor(\DayPlan.date, order: .reverse)]
        )
        plans.fetchLimit = 21
        _dayPlans = Query(plans)

        var wears = FetchDescriptor<WearEvent>(
            sortBy: [SortDescriptor(\WearEvent.date, order: .reverse)]
        )
        wears.fetchLimit = 150
        _wearEvents = Query(wears)

        var dismissed = FetchDescriptor<DismissedOutfit>()
        dismissed.fetchLimit = 100
        _dismissedOutfits = Query(dismissed)
    }

    private let feedback = UIImpactFeedbackGenerator(style: .medium)
    /// Localized templates, not fixed patterns: "MMM d" reads wrong in Hebrew.
    private static let dayNameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEE")
        return formatter
    }()
    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter
    }()
    
    private struct SlotTarget: Hashable {
        let dayIndex: Int
        let slot: OutfitSlot
        let lookTime: LookTime
    }

    private enum PlannerSheet: Identifiable {
        case garmentMenu(Garment)
        case addPicker(dayIndex: Int, slots: [OutfitSlot], lookTime: LookTime, initialSlot: OutfitSlot?)
        case addNewItem(dayIndex: Int, slot: OutfitSlot, lookTime: LookTime)
        /// Add an item to the wardrobe (not to a look), from the "your wardrobe is missing" nudge.
        case addToWardrobe(Category)
        /// "Snap the look": a photo of a worn look for the profile grid.
        case captureLook(dayIndex: Int, lookTime: LookTime)
        /// Products tried on a planned look.
        case completeLook(dayIndex: Int, lookTime: LookTime)

        var id: String {
            switch self {
            case .garmentMenu(let garment):
                return "garment-\(garment.id.uuidString)"
            case .addPicker(let dayIndex, _, let lookTime, let initialSlot):
                let slot = initialSlot?.rawValue ?? "any"
                return "picker-\(dayIndex)-\(lookTime.rawValue)-\(slot)"
            case .addNewItem(let dayIndex, let slot, let lookTime):
                return "new-\(dayIndex)-\(slot.rawValue)-\(lookTime.rawValue)"
            case .addToWardrobe(let category):
                return "wardrobe-\(category.rawValue)"
            case .captureLook(let dayIndex, let lookTime):
                return "capture-\(dayIndex)-\(lookTime.rawValue)"
            case .completeLook(let dayIndex, let lookTime):
                return "complete-\(dayIndex)-\(lookTime.rawValue)"
            }
        }
    }

    /// Signature-keyed memo for advisor work that used to run on every body
    /// evaluation (OutfitChangeAdvisor scoring, unworn-nudge filtering,
    /// per-tile availability). Deliberately NOT @Observable.
    private final class AdvisorMemo {
        var changeSuggestions: [String: (signature: String, value: [OutfitChangeSuggestion])] = [:]
        var unwornNudge: (signature: String, value: UnwornNudge?)?
        var gapNudge: (signature: String, value: WardrobeGapAnalyzer.Gap?)?
        var availability: [String: (signature: String, value: AvailabilityStatus)] = [:]
        var layerTipJacket: [String: (signature: String, value: UUID?)] = [:]
    }
    
    // MARK: - Computed Properties
    
    private var availableGarments: [Garment] {
        availableGarmentsCache
    }

    private var latestWearByGarmentID: [UUID: Date] {
        cachedLatestWearByGarmentID
    }
    
    // MARK: - Body
    
    // The modifier chain is split across properties so each piece type-checks on its own.
    var body: some View {
        plannerWithSheets
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                refreshCurrentDate()
                styleSwipeOffered = StyleSwipeSchedule.shouldOfferToday()
                // Events may have changed while the app was in the background.
                if CalendarContextPreferences.deviceCalendarEnabled {
                    calendarUnderstandingDidChange()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
                // EventKit posts this in bursts (sync, edits); re-read once it settles.
                calendarRefreshTask?.cancel()
                calendarRefreshTask = Task {
                    try? await Task.sleep(for: .milliseconds(800))
                    guard !Task.isCancelled else { return }
                    calendarUnderstandingDidChange()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .calendarUnderstandingChanged)) { note in
                handleCalendarUnderstandingChanged(note)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                refreshCurrentDate()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background {
                    flushDirtyPlans()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .plannerFlushDirtyPlans)) { _ in
                flushDirtyPlans()
            }
            .onChange(of: appIntentRouter.pendingAction) { _, newAction in
                if newAction != nil {
                    performPendingIntentAction()
                }
            }
    }

    private func handleCalendarUnderstandingChanged(_ note: Notification) {
        // The work dress code changed in Settings: work days get a fresh look.
        let replan = note.userInfo?["replanWorkDays"] as? Bool == true
        let workDays: Set<Int> = replan
            ? Set(cachedCalendarContexts.filter { $0.value.dayOccasion == .work }.keys)
            : []
        // "Restyle the coming days" after changing the stylist.
        let allDays = note.userInfo?["replanAllDays"] as? Bool == true
        calendarUnderstandingDidChange(replanning: allDays ? Set(boardState.days.indices) : workDays)
        learnOccasionsFromHistory()
    }

    private var plannerStack: some View {
        NavigationStack {
            plannerContent
                .navigationTitle(String(localized: "planner_board_title"))
                .minimalCollapsingNavBar()
                .toolbar {
                    // RTL: leading = visual right → profile. Trailing = visual left → stats.
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink {
                            ProfileView()
                                .withLocalAppBackdrop()
                        } label: {
                            plannerProfileAvatar
                        }
                        .accessibilityLabel(String(localized: "nav_profile"))
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            StatsView()
                                .withLocalAppBackdrop()
                        } label: {
                            Image(systemName: "chart.bar.fill")
                                .font(.body.weight(.semibold))
                        }
                        .accessibilityLabel(String(localized: "nav_stats"))
                    }
                }
        }
        .onAppear(perform: handleAppear)
        .onChange(of: weather.forecasts) { _, newValue in
            handleForecastChange(newValue)
        }
        .onChange(of: allGarments.count) { _, newValue in
            handleGarmentChange(newValue)
            refreshAffinityCaches()
        }
        .onChange(of: wearEvents.count) { _, _ in
            refreshAffinityCaches()
            learnOccasionsFromHistory()
        }
        .onChange(of: dismissedOutfits.count) { _, _ in
            refreshAffinityCaches()
        }
        .onChange(of: recommendationEvents.count) { _, _ in
            // Contextual comfort and taste must include newly recorded feedback.
            refreshAffinityCaches()
        }
        .onChange(of: allowRepeatedItems) { _, _ in
            updateAvailableGarments()
            advisorMemo.changeSuggestions.removeAll()
            advisorMemo.availability.removeAll()
            advisorMemo.layerTipJacket.removeAll()
        }
        .alert(String(localized: "error_title"), isPresented: $boardState.showUnavailableAlert) {
            Button(String(localized: "action_confirm"), role: .cancel) { }
        } message: {
            Text(boardState.alertMessage)
        }
    }

    private var plannerWithSheets: some View {
        plannerStack
            .environment(\.exposureSurfaceActive, exposureSurfaceActive && activeSheet == nil &&
                         !showStyleSwipe && !showFeedbackAlert && !boardState.showUnavailableAlert)
            .onReceive(NotificationCenter.default.publisher(for: .confirmWornFromWidget)) { _ in
                confirmWorn(dayIndex: 0)
            }
            .onReceive(NotificationCenter.default.publisher(for: .dayPlanChangedOutside)) { notification in
                // Already saved by the widget / notification path; reload that day so the
                // board (and its next save) matches the store.
                guard let date = notification.userInfo?["date"] as? Date,
                      let index = boardState.days.firstIndex(where: { Calendar.current.isDate($0.date, inSameDayAs: date) })
                else { return }
                var usedIDs: Set<UUID> = []
                applyPlan(DayPlanService.shared.planFor(date: date, context: context), dayIndex: index, usedIDs: &usedIDs)
            }
            .onReceive(NotificationCenter.default.publisher(for: .widgetFeedbackPending)) { _ in
                applyWidgetFeedback()
            }
            .onReceive(NotificationCenter.default.publisher(for: .openPlannerDay)) { notification in
                guard let date = notification.userInfo?["date"] as? Date,
                      let index = boardState.days.firstIndex(where: { Calendar.current.isDate($0.date, inSameDayAs: date) })
                else { return }
                selectedDayIndex = index
                expandedWornDayDates.insert(boardState.days[index].date)
                expandedDayDetails.insert(index)
            }
            .onReceive(NotificationCenter.default.publisher(for: .buildLookAroundGarment)) { notification in
                guard let id = notification.userInfo?["garmentID"] as? UUID else { return }
                buildLook(around: id)
            }
            .sheet(item: $activeSheet) { sheet in
                plannerSheet(sheet)
            }
            .fullScreenCover(isPresented: $showStyleSwipe) {
                StyleSwipeView(deckSize: styleSwipeDeckSize) {
                    styleSwipeOffered = StyleSwipeSchedule.shouldOfferToday()
                    styleSwipeDeckSize = StyleSwipeSchedule.nextDeckSize
                    refreshAffinityCaches()
                }
                .environmentObject(auth)
            }
    }

    @ViewBuilder
    private func plannerSheet(_ sheet: PlannerSheet) -> some View {
        switch sheet {
        case .garmentMenu(let garment):
            garmentSheet(garment)
        case .addPicker(let dayIndex, let slots, let lookTime, let initialSlot):
            addPickerSheet(dayIndex: dayIndex, slots: slots, lookTime: lookTime, initialSlot: initialSlot)
        case .addNewItem(let dayIndex, let slot, let lookTime):
            addNewItemSheet(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
        case .addToWardrobe(let category):
            AddGarmentView(initialCategory: category) { _ in
                activeSheet = nil
                // The new item can fill tomorrow's looks; today's stay as they are.
                scheduleGenerateAllOutfits(fillMissingOnly: true)
            }
        case .captureLook(let dayIndex, let lookTime):
            let day = boardState.days[dayIndex]
            let slots = lookTime == .evening ? day.eveningSlots : day.slots
            LookCaptureView(
                lookDate: day.date,
                isEvening: lookTime == .evening,
                garmentIDs: OutfitSlot.allCases.compactMap { slots[$0]?.garmentID }
            )
        case .completeLook(let dayIndex, let lookTime):
            LookCompletionView(look: PurchaseScorer.PlannedLookRequest(
                garmentIDs: OutfitSlot.displayOrder.compactMap { assignmentIDs(dayIndex: dayIndex, lookTime: lookTime)[$0] },
                date: boardState.days[dayIndex].date,
                isEvening: lookTime == .evening,
                ctx: recoContext(for: dayIndex, isEvening: lookTime == .evening),
                hasWeather: forecastForLook(dayIndex: dayIndex, isEvening: lookTime == .evening) != nil
            ))
        }
    }

    private var plannerContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                if allGarments.isEmpty {
                    plannerSubtitle
                    emptyWardrobeCard
                } else {
                    if !boardState.days.isEmpty {
                        dayColumn(for: 0)
                    }

                    plannerSuggestionSection

                    if boardState.days.count > 1 {
                        upcomingDaysSection
                    }
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, DS.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, DS.Spacing.xs)
            .padding(.bottom, DS.Spacing.lg)
        }
        .frame(maxWidth: .infinity)
        .withLocalAppBackdrop()
        .overlay(alignment: .bottom) {
            if let statusToast {
                Text(statusToast)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.vertical, DS.Spacing.sm)
                    .liquidGlassSurface(cornerRadius: DS.Radius.chip, castsShadow: true)
                    .padding(.bottom, DS.Spacing.lg)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(reduceMotion ? nil : DS.Animation.standard, value: statusToast)
    }

    private var upcomingDaysSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack(spacing: DS.Spacing.sm) {
                Text(String(localized: "planner_coming_up"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)
                    .accessibilityHidden(true)
            }
            ForEach(Array(boardState.days.dropFirst().prefix(2))) { day in
                dayColumn(for: day.id)
            }
        }
    }

    // MARK: - One optional suggestion, after today's outfit

    private enum PlannerSuggestionKind: String, Identifiable {
        case workDress, calendar, gap, rediscover, styleSwipe
        var id: String { rawValue }
    }

    private var availablePlannerSuggestions: [PlannerSuggestionKind] {
        guard !allGarments.isEmpty, !boardState.days.isEmpty else { return [] }
        // Give a question that changes today's outfit the whole attention slot.
        guard plannerQuestion?.dayIndex != 0 else { return [] }
        var options: [PlannerSuggestionKind] = []
        if showsWorkDressCodeCard { options.append(.workDress) }
        if showsCalendarConnectCard { options.append(.calendar) }
        if wardrobeGapNudge != nil { options.append(.gap) }
        let offersSwipe = styleSwipeOffered && StyleSwipeDeckBuilder.isEligible(allGarments)
        if offersSwipe && StyleSwipeSchedule.needsOnboarding { options.append(.styleSwipe) }
        if !rediscoveryDismissed, canReplanForCalendar(0), !isUniformOnlyDay(0), unwornNudge != nil {
            options.append(.rediscover)
        }
        if offersSwipe && !StyleSwipeSchedule.needsOnboarding { options.append(.styleSwipe) }
        return options
    }

    @ViewBuilder
    private var plannerSuggestionSection: some View {
        let options = availablePlannerSuggestions
        if let kind = preferredSuggestion.flatMap({ options.contains($0) ? $0 : nil }) ?? options.first {
            PlannerSuggestionCard(
                title: suggestionTitle(kind), message: suggestionMessage(kind),
                systemImage: suggestionIcon(kind), onDismiss: { dismissSuggestion(kind) }
            ) {
                if options.count > 1 {
                    Menu {
                        ForEach(options) { option in
                            Button {
                                withAnimation(reduceMotion ? nil : DS.Animation.standard) {
                                    preferredSuggestion = option
                                }
                            } label: {
                                if kind == option {
                                    Label(suggestionTitle(option), systemImage: "checkmark")
                                } else {
                                    Text(suggestionTitle(option))
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(String(localized: "planner_more_suggestions"))
                }
            } actions: {
                plannerSuggestionActions(kind)
            }
        }
    }

    private func suggestionTitle(_ kind: PlannerSuggestionKind) -> String {
        switch kind {
        case .workDress: return String(localized: "work_dress_question")
        case .calendar: return String(localized: "calendar_connect_title")
        case .gap:
            guard let gap = wardrobeGapNudge else { return String(localized: "planner_more_suggestions") }
            return WardrobeGapsSection.title(for: gap, garmentsByID: [:])
        case .rediscover: return String(localized: "planner_unworn_nudge_title")
        case .styleSwipe: return String(localized: "style_swipe_title")
        }
    }

    private func suggestionMessage(_ kind: PlannerSuggestionKind) -> String {
        switch kind {
        case .workDress: return String(localized: "work_dress_question_subtitle")
        case .calendar: return String(localized: "calendar_connect_subtitle")
        case .gap:
            return wardrobeGapNudge.map { WardrobeGapsSection.reasonText(for: $0.reason) } ?? ""
        case .rediscover:
            guard let nudge = unwornNudge else { return "" }
            return String(format: NSLocalizedString("planner_unworn_nudge_message_format", comment: ""), nudge.count, nudge.sampleTitle)
        case .styleSwipe:
            return String(format: NSLocalizedString(
                StyleSwipeSchedule.needsOnboarding ? "style_swipe_entry_onboarding_format" : "style_swipe_entry_daily_format",
                comment: ""
            ), styleSwipeDeckSize)
        }
    }

    private func suggestionIcon(_ kind: PlannerSuggestionKind) -> String {
        switch kind {
        case .workDress: return "briefcase"
        case .calendar: return "calendar.badge.checkmark"
        case .gap: return "hanger"
        case .rediscover: return "clock.arrow.circlepath"
        case .styleSwipe: return "rectangle.stack"
        }
    }

    @ViewBuilder
    private func plannerSuggestionActions(_ kind: PlannerSuggestionKind) -> some View {
        switch kind {
        case .workDress:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: DS.Spacing.xs)], spacing: DS.Spacing.xs) {
                ForEach(WorkDressCode.allCases) { code in
                    Button {
                        DS.haptic(0.4)
                        setWorkDressCode(code)
                    } label: {
                        Label(code.title, systemImage: code.icon)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(PlannerSuggestionActionStyle())
                }
            }
        case .calendar:
            Button {
                Task { _ = await CalendarContextService.shared.connect() }
            } label: {
                Label(String(localized: "planner_connect_calendar_action"), systemImage: "calendar.badge.plus")
            }
            .buttonStyle(PlannerSuggestionActionStyle())
        case .gap:
            if let gap = wardrobeGapNudge {
                gapSuggestionActions(gap)
            }
        case .rediscover:
            Button {
                DS.haptic(0.4)
                prioritizeUnwornInToday()
            } label: {
                Label(String(localized: "planner_unworn_nudge_action"), systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(PlannerSuggestionActionStyle())
        case .styleSwipe:
            Button {
                styleSwipeDeckSize = StyleSwipeSchedule.nextDeckSize
                showStyleSwipe = true
            } label: {
                Label(String(localized: "planner_explore_style_action"), systemImage: "rectangle.stack")
            }
            .buttonStyle(PlannerSuggestionActionStyle())
        }
    }

    private func gapSuggestionActions(_ gap: WardrobeGapAnalyzer.Gap) -> some View {
        // Adaptive actions wrap for long Hebrew labels and accessibility text sizes.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: DS.Spacing.xs)], spacing: DS.Spacing.xs) {
            Button {
                DS.haptic(0.4)
                activeSheet = .addToWardrobe(gap.suggestion.category)
            } label: {
                Label(
                    String(format: NSLocalizedString("planner_gap_add_format", comment: ""),
                           gap.suggestion.itemType?.title ?? gap.suggestion.category.title),
                    systemImage: "plus"
                )
                .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(PlannerSuggestionActionStyle())
            NavigationLink {
                ShopPicksView().withLocalAppBackdrop()
            } label: {
                Label(String(localized: "planner_gap_shop"), systemImage: "bag")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(PlannerSuggestionActionStyle())
        }
    }

    private func dismissSuggestion(_ kind: PlannerSuggestionKind) {
        DS.haptic(0.25)
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            switch kind {
            case .workDress:
                let day = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
                UserDefaults.standard.set(day, forKey: "calendar.workQuestionDismissedDay")
                workQuestionDismissedDay = day
            case .calendar:
                UserDefaults.standard.set(true, forKey: "calendar.connectCardDismissed")
                calendarConnectDismissed = true
            case .gap:
                if let gap = wardrobeGapNudge { snoozeGapNudge(gap) }
            case .rediscover:
                rediscoveryDismissed = true
            case .styleSwipe:
                StyleSwipeSchedule.dismissForToday()
                styleSwipeOffered = false
            }
        }
    }

    private var emptyWardrobeCard: some View {
        EmptyWardrobeState(
            title: String(localized: "planner_empty_wardrobe_title"),
            message: String(localized: "planner_empty_wardrobe_message"),
            actionTitle: String(localized: "planner_empty_wardrobe_action")
        ) {
            activeSheet = .addNewItem(dayIndex: 0, slot: .top, lookTime: .day)
        }
        .padding(DS.Spacing.md)
        .modifier(PlannerCardSurface())
    }

    private func handleAppear() {
        let signposter = WearItPerformance.plannerSignposter
        let interval = signposter.beginInterval("planner-restore", id: signposter.makeSignpostID())
        defer { signposter.endInterval("planner-restore", interval) }
        boardState.initializeDays()
        hydrateFromPlans()
        applyWidgetFeedback()
        updateAvailableGarments()
        refreshAffinityCaches()
        refreshCurrentDate()
        #if DEBUG
        if !didRunWearHistoryDebug {
            WearHistoryService.debugCheckConsistency(
                garments: allGarments,
                events: wearEvents
            )
            didRunWearHistoryDebug = true
        }
        #endif
        Task {
            await weather.refreshForecast(source: "OutfitPlannerView.handleAppear")
            boardState.updateForecasts(weather.forecasts)
            lastForecastSignature = forecastSignature(weather.forecasts)
            if CalendarContextPreferences.deviceCalendarEnabled {
                _ = await CalendarContextService.shared.requestDeviceCalendarAccessIfNeeded()
            }
            // Days whose events changed since the app last ran get re-planned below.
            pendingCalendarReplan.formUnion(refreshCalendarContextsAndApplyEvening())
            await tagOccasionsFromHistory()
            if appIntentRouter.pendingAction != nil {
                performPendingIntentAction()
            } else {
                scheduleGenerateAllOutfits(fillMissingOnly: true)
            }
        }
    }

    private func performPendingIntentAction() {
        guard let action = appIntentRouter.consumeAction() else { return }
        switch action {
        case .refreshTodayOutfit:
            guard !boardState.days.isEmpty else { return }
            selectedDayIndex = 0
            refreshDay(0)
        }
    }

    private func handleForecastChange(_ newForecasts: [DayForecast]) {
        let signature = forecastSignature(newForecasts)
        guard signature != lastForecastSignature else { return }
        lastForecastSignature = signature
        boardState.updateForecasts(newForecasts)
        scheduleGenerateAllOutfits(fillMissingOnly: true)
        saveWidgetSnapshot()
    }

    private func handleGarmentChange(_ _: Int) {
        hydrateFromPlans()
        updateAvailableGarments()
        scheduleGenerateAllOutfits(fillMissingOnly: true)
    }

    private func garmentSheet(_ garment: Garment) -> some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DS.Spacing.md) {
                    NavigationLink {
                        EditGarmentView(garment: garment)
                    } label: {
                        VStack(spacing: DS.Spacing.sm) {
                            DSGarmentThumbnail(garment, size: .large)
                            
                            Text(garment.displayTitle)
                                .font(.headline)
                                .foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "planner_go_to_item"))
                    
                    Text(lastWornText(for: garment))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    
                    garmentDetailsSection(for: garment)
                    
                    VStack(spacing: DS.Spacing.md) {
                        Button {
                            markWornToday(garment)
                        } label: {
                            Label(String(localized: "planner_mark_worn_today"), systemImage: "checkmark.circle")
                        }
                        .dsPrimaryButton()
                        
                        HStack(spacing: DS.Spacing.md) {
                            Button {
                                replaceSingleItem(for: garment)
                            } label: {
                                garmentSheetIcon("arrow.triangle.2.circlepath")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "planner_replace_single_item"))
                            
                            NavigationLink {
                                EditGarmentView(garment: garment)
                            } label: {
                                garmentSheetIcon("pencil")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(localized: "planner_go_to_item"))
                            
                            if garment.isCurrentlyUnavailable {
                                Button {
                                    markAvailable(garment)
                                } label: {
                                    garmentSheetIcon("checkmark.circle")
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(String(localized: "planner_mark_available_now"))
                            } else {
                                Menu {
                                    Button(String(localized: "planner_unavailable_1d")) {
                                        markUnavailable(garment, days: 1, target: garmentActionTarget)
                                    }
                                    Button(String(localized: "planner_unavailable_2d")) {
                                        markUnavailable(garment, days: 2, target: garmentActionTarget)
                                    }
                                    Button(String(localized: "planner_unavailable_1w")) {
                                        markUnavailable(garment, days: 7, target: garmentActionTarget)
                                    }
                                    Divider()
                                    Button(String(localized: "planner_mark_unavailable_now"), role: .destructive) {
                                        markUnavailable(garment, target: garmentActionTarget)
                                    }
                                } label: {
                                    garmentSheetIcon("moon.zzz")
                                }
                                .accessibilityLabel(String(localized: "wardrobe_snooze_menu"))
                            }
                        }
                    }
                }
                .padding(DS.Spacing.md)
            }
            .background(Color(.systemBackground))
            .navigationTitle(String(localized: "planner_item_actions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "action_close")) {
                        activeSheet = nil
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
    
    private func garmentSheetIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 44, height: 44)
            .liquidGlassCircle(interactive: true)
    }

    private func addPickerSheet(
        dayIndex: Int,
        slots: [OutfitSlot],
        lookTime: LookTime,
        initialSlot: OutfitSlot?
    ) -> some View {
        NavigationStack {
            PlannerAddPicker(
                dayIndex: dayIndex,
                availableSlots: slots,
                initialSlot: initialSlot,
                recommendedItemsForSlot: { slot in
                    recommendedItemsForSlot(slot, dayIndex: dayIndex, lookTime: lookTime)
                },
                allItemsForSlot: { slot in
                    allItemsForSlot(slot, dayIndex: dayIndex, lookTime: lookTime)
                },
                onSelect: { garment, slot, allowUnavailable in
                    let success = assignGarment(
                        garment,
                        to: slot,
                        dayIndex: dayIndex,
                        lookTime: lookTime,
                        allowUnavailable: allowUnavailable
                    )
                    if success {
                        activeSheet = nil
                    }
                },
                onAddNewItem: { slot in
                    openAddNewItem(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
                },
                onClose: { activeSheet = nil }
            )
        }
    }

    private func addNewItemSheet(dayIndex: Int, slot: OutfitSlot, lookTime: LookTime) -> some View {
        AddGarmentView(initialCategory: slot.allowedCategories.first) { garment in
            guard placementSlot(for: garment, requestedSlot: slot).accepts(garment) else {
                boardState.alertMessage = String(localized: "planner_add_item_category_mismatch")
                boardState.showUnavailableAlert = true
                return
            }
            let success = assignGarment(garment, to: slot, dayIndex: dayIndex, lookTime: lookTime)
            if success {
                activeSheet = nil
            }
        }
    }
    
    // MARK: - Day Column
    
    private func dayColumn(for dayIndex: Int) -> some View {
        let state = boardState.days[dayIndex]
        let dayStatus = lookWearStatus(dayIndex: dayIndex, lookTime: .day)
        let isWornToday = dayTiming(for: dayIndex) == .today && dayStatus == .worn
        let isCollapsed = isWornDayLookCollapsed(dayIndex)
        // Hidden content must not keep scoring or preparing explanations during redraws.
        let reasons = isCollapsed ? [] : lookReasons(for: dayIndex)
        let tip = isCollapsed ? nil : layerTip(for: dayIndex)
        let changes = isCollapsed ? [] : changeSuggestions(for: dayIndex, lookTime: .day)
        let reminder = isCollapsed ? nil : calendarReminder(for: dayIndex)
        let question = isCollapsed ? nil : plannerQuestion.flatMap { $0.dayIndex == dayIndex ? $0 : nil }
        let signature = DayCardSignature(
            dayIndex: dayIndex,
            state: state,
            dayWearStatus: dayStatus,
            isDayLookCollapsed: isCollapsed,
            dynamicTypeSize: dynamicTypeSize,
            isExpanded: isDetailsExpanded(dayIndex),
            isSelected: selectedDayIndex == dayIndex,
            welcomeLine: dayIndex == 0 ? plannerWelcomeLine : nil,
            isConfirmed: isConfirmed(dayIndex),
            forecastKey: state.forecast == nil && weather.isForecastUnavailable
                ? "unavailable" : forecastKey(for: state.forecast),
            assignedSignature: assignedGarmentSignature(for: dayIndex),
            availableSignature: availableGarmentsSignature,
            aiExplanation: isDetailsExpanded(dayIndex) ? aiExplanationText(for: dayIndex) : nil,
            reasons: reasons,
            showsGestureHint: showsGestureHint(for: dayIndex),
            eventLine: dayEventLine(for: dayIndex).map { "\($0.text)|\($0.icon)" },
            reminderLine: [
                reminder.map { reminder in
                    ([reminder.text] + reminder.items.map(\.id.uuidString)).joined(separator: "|")
                },
                workDaySignature(for: dayIndex)
            ].compactMap { $0 }.joined(separator: "#"),
            placeWeather: placeWeatherSignature(for: dayIndex),
            layerTip: tip.map { "\($0.when.rawValue)|\(Int($0.temperatureC.rounded()))|\($0.jacketID?.uuidString ?? "-")" },
            changeSuggestion: changes.first,
            question: question?.key,
            capturePrompts: LookTime.allCases.map { lookTime in
                lookCapturePrompt(dayIndex: dayIndex, lookTime: lookTime, timing: dayTiming(for: dayIndex)) == nil ? "0" : "1"
            }.joined(),
            quickSwap: quickSwapTarget.flatMap { target in
                target.dayIndex == dayIndex ? "\(target.slot.rawValue)-\(target.lookTime.rawValue)" : nil
            },
            isBusy: LookTime.allCases.contains { lookTime in
                swipeBusyKeys.contains(swipeBusyKey(dayIndex: dayIndex, lookTime: lookTime))
            }
        )

        return DayCardContainer(signature: signature) {
            VStack(alignment: .leading, spacing: isCollapsed ? DS.Spacing.sm : DS.Spacing.md) {
                DayCardSection {
                    AnyView(Group {
                        dayTopBar(for: state, dayIndex: dayIndex, isCompact: isCollapsed)

                        if !isWornToday, let schedule = uniformWorkSchedule(for: dayIndex) {
                            workDayRow(dayIndex: dayIndex, schedule: schedule)
                        }
                    })
                }

                DayCardSection {
                    AnyView(Group {
                        if state.assignedGarmentIDs.isEmpty {
                            // A work-clothes-only day has no look of its own to plan.
                            if !isUniformOnlyDay(dayIndex) {
                                emptyDayOutfitPrompt(dayIndex: dayIndex)
                                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                            }
                        } else {
                            swipeableOutfitRow(dayIndex: dayIndex, lookTime: .day, isCompact: isCollapsed)
                                .transition(.opacity)
                            if !isCollapsed {
                                if isWornToday {
                                    collapseWornLookButton(dayIndex: dayIndex)
                                }
                                if !isWornToday {
                                    if showsGestureHint(for: dayIndex) {
                                        gestureHint
                                            .transition(.opacity)
                                    }
                                    availabilityHintsView(for: dayIndex, lookTime: .day)
                                }
                                if let tip {
                                    layerTipRow(tip, dayIndex: dayIndex)
                                        .transition(.opacity)
                                }
                            }
                        }
                    })
                }

                DayCardSection {
                    AnyView(Group {
                        if let reminder {
                            calendarReminderRow(reminder)
                        }

                        if let question {
                            plannerQuestionCard(question)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    })
                }

                DayCardSection {
                    AnyView(Group {
                        if state.useEveningLook {
                            eveningSection(for: dayIndex)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    })
                }

                DayCardSection {
                    AnyView(Group {
                        if !changes.isEmpty {
                            changeSuggestionsView(changes, dayIndex: dayIndex)
                        }
                    })
                }

                DayCardSection {
                    AnyView(Group {
                        if !isCollapsed, !state.assignedGarmentIDs.isEmpty {
                            lookInsightRow(for: dayIndex, reasons: reasons)
                            if !isWornToday { completeLookButton(dayIndex: dayIndex, lookTime: .day) }
                            if isDetailsExpanded(dayIndex) {
                                dayDetailsSection(for: dayIndex, reasons: reasons)
                                    .transition(.opacity)
                            }
                        }
                    })
                }

                DayCardSection {
                    AnyView(Group {
                        if !state.useEveningLook {
                            addEveningLookButton(dayIndex: dayIndex)
                        }
                    })
                }
            }
            .padding(DS.Spacing.md)
            .modifier(PlannerCardSurface(isToday: dayIndex == 0))
        }
        .equatable()
        .animation(reduceMotion ? nil : DS.Animation.standard, value: isCollapsed)
        .onChange(of: dayStatus) { _, status in
            expandedWornDayDates.remove(state.date)
            if status == .worn, quickSwapTarget?.dayIndex == dayIndex, quickSwapTarget?.lookTime == .day {
                quickSwapTarget = nil
            }
        }
        // Generate explanations only when their details are requested, not for
        // every hidden/collapsed card during launch. Reuse cached results.
        .task(id: lookExplanationTaskID(for: dayIndex)) {
            await generateLookExplanationIfNeeded(dayIndex: dayIndex)
        }
    }

    private func emptyDayOutfitPrompt(dayIndex: Int) -> some View {
        Button {
            DS.haptic(0.35)
            selectedDayIndex = dayIndex
            refreshDay(dayIndex)
        } label: {
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: "sparkles")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "planner_empty_day_title"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(String(localized: "planner_empty_day_subtitle"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(DS.Spacing.sm)
            .liquidGlassSurface(
                cornerRadius: DS.Radius.md,
                interactive: true,
                tint: Color.accentColor.opacity(0.08)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Planner Subtitle (title lives in collapsing nav bar)
    
    private var plannerSubtitle: some View {
        HStack(spacing: DS.Spacing.xs) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.tint)
            Text(headerLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .lineLimit(2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, DS.Spacing.xxs)
    }

    private struct UnwornNudge: Equatable {
        let count: Int
        let sampleTitle: String
    }

    private var unwornNudge: UnwornNudge? {
        let signature = [
            availableGarmentsSignature,
            affinityCacheSignature,
            String(Int(currentDate.timeIntervalSince1970 / 86_400)),
            boardState.days.map { forecastKey(for: $0.forecast) }.joined(separator: ",")
        ].joined(separator: "#")
        if let cached = advisorMemo.unwornNudge, cached.signature == signature {
            return cached.value
        }
        let candidates = boardRelevantStaleGarments()
        let value = candidates.first.map {
            UnwornNudge(count: candidates.count, sampleTitle: $0.displayTitle)
        }
        advisorMemo.unwornNudge = (signature, value)
        return value
    }

    // MARK: - Wardrobe gap nudge

    /// Gaps the planner itself runs into: too few items to rotate (only when the
    /// board actually repeats a piece of that kind or a day came out short) and
    /// weather the wardrobe can't dress (light jacket, warm coat, rain).
    private static let plannerGapKinds: Set<WardrobeGapAnalyzer.Kind> = [
        .thinRotation, .lightLayer, .warmOuter, .rainOuter, .rainShoes, .hotWeatherTops
    ]
    private static let gapNudgeSnoozeDays = 14

    private var wardrobeGapNudge: WardrobeGapAnalyzer.Gap? {
        _ = gapNudgeVersion
        let signature = [
            availableGarmentsSignature,
            affinityCacheSignature,
            String(Int(currentDate.timeIntervalSince1970 / 86_400)),
            boardState.days.map { forecastKey(for: $0.forecast) }.joined(separator: ","),
            boardState.days.map { $0.assignedGarmentIDs.map(\.uuidString).joined(separator: ",") }.joined(separator: ";"),
            String(gapNudgeVersion)
        ].joined(separator: "#")
        if let cached = advisorMemo.gapNudge, cached.signature == signature {
            return cached.value
        }
        let value = computeWardrobeGapNudge()
        advisorMemo.gapNudge = (signature, value)
        return value
    }

    private func computeWardrobeGapNudge() -> WardrobeGapAnalyzer.Gap? {
        let wear = WardrobeGapAnalyzer.wearSummary(events: wearEvents)
        let input = WardrobeGapAnalyzer.Input(
            garments: allGarments,
            wearCounts: wear.counts,
            wearDays: wear.days,
            climate: WardrobeGapAnalyzer.climate(
                forecasts: weather.forecasts,
                pastEvents: Array(recommendationEvents.prefix(300))
            ),
            taste: cachedTaste,
            checksRotation: true
        )
        // Categories the board had to repeat (or couldn't fill) right now.
        var seen: [UUID: Int] = [:]
        for day in boardState.days {
            for id in Set(day.assignedGarmentIDs) { seen[id, default: 0] += 1 }
        }
        let repeated = Set(seen.filter { $0.value >= 2 }.keys.compactMap { garment(for: $0)?.category })
        let shortDay = boardState.days.contains { $0.insufficientItemsWarning }
        let snoozed = snoozedGapNudges()
        return WardrobeGapAnalyzer.analyze(input).first { gap in
            guard Self.plannerGapKinds.contains(gap.kind), !snoozed.contains(gap.id) else { return false }
            if gap.kind == .thinRotation {
                return repeated.contains(gap.suggestion.category) || shortDay
            }
            return true
        }
    }

    private func snoozedGapNudges() -> Set<String> {
        let defaults = UserDefaults.standard
        let cutoff = Date().addingTimeInterval(-Double(Self.gapNudgeSnoozeDays) * 86_400).timeIntervalSince1970
        let stored = defaults.dictionary(forKey: "planner.gapNudge.snoozed") as? [String: Double] ?? [:]
        return Set(stored.filter { $0.value >= cutoff }.keys)
    }

    private func snoozeGapNudge(_ gap: WardrobeGapAnalyzer.Gap) {
        let defaults = UserDefaults.standard
        var stored = defaults.dictionary(forKey: "planner.gapNudge.snoozed") as? [String: Double] ?? [:]
        stored[gap.id] = Date().timeIntervalSince1970
        defaults.set(stored, forKey: "planner.gapNudge.snoozed")
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            gapNudgeVersion += 1
        }
    }

    /// Stale garments that are temperature-suitable for at least one of the 3 board days.
    private func boardRelevantStaleGarments() -> [Garment] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -21, to: currentDate) ?? currentDate
        return allGarments.filter { garment in
            guard !garment.isCurrentlyUnavailable else { return false }
            guard isRelevantToBoardDays(garment) else { return false }
            let last = latestWearByGarmentID[garment.id] ?? garment.lastWorn
            return last.map { $0 < cutoff } ?? true
        }
    }

    private func isRelevantToBoardDays(_ garment: Garment) -> Bool {
        boardState.days.contains { day in
            garment.isSuitableFor(temperature: day.effectiveTemperature)
        }
    }

    private func prioritizeUnwornInToday() {
        guard !boardState.days.isEmpty, canReplanForCalendar(0), !isUniformOnlyDay(0) else { return }
        // Prefer long-unworn pieces that fit the 3-day board weather, in unlocked day slots.
        func isStaleAndRelevant(_ garment: Garment) -> Bool {
            guard !garment.isCurrentlyUnavailable else { return false }
            guard isRelevantToBoardDays(garment) else { return false }
            let cutoff = Calendar.current.date(byAdding: .day, value: -21, to: currentDate) ?? currentDate
            let last = latestWearByGarmentID[garment.id] ?? garment.lastWorn
            return last.map { $0 < cutoff } ?? true
        }

        var used = Set(boardState.days.enumerated().flatMap { index, day -> [UUID] in
            if index == 0 { return [] }
            return day.assignedGarmentIDs + day.eveningAssignedGarmentIDs
        })

        for slot in OutfitSlot.allCases {
            guard !boardState.days[0].isLocked(slot) else {
                if let id = boardState.days[0].garmentID(for: slot) { used.insert(id) }
                continue
            }
            let candidates = allGarments
                .filter { slot.accepts($0) && isStaleAndRelevant($0) && !used.contains($0.id) }
                .sorted { lhs, rhs in
                    let l = latestWearByGarmentID[lhs.id] ?? lhs.lastWorn ?? .distantPast
                    let r = latestWearByGarmentID[rhs.id] ?? rhs.lastWorn ?? .distantPast
                    return l < r
                }
            if let pick = candidates.first {
                _ = boardState.assignGarment(
                    pick.id,
                    toDay: 0,
                    toSlot: slot,
                    garments: allGarments,
                    allowUnavailable: false
                )
                used.insert(pick.id)
            }
        }
        boardState.days[0].regenVersion += 1
        persistDayPlan(0)
    }
    
    // MARK: - Day Top Bar
    
    /// Day title with the forecast and any dress-relevant calendar event as
    /// plain subtitle lines (no glass, so they stay readable on any backdrop).
    private var plannerWelcomeLine: String {
        guard let location = weather.locationName, !location.isEmpty else { return greetingLine }
        return "\(greetingLine) · \(location)"
    }

    private func dayTopBar(for state: PlannerDayState, dayIndex: Int, isCompact: Bool = false) -> some View {
        HStack(alignment: .top, spacing: DS.Spacing.xs) {
            VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                if dayIndex == 0, !isCompact {
                    Text(plannerWelcomeLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let titleLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Spacing.xxs))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: DS.Spacing.xs))
                titleLayout {
                    Text(dayName(for: state.id))
                        .font(dayIndex == 0 ? .title2.weight(.bold) : .headline)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Text(formattedDate(state.date))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let forecast = forecastForLook(dayIndex: dayIndex, isEvening: false) {
                    dayWeatherLine(forecast, placeName: dressedPlaceName(for: dayIndex, isEvening: false))
                } else if weather.isForecastUnavailable {
                    Label(String(localized: "weather_forecast_unavailable"), systemImage: "icloud.slash")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let event = dayEventLine(for: dayIndex) {
                    dayEventLabel(event, dayIndex: dayIndex)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            dayActionMenu(for: dayIndex)
        }
    }

    private func dayActionMenu(for dayIndex: Int) -> some View {
        Menu {
            Toggle("planner_allow_repeats", isOn: $allowRepeatedItems)
            Divider()
            Button {
                refreshDay(dayIndex)
            } label: {
                Label(String(localized: "planner_refresh_day"), systemImage: "arrow.clockwise")
            }
            if boardState.days[dayIndex].assignedGarmentIDs.count >= 2 {
                Button {
                    refreshDayLook(dayIndex, variation: .similar)
                } label: {
                    Label(String(localized: "planner_more_like_this"), systemImage: "square.on.square")
                }
                Button {
                    refreshDayLook(dayIndex, variation: .different)
                } label: {
                    Label(String(localized: "planner_something_different"), systemImage: "shuffle")
                }
            }
            // Future looks have no wear prompt on the card; planning lives here.
            if dayTiming(for: dayIndex) == .future,
               !boardState.days[dayIndex].assignedGarmentIDs.isEmpty,
               lookWearStatus(dayIndex: dayIndex, lookTime: .day) != .planned,
               lookWearStatus(dayIndex: dayIndex, lookTime: .day) != .worn {
                Button {
                    handleSwipeConfirm(dayIndex: dayIndex, lookTime: .day)
                } label: {
                    Label(String(localized: "planner_swipe_will_wear"), systemImage: "calendar.badge.checkmark")
                }
            }
            if !boardState.days[dayIndex].assignedGarmentIDs.isEmpty,
               boardState.days[dayIndex].feedback != .loved {
                Button {
                    loveLook(dayIndex: dayIndex)
                } label: {
                    Label(String(localized: "planner_love_it"), systemImage: "heart")
                }
            }
            if dayTiming(for: dayIndex) != .future,
               !boardState.days[dayIndex].assignedGarmentIDs.isEmpty {
                Button {
                    activeSheet = .captureLook(dayIndex: dayIndex, lookTime: .day)
                } label: {
                    Label(String(localized: "look_capture_cta"), systemImage: "camera")
                }
            }
            if dayTiming(for: dayIndex) != .future, isConfirmed(dayIndex) {
                Button {
                    unconfirmDay(dayIndex: dayIndex)
                } label: {
                    Label(String(localized: "planner_undo_confirm"), systemImage: "arrow.uturn.left")
                }
            }
            Toggle(isOn: Binding(
                get: { boardState.days[dayIndex].useEveningLook },
                set: { newValue in
                    boardState.days[dayIndex].useEveningLook = newValue
                    let date = boardState.days[dayIndex].date
                    if newValue {
                        CalendarContextPreferences.setEveningOptedOut(false, on: date)
                        generateEveningOutfit(for: dayIndex)
                    } else {
                        if calendarContext(for: dayIndex).suggestEveningLook {
                            CalendarContextPreferences.setEveningOptedOut(true, on: date)
                        }
                        clearEveningOutfit(for: dayIndex)
                    }
                    persistDayPlan(dayIndex)
                }
            )) {
                Label(String(localized: "planner_evening_look"), systemImage: "moon.stars")
            }
            Button {
                clearDay(dayIndex)
            } label: {
                Label(String(localized: "planner_clear_day"), systemImage: "xmark")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.bold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "planner_day_options"))
    }

    private enum DayTiming {
        case past
        case today
        case future
    }

    private func dayTiming(for dayIndex: Int) -> DayTiming {
        let day = boardState.days[dayIndex].date
        let start = Calendar.current.startOfDay(for: day)
        let today = Calendar.current.startOfDay(for: Date())
        if start == today { return .today }
        return start < today ? .past : .future
    }

    private func dayHeaderLine(for state: PlannerDayState) -> String {
        let dayLabel = dayName(for: state.id)
        let dateText = formattedDate(state.date)
        
        guard let forecast = state.forecast else {
            return String(format: NSLocalizedString("planner_day_header_no_forecast_format", comment: ""), dayLabel, dateText)
        }
        
        let location = weather.locationName?.isEmpty == false
            ? weather.locationName!
            : String(localized: "location_unavailable")
        
        return String(
            format: NSLocalizedString("planner_day_header_format", comment: ""),
            dayLabel,
            dateText,
            forecast.condition.description,
            Int(forecast.lowTempC),
            Int(forecast.highTempC),
            location
        )
    }

    private func isDetailsExpanded(_ dayIndex: Int) -> Bool {
        expandedDayDetails.contains(dayIndex) && !isWornDayLookCollapsed(dayIndex)
    }

    private func isWornDayLookCollapsed(_ dayIndex: Int) -> Bool {
        guard dayIndex < boardState.days.count,
              dayTiming(for: dayIndex) == .today,
              lookWearStatus(dayIndex: dayIndex, lookTime: .day) == .worn else { return false }
        return !expandedWornDayDates.contains(boardState.days[dayIndex].date)
    }

    private func setWornDayLookExpanded(_ expanded: Bool, dayIndex: Int) {
        guard dayIndex < boardState.days.count else { return }
        DS.haptic(0.25)
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            let date = boardState.days[dayIndex].date
            if expanded {
                expandedWornDayDates.insert(date)
            } else {
                expandedWornDayDates.remove(date)
                expandedDayDetails.remove(dayIndex)
                if quickSwapTarget?.dayIndex == dayIndex, quickSwapTarget?.lookTime == .day {
                    quickSwapTarget = nil
                }
            }
        }
    }

    private func collapseWornLookButton(dayIndex: Int) -> some View {
        Button {
            setWornDayLookExpanded(false, dayIndex: dayIndex)
        } label: {
            Label(String(localized: "planner_collapse_worn_look"), systemImage: "chevron.up")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(String(localized: "planner_details_expanded"))
    }

    private func toggleDayDetails(_ dayIndex: Int) {
        selectedDayIndex = dayIndex
        if expandedDayDetails.contains(dayIndex) {
            expandedDayDetails.remove(dayIndex)
        } else {
            expandedDayDetails.insert(dayIndex)
        }
    }

    /// Expanded "why this look": the on-device AI summary when available, then
    /// the concrete reasons (always available, any language), then day hints.
    private func dayDetailsSection(for dayIndex: Int, reasons: [LookReasonBuilder.Reason]) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            if let explanation = aiExplanationText(for: dayIndex) {
                Text(explanation)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(reasons.enumerated()), id: \.offset) { _, reason in
                Label {
                    Text(reasonText(reason))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: reasonIcon(reason))
                        .foregroundStyle(Color.accentColor)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            let hints = combinedHints(for: dayIndex)
            ForEach(Array(hints.enumerated()), id: \.offset) { _, hint in
                Label(hint.text, systemImage: hint.iconName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if hints.isEmpty, reasons.isEmpty, aiExplanationText(for: dayIndex) == nil {
                weatherRecommendationsSection(for: dayIndex)
            }
        }
        .padding(.top, DS.Spacing.xxs)
    }

    @ViewBuilder
    private func weatherRecommendationsSection(for dayIndex: Int) -> some View {
        if dayIndex < boardState.days.count, let forecast = boardState.days[dayIndex].forecast {
            let profile = DayTemperatureProfile(from: forecast)
            let tempRange = "\(Int(profile.lowTemp))°–\(Int(profile.highTemp))°"
            let summary = "\(forecast.condition.description) • \(tempRange)"
            let layeringText = profile.layeringRecommended
                ? String(localized: "planner_reco_layering_yes")
                : String(localized: "planner_reco_layering_no")
            let guidance = recommendationGuidance(for: profile)

            VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                Text(String(localized: "planner_recommendations_title"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(summary)
                    .font(.caption2)
                    .foregroundStyle(.primary)
                Text(layeringText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(guidance)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, DS.Spacing.xxs)
        } else {
            EmptyView()
        }
    }

    private func dayWeatherLine(_ forecast: DayForecast, placeName: String? = nil) -> some View {
        let low = Int(forecast.lowTempC.rounded())
        let high = Int(forecast.highTempC.rounded())
        let rain = Int((forecast.rainProbability * 100).rounded())
        let range = "\(forecast.condition.description) · \(low)°–\(high)°"
        let line = placeName.map { "\($0) · \(range)" } ?? range
        return HStack(spacing: DS.Spacing.xxs) {
            Image(systemName: forecast.condition.icon)
                .foregroundStyle(weatherIconColor(for: forecast.condition))
            Text(line)
                .fixedSize(horizontal: false, vertical: true)
            if rain >= 30 {
                Image(systemName: "umbrella.fill")
                    .foregroundStyle(.blue)
                    .padding(.leading, DS.Spacing.xxs)
                Text("\(rain)%")
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
    }

    /// The calendar event (or Jewish holiday) that changes what to wear today, if any.
    private func dayEventLine(for dayIndex: Int) -> (text: String, icon: String)? {
        let context = calendarContext(for: dayIndex)
        guard let text = context.primaryReason, !text.isEmpty else { return nil }
        return (text, context.headlineIcon)
    }

    /// The headline event. A calendar event opens a "what is this?" menu, so a
    /// misunderstood title is corrected once and remembered.
    @ViewBuilder
    private func dayEventLabel(_ event: (text: String, icon: String), dayIndex: Int) -> some View {
        let label = Label {
            Text(event.text)
                .lineLimit(1)
        } icon: {
            Image(systemName: event.icon)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color.accentColor)
        .labelStyle(DayLineLabelStyle())

        if let title = calendarContext(for: dayIndex).headlineEventTitle, !title.isEmpty {
            Menu {
                Section(String(localized: "calendar_correct_title")) {
                    ForEach(CalendarEventUnderstanding.Kind.correctionChoices, id: \.self) { kind in
                        Button {
                            correctCalendarEvent(title: title, as: kind, dayIndex: dayIndex)
                        } label: {
                            Label(kind.correctionTitle, systemImage: kind.correctionIcon)
                        }
                    }
                }
            } label: {
                label
            }
            .accessibilityHint(Text(String(localized: "calendar_correct_title")))
        } else {
            label
        }
    }

    private func correctCalendarEvent(title: String, as kind: CalendarEventUnderstanding.Kind, dayIndex: Int) {
        CalendarEventCorrections.set(kind, forTitle: title)
        DS.haptic(0.4)
        // Past looks for this title may now mean something else.
        OccasionMemory.forgetRecentTags(context: context)
        learnOccasionsFromHistory()
        calendarUnderstandingDidChange(replanning: [dayIndex])
    }

    // MARK: - Planner questions

    /// At most one question a day, asked only when the answer changes the look.
    private enum PlannerQuestion: Equatable {
        case layer(dayIndex: Int, temperatureC: Double, morning: Int, midday: Int)
        case event(dayIndex: Int, title: String)

        var dayIndex: Int {
            switch self {
            case .layer(let dayIndex, _, _, _), .event(let dayIndex, _): return dayIndex
            }
        }

        var key: String {
            switch self {
            case .layer(_, _, let morning, let midday): return "layer|\(morning)|\(midday)"
            case .event(_, let title): return "event|\(title)"
            }
        }
    }

    private static let dismissedEventQuestionsKey = "planner.dismissedEventQuestions"

    private var plannerQuestion: PlannerQuestion? {
        let today = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        guard plannerQuestionDay != today, !boardState.days.isEmpty else { return nil }
        let nearDays = Array(boardState.days.indices.prefix(3))

        // Today or tomorrow: is it short with a jacket, long, or short?
        for index in nearDays.prefix(2) where canReplanForCalendar(index) {
            let state = boardState.days[index]
            guard state.overrides.temperatureC == nil,
                  ComfortPreferences.answer(for: state.date) == nil,
                  let forecast = forecastForLook(dayIndex: index, isEvening: false) else { continue }
            let profile = DayTemperatureProfile(from: forecast)
            // Rain decides the layer on its own.
            guard profile.rainProbability <= 0.5,
                  ComfortPreferences.isBorderline(
                    temperatureC: profile.effectiveTemp,
                    low: profile.lowTemp,
                    high: profile.highTemp,
                    samples: comfortSamples
                  ) else { continue }
            return .layer(
                dayIndex: index,
                temperatureC: profile.effectiveTemp,
                morning: Int(profile.morningTemp.rounded()),
                midday: Int(profile.afternoonTemp.rounded())
            )
        }

        // An event in the next days the app could not read.
        let dismissed = Set(UserDefaults.standard.stringArray(forKey: Self.dismissedEventQuestionsKey) ?? [])
        for index in nearDays where canReplanForCalendar(index) {
            let unknown = calendarContext(for: index).events.first { event in
                let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
                return !event.isAllDay
                    && event.kind == .none
                    && title.count >= 2
                    && CalendarEventCorrections.kind(forTitle: title) == nil
                    && !dismissed.contains(title.lowercased())
            }
            if let unknown {
                return .event(dayIndex: index, title: unknown.title.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return nil
    }

    @ViewBuilder
    private func plannerQuestionCard(_ question: PlannerQuestion) -> some View {
        switch question {
        case .layer(let dayIndex, let temperatureC, let morning, let midday):
            LayerQuestionCard(
                morningTemp: morning,
                middayTemp: midday,
                onPick: { answerLayerQuestion($0, dayIndex: dayIndex, temperatureC: temperatureC) },
                onDismiss: { closePlannerQuestion() }
            )
        case .event(let dayIndex, let title):
            EventQuestionCard(
                title: title,
                onPick: { kind in
                    closePlannerQuestion()
                    correctCalendarEvent(title: title, as: kind, dayIndex: dayIndex)
                },
                onDismiss: {
                    var dismissed = UserDefaults.standard.stringArray(forKey: Self.dismissedEventQuestionsKey) ?? []
                    dismissed.append(title.lowercased())
                    UserDefaults.standard.set(Array(dismissed.suffix(100)), forKey: Self.dismissedEventQuestionsKey)
                    closePlannerQuestion()
                }
            )
        }
    }

    private func answerLayerQuestion(_ choice: DayLayerChoice, dayIndex: Int, temperatureC: Double) {
        guard dayIndex < boardState.days.count else { return }
        ComfortPreferences.setAnswer(choice, for: boardState.days[dayIndex].date, temperatureC: temperatureC)
        comfortSamples = ComfortPreferences.samples()
        closePlannerQuestion()
        // A fresh look for that day with the answer applied (locked pieces stay).
        calendarUnderstandingDidChange(replanning: [dayIndex])
    }

    private func closePlannerQuestion() {
        let today = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        UserDefaults.standard.set(today, forKey: "planner.questionDay")
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            plannerQuestionDay = today
        }
    }

    private struct CalendarReminder {
        let text: String
        let icon: String
        let items: [Garment]
    }

    /// "Gym · 18:00 · pack your gym clothes" with the pieces to pack. A uniform
    /// work day has its own row (`workDayRow`).
    private func calendarReminder(for dayIndex: Int) -> CalendarReminder? {
        let context = calendarContext(for: dayIndex)
        if let sport = context.sportReminder {
            return CalendarReminder(
                text: String(format: NSLocalizedString("calendar_reminder_sport_format", comment: ""), sport.label),
                icon: "figure.run",
                items: GymKit.kit(from: allGarments)
            )
        }
        return nil
    }

    // MARK: - Uniform work day

    /// The work event and the plans around it, on a work day of a user whose
    /// dress code is a uniform / the same work clothes.
    private func uniformWorkSchedule(for dayIndex: Int) -> WorkDaySchedule? {
        guard activeProfile?.workDressCode == .uniform, dayIndex < boardState.days.count else { return nil }
        return WorkDaySchedule.make(events: calendarContext(for: dayIndex).events)
    }

    /// "Work clothes only" or "my own clothes" for that day (the last answer
    /// carries over), nil before the user ever answered.
    private func workAttire(for dayIndex: Int) -> WorkDayAttire? {
        _ = workAttireVersion
        guard uniformWorkSchedule(for: dayIndex) != nil else { return nil }
        return WorkDayAttirePreferences.choice(on: boardState.days[dayIndex].date)
    }

    /// Work clothes only, and nothing before work: the day has no look to plan.
    private func isUniformOnlyDay(_ dayIndex: Int) -> Bool {
        guard workAttire(for: dayIndex) == .uniform,
              let schedule = uniformWorkSchedule(for: dayIndex) else { return false }
        return schedule.beforeWork == nil
    }

    /// A plan after work that wants its own look (a workout only gets the gym reminder).
    private func afterWorkPlan(_ schedule: WorkDaySchedule) -> CalendarDayEvent? {
        guard let after = schedule.afterWork, after.kind != .sport else { return nil }
        return after
    }

    /// The occasion a look dresses for. On a work-clothes-only day the day look
    /// is for the plan before work and the evening look for the plan after it.
    private func lookOccasion(
        _ calendar: DayCalendarContext,
        dayIndex: Int,
        isEvening: Bool,
        dressCode: WorkDressCode?
    ) -> CalendarOccasionKind {
        let base = calendar.occasion(isEvening: isEvening, workDressCode: dressCode)
        guard base == .none, workAttire(for: dayIndex) == .uniform,
              let schedule = uniformWorkSchedule(for: dayIndex) else { return base }
        if isEvening, let after = afterWorkPlan(schedule) { return after.occasion }
        if !isEvening, let before = schedule.beforeWork, before.kind != .work { return before.occasion }
        return base
    }

    private func workDaySignature(for dayIndex: Int) -> String? {
        guard let schedule = uniformWorkSchedule(for: dayIndex) else { return nil }
        return [
            workAttire(for: dayIndex)?.rawValue ?? "-",
            schedule.beforeWork?.label ?? "",
            schedule.afterWork?.label ?? "",
            allGarments.filter(\.isWorkwear).prefix(3).map(\.id.uuidString).joined(separator: ",")
        ].joined(separator: "|")
    }

    /// "Work day" with the work clothes, a choice between work clothes only and
    /// the user's own clothes, and what that means for the plans around work.
    private func workDayRow(dayIndex: Int, schedule: WorkDaySchedule) -> some View {
        let attire = workAttire(for: dayIndex)
        let workwear = Array(allGarments.filter(\.isWorkwear).prefix(3))
        let title: String = {
            switch attire {
            case .uniform: return String(localized: "calendar_reminder_uniform")
            case .own: return String(localized: "work_day_own_title")
            case nil: return String(localized: "work_day_question")
            }
        }()
        return VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: WorkDressCode.uniform.icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DS.Spacing.xs)
                if !workwear.isEmpty {
                    HStack(spacing: -10) {
                        ForEach(workwear) { garment in
                            DSGarmentThumbnail(garment, size: .small)
                                .scaleEffect(0.8)
                                .frame(width: 40, height: 40)
                        }
                    }
                    .accessibilityHidden(true)
                }
            }

            let attireLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Spacing.xs))
                : AnyLayout(HStackLayout(spacing: DS.Spacing.xs))
            attireLayout {
                ForEach(WorkDayAttire.allCases) { option in
                    let selected = attire == option
                    Button {
                        DS.haptic(0.4)
                        setWorkAttire(option, dayIndex: dayIndex)
                    } label: {
                        Label(option.title, systemImage: option.icon)
                            .font(.footnote.weight(.medium))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .padding(.horizontal, DS.Spacing.xs)
                            .foregroundStyle(selected ? DS.Accent.onFill : Color.primary)
                            .background(
                                RoundedRectangle(cornerRadius: DS.Radius.button, style: .continuous)
                                    .fill(selected ? Color.accentColor : Color(.systemBackground).opacity(0.7))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }

            if attire == .uniform {
                if let before = schedule.beforeWork {
                    workDayNote(
                        String(format: NSLocalizedString("work_day_before_format", comment: ""), before.label),
                        icon: "sunrise"
                    )
                } else {
                    workDayNote(String(localized: "work_day_not_counted"), icon: "chart.bar.xaxis")
                }
            }
        }
        .padding(.horizontal, DS.Spacing.sm)
        .padding(.vertical, DS.Spacing.xs)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
        )
    }

    private func workDayNote(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func setWorkAttire(_ attire: WorkDayAttire, dayIndex: Int) {
        guard dayIndex < boardState.days.count else { return }
        let date = boardState.days[dayIndex].date
        WorkDayAttirePreferences.set(attire, on: date)
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            workAttireVersion += 1
            if attire == .uniform, let schedule = uniformWorkSchedule(for: dayIndex) {
                if schedule.beforeWork == nil {
                    // Only work clothes were worn: the day's look and its wears leave the stats.
                    clearDayLookForWorkClothes(dayIndex, removeWears: true)
                }
                if afterWorkPlan(schedule) != nil,
                   !CalendarContextPreferences.isEveningOptedOut(on: date),
                   !boardState.days[dayIndex].useEveningLook {
                    enableAfterWorkLook(dayIndex: dayIndex)
                }
            }
        }
        persistDayPlan(dayIndex, immediate: true)
        // Other work days follow the new answer; "my own clothes" fills an empty day.
        scheduleGenerateAllOutfits(fillMissingOnly: true)
    }

    private func enableAfterWorkLook(dayIndex: Int) {
        guard dayIndex < boardState.days.count, !boardState.days[dayIndex].useEveningLook else { return }
        boardState.days[dayIndex].useEveningLook = true
        CalendarContextPreferences.setEveningOptedOut(false, on: boardState.days[dayIndex].date)
        generateEveningOutfit(for: dayIndex)
        persistDayPlan(dayIndex)
    }

    /// Empties the day look of a work-clothes-only day (the evening look stays).
    private func clearDayLookForWorkClothes(_ dayIndex: Int, removeWears: Bool) {
        guard dayIndex < boardState.days.count else { return }
        let date = boardState.days[dayIndex].date
        WorkDayAttirePreferences.markApplied(on: date)
        guard !boardState.days[dayIndex].assignedGarmentIDs.isEmpty else { return }
        for slot in OutfitSlot.allCases {
            boardState.days[dayIndex].setGarment(nil, for: slot)
        }
        if removeWears {
            WearEventStore.unmarkWorn(date: date, source: .planner, context: context)
        }
        // Also clears wasWornConfirmed and saves right away.
        setLookWearStatus(dayIndex: dayIndex, lookTime: .day, status: nil)
    }

    private func calendarReminderRow(_ reminder: CalendarReminder) -> some View {
        HStack(spacing: DS.Spacing.sm) {
            Image(systemName: reminder.icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
            Text(reminder.text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DS.Spacing.xs)
            if !reminder.items.isEmpty {
                HStack(spacing: -10) {
                    ForEach(reminder.items) { garment in
                        DSGarmentThumbnail(garment, size: .small)
                            .scaleEffect(0.8)
                            .frame(width: 40, height: 40)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, DS.Spacing.sm)
        .padding(.vertical, DS.Spacing.xs)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
        )
        .accessibilityElement(children: .combine)
    }

    /// One quiet, tappable line under the look: its strongest reason (falling
    /// back to weather guidance or "Why this look?"). Tapping reveals every
    /// reason, the AI summary when available and hints, in a single disclosure.
    private func lookInsightRow(for dayIndex: Int, reasons: [LookReasonBuilder.Reason]) -> some View {
        let expanded = isDetailsExpanded(dayIndex)
        // Lead with the strongest concrete reason; the rest open on tap.
        let text: String = {
            if let first = reasons.first { return reasonText(first) }
            if dayIndex < boardState.days.count, let forecast = boardState.days[dayIndex].forecast {
                return recommendationGuidance(for: DayTemperatureProfile(from: forecast))
            }
            return String(localized: "planner_why_this_look")
        }()
        return Button {
            withAnimation(reduceMotion ? nil : DS.Animation.standard) {
                toggleDayDetails(dayIndex)
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.xxs) {
                Image(systemName: "sparkles")
                    .font(.caption2)
                Text(text)
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                Spacer(minLength: DS.Spacing.sm)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
            .foregroundStyle(.secondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(String(localized: "planner_why_this_look")))
        .accessibilityValue(String(localized: expanded ? "planner_details_expanded" : "planner_details_collapsed"))
    }

    private func recommendationGuidance(for profile: DayTemperatureProfile) -> String {
        if profile.eveningJacketRecommended {
            return String(localized: "planner_reco_guidance_evening_jacket")
        }
        if profile.rainProbability > 0.35 {
            return String(localized: "planner_reco_guidance_rain")
        }
        return profile.smartHints.first?.text ?? String(localized: "planner_weather_default_hint")
    }

    // MARK: - Look Reasons

    private func lookReasons(for dayIndex: Int) -> [LookReasonBuilder.Reason] {
        guard dayIndex < boardState.days.count else { return [] }
        let state = boardState.days[dayIndex]
        let garments = state.assignedGarmentIDs.compactMap { garment(for: $0) }
        guard !garments.isEmpty else { return [] }
        let favoriteColors = cachedTaste.sourceGarmentCount >= 5
            ? cachedTaste.colorShares(limit: 2).filter { $0.share >= 0.15 }.map(\.tag)
            : []
        let calendar = calendarContext(for: dayIndex)
        let dressCode = activeProfile?.workDressCode
        let habit = habitOccasion(calendar, isEvening: false, dressCode: dressCode)
        let followsHabit = !occasionTitle(habit).isEmpty
            && cachedOccasionStyle.lookFollowsHabit(garments, occasion: habit)
        let dayForecast = forecastForLook(dayIndex: dayIndex, isEvening: false)
        return LookReasonBuilder.reasons(
            LookReasonBuilder.Input(
                garments: garments,
                profile: dayForecast.map { DayTemperatureProfile(from: $0) },
                occasion: lookOccasion(calendar, dayIndex: dayIndex, isEvening: false, dressCode: dressCode),
                habitOccasion: followsHabit ? habit : nil,
                lastWorn: cachedLatestWearByGarmentID,
                combination: cachedCombination,
                favoriteColors: favoriteColors,
                now: state.date,
                placeName: dressedPlaceName(for: dayIndex, isEvening: false),
                taste: tasteReason(garments, dayIndex: dayIndex),
                stylist: stylistRules
            ),
            limit: 4
        )
    }

    /// Only while the model really shapes the looks; otherwise it wouldn't be a reason.
    private func tasteReason(_ garments: [Garment], dayIndex: Int) -> TasteInsight? {
        guard let scorer = tasteScorer(ctx: recoContext(for: dayIndex), onlyActive: true) else { return nil }
        let vector = scorer.vector(garments)
        return TasteInsight.all(from: scorer.model).first { $0.isLiked && (vector[$0.name] ?? 0) > 0 }
    }

    private func reasonText(_ reason: LookReasonBuilder.Reason) -> String {
        func format(_ key: String, _ args: CVarArg...) -> String {
            String(format: NSLocalizedString(key, comment: ""), arguments: args)
        }
        func title(_ id: UUID) -> String {
            garment(for: id)?.displayTitle ?? ""
        }
        switch reason {
        case .eveningLayer(let temp):
            return format("look_reason_evening_layer_format", temp)
        case .rainReady:
            return String(localized: "look_reason_rain_ready")
        case .lightForHeat(let temp):
            return format("look_reason_light_heat_format", temp)
        case .warmForCold(let temp):
            return format("look_reason_warm_cold_format", temp)
        case .occasion(let kind):
            return format("look_reason_occasion_format", occasionTitle(kind))
        case .habit(let kind):
            return format("look_reason_habit_format", occasionTitle(kind))
        case .favorite(let id):
            return format("look_reason_favorite_format", title(id))
        case .rotation(let id, let days):
            return format("look_reason_rotation_format", title(id), days)
        case .taste(let insight):
            return format("look_reason_taste_format", insight.text)
        case .stylist(let character, let note):
            return format("stylist_reason_format", character.title, NSLocalizedString("stylist_note_\(note.rawValue)", comment: ""))
        case .provenPair:
            return String(localized: "look_reason_proven_pair")
        case .palette(let palette):
            switch palette {
            case .neutralPlusPop: return String(localized: "look_reason_palette_pop")
            case .tonal: return String(localized: "look_reason_palette_tonal")
            case .analogous: return String(localized: "look_reason_palette_analogous")
            case .complementary: return String(localized: "look_reason_palette_complementary")
            case .neutral, .bold: return String(localized: "look_reason_palette_neutral")
            }
        case .balancedProportions:
            return String(localized: "look_reason_balanced_proportions")
        case .favoriteColor(let color):
            return format("look_reason_favorite_color_format", color.title)
        case .weatherRange(let low, let high):
            return format("look_reason_weather_range_format", low, high)
        case .dressedForPlace(let name, let low, let high):
            return format("look_reason_place_format", name, low, high)
        }
    }

    private func reasonIcon(_ reason: LookReasonBuilder.Reason) -> String {
        switch reason {
        case .eveningLayer: return "moon.stars"
        case .rainReady: return "cloud.rain"
        case .lightForHeat: return "sun.max"
        case .warmForCold: return "thermometer.snowflake"
        case .occasion: return "calendar"
        case .habit: return "checkmark.seal"
        case .favorite: return "star"
        case .rotation: return "arrow.counterclockwise"
        case .taste: return "brain"
        case .stylist(let character, _): return character.icon
        case .provenPair: return "link"
        case .palette: return "swatchpalette"
        case .balancedProportions: return "figure.stand"
        case .favoriteColor: return "paintpalette"
        case .weatherRange: return "thermometer.medium"
        case .dressedForPlace: return "mappin.and.ellipse"
        }
    }

    private func occasionTitle(_ kind: CalendarOccasionKind) -> String {
        switch kind {
        case .shabbat: return String(localized: "look_occasion_shabbat")
        case .holiday: return String(localized: "look_occasion_holiday")
        case .formal, .blackTie: return String(localized: "look_occasion_formal")
        case .socialEvening: return String(localized: "look_occasion_evening_out")
        case .work: return String(localized: "look_occasion_work")
        case .sport: return String(localized: "look_occasion_sport")
        case .travel: return String(localized: "look_occasion_travel")
        case .outdoor: return String(localized: "look_occasion_outdoor")
        case .mourning: return String(localized: "look_occasion_mourning")
        case .socialDay, .none: return ""
        }
    }

    // MARK: - AI Look Explanations (Foundation Models, iOS 26+)

    /// Sendable snapshot for the on-device model. Only structured values leave
    /// the view: garment facts, rounded temps, `CalendarOccasionKind` (never
    /// raw event titles) and a couple of taste facts.
    private func lookExplanationRequest(for dayIndex: Int) -> LookExplanationRequest? {
        guard aiLookExplanationsEnabled else { return nil }
        guard dayIndex < boardState.days.count else { return nil }
        let state = boardState.days[dayIndex]
        let garments = state.assignedGarmentIDs.compactMap { garment(for: $0) }
        guard !garments.isEmpty else { return nil }

        let infos = garments.map { g in
            LookExplanationRequest.GarmentInfo(
                title: g.displayTitle,
                category: g.category.rawValue,
                colors: g.safeColorTags.prefix(2).map(\.rawValue),
                warmth: g.warmth
            )
        }

        var weatherInfo: LookExplanationRequest.WeatherInfo?
        if let forecast = forecastForLook(dayIndex: dayIndex, isEvening: false) {
            let profile = DayTemperatureProfile(from: forecast)
            weatherInfo = LookExplanationRequest.WeatherInfo(
                morningTemp: profile.morningTemp,
                afternoonTemp: profile.afternoonTemp,
                eveningTemp: profile.eveningTemp,
                rainProbability: profile.rainProbability,
                condition: String(describing: forecast.condition)
            )
        }

        let occasionKind = calendarContext(for: dayIndex)
            .occasion(isEvening: false, workDressCode: activeProfile?.workDressCode)
        return LookExplanationRequest(
            date: state.date,
            lookTime: LookTime.day.rawValue,
            garmentIDs: garments.map { $0.id.uuidString },
            garments: infos,
            weather: weatherInfo,
            occasion: occasionKind == .none ? nil : occasionKind.rawValue,
            tastePoints: lookExplanationTastePoints(),
            languageCode: Locale.current.language.languageCode?.identifier ?? "en"
        )
    }

    /// A couple of dominant taste facts, only once enough wardrobe signal exists.
    private func lookExplanationTastePoints() -> [String] {
        guard cachedTaste.sourceGarmentCount >= 5 else { return [] }
        var points: [String] = []
        let colors = cachedTaste.colorShares(limit: 2).filter { $0.share >= 0.15 }
        if !colors.isEmpty {
            points.append("often wears " + colors.map(\.tag.rawValue).joined(separator: " and "))
        }
        if let style = cachedTaste.styleShares(limit: 1).first, style.share >= 0.2 {
            points.append("prefers a \(style.tag.rawValue.replacingOccurrences(of: "_", with: " ")) style")
        }
        return points
    }

    /// Ready explanation for a day, or nil (template text is shown instead).
    private func aiExplanationText(for dayIndex: Int) -> String? {
        guard let request = lookExplanationRequest(for: dayIndex) else { return nil }
        return lookExplanations[request.cacheKey]?.displayText
    }

    /// `.task(id:)` identity — changes whenever anything that affects the
    /// explanation changes, restarting (and cancelling) the generation task.
    private func lookExplanationTaskID(for dayIndex: Int) -> String {
        guard isDetailsExpanded(dayIndex), scenePhase == .active else {
            return "inactive-\(dayIndex)"
        }
        return lookExplanationRequest(for: dayIndex)?.cacheKey ?? "none-\(dayIndex)"
    }

    private func generateLookExplanationIfNeeded(dayIndex: Int) async {
        guard #available(iOS 26.0, *) else { return }
        guard isDetailsExpanded(dayIndex), scenePhase == .active, !Task.isCancelled else { return }
        guard let request = lookExplanationRequest(for: dayIndex) else { return }
        guard lookExplanations[request.cacheKey] == nil else { return }
        guard LookExplanationAvailability.isSupported else { return }
        let signposter = WearItPerformance.plannerSignposter
        let interval = signposter.beginInterval("requested-explanation", id: signposter.makeSignpostID())
        defer { signposter.endInterval("requested-explanation", interval) }
        // The generation itself loads its session; avoid prewarming a separate
        // disposable session immediately before the actual request.
        guard let result = await LookExplanationService.shared.explanation(for: request) else { return }
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
            lookExplanations[request.cacheKey] = result
        }
    }

    private func compactHintChip(_ hint: PlannerHint) -> some View {
        HStack(spacing: DS.Spacing.xxs) {
            Image(systemName: hint.iconName)
                .font(.caption2)
                .foregroundStyle(hintTintColor(for: hint.style))
            Text(hint.text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, DS.Spacing.xs)
        .padding(.vertical, DS.Spacing.xxs)
        .liquidGlassPill()
    }

    private func detailHintRow(_ hint: PlannerHint) -> some View {
        HStack(spacing: DS.Spacing.xxs) {
            Image(systemName: hint.iconName)
                .font(.caption2)
                .foregroundStyle(hintTintColor(for: hint.style))
            Text(hint.text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    /// Invalidation key for memoized advisor work. Covers everything that can
    /// change a suggestion: assignments across all days (exclusions), forecast,
    /// wardrobe availability, affinity caches, locks, links and overrides.
    private func advisorSignature(for dayIndex: Int) -> String {
        guard dayIndex < boardState.days.count else { return "" }
        let state = boardState.days[dayIndex]
        var parts: [String] = [
            forecastKey(for: state.forecast),
            availableGarmentsSignature,
            affinityCacheSignature,
            String(calendarContextsVersion),
            String(state.date.timeIntervalSince1970),
            state.overrides.desiredFormality.map(String.init) ?? "-",
            state.eveningLinkedSlots.map(\.rawValue).sorted().joined(separator: ",")
        ]
        for index in boardState.days.indices {
            parts.append(assignedGarmentSignature(for: index))
        }
        for slot in OutfitSlot.allCases {
            parts.append(state.isLocked(slot) ? "1" : "0")
            parts.append(state.isEveningLocked(slot) ? "1" : "0")
        }
        return parts.joined(separator: "#")
    }

    // MARK: - Cool Hours Jacket Tip

    /// A short-sleeve day look with no layer while the morning or evening is
    /// cool for this user: offer their best jacket for it.
    private struct LayerTip: Equatable {
        enum When: String { case morning, evening, both }
        let when: When
        let temperatureC: Double
        /// Nil when the wardrobe has no jacket for it.
        let jacketID: UUID?
    }

    private static let layerTipDaysKey = "planner.layerTip.answeredDays"

    private static func storedLayerTipDays() -> Set<Double> {
        Set(UserDefaults.standard.array(forKey: layerTipDaysKey) as? [Double] ?? [])
    }

    private func layerTip(for dayIndex: Int) -> LayerTip? {
        guard dayIndex < boardState.days.count else { return nil }
        let timing = dayTiming(for: dayIndex)
        guard timing != .past else { return nil }
        let state = boardState.days[dayIndex]
        let dayKey = Calendar.current.startOfDay(for: state.date).timeIntervalSince1970
        guard !state.assignedGarmentIDs.isEmpty,
              state.garmentID(for: .outer) == nil,
              state.overrides.temperatureC == nil,
              !layerTipAnsweredDays.contains(dayKey),
              ComfortPreferences.answer(for: state.date) != .shortNoLayer,
              lookWearStatus(dayIndex: dayIndex, lookTime: .day) != .worn,
              let topID = state.garmentID(for: .top),
              garment(for: topID)?.sleeveLength == .short,
              let dayForecast = forecastForLook(dayIndex: dayIndex, isEvening: false) else { return nil }

        let threshold = ComfortPreferences.coolHourJacketBelowC(
            coolHourSamples,
            warmthSensitivity: activeProfile?.warmthSensitivity ?? 3
        )
        // Today's morning is over by ten; an evening look dresses the evening itself.
        let morningCounts = timing == .future || Calendar.current.component(.hour, from: Date()) < 10
        let morning = DayTemperatureProfile(from: dayForecast).morningTemp
        let morningCool = morningCounts && morning < threshold
        var evening: Double?
        if !state.useEveningLook {
            let eveningForecast = forecastForLook(dayIndex: dayIndex, isEvening: true) ?? dayForecast
            evening = DayTemperatureProfile(from: eveningForecast).eveningTemp
        }
        let eveningCool = evening.map { $0 < threshold } ?? false
        guard morningCool || eveningCool else { return nil }

        let when: LayerTip.When = morningCool && eveningCool ? .both : (eveningCool ? .evening : .morning)
        let temperature = [morningCool ? morning : nil, eveningCool ? evening : nil].compactMap { $0 }.min() ?? morning
        return LayerTip(
            when: when,
            temperatureC: temperature,
            jacketID: bestJacket(for: dayIndex, temperatureC: temperature, isEvening: when == .evening)
        )
    }

    /// The user's best-scoring jacket for those hours (a light one unless it's really cold).
    private func bestJacket(for dayIndex: Int, temperatureC: Double, isEvening: Bool) -> UUID? {
        let warmOnly = temperatureC < 14
        let memoKey = "\(dayIndex)-\(isEvening)"
        let signature = "\(advisorSignature(for: dayIndex))|\(warmOnly)"
        if let cached = advisorMemo.layerTipJacket[memoKey], cached.signature == signature {
            return cached.value
        }
        let candidates = availableGarments.filter {
            $0.category == .outer && (warmOnly || TemperatureComfort.isLightLayer($0))
        }
        var value: UUID?
        if !candidates.isEmpty {
            let ctx = recoContext(for: dayIndex, isEvening: isEvening)
            value = candidates
                .map { ($0.id, AIRecommender.shared.score($0, ctx: ctx, modelContext: context)) }
                .max { $0.1 < $1.1 }?.0
        }
        advisorMemo.layerTipJacket[memoKey] = (signature, value)
        return value
    }

    private func layerTipRow(_ tip: LayerTip, dayIndex: Int) -> some View {
        let jacket = tip.jacketID.flatMap { garment(for: $0) }
        let degrees = Int(tip.temperatureC.rounded())
        let titleKey: String
        switch tip.when {
        case .morning: titleKey = "planner_layer_tip_morning_format"
        case .evening: titleKey = "planner_layer_tip_evening_format"
        case .both: titleKey = "planner_layer_tip_both_format"
        }
        return HStack(spacing: DS.Spacing.sm) {
            if let jacket {
                DSGarmentThumbnail(jacket, size: .small)
                    .scaleEffect(0.8)
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "jacket")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 40, height: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: NSLocalizedString(titleKey, comment: ""), degrees))
                    .font(.caption.weight(.semibold))
                Text(
                    jacket.map {
                        String(format: NSLocalizedString("planner_layer_tip_take_format", comment: ""), $0.displayTitle)
                    } ?? String(localized: "planner_layer_tip_none")
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                if jacket != nil {
                    takeLayerTip(tip, dayIndex: dayIndex)
                } else {
                    DS.haptic(0.4)
                    activeSheet = .addToWardrobe(.outer)
                }
            } label: {
                Text(jacket != nil
                     ? String(localized: "planner_layer_tip_add")
                     : String(localized: "planner_layer_tip_add_wardrobe"))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, DS.Spacing.sm)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(SoftPressButtonStyle())
            Button {
                skipLayerTip(tip, dayIndex: dayIndex)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "planner_layer_tip_dismiss"))
        }
        .padding(.horizontal, DS.Spacing.sm)
        .padding(.vertical, DS.Spacing.xs)
        .liquidGlassSurface(cornerRadius: DS.Radius.md, tint: Color.accentColor.opacity(0.08))
    }

    private func takeLayerTip(_ tip: LayerTip, dayIndex: Int) {
        guard let id = tip.jacketID, dayIndex < boardState.days.count else { return }
        ComfortPreferences.recordCoolHours(temperatureC: tip.temperatureC, tookJacket: true)
        coolHourSamples = ComfortPreferences.coolHourSamples()
        markLayerTipAnswered(dayIndex)
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            boardState.days[dayIndex].setGarment(id, for: .outer)
        }
        persistDayPlan(dayIndex)
        DS.haptic(0.4)
    }

    private func skipLayerTip(_ tip: LayerTip, dayIndex: Int) {
        // "Not needed" with a jacket on hand teaches the threshold; without one it says nothing.
        if tip.jacketID != nil {
            ComfortPreferences.recordCoolHours(temperatureC: tip.temperatureC, tookJacket: false)
            coolHourSamples = ComfortPreferences.coolHourSamples()
        }
        DS.haptic(0.3)
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            markLayerTipAnswered(dayIndex)
        }
    }

    private func markLayerTipAnswered(_ dayIndex: Int) {
        guard dayIndex < boardState.days.count else { return }
        let day = Calendar.current.startOfDay(for: boardState.days[dayIndex].date).timeIntervalSince1970
        let weekAgo = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 - 7 * 86_400
        layerTipAnsweredDays = layerTipAnsweredDays.filter { $0 >= weekAgo }.union([day])
        UserDefaults.standard.set(Array(layerTipAnsweredDays), forKey: Self.layerTipDaysKey)
    }

    private func changeSuggestions(for dayIndex: Int, lookTime: LookTime) -> [OutfitChangeSuggestion] {
        guard dayIndex < boardState.days.count else { return [] }
        let day = boardState.days[dayIndex]
        // Check visibility before consulting the score memo: wearing or closing
        // advice must hide even a previously cached suggestion immediately.
        guard lookWearStatus(dayIndex: dayIndex, lookTime: lookTime) != .worn,
              !PlannerChangeSuggestionVisibility.isHidden(
                in: hiddenChangeSuggestionLooks, date: day.date, lookTime: lookTime
              ) else { return [] }
        let filled = lookTime == .evening ? day.eveningAssignedGarmentIDs : day.assignedGarmentIDs
        guard !filled.isEmpty else { return [] }

        let memoKey = "\(dayIndex)-\(lookTime.rawValue)"
        let signature = advisorSignature(for: dayIndex)
        if let cached = advisorMemo.changeSuggestions[memoKey], cached.signature == signature {
            return cached.value
        }

        let ctx = recoContext(for: dayIndex, isEvening: lookTime == .evening)
        let pool = recommendedPool(referenceDate: day.date, ctx: ctx)
        var excluded = Set<UUID>()
        for (index, other) in boardState.days.enumerated() where index != dayIndex {
            excluded.formUnion(other.assignedGarmentIDs)
            excluded.formUnion(other.eveningAssignedGarmentIDs)
        }
        let value = OutfitChangeAdvisor.suggestions(
            day: day,
            lookTime: lookTime,
            garments: allGarments,
            pool: pool,
            ctx: ctx,
            modelContext: context,
            excludedIDs: excluded
        )
        advisorMemo.changeSuggestions[memoKey] = (signature, value)
        return value
    }

    private func changeSuggestionsView(_ suggestions: [OutfitChangeSuggestion], dayIndex: Int) -> some View {
        // Only the strongest suggestion: one optional nudge keeps the card light.
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            ForEach(suggestions.prefix(1)) { suggestion in
                HStack(spacing: DS.Spacing.xxs) {
                    Button {
                        applyChangeSuggestion(suggestion, dayIndex: dayIndex)
                    } label: {
                        HStack(spacing: DS.Spacing.sm) {
                            // The piece it suggests, so it's clear what you'd get.
                            if let better = garment(for: suggestion.betterGarmentID) {
                                DSGarmentThumbnail(better, size: .small)
                                    .scaleEffect(0.8)
                                    .frame(width: 40, height: 40)
                                    .accessibilityHidden(true)
                            } else {
                                Image(systemName: suggestion.slot == .shoes ? "shoe" : "arrow.triangle.2.circlepath")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tint)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(
                                    String(
                                        format: NSLocalizedString("planner_change_slot_format", comment: ""),
                                        changeItemName(garment(for: suggestion.currentGarmentID), slot: suggestion.slot)
                                    )
                                )
                                .font(.caption.weight(.semibold))
                                if let better = garment(for: suggestion.betterGarmentID) {
                                    Text(
                                        String(
                                            format: NSLocalizedString("planner_change_to_format", comment: ""),
                                            better.displayTitle
                                        )
                                    )
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                                }
                                Text(suggestion.reason)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Text(String(localized: "planner_change_apply"))
                                .font(.caption2.weight(.semibold))
                        }
                        .padding(.horizontal, DS.Spacing.sm)
                        .padding(.vertical, DS.Spacing.xs)
                        .liquidGlassPill(interactive: true, tint: Color.accentColor.opacity(0.08))
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)

                    Button {
                        dismissChangeSuggestions(dayIndex: dayIndex, lookTime: suggestion.lookTime)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "action_close"))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "sweatshirt", "jeans": the item's own type, else the slot ("top").
    private func changeItemName(_ garment: Garment?, slot: OutfitSlot) -> String {
        guard let type = garment?.itemType else { return slot.title }
        return type.title
    }

    private func dismissChangeSuggestions(dayIndex: Int, lookTime: LookTime) {
        guard boardState.days.indices.contains(dayIndex) else { return }
        hiddenChangeSuggestionLooks = PlannerChangeSuggestionVisibility.hiding(
            in: hiddenChangeSuggestionLooks, date: boardState.days[dayIndex].date, lookTime: lookTime
        )
    }

    private func applyChangeSuggestion(_ suggestion: OutfitChangeSuggestion, dayIndex: Int) {
        guard boardState.days.indices.contains(dayIndex) else { return }
        let exposurePrevious = assignmentIDs(dayIndex: dayIndex, lookTime: suggestion.lookTime)
        defer { rememberExposureOrigin(previous: exposurePrevious, dayIndex: dayIndex, lookTime: suggestion.lookTime, origin: .slotSwap) }
        guard dayIndex < boardState.days.count else { return }
        guard lookWearStatus(dayIndex: dayIndex, lookTime: suggestion.lookTime) != .worn,
              !PlannerChangeSuggestionVisibility.isHidden(
                in: hiddenChangeSuggestionLooks, date: boardState.days[dayIndex].date, lookTime: suggestion.lookTime
              ) else { return }
        let currentID = suggestion.lookTime == .evening
            ? boardState.days[dayIndex].eveningGarmentID(for: suggestion.slot)
            : boardState.days[dayIndex].garmentID(for: suggestion.slot)
        guard currentID == suggestion.currentGarmentID else { return }
        guard let replacement = garment(for: suggestion.betterGarmentID) else { return }
        let destination = placementSlot(for: replacement, requestedSlot: suggestion.slot)
        guard canPlace(replacement, in: destination, dayIndex: dayIndex, lookTime: suggestion.lookTime) else { return }
        clearStructuralConflicts(for: destination, dayIndex: dayIndex, lookTime: suggestion.lookTime)
        if suggestion.lookTime == .evening {
            boardState.days[dayIndex].setEveningGarment(suggestion.betterGarmentID, for: destination)
        } else {
            boardState.days[dayIndex].setGarment(suggestion.betterGarmentID, for: destination)
            synchronizeEveningLinks(forDay: dayIndex)
        }
        recordDecision(.acceptedAdvice, dayIndex: dayIndex, lookTime: suggestion.lookTime, before: exposurePrevious)
        persistDayPlan(dayIndex)
        DS.haptic(0.4)
    }

    private func smartHintsView(hints: [PlannerHint]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LiquidGlassGroup(spacing: DS.Spacing.xs) {
                HStack(spacing: DS.Spacing.xs) {
                    ForEach(hints.prefix(3)) { hint in
                        HStack(spacing: DS.Spacing.xxs) {
                            Image(systemName: hint.iconName)
                                .font(.caption2)
                                .foregroundStyle(hintTintColor(for: hint.style))
                            Text(hint.text)
                                .font(.caption2)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, DS.Spacing.xs)
                        .padding(.vertical, DS.Spacing.xxs)
                        .liquidGlassPill()
                    }
                }
            }
        }
    }

    private func combinedHints(for dayIndex: Int) -> [PlannerHint] {
        guard dayIndex < boardState.days.count else { return [] }
        let state = boardState.days[dayIndex]
        var hints: [PlannerHint] = []

        if let forecast = forecastForLook(dayIndex: dayIndex, isEvening: false) {
            hints.append(contentsOf: DayTemperatureProfile(from: forecast).smartHints)
        }

        hints.append(contentsOf: fitComfortHints(for: state, dayIndex: dayIndex))
        hints.append(contentsOf: calendarContext(for: dayIndex).hints)
        return hints
    }

    private func fitComfortHints(for state: PlannerDayState, dayIndex: Int) -> [PlannerHint] {
        let temp = state.effectiveTemperature
        let garments = state.assignedGarmentIDs.compactMap { garment(for: $0) }

        let hasTightFit = garments.contains { $0.fitTag == .skinny || $0.fitTag == .slim }
        let hasOversized = garments.contains { $0.fitTag == .oversized }

        var hints: [PlannerHint] = []
        if temp < 12, hasTightFit {
            hints.append(
                PlannerHint(
                    text: String(localized: "hint_fit_tight_cold"),
                    iconName: "thermometer.snowflake",
                    style: .temp
                )
            )
        }
        if temp > 28, hasOversized {
            hints.append(
                PlannerHint(
                    text: String(localized: "hint_fit_oversized_hot"),
                    iconName: "thermometer.sun",
                    style: .temp
                )
            )
        }

        return hints
    }

    private func hintTintColor(for style: PlannerHint.Style) -> Color {
        switch style {
        case .info:
            return .yellow
        case .temp:
            return .orange
        case .rain:
            return .blue
        case .calendar:
            return .purple
        }
    }

    private func inspirationLine(for dayIndex: Int) -> String? {
        guard dayIndex < boardState.days.count else { return nil }
        let day = boardState.days[dayIndex]
        let garments = day.assignedGarmentIDs.compactMap { garment(for: $0) }

        if garments.contains(where: { $0.isFavorite }) {
            return String(localized: "inspire_favorites")
        }

        if let forecast = day.forecast,
           DayTemperatureProfile(from: forecast).eveningJacketRecommended {
            return String(localized: "inspire_evening_jacket")
        }

        if let color = garments.compactMap({ $0.safeColorTags.first?.title }).first {
            return String(format: NSLocalizedString("inspire_color", comment: ""), color)
        }

        return nil
    }
    
    // MARK: - Outfit Row (Compact)

    private func swipeBusyKey(dayIndex: Int, lookTime: LookTime) -> String {
        "\(dayIndex)-\(lookTime.rawValue)"
    }

    private func swipeableOutfitRow(dayIndex: Int, lookTime: LookTime, isCompact: Bool = false) -> some View {
        let busyKey = swipeBusyKey(dayIndex: dayIndex, lookTime: lookTime)
        let timing = dayTiming(for: dayIndex)
        let status = lookWearStatus(dayIndex: dayIndex, lookTime: lookTime)
        // Status badge / confirm gate use per-slot resolution only — not WearEvent presence.
        // Future days stop offering "will wear" once planned; today/past still let a
        // planned look be confirmed as worn.
        let canConfirm: Bool = {
            switch timing {
            case .future:
                return status != .planned && status != .worn
            case .today, .past:
                return status != .worn
            }
        }()
        let confirmTitle: String = {
            switch timing {
            case .future:
                return String(localized: "planner_swipe_will_wear")
            case .today, .past:
                return String(localized: "planner_swipe_did_wear")
            }
        }()
        let notWornTitle: String = {
            switch timing {
            case .future:
                return String(localized: "planner_swipe_will_not_wear")
            case .today, .past:
                return String(localized: "planner_swipe_did_not_wear")
            }
        }()
        let badge: String? = {
            switch status {
            case .worn:
                return String(localized: timing == .future ? "planner_swipe_status_planned" : "planner_swipe_status_worn")
            case .notWorn:
                return String(localized: timing == .future ? "planner_swipe_status_not_planned" : "planner_swipe_status_not_worn")
            case .planned:
                return String(localized: "planner_swipe_status_planned")
            case .none:
                return nil
            }
        }()
        let clearTitle: String? = status == nil ? nil : String(localized: "planner_swipe_clear_status")
        let slotLabel: String = {
            switch lookTime {
            case .day:
                return String(localized: "planner_day_look_a11y")
            case .evening:
                return String(localized: "planner_evening_look")
            }
        }()

        return OutfitLookRow(
            canConfirm: canConfirm,
            isBusy: swipeBusyKeys.contains(busyKey),
            status: status,
            confirmTitle: confirmTitle,
            notWornTitle: notWornTitle,
            replaceTitle: String(localized: "planner_swipe_replace_look"),
            clearStatusTitle: clearTitle,
            statusBadge: badge,
            accessibilitySlotLabel: slotLabel,
            isFuture: timing == .future,
            showsStatusMark: !isCompact,
            allowsReplacement: !isCompact,
            feedback: lookTime == .day ? lookFeedbackActions(for: dayIndex) : nil,
            capturePrompt: lookCapturePrompt(dayIndex: dayIndex, lookTime: lookTime, timing: timing),
            onConfirm: {
                handleSwipeConfirm(dayIndex: dayIndex, lookTime: lookTime)
            },
            onNotWorn: {
                handleSwipeNotWorn(dayIndex: dayIndex, lookTime: lookTime)
            },
            onReplace: {
                handleSwipeReplace(dayIndex: dayIndex, lookTime: lookTime)
            },
            onClearStatus: clearTitle == nil ? nil : {
                handleSwipeClearStatus(dayIndex: dayIndex, lookTime: lookTime)
            }
        ) {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                if isCompact {
                    PlannerWornLookSummary(
                        garments: visibleAssignedSlots(dayIndex: dayIndex, lookTime: .day).compactMap { slot in
                            boardState.days[dayIndex].garmentID(for: slot).flatMap { garment(for: $0) }
                        },
                        onExpand: { setWornDayLookExpanded(true, dayIndex: dayIndex) }
                    )
                } else {
                    outfitRow(for: dayIndex, lookTime: lookTime)
                        .recordLookExposure(exposureSnapshot(dayIndex: dayIndex, lookTime: lookTime),
                            enabled: activeSheet == nil && !showStyleSwipe && !showFeedbackAlert &&
                                !boardState.showUnavailableAlert && status != .worn)
                    if let target = quickSwapTarget, target.dayIndex == dayIndex, target.lookTime == lookTime {
                        quickSwapStrip(for: target)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
    }

    // MARK: - Snap the look

    private func hasLookPost(dayIndex: Int, lookTime: LookTime) -> Bool {
        let day = boardState.days[dayIndex].date
        let evening = lookTime == .evening
        return lookPosts.contains { $0.isEvening == evening && Calendar.current.isDate($0.lookDate, inSameDayAs: day) }
    }

    private func lookCapturePrompt(dayIndex: Int, lookTime: LookTime, timing: DayTiming) -> LookCapturePrompt? {
        let date = boardState.days[dayIndex].date
        let evening = lookTime == .evening
        guard timing != .future,
              !hasLookPost(dayIndex: dayIndex, lookTime: lookTime),
              !LookPostStore.isPromptDismissed(on: date, isEvening: evening) else { return nil }
        return LookCapturePrompt(
            onCapture: { activeSheet = .captureLook(dayIndex: dayIndex, lookTime: lookTime) },
            onDismiss: { LookPostStore.dismissPrompt(on: date, isEvening: evening) }
        )
    }

    // MARK: - Quick swap & love gestures

    /// One-time tip on the first planned look explaining the card gestures.
    private func showsGestureHint(for dayIndex: Int) -> Bool {
        guard !gestureHintSeen, dayIndex < boardState.days.count else { return false }
        let firstPlanned = boardState.days.firstIndex { !$0.assignedGarmentIDs.isEmpty }
        return firstPlanned == dayIndex
    }

    private var gestureHint: some View {
        HStack(alignment: .top, spacing: DS.Spacing.xs) {
            Image(systemName: "hand.draw")
                .font(.subheadline)
                .foregroundStyle(Color.accentColor)
            Text(String(localized: "planner_gesture_hint"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                withAnimation(reduceMotion ? nil : DS.Animation.standard) {
                    gestureHintSeen = true
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(String(localized: "micro_question_skip")))
        }
        .padding(DS.Spacing.sm)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
    }

    private func toggleQuickSwap(_ target: SlotTarget) {
        gestureHintSeen = true
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            quickSwapTarget = quickSwapTarget == target ? nil : target
        }
    }

    private func openGarmentDetails(_ garment: Garment, slot: OutfitSlot, dayIndex: Int, lookTime: LookTime) {
        quickSwapTarget = nil
        garmentActionTarget = SlotTarget(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
        activeSheet = .garmentMenu(garment)
    }

    private func loveLook(dayIndex: Int) {
        guard dayIndex < boardState.days.count,
              boardState.days[dayIndex].feedback != .loved else { return }
        gestureHintSeen = true
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            submitFeedback(for: dayIndex, rating: .loved)
        }
    }

    private func currentGarmentID(for target: SlotTarget) -> UUID? {
        guard target.dayIndex < boardState.days.count else { return nil }
        let day = boardState.days[target.dayIndex]
        if target.lookTime == .evening, !isEveningLinked(dayIndex: target.dayIndex, slot: target.slot) {
            return day.eveningGarmentID(for: target.slot)
        }
        return day.garmentID(for: target.slot)
    }

    /// Inline alternatives for one item, best first. Tap one to swap it in;
    /// the info button opens the full item sheet.
    private func quickSwapStrip(for target: SlotTarget) -> some View {
        let currentID = currentGarmentID(for: target)
        let alternatives = recommendedItemsForSlot(target.slot, dayIndex: target.dayIndex, lookTime: target.lookTime)
            .filter { $0.id != currentID }
            .prefix(8)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Spacing.xs) {
                if let currentID, let current = garment(for: currentID) {
                    Button {
                        openGarmentDetails(current, slot: target.slot, dayIndex: target.dayIndex, lookTime: target.lookTime)
                    } label: {
                        Image(systemName: "info")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .liquidGlassCircle(interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(String(localized: "planner_item_details")))
                }
                if alternatives.isEmpty {
                    Text(String(localized: "planner_no_replacement"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, DS.Spacing.xs)
                }
                ForEach(Array(alternatives)) { candidate in
                    Button {
                        applyQuickSwap(candidate, target: target, replacedID: currentID, offered: alternatives.map(\.id))
                    } label: {
                        DSGarmentThumbnail(candidate, size: .small)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(candidate.displayTitle))
                }
            }
            .padding(.vertical, DS.Spacing.xxs)
        }
    }

    private func applyQuickSwap(_ garment: Garment, target: SlotTarget, replacedID: UUID?, offered: [UUID]) {
        let destination = placementSlot(for: garment, requestedSlot: target.slot)
        guard canPlace(garment, in: destination, dayIndex: target.dayIndex, lookTime: target.lookTime) else { return }
        let before = assignmentIDs(dayIndex: target.dayIndex, lookTime: target.lookTime)
        DS.haptic(0.4)
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            clearStructuralConflicts(for: destination, dayIndex: target.dayIndex, lookTime: target.lookTime)
            if target.lookTime == .evening {
                boardState.days[target.dayIndex].setEveningGarment(garment.id, for: destination)
            } else {
                boardState.days[target.dayIndex].setGarment(garment.id, for: destination)
                synchronizeEveningLinks(forDay: target.dayIndex)
            }
            quickSwapTarget = nil
        }
        recordDecision(.userSwap, dayIndex: target.dayIndex, lookTime: target.lookTime, before: before, offered: offered)
        if let replacedID {
            recordReplacement(
                dayIndex: target.dayIndex,
                replacedID: replacedID,
                replacementID: garment.id,
                lookTime: target.lookTime
            )
            learnUserChoice(garment, over: replacedID, dayIndex: target.dayIndex, lookTime: target.lookTime)
        }
        persistDayPlan(target.dayIndex)
    }

    /// The user picked `chosen` instead of the piece that was in the slot: the
    /// strongest implicit signal we get. Pairwise model update, saved with the
    /// planner's own persist (no extra CloudKit push).
    private func learnUserChoice(_ chosen: Garment, over replacedID: UUID, dayIndex: Int, lookTime: LookTime) {
        guard dayIndex < boardState.days.count,
              replacedID != chosen.id,
              let replaced = garment(for: replacedID) else { return }
        if let snapshot = exposureSnapshot(dayIndex: dayIndex, lookTime: lookTime, origin: .slotSwap) {
            ExposureLog.shared.rememberOrigin(snapshot, session: ExposureLog.shared.sessionToken())
        }
        let ctx = recoContext(for: dayIndex, isEvening: lookTime == .evening)
        AIRecommender.shared.learnPreference(
            chosen: chosen,
            over: replaced,
            ctx: ctx,
            modelContext: context,
            save: false
        )
        // Look level: the look after the swap beats the look before it.
        let day = boardState.days[dayIndex]
        let after = (lookTime == .evening ? day.eveningAssignedGarmentIDs : day.assignedGarmentIDs)
            .compactMap { garment(for: $0) }
        if after.contains(where: { $0.id == chosen.id }) {
            let before = after.map { $0.id == chosen.id ? replaced : $0 }
            AIRecommender.shared.learnLookPreference(
                chosen: after,
                over: before,
                profileID: ctx.profileID,
                modelContext: context,
                save: false
            )
        }
    }

    /// Day-look rating hooks for the look control bar (heart + fine-tune menu).
    private func lookFeedbackActions(for dayIndex: Int) -> LookFeedbackActions {
        let state = boardState.days[dayIndex]
        return LookFeedbackActions(
            isLoved: state.feedback == .loved,
            temperature: state.temperatureFeedback,
            hasReaction: state.feedback == .loved
                || state.feedback == .rejected
                || state.temperatureFeedback != nil,
            onLove: {
                withAnimation(reduceMotion ? nil : DS.Animation.standard) {
                    submitFeedback(for: dayIndex, rating: .loved)
                }
            },
            onNotMyStyle: {
                withAnimation(reduceMotion ? nil : DS.Animation.fast) {
                    submitFeedback(for: dayIndex, rating: .rejected)
                }
            },
            onTemperature: { feedback in
                submitTemperatureFeedback(for: dayIndex, feedback: feedback)
            },
            onFormality: { direction in
                submitFormalityFeedback(for: dayIndex, direction: direction)
            }
        )
    }

    /// DayPlan is source of truth; board mirrors raw fields, with legacy day fallback via plan.
    private func lookWearStatus(dayIndex: Int, lookTime: LookTime) -> LookWearStatus? {
        guard dayIndex < boardState.days.count else { return nil }
        switch lookTime {
        case .day:
            if let local = boardState.days[dayIndex].dayLookWearStatus {
                return local
            }
            // Legacy only: wasWornConfirmed on the current day assignment.
            // Do not use WearEvent presence — that is history and must not stamp a replaced look.
            let date = boardState.days[dayIndex].date
            if let plan = dayPlans.first(where: { Calendar.current.isDate($0.date, inSameDayAs: date) }) {
                return plan.resolvedDayLookWearStatus
            }
            return nil
        case .evening:
            return boardState.days[dayIndex].eveningLookWearStatus
        }
    }

    private func handleSwipeConfirm(dayIndex: Int, lookTime: LookTime) {
        let key = swipeBusyKey(dayIndex: dayIndex, lookTime: lookTime)
        guard !swipeBusyKeys.contains(key) else { return }
        swipeBusyKeys.insert(key)
        defer { swipeBusyKeys.remove(key) }

        switch dayTiming(for: dayIndex) {
        case .future:
            if lookTime == .day {
                confirmPlan(dayIndex: dayIndex)
            }
            setLookWearStatus(dayIndex: dayIndex, lookTime: lookTime, status: .planned)
            showStatusToast(String(localized: "planner_swipe_plan_confirmed_message"))
        case .today, .past:
            if lookTime == .day {
                // Always confirm the *current* assignment so a replacement can update WearEvent garmentIDs.
                // recordWorn updates the existing planner event in place; it does not delete history.
                confirmWorn(dayIndex: dayIndex)
            } else {
                recordDecision(.worn, dayIndex: dayIndex, lookTime: .evening)
                WearHistoryService.recordWorn(
                    date: boardState.days[dayIndex].date,
                    garmentIDs: boardState.days[dayIndex].eveningAssignedGarmentIDs,
                    source: .plannerEvening, context: context
                )
                setLookWearStatus(dayIndex: dayIndex, lookTime: lookTime, status: .worn)
            }
        }
    }

    /// Marks only this look slot as not worn. No taste / affinity / recommendation feedback.
    /// Does not create WearEvent. Does not delete an existing WearEvent.
    private func handleSwipeNotWorn(dayIndex: Int, lookTime: LookTime) {
        let key = swipeBusyKey(dayIndex: dayIndex, lookTime: lookTime)
        guard !swipeBusyKeys.contains(key) else { return }
        guard dayIndex < boardState.days.count else { return }
        swipeBusyKeys.insert(key)
        defer { swipeBusyKeys.remove(key) }

        setLookWearStatus(dayIndex: dayIndex, lookTime: lookTime, status: .notWorn)
        let timing = dayTiming(for: dayIndex)
        showStatusToast(
            String(
                localized: timing == .future
                    ? "planner_swipe_marked_not_planned_message"
                    : "planner_swipe_marked_not_worn_message"
            )
        )
    }

    private func handleSwipeClearStatus(dayIndex: Int, lookTime: LookTime) {
        let key = swipeBusyKey(dayIndex: dayIndex, lookTime: lookTime)
        guard !swipeBusyKeys.contains(key) else { return }
        swipeBusyKeys.insert(key)
        defer { swipeBusyKeys.remove(key) }
        setLookWearStatus(dayIndex: dayIndex, lookTime: lookTime, status: nil)
    }

    private func setLookWearStatus(dayIndex: Int, lookTime: LookTime, status: LookWearStatus?) {
        guard dayIndex < boardState.days.count else { return }
        let date = boardState.days[dayIndex].date
        let plan = DayPlanService.shared.planFor(date: date, context: context)
        if status == .notWorn {
            recordDecision(.notWorn, dayIndex: dayIndex, lookTime: lookTime)
        } else if status != .worn, lookWearStatus(dayIndex: dayIndex, lookTime: lookTime) == .worn {
            recordDecision(.wearCleared, dayIndex: dayIndex, lookTime: lookTime)
        }
        switch lookTime {
        case .day:
            boardState.days[dayIndex].dayLookWearStatus = status
            plan.applyDayLookWearStatus(status)
        case .evening:
            boardState.days[dayIndex].eveningLookWearStatus = status
            plan.applyEveningLookWearStatus(status)
        }
        persistDayPlan(dayIndex, immediate: true)
    }

    /// Neutral replace for one look slot only. No taste / affinity / feedback side effects.
    private func handleSwipeReplace(dayIndex: Int, lookTime: LookTime) {
        let key = swipeBusyKey(dayIndex: dayIndex, lookTime: lookTime)
        guard !swipeBusyKeys.contains(key) else { return }
        guard dayIndex < boardState.days.count else { return }
        swipeBusyKeys.insert(key)
        defer { swipeBusyKeys.remove(key) }

        let didChange = replaceLookNeutrally(dayIndex: dayIndex, lookTime: lookTime)
        if didChange {
            // Reset only this slot. For day, applyDayLookWearStatus(nil) also clears
            // wasWornConfirmed so the replacement cannot inherit .worn via legacy fallback.
            // WearEvents are preserved.
            setLookWearStatus(dayIndex: dayIndex, lookTime: lookTime, status: nil)
            showStatusToast(String(localized: "planner_swipe_replaced_slot_message"))
        }
    }

    private func showStatusToast(_ message: String) {
        withAnimation(DS.Animation.standard) {
            statusToast = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation(DS.Animation.standard) {
                if statusToast == message {
                    statusToast = nil
                }
            }
        }
    }
    
    private func outfitRow(for dayIndex: Int, lookTime: LookTime) -> some View {
        let day = boardState.days[dayIndex]
        let assignedSlots = visibleAssignedSlots(dayIndex: dayIndex, lookTime: lookTime)
        let canAdd = !availableSlots(for: dayIndex, lookTime: lookTime).isEmpty
        return Group {
            if assignedSlots.isEmpty {
                if canAdd {
                    Button {
                        openAddPicker(dayIndex: dayIndex, lookTime: lookTime)
                    } label: {
                        Label(String(localized: "planner_add_to_look"), systemImage: "plus")
                    }
                    .buttonStyle(PlannerSuggestionActionStyle())
                }
            } else {
                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    PlannerOutfitLayout(minimumTileWidth: dynamicTypeSize.isAccessibilitySize ? 132 : 88) {
                        ForEach(assignedSlots, id: \.self) { slot in
                            let isLinked = lookTime == .evening && isEveningLinked(dayIndex: dayIndex, slot: slot)
                            let id: UUID? = {
                                if isLinked {
                                    return day.garmentID(for: slot)
                                } else if lookTime == .evening {
                                    return day.eveningGarmentID(for: slot)
                                } else {
                                    return day.garmentID(for: slot)
                                }
                            }()

                            Group {
                                if let id, let garment = garment(for: id) {
                                    let isLocked = isLinked || (lookTime == .day ? day.isLocked(slot) : day.isEveningLocked(slot))
                                    draggableGarmentTile(
                                        garment: garment,
                                        slot: slot,
                                        dayIndex: dayIndex,
                                        lookTime: lookTime,
                                        isLocked: isLocked,
                                        isLinked: isLinked
                                    )
                                    .transition(.asymmetric(
                                        insertion: .scale(scale: 0.92).combined(with: .opacity),
                                        removal: .opacity
                                    ))
                                }
                            }
                        }
                    }
                    if canAdd {
                        addItemsButton(dayIndex: dayIndex, lookTime: lookTime)
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : DS.Animation.standard, value: assignedSlots)
    }

    private func addItemsButton(dayIndex: Int, lookTime: LookTime) -> some View {
        Button {
            openAddPicker(dayIndex: dayIndex, lookTime: lookTime)
        } label: {
            Label(String(localized: "planner_add_to_look"), systemImage: "plus")
        }
        .buttonStyle(PlannerSuggestionActionStyle())
    }

    @ViewBuilder
    private func lockLinkBadge(isLocked: Bool, isLinked: Bool) -> some View {
        if isLocked || isLinked {
            HStack(spacing: 4) {
                if isLinked {
                    badgeIcon(systemName: "link")
                }
                if isLocked {
                    badgeIcon(systemName: "lock.fill")
                }
            }
            .padding(4)
            // No drop shadow: the glass pill provides enough separation, and
            // per-tile shadows add compositing layers during scroll.
            .liquidGlassPill()
            .padding(4)
        }
    }

    private func badgeIcon(systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary.opacity(0.75))
    }

    @ViewBuilder
    private func availabilityBadge(status: AvailabilityStatus) -> some View {
        switch status {
        case .available:
            EmptyView()
        case .worn:
            availabilityBadgeView(text: String(localized: "planner_badge_worn"))
        case .unavailable:
            availabilityBadgeView(text: String(localized: "planner_badge_unavailable"))
        case .cooldown:
            availabilityBadgeView(text: String(localized: "planner_badge_cooldown"))
        }
    }

    private func availabilityBadgeView(text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .foregroundStyle(.secondary)
            .liquidGlassPill()
            .padding(4)
    }

    @ViewBuilder
    private func availabilityHintsView(for dayIndex: Int, lookTime: LookTime) -> some View {
        let hints = missingSlotHints(for: dayIndex, lookTime: lookTime)
        if !hints.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(hints, id: \.self) { hint in
                    Text(hint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 2)
        }
    }

    private func missingSlotHints(for dayIndex: Int, lookTime: LookTime) -> [String] {
        guard dayIndex < boardState.days.count else { return [] }
        var hints: [String] = []
        let core: [OutfitSlot] = hasOnePiece(dayIndex: dayIndex, lookTime: lookTime)
            ? [.shoes, .outer] : [.top, .bottom, .shoes, .outer]
        let slots = core.filter { slot in
            slot != .outer || shouldShowSlot(slot, dayIndex: dayIndex, lookTime: lookTime)
        }
        let missingSlots = slots.filter { currentGarmentID(for: $0, dayIndex: dayIndex, lookTime: lookTime) == nil }
        guard !missingSlots.isEmpty else { return [] }
        let ctx = recoContext(for: dayIndex, isEvening: lookTime == .evening)
        for slot in missingSlots {
            if eligibleItemsForSlot(slot, dayIndex: dayIndex, lookTime: lookTime, ctx: ctx).isEmpty {
                let slotName = slot.title.lowercased()
                let hint = String(
                    format: NSLocalizedString("planner_no_available_slot_format", comment: ""),
                    slotName
                )
                hints.append(hint)
            }
        }
        return hints
    }

    private func eveningSection(for dayIndex: Int) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Divider().overlay(Color.primary.opacity(0.04))
            Text(String(localized: workAttire(for: dayIndex) == .uniform ? "planner_after_work_look" : "planner_evening_look"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if showsSeparateEveningPlace(dayIndex),
               let forecast = forecastForLook(dayIndex: dayIndex, isEvening: true),
               let name = dressedPlaceName(for: dayIndex, isEvening: true) {
                let low = Int(forecast.lowTempC.rounded())
                let high = Int(forecast.highTempC.rounded())
                Text("\(name) · \(low)°–\(high)°")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if boardState.days[dayIndex].eveningAssignedGarmentIDs.isEmpty {
                outfitRow(for: dayIndex, lookTime: .evening)
            } else {
                swipeableOutfitRow(dayIndex: dayIndex, lookTime: .evening)
            }
            availabilityHintsView(for: dayIndex, lookTime: .evening)
            if !boardState.days[dayIndex].eveningAssignedGarmentIDs.isEmpty,
               lookWearStatus(dayIndex: dayIndex, lookTime: .evening) != .worn {
                completeLookButton(dayIndex: dayIndex, lookTime: .evening)
            }
        }
    }

    private func completeLookButton(dayIndex: Int, lookTime: LookTime) -> some View {
        Button {
            DS.haptic(0.35)
            activeSheet = .completeLook(dayIndex: dayIndex, lookTime: lookTime)
        } label: {
            Label(String(localized: "complete_look_title"), systemImage: "bag.badge.plus")
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .buttonStyle(PlannerSuggestionActionStyle())
    }

    private func addEveningLookButton(dayIndex: Int) -> some View {
        Button {
            DS.haptic(0.35)
            enableAfterWorkLook(dayIndex: dayIndex)
        } label: {
            Label(String(localized: "planner_add_evening_look"), systemImage: "plus")
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .buttonStyle(PlannerSuggestionActionStyle())
    }

    private func shouldShowSlot(_ slot: OutfitSlot, dayIndex: Int, lookTime: LookTime) -> Bool {
        guard dayIndex < boardState.days.count else { return false }
        if slot == .top || slot == .bottom {
            return !hasOnePiece(dayIndex: dayIndex, lookTime: lookTime)
        }
        if slot != .outer {
            return true
        }

        let state = boardState.days[dayIndex]
        if lookTime == .evening {
            if state.eveningGarmentID(for: .outer) != nil {
                return true
            }
        } else if state.garmentID(for: .outer) != nil {
            return true
        }

        // The user's answer for the day ("short with a jacket" / "short, no jacket").
        let lookForecast = forecastForLook(dayIndex: dayIndex, isEvening: lookTime == .evening)
        if lookTime == .day, let choice = ComfortPreferences.answer(for: state.date) {
            let rainy = lookForecast.map { DayTemperatureProfile(from: $0).rainProbability > 0.35 } ?? false
            if choice == .shortWithLayer { return true }
            if choice == .shortNoLayer, !rainy { return false }
        }

        if let forecast = lookForecast {
            let profile = DayTemperatureProfile(from: forecast)
            let diurnal = DiurnalTemps(profile: profile)
            let effective = lookTime == .evening ? profile.eveningTemp : profile.effectiveTemp
            let policy = TemperatureComfort.outerLayerPolicy(
                temperatureC: effective,
                isRaining: profile.rainProbability > 0.35,
                lookTime: lookTime,
                diurnal: diurnal
            )
            switch policy {
            case .suppress:
                return false
            case .lightOnly, .prefer:
                if lookTime == .evening {
                    return profile.eveningJacketRecommended || profile.layeringRecommended || profile.rainProbability > 0.35
                }
                return profile.layeringRecommended || profile.lightLayeringRecommended || profile.rainProbability > 0.35
            }
        }

        return (lookTime == .evening ? state.effectiveTemperature - 2 : state.effectiveTemperature) < RecoContext.outerLayerTempThresholdC
    }
    
    // MARK: - Draggable Garment Tile
    
    @ViewBuilder
    private func draggableGarmentTile(
        garment: Garment,
        slot: OutfitSlot,
        dayIndex: Int,
        lookTime: LookTime,
        isLocked: Bool,
        isLinked: Bool
    ) -> some View {
        let day = boardState.days[dayIndex]
        let status = availabilityStatus(for: garment, dayIndex: dayIndex, lookTime: lookTime)
        let isDimmed = !AvailabilityService.isRecommendedEligible(status)
        let canDrag = !isLocked && !isLinked
        let baseTile = ZStack(alignment: .topTrailing) {
            DSGarmentTile(garment, showTitle: false)
                .opacity(isDimmed ? 0.6 : 1.0)

        }
        let dropTarget = baseTile
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous)
                    .strokeBorder(
                        isLocked ? DS.Accent.warmth.opacity(0.22) : .clear,
                        lineWidth: 1
                    )
                    .shadow(
                        color: isLocked ? DS.Accent.warmth.opacity(0.1) : .clear,
                        radius: isLocked ? 4 : 0
                    )
            )
            .overlay(alignment: .topLeading) {
                availabilityBadge(status: status)
            }
            .overlay(alignment: .topTrailing) {
                lockLinkBadge(isLocked: isLocked, isLinked: isLinked)
            }
            .onDrop(of: [UTType.garmentDragItem], isTargeted: Binding(
                get: { isTargetHighlighted(dayIndex: dayIndex, slot: slot, lookTime: lookTime) },
                set: { updateTargeted($0, dayIndex: dayIndex, slot: slot, lookTime: lookTime) }
            )) { providers in
                return handleDrop(providers: providers, targetDay: dayIndex, targetSlot: slot, lookTime: lookTime)
            }
            // Single tap only: a double-tap gesture here would delay every tap.
            .onTapGesture {
                DS.haptic(0.3)
                if isLocked || isLinked {
                    openGarmentDetails(garment, slot: slot, dayIndex: dayIndex, lookTime: lookTime)
                } else {
                    toggleQuickSwap(SlotTarget(dayIndex: dayIndex, slot: slot, lookTime: lookTime))
                }
            }
            .contextMenu {
                slotContextMenu(
                    garment: garment,
                    slot: slot,
                    dayIndex: dayIndex,
                    lookTime: lookTime,
                    isLocked: isLocked,
                    isLinked: isLinked,
                    day: day
                )
            }
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous)
                    .strokeBorder(
                        targetHighlightColor(dayIndex: dayIndex, slot: slot, lookTime: lookTime),
                        lineWidth: targetHighlightLineWidth(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
                    )
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tileAccessibilityLabel(
                garment: garment,
                slot: slot,
                status: status,
                isLocked: isLocked,
                isLinked: isLinked
            ))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: Text(String(localized: "planner_item_details"))) {
                openGarmentDetails(garment, slot: slot, dayIndex: dayIndex, lookTime: lookTime)
            }

        if canDrag {
            dropTarget
                .onDrag {
                    let dragItem = GarmentDragItem(
                        garmentID: garment.id,
                        sourceDayIndex: dayIndex,
                        sourceSlot: slot,
                        lookTime: lookTime
                    )
                    boardState.draggedItem = dragItem
                    return makeItemProvider(for: dragItem)
                }
        } else {
            dropTarget
        }
    }

    private func tileAccessibilityLabel(
        garment: Garment,
        slot: OutfitSlot,
        status: AvailabilityStatus,
        isLocked: Bool,
        isLinked: Bool
    ) -> String {
        let presentedSlot = garment.itemType?.isOnePiece == true ? OutfitSlot.onePiece : slot
        var parts: [String] = [garment.displayTitle, presentedSlot.title]
        switch status {
        case .available:
            break
        case .worn:
            parts.append(String(localized: "planner_badge_worn"))
        case .unavailable:
            parts.append(String(localized: "planner_badge_unavailable"))
        case .cooldown:
            parts.append(String(localized: "planner_badge_cooldown"))
        }
        if isLinked {
            parts.append(String(localized: "a11y_tile_linked"))
        }
        if isLocked {
            parts.append(String(localized: "a11y_tile_locked"))
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func slotContextMenu(
        garment: Garment,
        slot: OutfitSlot,
        dayIndex: Int,
        lookTime: LookTime,
        isLocked: Bool,
        isLinked: Bool,
        day: PlannerDayState
    ) -> some View {
        Group {
            if !isLinked {
                if isLocked {
                    Button {
                        if lookTime == .day {
                            toggleLock(dayIndex: dayIndex, slot: slot)
                        } else {
                            toggleEveningLock(dayIndex: dayIndex, slot: slot)
                        }
                    } label: {
                        Label(String(localized: "planner_unlock_item"), systemImage: "lock.open")
                    }
                } else {
                    Button {
                        if lookTime == .day {
                            toggleLock(dayIndex: dayIndex, slot: slot)
                        } else {
                            toggleEveningLock(dayIndex: dayIndex, slot: slot)
                        }
                    } label: {
                        Label(String(localized: "planner_lock_item"), systemImage: "lock")
                    }
                }
            }
        }

        Group {
            if lookTime == .evening, let dayID = day.garmentID(for: slot) {
                if isEveningLinked(dayIndex: dayIndex, slot: slot) {
                    Button {
                        toggleEveningLink(dayIndex: dayIndex, slot: slot, enable: false)
                    } label: {
                        Label(String(localized: "planner_evening_unlink_day"), systemImage: "link.badge.minus")
                    }
                } else if dayID != garment.id {
                    Button {
                        toggleEveningLink(dayIndex: dayIndex, slot: slot, enable: true)
                    } label: {
                        Label(String(localized: "planner_evening_link_day"), systemImage: "link")
                    }
                }
            }
        }

        Group {
            if !isLocked {
                Button {
                    replaceSlot(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
                } label: {
                    Label(String(localized: "planner_suggest_better"), systemImage: "sparkles")
                }

                Button {
                    openAddPicker(dayIndex: dayIndex, lookTime: lookTime, preferredSlot: slot)
                } label: {
                    Label(String(localized: "planner_replace_single_item"), systemImage: "arrow.triangle.2.circlepath")
                }

                Button {
                    openAddNewItem(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
                } label: {
                    Label(String(localized: "planner_add_new_item"), systemImage: "plus")
                }
            }
        }

        Group {
            if slot == .outer {
                Button(role: .destructive) {
                    removeGarmentSlot(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
                } label: {
                    Label(String(localized: "planner_remove_outerwear"), systemImage: "xmark.circle")
                }
            }
        }

        Group {
            if garment.isCurrentlyUnavailable {
                Button {
                    markAvailable(garment)
                } label: {
                    Label(String(localized: "planner_mark_available_now"), systemImage: "checkmark.circle")
                }
            } else {
                Button(role: .destructive) {
                    markUnavailable(garment, target: SlotTarget(dayIndex: dayIndex, slot: slot, lookTime: lookTime))
                } label: {
                    Label(String(localized: "planner_mark_unavailable_now"), systemImage: "xmark.circle")
                }
            }
        }

        Group {
            Button {
                garmentActionTarget = SlotTarget(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
                activeSheet = .garmentMenu(garment)
            } label: {
                Label(String(localized: "planner_go_to_item"), systemImage: "info.circle")
            }

            Button {} label: {
                Label(lastWornText(for: garment), systemImage: "clock")
            }
            .disabled(true)
        }
    }
    
    // MARK: - Empty Slot Target
    
    private func emptySlotTarget(slot: OutfitSlot, dayIndex: Int, lookTime: LookTime) -> some View {
        let isLocked = lookTime == .day
            ? boardState.days[dayIndex].isLocked(slot)
            : boardState.days[dayIndex].isEveningLocked(slot)
        let isLinked = lookTime == .evening && isEveningLinked(dayIndex: dayIndex, slot: slot)
        return RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
            .foregroundStyle(Color.secondary.opacity(0.3))
            .frame(width: 70, height: 70)
            .overlay {
                if isTargetHighlighted(dayIndex: dayIndex, slot: slot, lookTime: lookTime) {
                    Text(String(localized: "planner_drop_here"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "plus")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .topTrailing) {
                lockLinkBadge(isLocked: isLocked, isLinked: isLinked)
            }
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
            .onTapGesture {
                if !isLocked && !isLinked {
                    openAddPicker(dayIndex: dayIndex, lookTime: lookTime)
                }
            }
            .onDrop(of: [UTType.garmentDragItem], isTargeted: Binding(
                get: { isTargetHighlighted(dayIndex: dayIndex, slot: slot, lookTime: lookTime) },
                set: { updateTargeted($0, dayIndex: dayIndex, slot: slot, lookTime: lookTime) }
            )) { providers in
                if isLocked || isLinked { return false }
                return handleDrop(providers: providers, targetDay: dayIndex, targetSlot: slot, lookTime: lookTime)
            }
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous)
                    .strokeBorder(
                        targetHighlightColor(dayIndex: dayIndex, slot: slot, lookTime: lookTime),
                        lineWidth: targetHighlightLineWidth(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous)
                    .strokeBorder(
                        isLocked ? DS.Accent.warmth.opacity(0.22) : .clear,
                        lineWidth: 1
                    )
                    .shadow(
                        color: isLocked ? DS.Accent.warmth.opacity(0.1) : .clear,
                        radius: isLocked ? 4 : 0
                    )
            )
            .contextMenu {
                Group {
                    if isLocked {
                        Button {
                            if lookTime == .day {
                                toggleLock(dayIndex: dayIndex, slot: slot)
                            } else {
                                toggleEveningLock(dayIndex: dayIndex, slot: slot)
                            }
                        } label: {
                            Label(String(localized: "planner_unlock_item"), systemImage: "lock.open")
                        }
                    } else {
                        Button {
                            if lookTime == .day {
                                toggleLock(dayIndex: dayIndex, slot: slot)
                            } else {
                                toggleEveningLock(dayIndex: dayIndex, slot: slot)
                            }
                        } label: {
                            Label(String(localized: "planner_lock_item"), systemImage: "lock")
                        }
                    }
                }

                Group {
                    if lookTime == .evening,
                       boardState.days[dayIndex].garmentID(for: slot) != nil {
                        if isEveningLinked(dayIndex: dayIndex, slot: slot) {
                            Button {
                                toggleEveningLink(dayIndex: dayIndex, slot: slot, enable: false)
                            } label: {
                                Label(String(localized: "planner_evening_unlink_day"), systemImage: "link.badge.minus")
                            }
                        } else {
                            Button {
                                toggleEveningLink(dayIndex: dayIndex, slot: slot, enable: true)
                            } label: {
                                Label(String(localized: "planner_evening_link_day"), systemImage: "link")
                            }
                        }
                    }
                }
            }
    }

    private func addItemButton(dayIndex: Int, lookTime: LookTime) -> some View {
        Button {
            openAddPicker(dayIndex: dayIndex, lookTime: lookTime)
        } label: {
            Image(systemName: "plus")
                .font(.caption.weight(.semibold))
                .padding(10)
                .liquidGlassCircle(interactive: true)
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Day Actions
    
    /// Clearing a day must reach storage: without it `hydrateFromPlans`
    /// (launch, or any wardrobe change) brings the old look straight back.
    private func clearDay(_ dayIndex: Int) {
        let before = LookTime.allCases.map { ($0, assignmentIDs(dayIndex: dayIndex, lookTime: $0)) }
        boardState.clearDay(dayIndex)
        for (lookTime, look) in before {
            recordDecision(.removed, dayIndex: dayIndex, lookTime: lookTime, before: look)
        }
        persistDayPlan(dayIndex, immediate: true)
    }

    private var plannerProfileAvatar: some View {
        let emoji = activeProfile?.avatarEmoji ?? "🧑🏻"
        return ZStack {
            Circle()
                .fill(Color.accentColor.opacity(0.14))
                .frame(width: 30, height: 30)
            Text(emoji)
                .font(.system(size: 16))
        }
        // HIG minimum touch target without changing the 30pt visual.
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
    }
    
    // MARK: - Drag & Drop
    
    private func makeItemProvider(for item: GarmentDragItem) -> NSItemProvider {
        let provider = NSItemProvider()
        if let data = try? JSONEncoder().encode(item) {
            provider.registerDataRepresentation(forTypeIdentifier: UTType.garmentDragItem.identifier, visibility: .all) { completion in
                completion(data, nil)
                return nil
            }
        }
        return provider
    }

    private func handleDrop(providers: [NSItemProvider], targetDay: Int, targetSlot: OutfitSlot, lookTime: LookTime) -> Bool {
        guard let provider = providers.first else {
            clearDragState()
            return false
        }

        let typeId = UTType.garmentDragItem.identifier
        guard provider.hasItemConformingToTypeIdentifier(typeId) else {
            clearDragState()
            return false
        }

        provider.loadDataRepresentation(forTypeIdentifier: typeId) { data, _ in
            Task { @MainActor in
                guard let data,
                      let item = try? JSONDecoder().decode(GarmentDragItem.self, from: data) else {
                    clearDragState()
                    return
                }
                _ = handleDrop(items: [item], targetDay: targetDay, targetSlot: targetSlot, lookTime: lookTime)
            }
        }

        return true
    }

    private func handleDrop(items: [GarmentDragItem], targetDay: Int, targetSlot: OutfitSlot, lookTime: LookTime) -> Bool {
        guard let item = items.first,
              boardState.days.indices.contains(item.sourceDayIndex),
              boardState.days.indices.contains(targetDay),
              garmentID(for: item.sourceDayIndex, slot: item.sourceSlot, lookTime: item.lookTime) == item.garmentID else {
            clearDragState()
            return false
        }
        
        // Same slot type check
        guard item.sourceSlot == targetSlot else {
            DS.haptic(0.8)
            boardState.alertMessage = String(localized: "swap_error_different_slots")
            boardState.showUnavailableAlert = true
            clearDragState()
            return false
        }

        // Same position - no action needed.
        if item.sourceDayIndex == targetDay && item.lookTime == lookTime {
            clearDragState()
            return false
        }

        if let source = garment(for: item.garmentID),
           !canPlace(source, in: placementSlot(for: source, requestedSlot: targetSlot), dayIndex: targetDay, lookTime: lookTime) {
            clearDragState()
            return false
        }
        if let targetID = garmentID(for: targetDay, slot: targetSlot, lookTime: lookTime),
           let target = garment(for: targetID),
           !canPlace(target, in: placementSlot(for: target, requestedSlot: item.sourceSlot), dayIndex: item.sourceDayIndex, lookTime: item.lookTime) {
            clearDragState()
            return false
        }

        // Check if garment is available
        if let garment = allGarments.first(where: { $0.id == item.garmentID }),
           garment.isCurrentlyUnavailable {
            DS.haptic(0.8)
            boardState.alertMessage = String(localized: "assign_error_unavailable")
            boardState.showUnavailableAlert = true
            clearDragState()
            return false
        }

        // Check if either slot is locked or linked (day or evening)
        if (item.lookTime == .day && boardState.days[item.sourceDayIndex].isLocked(item.sourceSlot)) ||
            (item.lookTime == .evening && (boardState.days[item.sourceDayIndex].isEveningLocked(item.sourceSlot) ||
                                           isEveningLinked(dayIndex: item.sourceDayIndex, slot: item.sourceSlot))) ||
            (lookTime == .day && boardState.days[targetDay].isLocked(targetSlot)) ||
            (lookTime == .evening && (boardState.days[targetDay].isEveningLocked(targetSlot) ||
                                      isEveningLinked(dayIndex: targetDay, slot: targetSlot))) {
            DS.haptic(0.8)
            boardState.alertMessage = String(localized: "swap_error_locked")
            boardState.showUnavailableAlert = true
            clearDragState()
            return false
        }
        
        let sourceBefore = assignmentIDs(dayIndex: item.sourceDayIndex, lookTime: item.lookTime)
        let targetBefore = assignmentIDs(dayIndex: targetDay, lookTime: lookTime)

        // Perform swap
        let success: Bool = withAnimation(DS.Animation.fast) {
            let legacyOnePiece = item.sourceSlot == .top && (
                garment(for: item.garmentID)?.itemType?.isOnePiece == true
                || garmentID(for: targetDay, slot: targetSlot, lookTime: lookTime).flatMap { garment(for: $0) }?.itemType?.isOnePiece == true
            )
            if item.lookTime != lookTime || legacyOnePiece {
                return swapAcrossLooks(
                    fromDay: item.sourceDayIndex,
                    fromSlot: item.sourceSlot,
                    fromLook: item.lookTime,
                    toDay: targetDay,
                    toSlot: targetSlot,
                    toLook: lookTime
                )
            }
            if lookTime == .evening {
                return swapEveningGarments(
                    fromDay: item.sourceDayIndex,
                    fromSlot: item.sourceSlot,
                    toDay: targetDay,
                    toSlot: targetSlot
                )
            }
            return boardState.swapGarments(
                fromDay: item.sourceDayIndex,
                fromSlot: item.sourceSlot,
                toDay: targetDay,
                toSlot: targetSlot
            )
        }
        
        if success {
            if item.lookTime == .day,
               boardState.days[item.sourceDayIndex].garmentID(for: item.sourceSlot) != nil {
                clearStructuralConflicts(for: item.sourceSlot, dayIndex: item.sourceDayIndex, lookTime: .day)
            }
            if lookTime == .day, boardState.days[targetDay].garmentID(for: targetSlot) != nil {
                clearStructuralConflicts(for: targetSlot, dayIndex: targetDay, lookTime: .day)
            }
            for index in Set([item.sourceDayIndex, targetDay]) {
                // The board swap can remove a day slot that was linked to evening.
                synchronizeEveningLinks(forDay: index)
            }
            recordDecision(.moved, dayIndex: item.sourceDayIndex, lookTime: item.lookTime, before: sourceBefore)
            if item.sourceDayIndex != targetDay || item.lookTime != lookTime {
                recordDecision(.moved, dayIndex: targetDay, lookTime: lookTime, before: targetBefore)
            }
            DS.haptic(0.3)
            persistPlans(for: [item.sourceDayIndex, targetDay])
        } else {
            DS.haptic(0.8)
        }
        
        clearDragState()
        return success
    }

    private func swapEveningGarments(fromDay: Int, fromSlot: OutfitSlot, toDay: Int, toSlot: OutfitSlot) -> Bool {
        guard boardState.days.indices.contains(fromDay), boardState.days.indices.contains(toDay) else { return false }
        guard fromSlot == toSlot else {
            boardState.alertMessage = String(localized: "swap_error_different_slots")
            boardState.showUnavailableAlert = true
            return false
        }

        if boardState.days[fromDay].isEveningLocked(fromSlot) || boardState.days[toDay].isEveningLocked(toSlot) {
            boardState.alertMessage = String(localized: "swap_error_locked")
            boardState.showUnavailableAlert = true
            return false
        }

        let fromID = boardState.days[fromDay].eveningGarmentID(for: fromSlot)
        let toID = boardState.days[toDay].eveningGarmentID(for: toSlot)

        if let fromID, isGarmentUsedOutside(fromID, excludingDays: [fromDay, toDay]) {
            boardState.alertMessage = String(localized: "swap_error_duplicate")
            boardState.showUnavailableAlert = true
            return false
        }
        if let toID, isGarmentUsedOutside(toID, excludingDays: [fromDay, toDay]) {
            boardState.alertMessage = String(localized: "swap_error_duplicate")
            boardState.showUnavailableAlert = true
            return false
        }

        if toID != nil { clearStructuralConflicts(for: fromSlot, dayIndex: fromDay, lookTime: .evening) }
        if fromID != nil { clearStructuralConflicts(for: toSlot, dayIndex: toDay, lookTime: .evening) }
        boardState.days[fromDay].setEveningGarment(toID, for: fromSlot)
        boardState.days[toDay].setEveningGarment(fromID, for: toSlot)
        return true
    }

    private func swapAcrossLooks(
        fromDay: Int,
        fromSlot: OutfitSlot,
        fromLook: LookTime,
        toDay: Int,
        toSlot: OutfitSlot,
        toLook: LookTime
    ) -> Bool {
        guard boardState.days.indices.contains(fromDay), boardState.days.indices.contains(toDay) else { return false }
        guard fromSlot == toSlot else {
            boardState.alertMessage = String(localized: "swap_error_different_slots")
            boardState.showUnavailableAlert = true
            return false
        }

        if (fromLook == .day && boardState.days[fromDay].isLocked(fromSlot)) ||
            (fromLook == .evening && boardState.days[fromDay].isEveningLocked(fromSlot)) ||
            (toLook == .day && boardState.days[toDay].isLocked(toSlot)) ||
            (toLook == .evening && boardState.days[toDay].isEveningLocked(toSlot)) {
            boardState.alertMessage = String(localized: "swap_error_locked")
            boardState.showUnavailableAlert = true
            return false
        }

        let fromID = garmentID(for: fromDay, slot: fromSlot, lookTime: fromLook)
        let toID = garmentID(for: toDay, slot: toSlot, lookTime: toLook)

        if let fromID, isGarmentUsedOutside(fromID, excludingDays: [fromDay, toDay]) {
            boardState.alertMessage = String(localized: "swap_error_duplicate")
            boardState.showUnavailableAlert = true
            return false
        }
        if let toID, isGarmentUsedOutside(toID, excludingDays: [fromDay, toDay]) {
            boardState.alertMessage = String(localized: "swap_error_duplicate")
            boardState.showUnavailableAlert = true
            return false
        }

        let fromDestination = toID.flatMap { garment(for: $0) }.map { placementSlot(for: $0, requestedSlot: fromSlot) } ?? fromSlot
        let toDestination = fromID.flatMap { garment(for: $0) }.map { placementSlot(for: $0, requestedSlot: toSlot) } ?? toSlot
        // Explicit swaps canonicalize a legacy top-stored dress only at its new destination.
        setGarmentID(nil, for: fromDay, slot: fromSlot, lookTime: fromLook)
        setGarmentID(nil, for: toDay, slot: toSlot, lookTime: toLook)
        if toID != nil { clearStructuralConflicts(for: fromDestination, dayIndex: fromDay, lookTime: fromLook) }
        if fromID != nil { clearStructuralConflicts(for: toDestination, dayIndex: toDay, lookTime: toLook) }
        setGarmentID(toID, for: fromDay, slot: fromDestination, lookTime: fromLook)
        setGarmentID(fromID, for: toDay, slot: toDestination, lookTime: toLook)
        return true
    }

    private func garmentID(for dayIndex: Int, slot: OutfitSlot, lookTime: LookTime) -> UUID? {
        if lookTime == .evening {
            return boardState.days[dayIndex].eveningGarmentID(for: slot)
        }
        return boardState.days[dayIndex].garmentID(for: slot)
    }

    private func setGarmentID(_ id: UUID?, for dayIndex: Int, slot: OutfitSlot, lookTime: LookTime) {
        if lookTime == .evening {
            boardState.days[dayIndex].setEveningGarment(id, for: slot)
        } else {
            boardState.days[dayIndex].setGarment(id, for: slot)
        }
    }

    private func isGarmentUsedOutside(_ id: UUID, excludingDays: Set<Int>) -> Bool {
        for (index, day) in boardState.days.enumerated() where !excludingDays.contains(index) {
            if day.assignedGarmentIDs.contains(id) || day.eveningAssignedGarmentIDs.contains(id) {
                return true
            }
        }
        return false
    }
    
    // MARK: - Actions
    
    private func refreshDay(_ dayIndex: Int) {
        _ = refreshDayLook(dayIndex)
        if dayIndex < boardState.days.count, boardState.days[dayIndex].useEveningLook {
            _ = refreshEveningLook(dayIndex)
        }
    }

    /// "More like this" keeps the look's fingerprint with other pieces;
    /// "Something different" turns its most distinctive trait around.
    private enum LookVariation {
        case similar
        case different
    }

    /// From the item page: keep one piece and dress the rest around it, on the first
    /// day that is still open. A worn or confirmed look is never replaced.
    private func buildLook(around garmentID: UUID) {
        guard let garment = garment(for: garmentID), !garment.isCurrentlyUnavailable else { return }
        let openDays = boardState.days.indices.filter {
            !isUniformOnlyDay($0) && lookWearStatus(dayIndex: $0, lookTime: .day) == nil
        }
        func slot(on dayIndex: Int) -> OutfitSlot {
            OutfitSlot.allocationSlot(for: garment, assignments: assignmentIDs(dayIndex: dayIndex, lookTime: .day))
                ?? OutfitSlot.from(garment: garment)
        }
        // A place the user locked for another piece sends it to the next day.
        let free = openDays.first { index in
            let place = slot(on: index)
            let day = boardState.days[index]
            return day.garmentID(for: place) == garmentID || !day.isLocked(place)
        }
        guard let dayIndex = free ?? openDays.first else {
            boardState.alertMessage = String(localized: "planner_build_look_no_day")
            boardState.showUnavailableAlert = true
            return
        }

        let previousPieces = boardState.days.map { Set($0.assignedGarmentIDs) }
        let place = slot(on: dayIndex)
        if boardState.days[dayIndex].garmentID(for: place) != garmentID {
            guard canPlace(garment, in: place, dayIndex: dayIndex, lookTime: .day),
                  boardState.assignGarment(
                    garmentID, toDay: dayIndex, toSlot: place, garments: allGarments,
                    allowRepeats: allowRepeatedItems || flexibleReuseCategories.contains(garment.category)
                  ) else { return }
            for index in boardState.days.indices { synchronizeEveningLinks(forDay: index) }
        }
        boardState.days[dayIndex].setGarment(garmentID, for: place, locked: true)
        refreshDayLook(dayIndex, around: garment)
        // At once: the planner reloads the saved plans when its tab opens.
        let changedDays = boardState.days.indices.filter {
            $0 == dayIndex || Set(boardState.days[$0].assignedGarmentIDs) != previousPieces[$0]
        }
        persistPlans(for: changedDays, immediate: true)

        selectedDayIndex = dayIndex
        showStatusToast(String(format: String(localized: "planner_build_look_done_format"),
                               dayName(for: dayIndex), garment.displayTitle))
    }

    /// Regenerates the day look only. No taste / affinity / recommendation feedback.
    /// `around` is a locked piece the rest should match. The user never saw the look
    /// this starts from, so it isn't logged as a rejected one.
    @discardableResult
    private func refreshDayLook(_ dayIndex: Int, variation: LookVariation? = nil, around kept: Garment? = nil) -> Bool {
        guard dayIndex < boardState.days.count else { return false }
        let exposurePrevious = assignmentIDs(dayIndex: dayIndex, lookTime: .day)
        defer { rememberExposureOrigin(previous: exposurePrevious, dayIndex: dayIndex, lookTime: .day, origin: .refreshed) }
        let referenceDate = boardState.days[dayIndex].date
        let previousIDsBySlot: [OutfitSlot: UUID] = OutfitSlot.allCases.reduce(into: [:]) { result, slot in
            if let id = boardState.days[dayIndex].garmentID(for: slot) {
                result[slot] = id
            }
        }
        let currentUnlockedIDs = OutfitSlot.allCases.compactMap { slot -> UUID? in
            if boardState.days[dayIndex].isLocked(slot) { return nil }
            return boardState.days[dayIndex].garmentID(for: slot)
        }

        // IDs used on other days: tops/bottoms are hard-excluded, shoes/outer/
        // accessories only penalized (wearing the same shoes two days running is fine).
        let crossDay = crossDayExclusions(excludingDay: dayIndex)
        var baseExcludedIDs = crossDay.hard
        
        // Also exclude locked items in this day
        for slot in OutfitSlot.allCases {
            if boardState.days[dayIndex].isLocked(slot),
               let id = boardState.days[dayIndex].garmentID(for: slot) {
                baseExcludedIDs.insert(id)
            }
        }
        baseExcludedIDs.formUnion(currentUnlockedIDs)
        
        let ctx = recoContext(for: dayIndex)
        let cooldownExcludedIDs = buildCooldownExcludedIDs(
            referenceDate: referenceDate,
            ctx: ctx,
            baseExcludedIDs: baseExcludedIDs
        )
        let pool = recommendedPool(referenceDate: referenceDate, ctx: ctx)
            .filter { generationAllows($0, dayIndex: dayIndex, lookTime: .day) }

        // Cycle through the wardrobe on repeated taps instead of ping-ponging
        // between the two highest-scoring items.
        let rotationExcludedIDs = rotationExclusions(
            key: rotationKey(dayIndex, .day),
            replacedIDs: currentUnlockedIDs,
            pool: pool,
            alreadyExcluded: baseExcludedIDs.union(cooldownExcludedIDs)
        )
        let excludedMerged = baseExcludedIDs.union(cooldownExcludedIDs).union(rotationExcludedIDs)
        
        let currentLook = previousIDsBySlot.values.compactMap { garment(for: $0) }
        let outfit: [Garment]
        if let variation, currentLook.count >= 2 {
            let dna = LookDNA(garments: currentLook)
            let target = AIRecommender.LookTarget(
                dna: variation == .similar ? dna : dna.contrasting,
                weight: variation == .similar ? 0.45 : 0.6
            )
            outfit = AIRecommender.shared.rankLooks(
                from: pool,
                ctx: ctx,
                modelContext: context,
                excludedIDs: excludedMerged,
                penalizedIDs: crossDay.soft,
                target: target,
                selection: lookSelection(for: dayIndex, ctx: ctx, allowsCuriosity: false)
            ).first?.garments ?? []
        } else {
            outfit = AIRecommender.shared.suggestOutfit(
                from: pool,
                ctx: ctx,
                modelContext: context,
                excludedIDs: excludedMerged,
                penalizedIDs: crossDay.soft,
                locked: kept,
                selection: lookSelection(for: dayIndex, ctx: ctx, allowsCuriosity: false)
            )
        }
        
        boardState.setOutfit(forDay: dayIndex, garments: outfit, overwriteExisting: true)
        var didChange = false
        for slot in OutfitSlot.allCases {
            if boardState.days[dayIndex].isLocked(slot) { continue }
            let previousID = previousIDsBySlot[slot]
            if boardState.days[dayIndex].garmentID(for: slot) == nil, let previousID,
               let previous = garment(for: previousID),
               structuralConflicts(for: OutfitSlot.from(garment: previous), dayIndex: dayIndex, lookTime: .day).isEmpty,
               !boardState.days[dayIndex].assignedGarmentIDs.contains(previousID) {
                boardState.days[dayIndex].setGarment(previousID, for: slot)
            }
            let currentID = boardState.days[dayIndex].garmentID(for: slot)
            if currentID != previousID {
                didChange = true
            }
        }

        synchronizeEveningLinks(forDay: dayIndex)
        if !exposurePrevious.isEmpty, kept == nil {
            let kind: LookDecision.Kind
            switch variation {
            case .similar?: kind = .refreshedSimilar
            case .different?: kind = .refreshedDifferent
            case nil: kind = .refreshed
            }
            recordDecision(kind, dayIndex: dayIndex, lookTime: .day, before: exposurePrevious)
        }

        boardState.days[dayIndex].regenVersion += 1
        persistDayPlan(dayIndex)

        if !didChange, kept == nil {
            boardState.alertMessage = String(localized: "planner_no_alternatives")
            boardState.showUnavailableAlert = true
        }

        #if DEBUG
        logPlannerOutfit(
            dayIndex: dayIndex,
            isEvening: false,
            referenceDate: referenceDate,
            ctx: ctx,
            baseExcludedIDs: baseExcludedIDs,
            cooldownExcludedIDs: cooldownExcludedIDs,
            mergedExcludedIDs: excludedMerged
        )
        #endif

        return didChange
    }

    /// Regenerates the evening look only. No taste / affinity / recommendation feedback.
    @discardableResult
    private func refreshEveningLook(_ dayIndex: Int) -> Bool {
        guard dayIndex < boardState.days.count else { return false }
        guard boardState.days[dayIndex].useEveningLook else { return false }

        let previousIDs = Set(boardState.days[dayIndex].eveningAssignedGarmentIDs)
        let previousLook = assignmentIDs(dayIndex: dayIndex, lookTime: .evening)
        generateEveningOutfit(for: dayIndex, rotate: true)
        if !previousLook.isEmpty {
            recordDecision(.refreshed, dayIndex: dayIndex, lookTime: .evening, before: previousLook)
        }
        let nextIDs = Set(boardState.days[dayIndex].eveningAssignedGarmentIDs)
        let didChange = previousIDs != nextIDs
        if !didChange, !previousIDs.isEmpty {
            boardState.alertMessage = String(localized: "planner_no_alternatives")
            boardState.showUnavailableAlert = true
        }
        return didChange
    }

    /// Neutral swipe-left replacement for one look slot. Does not record dislike,
    /// DismissedOutfit, RecommendationEvent, TasteProfile, or affinity updates.
    @discardableResult
    private func replaceLookNeutrally(dayIndex: Int, lookTime: LookTime) -> Bool {
        if let snapshot = exposureSnapshot(dayIndex: dayIndex, lookTime: lookTime) {
            _ = ExposureLog.shared.interaction(snapshot)
        }
        switch lookTime {
        case .day:
            return refreshDayLook(dayIndex)
        case .evening:
            return refreshEveningLook(dayIndex)
        }
    }

    private func openAddPicker(dayIndex: Int, lookTime: LookTime, preferredSlot: OutfitSlot? = nil) {
        let preferredSlot = preferredSlot.map { editingSlot(for: $0, dayIndex: dayIndex, lookTime: lookTime) }
        var slots = availableSlots(for: dayIndex, lookTime: lookTime)
        if let preferredSlot, !slots.contains(preferredSlot) {
            slots.insert(preferredSlot, at: 0)
        }
        guard !slots.isEmpty else { return }
        activeSheet = .addPicker(dayIndex: dayIndex, slots: slots, lookTime: lookTime, initialSlot: preferredSlot)
    }

    private func openAddNewItem(dayIndex: Int, slot: OutfitSlot, lookTime: LookTime) {
        guard dayIndex < boardState.days.count else { return }
        if lookTime == .day, boardState.days[dayIndex].isLocked(slot) {
            boardState.alertMessage = String(localized: "swap_error_locked")
            boardState.showUnavailableAlert = true
            return
        }
        activeSheet = .addNewItem(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
    }

    // MARK: - Exposure snapshots (never a ranking/learning side effect)

    private func exposureSnapshot(dayIndex: Int, lookTime: LookTime,
                                  origin: LookExposure.Origin = .unknown) -> LookExposure? {
        guard boardState.days.indices.contains(dayIndex), let profile = activeProfile else { return nil }
        let day = boardState.days[dayIndex]
        let assignments = assignmentIDs(dayIndex: dayIndex, lookTime: lookTime)
        guard !assignments.isEmpty else { return nil }
        // Preserve stored legacy maps. Only the value snapshot canonicalizes a legacy dress slot.
        var slots = Dictionary(uniqueKeysWithValues: assignments.map { ($0.key.rawValue, $0.value) })
        if let top = assignments[.top], garment(for: top)?.itemType?.isOnePiece == true {
            slots.removeValue(forKey: "top")
            slots["onePiece"] = top
        }
        let ctx = recoContext(for: dayIndex, isEvening: lookTime == .evening)
        let planID = dayPlans.first { Calendar.current.isDate($0.date, inSameDayAs: day.date) }?.id
        return LookExposure(profileID: profile.id, dayPlanID: planID, plannedDate: day.date,
                            lookTime: lookTime.rawValue, slots: slots, origin: origin, surface: .planner,
                            temperatureC: ctx.temperatureC, wasRaining: ctx.isRaining,
                            desiredFormality: ctx.desiredFormality, modelVersion: RecoState.currentVersion)
    }

    private func rememberExposureOrigin(previous: [OutfitSlot: UUID], dayIndex: Int,
                                        lookTime: LookTime, origin: LookExposure.Origin) {
        guard boardState.days.indices.contains(dayIndex),
              previous != assignmentIDs(dayIndex: dayIndex, lookTime: lookTime),
              let snapshot = exposureSnapshot(dayIndex: dayIndex, lookTime: lookTime, origin: origin) else { return }
        ExposureLog.shared.rememberOrigin(snapshot, session: ExposureLog.shared.sessionToken())
    }

    /// Logs a choice for the taste model. `before` is the look the user reacted to; for a
    /// change, the look on the board now is what came out of it. Call before learning.
    private func recordDecision(_ kind: LookDecision.Kind, dayIndex: Int, lookTime: LookTime,
                                before: [OutfitSlot: UUID]? = nil, offered: [UUID] = [],
                                source: LookDecision.Source = .planner) {
        guard boardState.days.indices.contains(dayIndex) else { return }
        let day = boardState.days[dayIndex]
        let current = assignmentIDs(dayIndex: dayIndex, lookTime: lookTime)
        let isEvening = lookTime == .evening
        let ctx = recoContext(for: dayIndex, isEvening: isEvening)
        LookDecisionRecorder.record(
            kind, source: source,
            look: before ?? current,
            result: kind.changesLook ? current : nil,
            offered: offered,
            plannedDate: day.date,
            ctx: ctx,
            weatherKnown: day.overrides.temperatureC != nil || forecastForLook(dayIndex: dayIndex, isEvening: isEvening) != nil,
            scores: true,
            curious: ctx.profileID.map {
                LookCuriosity.isCurious(profileID: $0, day: LookExposure.dayKey(day.date, timeZone: .current),
                                        lookTime: lookTime, occasion: ctx.occasionKind)
            },
            garment: { garment(for: $0) },
            modelContext: context
        )
    }

    private func assignmentIDs(dayIndex: Int, lookTime: LookTime) -> [OutfitSlot: UUID] {
        OutfitSlot.allCases.reduce(into: [:]) { result, slot in
            result[slot] = currentGarmentID(for: slot, dayIndex: dayIndex, lookTime: lookTime)
        }
    }

    private func hasOnePiece(dayIndex: Int, lookTime: LookTime) -> Bool {
        assignmentIDs(dayIndex: dayIndex, lookTime: lookTime).values.contains {
            garment(for: $0)?.itemType?.isOnePiece == true
        }
    }

    private func visibleAssignedSlots(dayIndex: Int, lookTime: LookTime) -> [OutfitSlot] {
        let assignments = assignmentIDs(dayIndex: dayIndex, lookTime: lookTime)
        let onePiece = assignments[.onePiece] != nil || assignments[.top].flatMap { garment(for: $0) }?.itemType?.isOnePiece == true
        return OutfitSlot.displayOrder.filter { slot in
            guard let id = assignments[slot], garment(for: id) != nil else { return false }
            if onePiece, slot == .bottom { return false }
            if assignments[.onePiece] != nil, slot == .top { return false }
            return true
        }
    }

    private func structuralConflicts(for slot: OutfitSlot, dayIndex: Int, lookTime: LookTime) -> Set<OutfitSlot> {
        conflictingSlots(for: slot, assignments: assignmentIDs(dayIndex: dayIndex, lookTime: lookTime))
    }

    private func placementSlot(for item: Garment, requestedSlot: OutfitSlot) -> OutfitSlot {
        requestedSlot == .top && item.itemType?.isOnePiece == true ? .onePiece : requestedSlot
    }

    private func editingSlot(for slot: OutfitSlot, dayIndex: Int, lookTime: LookTime) -> OutfitSlot {
        guard let id = currentGarmentID(for: slot, dayIndex: dayIndex, lookTime: lookTime),
              let item = garment(for: id) else { return slot }
        return placementSlot(for: item, requestedSlot: slot)
    }

    private func conflictingSlots(for slot: OutfitSlot, assignments: [OutfitSlot: UUID]) -> Set<OutfitSlot> {
        var conflicts = slot.conflictingSlots
        if slot == .bottom,
           let id = assignments[.top],
           garment(for: id)?.itemType?.isOnePiece == true {
            conflicts.insert(.top)
        }
        return conflicts.filter { assignments[$0] != nil }
    }

    private func canPlace(_ garment: Garment, in slot: OutfitSlot, dayIndex: Int, lookTime: LookTime, allowLockedTarget: Bool = false) -> Bool {
        guard boardState.days.indices.contains(dayIndex), slot.accepts(garment) else { return false }
        let targetLocked = lookTime == .day ? boardState.days[dayIndex].isLocked(slot)
            : boardState.days[dayIndex].isEveningLocked(slot) || isEveningLinked(dayIndex: dayIndex, slot: slot)
        if targetLocked, !allowLockedTarget {
            boardState.alertMessage = String(localized: "swap_error_locked")
            boardState.showUnavailableAlert = true
            return false
        }
        if assignmentIDs(dayIndex: dayIndex, lookTime: lookTime).contains(where: { $0.key != slot && $0.value == garment.id }) {
            boardState.alertMessage = String(localized: "swap_error_duplicate")
            boardState.showUnavailableAlert = true
            return false
        }
        let conflicts = structuralConflicts(for: slot, dayIndex: dayIndex, lookTime: lookTime)
        let lockedConflict = conflicts.contains { conflict in
            lookTime == .day ? boardState.days[dayIndex].isLocked(conflict)
                : boardState.days[dayIndex].isEveningLocked(conflict) || isEveningLinked(dayIndex: dayIndex, slot: conflict)
        }
        if lockedConflict {
            boardState.alertMessage = String(localized: "assign_error_structure_locked")
            boardState.showUnavailableAlert = true
        }
        return !lockedConflict
    }

    private func clearStructuralConflicts(for slot: OutfitSlot, dayIndex: Int, lookTime: LookTime) {
        for conflict in structuralConflicts(for: slot, dayIndex: dayIndex, lookTime: lookTime) {
            setGarmentID(nil, for: dayIndex, slot: conflict, lookTime: lookTime)
            if lookTime == .day {
                // Keep the evening assignment as its own item when its day source disappears.
                boardState.days[dayIndex].eveningLinkedSlots.remove(conflict)
            }
        }
        boardState.days[dayIndex].eveningUsesDayBottom = boardState.days[dayIndex].eveningLinkedSlots.contains(.bottom)
    }

    /// Follow a changed day item only while the evening can keep its own structure.
    /// A removed day source leaves its existing evening item intact and independent.
    private func synchronizeEveningLinks(forDay dayIndex: Int) {
        guard boardState.days.indices.contains(dayIndex) else { return }
        for slot in Array(boardState.days[dayIndex].eveningLinkedSlots) {
            let eveningID = boardState.days[dayIndex].eveningGarmentID(for: slot)
            let dayID = boardState.days[dayIndex].garmentID(for: slot)
            if dayID == eveningID, dayID != nil { continue }
            let status = lookWearStatus(dayIndex: dayIndex, lookTime: .evening)
            let eveningAssignments = boardState.days[dayIndex].eveningSlots.compactMapValues(\.garmentID)
            var conflicts = slot.conflictingSlots
            if slot == .bottom, let topID = eveningAssignments[.top],
               garment(for: topID)?.itemType?.isOnePiece == true {
                conflicts.insert(.top)
            }
            if let dayID, let item = garment(for: dayID), slot.accepts(item),
               status != .worn, status != .planned,
               !conflicts.contains(where: { eveningAssignments[$0] != nil }),
               !eveningAssignments.contains(where: { $0.key != slot && $0.value == dayID }) {
                boardState.days[dayIndex].setEveningGarment(dayID, for: slot, locked: true)
            } else {
                boardState.days[dayIndex].eveningLinkedSlots.remove(slot)
            }
        }
        boardState.days[dayIndex].eveningUsesDayBottom = boardState.days[dayIndex].eveningLinkedSlots.contains(.bottom)
    }

    private func availableSlots(for dayIndex: Int, lookTime: LookTime) -> [OutfitSlot] {
        guard boardState.days.indices.contains(dayIndex) else { return [] }
        var slots: [OutfitSlot] = []
        let onePiece = hasOnePiece(dayIndex: dayIndex, lookTime: lookTime)

        let topID = currentGarmentID(for: .top, dayIndex: dayIndex, lookTime: lookTime)
        if topID == nil, !onePiece { slots.append(.top) }

        let bottomID = currentGarmentID(for: .bottom, dayIndex: dayIndex, lookTime: lookTime)
        if bottomID == nil, !onePiece { slots.append(.bottom) }

        let shoesID = currentGarmentID(for: .shoes, dayIndex: dayIndex, lookTime: lookTime)
        if shoesID == nil { slots.append(.shoes) }

        let outerID = currentGarmentID(for: .outer, dayIndex: dayIndex, lookTime: lookTime)
        if shouldShowSlot(.outer, dayIndex: dayIndex, lookTime: lookTime),
           outerID == nil {
            slots.append(.outer)
        }

        if let accessory = OutfitSlot.accessorySlots.first(where: {
            currentGarmentID(for: $0, dayIndex: dayIndex, lookTime: lookTime) == nil
        }) {
            slots.append(accessory)
        }

        // Add complements first; changing the core structure remains an explicit choice.
        if onePiece, topID == nil { slots.append(.top) }
        if !onePiece, currentGarmentID(for: .onePiece, dayIndex: dayIndex, lookTime: lookTime) == nil {
            slots.append(.onePiece)
        }

        return slots
    }

    private func currentGarmentID(for slot: OutfitSlot, dayIndex: Int, lookTime: LookTime) -> UUID? {
        guard boardState.days.indices.contains(dayIndex) else { return nil }
        let day = boardState.days[dayIndex]
        if lookTime == .evening, isEveningLinked(dayIndex: dayIndex, slot: slot) {
            return day.garmentID(for: slot)
        }
        return lookTime == .evening ? day.eveningGarmentID(for: slot) : day.garmentID(for: slot)
    }

    private func availabilityStatus(for garment: Garment, dayIndex: Int, lookTime: LookTime) -> AvailabilityStatus {
        let state = boardState.days[dayIndex]
        let memoKey = "\(dayIndex)|\(lookTime.rawValue)|\(garment.id.uuidString)"
        let signature = [
            forecastKey(for: state.forecast),
            availableGarmentsSignature,
            affinityCacheSignature,
            String(calendarContextsVersion),
            String(state.date.timeIntervalSince1970)
        ].joined(separator: "#")
        if let cached = advisorMemo.availability[memoKey], cached.signature == signature {
            return cached.value
        }
        let ctx = recoContext(for: dayIndex, isEvening: lookTime == .evening)
        let value = AvailabilityService.availabilityStatus(
            for: garment,
            on: state.date,
            ctx: ctx,
            latestWearMap: latestWearByGarmentID
        )
        advisorMemo.availability[memoKey] = (signature, value)
        return value
    }

    private func slotCandidates(_ slot: OutfitSlot, dayIndex: Int, lookTime: LookTime) -> [Garment] {
        let compatibleSlot = editingSlot(for: slot, dayIndex: dayIndex, lookTime: lookTime)
        let currentID = currentGarmentID(for: slot, dayIndex: dayIndex, lookTime: lookTime)
        let usedInLook = Set(assignmentIDs(dayIndex: dayIndex, lookTime: lookTime).values)
        return allGarments.filter { garment in
            guard compatibleSlot.accepts(garment) else { return false }
            if garment.id == currentID { return true }
            return !usedInLook.contains(garment.id) && !isGarmentUsedElsewhere(garment.id, excludingDay: dayIndex)
        }
    }

    /// Eligibility only: render-time empty hints do not need recommendation scoring.
    private func eligibleItemsForSlot(_ slot: OutfitSlot, dayIndex: Int, lookTime: LookTime, ctx: RecoContext) -> [Garment] {
        let referenceDate = boardState.days[dayIndex].date
        let candidates = slotCandidates(slot, dayIndex: dayIndex, lookTime: lookTime)
        return AvailabilityService.recommendedItemsForSlot(
            editingSlot(for: slot, dayIndex: dayIndex, lookTime: lookTime),
            garments: candidates,
            date: referenceDate,
            ctx: ctx,
            latestWearMap: latestWearByGarmentID
        )
    }

    private func recommendedItemsForSlot(_ slot: OutfitSlot, dayIndex: Int, lookTime: LookTime) -> [Garment] {
        let ctx = recoContext(for: dayIndex, isEvening: lookTime == .evening)
        let base = eligibleItemsForSlot(slot, dayIndex: dayIndex, lookTime: lookTime, ctx: ctx)
        let day = boardState.days[dayIndex]
        let pairedIDs = lookTime == .evening ? day.eveningAssignedGarmentIDs : day.assignedGarmentIDs
        let paired = pairedIDs.compactMap { id in allGarments.first { $0.id == id } }
        var ranked = AIRecommender.shared.rankedSuggestions(
            from: base,
            k: min(12, max(base.count, 1)),
            ctx: ctx,
            modelContext: context,
            pairedWith: paired
        )
        let taste = tasteScorer(ctx: ctx, onlyActive: true)
        let stylist = stylistRules
        if taste != nil || stylist != nil {
            // The piece's share of the look, plus what taste and the stylist say about the look.
            let others = paired.filter { OutfitSlot.from(garment: $0) != slot }
            let order = Dictionary(uniqueKeysWithValues: ranked.map { entry in
                (entry.garment.id, TasteModel.lookShare(itemScore: entry.score, pieces: others.count + 1)
                    + (taste?.bonus(others + [entry.garment]) ?? 0)
                    + (stylist?.bonus(others + [entry.garment], occasion: ctx.occasionKind, learned: taste != nil) ?? 0))
            })
            ranked.sort { order[$0.garment.id, default: 0] > order[$1.garment.id, default: 0] }
        }
        return ranked.isEmpty ? base : ranked.map(\.garment)
    }

    // MARK: - Taste, variety and curiosity

    /// The user's taste model for this context, or nil. Outside its own ranking role it is
    /// still useful to know what hasn't been learned yet.
    private func tasteScorer(ctx: RecoContext, onlyActive: Bool) -> TasteModel.Scorer? {
        guard let entry = TasteModelStore.shared.entry(profileID: ctx.profileID),
              entry.isActive || !onlyActive,
              entry.model.exampleCount >= LookCuriosity.minimumExamples else { return nil }
        let now = Date()
        return TasteModel.Scorer(
            model: entry.model,
            // Where the forecast is missing `ctx` holds an assumed temperature; close enough for ranking.
            context: LookDecisionRecorder.context(ctx, weatherKnown: true),
            isEvening: ctx.lookTime == .evening
        ) { LookDecisionRecorder.snapshot($0, now: now, score: nil) }
    }

    private func lookSelection(for dayIndex: Int, ctx: RecoContext, allowsCuriosity: Bool) -> LookSelection? {
        guard let profileID = ctx.profileID else { return nil }
        let date = boardState.days[dayIndex].date
        let day = LookExposure.dayKey(date, timeZone: .current)
        let calendar = Calendar.current
        let cutoff = calendar.date(byAdding: .day, value: -LookRotation.windowDays, to: date) ?? date
        let worn = wearEvents.filter { $0.date >= cutoff && $0.date <= date }
            .map { RecentLook(day: LookExposure.dayKey($0.date, timeZone: .current), garmentIDs: Set($0.garmentIDs)) }
        let isCurious = allowsCuriosity && LookCuriosity.isCurious(
            profileID: profileID, day: day, lookTime: ctx.lookTime, occasion: ctx.occasionKind)
        return LookSelection(
            taste: tasteScorer(ctx: ctx, onlyActive: true),
            curiosity: isCurious ? tasteScorer(ctx: ctx, onlyActive: false) : nil,
            rotation: LookRotation(recent: TasteModelStore.shared.recentLooks(profileID: profileID) + worn, targetDay: day),
            stylist: stylistRules,
            occasion: ctx.occasionKind
        )
    }

    private var stylistRules: StylistRules? {
        guard let profile = activeProfile, let stylist = profile.stylist else { return nil }
        return StylistRules(stylist: stylist, department: profile.shoppingPreferences.department)
    }

    private func allItemsForSlot(_ slot: OutfitSlot, dayIndex: Int, lookTime: LookTime) -> [AvailabilityService.AvailabilityItem] {
        let referenceDate = boardState.days[dayIndex].date
        let ctx = recoContext(for: dayIndex, isEvening: lookTime == .evening)
        let candidates = slotCandidates(slot, dayIndex: dayIndex, lookTime: lookTime)
        return AvailabilityService.allItemsForSlot(
            editingSlot(for: slot, dayIndex: dayIndex, lookTime: lookTime),
            garments: candidates,
            date: referenceDate,
            ctx: ctx,
            latestWearMap: latestWearByGarmentID
        )
    }

    private func recommendedPool(referenceDate: Date, ctx: RecoContext) -> [Garment] {
        allGarments.filter { garment in
            let status = AvailabilityService.availabilityStatus(
                for: garment,
                on: referenceDate,
                ctx: ctx,
                latestWearMap: latestWearByGarmentID
            )
            return AvailabilityService.isRecommendedEligible(status)
        }
    }

    /// True when another board day already uses this garment *and* the category
    /// is one we keep unique across days. Shoes/outer/accessories may repeat.
    private func isGarmentUsedElsewhere(_ id: UUID, excludingDay dayIndex: Int) -> Bool {
        if let garment = garmentsByID[id], flexibleReuseCategories.contains(garment.category) {
            return false
        }
        for (index, day) in boardState.days.enumerated() where index != dayIndex {
            if day.assignedGarmentIDs.contains(id) || day.eveningAssignedGarmentIDs.contains(id) {
                return true
            }
        }
        return false
    }

    private var preferredFormality: Int {
        let value = activeProfile?.preferredFormality ?? 3
        return min(max(value, 1), 5)
    }

    private var activeProfile: UserProfile? {
        CurrentUser.activeProfile(from: profiles, userIdentifier: auth.userIdentifier)
    }

    private func cooldownDays(for category: Category, ctx: RecoContext) -> Int {
        AvailabilityService.cooldownDays(for: category, ctx: ctx)
    }

    private func daysSinceWorn(_ garmentID: UUID, referenceDate: Date) -> Int? {
        AvailabilityService.daysSinceWorn(
            garmentID: garmentID,
            referenceDate: referenceDate,
            latestWearMap: latestWearByGarmentID
        )
    }

    private func buildCooldownExcludedIDs(
        referenceDate: Date,
        ctx: RecoContext,
        baseExcludedIDs: Set<UUID>
    ) -> Set<UUID> {
        var excluded = Set<UUID>()
        let categories: [Category] = [.top, .bottom, .shoes, .outer, .accessory]

        for category in categories {
            let cooldown = cooldownDays(for: category, ctx: ctx)
            guard cooldown > 0 else { continue }

            let pool = allGarments.filter { g in
                g.category == category && !baseExcludedIDs.contains(g.id)
            }

            var recentIDs = Set<UUID>()
            for g in pool {
                if let days = daysSinceWorn(g.id, referenceDate: referenceDate),
                   days < cooldown {
                    recentIDs.insert(g.id)
                }
            }

            if recentIDs.isEmpty { continue }
            excluded.formUnion(recentIDs)
        }

        return excluded
    }

    // MARK: - Variety

    /// Categories that may repeat on consecutive board days. Cross-day use is a
    /// soft score penalty for these instead of a hard exclusion.
    private var flexibleReuseCategories: Set<Category> {
        allowRepeatedItems ? Set(Category.allCases) : [.shoes, .outer, .accessory]
    }

    /// Garments assigned on *other* board days (day + evening), split into hard
    /// exclusions (tops/bottoms) and soft penalties (shoes/outer/accessories).
    private func crossDayExclusions(excludingDay dayIndex: Int) -> (hard: Set<UUID>, soft: Set<UUID>) {
        var ids = Set<UUID>()
        for (index, day) in boardState.days.enumerated() where index != dayIndex {
            ids.formUnion(day.assignedGarmentIDs)
            ids.formUnion(day.eveningAssignedGarmentIDs)
        }
        return splitBySoftReuse(ids)
    }

    private func splitBySoftReuse(_ ids: Set<UUID>) -> (hard: Set<UUID>, soft: Set<UUID>) {
        var hard = Set<UUID>()
        var soft = Set<UUID>()
        for id in ids {
            if let garment = garmentsByID[id], flexibleReuseCategories.contains(garment.category) {
                soft.insert(id)
            } else {
                hard.insert(id)
            }
        }
        return (hard, soft)
    }

    /// Evening exclusions: the same day's day-look is always hard-excluded
    /// (except linked slots); other days follow the hard/soft split.
    private func eveningExclusions(for dayIndex: Int) -> (hard: Set<UUID>, soft: Set<UUID>) {
        let crossDay = crossDayExclusions(excludingDay: dayIndex)
        var hard = crossDay.hard
        var soft = crossDay.soft
        let day = boardState.days[dayIndex]
        if allowRepeatedItems {
            soft.formUnion(day.assignedGarmentIDs)
        } else {
            hard.formUnion(day.assignedGarmentIDs)
        }
        hard.formUnion(day.eveningAssignedGarmentIDs)
        for slot in day.eveningLinkedSlots {
            if let dayID = day.garmentID(for: slot) {
                hard.remove(dayID)
            }
        }
        return (hard, soft.subtracting(hard))
    }

    private func rotationKey(_ dayIndex: Int, _ lookTime: LookTime, slot: OutfitSlot? = nil) -> String {
        let date = Calendar.current.startOfDay(for: boardState.days[dayIndex].date).timeIntervalSince1970
        return "\(Int(date))|\(lookTime.rawValue)|\(slot?.rawValue ?? "look")"
    }

    /// Remembers what was just replaced and returns the IDs to exclude so
    /// repeated "replace" taps walk through the wardrobe. When a category has
    /// nothing unseen left, its history is reset so the cycle restarts.
    private func rotationExclusions(
        key: String,
        replacedIDs: [UUID],
        pool: [Garment],
        alreadyExcluded: Set<UUID>
    ) -> Set<UUID> {
        var history = replacementRotation[key] ?? []
        for id in replacedIDs where !history.contains(id) {
            history.append(id)
        }
        if history.count > 24 {
            history.removeFirst(history.count - 24)
        }

        let historySet = Set(history)
        var excluded = Set<UUID>()
        let candidatesByCategory = Dictionary(
            grouping: pool.filter { !alreadyExcluded.contains($0.id) },
            by: \.category
        )
        for (_, candidates) in candidatesByCategory {
            let seen = candidates.filter { historySet.contains($0.id) }
            let hasUnseen = candidates.count > seen.count
            if hasUnseen {
                excluded.formUnion(seen.map(\.id))
            } else {
                let seenIDs = Set(seen.map(\.id))
                history.removeAll { seenIDs.contains($0) }
            }
        }

        replacementRotation[key] = history
        return excluded
    }

    private func generationAllows(_ garment: Garment, dayIndex: Int, lookTime: LookTime, preserveStructure: Bool = false) -> Bool {
        guard boardState.days.indices.contains(dayIndex) else { return false }
        let day = boardState.days[dayIndex]
        let assignments = assignmentIDs(dayIndex: dayIndex, lookTime: lookTime)
        let candidateSlot = OutfitSlot.from(garment: garment)
        for (slot, id) in assignments {
            let protected = lookTime == .day ? day.isLocked(slot)
                : day.isEveningLocked(slot) || isEveningLinked(dayIndex: dayIndex, slot: slot)
            if protected {
                if id == garment.id { return false }
                let protectedSlot = self.garment(for: id)?.itemType?.isOnePiece == true ? OutfitSlot.onePiece : slot
                if !protectedSlot.isAccessory,
                   protectedSlot == candidateSlot || protectedSlot.conflictingSlots.contains(candidateSlot) { return false }
            }
        }
        if preserveStructure {
            if hasOnePiece(dayIndex: dayIndex, lookTime: lookTime), candidateSlot == .top || candidateSlot == .bottom {
                return false
            }
            if candidateSlot == .onePiece,
               assignments[.onePiece] != nil || assignments[.top] != nil || assignments[.bottom] != nil { return false }
        }
        return true
    }

    #if DEBUG
    private static let plannerLogDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private func logPlannerOutfit(
        dayIndex: Int,
        isEvening: Bool,
        referenceDate: Date,
        ctx: RecoContext,
        baseExcludedIDs: Set<UUID>,
        cooldownExcludedIDs: Set<UUID>,
        mergedExcludedIDs: Set<UUID>
    ) {
        let dateString = Self.plannerLogDateFormatter.string(from: referenceDate)
        let selectedIDs = isEvening
            ? boardState.days[dayIndex].eveningAssignedGarmentIDs
            : boardState.days[dayIndex].assignedGarmentIDs

        print(
            "PLANNER_OUTFIT,date=\(dateString),isEvening=\(isEvening ? 1 : 0),excludedBaseCount=\(baseExcludedIDs.count),excludedCooldownCount=\(cooldownExcludedIDs.count),excludedMergedCount=\(mergedExcludedIDs.count),selectedCount=\(selectedIDs.count)"
        )

        for slot in OutfitSlot.allCases {
            let id = isEvening
                ? boardState.days[dayIndex].eveningGarmentID(for: slot)
                : boardState.days[dayIndex].garmentID(for: slot)
            guard let id, let garment = allGarments.first(where: { $0.id == id }) else { continue }

            let days = daysSinceWorn(garment.id, referenceDate: referenceDate)
            let daysString = days.map { String($0) } ?? "nil"
            let cooldown = cooldownDays(for: garment.category, ctx: ctx)
            let isInBase = baseExcludedIDs.contains(garment.id) ? 1 : 0
            let isInCooldown = cooldownExcludedIDs.contains(garment.id) ? 1 : 0
            let isInMerged = mergedExcludedIDs.contains(garment.id) ? 1 : 0
            let lastWornIsNil = latestWearByGarmentID[garment.id] == nil ? 1 : 0
            let isLocked = isEvening
                ? (boardState.days[dayIndex].isEveningLocked(slot) ? 1 : 0)
                : (boardState.days[dayIndex].isLocked(slot) ? 1 : 0)

            print(
                "PLANNER_PICK,id=\(id.uuidString),slot=\(slot.rawValue),category=\(garment.category.rawValue),daysSinceWorn=\(daysString),cooldownDays=\(cooldown),isInBaseExcluded=\(isInBase),isInCooldownExcluded=\(isInCooldown),isInMergedExcluded=\(isInMerged),lastWornIsNil=\(lastWornIsNil),isLocked=\(isLocked)"
            )
            if isInCooldown == 1 {
                print("COOLDOWN_BROKEN,id=\(id.uuidString),date=\(dateString),slot=\(slot.rawValue),category=\(garment.category.rawValue)")
            }
        }
    }
    #endif

    private func recoContext(for dayIndex: Int, isEvening: Bool = false) -> RecoContext {
        let state = boardState.days[dayIndex]
        let profile = activeProfile
        let baseFormality = state.overrides.desiredFormality ?? preferredFormality
        let calendar = calendarContext(for: dayIndex)
        let dressCode = profile?.workDressCode
        let habitOccasion = self.habitOccasion(calendar, isEvening: isEvening, dressCode: dressCode)
        var formality = Double(baseFormality + calendar.formalityBump(isEvening: isEvening, workDressCode: dressCode))
        // How formally the user really dresses for this occasion pulls the target
        // toward their habit (not when they set the day's formality by hand).
        if state.overrides.desiredFormality == nil,
           let learned = cachedOccasionStyle.learnedFormality(for: habitOccasion) {
            formality += (learned.value - formality) * 0.7 * learned.confidence
        }
        let desiredFormality = min(5, max(1, Int(formality.rounded())))
        let temperatureBias = calendar.temperatureBias(isEvening: isEvening)

        let lookForecast = forecastForLook(dayIndex: dayIndex, isEvening: isEvening)
        let temperatureC: Double
        let diurnal: DiurnalTemps?
        if let override = state.overrides.temperatureC {
            diurnal = nil
            temperatureC = override + temperatureBias
        } else if let forecast = lookForecast {
            let profile = DayTemperatureProfile(from: forecast)
            diurnal = DiurnalTemps(profile: profile)
            if isEvening {
                temperatureC = profile.eveningTemp + temperatureBias
            } else {
                temperatureC = profile.effectiveTemp + temperatureBias
            }
        } else {
            diurnal = nil
            temperatureC = state.effectiveTemperature + temperatureBias
        }

        return RecoContext(
            desiredFormality: desiredFormality,
            temperatureC: temperatureC,
            isRaining: state.overrides.isRaining ?? lookForecast?.isRaining ?? state.effectiveIsRaining,
            now: state.date,
            profileID: profile?.id,
            warmthSensitivity: profile?.warmthSensitivity ?? 3,
            rainTolerance: profile?.rainTolerance ?? 3,
            lookTime: isEvening ? .evening : .day,
            taste: cachedTaste,
            combination: cachedCombination,
            occasionKind: lookOccasion(calendar, dayIndex: dayIndex, isEvening: isEvening, dressCode: dressCode),
            diurnal: diurnal,
            thermalSamples: state.overrides.temperatureC == nil
                ? (lookForecast?.thermalSamples(for: isEvening ? .evening : .day).map {
                    ThermalWeatherSample(
                        date: $0.date,
                        temperatureC: $0.temperatureC + temperatureBias,
                        apparentTemperatureC: $0.apparentTemperatureC.map { $0 + temperatureBias },
                        rainProbability: $0.rainProbability
                    )
                } ?? []) : [],
            allowRepeatedItems: allowRepeatedItems,
            occasionStyle: cachedOccasionStyle,
            habitOccasion: habitOccasion,
            layerChoice: isEvening ? nil : ComfortPreferences.answer(for: state.date),
            shortSleeveFromC: ComfortPreferences.shortSleeveFromC(comfortSamples),
            weatherHistory: cachedWeatherHistory
        )
    }

    /// Home forecast, or the forecast at a tagged place when that look is there.
    private func forecastForLook(dayIndex: Int, isEvening: Bool) -> DayForecast? {
        guard dayIndex < boardState.days.count else { return nil }
        let date = boardState.days[dayIndex].date
        if let pinned = eventPlaceAssignment(for: dayIndex).pinned(isEvening: isEvening),
           let remote = eventPlaceForecasts[EventLocationForecastService.storageKey(for: pinned.place, on: date)] {
            return Self.forecast(remote, around: pinned)
        }
        return boardState.days[dayIndex].forecast
    }

    /// A timed event uses the hours around it. An all-day trip keeps the whole day.
    private static func forecast(_ forecast: DayForecast, around pinned: EventLocationDressing.Pinned) -> DayForecast {
        guard !pinned.isAllDay else { return forecast }
        let start = pinned.start.addingTimeInterval(-3600)
        let end = pinned.start.addingTimeInterval(3 * 3600)
        let window = forecast.thermalHours.filter {
            $0.date >= start && $0.date < end && $0.temperatureC.isFinite
        }
        guard !window.isEmpty else { return forecast }
        let temps = window.map(\.temperatureC)
        let high = temps.max() ?? forecast.highTempC
        let low = temps.min() ?? forecast.lowTempC
        let rain = window.map(\.rainProbability).max() ?? forecast.rainProbability
        return DayForecast(
            date: forecast.date,
            temperatureC: high,
            highTempC: high,
            lowTempC: low,
            rainProbability: rain,
            condition: forecast.condition,
            thermalHours: window
        )
    }

    private func eventPlaceAssignment(for dayIndex: Int) -> EventLocationDressing.Assignment {
        guard dayIndex < boardState.days.count else { return .none }
        return EventLocationDressing.assignment(
            events: calendarContext(for: dayIndex).events,
            home: weather.homeCoordinate?.location
        )
    }

    /// Name shown only once the destination forecast is actually in use.
    private func dressedPlaceName(for dayIndex: Int, isEvening: Bool) -> String? {
        guard dayIndex < boardState.days.count else { return nil }
        let date = boardState.days[dayIndex].date
        guard let place = eventPlaceAssignment(for: dayIndex).pinned(isEvening: isEvening)?.place,
              eventPlaceForecasts[EventLocationForecastService.storageKey(for: place, on: date)] != nil else {
            return nil
        }
        let trimmed = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "event_place_unnamed") : trimmed
    }

    /// Evening gets its own line when it is a different place from the day look.
    private func showsSeparateEveningPlace(_ dayIndex: Int) -> Bool {
        let assignment = eventPlaceAssignment(for: dayIndex)
        guard let evening = assignment.evening?.place else { return false }
        guard let day = assignment.day?.place else { return true }
        return EventLocationForecastService.placeKey(evening) != EventLocationForecastService.placeKey(day)
    }

    private func placeWeatherSignature(for dayIndex: Int) -> String? {
        let day = dressedPlaceName(for: dayIndex, isEvening: false)
        let evening = dressedPlaceName(for: dayIndex, isEvening: true)
        guard day != nil || evening != nil else { return nil }
        func part(_ name: String?, isEvening: Bool) -> String {
            guard let name, let forecast = forecastForLook(dayIndex: dayIndex, isEvening: isEvening) else { return "" }
            return "\(name)|\(Int(forecast.lowTempC.rounded()))|\(Int(forecast.highTempC.rounded()))"
        }
        return part(day, isEvening: false) + "#" + part(evening, isEvening: true)
    }

    /// Fetches missing place forecasts. Returns days whose destination weather
    /// changed enough that an uncommitted look should be planned again.
    private func refreshEventPlaceForecasts() async -> Set<Int> {
        let before = placeSignatures()
        var byPlace: [String: [DayForecast]] = [:]
        var next: [String: DayForecast] = [:]
        for index in boardState.days.indices {
            let date = boardState.days[index].date
            let assignment = eventPlaceAssignment(for: index)
            for place in [assignment.day?.place, assignment.evening?.place].compactMap({ $0 }) {
                let key = EventLocationForecastService.placeKey(place)
                if byPlace[key] == nil {
                    byPlace[key] = await EventLocationForecastService.shared.forecasts(for: place)
                }
                guard let match = EventLocationForecastService.match(byPlace[key] ?? [], to: date) else { continue }
                next[EventLocationForecastService.storageKey(for: place, on: date)] = match
            }
        }
        eventPlaceForecasts = next
        let after = placeSignatures()
        return Set(boardState.days.indices.filter { before[$0] != after[$0] })
    }

    private func placeSignatures() -> [Int: String] {
        var signatures: [Int: String] = [:]
        for index in boardState.days.indices {
            let date = boardState.days[index].date
            let assignment = eventPlaceAssignment(for: index)
            func part(_ pinned: EventLocationDressing.Pinned?) -> String {
                guard let pinned else { return "-" }
                let key = EventLocationForecastService.storageKey(for: pinned.place, on: date)
                guard let forecast = eventPlaceForecasts[key] else { return "?" }
                let when = pinned.isAllDay ? "all" : String(Calendar.current.component(.hour, from: pinned.start))
                return "\(when)|\(Int(forecast.lowTempC.rounded()))|\(Int(forecast.highTempC.rounded()))|\(Int((forecast.rainProbability * 100).rounded()))"
            }
            signatures[index] = part(assignment.day) + "#" + part(assignment.evening)
        }
        return signatures
    }

    private func calendarContext(for dayIndex: Int) -> DayCalendarContext {
        if let cached = cachedCalendarContexts[dayIndex] {
            return cached
        }
        guard dayIndex < boardState.days.count else { return .empty }
        return CalendarContextService.shared.context(for: boardState.days[dayIndex].date)
    }

    /// The occasion whose learned habit applies: the raw calendar occasion, except
    /// a uniform work day, where the wardrobe look doesn't matter.
    private func habitOccasion(_ calendar: DayCalendarContext, isEvening: Bool, dressCode: WorkDressCode?) -> CalendarOccasionKind {
        let occasion = isEvening ? calendar.eveningOccasion : calendar.dayOccasion
        return occasion == .work && dressCode == .uniform ? .none : occasion
    }

    /// Re-reads the calendar. Returns the days whose calendar meaning changed
    /// since their look was planned (and that may still change), to re-plan them.
    @discardableResult
    private func refreshCalendarContextsAndApplyEvening() -> Set<Int> {
        CalendarContextService.shared.invalidateCache()
        var next: [Int: DayCalendarContext] = [:]
        var changed: Set<Int> = []
        for index in boardState.days.indices {
            let date = boardState.days[index].date
            let context = CalendarContextService.shared.context(for: date)
            next[index] = context

            let signatureKey = "calendarContextSignature.\(Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970))"
            let previous = UserDefaults.standard.string(forKey: signatureKey)
            if previous != context.signature {
                UserDefaults.standard.set(context.signature, forKey: signatureKey)
                if previous != nil, canReplanForCalendar(index) {
                    changed.insert(index)
                }
            }

            guard context.suggestEveningLook || needsAfterWorkLook(context, date: date) else { continue }
            guard !CalendarContextPreferences.isEveningOptedOut(on: date) else { continue }
            guard !boardState.days[index].useEveningLook else { continue }

            boardState.days[index].useEveningLook = true
            persistDayPlan(index)
        }
        cachedCalendarContexts = next
        calendarContextsVersion += 1
        pruneOldCalendarSignatures()
        return changed
    }

    /// Work clothes only, and a plan after work (not a workout) that needs a look.
    private func needsAfterWorkLook(_ context: DayCalendarContext, date: Date) -> Bool {
        guard activeProfile?.workDressCode == .uniform,
              WorkDayAttirePreferences.choice(on: date) == .uniform,
              let schedule = WorkDaySchedule.make(events: context.events) else { return false }
        return afterWorkPlan(schedule) != nil
    }

    /// Drops signature keys for days before the planner's first day.
    private func pruneOldCalendarSignatures() {
        guard let first = boardState.days.first?.date else { return }
        let cutoff = Int(Calendar.current.startOfDay(for: first).timeIntervalSince1970)
        let prefix = "calendarContextSignature."
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            if let stamp = Int(key.dropFirst(prefix.count)), stamp < cutoff {
                defaults.removeObject(forKey: key)
            }
        }
    }

    private var showsCalendarConnectCard: Bool {
        _ = calendarContextsVersion // re-evaluate after the calendar is (re)read
        return !calendarConnectDismissed
            && !allGarments.isEmpty
            && CalendarContextService.shared.canOfferConnection
    }

    /// Asked once (or again the next day if closed) when work shows up on the calendar.
    private var showsWorkDressCodeCard: Bool {
        guard let profile = activeProfile, profile.workDressCodeRaw == nil else { return false }
        let today = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        guard workQuestionDismissedDay != today else { return false }
        return cachedCalendarContexts.values.contains { $0.workEvent != nil }
    }

    private func setWorkDressCode(_ code: WorkDressCode) {
        guard let profile = activeProfile else { return }
        withAnimation(reduceMotion ? nil : DS.Animation.standard) {
            profile.workDressCode = code
        }
        try? context.save()
        let workDays = Set(cachedCalendarContexts.filter { $0.value.dayOccasion == .work }.keys)
        calendarUnderstandingDidChange(replanning: workDays)
    }

    /// Today or later, and not worn or committed to ("I'll wear this").
    private func canReplanForCalendar(_ dayIndex: Int) -> Bool {
        guard dayIndex < boardState.days.count, dayTiming(for: dayIndex) != .past else { return false }
        guard !isConfirmed(dayIndex) else { return false }
        let status = lookWearStatus(dayIndex: dayIndex, lookTime: .day)
        return status != .planned && status != .worn
    }

    /// The calendar, its permission, a correction or the work dress code changed.
    private func calendarUnderstandingDidChange(replanning days: Set<Int> = []) {
        pendingCalendarReplan.formUnion(days.filter { canReplanForCalendar($0) })
        scheduleGenerateAllOutfits(fillMissingOnly: true)
    }

    private func refreshAffinityCaches() {
        var historyHash = Hasher()
        historyHash.combine(activeProfile?.id)
        for garment in allGarments { historyHash.combine(garment.id); historyHash.combine(garment.itemType) }
        for event in recommendationEvents.prefix(400) {
            historyHash.combine(event.id); historyHash.combine(event.kindRaw); historyHash.combine(event.temperatureC)
            historyHash.combine(event.wasRaining); historyHash.combine(event.selectedGarmentIDs)
        }
        let historySignature = historyHash.finalize()
        let signature = "\(historySignature)|\(occasionTagVersion)|\(allGarments.count)|\(wearEvents.count)|\(dismissedOutfits.count)|\(recommendationEvents.count)|\(allGarments.first?.id.uuidString ?? "")|\(wearEvents.first?.id.uuidString ?? "")"
        guard signature != affinityCacheSignature else { return }
        affinityCacheSignature = signature
        cachedTaste = TasteAffinityBuilder.build(
            from: allGarments,
            choiceSignals: TasteAffinityBuilder.choiceSignals(
                wearEvents: wearEvents,
                recommendationEvents: Array(recommendationEvents.prefix(400))
            )
        )
        let recentRejections = recommendationEvents
            .filter { $0.kind == .notMyStyle }
            .prefix(40)
            .map { $0 }
        let recentSwipes = recommendationEvents
            .filter { $0.kind == .swipeLiked || $0.kind == .swipeDisliked }
            .prefix(120)
            .map { $0 }
        cachedCombination = CombinationAffinityBuilder.build(
            wearEvents: wearEvents,
            dismissed: dismissedOutfits,
            rejectedEvents: Array(recentRejections),
            swipeEvents: Array(recentSwipes)
        )
        cachedWeatherHistory = GarmentWeatherHistory(events: Array(recommendationEvents.prefix(400)), garments: allGarments, profileID: activeProfile?.id)
        cachedLatestWearByGarmentID = WearHistoryService.latestWearMap(events: wearEvents)
        cachedOccasionStyle = OccasionStyleProfile.build(events: wearEvents, garments: allGarments)
        TasteProfileStore.persist(cachedTaste, profileID: activeProfile?.id, context: context)
    }

    /// Tags confirmed looks with the calendar occasion they were worn for, so
    /// the planner learns the user's own look per occasion.
    private func tagOccasionsFromHistory() async {
        let changed = await OccasionMemory.tagUntagged(context: context)
        guard changed > 0 else { return }
        occasionTagVersion += 1
        refreshAffinityCaches()
    }

    private func learnOccasionsFromHistory() {
        Task { await tagOccasionsFromHistory() }
    }

    @discardableResult
    private func assignGarment(
        _ garment: Garment,
        to slot: OutfitSlot,
        dayIndex: Int,
        lookTime: LookTime,
        allowUnavailable: Bool = false
    ) -> Bool {
        guard boardState.days.indices.contains(dayIndex) else { return false }
        let exposurePrevious = assignmentIDs(dayIndex: dayIndex, lookTime: lookTime)
        defer { rememberExposureOrigin(previous: exposurePrevious, dayIndex: dayIndex, lookTime: lookTime, origin: .manual) }
        let previousID = currentGarmentID(for: slot, dayIndex: dayIndex, lookTime: lookTime)
        let slot = placementSlot(for: garment, requestedSlot: slot)
        guard canPlace(garment, in: slot, dayIndex: dayIndex, lookTime: lookTime) else { return false }
        if !allowUnavailable {
            let status = availabilityStatus(for: garment, dayIndex: dayIndex, lookTime: lookTime)
            if !AvailabilityService.isRecommendedEligible(status) {
                boardState.alertMessage = availabilityAlertMessage(for: status)
                boardState.showUnavailableAlert = true
                return false
            }
        }

        let success: Bool
        if lookTime == .evening {
            success = assignEveningGarment(garment, to: slot, dayIndex: dayIndex, allowUnavailable: allowUnavailable)
        } else {
            success = boardState.assignGarment(
                garment.id,
                toDay: dayIndex,
                toSlot: slot,
                garments: allGarments,
                allowUnavailable: allowUnavailable,
                allowRepeats: allowRepeatedItems || flexibleReuseCategories.contains(garment.category)
            )
        }
        if success {
            if lookTime == .day {
                clearStructuralConflicts(for: slot, dayIndex: dayIndex, lookTime: .day)
                // Assignment can also move an unprotected item from another day.
                for index in boardState.days.indices { synchronizeEveningLinks(forDay: index) }
            }
            recordDecision(.userSwap, dayIndex: dayIndex, lookTime: lookTime, before: exposurePrevious)
            if let previousID, previousID != garment.id {
                learnUserChoice(garment, over: previousID, dayIndex: dayIndex, lookTime: lookTime)
            }
            DS.haptic(0.3)
            persistAllPlans()
        } else {
            DS.haptic(0.8)
        }
        return success
    }

    private func assignEveningGarment(
        _ garment: Garment,
        to slot: OutfitSlot,
        dayIndex: Int,
        allowUnavailable: Bool
    ) -> Bool {
        guard canPlace(garment, in: slot, dayIndex: dayIndex, lookTime: .evening) else { return false }
        if boardState.days[dayIndex].isEveningLocked(slot) || isEveningLinked(dayIndex: dayIndex, slot: slot) {
            boardState.alertMessage = String(localized: "swap_error_locked")
            boardState.showUnavailableAlert = true
            return false
        }
        if !allowUnavailable {
            let status = availabilityStatus(for: garment, dayIndex: dayIndex, lookTime: .evening)
            if !AvailabilityService.isRecommendedEligible(status) {
                boardState.alertMessage = availabilityAlertMessage(for: status)
                boardState.showUnavailableAlert = true
                return false
            }
        }
        if isGarmentUsedElsewhere(garment.id, excludingDay: dayIndex) {
            boardState.alertMessage = String(localized: "swap_error_duplicate")
            boardState.showUnavailableAlert = true
            return false
        }
        clearStructuralConflicts(for: slot, dayIndex: dayIndex, lookTime: .evening)
        boardState.days[dayIndex].setEveningGarment(garment.id, for: slot)
        return true
    }

    private func availabilityAlertMessage(for status: AvailabilityStatus) -> String {
        switch status {
        case .unavailable:
            return String(localized: "assign_error_unavailable")
        case .worn:
            return String(localized: "planner_marked_worn")
        case .cooldown(let remaining):
            return String(format: NSLocalizedString("planner_in_cooldown_format", comment: ""), remaining)
        case .available:
            return String(localized: "assign_error_unavailable")
        }
    }

    private func toggleLock(dayIndex: Int, slot: OutfitSlot) {
        guard dayIndex < boardState.days.count else { return }
        let isLocked = boardState.days[dayIndex].isLocked(slot)
        let garmentID = boardState.days[dayIndex].garmentID(for: slot)
        boardState.days[dayIndex].setGarment(garmentID, for: slot, locked: !isLocked)
        // Locking a piece means "keep this": a soft positive in this context.
        if !isLocked, let garmentID, let locked = garment(for: garmentID) {
            AIRecommender.shared.learn(
                from: [locked],
                ctx: recoContext(for: dayIndex),
                reward: 0.85,
                weight: 0.5,
                modelContext: context,
                save: false
            )
        }
        persistDayPlan(dayIndex)
    }

    private func toggleEveningLock(dayIndex: Int, slot: OutfitSlot) {
        guard dayIndex < boardState.days.count else { return }
        let isLocked = boardState.days[dayIndex].isEveningLocked(slot)
        boardState.days[dayIndex].setEveningLock(slot, locked: !isLocked)
        persistDayPlan(dayIndex)
    }

    private func toggleEveningLink(dayIndex: Int, slot: OutfitSlot, enable: Bool) {
        guard boardState.days.indices.contains(dayIndex) else { return }
        if enable {
            guard let dayID = boardState.days[dayIndex].garmentID(for: slot),
                  let item = garment(for: dayID) else { return }
            let destination = placementSlot(for: item, requestedSlot: slot)
            guard canPlace(item, in: destination, dayIndex: dayIndex, lookTime: .evening) else { return }
            clearStructuralConflicts(for: destination, dayIndex: dayIndex, lookTime: .evening)
            if destination != slot { boardState.days[dayIndex].setEveningGarment(nil, for: destination) }
            boardState.days[dayIndex].eveningLinkedSlots.insert(slot)
            boardState.days[dayIndex].setEveningGarment(dayID, for: slot, locked: true)
        } else {
            boardState.days[dayIndex].eveningLinkedSlots.remove(slot)
            boardState.days[dayIndex].setEveningGarment(nil, for: slot, locked: false)
        }
        boardState.days[dayIndex].eveningUsesDayBottom = boardState.days[dayIndex].eveningLinkedSlots.contains(.bottom)
        persistDayPlan(dayIndex)
    }

    private func isEveningLinked(dayIndex: Int, slot: OutfitSlot) -> Bool {
        guard dayIndex < boardState.days.count else { return false }
        return boardState.days[dayIndex].eveningLinkedSlots.contains(slot)
    }

    private func removeGarment(dayIndex: Int, slot: OutfitSlot) {
        guard dayIndex < boardState.days.count else { return }
        if boardState.days[dayIndex].isLocked(slot) {
            boardState.alertMessage = String(localized: "swap_error_locked")
            boardState.showUnavailableAlert = true
            return
        }
        if isEveningLinked(dayIndex: dayIndex, slot: slot) {
            boardState.days[dayIndex].eveningLinkedSlots.remove(slot)
            boardState.days[dayIndex].setEveningGarment(nil, for: slot, locked: false)
        }
        boardState.days[dayIndex].setGarment(nil, for: slot)
        persistDayPlan(dayIndex)
    }

    private func removeGarmentSlot(dayIndex: Int, slot: OutfitSlot, lookTime: LookTime) {
        guard dayIndex < boardState.days.count else { return }
        let before = assignmentIDs(dayIndex: dayIndex, lookTime: lookTime)
        defer { recordDecision(.removed, dayIndex: dayIndex, lookTime: lookTime, before: before) }
        if lookTime == .day {
            removeGarment(dayIndex: dayIndex, slot: slot)
        } else {
            if boardState.days[dayIndex].isEveningLocked(slot) {
                boardState.alertMessage = String(localized: "swap_error_locked")
                boardState.showUnavailableAlert = true
                return
            }
            boardState.days[dayIndex].setEveningGarment(nil, for: slot)
            persistDayPlan(dayIndex)
        }
    }

    private func replaceSlot(dayIndex: Int, slot: OutfitSlot, lookTime: LookTime, replacingUnavailable: Bool = false) {
        guard dayIndex < boardState.days.count else { return }
        if !replacingUnavailable, lookTime == .day, boardState.days[dayIndex].isLocked(slot) {
            boardState.alertMessage = String(localized: "swap_error_locked")
            boardState.showUnavailableAlert = true
            return
        }
        if !replacingUnavailable, lookTime == .evening, boardState.days[dayIndex].isEveningLocked(slot) {
            boardState.alertMessage = String(localized: "swap_error_locked")
            boardState.showUnavailableAlert = true
            return
        }
        if !replacingUnavailable, lookTime == .evening, isEveningLinked(dayIndex: dayIndex, slot: slot) {
            boardState.alertMessage = String(localized: "swap_error_locked")
            boardState.showUnavailableAlert = true
            return
        }

        if let snapshot = exposureSnapshot(dayIndex: dayIndex, lookTime: lookTime) {
            _ = ExposureLog.shared.interaction(snapshot)
        }
        let exposurePrevious = assignmentIDs(dayIndex: dayIndex, lookTime: lookTime)
        defer { rememberExposureOrigin(previous: exposurePrevious, dayIndex: dayIndex, lookTime: lookTime, origin: .slotSwap) }
        let referenceDate = boardState.days[dayIndex].date
        let ctx = recoContext(for: dayIndex, isEvening: lookTime == .evening)
        let state = boardState.days[dayIndex]
        let currentID = lookTime == .evening ? state.eveningGarmentID(for: slot) : state.garmentID(for: slot)

        // Same-day items (day + evening) are hard-excluded; other days follow the
        // hard/soft split so shoes/outerwear can repeat across consecutive days.
        let crossDay = crossDayExclusions(excludingDay: dayIndex)
        var baseExcludedIDs = crossDay.hard
        baseExcludedIDs.formUnion(state.assignedGarmentIDs)
        baseExcludedIDs.formUnion(state.eveningAssignedGarmentIDs)
        if let currentID {
            baseExcludedIDs.remove(currentID)
        }

        let cooldownExcludedIDs = buildCooldownExcludedIDs(
            referenceDate: referenceDate,
            ctx: ctx,
            baseExcludedIDs: baseExcludedIDs
        )

        let pool = recommendedPool(referenceDate: referenceDate, ctx: ctx)
            .filter { editingSlot(for: slot, dayIndex: dayIndex, lookTime: lookTime).accepts($0) }
            .filter { $0.id != currentID }
        var excludedMerged = baseExcludedIDs.union(cooldownExcludedIDs)
        if let currentID {
            excludedMerged.insert(currentID)
            excludedMerged.formUnion(
                rotationExclusions(
                    key: rotationKey(dayIndex, lookTime, slot: slot),
                    replacedIDs: [currentID],
                    pool: pool,
                    alreadyExcluded: excludedMerged
                )
            )
        }
        let pairedWith: [Garment] = {
            let ids = lookTime == .evening
                ? state.eveningAssignedGarmentIDs
                : state.assignedGarmentIDs
            return ids.compactMap { id in
                guard id != currentID else { return nil }
                return allGarments.first { $0.id == id }
            }
        }()
        let suggestions = AIRecommender.shared.suggest(
            from: pool,
            k: 1,
            ctx: ctx,
            modelContext: context,
            excludedIDs: excludedMerged,
            penalizedIDs: crossDay.soft,
            pairedWith: pairedWith
        )

        if let replacement = suggestions.first {
            let destination = placementSlot(for: replacement, requestedSlot: slot)
            guard canPlace(replacement, in: destination, dayIndex: dayIndex, lookTime: lookTime, allowLockedTarget: replacingUnavailable) else { return }
            clearStructuralConflicts(for: destination, dayIndex: dayIndex, lookTime: lookTime)
            if lookTime == .evening {
                boardState.days[dayIndex].setEveningGarment(replacement.id, for: destination)
            } else {
                boardState.days[dayIndex].setGarment(replacement.id, for: destination)
                synchronizeEveningLinks(forDay: dayIndex)
            }
            if !replacingUnavailable, let currentID {
                recordDecision(.appSwap, dayIndex: dayIndex, lookTime: lookTime, before: exposurePrevious)
                recordReplacement(
                    dayIndex: dayIndex,
                    replacedID: currentID,
                    replacementID: replacement.id,
                    lookTime: lookTime
                )
                // The app picked the replacement, so only "not this one" is known.
                if let replaced = garment(for: currentID) {
                    AIRecommender.shared.learn(
                        from: [replaced],
                        ctx: ctx,
                        reward: 0.3,
                        weight: 0.5,
                        modelContext: context,
                        save: false
                    )
                }
            }
            persistDayPlan(dayIndex)
            DS.haptic(0.3)
            #if DEBUG
            logPlannerOutfit(
                dayIndex: dayIndex,
                isEvening: lookTime == .evening,
                referenceDate: referenceDate,
                ctx: ctx,
                baseExcludedIDs: baseExcludedIDs,
                cooldownExcludedIDs: cooldownExcludedIDs,
                mergedExcludedIDs: excludedMerged
            )
            #endif
        } else {
            boardState.alertMessage = String(localized: "planner_no_replacement")
            boardState.showUnavailableAlert = true
            DS.haptic(0.8)
        }
    }

    /// Swapping a suggested piece away is a weak "not this" signal for user
    /// understanding (gaps, stats). Logged only, no model update, and saved with
    /// the next debounced planner persist instead of its own CloudKit push.
    private func recordReplacement(dayIndex: Int, replacedID: UUID, replacementID: UUID, lookTime: LookTime) {
        guard dayIndex < boardState.days.count else { return }
        let plan = DayPlanService.shared.planFor(date: boardState.days[dayIndex].date, context: context)
        RecommendationEventStore.record(
            kind: .replaced,
            selectedGarmentIDs: [replacedID],
            shownGarmentIDs: [replacementID],
            dayPlanID: plan.id,
            context: recoContext(for: dayIndex, isEvening: lookTime == .evening),
            modelContext: context,
            save: false
        )
    }

    private func findAssignment(for garmentID: UUID) -> (dayIndex: Int, slot: OutfitSlot)? {
        for (dayIndex, day) in boardState.days.enumerated() {
            for (slot, assignment) in day.slots where assignment.garmentID == garmentID {
                return (dayIndex, slot)
            }
        }
        return nil
    }
    
    /// Cancels any in-flight generation and starts a new chunked pass.
    /// Chunking (Task.yield between days) keeps the main actor responsive so
    /// the first frame of the tab isn't blocked by 3+ full recommendation passes.
    private func scheduleGenerateAllOutfits(fillMissingOnly: Bool) {
        outfitGenerationTask?.cancel()
        outfitGenerationTask = Task {
            await generateAllOutfits(fillMissingOnly: fillMissingOnly)
        }
    }

    private func generateAllOutfits(fillMissingOnly: Bool) async {
        let signposter = WearItPerformance.plannerSignposter
        let interval = signposter.beginInterval("planner-generation", id: signposter.makeSignpostID())
        defer { signposter.endInterval("planner-generation", interval) }
        // Days whose calendar meaning changed get a fresh look (locked pieces stay).
        // Kept pending until the pass finishes, so a cancelled pass doesn't lose them.
        pendingCalendarReplan.formUnion(refreshCalendarContextsAndApplyEvening())
        // A typed trip location ("Eilat") found for the first time: re-read the calendar with it.
        if await TypedEventPlaceResolver.shared.resolvePending(near: weather.homeCoordinate?.location) {
            pendingCalendarReplan.formUnion(refreshCalendarContextsAndApplyEvening())
        }
        let placeDays = await refreshEventPlaceForecasts()
        guard !Task.isCancelled else {
            pendingCalendarReplan.formUnion(placeDays.filter { canReplanForCalendar($0) })
            return
        }
        pendingCalendarReplan.formUnion(placeDays.filter { canReplanForCalendar($0) })
        // Work days that follow a "work clothes only" answer drop their planned
        // look once (never a worn or committed one).
        for i in boardState.days.indices where isUniformOnlyDay(i)
            && !WorkDayAttirePreferences.wasApplied(on: boardState.days[i].date)
            && canReplanForCalendar(i) {
            clearDayLookForWorkClothes(i, removeWears: false)
        }
        let replan = pendingCalendarReplan
        await TasteModelStore.shared.prepare()
        for i in 0..<boardState.days.count {
            guard !Task.isCancelled else { return }
            generateDayOutfit(dayIndex: i, fillMissingOnly: fillMissingOnly && !replan.contains(i))
            await Task.yield()
        }

        for i in 0..<boardState.days.count {
            guard !Task.isCancelled else { return }
            let eveningStatus = lookWearStatus(dayIndex: i, lookTime: .evening)
            let replanEvening = replan.contains(i) && eveningStatus != .planned && eveningStatus != .worn
            generateEveningOutfitIfNeeded(dayIndex: i, fillMissingOnly: fillMissingOnly && !replanEvening)
            await Task.yield()
        }
        pendingCalendarReplan.subtract(replan)
    }

    private func generateDayOutfit(dayIndex i: Int, fillMissingOnly: Bool) {
        guard i < boardState.days.count else { return }
        guard !isUniformOnlyDay(i) else { return }
        let status = lookWearStatus(dayIndex: i, lookTime: .day)
        guard !fillMissingOnly || (status != .planned && status != .worn) else { return }
        let exposurePrevious = assignmentIDs(dayIndex: i, lookTime: .day)
        defer { rememberExposureOrigin(previous: exposurePrevious, dayIndex: i, lookTime: .day, origin: .generated) }
        let state = boardState.days[i]
        let signposter = WearItPerformance.plannerSignposter
        let missingSlots = Set(OutfitSlot.allCases.filter {
            !state.isLocked($0) && state.garmentID(for: $0) == nil
        })
        if fillMissingOnly, missingSlots.isEmpty {
            signposter.emitEvent("day-generation-skipped")
            return
        }
        let ctx = recoContext(for: i)
        let referenceDate = state.date
        let crossDay = crossDayExclusions(excludingDay: i)
        let baseExcludedIDs = crossDay.hard
        let cooldownExcludedIDs = buildCooldownExcludedIDs(
            referenceDate: referenceDate,
            ctx: ctx,
            baseExcludedIDs: baseExcludedIDs
        )
        let excludedMerged = baseExcludedIDs.union(cooldownExcludedIDs)
        let pool = recommendedPool(referenceDate: referenceDate, ctx: ctx)
            .filter { generationAllows($0, dayIndex: i, lookTime: .day, preserveStructure: fillMissingOnly) }

        // Optional slots (e.g. an outer layer in summer) must not trigger a
        // complete recommendation pass that cannot change any assignment.
        // Keep the full pool for partial looks so combination scoring stays intact.
        if fillMissingOnly {
            let canFillMissingSlot = pool.contains { garment in
                guard missingSlots.contains(OutfitSlot.from(garment: garment)),
                      !excludedMerged.contains(garment.id),
                      !garment.isBlocked,
                      !garment.isCurrentlyUnavailable else { return false }
                if garment.category == .outer {
                    return TemperatureComfort.outerGarmentAllowed(garment, policy: ctx.outerLayerPolicy)
                }
                return true
            }
            guard canFillMissingSlot else {
                boardState.days[i].insufficientItemsWarning = state.assignedGarmentIDs.isEmpty && i > 0
                signposter.emitEvent("day-generation-skipped")
                return
            }
        }

        let interval = signposter.beginInterval("day-recommendation", id: signposter.makeSignpostID())
        defer { signposter.endInterval("day-recommendation", interval) }
        let outfit = AIRecommender.shared.suggestOutfit(
            from: pool,
            ctx: ctx,
            modelContext: context,
            excludedIDs: excludedMerged,
            penalizedIDs: crossDay.soft,
            selection: lookSelection(for: i, ctx: ctx, allowsCuriosity: true)
        )

        boardState.setOutfit(forDay: i, garments: outfit, overwriteExisting: !fillMissingOnly)
        synchronizeEveningLinks(forDay: i)
        boardState.days[i].insufficientItemsWarning = boardState.days[i].assignedGarmentIDs.isEmpty && i > 0
        persistDayPlan(i)
        #if DEBUG
        logPlannerOutfit(
            dayIndex: i,
            isEvening: false,
            referenceDate: referenceDate,
            ctx: ctx,
            baseExcludedIDs: baseExcludedIDs,
            cooldownExcludedIDs: cooldownExcludedIDs,
            mergedExcludedIDs: excludedMerged
        )
        #endif
    }

    /// - Parameter rotate: when true (user-initiated replace), remembers the
    ///   outgoing evening items so repeated taps cycle through alternatives.
    private func generateEveningOutfit(for dayIndex: Int, rotate: Bool = false) {
        guard dayIndex < boardState.days.count else { return }
        guard boardState.days[dayIndex].useEveningLook else { return }

        let exposurePrevious = assignmentIDs(dayIndex: dayIndex, lookTime: .evening)
        defer { rememberExposureOrigin(previous: exposurePrevious, dayIndex: dayIndex, lookTime: .evening, origin: rotate ? .refreshed : .generated) }
        let referenceDate = boardState.days[dayIndex].date
        let ctx = recoContext(for: dayIndex, isEvening: true)
        let (baseExcludedIDs, softPenalizedIDs) = eveningExclusions(for: dayIndex)
        let previousEveningIDs = boardState.days[dayIndex].eveningAssignedGarmentIDs

        let cooldownExcludedIDs = buildCooldownExcludedIDs(
            referenceDate: referenceDate,
            ctx: ctx,
            baseExcludedIDs: baseExcludedIDs
        )
        let pool = recommendedPool(referenceDate: referenceDate, ctx: ctx)
            .filter { generationAllows($0, dayIndex: dayIndex, lookTime: .evening) }
        var excludedMerged = baseExcludedIDs.union(cooldownExcludedIDs)
        if rotate {
            excludedMerged.formUnion(previousEveningIDs)
            excludedMerged.formUnion(
                rotationExclusions(
                    key: rotationKey(dayIndex, .evening),
                    replacedIDs: previousEveningIDs,
                    pool: pool,
                    alreadyExcluded: excludedMerged
                )
            )
        }
        let outfit = AIRecommender.shared.suggestOutfit(
            from: pool,
            ctx: ctx,
            modelContext: context,
            excludedIDs: excludedMerged,
            penalizedIDs: softPenalizedIDs,
            selection: lookSelection(for: dayIndex, ctx: ctx, allowsCuriosity: !rotate)
        )

        setEveningOutfit(forDay: dayIndex, garments: outfit)
        persistDayPlan(dayIndex)
        #if DEBUG
        logPlannerOutfit(
            dayIndex: dayIndex,
            isEvening: true,
            referenceDate: referenceDate,
            ctx: ctx,
            baseExcludedIDs: baseExcludedIDs,
            cooldownExcludedIDs: cooldownExcludedIDs,
            mergedExcludedIDs: excludedMerged
        )
        #endif
    }

    private func generateEveningOutfitIfNeeded(dayIndex i: Int, fillMissingOnly: Bool) {
        guard i < boardState.days.count else { return }
        guard boardState.days[i].useEveningLook else { return }
        let status = lookWearStatus(dayIndex: i, lookTime: .evening)
        guard !fillMissingOnly || (status != .planned && status != .worn) else { return }

        let currentEveningIDs = boardState.days[i].eveningAssignedGarmentIDs
        if fillMissingOnly, !currentEveningIDs.isEmpty {
            return
        }

        let exposurePrevious = assignmentIDs(dayIndex: i, lookTime: .evening)
        defer { rememberExposureOrigin(previous: exposurePrevious, dayIndex: i, lookTime: .evening, origin: .generated) }
        let ctx = recoContext(for: i, isEvening: true)
        let referenceDate = boardState.days[i].date
        let (baseExcludedIDs, softPenalizedIDs) = eveningExclusions(for: i)
        let cooldownExcludedIDs = buildCooldownExcludedIDs(
            referenceDate: referenceDate,
            ctx: ctx,
            baseExcludedIDs: baseExcludedIDs
        )
        let excludedMerged = baseExcludedIDs.union(cooldownExcludedIDs)
        let pool = recommendedPool(referenceDate: referenceDate, ctx: ctx)
            .filter { generationAllows($0, dayIndex: i, lookTime: .evening, preserveStructure: fillMissingOnly) }
        let outfit = AIRecommender.shared.suggestOutfit(
            from: pool,
            ctx: ctx,
            modelContext: context,
            excludedIDs: excludedMerged,
            penalizedIDs: softPenalizedIDs,
            selection: lookSelection(for: i, ctx: ctx, allowsCuriosity: true)
        )

        setEveningOutfit(forDay: i, garments: outfit)
        persistDayPlan(i)
        #if DEBUG
        logPlannerOutfit(
            dayIndex: i,
            isEvening: true,
            referenceDate: referenceDate,
            ctx: ctx,
            baseExcludedIDs: baseExcludedIDs,
            cooldownExcludedIDs: cooldownExcludedIDs,
            mergedExcludedIDs: excludedMerged
        )
        #endif
    }

    private func setEveningOutfit(forDay dayIndex: Int, garments: [Garment]) {
        guard boardState.days.indices.contains(dayIndex) else { return }
        let state = boardState.days[dayIndex]
        let original = state.eveningSlots.compactMapValues(\.garmentID)
        let protected = Set(OutfitSlot.allCases.filter {
            state.isEveningLocked($0) || state.eveningLinkedSlots.contains($0)
        })
        // Validate before clearing, so a stale suggestion cannot remove a locked structure.
        guard !garments.contains(where: { item in
            !conflictingSlots(for: OutfitSlot.from(garment: item), assignments: original).isDisjoint(with: protected)
        }) else { return }

        var assignments = original.filter { protected.contains($0.key) }
        let retained = garments.filter { item in
            original.contains { $0.value == item.id && $0.key.accepts(item) }
        }
        let incoming = retained + garments.filter { item in !retained.contains { $0.id == item.id } }
        var assignedCore: Set<OutfitSlot> = []
        for item in incoming {
            guard !assignments.values.contains(item.id) else { continue }
            let previous = OutfitSlot.displayOrder.first {
                original[$0] == item.id && $0.accepts(item) && assignments[$0] == nil
            }
            guard let slot = previous ?? OutfitSlot.allocationSlot(for: item, assignments: assignments),
                  !protected.contains(slot), assignments[slot] == nil,
                  assignedCore.isDisjoint(with: slot.conflictingSlots) else { continue }
            let conflicts = conflictingSlots(for: slot, assignments: assignments)
            guard conflicts.isDisjoint(with: protected) else { continue }
            for conflict in conflicts { assignments[conflict] = nil }
            assignments[slot] = item.id
            if !slot.isAccessory { assignedCore.insert(slot) }
        }
        for slot in OutfitSlot.allCases where !protected.contains(slot) {
            boardState.days[dayIndex].setEveningGarment(assignments[slot], for: slot)
        }
    }

    private func clearEveningOutfit(for dayIndex: Int) {
        guard dayIndex < boardState.days.count else { return }
        for slot in OutfitSlot.allCases {
            if !boardState.days[dayIndex].isEveningLocked(slot) &&
                !isEveningLinked(dayIndex: dayIndex, slot: slot) {
                boardState.days[dayIndex].setEveningGarment(nil, for: slot)
            }
        }
    }

    // MARK: - Planner Persistence

    private func hydrateFromPlans() {
        var usedIDs: Set<UUID> = []
        for dayIndex in 0..<boardState.days.count {
            let plan = DayPlanService.shared.planFor(date: boardState.days[dayIndex].date, context: context)
            applyPlan(plan, dayIndex: dayIndex, usedIDs: &usedIDs)
        }
    }

    private func applyPlan(_ plan: DayPlan, dayIndex: Int, usedIDs: inout Set<UUID>) {
        for slot in OutfitSlot.allCases {
            boardState.days[dayIndex].setGarment(nil, for: slot)
        }
        for slot in OutfitSlot.allCases {
            boardState.days[dayIndex].setEveningGarment(nil, for: slot)
        }

        boardState.days[dayIndex].useEveningLook = plan.eveningEnabled ?? false
        boardState.days[dayIndex].eveningUsesDayBottom = plan.eveningUsesDayBottom
        if !plan.eveningLinkedSlots.isEmpty {
            boardState.days[dayIndex].eveningLinkedSlots = plan.eveningLinkedSlots
        } else if plan.eveningUsesDayBottom {
            boardState.days[dayIndex].eveningLinkedSlots = [.bottom]
        } else {
            boardState.days[dayIndex].eveningLinkedSlots = []
        }

        let assignments = plan.slotAssignments
        if !assignments.isEmpty {
            let lockedSlots = plan.lockedSlots
            for slot in OutfitSlot.allCases {
                if let id = assignments[slot],
                   let garment = allGarments.first(where: { $0.id == id }) {
                    boardState.days[dayIndex].setGarment(garment.id, for: slot, locked: lockedSlots.contains(slot))
                    usedIDs.insert(garment.id)
                }
            }
        } else {
            var allocated: [OutfitSlot: UUID] = [:]
            for id in plan.selectedGarmentIDs {
                guard let item = garment(for: id), !allocated.values.contains(id),
                      let slot = OutfitSlot.allocationSlot(for: item, assignments: allocated) else { continue }
                // This is an in-memory legacy fallback; saved slot maps remain authoritative.
                allocated[slot] = id
                boardState.days[dayIndex].setGarment(id, for: slot)
                usedIDs.insert(id)
            }

            if !plan.lockedGarmentIDs.isEmpty {
                for slot in OutfitSlot.allCases {
                    if let id = boardState.days[dayIndex].garmentID(for: slot),
                       plan.lockedGarmentIDs.contains(id) {
                        boardState.days[dayIndex].setGarment(id, for: slot, locked: true)
                    }
                }
            }
        }

        let eveningAssignments = plan.eveningSlotAssignments
        if boardState.days[dayIndex].useEveningLook, !eveningAssignments.isEmpty {
            let eveningLockedSlots = plan.eveningLockedSlots
            for slot in OutfitSlot.allCases {
                if let id = eveningAssignments[slot],
                   let garment = allGarments.first(where: { $0.id == id }) {
                    boardState.days[dayIndex].setEveningGarment(
                        garment.id,
                        for: slot,
                        locked: eveningLockedSlots.contains(slot)
                    )
                    usedIDs.insert(garment.id)
                }
            }
        }
        if !boardState.days[dayIndex].eveningLinkedSlots.isEmpty {
            for slot in boardState.days[dayIndex].eveningLinkedSlots {
                if let dayID = boardState.days[dayIndex].garmentID(for: slot) {
                    boardState.days[dayIndex].setEveningGarment(dayID, for: slot, locked: true)
                }
            }
        }

        boardState.days[dayIndex].feedback = plan.feedback
        boardState.days[dayIndex].temperatureFeedback = plan.temperatureFeedback
        boardState.days[dayIndex].dayLookWearStatus = plan.dayLookWearStatus
        boardState.days[dayIndex].eveningLookWearStatus = plan.eveningLookWearStatus
    }

    /// Persist a day: debounced unless `immediate` (e.g. confirm worn/plan, or flush on background).
    private func persistDayPlan(_ dayIndex: Int, immediate: Bool = false) {
        guard dayIndex < boardState.days.count else { return }
        if immediate {
            persistDayPlanImmediate(dayIndex)
            dirtyDayIndices.remove(dayIndex)
            plannerSaveDebouncer.flush()
            return
        }
        dirtyDayIndices.insert(dayIndex)
        plannerSaveDebouncer.schedule {
            NotificationCenter.default.post(name: .plannerFlushDirtyPlans, object: nil)
        }
    }

    private func flushDirtyPlans() {
        for dayIndex in dirtyDayIndices {
            persistDayPlanImmediate(dayIndex)
        }
        dirtyDayIndices.removeAll()
        plannerSaveDebouncer.flush()
    }

    private func persistDayPlanImmediate(_ dayIndex: Int) {
        guard dayIndex < boardState.days.count else { return }
        let day = boardState.days[dayIndex]
        let plan = DayPlanService.shared.planFor(date: day.date, context: context)

        var assignments: [OutfitSlot: UUID?] = [:]
        var lockedSlots: Set<OutfitSlot> = []
        for slot in OutfitSlot.allCases {
            let id = day.garmentID(for: slot)
            assignments[slot] = id
            if day.isLocked(slot) {
                lockedSlots.insert(slot)
            }
        }

        plan.setSlotAssignments(assignments, lockedSlots: lockedSlots)
        plan.eveningEnabled = day.useEveningLook

        var eveningAssignments: [OutfitSlot: UUID?] = [:]
        var eveningLockedSlots: Set<OutfitSlot> = []
        for slot in OutfitSlot.allCases {
            eveningAssignments[slot] = day.eveningGarmentID(for: slot)
            if day.isEveningLocked(slot) {
                eveningLockedSlots.insert(slot)
            }
        }
        plan.setEveningSlotAssignments(eveningAssignments, lockedSlots: eveningLockedSlots)
        plan.setEveningLinkedSlots(day.eveningLinkedSlots)
        plan.eveningUsesDayBottom = day.eveningLinkedSlots.contains(.bottom)
        if let feedback = day.feedback {
            plan.setFeedback(feedback)
        }
        if let temperatureFeedback = day.temperatureFeedback {
            plan.setTemperatureFeedback(temperatureFeedback)
        }
        // Per-slot wear status (optional). Writing evening must not touch wasWornConfirmed.
        plan.dayLookWearStatus = day.dayLookWearStatus
        plan.eveningLookWearStatus = day.eveningLookWearStatus
        try? context.save()

        if isWidgetDay(day.date) {
            saveWidgetSnapshot()
        }
    }

    /// The widget shows today and tomorrow (day + evening looks).
    private func isWidgetDay(_ date: Date) -> Bool {
        let calendar = Calendar.current
        return calendar.isDateInToday(date) || calendar.isDateInTomorrow(date)
    }

    private func saveWidgetSnapshot() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        var reasons: [Date: String] = [:]
        var alternatives: [Date: [[OutfitSlot: UUID]]] = [:]
        for index in boardState.days.indices where isWidgetDay(boardState.days[index].date) {
            let day = calendar.startOfDay(for: boardState.days[index].date)
            if let reason = lookReasons(for: index).first {
                reasons[day] = reasonText(reason)
            }
            alternatives[day] = widgetAlternatives(for: index)
        }
        WidgetSnapshotService.saveSnapshot(
            plans: DayPlanService.shared.plans(from: today, to: tomorrow, context: context),
            garments: allGarments,
            forecasts: weather.forecasts,
            locationName: weather.locationName,
            dayReasons: reasons,
            dayAlternatives: alternatives
        )
    }

    /// Up to two other day looks for the widget's ↻, ranked by the same model as the board
    /// and keeping locked items. Memoized: only recomputed when the look or forecast changes.
    private func widgetAlternatives(for dayIndex: Int) -> [[OutfitSlot: UUID]] {
        guard dayIndex < boardState.days.count else { return [] }
        let day = boardState.days[dayIndex]
        let current: [OutfitSlot: UUID] = OutfitSlot.allCases.reduce(into: [:]) { result, slot in
            if let id = day.garmentID(for: slot) { result[slot] = id }
        }
        guard !current.isEmpty, day.dayLookWearStatus != .worn else { return [] }

        let key = [
            String(day.date.timeIntervalSince1970),
            OutfitSlot.allCases.map { current[$0]?.uuidString ?? "-" }.joined(separator: ","),
            OutfitSlot.allCases.filter { day.isLocked($0) }.map(\.rawValue).joined(separator: ","),
            forecastKey(for: day.forecast),
            availableGarmentsSignature
        ].joined(separator: "#")
        if let cached = widgetAlternativesMemo[key] { return cached }

        let locked: [OutfitSlot: UUID] = current.filter { day.isLocked($0.key) }
        let crossDay = crossDayExclusions(excludingDay: dayIndex)
        let ctx = recoContext(for: dayIndex)
        let pool = recommendedPool(referenceDate: day.date, ctx: ctx)
            .filter { generationAllows($0, dayIndex: dayIndex, lookTime: .day) }
        let ranked = AIRecommender.shared.rankLooks(
            from: pool,
            ctx: ctx,
            modelContext: context,
            excludedIDs: crossDay.hard.union(locked.values),
            penalizedIDs: crossDay.soft,
            limit: 6,
            selection: lookSelection(for: dayIndex, ctx: ctx, allowsCuriosity: false)
        )

        var seen: Set<Set<UUID>> = [Set(current.values)]
        var result: [[OutfitSlot: UUID]] = []
        for look in ranked {
            var assignment = locked
            for garment in look.garments {
                guard !assignment.values.contains(garment.id),
                      let slot = OutfitSlot.allocationSlot(for: garment, assignments: assignment),
                      assignment[slot] == nil,
                      conflictingSlots(for: slot, assignments: assignment).isEmpty else { continue }
                assignment[slot] = garment.id
            }
            let ids = Set(assignment.values)
            guard !seen.contains(ids) else { continue }
            seen.insert(ids)
            result.append(assignment)
            if result.count == 2 { break }
        }
        if widgetAlternativesMemo.count > 8 { widgetAlternativesMemo.removeAll() }
        widgetAlternativesMemo[key] = result
        return result
    }

    /// Reactions given in the widget (😍🥶🥵), applied with the planner's own learning.
    private func applyWidgetFeedback() {
        for command in WidgetCommandService.takePlannerFeedback() {
            guard let date = DateFormatter.widgetDate.date(from: command.date),
                  let index = boardState.days.firstIndex(where: { Calendar.current.isDate($0.date, inSameDayAs: date) })
            else {
                WidgetCommandService.keepUnattributedFeedback(command)
                continue
            }
            let lookTime: LookTime = command.lookKind == WidgetLook.kindEvening ? .evening : .day
            let current = assignmentIDs(dayIndex: index, lookTime: lookTime)
            guard let raw = command.slots else {
                WidgetCommandService.keepUnattributedFeedback(command)
                continue
            }
            let selected = raw.compactMapValues(UUID.init(uuidString:))
            let currentRaw = Dictionary(uniqueKeysWithValues: current.map { ($0.key.rawValue, $0.value) })
            guard !selected.isEmpty, selected.count == raw.count, selected == currentRaw else {
                WidgetCommandService.keepUnattributedFeedback(command)
                continue
            }
            // Widget reactions are actions, not evidence of an app viewport display.
            if lookTime == .day {
                switch command.value {
                case WidgetCommand.feedbackLoved:
                    submitFeedback(for: index, rating: .loved, recordsInteraction: false)
                case WidgetCommand.feedbackTooCold:
                    submitTemperatureFeedback(for: index, feedback: .tooCold, recordsInteraction: false)
                case WidgetCommand.feedbackTooWarm:
                    submitTemperatureFeedback(for: index, feedback: .tooWarm, recordsInteraction: false)
                default: break
                }
            } else {
                switch command.value {
                case WidgetCommand.feedbackLoved:
                    recordDecision(.loved, dayIndex: index, lookTime: .evening, source: .widget)
                    if learnFromPlannerFeedback(dayIndex: index, kind: .loved, reward: 0.92,
                                                lookTime: .evening, recordsInteraction: false) {
                        for id in selected.values {
                            if let garment = garmentsByID[id] { garment.loveScore = min(100, garment.loveScore + 8) }
                        }
                        try? context.save()
                    }
                case WidgetCommand.feedbackTooCold, WidgetCommand.feedbackTooWarm:
                    let kind: RecommendationFeedbackKind = command.value == WidgetCommand.feedbackTooCold ? .tooCold : .tooWarm
                    recordDecision(kind == .tooCold ? .tooCold : .tooWarm, dayIndex: index, lookTime: .evening, source: .widget)
                    applyDirectionalFeedback(dayIndex: index, kind: kind, lookTime: .evening, recordsInteraction: false)
                default: break
                }
                refreshAffinityCaches()
            }
        }
    }

    private func persistPlans(for indices: [Int], immediate: Bool = false) {
        for index in indices {
            persistDayPlan(index, immediate: immediate)
        }
    }

    private func persistAllPlans() {
        persistPlans(for: Array(0..<boardState.days.count))
    }
    
    private func submitFeedback(for dayIndex: Int, rating: OutfitFeedbackRating, recordsInteraction: Bool = true) {
        guard dayIndex < boardState.days.count else { return }
        let previousRating = boardState.days[dayIndex].feedback
        guard previousRating != rating else { return }
        DS.haptic(0.5)
        let source: LookDecision.Source = recordsInteraction ? .planner : .widget
        if rating == .loved {
            recordDecision(.loved, dayIndex: dayIndex, lookTime: .day, source: source)
        } else if rating == .rejected {
            recordDecision(.disliked, dayIndex: dayIndex, lookTime: .day, source: source)
        }
        boardState.days[dayIndex].feedback = rating
        
        // Update garment love scores
        let garmentIDs = boardState.days[dayIndex].assignedGarmentIDs
        for garment in allGarments where garmentIDs.contains(garment.id) {
            let delta = loveScoreAdjustment(for: rating) - loveScoreAdjustment(for: previousRating)
            garment.loveScore = max(0, min(100, garment.loveScore + delta))
        }

        let reward: Double
        switch rating {
        case .loved: reward = 0.92
        case .worn: reward = 0.75
        case .rejected: reward = 0.18
        case .neutral: reward = 0.5
        }
        let kind: RecommendationFeedbackKind
        switch rating {
        case .loved: kind = .loved
        case .rejected: kind = .notMyStyle
        case .worn: kind = .worn
        case .neutral: kind = .justRight
        }
        learnFromPlannerFeedback(dayIndex: dayIndex, kind: kind, reward: reward, recordsInteraction: recordsInteraction)
        persistDayPlan(dayIndex, immediate: true)
        try? context.save()

        if rating == .rejected {
            banCurrentOutfitCombination(dayIndex: dayIndex)
            refreshAffinityCaches()
            refreshDay(dayIndex)
        } else if rating == .loved || rating == .worn {
            refreshAffinityCaches()
        }
    }

    private func banCurrentOutfitCombination(dayIndex: Int) {
        guard dayIndex < boardState.days.count else { return }
        let selected = boardState.days[dayIndex].assignedGarmentIDs.compactMap { id in
            allGarments.first { $0.id == id }
        }
        guard selected.count >= 2 else { return }
        let key = outfitKey(for: selected)
        let existing = dismissedOutfits.contains { $0.key == key }
        guard !existing else { return }
        context.insert(DismissedOutfit(key: key))
        try? context.save()
    }

    private func submitTemperatureFeedback(for dayIndex: Int, feedback: TemperatureFeedback, recordsInteraction: Bool = true) {
        guard dayIndex < boardState.days.count else { return }
        guard boardState.days[dayIndex].temperatureFeedback != feedback else { return }
        DS.haptic(0.4)
        boardState.days[dayIndex].temperatureFeedback = feedback

        let source: LookDecision.Source = recordsInteraction ? .planner : .widget
        let kind: RecommendationFeedbackKind
        switch feedback {
        case .tooWarm:
            kind = .tooWarm
            recordDecision(.tooWarm, dayIndex: dayIndex, lookTime: .day, source: source)
        case .tooCold:
            kind = .tooCold
            recordDecision(.tooCold, dayIndex: dayIndex, lookTime: .day, source: source)
        case .justRight:
            recordDecision(.justRight, dayIndex: dayIndex, lookTime: .day, source: source)
            learnFromPlannerFeedback(dayIndex: dayIndex, kind: .justRight, reward: 0.7, recordsInteraction: recordsInteraction)
            persistDayPlan(dayIndex, immediate: true)
            return
        }
        applyDirectionalFeedback(dayIndex: dayIndex, kind: kind, recordsInteraction: recordsInteraction)
        persistDayPlan(dayIndex, immediate: true)
    }

    private func submitFormalityFeedback(for dayIndex: Int, direction: Int) {
        guard dayIndex < boardState.days.count else { return }
        let kind: RecommendationFeedbackKind = direction < 0 ? .tooFormal : .tooCasual
        guard recordLearningEvent(
            dayIndex: dayIndex,
            kind: kind
        ) else { return }
        recordDecision(direction < 0 ? .tooFormal : .tooCasual, dayIndex: dayIndex, lookTime: .day)
        DS.haptic(0.4)
        let current = boardState.days[dayIndex].overrides.desiredFormality ?? preferredFormality
        boardState.days[dayIndex].overrides.desiredFormality = min(max(current + direction, 1), 5)
        boardState.days[dayIndex].feedback = .rejected
        AIRecommender.shared.applyDirectionalFeedback(
            kind,
            ctx: recoContext(for: dayIndex),
            modelContext: context
        )
        persistDayPlan(dayIndex, immediate: true)
        refreshDay(dayIndex)
    }

    private func loveScoreAdjustment(for rating: OutfitFeedbackRating?) -> Int {
        switch rating {
        case .loved: return 8
        case .worn: return 3
        case .rejected: return -6
        case .neutral, nil: return 0
        }
    }

    @discardableResult
    private func learnFromPlannerFeedback(
        dayIndex: Int,
        kind: RecommendationFeedbackKind,
        reward: Double,
        lookTime: LookTime = .day,
        recordsInteraction: Bool = true
    ) -> Bool {
        guard dayIndex < boardState.days.count else { return false }
        let day = boardState.days[dayIndex]
        let ids = lookTime == .evening ? day.eveningAssignedGarmentIDs : day.assignedGarmentIDs
        let selected = ids.compactMap { id in
            allGarments.first { $0.id == id }
        }
        guard !selected.isEmpty else { return false }

        guard recordLearningEvent(
            dayIndex: dayIndex,
            kind: kind, lookTime: lookTime, recordsInteraction: recordsInteraction
        ) else { return false }

        let ctx = recoContext(for: dayIndex, isEvening: lookTime == .evening)
        AIRecommender.shared.learnLook(
            selected,
            reward: reward,
            profileID: ctx.profileID,
            modelContext: context,
            save: false
        )
        AIRecommender.shared.learn(
            from: selected,
            ctx: ctx,
            reward: reward,
            modelContext: context
        )
        return true
    }

    private func applyDirectionalFeedback(dayIndex: Int, kind: RecommendationFeedbackKind, lookTime: LookTime = .day, recordsInteraction: Bool = true) {
        guard dayIndex < boardState.days.count else { return }
        guard recordLearningEvent(
            dayIndex: dayIndex,
            kind: kind, lookTime: lookTime, recordsInteraction: recordsInteraction
        ) else { return }
        AIRecommender.shared.applyDirectionalFeedback(
            kind,
            ctx: recoContext(for: dayIndex, isEvening: lookTime == .evening),
            modelContext: context
        )
    }

    private func recordLearningEvent(
        dayIndex: Int,
        kind: RecommendationFeedbackKind,
        lookTime: LookTime = .day,
        recordsInteraction: Bool = true
    ) -> Bool {
        guard dayIndex < boardState.days.count else { return false }
        let day = boardState.days[dayIndex]
        let garmentIDs = lookTime == .evening ? day.eveningAssignedGarmentIDs : day.assignedGarmentIDs
        guard !garmentIDs.isEmpty else { return false }
        let plan = DayPlanService.shared.planFor(date: day.date, context: context)
        // Only this look was evaluated. Unseen day/evening alternatives are not rejections.

        return RecommendationEventStore.record(
            kind: kind,
            selectedGarmentIDs: garmentIDs,
            shownGarmentIDs: garmentIDs,
            dayPlanID: plan.id,
            context: recoContext(for: dayIndex, isEvening: lookTime == .evening),
            modelContext: context,
            exposureID: recordsInteraction ? exposureSnapshot(dayIndex: dayIndex, lookTime: lookTime).flatMap { ExposureLog.shared.interaction($0) } : nil
        )
    }
    
    private func markUnavailable(_ garment: Garment, target: SlotTarget? = nil) {
        DS.haptic(0.4)
        garment.markUnavailable()
        try? context.save()
        updateAvailableGarments()
        activeSheet = nil
        replaceUnavailableGarment(garment, target: target)
    }

    private func markUnavailable(_ garment: Garment, days: Int, target: SlotTarget? = nil) {
        DS.haptic(0.4)
        let until = Calendar.current.date(byAdding: .day, value: days, to: Date())
        garment.markUnavailable(until: until)
        try? context.save()
        updateAvailableGarments()
        activeSheet = nil
        replaceUnavailableGarment(garment, target: target)
    }

    private func replaceUnavailableGarment(_ garment: Garment, target: SlotTarget?) {
        guard let target, boardState.days.indices.contains(target.dayIndex) else { return }
        let index = target.dayIndex
        let slot = target.slot
        let day = boardState.days[index]
        let currentID = target.lookTime == .day ? day.garmentID(for: slot) : day.eveningGarmentID(for: slot)
        // Do not rewrite an already worn look or a historical day.
        guard currentID == garment.id, dayTiming(for: index) != .past,
              lookWearStatus(dayIndex: index, lookTime: target.lookTime) != .worn else { return }
        replaceSlot(dayIndex: index, slot: slot, lookTime: target.lookTime, replacingUnavailable: true)
        let updated = boardState.days[index]
        let newID = target.lookTime == .day ? updated.garmentID(for: slot) : updated.eveningGarmentID(for: slot)
        guard newID != currentID else { return } // Existing no-replacement alert explains why.
        if target.lookTime == .evening {
            // An evening-only replacement must not silently replace the day look.
            boardState.days[index].eveningLinkedSlots.remove(slot)
            boardState.days[index].eveningUsesDayBottom = boardState.days[index].eveningLinkedSlots.contains(.bottom)
        } else if isEveningLinked(dayIndex: index, slot: slot),
                  lookWearStatus(dayIndex: index, lookTime: .evening) != .worn {
            boardState.days[index].setEveningGarment(newID, for: slot, locked: day.isEveningLocked(slot))
        }
        persistDayPlan(index, immediate: true)
    }
    
    private func markAvailable(_ garment: Garment) {
        DS.haptic(0.4)
        garment.markAvailable()
        try? context.save()
        updateAvailableGarments()
        activeSheet = nil
    }
    
    private func replaceSingleItem(for garment: Garment) {
        guard let assignment = findAssignment(for: garment.id) else { return }
        openAddPicker(dayIndex: assignment.dayIndex, lookTime: .day, preferredSlot: assignment.slot)
        activeSheet = nil
    }

    private func markWornToday(_ garment: Garment) {
        DS.haptic(0.4)
        let date = Date()
        WearHistoryService.recordWorn(
            date: date,
            garmentIDs: [garment.id],
            source: .manual,
            context: context,
            incrementTimesWorn: true,
            loveScoreDelta: nil
        )
        activeSheet = nil
    }

    private func confirmWorn(dayIndex: Int) {
        guard dayIndex < boardState.days.count else { return }
        let date = boardState.days[dayIndex].date
        let garmentIDs = boardState.days[dayIndex].assignedGarmentIDs
        recordDecision(.worn, dayIndex: dayIndex, lookTime: .day)

        let plan = DayPlanService.shared.planFor(date: date, context: context)
        plan.applyDayLookWearStatus(.worn)
        boardState.days[dayIndex].dayLookWearStatus = .worn
        WearHistoryService.recordWorn(
            date: date,
            garmentIDs: garmentIDs,
            source: .planner,
            context: context,
            outfitID: nil,
            incrementTimesWorn: true,
            loveScoreDelta: 1
        )
        learnFromPlannerFeedback(dayIndex: dayIndex, kind: .worn, reward: 0.82)
        DS.haptic(0.4)
        // Saving also refreshes the widget for today / tomorrow.
        persistDayPlan(dayIndex, immediate: true)
    }

    private func confirmPlan(dayIndex: Int) {
        guard dayIndex < boardState.days.count else { return }
        persistDayPlan(dayIndex, immediate: true)
        DS.haptic(0.3)
    }

    private func isConfirmed(_ dayIndex: Int) -> Bool {
        guard dayIndex < boardState.days.count else { return false }
        let date = boardState.days[dayIndex].date
        let events = WearEventStore.events(on: date, context: context)
        if events.contains(where: { $0.source == .planner }) {
            return true
        }
        return dayPlans.first(where: { Calendar.current.isDate($0.date, inSameDayAs: date) })?.wasWornConfirmed == true
    }

    private func unconfirmDay(dayIndex: Int) {
        guard dayIndex < boardState.days.count else { return }
        let date = boardState.days[dayIndex].date
        let plan = DayPlanService.shared.planFor(date: date, context: context)
        recordDecision(.wearCleared, dayIndex: dayIndex, lookTime: .day)
        // Clear the status too, or the next save writes "worn" back (and the widget keeps it).
        plan.applyDayLookWearStatus(nil)
        boardState.days[dayIndex].dayLookWearStatus = nil
        try? context.save()
        WearEventStore.unmarkWorn(date: date, source: .planner, context: context)
        DS.haptic(0.3)

        if isWidgetDay(date) {
            saveWidgetSnapshot()
        }
    }

    private func garmentDetailsSection(for garment: Garment) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            garmentDetailRow(label: String(localized: "garment_detail_category"), value: garment.category.title)

            if let type = garment.itemType {
                garmentDetailRow(label: String(localized: "garment_detail_type"), value: type.title)
            }

            let colors = garment.safeColorTags.map { $0.title }.joined(separator: ", ")
            if !colors.isEmpty {
                garmentDetailRow(label: String(localized: "garment_detail_colors"), value: colors)
            }

            if let fit = garment.fitTag {
                garmentDetailRow(label: String(localized: "garment_detail_fit"), value: fit.title)
            }

            if let size = garment.sizeOption {
                garmentDetailRow(label: String(localized: "garment_detail_size"), value: size.title)
            }

            garmentDetailRow(
                label: String(localized: "garment_detail_warmth"),
                value: "\(garment.warmth)/5"
            )

            garmentDetailRow(
                label: String(localized: "garment_detail_formality"),
                value: "\(garment.formality)/5"
            )

            if let notes = garment.notes, !notes.isEmpty {
                garmentDetailRow(label: String(localized: "garment_detail_notes"), value: notes)
            }
        }
        .padding(DS.Spacing.sm)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
    }

    private func garmentDetailRow(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: DS.Spacing.xs) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            Text(value)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer()
        }
    }

    // MARK: - Slot Picker

    private struct PlannerAddPicker: View {
        let dayIndex: Int
        let availableSlots: [OutfitSlot]
        let initialSlot: OutfitSlot?
        let recommendedItemsForSlot: (OutfitSlot) -> [Garment]
        let allItemsForSlot: (OutfitSlot) -> [AvailabilityService.AvailabilityItem]
        let onSelect: (Garment, OutfitSlot, Bool) -> Void
        let onAddNewItem: (OutfitSlot) -> Void
        let onClose: () -> Void

        @State private var selectedSlot: OutfitSlot
        @State private var searchText = ""
        @State private var selectedSeasons: Set<SeasonSuitability> = []
        @State private var selectedColors: Set<ColorTag> = []
        @State private var pickerMode: PickerMode = .recommended
        @State private var pendingSelection: AvailabilityService.AvailabilityItem?
        @State private var showConfirm = false

        private enum PickerMode: String, CaseIterable {
            case recommended
            case all
        }

        init(
            dayIndex: Int,
            availableSlots: [OutfitSlot],
            initialSlot: OutfitSlot?,
            recommendedItemsForSlot: @escaping (OutfitSlot) -> [Garment],
            allItemsForSlot: @escaping (OutfitSlot) -> [AvailabilityService.AvailabilityItem],
            onSelect: @escaping (Garment, OutfitSlot, Bool) -> Void,
            onAddNewItem: @escaping (OutfitSlot) -> Void,
            onClose: @escaping () -> Void
        ) {
            self.dayIndex = dayIndex
            self.availableSlots = availableSlots
            self.initialSlot = initialSlot
            self.recommendedItemsForSlot = recommendedItemsForSlot
            self.allItemsForSlot = allItemsForSlot
            self.onSelect = onSelect
            self.onAddNewItem = onAddNewItem
            self.onClose = onClose
            let preferred = initialSlot.flatMap { slot in
                availableSlots.contains(slot) ? slot : nil
            }
            _selectedSlot = State(initialValue: preferred ?? availableSlots.first ?? .top)
        }

        private let columns = [GridItem(.adaptive(minimum: 90), spacing: DS.Spacing.sm)]

        private var filteredItems: [AvailabilityService.AvailabilityItem] {
            let baseItems: [AvailabilityService.AvailabilityItem]
            switch pickerMode {
            case .recommended:
                baseItems = recommendedItemsForSlot(selectedSlot).map {
                    AvailabilityService.AvailabilityItem(garment: $0, status: .available)
                }
            case .all:
                baseItems = allItemsForSlot(selectedSlot)
            }

            return baseItems.filter { item in
                let garment = item.garment
                if !searchText.isEmpty {
                    let text = searchText.lowercased()
                    let title = garment.displayTitle.lowercased()
                    let brand = garment.brand?.lowercased() ?? ""
                    if !title.contains(text) && !brand.contains(text) {
                        return false
                    }
                }

                if !selectedSeasons.isEmpty {
                    let seasons = garment.seasons
                    if !seasons.isEmpty && seasons.isDisjoint(with: selectedSeasons) { return false }
                }

                if !selectedColors.isEmpty {
                    let colors = Set(garment.safeColorTags)
                    if colors.isDisjoint(with: selectedColors) {
                        return false
                    }
                }

                return true
            }
        }

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    TextField(String(localized: "planner_search_placeholder"), text: $searchText)
                        .textFieldStyle(.roundedBorder)

                    if availableSlots.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: DS.Spacing.xs) {
                                ForEach(availableSlots, id: \.self) { slot in
                                    DSChip(slot.title, isSelected: selectedSlot == slot) {
                                        selectedSlot = slot
                                    }
                                }
                            }
                        }
                    }

                    Picker(String(localized: "planner_picker_mode_title"), selection: $pickerMode) {
                        Text(String(localized: "planner_picker_recommended")).tag(PickerMode.recommended)
                        Text(String(localized: "planner_picker_all")).tag(PickerMode.all)
                    }
                    .pickerStyle(.segmented)

                    filterSection

                    if filteredItems.isEmpty {
                        DSEmptyState(
                            icon: "tshirt",
                            title: String(localized: "planner_no_outfit"),
                            message: String(localized: "planner_add_more_items")
                        )
                    } else {
                        LazyVGrid(columns: columns, spacing: DS.Spacing.sm) {
                            ForEach(filteredItems) { item in
                                Button {
                                    handleSelection(item)
                                } label: {
                                    pickerItemCard(item)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(DS.Spacing.md)
            }
            .navigationTitle(String(localized: "planner_add_item_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "action_close")) {
                        onClose()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        onAddNewItem(selectedSlot)
                    } label: {
                        Image(systemName: "plus")
                            .foregroundStyle(.blue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                    }
                    .accessibilityLabel(String(localized: "planner_add_new_item"))
                }
            }
            .confirmationDialog(
                String(localized: "planner_confirm_use_anyway_title"),
                isPresented: $showConfirm,
                titleVisibility: .visible
            ) {
                Button(String(localized: "planner_confirm_use_anyway_action")) {
                    if let pendingSelection {
                        onSelect(pendingSelection.garment, selectedSlot, true)
                        self.pendingSelection = nil
                    }
                }
                Button(String(localized: "action_cancel"), role: .cancel) {
                    pendingSelection = nil
                }
            } message: {
                Text(String(localized: "planner_confirm_use_anyway_message"))
            }
        }

        private var filterSection: some View {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(String(localized: "planner_filter_season"))
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Spacing.xs) {
                        ForEach(SeasonSuitability.concrete, id: \.self) { season in
                            DSChip(season.shortTitle, isSelected: selectedSeasons.contains(season)) {
                                if selectedSeasons.contains(season) {
                                    selectedSeasons.remove(season)
                                } else {
                                    selectedSeasons.insert(season)
                                }
                            }
                        }
                    }
                }

                Text(String(localized: "planner_filter_color"))
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Spacing.xs) {
                        ForEach(ColorTag.allCases) { color in
                            DSChip(color.title, isSelected: selectedColors.contains(color)) {
                                if selectedColors.contains(color) {
                                    selectedColors.remove(color)
                                } else {
                                    selectedColors.insert(color)
                                }
                            }
                        }
                    }
                }
            }
        }

        private func handleSelection(_ item: AvailabilityService.AvailabilityItem) {
            let isRecommended = AvailabilityService.isRecommendedEligible(item.status)
            if pickerMode == .all && !isRecommended {
                pendingSelection = item
                showConfirm = true
                return
            }
            onSelect(item.garment, selectedSlot, false)
        }

        @ViewBuilder
        private func pickerItemCard(_ item: AvailabilityService.AvailabilityItem) -> some View {
            let garment = item.garment
            let isDimmed = pickerMode == .all && !AvailabilityService.isRecommendedEligible(item.status)

            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    DSGarmentThumbnail(garment, size: .medium)
                        .opacity(isDimmed ? 0.6 : 1.0)

                    if let badge = badgeText(for: item.status), pickerMode == .all {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .foregroundStyle(.secondary)
                            .liquidGlassPill()
                            .padding(4)
                    }
                }

                Text(garment.displayTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isDimmed ? .secondary : .primary)
                    .lineLimit(1)

                if let warning = warningText(for: item.status), pickerMode == .all {
                    Text(warning)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(DS.Spacing.xs)
            .liquidGlassSurface(cornerRadius: DS.Radius.sm)
        }

        private func badgeText(for status: AvailabilityStatus) -> String? {
            switch status {
            case .available:
                return nil
            case .worn:
                return String(localized: "planner_badge_worn")
            case .unavailable:
                return String(localized: "planner_badge_unavailable")
            case .cooldown:
                return String(localized: "planner_badge_cooldown")
            }
        }

        private func warningText(for status: AvailabilityStatus) -> String? {
            switch status {
            case .available:
                return nil
            case .worn:
                return String(localized: "planner_warning_worn")
            case .unavailable:
                return String(localized: "planner_warning_unavailable")
            case .cooldown(let daysRemaining):
                return String(
                    format: NSLocalizedString("planner_warning_cooldown_format", comment: ""),
                    daysRemaining
                )
            }
        }
    }
    
    // MARK: - Helpers

    private var greetingTitle: String {
        let hour = Calendar.current.component(.hour, from: currentDate)
        switch hour {
        case 5..<12:
            return String(localized: "greeting_morning")
        case 12..<18:
            return String(localized: "greeting_afternoon")
        default:
            return String(localized: "greeting_evening")
        }
    }

    private var greetingLine: String {
        let name = activeProfile?.displayName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty {
            return greetingTitle
        }
        return "\(greetingTitle), \(name)"
    }

    private var headerLine: String {
        let location = weather.locationName?.isEmpty == false ? weather.locationName! : String(localized: "location_unavailable")
        if let today = weather.forecasts.first {
            return "\(greetingLine) · \(location) · \(Int(today.lowTempC))°–\(Int(today.highTempC))°"
        }
        return "\(greetingLine) · \(location)"
    }

    private func lastWornText(for garment: Garment) -> String {
        if let date = garment.lastWorn {
            let days = max(0, Calendar.current.dateComponents([.day], from: date, to: currentDate).day ?? 0)
            let daysText = String(format: NSLocalizedString("planner_days_ago_format", comment: ""), days)
            return String(format: NSLocalizedString("planner_last_worn_format", comment: ""), daysText)
        }
        return String(localized: "planner_never_worn")
    }

    private func forecastSignature(_ forecasts: [DayForecast]) -> String {
        forecasts.prefix(3).map { forecast in
            "\(forecast.date.timeIntervalSince1970)-\(forecast.temperatureC)-\(forecast.highTempC)-\(forecast.lowTempC)-\(forecast.rainProbability)-\(forecast.condition.rawValue)"
        }.joined(separator: "|")
    }

    private func updateTargeted(_ isTargeted: Bool, dayIndex: Int, slot: OutfitSlot, lookTime: LookTime) {
        let target = SlotTarget(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
        let isValid = isValidDropTarget(slot: slot, lookTime: lookTime)

        if isTargeted && isValid {
            if targetedSlot != target {
                targetedSlot = target
            }
        } else if targetedSlot == target {
            targetedSlot = nil
        }
    }

    private func isValidDropTarget(slot: OutfitSlot, lookTime: LookTime) -> Bool {
        guard let dragged = boardState.draggedItem else { return false }
        return dragged.sourceSlot == slot
    }

    private func isTargetHighlighted(dayIndex: Int, slot: OutfitSlot, lookTime: LookTime) -> Bool {
        targetedSlot == SlotTarget(dayIndex: dayIndex, slot: slot, lookTime: lookTime)
    }

    private func targetHighlightColor(dayIndex: Int, slot: OutfitSlot, lookTime: LookTime) -> Color {
        isTargetHighlighted(dayIndex: dayIndex, slot: slot, lookTime: lookTime) ? Color.accentColor.opacity(0.35) : .clear
    }

    private func targetHighlightLineWidth(dayIndex: Int, slot: OutfitSlot, lookTime: LookTime) -> CGFloat {
        isTargetHighlighted(dayIndex: dayIndex, slot: slot, lookTime: lookTime) ? 2 : 0
    }

    private func clearDragState() {
        boardState.draggedItem = nil
        targetedSlot = nil
    }
    
    private func dayName(for index: Int) -> String {
        switch index {
        case 0: return String(localized: "day_today")
        case 1: return String(localized: "day_tomorrow")
        default:
            let date = Calendar.current.date(byAdding: .day, value: index, to: currentDate) ?? currentDate
            return Self.dayNameFormatter.string(from: date)
        }
    }
    
    private func formattedDate(_ date: Date) -> String {
        Self.shortDateFormatter.string(from: date)
    }

    private func updateAvailableGarments() {
        let filtered = allGarments
        availableGarmentsCache = filtered
        garmentsByID = Dictionary(filtered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        availableGarmentsSignature = filtered.map {
            "\($0.id.uuidString)-\($0.isWorn ? 1 : 0)-\($0.isCurrentlyUnavailable ? 1 : 0)"
        }.sorted().joined(separator: "|")
    }

    /// O(1) garment lookup for hot render paths; falls back to a linear scan
    /// before the cache is first populated.
    private func garment(for id: UUID) -> Garment? {
        if let cached = garmentsByID[id] { return cached }
        return allGarments.first { $0.id == id }
    }

    private func refreshCurrentDate() {
        currentDate = Date()
    }

    private func forecastKey(for forecast: DayForecast?) -> String {
        guard let forecast else { return "" }
        return [
            String(forecast.date.timeIntervalSince1970),
            String(forecast.temperatureC),
            String(forecast.highTempC),
            String(forecast.lowTempC),
            String(forecast.rainProbability),
            forecast.condition.rawValue
        ].joined(separator: "|")
    }

    private func assignedGarmentSignature(for dayIndex: Int) -> String {
        guard dayIndex < boardState.days.count else { return "" }
        let day = boardState.days[dayIndex]
        var parts: [String] = []
        let slots = OutfitSlot.allCases

        for slot in slots {
            let id = day.garmentID(for: slot)
            let signature = garmentSignature(id: id)
            parts.append("d:\(slot.rawValue):\(signature)")
        }
        for slot in slots {
            let id = day.eveningGarmentID(for: slot)
            let signature = garmentSignature(id: id)
            parts.append("e:\(slot.rawValue):\(signature)")
        }
        return parts.joined(separator: "|")
    }

    private func garmentSignature(id: UUID?) -> String {
        guard let id else { return "nil" }
        if let garment = garment(for: id) {
            return [
                garment.id.uuidString,
                garment.category.rawValue,
                garment.itemType?.rawValue ?? "",
                garment.imagePath ?? "",
                garment.thumbnailPath ?? "",
                garment.isCurrentlyUnavailable ? "1" : "0"
            ].joined(separator: ":")
        }
        return id.uuidString
    }
    
    private func weatherIconColor(for condition: WeatherCondition) -> Color {
        switch condition {
        case .sunny: return .orange
        case .partlyCloudy: return .yellow
        case .cloudy: return .gray
        case .rain, .storm: return .blue
        case .snow: return .cyan
        }
    }
}

private struct DayLineLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: DS.Spacing.xxs) {
            configuration.icon
            configuration.title
        }
    }
}

private struct DayCardSignature: Equatable {
    let dayIndex: Int
    let state: PlannerDayState
    /// Resolve legacy day status too; wear history alone must not collapse a replacement.
    let dayWearStatus: LookWearStatus?
    let isDayLookCollapsed: Bool
    let dynamicTypeSize: DynamicTypeSize
    let isExpanded: Bool
    let isSelected: Bool
    let welcomeLine: String?
    let isConfirmed: Bool
    let forecastKey: String
    let assignedSignature: String
    let availableSignature: String
    /// AI explanation currently shown — the memoized card must re-render when
    /// the async generation lands.
    let aiExplanation: String?
    let reasons: [LookReasonBuilder.Reason]
    let showsGestureHint: Bool
    let eventLine: String?
    /// Workout / work-clothes reminder text plus the suggested items.
    let reminderLine: String?
    /// Destination forecast used for this card ("Jerusalem|8|14"), if any.
    let placeWeather: String?
    /// "Cool evening, take a jacket?" tip ("evening|17|<jacket id>"), if any.
    let layerTip: String?
    /// Includes dismissal/wear visibility so the memoized card removes advice immediately.
    let changeSuggestion: OutfitChangeSuggestion?
    /// The question shown on this card ("short with a jacket?" / "what is this event?").
    let question: String?
    /// Saving a look photo must retire its capture prompt even if the outfit is unchanged.
    let capturePrompts: String
    /// Open quick-swap strip on this card ("slot-lookTime"), if any.
    let quickSwap: String?
    /// A look on this card is mid-action, so the row renders dimmed and disabled.
    let isBusy: Bool
}

private struct DayCardContainer<Content: View>: View, Equatable {
    let signature: DayCardSignature
    let content: () -> Content

    init(signature: DayCardSignature, @ViewBuilder content: @escaping () -> Content) {
        self.signature = signature
        self.content = content
    }

    static func == (lhs: DayCardContainer<Content>, rhs: DayCardContainer<Content>) -> Bool {
        lhs.signature == rhs.signature
    }

    var body: some View {
        content()
    }
}

/// A concrete, deferred boundary between the card's large view-builder sections.
/// The device crash exhausted the stack in Swift's recursive generic metadata
/// decoding when every section was part of one eagerly constructed content type.
/// Erase each section inside its body; erasing only the completed card is too late.
/// Group keeps the existing rows/spacing, and garment lists retain their own IDs.
private struct DayCardSection: View {
    let content: () -> AnyView

    var body: some View {
        content()
    }
}

private struct SoftPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(DS.Animation.interactive, value: configuration.isPressed)
    }
}
