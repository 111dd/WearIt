# Learnings

Newest first. Written by agents, for agents. Keep each entry short.

## 2026-12-31 — A build a free Apple ID can sign
- **Did:** `FreeDev` configuration + "WearIt Free" scheme with its own bundle id, empty entitlements and `WEARIT_FREE` (`AppCapabilities`).
- **Why:** with the membership expired, Xcode refused to sign iCloud, WeatherKit, Sign in with Apple, push and App Groups.
- **Watch:** `CKContainer.default()` traps without the iCloud entitlement, so every CloudKit call must check `AppCapabilities.iCloud` first. Don't put the Personal Team ID in `project.pbxproj`; it comes from `WEARIT_FREE_TEAM` in `Secrets.xcconfig`.

## 2026-12-27 — Shopify shops: read /products.json, and check a shop from GitHub, not the container
- **Did:** Renuar, Factory 54 and Story in `stores.json`; `probe_stores.py` reports robots, sitemaps, sample pages and a Shopify scan; `genderCollections`, `excludeProductTypePattern`, `SHOPIFY_PAGE_LIMIT`.
- **Why:** Dor wanted more shops. Shopify's JSON gives every color, size and stock state for a whole store in a few dozen requests, where a page crawl gets one variant per page.
- **Watch:** Claude's container can't reach shops; push the probe in a temporary workflow and read the job log. Zara and Pull&Bear (Inditex) answer 403 to datacenter IPs for everything: don't try to get around it. Factory 54's titles carry no department, so without the collections ~70% of its items would be "unknown". A store's size strings can fool `mapSize` ("(M) FR 38" looked like waist 38).

## 2026-12-27 — Don't clear the window: the background stops taking touches
- **Did:** `ClearHostView` keeps the window solid black behind the wallpaper, `ClearHostingBackground` stops before the window, and scroll views get a 1% background instead of `.clear`.
- **Why:** every screen scrolled only when the drag started on a tile. All hosts and the window were clear and the wallpaper has `allowsHitTesting(false)`, so nothing under a finger between the cards counted as drawn. Developers report the same for clear keyboard extensions, where a nearly clear color fixes it.
- **Watch:** this is the likely cause, not a reproduced one. If Dor still can't scroll, read the `WEARIT-TOUCH down` lines before changing more. A view added inside one screen can't fix this, because the touch is lost before UIKit looks for a view.

## 2026-12-27 — One tile for every wardrobe item; the background still doesn't scroll
- **Did:** `WardrobeTile` (4:5) for cutouts and photos alike; `ImageStore.loadGarment` frames a photo around the garment (`GarmentCutoutService.garmentBox`, Vision mask) in that shape; `TouchProbe` logs what takes a drag in development builds.
- **Why:** framing a photo tightly around the garment made the garments alike but every picture kept its own shape, so the rail still looked uneven. Dor compares the frames, not the clothes in them.
- **Watch:** a plain view behind the scroll content did not fix scrolling from the background (see the entry above). Changing the framing needs a new `Miniature.fileSuffix`, or the old copies in Caches stay. Vision's mask fails in the Simulator; the middle of the photo is shown then and is not stored. The tile is light in dark mode too, so don't put semantic colors on it. Only the main photo is framed: a label or a detail photo has no garment to find.

## 2026-12-27 — The wardrobe answers a tap at once
- **Did:** `WardrobeRails` and `WardrobeGarmentGrid` are `Equatable` views; chips rebuild at once and only typing is debounced; `WearHistoryService.latestWearMap(in:)` reads off-main; `prepareQuestion` runs on `didEnterBackground`; `WardrobeShelf.order` / `moving` hold the user's order; `WardrobeShelfPage` has its own state for type and category.
- **Why:** all filters shared the search field's 0.2 s debounce, which felt like a slow tap, and any change of state on the screen rebuilt every visible rail. Found by reading, not measured.
- **Watch:** the closures of the compared views aren't compared: they may read `@State`, `@AppStorage` and the store, never `allGarments`. After a delete call `applyFilters()` directly; `rebuildVisibleGarments()` can wait for the history while the deleted item is still on screen. Read `WeatherCenter.shared` in the wardrobe, don't observe it there. Replaces the 2026-12-24 note that the question waits for 5 quiet seconds.

## 2026-12-27 — Photos of a shop card page in place
- **Did:** `ShopCardPhotos` (paging `ScrollView`) replaced the single card photo; `ShopProductPhotoService` streams `Photo` (image + address) so the pager knows which photo the first page chose and does not show it twice; `ShopLayout` switches `ShopPickCard` between large, grid and list.
- **Why:** seeing another angle meant opening the details page, and one card per screen is not how everyone wants to browse.
- **Watch:** most products have 3 to 7 photos, some over 50. Every page that holds an image costs memory and a place in the download queue, so keep `isNear` / `isUrgent` and ask for a `side` that fits the layout (1200 / 640 / 480). The tap is a gesture on the pager, not a `Button` around it.

## 2026-12-27 — A shop card is about the item
- **Did:** `ShopPickCard` is a full-width photo with the text and buttons under it; the card photo (now `ShopCardPhotos`) asks for a sharper photo with the item centered (`ShopPhotoFraming`) and drops it when the card scrolls away.
- **Why:** the item was 104 pt wide next to six lines of text, and shops leave different margins, so items looked small and off-center.
- **Watch:** card photos are about 4 MB each when decoded: keep the `onDisappear` release and the service's cache limit. The crop runs only on a plain background and never crops a side where the photo already cuts the item; when unsure it only trims the 3:4 shop photo to the 4:5 card. Keep the low contrast limit, or white clothes on white are cropped to their print.

## 2026-12-24 — What RootView observes, every tab pays for
- **Did:** `RootView` no longer observes `CloudKitSyncMonitor` or `WeatherCenter`; the wardrobe's path lives in `WardrobeNavigation`, read only by `WardrobeNavigationStack`; chips there are plain; work for a page starts after the zoom (`WardrobeNavigation.transition`).
- **Why:** An `@EnvironmentObject` redraws its view on every publish, used in the body or not. `RootView` builds new tab values, and a tab with a reference type in `@State` never compares equal, so each sync event redrew all tabs. Found by reading the code and Dor's log, not measured.
- **Watch:** Don't add `@EnvironmentObject` to `RootView`; observe in the small view that shows the value. `WardrobeNavigationStack` must keep its root as a stored value, not a closure. Glass inside scrolling content logs `glassEffect() tried to update multiple times per frame`: keep glass on bars and floating controls.

## 2026-12-24 — A tap in the wardrobe redrew the wardrobe
- **Did:** Garments in the wardrobe are separate `Equatable` views with a lazy menu view; wear history is read in `Task.detached` with its own `ModelContext` (`GarmentWearHistory`); the daily question is prepared after the screen settles; `WardrobePhotoLoader` decodes in two lanes; opening an item shows `GarmentDetailView`, not the form.
- **Why:** `NavigationStack(path:)` state lives on the screen, so every push re-ran its body, and each garment's `contextMenu` content was built inline with dozens of localized strings. `EditGarmentView.onAppear` also synced brands and read every wear event while it opened. Found by reading, not measured.
- **Watch:** `WardrobeShelfItem` / `WardrobeGridItem` don't compare `onAction`, so it must not capture values that change with the screen (read the store or `@State`). Don't put `@Query` for wear events back on `WardrobeView`: it refetches on every save. In a horizontal `ScrollView`, `containerRelativeFrame(.vertical)` belongs on the scroll view, not on its pages. `refreshDayLook(around:)` skips the decision log on purpose: the user never saw the look it starts from.

## 2026-12-24 — The wardrobe hangs on rails, without cards
- **Did:** One rail per kind of clothing (`WardrobeShelf`, `WardrobeShelfRow`), frameless photos (`WardrobePhoto`), one options menu and one chip row instead of four toolbar buttons and three chip rows.
- **Why:** Frames, color dots and badges around every item were louder than the clothes, and the filters took the top of the screen.
- **Watch:** The shadow is part of the cached image and differs in light and dark, so the cache key includes the appearance; don't add a live `.shadow` to scrolling cutouts. Pushes go through `Route` in the stack's typed `path`; add a case there instead of a view-based `NavigationLink`. `showsShelves` and `shelfGroups` are set together in `rebuildVisibleGarments`; reading `layout` in the body shows one layout with the other's items for a moment.

## 2026-12-24 — The calendar month shows looks, not dots
- **Did:** Every month cell draws the day's look as one small image (`CalendarLookThumbnail`, `CalendarLookRenderer`). Tapping a day folds the month into the week.
- **Why:** Dots say that something was planned, not what. The month is about 550 pt tall now, so the day card is below the fold and a tap that only moved the selection would look like nothing happened.
- **Watch:** Stored garment thumbnails are JPEG and have no transparency: use `ImageStore.loadMiniature` for small cutouts, not `loadGarmentPreview`. Change `anchor`, `selectedDate` and `isExpanded` together (`show(_:expanded:)`); fixing the anchor in `onChange` flashes the wrong week. Grid cells are reused between months, so a cell must check that its image belongs to its current look.

## 2026-12-24 — Owning a lot of something is taste, not a reason against it
- **Did:** `redundancy` in `PurchaseScorer` counts only repeats of type, color and brand; `colorHabit`, `brandLove`, `typeFamilies`, `inSeason`; category costs in `diversified` follow the wardrobe.
- **Why:** with many similar items the old penalty reached its maximum and removed them all. Invented wardrobes of ten items never showed it.
- **Watch:** test ranking changes with a wardrobe that repeats itself, and compare bought with dismissed products before trusting a list that looks nice.

## 2026-12-24 — Measure the build the user actually runs
- **Did:** saved mappings keyed by `mappingVersion` only, `ShopCatalogService.loadSaved` after launch, photo queue that fills empty tiles first.
- **Why:** optimized Mac timings hid that a development build maps the catalog about eight times slower, and that each Xcode run threw the saved mappings away.
- **Watch:** measure with `-Onone` too. A forgotten `mappingVersion` now leaves old types and colors on screen.

