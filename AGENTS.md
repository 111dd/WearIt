# WearIt: shared notes for AI assistants

This file is the single source of truth shared by every AI tool working on WearIt
(Claude Code, Cursor, Codex, Copilot, etc.). Read it first, then skim the newest entries
in `docs/LEARNINGS.md` that touch the files you are about to change. When you finish
a piece of work, add a line to the **Progress log**, update **Next steps**, and append a
short entry to `docs/LEARNINGS.md` (format at the bottom of this file).
`.cursor/rules/` just points here. `CLAUDE.md` imports this file and adds a short rule
summary; `ARCHITECTURE.md` is the system overview. Edit shared rules here first and keep
those two in step.

## Hard constraints

- **Never run a build or the simulator.** The owner runs Xcode. Do not use `xcodebuild`,
  `simctl`, or launch the app.
- **Local agents (working directly on Dor's Mac files): never commit or push unless asked.**
  Cloud agents working on their own branch may commit and push that branch freely; merging into
  `main` still waits for Dor ("תעלה לגיט").
- **Never commit secrets.** `Config/Secrets.xcconfig` is gitignored. Edit
  `Config/Secrets.example.xcconfig` only.
- Prefer the smallest change that matches existing patterns. No drive-by refactors.

## Owner preferences

- The owner is Dor (GitHub `111dd`). Conversations are often in Hebrew; code,
  comments and commit messages are in English.
- The app works and is used daily. Do **not** run the test suite or "verify" things
  by default; build/test only when the owner asks.
- Develop together with the owner: propose, then implement what they choose.
- Keep changes focused. Big refactors only when asked.
- Git flow: one branch + one PR per change. When Dor says "תעלה לגיט", commit, push, open the PR
  and merge it into `main`; Dor then only pulls `main` in Xcode. Don't ask Dor to switch branches.
  Undo a merged change with a revert PR (never rewrite `main`). Old branches that are 0 commits ahead
  of `main` are safe to delete (the session proxy can't delete branches; Dor uses GitHub's trash icon).

## What the app is

WearIt is an iOS app (SwiftUI + SwiftData, synced through CloudKit) that plans what to
wear. The user photographs their wardrobe, and the app suggests daily outfits based on
the weather forecast, calendar events, wear history and learned taste, and lets them
plan a week ahead, log what they actually wore, and give feedback that trains the
recommender. UI languages: English and Hebrew (RTL).

Tabs (`WearIt/RootView.swift`):
1. **Outfits** (`OutfitPlannerView`): multi-day planner, day + optional evening look,
   slots, locking, drag and drop, replace/confirm/not worn, AI look explanations.
   Profile and Stats open from its toolbar; Settings opens from Profile.
2. **Calendar** (`CalendarLookView` + `UI/Calendar/*`): opens on a month where every day shows its look
   (`CalendarLookThumbnail`; solid = worn, faded = planned), a tapped day folds it into the week strip,
   `DayJournalCard` (the day's events plus the look, if one was planned), `DayLookEditorSheet`.
   A flight, or two-plus days at a far pin, opens `TripPackingView` (looks per day, underwear/socks
   counts, swimwear or a coat from the destination forecast). Manual trips live in UserDefaults.
3. **Wardrobe** (`WardrobeView` + `UI/Wardrobe/*`): opens on rails, one per kind of clothing (`WardrobeShelf`; a grid is
   in the options menu and is used for search results), one row of filter chips. The user sets the order of the kinds (`WardrobeArrangeSheet`, or a long press on a
   rail's title; `wardrobe.shelfOrder`); the title opens `WardrobeShelfPage`, everything of that kind with chips per type. A tap opens the item's page (`GarmentDetailView`:
   photos, times worn, cost per wear, looks it was worn in, "Build a look around it"); `EditGarmentView` opens from there.
   Every item has the same tile (`WardrobeTile`): `WardrobePhoto` lays a cutout on it, with its shadow baked in, or fills it with a photo framed around the garment.
4. **Shopping** (`ShopPicksView`): personal picks by default, optional general catalog browsing and temporary filters; shopping preferences also open from Profile/Settings. The user picks large photos, a grid or a list (`ShopLayout`); a swipe on a card moves between the photos (`ShopCardPhotos`).
5. **Add** (`AddGarmentView`): photo → crop/cutout → details; barcode / QR / product
   URL / clothing-label scan to auto-fill fields.

Also: a home-screen widget (`WearItWidget/`: small / medium / large) showing today's, tonight's and
tomorrow's look with ✓ / ✕, ↻ another look, tabs and a "how was it?" reaction (files: `WearItWidget/WearItWidget.swift`
views + timeline, `AppIntent.swift` button intents, `WidgetShared.swift` shared types; app side
`Services/WidgetSnapshotStore.swift` writes the snapshot + thumbs, `Services/WidgetCommandService.swift` applies taps,
the planner's `saveWidgetSnapshot` / `widgetAlternatives` feed it), App Shortcuts (`WearItAppIntents.swift`), local notifications.

## Tech facts

- Two schemes: "WearIt" (Debug/Release, paid team, all capabilities) and "WearIt Free" (`FreeDev`, a free Personal Team, separate local-only app). Gate any new Apple service that needs an entitlement on `AppCapabilities`.

- Appearance follows the device light/dark setting, including live changes. Never derive preferredColorScheme from a wallpaper. The window stays solid black behind the backdrop (`ClearHostView`): never clear it, touches between the cards depend on it. AppBackdropPreset.system is the unset default; colors(for:) supplies paired palettes, DS.Surface.canvas/content supply semantic grouped surfaces, and custom photos receive an adaptive veil. Legacy customImageIsDark metadata is not an appearance preference.

- Deployment target iOS 18.5, Swift 5 mode. FoundationModels (on-device LLM) code
  is gated with `#if canImport(FoundationModels)` + `@available(iOS 26, *)`.
- Bundle id `com.dordavid.WearIt`; CloudKit container `iCloud.com.dordavid.WearIt`;
  app group `group.com.dordavid.WearIt` (widget snapshot + commands via shared defaults).
- Store: `Application Support/WearIt.store`, schema listed in
  `Services/AppBootstrapper.swift`. Launch: `WearItApp` → `AppBootstrapper` (container)
  → `BootstrapView` (seed, migrations, weather, deferred work) → `RootView`.
- Secrets: `Config/Secrets.xcconfig` (git-ignored, copy from `Secrets.example.xcconfig`).
  Only `BARCODE_LOOKUP_API_KEY` today; the app degrades gracefully without it.
  Xcode Cloud creates the file in `ci_scripts/ci_post_clone.sh` (key from a `BARCODE_LOOKUP_API_KEY`
  secret environment variable in the workflow, else empty).
  API keys come from build settings (`$(BARCODE_LOOKUP_API_KEY)`), never hardcoded.
- Calendar: `CalendarEventUnderstanding.classify` (pure, tested) → `CalendarContextService.build`
  → `DayCalendarContext` with separate day / evening occasions. Use `occasion(isEvening:workDressCode:)`
  and `formalityBump(isEvening:workDressCode:)`, never the headline `occasionKind`, for a look.
  A tagged place ≥ 40 km from home (`EventLocationDressing`) replaces that look's forecast
  (`EventLocationForecastService`: WeatherKit, else Open-Meteo — never mock).
- Weather: `ForecastService` (WeatherKit, else Open-Meteo, else unavailable; never invented) plus `WeatherService`
  (Open-Meteo, next hours), shared state in `WeatherCenter`. Without a forecast, planning assumes
  `SeasonalTemperature`; never display it.
- Look photos are `LookPost`s (profile grid, calendar day photos), created only through `LookPostStore`; the local file is a cache of the synced `photoData`. `DailyLook.photoPaths` is legacy.
- Images are files under `Documents/WearItImages` (`ImageStore`: disk + downsample +
  cache), synced separately by `CloudKitImageSyncService`. `Garment.imageData` is legacy.
- Privacy policy: in-app `PrivacyPolicyView` from `privacy_*` strings; the public copy is `docs/privacy-policy.html`
  (GitHub Pages from `main` /docs, `https://111dd.github.io/WearIt/privacy-policy.html`). After editing a `privacy_*`
  string run `python3 scripts/make_privacy_page.py`.
- No CI (the one GitHub Action, `.github/workflows/catalog.yml`, is the nightly shop catalog, not a build), no third-party packages (Mantis cropper has a stub fallback).
- Shop catalog (`plans/shopping-israel.md` in the project): `scripts/catalog/build_catalog.py` (stdlib Python) reads each
  store in `scripts/catalog/stores.json` (per country, IL first: Terminal X, Castro, Renuar, Factory 54, Story) through robots.txt → sitemaps → JSON-LD
  Product/ProductGroup + Open Graph, or `/products.json` for Shopify (Renuar, Factory 54, Story: whole store each night;
  `genderCollections` and `excludeProductTypePattern` per store). Zara and Pull&Bear answer 403 to GitHub's servers, even for
  robots.txt. Check a new store first with `scripts/catalog/probe_stores.py` from GitHub Actions (Claude's container can't reach shops). It stores raw fields only; the app maps them through
  `ProductPageMetadataService.makeProduct` / `ProductFieldMapper`. New pages are fetched likely-clothing-first and
  newest-first (sitemap title + lastmod); pages the app would discard (children's, non-wearable, sold out, not a
  product) are remembered in `il/state.json` until a retry date. Stores run side by side, each with a page and time
  budget. Published nightly to the `catalog-data` branch under
  `https://raw.githubusercontent.com/111dd/WearIt/catalog-data/il/`: `index.json` (version 2) lists
  `shards/<store>-<men|women|other>-<n>.json` with a content hash each; `catalog.json` (version 1, newest 8,000 items)
  stays for app versions that predate the index; `report.json` has the run's counts.
  In the app: `ShopCatalogService` (index with ETag, only changed files downloaded, decoded one file at a time, cache
  in Caches, falls back to `catalog.json` while no index is published) →
  `PurchaseScorer` (taste + looks with the user's most-worn pieces via `AIRecommender.lookScore` + gap fit + size
  filter − "already have plenty", plus actual weather, saved upcoming looks, accessories and optional next-season deals;
  `ShopPreferenceModel` and attribute signals learn from save/open/not for me/bought in
  `ShopFeedbackStore`, UserDefaults only) → `Views/ShopPicksView` (full list) and `ShopPicksSection` (Stats), also
  linked from the planner's gap card. Products are scored as transient `Garment`s that are never inserted.

## Architecture facts

- **One "me" per iCloud account**: always get the profile through `CurrentUser` (exact Apple ID match, else the
  main profile: signed-in first, then oldest). Signing in adopts it (`CurrentUser.adopt`), signing out keeps it,
  and `CurrentUser.mergeDuplicateProfiles` folds duplicates at launch. Never create a `UserProfile` elsewhere.
- "Delete all my data" (`AccountDataService.deleteStoredData`) must delete and reset the gate in one main-actor turn;
  a new `@Model` type has to be added there and to the export.
- No sample wardrobe is seeded. New installs see `OnboardingView` (gate in `AppGateView`); launch work that would
  prompt for permissions waits for `OnboardingState.isCompleted`.
- Outfit identity lives on `DayPlan` **slots** (`slotAssignments` / `eveningSlotAssignments`),
  not only flat garment ID arrays. Calendar and planner must write the same way.
- Wear status is unified via `DayPlan.applyDayLookWearStatus` / `resolvedDayLookWearStatus`.
- One-piece clothing: `ItemType.dress`/`.jumpsuit` retain stored `Category.top`; use `OutfitSlot.onePiece` (not top + bottom) for new assignments. Category order is unchanged for FeatureSpace. `OutfitSlot.accepts`, `from(garment:)` and `allocationSlot` enforce compatibility and six stable accessory keys (`accessory`, `accessory2`…`accessory6`). Read historical maps without normalization; apply structural clearing only on explicit edits and guard locks first. Ranking keeps partial candidate pools because planner-owned locks are merged outside the engine.
- Do not decode full-res images on the main thread or apply live SwiftUI `.blur` to wallpapers.
- Startup: `BootstrapView` + `DataMigrationService`. Do not mount `AppGateView` until
  `loadState == .ready`. Critical work is gated by UserDefaults versions; deferred backfills
  use predicates, not full-table scans.
- Planner repeats are a user toggle (`planner.allowRepeatedItems`, default on). Evening wear
  is a separate `WearEvent` source: `.plannerEvening`.
- `WearHistoryService.timesWorn` is distinct wear-days. A failed event fetch must not insert
  a duplicate.
- On-device image understanding (`GarmentImageUnderstandingService`) is iOS 27+ vision, no
  Cloud Compute. It takes a file URL, never a live SwiftData object. `AutoFillService.refine`
  writes the cutout to a temp JPEG for it and maps the answer to the app's enums.

## Code map

| Folder | What lives there |
|---|---|
| `Models/` | SwiftData `@Model`s: `Garment`, `DayPlan` (+ `DayPlanService`), `WearEvent`, `RecommendationEvent`, `UserProfile`, `TasteProfile`, `NotificationPreferences`, `Brand`, `Outfit`, `DailyLook`. Taxonomy enums in `GarmentTypes.swift`; per-type defaults in `ItemTypeDefaults.swift`. |
| `Logic/` | Recommendation: `AIRecommender` (online logistic model + heuristics, `RecoState` weights per profile, `FeatureSpace`), `TemperatureComfort` + `GarmentThermalProfile`, `TasteAffinity`, `CombinationAffinity`, `OutfitComposer`, `OutfitChangeAdvisor`, `WardrobeGapAnalyzer`, `LoveScoreLearner`. Away-from-home: `EventLocationDressing`, `TripFinder`, `TripPackingBuilder`. `Recommender.swift` (root) is the rule-based fallback. |
| `Services/` | Weather, calendar context (incl. Hebrew/Jewish holiday rules), notifications, CloudKit monitor/image sync, migrations, widget snapshot, auth (Sign in with Apple + keychain), product enrichment (`BarcodeLookupService`, `ProductPageMetadataService`, `DigimarcProductIDService`, `LabelScanService`, `ProductFieldMapper`, `GarmentEnrichmentService`), `LookExplanationService` (FoundationModels). |
| `Services/imgML`, `ImageProcessing/` | Add-garment AI: `GarmentCutoutService` (instance cutout with choices, selfie top/bottom/shoes bands, quality hints), `GarmentVisionClassifier` (built-in `VNClassifyImageRequest`), `ColorExtractor`, `AutoFillService` (instant `suggest` + Foundation Models `refine`). `ImageCutout` is the Simulator/no-subject fallback. `Models/DeepLabV3.mlmodel` + `DeepLabSegmenter` are unused. |
| `UI/` | Design system (`DesignSystem.swift` = `DS` tokens, `GlassKit.swift` liquid-glass), backdrop presets, shared components. |
| `Views/` | Screens. `OutfitView.swift` is legacy (not in the tab bar). `ContentView.swift` is an old list view. |
| `WearItTests/` | Swift Testing (`@Test`) unit tests. |
| `docs/` | `LEARNINGS.md`: newest-first pitfalls and lessons written by agents, for agents. GitHub Pages serves this folder publicly. |
| `design-docs/` | Design notes, audits and proposals. Never put them (or scripts) under `WearIt/WearIt/`: Xcode copies every file in that folder into the app bundle. |
| `scripts/` | Catalog crawler (`catalog/`), `recommendation_quality_report.py` and other developer tools. |

## Conventions and gotchas

- **CloudKit-safe models**: every new `@Model` property must be optional or have a
  default; no `@Attribute(.unique)`; no non-optional relationships. Additive changes
  need no migration step (see the note at the top of `DataMigrationService`).
- **Save debouncing**: each `context.save()` triggers a CloudKit push. The planner
  debounces `persistDayPlan` (pass `immediate: true` for confirm actions) and flushes on
  background. Don't add save-per-keystroke code. See `design-docs/BatteryCloudKitAuditReport.md`.
- **Localization**: every user-facing string goes through `String(localized:)` /
  `LocalizedStringKey` with keys added to **both** `en.lproj` and `he.lproj`
  `Localizable.strings`. Check RTL for anything with direction (swipes, arrows).
- **Wear status**: read and write it through `LookWearStatus` on `DayPlan`, not raw
  `wasWornConfirmed`. Calendar and planner share slot assignments via `setSlotAssignments`.
- **Thermal**: warmth/breathability are derived (`GarmentThermalProfile`); user
  corrections live in `thermalWarmthOverride` / `thermalBreathabilityOverride`.
- **Enrichment provenance**: fields auto-filled by AI/defaults are tracked in
  `Garment.aiEnrichedFieldsRaw`; a manual edit removes the key.
- **Product text → taxonomy** always goes through `ProductFieldMapper`.
- **Product links**: shop-specific sources go in `Services/ShopProductAdapters` (Zara also registered in
  `ProductURLResolverRegistry`) and build the result with `ProductPageMetadataService.makeProduct`; they return
  nil / fall back to the generic reader instead of failing. Never fill size from a product page.
- **Uniform work days**: only when `UserProfile.workDressCode == .uniform` and the day has a timed work event.
  `WorkDayAttirePreferences` (UserDefaults, per day, last answer inherited) holds "work clothes only" / "own clothes".
  Work clothes only + nothing before work = no day look (`isUniformOnlyDay`; cleared once per day, never a worn or
  committed one unless the user taps the choice). A plan before work dresses the day look; a non-workout plan
  after work turns on the evening look, labeled "After work".
- **Love is learned, never asked**: there is no love control in the UI. `Garment.loveScore` moves only through
  signals: confirmed wear (+1 live via `WearHistoryService` `loveScoreDelta`), look feedback, Style Swipe, and
  `LoveScoreLearner` (swaps, neglect decay; deferred bootstrap). Don't count wears twice.
- **User sizes**: usual sizes (`topSizeRaw` for tops + outerwear, `bottomSizeRaw`, `shoeSizeRaw`) and body
  measurements in cm live on `UserProfile`, edited on "My sizes" (`Views/MySizesView`). Read a usual size via
  `MySizesView.usualSize(for:profile:garments:)` (falls back to the size most of the user's items carry). The add
  screen pre-fills it marked ✨; a scanned label may replace a guessed size, never one the user picked.
  Goal: later match in-stock items in the user's size.
- **RecoState features**: append new features at the end of `FeatureSpace` so old
  weights migrate by zero-padding, and bump `RecoState.version`.
- Widget types (`WidgetSnapshot`, `WidgetLook`, `WidgetCommand`) are duplicated in
  `WearItWidget/WidgetShared.swift` and `Services/Widget*`; keep both in sync. The snapshot holds today's
  and tomorrow's looks (day + evening); the widget picks by its entry date, never shows another day as today.
  Widget taps queue commands (`widgetCommandsV2`: worn / not worn / chooseLook / feedback) that
  `WidgetCommandService.consumeIfNeeded` applies on app activation; reactions go on to the planner
  (`takePlannerFeedback`) for its learning. Widget-only UI state (tab, look picked with ↻) is `widgetUIStateV1`.
- `OutfitPlannerView.swift` is ~4.7k lines; use its `// MARK:` sections to navigate.
- **Away from home**: a map pin (`EKEvent.structuredLocation.geoLocation`) ≥ 40 km from home
  changes a look's forecast; for a trip or all-day event a typed location also counts once
  `TypedEventPlaceResolver` has geocoded it (cached in UserDefaults, nearby matches preferred).
  Tapping such an event in the calendar journal opens `EventPlacePickerSheet` (live `PlaceSearchField`,
  MapKit suggestions); a user pick counts for any event with that typed text, timed ones too.
  "Home" is the last device fix, saved across launches (`DeviceCoordinate.saved`). A failed remote fetch must not fall through to mock weather, and a
  confirmed or worn look is not replanned. A flight, or two-plus days at one far pin, is a trip
  (`TripFinder`). Suitcase checks and counts live in UserDefaults (`tripPacking.list.<id>`);
  hand-made trips are `tripPacking.manualTrips`. Do not rebuild a saved suitcase on open.
  All-day EventKit end dates are exclusive (the morning after the last day).

## Progress log

- 2026-12-31 · Claude · Free-account build (Dor's membership expired; Xcode refused to sign iCloud, WeatherKit and Sign in with Apple for a Personal Team). New `FreeDev` configuration and shared "WearIt Free" scheme: bundle id `com.dordavid.WearIt.free` (widget `.free.WearItWidget`), name "WearIt Dev", empty entitlements in `Config/`, team from `WEARIT_FREE_TEAM` in `Secrets.xcconfig` (`scripts/set_free_team.sh` reads it from Xcode's accounts). `WEARIT_FREE` → `AppCapabilities` turns off the CloudKit store and image sync (no `CKContainer` call, it traps), WeatherKit (Open-Meteo is used) and the Sign in with Apple buttons and banner. The regular "WearIt" scheme is unchanged. Not built, not tested, no simulator.
- 2026-12-27 · Claude · More shops (Dor asked for Zara, Pull&Bear, Story, Renuar, Factory 54). Checked from GitHub's servers with the new `scripts/catalog/probe_stores.py`: Renuar (1,172 products), Story (3,162) and Factory 54 (about 18,000) are Shopify and open; Zara and Pull&Bear answer 403 to everything, robots.txt included, so they are not added. The three are in `stores.json`; the Shopify reader now reads up to 120 pages, takes Factory 54's department from its women/men collections, leaves out beauty, lifestyle, gift cards, records and glasses by product type, reads "Shoes Size" options, and reports what it skipped. `ProductFieldMapper.mapSize` reads "(M) FR 38" as M instead of waist 38; `mappingVersion` 4. A trial crawl in GitHub Actions, not published: Renuar 1,171 usable items, Factory 54 11,831 (2,500 of them without a department), Story 2,570. The app was not built, Xcode tests not run, no simulator.
- 2026-12-27 · Claude · Scrolling from the background, all screens (Dor: every screen scrolls only from a tile). Likely cause, from reading the code: `ClearHostingBackground` cleared every view up to and including the window, so between the cards only the wallpaper was drawn, and it lets touches through; iOS can skip a touch where nothing solid is drawn. The window is now solid black behind the wallpaper (what a clear window looked like anyway) and scroll views have a 1% background. The wardrobe-only workaround `scrollsFromEmptySpace()` is gone; `TouchProbe` now covers the whole app and reports every touch, until Dor confirms. Also fixed duplicate weekday ids in the calendar header (the T and S warnings in Dor's log). Type-checked against stand-ins; the app was not built, no tests, no simulator, the cause was not reproduced.
- 2026-12-27 · Claude · Wardrobe tiles, second round (Dor, with a screenshot: sizes still differ and the background still doesn't scroll). Every item now has the same 4:5 tile (`WardrobeTile`) on the rails, in the grid and on category pages: a cutout lies on a light surface, a photo with a background fills the tile with the garment in the middle (`GarmentPhotoFraming.tileFrame`). A plain studio background goes on past the photo's edge; a busy one is cropped. Replaces the frameless clothes and the slot sizes per kind. The scroll problem is not solved: `scrollsFromEmptySpace()` didn't help, so a development build now logs what takes a drag (`TouchProbe`, temporary). `GarmentPhotoFramingTests` rewritten (27 checks ran in a Linux harness), the framing was previewed on Dor's screenshot, views type-checked against stand-ins; the app was not built, Xcode tests not run, no simulator.
- 2026-12-27 · Claude · Wardrobe scrolling and photo size (Dor: a scroll that starts on the background doesn't move, and photos with a background look smaller than cutouts). `scrollsFromEmptySpace()` puts a plain UIKit view behind the content of the wardrobe, each rail, the category page and the item page, so a finger between the items lands inside the scroll view. A main photo that keeps its background is now framed around the garment (`GarmentCutoutService.garmentBox`, Vision mask, off-main, once per photo, kept in Caches as `@garment.png`), with the same space around it as a cutout; the stored photo is not changed and the edit screen still shows all of it. `GarmentPhotoFramingTests` (logic ran in a Linux harness). Type-checked against stand-ins; the app was not built, Xcode tests not run, no simulator. The scrolling cause was not reproduced.
- 2026-12-27 · Claude · Modular wardrobe (Dor's request: change the order of the categories, a clear way into each one, no stutter). Order: "Arrange categories" in the options menu (drag list) or a long press on a rail's title (move up / down / arrange), kept in `wardrobe.shelfOrder` and also used by the category chips of the grid. A rail's title now has an "All · 6" button look and opens `WardrobeShelfPage`: chips per type with counts, "6 of 11 shown · Show all" when the season or a filter hides items, and a title menu that switches category in place. Smoothness, found by reading: chips waited 0.2 s for the search debounce (now at once); a filter or order by wear read the whole history on the main thread (now off-main); every weather update redrew the wardrobe (now only `WardrobeRebuildTriggers` observes it); the rails and the grid are compared views, so a chip, the search field or a card no longer rebuilds them; rails are built together instead of during the scroll; the daily question is prepared when the app goes to the background. EN/HE strings, `WardrobeShelfOrderTests` (logic ran in a Linux harness). Wardrobe files type-checked against stand-ins; the app was not built, Xcode tests not run, no simulator, no speed measured.
- 2026-12-27 · Claude · Shop cards: swipe between a product's photos on the card, and a view menu (Dor's request). `ShopCardPhotos` pages through up to 10 photos with dots (a number from 8 on); the first page is the best photo, as before. Only the page on screen and its neighbors hold an image, and the neighbor of an untouched card waits 1.2 s. `ShopLayout` (`shop.layout`): large photos (default), grid, list; the grid and list keep name, price, fit, "Open in shop", the heart and a "⋯" menu with "I bought it" and "Not for me"; the "How it fits your wardrobe" preview is only on the large card. Very large text always gets the large card. "Complete the look" stays large and also pages. EN/HE strings. The card, pager, photo loader and list were type-checked against stand-ins, the whole files for syntax only; the app was not built, no tests, no simulator.
- 2026-12-27 · Claude · Larger product cards in Shopping (Dor asked for a bigger, centered picture with the title and the actions under it). The photo fills the width of the card (4:5) with only the heart and the photo count in its corners; under it are the name, price, fit, one reason and three buttons. `ShopPhotoFraming` crops the empty margins of plain studio photos off-main so every item sits in the middle at a similar size; photos on a model lose about 3% at the top and bottom to fill the card. "How it fits your wardrobe" is closed until tapped; the estimated wears, the other reasons and the size notes are on the details page. The same card serves For You, Explore and Complete the look. The crop was checked on 30 real Terminal X and Castro photos, `ShopPhotoFramingTests` ran in a Linux harness and the card was type-checked against stand-ins; the app was not built, Xcode tests not run, no simulator.
- 2026-12-24 · Claude · Wardrobe speed, second round (Dor: still a little stutter in the wardrobe and on the item page, with an Xcode log). The log named repeated `glassEffect()` and navigation updates and a long CloudKit import. From reading the code: every sync status change redrew `RootView` and all five tabs (now only `SignInBanner` observes it); the open pages lived in the wardrobe screen's state, so a tap still redrew the screen (now `WardrobeNavigation`); the hiding navigation bar laid out the rails while scrolling and came back in the middle of the zoom (the wardrobe keeps its bar); the filter chips were glass (now plain `WardrobeChip`); history, the sharp photo and the return refresh ran during the zoom (now after it); the daily question waits for 5 quiet seconds and only shows when the tab opens; a wallpaper photo is prepared once, not for every page. The WeatherKit 401 in the same log is an account setting, not code. Wardrobe files type-checked against stand-ins, `RootView`, `GlassKit` and `CollapsingNavBar` for syntax only; not built, not tested, no simulator, no speed measured.
- 2026-12-24 · Claude · Wardrobe speed and an item page (Dor: the wardrobe stutters a bit and taps are delayed; then upgrade the item page). Speed, from reading the code: a tap redrew the whole screen with a long-press menu per garment, opening an item synced all brands and read the whole wear history on the main thread, every return read it again and could rank looks for the daily question, and the photo cache held only about 35 pictures. Now each garment is its own compared view with a lazy menu (`WardrobeItems.swift`), history is read off-main or only when a filter needs it, the question is prepared a second after opening, and photos decode two at a time into a larger cache. New `GarmentDetailView` opens with a zoom from the rail: large photo, times worn, last worn, cost per wear, looks it was worn in (`GarmentWearHistory`), what it fits, and "Build a look around it", which locks the piece on the first open day in the planner. New optional `Garment.purchasePrice` / `purchaseCurrency`, filled from the shop on "I bought it" or typed in the purchase details. EN/HE strings, `GarmentWearHistoryTests`. The wardrobe and item page were type-checked against stand-ins, the planner and purchase screen for syntax only; the history logic ran in a Linux harness. The app was not built, Xcode tests not run, no simulator, no speed measured.
- 2026-12-24 · Claude · Wardrobe on rails (Dor asked to upgrade the wardrobe after the calendar, from the same mockup): each kind of clothing has its own rail, clothes hang from it, shoes and accessories stand on it, and nothing sits in a card. A rail's title opens everything on it with names. Four toolbar buttons became one options menu (view, sort, season, unavailable items, clear) plus "+"; three rows of chips became one, with a new "Unavailable" filter. Grid tiles lost their frame, color dots and photo count. `WardrobeShelf`, `WardrobePhoto` (shadow or light edge drawn off-main), `ImageStore.Miniature.wardrobe`. The grid size setting starts over (`wardrobe.layout`). EN/HE strings. Type-checked against stand-ins and laid out in a web simulation; the app was not built, no tests, no simulator.
- 2026-12-24 · Claude · Calendar month shows the looks (Dor picked it from the redesign mockup): each day is a tiny flat-lay of its look instead of dots, solid when worn and faded when only planned, looks marked "not worn" are left out, and the most worn piece of the month is named below. The tab now opens on the month and tapping a day folds it into the week with that day's card. `CalendarDayLook` (values, layout, most worn), `CalendarLookThumbnail` (one image per day, drawn off-main by an actor), `ImageStore.loadMiniature` (small transparent copies in Caches). EN/HE strings, `CalendarDayLookTests`. Logic ran in a Linux harness and the new views were type-checked against stand-ins; the app was not built, Xcode tests not run, no simulator.
- 2026-12-24 · Claude · For You matching, checked against a real wardrobe and shop history (Dor allowed a temporary copy; it was deleted). The ranking punished products for being like what the user owns, so the most loved types and colors were rejected and types never owned took their place. Now only true repeats cost points; a color is judged within its type; owning counts toward a type as well as logged wears; favorite brands after the first one count more; a new type needs a loved brand or a clear reaction; the mix of categories follows the wardrobe; slides, sandals and shorts stay out in winter even without a forecast. Bought products outscore dismissed ones in 89% of pairs, up from 73% (7 bought, 23 dismissed; the rules were tuned on the same small set). Held picks start over (`shop.personalSelection.v3`), `mappingVersion` 3.
- 2026-12-24 · Claude · Shopping speed, second round (Dor: still slow on the phone). Every Xcode run mapped the whole catalog again, because saved mappings were tied to the build date: 7.2 s in a development build on the Mac, 0.45 s with saved mappings. They now depend on `mappingVersion` only. Saved products load after launch (`loadSaved`, no network), the first ranking skips its 250 ms wait, and a tile that already shows a photo gives its place in the queue to empty tiles. Dor's test run on the phone: 186 of 187 passed; `currentUserPrefersSignedInProfileOverOthers` still expects separate profiles, which changed on purpose in 0ddcf64. Five test files now say `WearIt.Category`.
- 2026-12-24 · Claude · Shopping speed and matching (Dor: slow, and most matches do not fit). Speed: the first download shows the user's own department after its first file and finishes in the background (`ShopCatalogService.isPartial`), four files download at once, mapped products are saved next to each catalog file, unchanged products are not mapped again after the nightly update, and the screens no longer hash the whole wardrobe and history on every redraw (`ShopPicksEngine.trigger`) or rank the same inputs twice. Matching: Hebrew product names, colors and fits are read far better (no type 12.8% -> 3.4%, no color 23% -> 2%), related colors count, look quality and the stylist weigh in, one idea in five colors is shown once, repetition costs points, underwear/nightwear/sports gear stay out of For You, and a sale weighs half as much as before. Held For You picks start over once (`shop.personalSelection.v2`). `ShopMatchingTests`. Measured in a Mac harness on the full live catalog; no app build, Xcode tests, simulator or device numbers.
- 2026-12-24 · Claude · Complete the look (Dor approved): a planned look has a "Complete the look" button that tries catalog products on that exact look. Missing pieces come first, then layers, accessories and swaps; something already owned is suggested before shopping, and nothing is shown unless the look clearly improves. `PurchaseScorer.completions`, `ShopRankingWorker.complete`, `LookCompletionView`. The real catalog showed Hebrew T-shirts sold as sneakers and coats "with a belt" as belts; fixed in `ProductFieldMapper` and `ShopCatalogService.map`, which also affects For You. EN/HE strings, `LookCompletionTests`. Logic tests ran in a Mac harness on part of the real catalog; no app build, Xcode tests or simulator.
- 2026-12-24 · Claude · Personal stylist (Dor asked for a choice of stylists, based on research into real ones): eight characters in `Stylist` / `StylistRules`, tunable (accent, daring, fit, colors and pieces to avoid), chosen in Profile > My stylist or in the intro. It starts from the profile and asks only for the clothing department and work clothes when missing; the department is also in Edit profile. It reorders planner looks and swap options (at most 0.10, less once the taste model is active), adds a reason in the stylist's words, and gives For You picks a direction. Research and conclusions: `design-docs/Stylist-Research-2026-12-24.md`. New optional `UserProfile.stylistRaw`. Type-checked; 9 new logic tests pass in a standalone Mac harness. Not built, not run in Xcode, no simulator, not committed. Next, not started: completing a look with products, one upgrade tip per look, more stores.
- 2026-12-24 · Claude · Taste model stages 2-5 (Dor approved). Stage 2: `TasteModel` learns pieces, pairs and context from the whole decision log, trains in the background and may adjust looks only after beating the current recommender in `TasteTrial` (at least 30 questions, 10 of them daily). Stage 3: `LookSelection` adds a small rotation penalty (active now) and a less certain look on about 1 day in 5. Stage 4: "Which look is more you?" card in the wardrobe. Stage 5: photo look-alikes share taste, a "What I learned about you" screen in Profile with "Not true", and a taste look reason. "Reset learning" now also clears the decision log and the model. Type-checked; 17 new and 12 earlier logic tests pass in a standalone Mac harness. Not built, not run in Xcode, no simulator, not committed.
- 2026-12-24 · Claude · Taste model stage 1 (Dor approved): every look choice is logged with its context, the pieces' attributes, the alternatives offered and the score from before learning (`LookDecision`, `DecisionLog`, local file, exported and deleted with the account). `RecommendationHitRate` now counts only real wears and treats a refresh, swap, removal or drag as a miss; `TastePredictionTest` measures whether a scorer predicts the user's picks. Numbers show in Settings > Debug (debug builds). Recommendations are unchanged. Type-checked only; no build/tests/simulator. Next: stage 2, a contextual taste model that must beat the current scores on the same test.
- 2026-12-24 · Claude · Camera, location and photo permission prompts now have English and Hebrew text in `InfoPlist.strings` (English users saw Hebrew). Added the missing `NSPhotoLibraryAddUsageDescription`, needed by "Save Image" in the share sheet. The calendar prompt no longer says events never leave the device: an event's location is sent for weather and map lookup. No build/tests/simulator, not committed.
- 2026-12-24 · Claude · Weather and key fixes: the home forecast no longer falls back to random mock weather (WeatherKit, then Open-Meteo, then "Forecast unavailable" on the day card, retry after 5 minutes); `WeatherService` now parses Open-Meteo hours, so expected rain counts; removed the Barcode Lookup key from `project.pbxproj` (still in git history, Dor must rotate it). EN/HE string, one new test. Weather files were compiled standalone on the Mac and checked against live Open-Meteo data; the app was not built, tests not run, no simulator, not committed.
- 2026-12-24 · Claude · Read-only project audit, then wrote `CLAUDE.md` (short session rules, still imports this file) and `ARCHITECTURE.md` (targets, launch, navigation, state, persistence, network, known debt) from drafts Dor approved. No app code changed; no build/tests/simulator.
- 2026-11-14 · Claude · Garment seasons are now multi-select (Dor's choice): any combination of summer / spring-fall / winter, all three = all year. `Garment.seasons` (new optional `seasonsRaw`) is the read path; the old single `seasonSuitability` is still written for older builds, type defaults and the AI label. Labels filled automatically are widened by warmth (2 → summer + spring/fall, 4 → spring/fall + winter; t-shirts and polos always get spring/fall) with no data migration; labels the user set stay as they are. Updated the season chips (add/edit), wardrobe and planner filters, recommender season terms, next-season deals and the shop worker snapshot; two tests added. No build/tests/simulator.
- 2026-11-13 · Claude · Shopping load time: mapping the catalog took about 50 s of CPU on every cold open (42 s in `ProductFieldMapper`, 8 s in the audience/children checks; measured on a Mac, one core, with the real source files compiled into a standalone harness over the live 6,939-item catalog). Now about 2.6 s, with identical results for every product: text is normalized once per product instead of before each keyword, substring checks search UTF-8 bytes, regular expressions run only where their stem occurs and the audience patterns are compiled once. `ShopCatalogService` also maps on several cores. No rule or keyword changed. Not measured on a phone; not committed; no app build/tests/simulator.
- 2026-11-13 · Claude · Dor chose rotation of ignored For You picks: `ShopImpressionLog` records the days a For You card was really on screen (half visible for 1.5 s, front tab only); a held pick seen on 5 different earlier days with no open or save since rests for 30 days and its slot goes to the next candidate (`ShopPersonalSelection` `resting`, `updatedSlots(restingIDs:)`). Not a dismissal: no taste signal, still in Explore and Saved. Two new tests written, not run. Source review only, not committed, no build/tests/simulator.
- 2026-11-13 · Claude · Shopping "Not for me" now asks one optional question (price, color, style, kind of item, brand, I have one like it). An answer narrows what the dismissal teaches to that attribute (`ShopDismissReason`, `ShopFeedbackStore.setDismissReason`, `ShopSearchProfile`); price sets a per-category price limit that lowers order only (`Signals.pricePenalty`), and "I have one like it" counts as a redundancy like a recent purchase. Unanswered dismissals behave as before. EN/HE. Source review only, not committed, no build/tests/simulator.
- 2026-11-13 · Claude · At Dor's request ("תעלה לגיט ותמזג את כל השינויים"), after his own Xcode build passed, committed the whole working tree on `claude/catalog-files-and-local-work` in two commits (shop catalog; the remaining local work: look exposure log, look sharing, profile, planner and shopping edits) and merged it into `main`. No build/tests/simulator by the agent.
- 2026-11-13 · Claude · Shop catalog without a server: the crawler reads product titles and change dates from the sitemaps, never fetches children's/non-wearable pages, fetches likely clothing first, remembers unusable pages in `state.json`, skips Castro homeware, runs stores side by side with a time limit (Terminal X 3,600 pages a night), and publishes `index.json` + per-store/department files next to a capped `catalog.json`. `ShopCatalogService` reads the index and files. Also fixed adult items treated as children's or as an unknown department because of Terminal X's collection list or Hebrew substrings ("אבנים", "לבנות"). Crawler checked offline against the live catalog and a saved sitemap; Swift is source-reviewed only. Not committed, not published, no build/tests/simulator.
- 2026-11-13 · Claude · Wrote `design-docs/Exposure-Logging-Plan-2026-11-13.md`: stage 1a of the personal recommender (record looks actually shown, local file store, two small PRs, no behavior change). Plan only, awaiting Dor's three decisions. No build/tests/simulator.

- 2026-11-13 · Claude · Code review of PR #38 and four fixes Dor chose: moved `WearIt/Docs` to `design-docs/` and the quality-report tool to `scripts/` (both were shipping inside the app bundle); removed the in-app DuckDuckGo/Bing image scraping (photo search now imports from a pasted product link, with the existing open-in-browser button); For You slots are freed when the product is owned or has been out of the ranking for 14 days; "dress" before another garment (loafers, watch, coat) no longer maps to a dress. Added unit tests for the slot rules and the mapper. Tests were written but not run. No build/tests/simulator.

- 2026-11-13 · Claude · At Dor's request, committed the whole uncommitted working tree (48 changed, 22 new files) on branch `claude/local-work-shopping-recommender` and merged origin/main (PR #37 catalog crawler). Kept both sides' entries in AGENTS.md and docs/LEARNINGS.md; `build_catalog.py` merged cleanly. Not pushed. No build/tests/simulator.

- 2026-10-25 · Codex · Implemented Dor-selected system light/dark appearance: removed wallpaper-driven overrides, added neutral System default and paired tinted palettes, semantic grouped canvas/content cards, adaptive photo veils/accessibility, sign-in/onboarding controls, gallery appearance and selected accent-label contrast. EN/HE settings updated. Source review only; no build/tests/simulator/app launch/rendered preview/commit/publication. Handoff: design-docs/System-Appearance-2026-10-25.md.

- 2026-10-24 · Codex · Addressed Dor-reported ShopSearchProfile compiler type-check timeouts by splitting support arithmetic, typed evidence/confidence aggregation, style accumulation and source-priority construction into small typed steps/helpers. Preserved weights, gates, deduplication and stable ordering. Source review only; owner rebuild confirmation pending, no build/tests/simulator/app launch/commit/publication.

- 2026-10-24 · Codex · Implemented the approved local shopping foundation: category-specific evidence/confidence for brand/style/type, bounded ordering bonus, shared pre-preparation cache/coalescing, background taste/gap derivation from value snapshots, canonical Shopping/Stats history, shared cheap catalog metrics, background cache I/O, cancellation/expiry guards and account feedback/cache reset. Source review only; no build/tests/simulator/app launch/crawl/server/signup/deployment/commit/publication or measured speed/quality claim. Handoff: design-docs/Shopping-Engine-Foundation-2026-10-24.md.

- 2026-10-24 · Codex · Source-reviewed smarter shopping discovery and costs: evidence-aware local brand/style profile, source routing, shared preparation cache, indexed-catalog service and optional bounded web discovery. Documented existing two-store coverage, current history/cache differences, privacy/provider-storage constraints and official pricing. Proposal only; Dor wants cost/differences before choosing. No app changes/build/tests/simulator/app launch/crawl/signup/deployment/commit/publication. Decision note: design-docs/Shopping-Engine-2026-10-24.md.

- 2026-10-24 · Codex · Continued the selected Today-first direction with actual-item photo grids, dress/jumpsuit core slots and six stable manual accessory slots. Integrated guarded assignment/replacement/swaps, ranking, calendar/wardrobe/trips/shopping and widget ordering/stale-choice checks; preserve read-time legacy maps and planned/worn looks. EN/HE and source review only; no build/tests/simulator/app launch/commit/publication. Handoff: design-docs/Adaptive-Looks-2026-10-24.md.

- 2026-10-22 · Codex · First planner UX/recommendation-quality packet: adaptive 44pt wear/reaction/work controls, Dynamic Type/VoiceOver/Reduce Motion; directional thermal evidence, selected-look-only general learning, new-feedback cache refresh and one-variable-slot alternatives for small wardrobes. Additive feedback export + local read-only before/after report; two Hebrew interactive design proposals await Dor's choice. Source review only; no build/tests/simulator/app launch/tool execution/publication. Handoff: design-docs/Planner-UX-Recommendations-2026-10-22.md.

- 2026-10-22 · Codex · Today's worn look collapses into a reopenable thumbnail summary and hides work/own-clothes controls; an evening Add footer remains available and evening content stays independent. Fixed feedback/photo-prompt card invalidation and removed AI ranking from missing-slot hints. EN/HE, source review only; no build/tests/simulator/app launch/publication.

- 2026-10-21 · Codex · Shopping filters: independent For You/Explore state, intersecting category/type/deals/saved filters, compact separate preference menus, scoped reset/empty-state recovery, saved-item search and forced ETag refresh on Deals. Published crawler run now completed: 3,643 raw products, 954 verified offers (192 labeled men before app gates). Local app changes only; no build/tests/simulator or new publication.

- 2026-10-21 · Codex · Explore now inherits the saved/resolved shopping department, exposes actual Men/Women/All controls, routes its toolbar to temporary browse filters, keeps department on Clear filters and hides stale results during filter changes. Category headings, per-category item types and localized category/type search added; saved browse items honor department. EN/HE and focused source review; no build/tests/simulator/publication.

- 2026-10-21 · Codex · Shopping follow-up: persistent For You selection up to 20 with dismissal-only slot replacement, stronger useful-deal priority and complete source-photo/purchase-details sheets. Live catalog has 2,918 items and zero price pairs; crawler now handles Hebrew URLs and exact-product details. Local source changes only; no build/tests/simulator, crawl publication or app launch. Handoff: design-docs/Shopping-2026-10-21.md.

- 2026-10-21 · Codex · Code-first concurrency/performance audit with Apple references: design-docs/Concurrency-Performance-Audit-2026-10-21.md. Prioritized off-main planner/advice/widget scoring, cancellable shared previews, derived-input reuse and bounded workload scheduling; explicit parity and device-measurement gates. Documentation only; no app changes/build/tests/simulator or measured speedup.

- 2026-10-21 · Codex · Planner launch crash: inspected Dor's already-paused device session read-only. Recursive Swift generic metadata decoding reached inaccessible stack memory while eagerly building dayColumn. Split the card into six concrete deferred section boundaries and defer DayCardContainer content; kept signature equality, row order/actions/transitions. No build/tests/simulator, resume or publication; owner rebuild/device confirmation pending.

- 2026-10-21 · Codex · Shopping: progressive concurrent photos with modeled fallback, snapshot-based background ranking, clothing-first feeds, explained fit estimates, purchase-to-wardrobe/date/store/optional receipt and Undo, contextual weather learning and broader preview variety. Catalog paired-price extraction/refresh scheduling corrected. Source review only; no build/tests/simulator or publication. Handoff: design-docs/Shopping-2026-10-21.md.

- 2026-10-21 · Codex · Dor authorized publishing and running the catalog crawler: encode Hebrew product URLs, extract verified same-product/color prices and full galleries/stock facts, prioritize existing-item refreshes, and report actual attempts. Focused crawler publication; local app changes remain separate. No app build/tests/simulator; live run results pending.

- 2026-10-18 · Codex · Dor authorized publishing all latest local changes together: personal shopping, planner advice/layout and wardrobe/photo tools; preparing one PR for main. No build/tests/simulator; device review remains pending.

Newest first. One line per meaningful change: date, tool, what.

- 2026-10-18 · Cursor · Better-photo search uses the public web (item name, brand, type, color) instead of the shop catalog. Wardrobe photos can also blur face and background on device, like a daily look, without the look's 4:5 crop. The wardrobe photo is not uploaded. No build/tests/simulator.
- 2026-10-18 · Codex · Shopping fixes: visible purchased actions on product/companion cards, complete-preview removal after purchase/dismiss; fixed nonexistent dsField to dsFieldStyle. Shopping previews rotate suitable owned bottoms within a narrow quality window; rankLooks also diversifies unlocked bottoms across alternatives while preserving saved upcoming looks. No build/tests/simulator/publication; owner checks pending.
- 2026-10-18 · Codex · Shopping follow-up: dedicated fifth tab, personal default and independent manual catalog search/filters; optional synced profile shopping preferences with department eligibility, source-based automatic fallback and unresolved-choice prompt. Visible catalog tiles select bounded off-main item-only previews or a neutral symbol; no image gender inference. Export/merge and EN/HE included. No build/tests/simulator/publication; owner review pending.
- 2026-10-18 · Codex · Planner Apply/change advice now has a separate close button, with date/look-scoped local dismissal; worn looks skip advice before score-cache lookup. Visible suggestion participates in DayCardSignature, so close/worn updates the memoized card immediately. Stale Apply is guarded against a worn/changed look. Focused planner/helper changes only; no localization/shop edits, build/tests/simulator or publication.
- 2026-10-18 · Codex · Personal shopping: removed gender menus; choice/attribute-based taste, useful deals, accessories and complete owned-wardrobe previews; saved upcoming day/evening looks and optional next-season bargains; bounded two-purchase looks, recent-purchase redundancy, content-aware refreshes. Catalog now pairs verified same-variant prices with color/stock evidence and leaves unknown sizes uncertain. No build/tests/simulator or publication; owner device and live catalog review pending.
- 2026-10-18 · Codex · Audit A06 + wardrobe photos: shared quiet content surfaces and square fit-to-garment frames with cached off-main transparent-padding trim; richer searchable wardrobe cards/density/quick actions; native VisionKit subject selection plus garment candidates in Add/Edit; local visual ranking of catalog photos, web text search and product-link photo import with comparison/confirmation. Previous cover/original retained, optional source URL exported. No build/tests/simulator; device and network review pending.
- 2026-10-18 · Codex · Audit A05: Today-first planner with one selectable optional suggestion, full upcoming cards, compact typography/spacing and responsive outfit photography. Planner-only calm content surfaces respect Reduce Transparency/contrast; no global theme change. New `UI/PlannerComponents.swift`; no build/tests/simulator or owner visual acceptance yet.

- 2026-10-18 · Codex · Dor reports the Add/calendar/gallery changes work and authorized publication via a focused PR to main. Automated tests, builds and simulator were not run by the agent; performance measurements remain unrecorded.
- 2026-10-18 · Codex · Item photo gallery: choose the main photo, assign category/type-specific views (front/back, shoe side/sole, bag inside, detail/label/on-body), full-screen path-based viewer; preserve previous covers and crop sources, process media off-main, invalidate thumbnails/refresh widget and export photo roles. Optional `Garment.photoMetadataRaw`; additional image files still local-only. Owner runtime review pending.
- 2026-10-18 · Codex · Audit A02: calendar photo import captures its destination day before transferable loading and passes it to post creation, so switching dates during loading cannot change the destination; empty processing results no longer show success. No build/tests/simulator.

- 2026-10-18 · Codex · Audit A01: Add now prepares main/original/thumbnail and additional photos through a serial media actor, with progress, cancellation/generation guards, uncommitted-file cleanup and recoverable partial batch saves; SwiftData stays on the UI actor. No build, tests or simulator; device validation pending.

- 2026-10-18 · Codex · Code-based iOS design/performance audit: `design-docs/iOS-Design-Performance-Audit-2026-10-18.md` with 12 prioritized implementation packets, source evidence, acceptance criteria and pending device measurement; no app changes, build, tests or simulator. iOS 27 candidates require SDK verification because the retrieved Apple overview describes 2027 releases.

- 2026-10-17 · Claude Code · Look posts follow-ups: "Snap the look" sheet paints its own backdrop (`withLocalAppBackdropPainted`, was see-through), `DSGarmentThumbnail(garment, size:)` call fixed, `OutfitPlannerView.body` split into `plannerStack` → `plannerWithSheets` → `body` + `plannerSheet(_:)` (type-checker timeout). Social feed (phase B) paused by Dor: CloudKit public can only do an all-public feed; private accounts / followers / moderation need a real server (Supabase recommended).
- 2026-10-17 · Claude Code · Shop picks step 2–4 (`plans/shopping-israel.md`): the app downloads the Israeli catalog and ranks it on the device by how much the user would wear each piece (taste, looks with their most-worn items, wardrobe gaps, usual size, a penalty for duplicates), with an "about N× a month" estimate and reasons. "Picks for you" screen (women/men/all, category and saved filters, open in shop, save, not for me, I bought it) feeding a small on-device preference model; top 3 in Stats and a link on the planner's gap card.
- 2026-10-17 · Claude Code · Shop catalog step 1 (`plans/shopping-israel.md`): nightly GitHub Action builds an Israeli product catalog (Terminal X + Castro pilot) from sitemaps and product-page JSON-LD, incremental, robots-aware, published to the `catalog-data` branch. The app doesn't read it yet.
- 2026-10-17 · Claude Code · Interactive widget: ↻ cycles two ready alternatives per day look (planner `widgetAlternatives`, memoized `rankLooks`, locked items kept; the pick becomes the day's look), Today / Evening / Tomorrow tabs in medium + large, ✓ / ✕ (not today) and a one-time 😍🥶🥵 "how was it?" after wearing, learned by the planner.
- 2026-10-17 · Claude Code · Social phase A step 1 (`plans/profile-social-direction.md`): `LookPost` model (mirrors the future server table, private by default, photo synced as `photoData` external storage), "Snap the look" (`Views/LookPosts/LookCaptureView`: camera/library, `LookPhotoProcessor` 4:5 crop around the person, hide face, blur background, metadata-free JPEG) offered once under a worn look and in the day ⋯ menu; profile photo grid (3 columns, pinned first, zoom into a post with caption, private item tags, pin, share, delete). Calendar day photos are now posts; old `DailyLook.photoPaths` are imported at launch (`LookPostStore.importLegacyDayPhotos`).
- 2026-10-17 · Claude Code · Widget step 1 (project `plans/widget-review.md`): snapshot v2 with today + evening + tomorrow, timeline entries at 18:00 and midnight (no more yesterday's look after midnight), "I wore it" queued per look and applied through `LookWearStatus` on app activation (planner board kept in step), new small / medium / large flat-lay layouts with the top reason and rain, full-color garments on tinted / clear Home Screens, thumbs refresh when a photo changes and old ones are deleted, widget names localized.
- 2026-10-07 · Claude Code · Design review (project `audits/design-review.md`) phase 1, bugs + speed: clear day persists, per-day `WearEvent` predicate fetch, wardrobe wear map / daily question built once per rebuild, calendar swipes on `HorizontalSwipeGesture`, journal notes keep their day, pushed screens keep their nav bar (`compactNavBar()`), sign-in banner no longer covers the toolbar, remaining English strings localized, localized planner dates. Files: `OutfitPlannerView`, `WearEventStore`, `WardrobeView`, `CalendarLookView`, `UI/Calendar/CalendarDateStrip` + `DayJournalCard`, `UI/HorizontalSwipeGesture` (fails inside a horizontal scroll view), `UI/CollapsingNavBar`, `UI/OutfitLookRow`, `RootView`, `TagSelectionViews`, `GarmentCard`, both `Localizable.strings` (PR #22).
- 2026-10-07 · Claude Code · Xcode Cloud / TestFlight: the app's Info.plist was tracked as lowercase `info.plist` while the project and its synchronized-group exception say `Info.plist` (fresh clones then copy it into the bundle as a resource); renamed. `ITSAppUsesNonExemptEncryption = NO` so TestFlight builds skip the export-compliance question.
- 2026-10-07 · Claude Code · Real profile + users step 3: `UserProfile.username` (`UsernameRules`, local until sharing has a server) and `birthday`; "Edit profile" sheet (`Views/EditProfileView`: name, @username, bio, private email/phone/birthday); username in the intro. Settings > Your data: privacy policy (`Views/PrivacyPolicyView`, published from `docs/privacy-policy.html` via GitHub Pages, built by `scripts/make_privacy_page.py`), export to zip (`Services/AccountDataService`), delete all my data (store rows, iCloud photos, local files, defaults, sign-in). `PrivacyInfo.xcprivacy` for app + widget; sign-in screen localized and no longer claims sign-in is what syncs.
- 2026-10-07 · Claude Code · Users step 1+2 (`plans/users-analysis.md`): one stable profile (sign-in adopts the current profile instead of starting an empty one, sign-out keeps it, duplicate profiles merged at launch); no sample items seeded; first-run intro (`Views/OnboardingView`: welcome, name / work clothes / runs cold, permissions with reasons, optional Sign in with Apple); "restoring from iCloud" empty state; "Show the intro again" in Settings; removed dead `WelcomeView` and `SeedData`.
- 2026-10-07 · Claude Code · Jackets actually show up: a "light layer" is any outer up to warmth 3 that isn't a coat/parka/puffer (`TemperatureComfort.isLightLayer`, used by `.lightOnly`, the style layer and the `lightLayer` gap); style-layer days are 18–27°. A short-sleeve day look with no layer gets a "cool evening/morning (17°) · take your jacket?" row (`layerTip`); yes/no answers learn the user's own cool-hours threshold (`ComfortPreferences.coolHourJacketBelowC`).
- 2026-10-07 · Claude Code · Wardrobe analysis + variety: a light jacket over short sleeves on mild dry days (about every other day, `AIRecommender.offersStyleLayer`); new gaps `lightLayer` and `thinRotation` (tops 7 / bottoms 4 / shoes 3, `WardrobeGapAnalyzer.coverage` shown in Stats); the planner shows one "add to your wardrobe" card when the board repeats a thin category or the weather needs a missing layer. Swap suggestions name the item type and show the suggested piece; Hebrew top slot is "חולצה".
- 2026-10-07 · Claude Code · Uniform work days: the work row asks "work clothes only / my own clothes" (per day, last answer carries over, `Logic/WorkDayAttire`). Work clothes only clears the day look (and its wears, so stats skip it), offers an "after work" look, and reads plans before/after the shift (`WorkDaySchedule`). Hebrew "תחתון" is now "מכנסיים"; wardrobe questions show the item's photo.
- 2026-10-07 · Claude Code · Interactive place search (`UI/PlaceSearchField`, suggestions open while typing): used for a hand-made trip's destination and for an event's typed location from the calendar journal.
- 2026-10-07 · Claude Code · Away-from-home polish: a trip or all-day event with a typed place ("Eilat", no map pin) now counts after a one-time cached lookup; the last device location is saved so pins work right after launch.
- 2026-10-06 · Cursor · Calendar journal shows the day's events. A detected or hand-made trip opens a suitcase: a look per day, editable underwear/socks counts, swimwear when the destination is warm and a coat when it's cold.
- 2026-10-06 · Cursor · A calendar event with a tagged place ~40 km from home dresses that look for the forecast there (day pin → day look, evening pin → evening look, all-day trip covers both).
- 2026-10-06 · Cursor · Shared the planner's readable glass veil with every untinted card, and made the accent a deep teal on light backdrops / light teal on dark photos (`DS.Accent.onFill` for glyphs on a fill).
- 2026-10-06 · Claude Code · Love is learned, sizes are the user's: the love slider is gone from add/edit
  (`Logic/LoveScoreLearner` in deferred bootstrap adds swap signals and slow neglect decay on top of the live
  wear/feedback/swipe nudges). "My sizes" (`Views/MySizesView`, from the profile) stores usual top/bottom/shoe
  sizes and body measurements on `UserProfile`; the add screen's detected card has a Size row pre-filled
  from it (or from the user's own items). Sizes now include W24/W26 and EU 35–38.
- 2026-10-05 · Claude Code · Lighter add screen: "Check what we found" card (one row per field, ✨ while a value is
  still the auto-filled one via `autoValues`, tap opens only that editor, sleeve as an inline menu); weather comfort
  and season moved under "More details"; links no longer open the full form. Cutouts rendered from a 2048 px copy
  (Vision still on 1536), shop photos fetched at full size (`ProductImagePicker.highResolution`), a link photo of a
  model shows only the linked category's part. Item type prefers the product title ("sweatshirts" path read as
  t-shirt). `ci_scripts/ci_post_clone.sh` creates `Secrets.xcconfig` on Xcode Cloud.
- 2026-10-05 · Claude Code · Up to 3 photos per item on add: a link keeps two more shop photos
  (`ProductImagePicker.rankedImages`, duplicate photos skipped), a scanned care label is kept, and "More photos"
  adds from the library; saved to `Garment.additionalImagePaths` (shown in the item's gallery; not CloudKit-synced).

- 2026-10-05 · Claude Code · Smarter product links (`plans/add-garment-smarter.md` step A): link found inside any
  shared text, `&amp;` and tracking params cleaned; Shopify `/products/<handle>.js` and Zara `?ajax=true` adapters
  (`Services/ShopProductAdapters`) pick the linked color/variant; JSON-LD `ProductGroup` variants; all product
  photos collected and `ProductImagePicker` chooses the item-alone shot; fit/sleeve/pattern/material (incl.
  Hebrew) read from title + description; page size no longer auto-filled; hidden `WebPageRenderer` (WKWebView)
  when a page is blocked or built in JS; `PasteButton` instead of reading the clipboard.

- 2026-10-05 · Claude Code · Garment understanding + smart cutout (plan: project `plans/ai-everywhere.md`
  steps 1–2). Add-garment now classifies with Apple's built-in Vision classifier instantly and refines
  with Foundation Models on the image (iOS 27: category, type, colors, pattern, sleeve, fit). Cutout picks
  items (drops clutter, "which item?" chooser), splits mirror selfies into top/bottom/shoes by body pose,
  frames every cutout with even padding, and hints a retake (cut off / too small / too dark). Removed the
  never-shipped `AI/` placeholder pipeline and `GarmentMLClassifier`.

- 2026-10-05 · Claude Code · "Right for" per item: `Logic/GarmentOccasionProfile` scores everyday / work /
  evening out / formal / workouts / outdoors / home from the item (formality, type, style, tags) and from
  calendar-tagged wear; user answers in `Garment.occasionFitsRaw` / `occasionNotFitsRaw` (work and
  workouts sync the `.work` / `.gym` tags). Chips replace the two toggles in `EditGarmentView`; the
  wardrobe asks "you often wear X for work, mark it?"; `AIRecommender.situationFit` uses it.

- 2026-10-05 · Claude Code · Ask when in doubt: one planner question a day inside the day card, either
  "short + jacket / long / short?" on in-between days (`Logic/ComfortPreferences`, learns the user's
  short-sleeve and jacket temperatures and asks less) or "what is this event?" for unreadable events
  (answers become `CalendarEventCorrections`). `Garment.sleeveLengthRaw` + `sleeveLength` (derived from
  type, asked once in the wardrobe for shirts/blouses, editable on the item).

- 2026-10-05 · Claude Code · Occasion memory: confirmed looks are tagged with their calendar occasion
  (`WearEvent.occasionRaw`, filled after the fact by `Services/OccasionMemory`, incl. 180 days of
  history), `Logic/OccasionStyleProfile` learns the user's own look per occasion; from 3 looks it
  nudges item scores and the formality target and fades the occasion rules; "Your usual style for…" reason.

- 2026-10-05 · Claude Code · Calendar understanding: word-based Hebrew/English event engine
  (`Logic/CalendarEventUnderstanding`, prefixes/construct forms, weighted keywords, user corrections
  from the planner's event line), day vs evening split in `DayCalendarContext`, a workout after other
  plans is a "pack gym clothes" reminder with a `GymKit` instead of a sporty day, work days follow
  `UserProfile.workDressCode` (asked once by a planner card, editable in Settings), connect-calendar
  card, re-plan on EventKit changes, Hebrew holiday-eve month numbers fixed, gym/work toggles on items.

- 2026-10-05 · Claude Code · Style Swipe polish: opaque full-screen layer of its own (no app
  backdrop, nothing behind takes taps), bigger "worn" flat-lay card on a light studio surface with
  a palette/silhouette footer and color swatches, deck mixes the model's looks with random closet
  combinations and picks for palette/silhouette variety. Deck-size constants are `nonisolated`.

- 2026-10-05 · Claude Code · Smarter recommendations (plans in the project's `plans/` folder):
  pairwise learning from swaps/picks/calendar corrections, locks as soft positives, choice-based
  taste, weekday/weekend formality features (RecoState v5); Look DNA (`Logic/LookDNA`,
  `ColorHarmony`) and whole-look ranking (`AIRecommender.rankLooks`, used by `suggestOutfit`);
  Style Swipe (`Views/StyleSwipe`, planner entry card + profile row, `StyleInsights`); "More like
  this" / "Something different" in the day ⋯ menu; "Your formulas" on the profile; on-device
  visual similarity (`Services/GarmentVisualSimilarity`, Vision feature prints, local cache).

- 2026-10-05 · Claude Code · Day card header: forecast (and rain %) plus the dress-relevant
  calendar event are plain subtitle lines under the day title instead of a glass chip; ⋯ is a plain
  glyph; the card glass gets a light `systemBackground` tint so text stays readable on any backdrop.
- 2026-10-05 · Claude Code · Look card gestures fixed: swipe-to-replace now uses a UIKit pan
  (`UI/HorizontalSwipeGesture`) that fails on vertical movement; tile double-tap removed so a tap
  opens quick swaps instantly; "Love" moved to the day ⋯ menu (plus the reaction strip / status mark).
- 2026-10-05 · Claude Code · Flowing look card (`UI/OutfitLookRow`): today/past shows one
  "Did you wear it?" ✓/✕ line, future shows no buttons ("I'll wear this" moved to the day ⋯ menu),
  a corner status mark holds undo + fine-tune, a one-time 😍🥶🥵👎 strip after "worn". Gestures:
  swipe a look to replace, double-tap a tile to love, tap a tile for an inline quick-swap strip
  (locked/linked tiles still open the item sheet). One-time gesture hint on the first look.
- 2026-10-05 · Claude Code · "Why this look?" works everywhere: `Logic/LookReasonBuilder` gives
  concrete localized reasons (rain-ready, evening layer, occasion, favorite, rotation, proven pair,
  favorite color, temp range). Collapsed card line shows the top reason; details list them under
  the AI summary. Builds on the Liquid Glass control bar from the look-card branch.
- 2026-10-05 · Claude Code · Merged the `claude/project-thread-k0ji4x` branch (wardrobe gaps,
  this file) into `main`; folded the earlier short agent brief (hard constraints, architecture
  facts, `docs/LEARNINGS.md` workflow) into this file.
- 2026-10-04 · Claude Code · Wardrobe gaps: `Logic/WardrobeGapAnalyzer` (rain/cold/heat/formal/
  workhorse/missing-core rules with evidence + taste-shaped suggestion), shown in Stats via
  `Views/Components/WardrobeGapsSection` (search link, 60-day dismiss). Planner "suggest better"
  swaps now log a `.replaced` RecommendationEvent (implicit signal, saved with the debounced persist).
- 2026-10-04 · Claude Code · Created this AGENTS.md (app map, conventions, backlog).
- 2026-09-16 · Claude Code · Faster launch: `DataMigrationService` gates critical work by
  UserDefaults versions and uses predicates for deferred backfills; planner speedups.
- 2026-09-15 · Cursor · Garment enrichment (barcode/QR/URL/label), thermal comfort,
  planner variety + confirm/not-worn/replace, AI look explanations, Settings split from
  Profile; calendar tab redesigned around a single day card; secrets moved to xcconfig.
- 2026-07-10 · Taste affinity, calendar context, UI polish across wardrobe and outfits.
- 2026-07-09 · App shortcuts and recommendation feedback.
- 2026-02 · CloudKit sync, notification scheduling and categories.
- 2025-12 · On-device ML (classification, color extraction, cutout).
- 2025-09-05 · Initial commit.

## Next steps (backlog)

- Free build owner check: `sh scripts/set_free_team.sh`, reopen Xcode, scheme "WearIt Free", run on the iPhone; "WearIt Dev" installs beside WearIt with an empty wardrobe and no sync, weather from Open-Meteo, no Apple sign-in. The widget shows no looks in this build (no App Group). Free installs expire after 7 days. Once the membership is back, use the "WearIt" scheme again.
- New shops owner check: after the next nightly run, open Shopping and look for Renuar, Factory 54 and Story items under Men and Women; read `il/report.json` (`products`, `skipped`). The phone downloads more now (about 15,500 more products, 11,800 of them Factory 54; about 23 MB more JSON before compression); if the first open gets slow, the next step is downloading only the user's department. Zara and Pull&Bear need a product feed from the retailer (or an affiliate network), not crawling.
- Background scrolling owner check: build, then scroll the planner, calendar, wardrobe, shopping, settings and a sheet with the finger starting between the cards. If it works, remove `TouchProbe`. If not, the Xcode console says `WEARIT-TOUCH ready` at launch and `WEARIT-TOUCH down …` for each touch in a development build: no `down` line for a touch on the background means that the touch never reached the app.
- Wardrobe tiles owner check (on the phone, the Simulator can't find the garment and shows the middle of the photo): every item has the same tile on the rails, in the grid and on a category page, in light and dark. Look at a cutout next to a photo with a background, wide shoe photos, a photo taken in a busy room, an unavailable item and an item without a photo; open one from the rail and watch the zoom.
- Modular wardrobe owner check: build, open the options menu > "Arrange categories", drag, close (Done and swipe down) and see the rails move; relaunch and see the order kept; long-press a rail's title. Tap a title, try the type chips, "Show all", the title menu, delete the last item of a type. Tap filter chips quickly, scroll the rails right after opening the tab, in a Release run. Hebrew RTL, large text, VoiceOver, iPad. If it still stutters, record Instruments (SwiftUI + Time Profiler) before changing more.
- Shop views owner check: build, swipe the photos on a card in both directions (Hebrew and English), check that scrolling the page up and down still works when it starts on a photo and that a tap still opens the details. Switch between large, grid and list from the toolbar, relaunch and see the choice kept; try the grid's "⋯" menu, a narrow phone, iPad and large text; scroll the grid and the list fast on the phone.
- Shopping card owner check: build, open Shopping in For You and Explore, in light and dark. Look at a photo with a plain background, a photo on a model, shoes and a small accessory: the item should be in the middle and never cut by the crop. Scroll fast and back, tap the photo (details), the heart, "I bought it", "Not for me" and "How it fits your wardrobe", then Hebrew RTL, large text and VoiceOver.
- Item page and wardrobe speed owner check: build, scroll the rails and tap items quickly on the phone (a Release or TestFlight build is the fair test; Debug is slower). Open an item with several photos, one that was never cut out, one never worn and an unavailable one, in light and dark; type a price and check the cost per wear; edit and delete from the page; tap "Build a look around it" and check that the planner opens on the right day with the piece locked, and that worn or confirmed looks stay. Then Hebrew RTL, large text and VoiceOver. `purchasePrice` and `purchaseCurrency` are new CloudKit fields: deploy the schema to production before a TestFlight or App Store build. A second round followed an Xcode log: check it in a Release run (Edit Scheme > Run > Release), the plain filter chips and the bar that stays while scrolling. If it still stutters, record Instruments (SwiftUI + Time Profiler) on the wardrobe before changing more.
- WeatherKit owner check: the log showed 401 `invalidAuthorization`, so forecasts come from Open-Meteo. Enable WeatherKit for the app's identifier in the developer account (Capabilities and App Services), then confirm the error is gone.
- Wardrobe owner check: build, open Wardrobe with real cutouts and with a photo that was never cut out, in light and dark (black clothes on a dark background). Scroll the rails fast on the phone, open a rail from its title, long-press an item (snooze, photo tools, delete), search, switch to a grid and back, turn on "Unavailable", use "+", then Hebrew RTL, large text and VoiceOver. Next from the mockup: the Today screen.
- Calendar month owner check (Dor built it on 2026-12-24 and says it works; the rest is still open): build, open Calendar (month opens first), look at real cutouts and at a garment photo that was never cut out, in light and dark. Mark a day worn / not worn and return to the month, tap a day and use the title to go back, swipe months, check the most worn line, Hebrew RTL and large text. Compare the first open (small copies are made) with the next cold start.
- Weather/key owner check: rotate the Barcode Lookup key and put the new one in `Config/Secrets.xcconfig` (and the Xcode Cloud secret), then build and scan a barcode. Run `openMeteoHourlyTimesUseThePlaceTimeZone`. Turn location off for WearIt and relaunch: the day cards say "Forecast unavailable" with no temperatures; turn it on and reopen the planner after 5 minutes.
- Multi-season owner check: build, run the two new season tests in `WearItTests`, then open a garment (three season chips, several can be on), check the wardrobe "Now" filter and the planner season filter. T-shirts and polos default to summer + spring/fall (Dor's choice); other warmth 1 items stay summer-only.
- Shopping speed owner check: build, open Shopping on a fresh install (first products within seconds, the rest later) and again after a cold start; saved mappings survive new builds, so raise `mappingVersion` with every mapper change. If it is still slow on the phone, read the shopping signposts before changing more. The phone still downloads all departments, about 40 MB unpacked, after each nightly update.
- Ignored-pick rotation owner check: build, then run `ShopPersonalSelectionTests` (two new cases). Behaviour needs days to show: a For You pick left untouched and seen on 5 different days is replaced on the next visit; opening or saving it restarts the count; it never disappears while on screen. The earlier note that held slots change only on dismissal/purchase/absence is superseded by Dor's choice on 2026-11-13.
- Dismiss-reason owner check: after an owner build, tap "Not for me" on a For You and an Explore product; the "Why not?" bar appears above the tab bar for 12 seconds, hides on a tap, and only offers reasons the product has (no Price without a price, no Brand without a brand). Check Hebrew RTL and large text. Then: pick "Color" twice on one color and confirm other products of that brand and type stay; pick "Price" and confirm pricier products in that category move down, not out.
- Shop catalog files: the crawler change takes effect only once it is on `main` (the Action runs from there). After the first run, read `il/report.json` (`added`, `notFetched`, `skipped`, `outOfTime`, `waitingNew`) and confirm `il/index.json` exists. Owner build: Shopping loads from the cached catalog, then from the index (first launch after the update re-downloads everything once); check that white items ("לבנות"/"לבנים") and adult Terminal X shoes now appear under Men/Women. The phone still downloads every department; choosing files by department needs a design for Automatic department detection, which reads products of both departments.
- Exposure logging: Dor chooses storage (local file recommended), the day/evening feedback-key fix and the dwell time in `design-docs/Exposure-Logging-Plan-2026-11-13.md`; then implement PR 1 (log, summaries, tests, export/deletion).

- Review-fix owner check: after an owner build, run `ShopPersonalSelectionTests` and the new `ProductFieldMapperTests` cases; confirm the app bundle no longer contains `.md`/`.py` files; open Find a better photo (no automatic web results, product-link import and the browser button still work, Hebrew and English text); buy a For You product and confirm its place is refilled.

- System appearance owner review: after an owner build, toggle device light/dark while each tab/sheet is open; check System/colored/photo backdrops, native card separation, sign-in/onboarding Apple buttons, edit occasion chips, gallery, Hebrew RTL/large text and Increase Contrast/Reduce Transparency. Saved custom choices are retained; choose Settings → Appearance → System for the neutral background. No visual/runtime acceptance or contrast measurement yet. design-docs/System-Appearance-2026-10-25.md.

- Shopping compiler follow-up: rebuild after the ShopSearchProfile expression split and confirm both reported type-check timeout diagnostics clear before device review. No scoring rules or eligibility changes were intended; agent did not build/test/run the app. See design-docs/Shopping-Engine-Foundation-2026-10-24.md.

- Shopping engine foundation owner review: after an owner build, check Shopping/Stats shared work, held selections and dismiss/buy/Undo, sparse/category-specific brand evidence, default styles, edits without count changes, stale/cancelled requests and account deletion. Measure snapshot/preparation/ranking and first useful content with the new shopping signposts. Current sources remain Terminal X/Castro; source coverage scoring is a deferred helper, and server/paid web discovery/new remote request data remain unconfigured. See design-docs/Shopping-Engine-Foundation-2026-10-24.md and the A/B/C cost proposal.


- Adaptive-look owner review: Dor selected 'היום במרכז'. Check actual-item grids at 1/2/3/4/many items, dress/jumpsuit without pants, up to six distinct accessories, locked/conflicting garments, explicit legacy top-dress edits, day/evening links, calendar/trip saves and stale widget alternatives. Hebrew/English, narrow phones, large text and VoiceOver remain device checks. Local source is unbuilt; see design-docs/Adaptive-Looks-2026-10-24.md.

- Recommendation-quality owner review: retain the thermal-direction, real-swap and small-wardrobe cases in design-docs/Planner-UX-Recommendations-2026-10-22.md. After actual first device use and complete observation windows, export fresh data and use scripts/recommendation_quality_report.py (guide in design-docs/Recommendation-Quality-Guide-2026-10-22.md); no accuracy or measured performance improvement is claimed. The app and report tool remain unrun by the agent.

- Planner worn-card owner review: confirm today's look from the planner/calendar/widget, reopen/collapse it and undo worn; check hidden work/own-clothes controls, the evening Add footer (including repeat taps and uniform-only days), independent evening status, feedback/photo prompt refresh, calendar opening, large text and Hebrew RTL. Local source changes only; device appearance, responsiveness and the earlier crash fix remain unconfirmed.

- Shopping filter review: owner refreshes the now-published catalog, then checks Deals in For You → Explore → back, independent category/type/saved combinations, scoped reset and separate draft Apply/Cancel preferences. No visible department picker; Explore seeds its department once and then stays independent. PR #37 crawler run completed with 954 verified raw offers; older pending-publication notes are superseded. App changes remain local and unbuilt. See design-docs/Shopping-2026-10-21.md.

- Explore owner review: saved Men defaults, visible department switching during pending searches, toolbar/clear-filter behavior, saved-item department isolation, clothing category/type selection, Show more and Hebrew RTL. These changes remain local; no build/tests/simulator or publication performed. Details: design-docs/Shopping-2026-10-21.md.

- Shopping follow-up: publish the corrected crawler only when Dor requests, then inspect a fresh report for verified discounts, successful refreshes and full galleries. On device, review the persistent 20-item For You selection across save/open/refresh/relaunch, dislike replacement, purchase/Undo, high-value deal ordering, all-photo paging and RTL purchase details. The 2026-10-21 live catalog has 2,918 items with zero verified price pairs; local changes have not run.

- Concurrency audit: review design-docs/Concurrency-Performance-Audit-2026-10-21.md. First establish device baseline after the day-card crash fix, then extract value-based planner scoring with revision guards; keep day selection/persistence ordered. Preview sharing/cancellation and derived-cache work follow; parallel worker counts require measurement.

- Planner crash follow-up: Dor rebuilds/runs on the device, then checks today/upcoming cards, evening look, details, advice dismissal and worn/empty states. Deferred section boundaries fix the oversized eager card type; the original crash was inspected in the paused session, but the changed code has not run.

- Latest shopping review: pull/build only when Dor chooses; check photos on a slow network, fit explanations, purchase/Undo/receipt sync/export, and shorts with positive/negative weather feedback. Publish the crawler only when requested, then inspect refreshed verified offers. The downloaded 2026-10-19 catalog had 3,213 products with image URLs but no verified discounts. design-docs/Shopping-2026-10-21.md supersedes older strict-photo/MainActor/feedback-only-purchase notes.

- Photo tools owner review: web results for a named/branded item, an empty result falling back to the browser or a product link, and blur face/background on a mirror photo versus a flat product cutout. The wardrobe photo must not be uploaded. No build/tests/simulator.

- Catalog publication: inspect the next manually dispatched Shop catalog run and catalog-data report for successful refreshes and verified price pairs. App UI/ranking/photo changes are local and are not part of this focused crawler publication.

- Publication authorized for the complete 2026-10-18 local change set; after merge, pull main in Xcode and review shopping, planner and photo flows on device. Inspect the next live catalog report; runtime/performance acceptance remains pending.

- Shopping purchase/variety follow-up: owner check of reported compile-error fix, visible purchased actions, complete companion previews after feedback, and pants variety with multiple suitable bottoms (including locked/only-compatible cases). Source-only changes; no agent build/tests/simulator. Details: `design-docs/Personal-Shopping-2026-10-18.md`.

- Shopping tab/preferences follow-up is local: review department defaults/legacy choices, empty-wardrobe manual browsing, saved preference sync and item-only photo fallback (`design-docs/Personal-Shopping-2026-10-18.md`). Automatic department uses only explicit retailer-linked evidence; missing evidence asks for a choice. Person/frame photo selection remains heuristic and needs real-device image/scroll review.

- Owner review: close planner Apply advice, reopen the planner, mark the look worn (including widget/calendar refresh), and check that the next day remains eligible. Manual dismissal is local per date/look and does not train taste.

- Personal shopping is implemented locally (`design-docs/Personal-Shopping-2026-10-18.md`): owner review of relevance, upcoming/seasonal/outfit previews, RTL and latency is pending. Publish the updated crawler when authorized and inspect real retailer prices/color/stock plus `il/report.json` after a real run; old unverified discounts remain hidden until refetched. Conversion and actual purchased-item wear are not measured.

- Audit A01/A02 and item gallery are merged in PR #34; Dor reports they work. A05 and A06 shared content/wardrobe photo tools are implemented locally, pending owner device review. See `design-docs/iOS-Design-Performance-Audit-2026-10-18.md` for the photo discovery/segmentation limits and review matrix. Whole-web reverse-image search, gallery asset sync, root theme ownership, remaining legacy surfaces and measured performance remain separate follow-ups, selected by Dor.

Ideas, not commitments. The owner picks what to do next.

- Design review phase 2 continuation (`audits/design-review.md`): shared content surfaces and wardrobe search/density are now implemented locally (A06); owner visual review comes first. Remaining ideas: glass only on controls (bars, ✓ button, toasts, save bars), content cards as semi-opaque "paper" (`DS.Surface.content`), no shadows on glass, `GlassEffectContainer`, dark mode that follows the system, Reduce Transparency / Increase Contrast. Then 3 Today hero + one nudge slot, 4 wardrobe search/zoom/adaptive grid, 5 add/edit save bars, 6 iOS 26 nav (tab minimize, search tab, today's-look accessory), 7 iPad. iOS 26 APIs behind `#available` in `GlassKit.swift`.
- Social phase A, no server (`plans/profile-social-direction.md`): custom camera (timer, raise-hand shot), share a look to Stories + monthly "Wrapped", profile highlights. Phase B (feed between users) is on hold until Dor picks a server.
Agreed direction (2026-10-04): understand the user better with low-effort, on-device signals,
and recommend from that. Wardrobe gaps and the trip packing list have shipped; smarter stats is next.

- User understanding: feed implicit signals (`.replaced`, not-worn looks, dismissed outfits,
  feedback kinds) into `TasteAffinityBuilder` as soft negatives; today taste uses only
  love/wear/favorite on garments.
- Smarter micro-questions: extend `MicroQuestionCard` beyond brand, max one per day, picking
  the question with the most information (e.g. "you often say too cold, do you run cold?",
  "never worn, still love it?").
- On-device AI (FoundationModels, iOS 26, already used by `LookExplanationService`): weekly
  cached "style portrait" and natural-language gap explanations. No server, no per-tap calls.
- Smarter stats: optional purchase price → cost per wear; owned vs actually worn per
  category/style; items to donate; too-cold/too-warm trends; most swapped-out items.
- Split `OutfitPlannerView.swift` into smaller files (variety, persistence, drag & drop).
- Remove the unused `DeepLabV3.mlmodel` / `DeepLabSegmenter`, `VisionAutoCropper`, `ImagePostprocess`.
- AI plan steps 3–6 (`plans/ai-everywhere.md`): background AI queue + nightly backfill, best-photo
  pick + duplicates, look photo → wardrobe items, "ask the wardrobe".
- Remove legacy `OutfitView` / `ContentView` if confirmed unused.
- Sizes: use body measurements for brand size advice and in-stock matching (needs a product/stock source).
- Shop picks next: close the loop (an item marked "I bought it" or added from a catalog link → count its wears as
  the real label), visual similarity on the top picks, price-drop alerts on saved items (subscription idea), more
  stores (Zara, Factory 54, Renuar) after checking `il/report.json`.
- Show the learned love on the item (read-only) or use it in Stats ("items you love but rarely wear").
- Widget next steps (`plans/widget-review.md`): lock-screen widgets, Control Center / Action button controls
  ("add item", "mark today worn"), swapping a single item from the widget, Smart Stack relevance in the morning.
  The widget can't run the recommender or write SwiftData: the app prepares everything and applies taps on open.

## When you finish a task

Append to `docs/LEARNINGS.md` (newest first):

```
## YYYY-MM-DD — one-line title
- **Did:** what changed
- **Why:** the actual problem
- **Watch:** pitfall the next agent will hit
```

Update the standing sections of this file only when a rule or fact changes, not for every feature.