## 2026-12-24 — Shopping was slow to download and blind to Hebrew
- **Did:** `isPartial` first load by department, parallel downloads, `MappedProduct` files, `hasSameDescription`, `ShopPicksEngine.trigger`, memoized `resolvedDepartment`; wider Hebrew names in `ProductFieldMapper`; `likeness` between colors, look quality, stylist opinion, `idea` and repetition costs in `PurchaseScorer`.
- **Why:** measured on a Mac with the live catalog (22,000 items): a first load took 65 s because files came one after another and nothing showed until the last; now 1.2 s to the first products and 22 s to all. A later cold start took 0.35 s. Twelve of the first 20 picks for a sample casual wardrobe were near-identical jeans, because every plain match tied at the same score.
- **Watch:** raise `mappingVersion` when the mapper changes. Never fill the held For You places while `isPartial`. Put only counts and revisions in `trigger`; the full `signature` runs once per rebuild. Color names of three letters must stand alone ("חול" is inside "חולצה"). Sample wardrobes are not Dor's taste: judge quality from his own picks.

## 2026-12-24 — Complete the look, checked against the real catalog
- **Did:** `PurchaseScorer.completions` (gates of For You, then whole-look score with the product in it), `ShopRankingWorker.complete`, `LookCompletionView`, a planner button; title mapping reads the words before " עם " first, knows "טי שירט" / "חולצת" / "נעלי", and drops shoes and accessories sold in clothing sizes.
- **Why:** For You answers "what should I buy", not "what does this look need". The first run on real products offered T-shirts as shoes, which types and made-up test data could not show.
- **Watch:** try mapper or ranking changes on the published catalog (`origin/catalog-data`), not only on sample titles. Completions never change the planned look and are not cached. Same-type swaps are left out on purpose. An empty result is a valid answer, so do not lower `replacementGain` just to fill the screen.

## 2026-12-24 — Stylists are opinions on top of the score
- **Did:** `Stylist` (JSON in `UserProfile.stylistRaw`), `StylistRules`, `StylistView`, `LookSelection.stylist`, `.stylist` look reason, `PurchaseScorer.Input.stylist`, `replanAllDays` in `.calendarUnderstandingChanged`.
- **Why:** style choices only reached Shopping, and nothing asked how the user wants to look. Real stylists start from the client's life and existing wardrobe, then bring a point of view.
- **Watch:** the bonus goes into `rank`, never into `lookScore` (the taste exam compares logged scores). No stylist chosen means the old ranking. The department lives only in `shoppingPreferences.department`; it is whose clothes to style with, not a gender field, and it never hides owned pieces. Characters are ways of dressing: no real people's names. Tables in `StylistRules` are built once on purpose.

## 2026-12-24 — Taste model that has to earn its place
- **Did:** `TasteFeatures`, `TasteModel`, `TasteTrial`, `TasteModelStore`, `LookSelection` (rotation, curiosity), `TasteQuestion`, `TasteInsight`, `TasteInsightsView`; `ScoredLook.rank` and an optional `selection` in `rankLooks` / `suggestOutfit`; `.compared` decisions; `TasteModelTests`.
- **Why:** the old weights learn single traits, once per event, with no idea of context, pairs or how unsure they are. In simulated users the new model was ahead for 45% of clear tastes after 120 days, 90% of strong ones, and 4-8% with no taste at all, so an early "still learning" is expected.
- **Watch:** never put the taste bonus or rotation inside `combinedScore` or `lookScore`: the logged score is the baseline of the exam. Pass `selection` only where the planner picks a look (not Style Swipe, trips or change advice). A new `LookDecision.Kind` must be handled in `TasteModel.examples`. Feature names are stored in the saved model and in the muted list, so renaming one orphans old corrections. Warmth feedback is not taste. Real accuracy is unknown until Dor has enough logged choices.

## 2026-12-24 — Look choices are logged as training data
- **Did:** `LookDecision` (values only), `DecisionLog` (append-only JSON lines in Application Support), `LookDecisionRecorder`, wired in the planner, calendar, wardrobe, widget and Style Swipe; rewrote `RecommendationHitRate`; added `TastePredictionTest`; export `schemaVersion` 4 with `lookDecisions`.
- **Why:** the model learned from each event once and the context was lost, so a new model could be neither trained nor compared. The old hit rate counted "love" as worn and ignored refreshes.
- **Watch:** record before `learn…` and before love scores or wear dates change, or the saved score already holds the answer. Any new way to change, judge or wear a look needs a `recordDecision` call. Swaps always follow the model's own top pick, so test picks only against the other offered pieces. Unknown weather is stored as nil, not 20°. The log is per device and is not synced.

## 2026-12-24 — Permission prompts live in InfoPlist.strings
- **Did:** EN/HE text for camera, location, photo library and add-to-photos in both `InfoPlist.strings`; `NSPhotoLibraryAddUsageDescription` in `Info.plist`.
- **Why:** the defaults in the build settings are Hebrew, and only the calendar prompts were localized. The share sheets offer "Save Image", which needs the add-to-photos text.
- **Watch:** a new permission needs its key in `Info.plist` or the build settings plus text in both `InfoPlist.strings`; the strings alone do not declare it.

## 2026-12-24 — No invented weather, and Open-Meteo hours parse
- **Did:** `ForecastService` falls back to Open-Meteo (`OpenMeteoProvider`), then `isUnavailable`; `WeatherCenter.isForecastUnavailable` drives a line on the day card; `SeasonalTemperature` replaces the fixed 20° planning default; `WeatherService.hourlyDates`; key removed from `project.pbxproj`.
- **Why:** a WeatherKit or location failure showed random temperatures and rain as if real. `ISO8601DateFormatter` rejects Open-Meteo's local "yyyy-MM-ddTHH:mm" times, so every hour was dropped and only the current weather was used.
- **Watch:** `forecasts` can now be empty, and `updateForecasts([])` leaves the board as it is. The unavailable flag is part of `DayCardSignature.forecastKey`; without it the memoized card would not show the line. The saved location is used after a timeout, never after a refused permission. Looks planned on the seasonal assumption are not replanned when a forecast arrives (fill-missing only, as before).

## 2026-11-14 — Garment seasons are a set, not one label
- **Did:** `Garment.seasonsRaw` + computed `Garment.seasons`; `SeasonSuitability.concrete` / `expanded` / `automatic(label:warmth:)` / `legacyLabel(for:)` / `tempRange(for:)` / `label(for:)`; multi-select `SeasonSelector`; wardrobe and planner filters, `TemperatureComfort.seasonMatch(seasons:)`, `PurchaseScorer.isSeasonal`, `ShopRankingWorker` snapshot, shop cache hash, two tests.
- **Why:** one label per garment forced a summer + spring/fall piece into "summer" (hidden by the current-season filter in October) or "all season" (shown in January).
- **Watch:** read `garment.seasons`, never `seasonSuitability`, which is now only the stored label (type defaults, AI, older builds). There is no migration: while `seasonsRaw` is nil the set is derived on every read, and it is widened by warmth only when `"season"` is in `aiEnrichedFieldsRaw`, so anything that copies a garment must copy `seasonsRaw` and the provenance list too. Writing `seasons` sets the legacy label to `.allSeason` for two seasons on purpose. `.allSeason` is not a filter chip any more; iterate `SeasonSuitability.concrete` in UI.

## 2026-11-13 — Shopping load: the catalog mapper was the bottleneck
- **Did:** `ProductFieldMapper` (`score`, `containsBytes`, `isNormalized`, scalar-based `normalize`, `standaloneShorts`, `onePieceType(inNormalized:)`, `mentionsRing`, static `itemTypeKeywords`), `ShopCatalogService` (`CompiledPattern`, `mapConcurrently`).
- **Why:** `bestScore` normalized its haystack (a 2 KB Terminal X path) and every phrase with a regular expression on each call, a few hundred times per product, and `String.contains` went through Foundation. Every cold open paid about 50 s of CPU before any product could appear.
- **Watch:** inside the mapper use `score(text, phrases)` and `containsBytes` on text that is already normalized; `bestScore` and `text.contains` on long paths bring the cost back. To check a mapper change without building the app, compile `ProductFieldMapper.swift` + `GarmentTypes.swift` with small stubs (`BarcodeProduct`, `BarcodeLookupError`, `SleeveLength`), run old and new over the published catalog and compare the output files byte for byte. `ShopFeedbackStore.signals`, `searchFeedback` and `resolvedDepartment` still call `ShopCatalogService.map` on the main actor for every remembered product.

## 2026-11-13 — Shopping: ignored For You picks give up their place
- **Did:** `Logic/ShopImpressionLog.swift` (seen days per product, UserDefaults), `ShopImpressionVisibility` on For You cards in `ShopPicksView`, `resting` + `restingIDs` in `ShopPersonalSelection`, `ShopFeedbackStore.lastReaction`, `exposureSurfaceActive` for the Shopping tab in `RootView`, reset in `AccountDataService`, two tests.
- **Why:** a held slot was freed only by "Not for me", a purchase or 14 days out of the ranking, so a pick the user scrolled past every day stayed for good and nothing showed which picks were actually seen.
- **Watch:** `ShopImpressionLog` is deliberately not an `ObservableObject`; publishing each impression would redraw the 2,000-line shopping view. Today never counts toward staleness, so picks change between visits, not on screen. A resting product must also be excluded from replacements, or the best-ranked ignored pick takes its own slot back at once.

## 2026-11-13 — Shopping: optional reason after "Not for me"
- **Did:** `ShopDismissReason` + `dismissReasons` in `ShopFeedbackStore.State`, focused attribute blame and `priceLimits` in `signals`, `pricePenalty` in `PurchaseScorer` (quick and final score), per-attribute negatives in `ShopSearchProfile`, `ShopDismissReasonBar` in `ShopPicksView`, seven EN/HE strings.
- **Why:** one dismissal counted equally against the product's color, brand, type, style, fit and pattern, so a "too expensive" or "wrong color" tap also pushed down a brand and type the user likes. There was no price signal at all.
- **Watch:** `dismissReasons` stores raw strings on purpose: `State` is one Codable blob, and an unknown enum case would fail the decode and wipe all shopping feedback. `pricePenalty` is ordering only; keep it out of `prior` and the gates. The preference model is still trained at dismissal time, before any reason is known.

## 2026-11-13 — Shop catalog: prioritised crawl, split files, children's-item rule
- **Did:** `scripts/catalog/build_catalog.py` (sitemap title/lastmod hints, `unusable_reason`, `state.json`, `order_new_pages`, `write_shards`, stores in threads, `maxSeconds`, `excludeUrlPattern`), `.github/workflows/catalog.yml` (previous run read as a folder), `stores.json`, `Services/ShopCatalogService.swift` (index + files, `childrenPattern`, `classifyAudience`, `isChildrensItem`).
- **Why:** the catalog held about 4% of Terminal X, new pages were fetched in sitemap order, non-product pages were refetched every night, and about half of the stored items (children's, homeware, cosmetics, sold out) were ones the app discards. The app also dropped adult items because Terminal X's `categoryPath` is a list of every collection a product appears in, not a breadcrumb.
- **Watch:** the shards are the crawler's own memory (it reads them back as `--previous`); `catalog.json` is a capped copy and must not be used as the source. `KIDS_PATTERN`/`unusable_reason` in the script and `childrenPattern`/`isChildrensItem`/`isNonWearable` in the app must stay in step, or the crawler drops items the app would show. `APPAREL_HINT` only orders the queue; do not turn it into a filter. A cached file's name includes its hash, and the app deletes every other file in `Caches/ShopCatalog` after a successful index load.

## 2026-11-13 — Review fixes: bundle contents, photo search, held shopping slots
- **Did:** moved design notes to `design-docs/` and the quality-report tool to `scripts/`; removed DuckDuckGo/Bing scraping from `GarmentPhotoDiscovery` (product-link import only); `ShopPersonalSelection.updatedSlots` frees a slot for an owned product at once and for a product missing from a non-empty ranking for 14 days; widened the "dress as adjective" list in `ProductFieldMapper`.
- **Why:** `WearIt/WearIt/` is a synchronized Xcode folder, so every `.md`/`.py` in it was copied into the app; the scraping used an unofficial token and a fake Safari User-Agent; bought or delisted products held a For You slot forever; "Dress Loafers" mapped to a dress in category top.
- **Watch:** never add non-app files under `WearIt/WearIt/`. `docs/` is served publicly by GitHub Pages and the repo is public. A hand edit of `project.pbxproj` is silently reverted while Xcode is open. An empty ranking must not start the 14-day absence clock (cancelled or not-ready results are empty). Keep nouns that also follow a real dress ("tie", as in "dress tie waist") out of the adjective list.
## 2026-10-25 — System light/dark appearance and shared surfaces
- **Did:** removed RootView/sign-in/gallery appearance overrides; added a neutral System default plus paired tinted palettes, semantic grouped cards/canvas, adaptive photo veil/accessibility and matching Settings previews. Sign-in/onboarding Apple controls and selected edit-chip labels adapt; EN/HE copy updated. Handoff: design-docs/System-Appearance-2026-10-25.md.
- **Why:** all built-in presets forced light appearance, and a photo's luminance forced dark/light regardless of device settings. Former white sign-in labels and pale-accent white chip labels did not suit both modes; dark content needed separation from the canvas.
- **Watch:** preserve explicit saved backdrops; no migration/reset or independent app mode toggle. The new System preset is the unset default. Background tint/photo never chooses color scheme. Dark/light changes recolor without re-decoding the photo; no live SwiftUI wallpaper blur. Reduce Transparency/Increase Contrast simplify wallpaper and strengthen borders. Legacy luminance metadata remains compatibility-only. This supersedes historical backdrop-driven appearance notes. Source review only; owner build/device/RTL/large-text/contrast review pending, no build/tests/simulator/app launch/rendered preview/commit/publication.

## 2026-10-24 — Shopping profile type-check complexity
- **Did:** responded to two owner-build type-check timeouts in ShopSearchProfile.swift by splitting support arithmetic and source scoring into typed helpers, adding explicit dictionary/set types, and replacing chained confidence/style aggregation with loops.
- **Why:** combined overloaded numeric expressions and nested map/flatMap/compactMap/sort inference made the new profile unnecessarily difficult for Swift's type checker.
- **Watch:** retain the same weights, left-to-right support sum, category evidence, first-product deduplication and score/ID tie order. Source review only; the next owner build must confirm diagnostics clear. No build/tests/simulator/app launch/commit/publication.

## 2026-10-24 — Local shopping engine foundation
- **Did:** implemented category-specific evidence/confidence and small brand/style/type ordering bonuses; shared Shopping/Stats preparation/coalescing/result cache, value-based background taste/gaps, one cheap product pass, canonical 400/300 shopping history, background catalog disk I/O and shopping signposts. Account deletion clears in-memory feedback/results. Handoff: design-docs/Shopping-Engine-Foundation-2026-10-24.md.
- **Why:** both screens repeated preparation before the ranker cache and supplied different wear histories. Global peak affinities overstated weak brand/style evidence. Incomplete worker garment snapshots dropped consumed favorite/wear/layer/occasion facts.
- **Watch:** preserve old eligibility/feature positions, 70 clothing + 10 accessories, complete previews, stable 20 slots and independent filters. Owned brand/type provenance is not reliably persisted, so use conservative reliability; default styles stay weak and bought/owned product identities count once. Minute expiry belongs in the cache key, not semantic post-await validation; an insufficient caller must not reset another screen's work. Cache TTL is lookup-bound, not a refresh timer. Source coverage helper stays deferred until consumed. MainActor signature/context snapshots remain; no new server/store/search provider, publication, build/tests/simulator/app launch or measured improvement.

## 2026-10-24 — Shopping discovery architecture and cost decision
- **Did:** source-reviewed current shopping retrieval/learning/performance and wrote design-docs/Shopping-Engine-2026-10-24.md with three options, official hosting/search pricing, staged implementation and privacy/retention boundaries. Dor asked to understand cost/differences before selecting a server; this is a proposal only.
- **Why:** current taste ranks the same Terminal X/Castro catalog after download; it does not choose search sources. Deep ranking/photo loading already run in bounded background paths, while preparation/signature work repeats before the cache. Shopping uses 400 wear events versus Stats 200, so their inputs are not equivalent.
- **Watch:** brand affinity can peak-normalize one weak brand to 1.0, and product style may be a type default; require evidence/provenance before routing. Preserve 20 held slots, 70 clothing + 10 accessory deep budget, filters and unknown-size/price evidence. Default search-result retention rights are not assumed. A server changes current no-server privacy statements. No app edits, build/tests/simulator/app launch/crawl/signup/deployment/commit/publication or measured speed/quality claims.

## 2026-10-24 — Actual-item outfit structure and stable accessories
- **Did:** continued Dor's selected Today-first direction with assigned-item-only balanced photo rows, a separate Add action and six stable manual accessory keys. Added dress/jumpsuit ItemTypes under the existing top category and an exclusive onePiece outfit slot; shared compatibility/allocation feeds planner, calendar, wardrobe, suitcase, product mapping and shopping previews. The widget leads with onePiece and recognizes accessory2…6; queued options validate the final locked merge and memo keys include lock flags.
- **Why:** fixed top/bottom placeholders and category-only allocation could pair a dress with pants or silently overwrite each new accessory. Explicit assignment/replacement/drag must validate all locks before clearing structural conflicts, and day refresh must not restore old pants after selecting a dress. Legacy .top dresses need semantic presentation/candidates while their stored maps remain unchanged on reading.
- **Watch:** never add/reorder Category values to represent onePiece (FeatureSpace uses positions). Keep original accessory key and use allocationSlot for multiple accessories; manual cap is six, automatic ranking still adds at most one. Keep partial core candidate pools: planner removes multiple locked slots before ranking and merges them later; globally requiring complete core lists would break protected looks. Complete shopping preview gates are separate. Explicit legacy edits may canonicalize to onePiece; hydration must not rewrite saved history. A removed/incompatible/committed evening link retains its previous evening assignment independently. Fill-missing skips planned/worn looks. No build/tests/simulator/app launch/commit/publication or measured speed/quality claims. Owner device cases: design-docs/Adaptive-Looks-2026-10-24.md.

## 2026-10-22 — Planner UX and evidence-based recommendation quality
- **Did:** wear/reaction prompts adapt to narrow widths and accessibility text sizes; 44pt targets, available-only VoiceOver actions, Reduce Motion status glyph, stacked day/date and work choices with Dynamic Type in the card signature. Prepared two sample-data interactive designs (היום במרכז / יום וערב), awaiting Dor's choice before the larger redesign. Existing worn-day collapse/evening footer and deferred non-generic card sections remain.
- **Did:** thermal samples preserve tooWarm/tooCold direction within the existing six-degree window; exact/type fallback uses eligible evidence and type/day/look selection is deterministic. New recommendation events refresh derived history. General feedback learns only the evaluated day pieces/look, without recomputing unseen day/evening alternatives as negatives; actual pairwise swap learning stays. Alternatives require two core changes when possible and one only when exactly one eligible core slot varies; entirely fixed looks are not duplicated.
- **Why:** opposite-temperature penalties and stale derived evidence could distort comfort; invented rejected alternatives could distort taste and add ranking work to feedback actions. Strict two-piece differences suppressed all alternatives for one-top/one-bottom/multiple-shoe wardrobes. Fixed prompt rows shrank or crowded larger text.
- **Watch:** no reset/replay of historical weights, new stored model, weakened availability/lock/target gate, feedback-triggered replanning or measured improvement. Export schema 2 now includes recommendation events, identities and time zone; scripts/recommendation_quality_report.py compares response-received windows and garment-days from local JSON/ZIP without photos/network. Count responding looks, never recommendation acceptance/accuracy; flag legacy ownership, missing arrays and partial windows. Cutover means actual first device use, not source-edit date. Tool/source review only; no tool execution/build/tests/simulator/app launch/publication. Local file browser preview was denied; no workaround attempted. Details and owner cases: design-docs/Planner-UX-Recommendations-2026-10-22.md.

## 2026-10-22 — Compact worn-day looks and an evening footer
- **Did:** today's resolved worn day look becomes a thumbnail summary with explicit reopen/collapse, while evening remains fully accessible. Work/own-clothes controls hide for that worn day; one footer adds an evening look through the existing generation/persistence path with an idempotent enable guard. Expansion is date-keyed local presentation state. Existing feedback/capture controls remain; `PlannerDayState` equality includes feedback/temperature and `DayCardSignature` includes resolved status, compact state and capture eligibility. Explicit calendar opening expands the requested look.
- **Why:** completed looks occupied the full card and the evening option was buried in a menu/work row. Hidden detail work continued during rendering; memoized cards could retain old reactions or a photo prompt after capture. Missing-slot hints now check the identical eligibility base without running AI ranking, and reuse one recommendation context. See [Apple's SwiftUI performance guidance](https://developer.apple.com/documentation/Xcode/understanding-and-improving-swiftui-performance) on avoiding expensive body computations.
- **Watch:** collapse uses `lookWearStatus(.day) == .worn` plus today's date, never `isConfirmed`/WearEvent presence (preserved history can outlive a replacement). Keep deferred non-generic `DayCardSection` boundaries from the stack-overflow fix. Effective detail visibility gates explanation tasks while collapsed. Compact summaries disable swipe replacement; expand to edit or use the day menu to undo. No build/tests/simulator/app launch/publication or measured latency improvement; owner device/RTL/large-text review remains pending. Full planner/widget scoring still uses the existing UI-actor paths; this is a focused rendering improvement, not the broader concurrency audit implementation.

## 2026-10-21 — Independent shopping filters and completed offer catalog
- **Did:** replaced the shared mutually exclusive filter enum with per-mode ShopResultFilters; category/type/deals/saved intersect and personal intent stays separate. Removed visible department picker/summary and moved preferences/next-season control into mode-specific menus. Explore seeds department once, applies draft filters only on Apply, and routes Saved through the same query/stock/department/attribute/pagination pipeline. Added scoped clear/remove-Deals actions, correct global-vs-filtered empty messages, and forced ETag catalog refresh on offer requests.
- **Why:** mode changes deliberately kept the shared Deals selection, so Explore inherited an empty offer-only list; selecting a category overwrote Deals/Saved. Cached catalogs could wait six hours even after the corrected crawler published new prices.
- **Watch:** no mode switch may mutate the other mode's filter state; profile changes reset both. Clear stale item type only when category changes. Compare completed browse request identity and cancel on inactive mode; filter changes do not train taste or replace the held For You set. Unknown bookmarks cannot claim evaluated personal intent. Existing account department is only an initial Explore seed, not a live cross-mode binding. No fabricated discounts or relaxed freshness gates.
- **Live result:** run 39650673399 on main merge 681d027 completed successfully; catalog generated 2026-10-21T19:54:27Z has 3,643 raw products and 954 verified reductions of at least 5% (593 Terminal X, 361 Castro). 192 are labeled men before app adult/department/category/stock/personal gates. Existing app can pull to refresh this data; local filter/UI changes need an owner build. Source audit only; no build/tests/simulator/app launch/new publication. This supersedes earlier pending-crawler and visible-department/shared-filter guidance.

## 2026-10-21 — Explore department isolation and category browsing
- **Did:** Explore inherits saved/resolved department until explicitly overridden, uses visible Men/Women/All controls and the same temporary filters from its toolbar, retains department on clearing optional filters, filters saved items by department, keys visible results to the completed browse request, and groups products by category with optional item-type chips and localized category/type search.
- **Why:** Explore initialized its independent preferences to All while the top toolbar edited the personal profile; changing that profile to Men did not change Explore. Debounced background filtering also left old results visible after the department changed. The catalog list interleaved categories.
- **Watch:** keep temporary browse preferences independent of saved profile/taste training. Unknown clothing still needs explicit department evidence; never infer gender from photos or blacklist garment silhouettes. Keep result-key checks before showing old rows, include profile/type in request identity, reset type/limit on category change, and preserve the selected department when clearing color/brand/style filters. Accessories remain explicit. Source review only; no build/tests/simulator/publication. Device checks and details: design-docs/Shopping-2026-10-21.md.

## 2026-10-21 — Stable shopping selection and real purchase evidence
- **Did:** profile-scoped persistent For You slots (up to 20), observable semantic revision shared with Stats, dismissal-only replacement, retained-ID deep scoring, relevance-gated useful-deal priority, all-source photo/detail sheets and bounded 1200/1600px gallery loading with a 64 MB cache cap. Crawler fixes Hebrew URL requests, skips Terminal X navigation URLs, reads selected-product/color images/material/size/stock and reports actual attempts/refreshes.
- **Why:** the live 2026-10-21 catalog still has 2,918 products and zero old/current price pairs or verification flags; the updated parser was local only. Save/open/background refresh reranked recommendations, and cards did not expose all purchase facts.
- **Watch:** only Not for me releases an occupied For You slot; bought/unavailable/unsuitable entries hide without automatic substitution. Empty slots may fill; explicit shopping preference edits reset selection, photo-mode edits do not. Order may reflect new value among the same products. Recheck held IDs inside the bounded scoring budget, never bypass relevance/stock/weather gates. Compare semantic selection state before publishing revision to avoid rerank loops. Gallery cannot show photos absent from the source. New offers require crawler publication/refetch; no invented prices, measured fit accuracy, shipping or return terms. No build/tests/simulator/live crawl/publication; see design-docs/Shopping-2026-10-21.md.

## 2026-10-21 — Concurrency audit: background is not parallel
- **Did:** documented source-backed findings and a prioritized plan in design-docs/Concurrency-Performance-Audit-2026-10-21.md; checked current Apple concurrency/hardware guidance. No application changes or runtime benchmarks.
- **Why:** planner Tasks inherit UI isolation, yield only between full day calculations, advice cache misses score during rendering, and widget alternatives run before the existing background thumbnail coordinator. Local tile detached jobs outlive canceled consumers; shopping still prepares taste/gaps/signatures on MainActor before its worker.
- **Watch:** never detach the live ModelContext/model cache. Pure Sendable inputs and revision-checked ID results precede multicore work. Preserve sequential cross-day exclusion decisions, score/tie ordering, worn/locked states and exactly-once feedback. Actor methods serialize; more Tasks do not guarantee more cores. Reuse/invalidation and bounded image work precede raising concurrency. The crash trace is not a benchmark; profiling and parity checks remain owner-run pending work.

## 2026-10-21 — Planner day-card generic metadata stack overflow
- **Did:** read the existing paused-device LLDB backtrace/memory region without building, launching or resuming. Added six non-generic `DayCardSection` view boundaries, each storing a deferred `() -> AnyView`; `DayCardContainer` now stores its builder instead of executing it in init. Existing signature equality, task, groups, conditions, actions and transitions remain.
- **Why:** frames 0–79 repeatedly decoded nested Swift generic type metadata, followed by `dayColumn`'s VStack (line 886), eager container init and plannerContent. Fault 0x16b617f58 lay in inaccessible memory [0x16b614000, 0x16b618000), consistent with stack exhaustion while constructing the combined card. Separate computed `some View` helpers or erasing the already-built entire card do not cut that combined type.
- **Watch:** keep the type boundary non-generic and create the erased section inside its deferred body, not in the parent's builder. Keep Groups transparent to row layout and preserve garment list IDs. This is a bounded card-level fix, not blanket AnyView use. No new build/tests/simulator/app run, and no confirmation yet that the modified binary resolves the device crash; Dor must rebuild and check day/evening/details/advice states.

## 2026-10-21 — Shopping photos, fit, purchase records and contextual variety
- **Did:** progressive three-job shared photo loading with usable modeled fallback; actor ranking with value snapshots; clothing-first/explicit accessory feeds; explained fit estimates; automatic purchased-garment save with date/store/product identity, optional private synced receipt, export and scoped Undo; exact-link historical purchase backfill. Contextual comfort learns per garment/type/weather and preview pools rotate more owned pieces. Crawler reads paired product/color regular prices and reserves refresh budget for existing products.
- **Why:** serial strict photo rejection left blank tiles; bought only trained feedback; four favorites dominated previews; the live 3,213-item catalog contained no price pairs for discounts and older items were starved by new URLs.
- **Watch:** no model/context crosses the ranking actor. Never label fit as measured accuracy/probability; browsing has taste-only estimates. Do not blacklist shorts or use generic love as thermal evidence. Purchase dates are confirmation timestamps unless corrected; never infer from creation time. Receipt OCR is future work. Preserve manual unknown dates, variants and other agents' photo edits. Crawler needs authorized publication/refetch before live offers change. No build/tests/simulator or runtime measurements. See design-docs/Shopping-2026-10-21.md; this supersedes older MainActor/strict-photo/feedback-only purchase guidance.

## 2026-10-21 — Publish the corrected catalog crawler
- **Did:** Dor authorized merging the local crawler fixes and manually running Shop catalog. Publish only scripts/catalog/build_catalog.py and focused shared notes; the existing dirty app work is not included.
- **Why:** the live catalog has no verified old/current price pairs; Hebrew requests fail before network access and new URLs previously starved product refreshes.
- **Watch:** confirm the dispatched run uses the merged main revision, then inspect catalog-data timestamps, actual attempted/refreshed counts and verified discounts. A green workflow does not prove stores were refreshed. No app build/tests/simulator; outcome pending at publication.
## 2026-10-18 — Wardrobe photos: web search, plus look-style blur
- **Did:** "Find a better photo" searches the public web by the item's name, brand, type and color (DuckDuckGo, then Bing) and no longer ranks the shop catalog. A separate edit blurs face and background with `LookPhotoProcessor.renderEdited`, without the look post's 4:5 crop. The wardrobe photo is not uploaded.
- **Why:** catalog neighbors were the wrong tool; Dor wants a nicer photo from the internet, and the same face/background soften already used for a daily look.
- **Watch:** web image endpoints are unofficial and can return nothing; keep the browser and product-link fallbacks. Do not send the wardrobe image. `render` for look posts must stay 4:5; only `renderEdited` skips that crop. Save polish only when a toggle is on, and keep the previous cover. Person segmentation does nothing useful on a flat product cutout.

## 2026-10-18 — Photo search looks for the item, then its photos
- **Did:** catalog search ranks a saved product URL, brand, type, color and the user's own item name. A match gets several catalog angles; otherwise the closest on-device visual neighbors do. A saved page is fetched only when the catalog has no matching URL. Results stay in two groups.
- **Why:** one preview from each of 12 category neighbors rarely showed the actual product or its other photos.
- **Watch:** `matchesItem` is metadata identity, not proof of the same SKU. Do not drop a match because a flat-lay and a model shot have a large feature-print distance; use that distance only to order photos. Never upload the wardrobe image. Keep the 16-download and 18-second caps. Dedup catalog images by host and path. Do not fetch a product page when the catalog already has that URL.

## 2026-10-18 — Publish the complete local change set
- **Did:** Dor authorized committing, pushing and merging all current shopping, planner and wardrobe/photo changes through one PR.
- **Why:** bring main up to date so Dor can pull it in Xcode.
- **Watch:** publication does not imply device validation; no build, tests or simulator were run. Keep existing owner-review follow-ups.

## 2026-10-18 — Purchase actions and bottom variety in suggested looks
- **Did:** visible purchased buttons on full shopping/companion cards, existing feedback persistence/learning reused; dependent bundle previews removed until rerank after purchase/dismiss. Fixed search modifier dsField → existing dsFieldStyle. Shopping previews rotate per-bottom compatible alternatives within 0.04 of the best; rankLooks rotates unlocked bottoms among eligible alternatives within 0.06. No builds/tests/simulator/publication.
- **Why:** purchase action existed only in a long-press menu; independently picking the best combination kept reusing the same pants, and two-piece outfit diversity alone could change only top/shoes. Owner screenshot reported nonexistent dsField.
- **Watch:** never rotate the actual saved upcoming look or a locked bottom. Keep weather/availability and compatibility gates; one eligible bottom may repeat. Candidate pool remains four per category / 70 deep products, per-bottom preview options bounded by existing combinations. Do not drop a bought/dismissed core companion from a preview and leave an incomplete outfit visible; remove that dependent preview until rebuilt. Purchase does not invent/insert a wardrobe Garment. Use real DesignSystem modifier names; nothing here was compiled by agents.

## 2026-10-18 — Shopping defaults require explicit product-department evidence
- **Did:** dedicated Shopping tab, personal default + independent manual catalog browsing; optional JSON profile shopping preferences with draft Save, export/merge and legacy choice preservation. Department is a hard eligibility gate; colors/brands/styles supplement taste. Bounded cached serial public-photo worker checks visible product previews for person-free/studio images; neutral fallback when uncertain. EN/HE labels and explicit style phrase mapping. No build/tests/simulator/network acceptance/publication.
- **Why:** removing gender tabs alone let women's products score on shared colors/styles; UserProfile had no shopping-department preference. Catalog cards also blindly took the first (often modeled) image.
- **Watch:** never infer a user's gender/department from name/avatar/colors/sizes. Use explicit saved choice, prior men/women choice, or sufficiently consistent independent retailer-linked sources/purchases; one purchase is insufficient. Unresolved Automatic shows a choose-preferences prompt plus neutral candidates, not mixed clothing. Seed a legacy explicit choice into the settings draft so an unrelated Save cannot erase it; saving Automatic explicitly wins afterward. General browsing bypasses personal/minimum-wardrobe gates but keeps adult/department/stock validation; filter edits do not write profile or train. Product-only photos are heuristic, not guaranteed garment isolation; do not fall back to a known modeled shot when enabled. Cache by URLs/fetch/photo mode, bound downloads/queue/cache, cancel stale waiters; no wardrobe uploads or image-gender inference. Preferences are additive optional JSON, feedback remains existing device-local state. Handoff: design-docs/Personal-Shopping-2026-10-18.md.

## 2026-10-18 — Dismissible daily-look change advice
- **Did:** separate 44-point close button alongside Apply; date/look-scoped local dismissal in `PlannerChangeSuggestionVisibility`, hidden for worn looks, with stale Apply guards. No build/tests/simulator or publication. Other agent work and localizations preserved.
- **Why:** cached better-piece suggestions remained visible after confirming worn and had no dismissal action.
- **Watch:** visibility must be checked before returning advisor memo results. Include the visible `OutfitChangeSuggestion?` in `DayCardSignature`; otherwise `.equatable()` can keep the old card after dismissal. Read worn through `lookWearStatus` (legacy day fallback included), not WearEvent presence. Closing is presentation state in AppStorage, not dislike/recommendation feedback or a CloudKit save. Keys use actual date/look, not board indices; retain bounded recent dismissals. Undoing worn can reveal advice again unless manually dismissed.

## 2026-10-18 — Personal shopping, reliable offers and complete looks
- **Did:** replaced gender menus with personal useful/deals/upcoming/everyday/accessory/optional next-season picks; choice-weighted colors/brands/style/type/fit/pattern plus reaction attributes, weak visits and recent-purchase redundancy. Concrete owned-wardrobe previews, optional second purchase, saved/offline actions, content-based debounced rebuilds. Crawler now pairs same-variant prices/color/stock and preserves unknown availability; app requires verified recent offers. No builds/tests/simulator/publication; owner review pending (`design-docs/Personal-Shopping-2026-10-18.md`).
- **Why:** unlabelled products appeared in both gender tabs, accessories always had zero looks, weather was fixed at 22°C, planned looks were unused and Shopify could combine different variants into a false discount.
- **Watch:** keep structural personal/usefulness gates outside learned bias/discounts. Deep scoring remains bounded to 70 products; optional bundles must beat two complete single-purchase looks. Saved upcoming slots and persisted destination weather are read-only; never replan or mutate wears for shopping. Product fetchedAt, not catalog generatedAt, controls offer freshness. Old originalPrice values are unverified until refetched by the updated crawler; never use AggregateOffer.highPrice as a discount. Unknown/unsupported sizes and color scope cannot imply sold-out or exact-size availability; accessories have no category-wide usual size. Feature positions stay append-only, new state snapshots optional for v1 decoding. No gender inference, calibrated purchase probability, shipping/expiry promise, or performance evidence. Seasonal IL temperatures are heuristics. Feedback keeps existing one-user/device defaults scope.

## 2026-10-18 — A06: shared photography, native selection and photo discovery
- **Did:** shared quiet content surfaces, square whole-garment frames and cached off-main transparent-padding trim; wardrobe search/density/quick actions, Add/Edit native subject selection with existing garment candidates, opt-in catalog visual neighbors and product-link photo import. Optional photo source URL survives promotion/recrop and exports. No build/tests/simulator, visual evidence or live network imports; owner review pending.
- **Why:** fill-cropping and inconsistent frames hid clothing, while heavy content glass and title overlays competed with photos. Users need explicit control over which object and which photo represents an item.
- **Watch:** trim alpha only, never guess an opaque white background away. Use path+size cache keys, no UUID-only preview cache. Subject selection uses UIImageView + VisionKit imageSubject interaction; installed SDK has no imageSubject analysis type, so local text analysis initializes it. Native subjects may group a whole person; existing body-band choices are approximate, crop remains the fallback. Explicit Add selection invalidates AI generation and skips recutting. Discovery compares local feature prints with at most 12 public catalog previews; it never uploads wardrobe images and is not whole-web reverse search/exact-product identification. Manual link import cancels discovery. Always show compare/confirm; retain the old cover, keep public source metadata, use existing media rollback. Extra/original assets remain local-only. Full device/network acceptance matrix is in the audit handoff.

## 2026-10-18 — A05: Today-first planner and a single suggestion slot
- **Did:** Today first, optional suggestion after it, upcoming full interactive cards; a small menu switches between eligible suggestions. `PlannerComponents` scopes quiet content surfaces and responsive photo layout to the planner. New labels in both languages. No build/tests/simulator or visual/runtime checks for this layout.
- **Why:** several independent prompt cards and 32-point gaps pushed the actual outfit down; fixed 50/72-point tiles wasted space or overflowed narrow rows.
- **Watch:** keep existing slot identities, gesture/drop handlers and wear semantics. Suggestions reuse existing dismiss/snooze keys; rediscovery is blocked for worn/planned/uniform-only days; today's inline question takes priority. Empty evening rows use a compact Add action. Photo rows use `DSGarmentTile(showTitle: false)` and native Layout with balanced wrapping, no geometry state; SwiftUI automatically mirrors layout coordinates for RTL, so do not manually reverse columns. `DayCardSignature` includes the new greeting/location string. Surface contrast/transparency is local to planner cards; the shared theme/root color-scheme behavior is unchanged. Owner visual review and detailed checks remain pending in the audit handoff.


## 2026-10-18 — Calendar destination date and item photo roles
- **Did:** A02 captures `selectedDay` before the calendar's first photo-load await. Item editor gallery now includes main + additional photos with stable path identity, primary selection and per-photo roles tailored to garment category/type. Optional JSON `Garment.photoMetadataRaw` stores role/source/thumb paths; AccountDataService exports primary and roles. No agent build/tests/simulator. Dor later reported the changes work; a detailed validation matrix and timings were not supplied.
- **Why:** photo imports could land on a later selected day; item photos previously had no primary-selection or view semantics.
- **Watch:** role and primary are independent. Before promoting/replacing main, remember its original/thumb metadata and retain it in additional paths; recrop must use the promoted photo's own source. Media preparation uses `GarmentImagePersistence`, model changes/save stay on UI actor, failed photo transactions restore only photo fields. Cleanup subtracts still-referenced paths and runs after save. Main changes evict cached garment thumb and refresh widget. CloudKit main upload coalesces the newest pending path and uses changedKeys to replace an existing asset. Extra/original image files remain local-only; synced metadata does not fetch those assets. Legacy inline data is prepared on editor open, not a full-store migration. Owner checks and details: audit's Gallery handoff section.


## 2026-10-18 — A01: Add media persistence outside the main actor
- **Did:** `GarmentImagePersistence` serial actor encodes/writes main, original, thumbnail and extra photos; Add uses task cancellation and generation guards, localized progress/retry, draft-only cleanup and batch staging before SwiftData insertion. Failed batch cards remain reviewable, with pending analysis resumed. No build, tests, simulator or runtime measurements.
- **Why:** synchronous image encoding and writes ran before details transitions and inside Save, especially costly for large photos/batches.
- **Watch:** the media worker accepts images/paths only, never live SwiftData objects. All three main-image files must succeed; cancellation/failure deletes only files created by that request. Files transfer to model ownership only after context save, so reset cannot delete committed media. Leaving cancels tasks and discards uncommitted files, recreated from the retained draft on return. Keep generation checks after awaits; the UI save stays synchronous after media preparation. Device checks remain pending.


## 2026-10-18 — Code-based design and performance audit
- **Did:** `design-docs/iOS-Design-Performance-Audit-2026-10-18.md`: 12 scoped packets with current code references, ordering, acceptance criteria and device-measurement handoff. No application code changed or runtime verification performed.
- **Why:** prioritize real interaction bottlenecks and clearer visual hierarchy before optional platform adoption.
- **Watch:** Add persists image encodings synchronously before details; calendar photo import captures selected day after loading; widget alternative ranking happens before the existing async snapshot coordinator. Count-only rebuilds and the widget memo key need input coverage review. Preserve existing thumbnail workers, deferred bootstrap, gesture fixes and save debouncing. Apple's retrieved SwiftUI overview labels Xcode 27 changes as 2027 releases: verify installed SDK declarations before adopting them.


## 2026-10-17 — Planner body type-check limit, sheets need a painted backdrop
- **Did:** split `OutfitPlannerView.body` into `plannerStack` → `plannerWithSheets` → `body` (sheet switch in `plannerSheet(_:)`); `LookCaptureView` uses `withLocalAppBackdropPainted()`.
- **Why:** two PRs each added modifiers to one chain → "unable to type-check in reasonable time"; `withLocalAppBackdrop()` clears the hosting background, so a sheet showed the screen behind it.
- **Watch:** add planner modifiers to the shortest piece, never back into one chain. Sheets / full-screen covers use the Painted variant. Copy an existing call for custom inits (`DSGarmentThumbnail(garment, size:)` has no `garment:` label); nothing here compiles before Dor builds.

## 2026-10-17 — Shop picks ranked on the device
- **Did:** `ShopCatalogService`, `PurchaseScorer`, `ShopFeedback`, `Views/ShopPicksView` (+ Stats section, planner gap link).
- **Why:** suggest purchases the user will actually wear, using the wardrobe without sending it anywhere.
- **Watch:** catalog fields are raw; map only through `ShopCatalogService.map` (→ `makeProduct`). Products become transient `Garment`s for scoring: never insert them. Only ~70 products get the look-building pass after a cheap taste pass, keep it that way (it runs on the main actor). `ShopPreferenceModel` features are append-only.

## 2026-10-17 — Shop catalog crawler
- **Did:** `scripts/catalog/build_catalog.py` + `.github/workflows/catalog.yml` publish `il/catalog.json` on the `catalog-data` branch.
- **Why:** personalized purchase suggestions need a product source; no server yet, so GitHub Actions + a data branch.
- **Watch:** Claude's cloud container can't reach the shop sites (proxy 403), so tune `stores.json` from `il/report.json` after a real run. "sitemap" contains "item": match product sitemaps on the file name without it. Keep mapping to the taxonomy in the app, not in the crawler.

## 2026-10-17 — Interactive widget (↻, tabs, ✓/✕, reactions)
- **Did:** the planner precomputes two alternative day looks for today and tomorrow (memoized by look + forecast) into the snapshot; widget intents for next look, tab, not worn and reaction. `chooseLook` / `notWorn` / `confirmWorn` are applied to `DayPlan` in `consumeIfNeeded` in tap order (so "worn" after ↻ records the picked garments); reactions are handed to the planner (`.widgetFeedbackPending`) so `submitFeedback` / `submitTemperatureFeedback` do the learning. Any outside change posts `.dayPlanChangedOutside` and the planner re-applies that day's plan.
- **Why:** dor asked for a more interactive widget.
- **Watch:** the widget's own UI state lives in `widgetUIStateV1` (not the snapshot) because the app rewrites the snapshot; the shown look is matched by garment IDs, so after the app applies a pick it lines up with option 0 again.

## 2026-10-17 — Look photos are LookPosts
- **Did:** added `LookPost` + `LookPostStore` + `LookPhotoProcessor`; profile grid, "Snap the look", calendar day photos all read/write posts.
- **Why:** `DailyLook.photoPaths` were local files only (never reached other devices) and had no room for caption, visibility or tags needed for the social phase.
- **Watch:** read a post's photo through `LookPostStore.localPhotoPath(for:)` (rewrites the file from synced `photoData` on a new device). Delete a post only after its detail view has popped. `garmentIDs` is private; only `publicTaggedGarmentIDs` may ever leave the device.

## 2026-10-17 — Widget step 1: date-aware, queued "I wore it", new layouts
- **Did:** `WidgetSnapshot` v2 (`widgetSnapshotV2`) holds today's and tomorrow's day + evening looks; the widget picks by entry date (entries at 18:00 and midnight). Widget taps append to a command queue that `WidgetCommandService.consumeIfNeeded` applies on every app activation via `markWorn` (`LookWearStatus`, one `recordWorn`, posts `.lookMarkedWornOutside` so the planner board doesn't save the old status back). Thumbs are `Thumbs/{uuid}-{mtime}.png`, unreferenced ones deleted. Planner's `unconfirmDay` now clears `dayLookWearStatus` too.
- **Why:** after midnight the widget showed yesterday's look and its button marked yesterday; one command key meant a second tap overwrote the first; the planner's in-memory status overwrote widget confirms; thumbs never refreshed after a photo change; garments went one-color on tinted Home Screens.
- **Watch:** the widget can't write SwiftData, so a widget "worn" lands in the store only when the app runs; the snapshot save merges still-queued commands so it never flips back. The date key uses a Gregorian POSIX formatter on both sides (device calendar may be Hebrew). The app manifest now declares FileTimestamp C617.1 (thumb version from the photo's modification date).

## 2026-10-07 — Design review phase 1: bugs and speed
- **Did:** "Clear day" now persists; `WearEventStore` fetches one day by `#Predicate` instead of the whole table; wardrobe builds the wear map and its daily question once per rebuild; calendar day/period swipes use `HorizontalSwipeGesture` (which now ignores touches inside nested horizontal scroll views); journal notes save to the day they were typed on and commit on disappear; pushed screens use `compactNavBar()` so their back button never hides; sign-in banner is a `safeAreaInset`; leftover English strings localized. Full review: project `audits/design-review.md`.
- **Why:** the planner fetched every `WearEvent` three times per redraw, cleared looks came back on the next hydrate, and the card `.id(selectedDay)` dropped a note being typed when the user swiped.
- **Watch:** `hidesBarsOnSwipe` lives on the shared navigation controller: use `minimalCollapsingNavBar()` only on a tab's root screen and `compactNavBar()` on anything pushed or shown in a sheet. A card keyed by `.id(...)` is destroyed on change, so any draft it holds must carry its own key when saved.

## 2026-10-07 — Xcode Cloud export: "Could not find Info.plist for exported archive"
- **Did:** renamed `WearIt/info.plist` to `WearIt/Info.plist` (git case-only rename) and added `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO`.
- **Why:** git tracked the file in lowercase, but `INFOPLIST_FILE` and the synchronized-group membership exception use `Info.plist`. A fresh clone (Xcode Cloud) can treat the lowercase file as a resource and copy it over the generated Info.plist, so export finds no app version (inferred, not reproduced).
- **Watch:** macOS hides case-only mismatches (`core.ignorecase`); check `git ls-files` names against the project file, not the Mac's Finder.

## 2026-10-07 — Real profile, export and delete-all
- **Did:** username/birthday on `UserProfile`, `EditProfileView` (saves on Save, not per keystroke), `AccountDataService` export (JSON + photos zipped with `NSFileCoordinator .forUploading`) and delete-all, privacy policy in app + `docs/privacy-policy.html` (GitHub Pages, regenerate with `scripts/make_privacy_page.py`), `PrivacyInfo.xcprivacy` (UserDefaults CA92.1 + app group 1C8F.1).
- **Why:** dor wants a real profile; App Store needs in-app deletion, a privacy policy and a privacy manifest.
- **Watch:** delete row by row (batch deletes aren't mirrored to CloudKit) and clear `AIRecommender`'s state cache. Usernames are not unique until a server exists. If you add a file-timestamp or disk-space API, add its reason to both manifests.

## 2026-10-07 — Profile split on sign-in, sample items on new devices
- **Did:** `CurrentUser` resolves "me" without ever returning nil when a profile exists; `adopt` on sign-in; `mergeDuplicateProfiles` in critical bootstrap (moves ownerID, RecommendationEvent.profileID, the RecoState with more signals, TasteProfile). Seed removed; `OnboardingView` added.
- **Why:** skip-then-sign-in created an empty profile, so sizes, work dress code and learned weights vanished while the wardrobe stayed; seeding into an empty store on a new device pushed fake items into the real iCloud wardrobe.
- **Watch:** the keeper order (`isPreferred`) must stay data-only so every device merges into the same profile. Old users have `didCompleteOnboarding` set already; don't rename the key.

## 2026-10-07 — Jackets were filtered out by a warmth ≤ 2 rule
- **Did:** one `TemperatureComfort.isLightLayer` (outer, warmth ≤ 3, not coat/parka/puffer) for `.lightOnly`, the style layer and the light-layer gap; style-layer range 18..<27; planner jacket tip for cool mornings/evenings on short-sleeve day looks, learning from yes/no.
- **Why:** most jackets are rated 3, so `.lightOnly` penalized them and the style layer never had candidates; the day's weighted temperature also sat above the old 20..<25 range on 19–29° days.
- **Watch:** the tip's samples (`comfortCoolHourSamples`) are separate from the day-question samples on purpose: one is the coolest hour, the other the day's weighted temperature. Don't mix them.

## 2026-10-07 — Style layer and wardrobe depth
- **Did:** `rankLooks` adds a light outer (warmth ≤ 2) over a short-sleeve top on dry 20–25° days when `offersStyleLayer` says so (stable per day + top, skipped for "short, no jacket" / "long"). `WardrobeGapAnalyzer` got `lightLayer`, `thinRotation` (only with `Input.checksRotation`) and `coverage`. Planner nudge: `computeWardrobeGapNudge`, snoozed 14 days per gap id.
- **Why:** dor wanted varied looks (jacket + tee) and the app to say what's missing instead of repeating clothes, as groundwork for "what to buy".
- **Watch:** the style layer bypasses the suppress-policy score penalty on purpose; don't "fix" it by letting the look score decide, or it never appears. Existing gap tests assume rotation checks are off by default.

## 2026-10-07 — Work clothes only days
- **Did:** the uniform work row became a choice (`WorkDayAttire`), with before/after-work plans from `WorkDaySchedule` (needs `CalendarDayEvent.end`). Uniform-only days skip `generateDayOutfit` and drop the planned look once (`WorkDayAttirePreferences.markApplied`).
- **Why:** dor wears a uniform: the day look was noise and polluted wear stats, and the real need is a look for after work.
- **Watch:** the row's state lives in UserDefaults, so it is in `DayCardSignature.reminderLine` (the card is `.equatable()`). A manual look added on a uniform-only day must survive the next generation pass (that's what the applied flag is for).

## 2026-10-07 — Place search with live suggestions
- **Did:** `PlaceSearchField` (MKLocalSearchCompleter + MKLocalSearch) in the manual trip sheet and in `EventPlacePickerSheet`, opened from an event row with a typed location and no map pin. A pick is saved in `TypedEventPlaceResolver` as `userPicked` and posts `.calendarUnderstandingChanged`.
- **Why:** dor wanted to choose the place from a list instead of trusting a one-shot guess.
- **Watch:** a user pick is never overwritten by a geocode guess, and counts for timed events too (guesses don't). `await` can't sit on the right of `??` (autoclosure).

## 2026-10-07 — Typed trip places and a saved home fix
- **Did:** `TypedEventPlaceResolver` geocodes a typed event location (trips and all-day events only), cached for good in UserDefaults; the planner and calendar resolve the queue and re-read the calendar when something new is found. `DeviceCoordinate` is saved so `homeCoordinate` exists at launch.
- **Why:** a vacation typed as "Eilat" without a map pin was ignored, and pins did nothing until the first location fix.
- **Watch:** never geocode a timed meeting's typed location ("office" could land anywhere). Lookups are biased to 100 km around home so vague names stay local. Network errors are retried, "no result" waits a week.

## 2026-10-06 — Calendar journal plus a suitcase
- **Did:** The calendar day lists its events. `TripFinder` turns a flight, or two-plus days at a far pin, into a trip. `TripPackingView` suggests a look per day and a checklist (counts for underwear/socks/swim, closet coats when it's cold). Manual trips are saved in UserDefaults.
- **Why:** The calendar was only a worn-look journal, and a vacation had nowhere to become a packing list.
- **Watch:** All-day EventKit end dates are exclusive (the morning after the last day). A single far meeting is not a trip; a one-day flight is. Don't regenerate a saved suitcase on every open — checks and counts live under `tripPacking.list.<id>`. WeatherKit covers about 10 days; longer trips use Open-Meteo, and dates past the forecast get no swim/coat guess.

## 2026-10-06 — Dress for a calendar pin's weather
- **Did:** `EventLocationDressing` picks a tagged place only when it is ≥ 40 km from the device fix. `EventLocationForecastService` loads that forecast (WeatherKit, else Open-Meteo). A timed event scores the hours around it; an all-day trip uses the whole day.
- **Why:** a trip or a meeting in another city was still dressed for home.
- **Watch:** only `EKEvent.structuredLocation.geoLocation` counts — a typed "London" with no map pin is ignored. Same-city pins stay on the home forecast. A failed fetch must not fall through to mock temperatures. Confirmed or worn looks are not replanned.

## 2026-10-06 — Readable glass and a backdrop-aware accent
- **Did:** Untinted glass uses the planner card veil (`DS.Glass.cardTint`). AccentColor is a deep teal in light and a light teal in dark. Labels on a solid accent fill use `DS.Accent.onFill`. Washed `.tertiary` captions on cards are `.secondary`.
- **Why:** The accent asset was empty, so system teal sat on light wallpapers (soft sky and the card glass) and failed contrast. The app already flips `preferredColorScheme` from the backdrop.
- **Watch:** Do not sample the wallpaper under each label; it costs scroll frames. A new accent fill needs `DS.Accent.onFill` for its glyph, not hardcoded white. Pass an explicit `tint` only when a card should not use the shared veil.

## 2026-10-06 — Love is learned; user sizes live on UserProfile
- **Did:** removed the love slider (add + edit); `LoveScoreLearner` runs once per launch (swaps −2/+1, capped; weekly −1 for items unworn 60+ days, floor 30, favorites exempt). Added `UserProfile` size/measurement fields, `MySizesView`, a Size row in the add screen's detected card pre-filled via `MySizesView.usualSize`.
- **Why:** dor wants the app to learn how much an item is loved, and to know the user's sizes for future in-stock matching.
- **Watch:** wear confirmations already add +1 live (`WearHistoryService` `loveScoreDelta`), so the learner must not count wears again. Tops and outerwear share one usual size. A label scan may replace a guessed (✨) size but never one the user picked.

## 2026-10-05 — Substring keywords: "sweatshirts" contains "tshirts"
- **Did:** `mapItemType` scores the product title alone first; added "sweatshirt"/"סווטשירט" to sweater.
- **Why:** a G-Star sweater (path `sweatshirts-hoodies`) became a T-shirt; ties go to the first type in the list.
- **Watch:** add a longer keyword for any word that contains another type's keyword. The add screen's ✨ marks compare against `autoValues`; call `markAutoFilled` right after any automatic write, per field.

## 2026-10-05 — Product links: the variant in the URL is the item the user has
- **Did:** Shopify / Zara adapters, `ProductGroup` variant selection, all photos + `ProductImagePicker`, `WebPageRenderer` fallback, description → fit/sleeve/pattern/material.
- **Why:** links filled the first color and the first size on the page (usually XS), took the model photo, and failed on text like "Check out… https://…" or `&amp;` in pasted links.
- **Watch:** the cloud container can't reach shop sites (proxy blocks them), so adapters were written from the shops' known JSON shapes and must stay defensive. `WebPageRenderer` is slow (up to 15 s); it runs only when the plain fetch yields nothing.

## 2026-10-05 — Add-garment category detection had never worked
- **Did:** `GarmentCutoutService` + `GarmentVisionClassifier` + `AutoFillService.refine` (Foundation Models image input) replace `ClothingAIPipeline`, whose classifier and segmentation models were stubs that threw.
- **Why:** only colors and the cutout were auto-filled; `GarmentImageUnderstandingService` existed but was never called.
- **Watch:** instant guesses are tracked in `aiSuggested*` state; refinement and cutout switches only replace values still equal to those (or empty). Every late AI result checks `aiGeneration`. Selfie bands are rough horizontal strips cut from the person mask, so they need the body pose (shoulders + hips); fewer than two bands means "not a selfie".

## 2026-10-05 — Item situations: answer first, then wear, then the item
- **Did:** `GarmentOccasionProfile` + `GarmentOccasion` (maps from `CalendarOccasionKind`), "Right for" chips on the item, a wardrobe question for items worn 3+ times for a situation they don't seem to fit.
- **Why:** occasion fit was only formality plus two hand-set tags (gym, work).
- **Watch:** `Garment.setOccasionAnswer` is the only writer: it keeps `.work` / `.gym` occasion tags in sync, which `isWorkwear`, `isActivewear` and `GymKit` read. Work and workout looks are scored by the rule terms; `situationFit` only adds the user's answers there and the derived fit for formal / evening / outdoor.

## 2026-10-05 — Planner questions: ask only when the answer changes the look
- **Did:** `ComfortPreferences` (day answers + samples in UserDefaults, learned thresholds, `isBorderline`), `LayerQuestionCard` / `EventQuestionCard` in the day card, `SleeveQuestionCard` in the wardrobe, `RecoContext.layerChoice` / `shortSleeveFromC`.
- **Why:** the jacket and sleeve call on 17–23° days was a guess, and unreadable events silently counted as nothing.
- **Watch:** the day answer must reach both `RecoContext.outerLayerPolicy` and the planner's `shouldShowSlot(.outer)`, or the outer slot hides while the score wants a jacket. One question a day (`planner.questionDay`); the card is part of `DayCardSignature`.

## 2026-10-05 — Occasion memory learns per-occasion looks from wear history
- **Did:** `WearEvent.occasionRaw` + `OccasionMemory.tagUntagged` (reads the calendar for past wear days) + `OccasionStyleProfile` used by `AIRecommender.occasionFit` and the planner's formality target.
- **Why:** wear events never recorded what they were worn for, so "your work look" could not be learned.
- **Watch:** nil `occasionRaw` = not looked up yet, "none" = plain day. Without calendar access plain days stay nil on purpose so connecting the calendar later tags them. A corrected event title calls `forgetRecentTags` so past looks are re-read. A uniform work day maps to `.none` for the habit; a free dress code still learns `.work`.

## 2026-10-05 — Calendar events: words, not substrings; day and evening apart
- **Did:** replaced the substring keyword classifier with `Logic/CalendarEventUnderstanding` and split
  `DayCalendarContext` into day / evening occasions, sport reminders and work dress code.
- **Why:** a 266-event audit scored the old classifier 40%: any unmatched event after 16:00 became
  "evening out", "run" matched brunch, "ברית" matched עברית, and a morning gym made the whole day sporty.
  Hebrew holiday eves used Nisan=1 numbering; Foundation's Hebrew calendar is Tishrei=1 … Elul=13.
- **Watch:** add vocabulary as words or phrases with weights, and add a test case in
  `WearItTests/CalendarEventUnderstandingTests`. The audit corpus and a Python port live in the project's
  `plans/` folder (`calendar_classifier_test.py`, `calendar_engine_port.py`).

## 2026-10-05 — Full-screen covers must not use the app backdrop
- **Did:** Style Swipe dropped `withLocalAppBackdrop()` and paints its own opaque background.
- **Why:** `ClearHostingBackground` clears every superview and controller up the chain, so a
  `fullScreenCover` became see-through and the screen behind it showed (and felt tappable).
- **Watch:** for covers use an opaque `.background` + `.presentationBackground`. Constants on a
  `@MainActor` type read from nonisolated code need `nonisolated static let`.

## 2026-10-05 — Recommender judges whole looks and learns from choices

- **Did:** `suggestOutfit` now calls `rankLooks`: top 6 per core slot, every combination scored as a look (piece scores + `LookDNA.priorScore` + learned `RecoState.lookWeights` + pair affinity), then outer/accessory. Swaps/picks call `learnPreference` (pairwise) and `learnLookPreference`; locks and auto-replace are soft signals saved with the planner persist (`save: false`). Style Swipe trains the same models.
- **Why:** Pieces were picked greedily one by one, so colors and proportions never mattered, and the strongest signal (what the user swapped in) was logged but never learned.
- **Watch:** `LookDNA.vector` order is the meaning of `lookWeights`; only append to it (and to `StyleInsights` index math). Learning calls inside the planner must pass `save: false`; Style Swipe saves once per deck. Visual prints live in Application Support, never in a `@Model`.

## 2026-10-05 — Text on glass was hard to read

- **Did:** Removed glass-on-glass inside the planner day card (forecast chip, ⋯ circle, gesture hint). Weather and the calendar event are plain subtitle lines. The card glass gets `tint: Color(.systemBackground).opacity(0.35)`.
- **Why:** Small glass shapes on top of the card's glass, with `.secondary`/`.tertiary` text, washed out on the light backdrop presets. Liquid Glass only flips small standalone controls between light and dark, not content inside a big card.
- **Watch:** Inside cards prefer plain text with `.primary`/`.secondary`; keep glass for the card itself and for standalone controls. Avoid `.tertiary` on glass.

## 2026-10-05 — Swipe in a ScrollView and double-tap delay

- **Did:** Swipe-to-replace is a `UIGestureRecognizerRepresentable` pan (`HorizontalSwipeGesture`) that fails as soon as movement is more vertical than horizontal. Removed the tile double-tap.
- **Why:** A SwiftUI `DragGesture` on planner content (inside the vertical ScrollView, around tiles with `onDrag`/`contextMenu`) did not fire reliably on iOS 18. A double-tap next to a single tap makes every single tap wait; dor found that delay annoying.
- **Watch:** Don't add `onTapGesture(count: 2)` on planner tiles. New sideways gestures in scroll content should reuse `HorizontalSwipeGesture`.

## 2026-10-05 — Look card is gesture-first

- **Did:** `OutfitLookRow` shows only the action that fits the moment (wear prompt today/past, nothing on future days, corner status mark after), a post-wear reaction strip, swipe-to-replace (`DragGesture` via `simultaneousGesture`, horizontal-only), and the planner tile now double-taps to love and single-taps to open `quickSwapStrip`.
- **Why:** The owner found the four-button glass bar heavy; feedback before wearing a look is noise.
- **Watch:** `DayCardContainer` is `.equatable()` — any new planner `@State` that changes a card (quick swap, hint) must be added to `DayCardSignature` or the card will not redraw. Tile `onTapGesture(count: 2)` must stay before the single tap. Every gesture needs a matching `accessibilityAction`.

## 2026-10-05 — "Why this look?" was empty in Hebrew

- **Did:** Added `LookReasonBuilder` (deterministic reasons from forecast, calendar occasion, favorites, wear history, `CombinationAffinity`, taste colors). The planner card's insight line and expanded details use it; the FoundationModels summary is shown on top only when it exists.
- **Why:** `LookExplanationAvailability.isSupported` requires the device language to be in `SystemLanguageModel.supportedLanguages`. Hebrew is not supported, and devices without Apple Intelligence also return false, so the explanation silently never appeared and the row only repeated weather guidance.
- **Watch:** Never make a user-facing feature depend only on FoundationModels; always ship a deterministic fallback. New `Reason` cases need text in `reasonText`, an icon in `reasonIcon`, and en + he strings.

## 2026-09-16 — Skip full-table startup migrations

- **Did:** `DataMigrationService` now gates critical garment/brand work with UserDefaults (`criticalGarmentMigrationVersion`, `brandDuplicateMergeDone`). Pending garments are fetched by `migrationVersion` (`nil` / `0` / `1`) instead of `FetchDescriptor<Garment>()`. Thumbnail backfill uses `#Predicate { thumbnailPath == nil && imagePath != nil }`, generates thumbs off-main, and yields every 8 items. `BrandStore.mergeDuplicateBrands` loads garments only when duplicates exist.
- **Why:** Every launch was scanning the whole wardrobe (and dirtying brand `normalizedKey`) before the first UI frame.
- **Watch:** Bump `currentCriticalGarmentMigrationVersion` when `Garment.migrateIfNeeded()` writes a new version. SwiftData `#Predicate` cannot portably express `optionalInt < 2`. Do not reintroduce an unfiltered garment fetch on the critical path.

## 2026-09-15 — Calendar is a day journal, not a history dump

- **Did:** Replaced month-grid + summary + photos + history with `CalendarDateStrip` (week/month), `DayJournalCard`, and `DayLookEditorSheet`. Planner deep link via `Notification.Name.openPlannerDay`.
- **Why:** The old page stacked too many sections; calendar edits also diverged from planner storage.
- **Watch:** Write looks with `DayPlan.setSlotAssignments`, not only `selectedGarmentIDs`. Wear status goes through `applyDayLookWearStatus`. Reflection UI must `ViewThatFits` on small screens.

## 2026-09-15 — Replace-look ping-ponged two shirts

- **Did:** Session `replacementRotation` cycles candidates. Shoes / outer / accessory have `cooldownDays == 0` and a soft cross-day penalty instead of a hard exclude.
- **Why:** “Forgotten clothes” existed but replace only flipped between two tops; day-after-day shoes/coats are normal.
- **Watch:** Hard-excluding flexible categories will recreate the loop. Keep rotation per slot/day.

## 2026-09-15 — Secrets and App Store version mismatch

- **Did:** Barcode API key moved to `Config/Secrets.xcconfig` (`$(BARCODE_LOOKUP_API_KEY)` in Info.plist). Widget `MARKETING_VERSION` aligned to `1.0.1`. Added `.gitignore` for DerivedData / xcuserdata / secrets.
- **Why:** Hardcoded key in the repo; widget vs app version would fail App Store submit.
- **Watch:** Never commit `Config/Secrets.xcconfig`. Never put a real key in `BarcodeLookupService`.

## 2026-09-15 — Do not run build or simulator

- **Did:** Standing rule. User builds and runs in Xcode.
- **Why:** Agent `xcodebuild` with `CODE_SIGNING_ALLOWED=NO` stripped CloudKit entitlements (`SIGABRT`). `simctl launch` also killed LLDB (“Xcode has killed the LLDB RPC server”).
- **Watch:** Do not “just quickly compile to verify.” If you need confidence, reason about the change; the user will build.

## Still open (perf, not done)

- `Garment.imageData` (legacy blob) is still on the model — every garment fetch can pull it.
- `WearEventStore.events(on:)` / `findEvent` fetch all wear events then filter in memory; planner `isConfirmed` calls this from card signatures.
- Planner/wardrobe `@Query` often has no predicate/`fetchLimit`.
- Linear `allGarments.first { $0.id == id }` in planner — prefer `garmentsByID`.
- Do not measure by launching Instruments yourself; leave that to the user.
