# WearIt architecture

## Targets
| Target | Role |
|---|---|
| WearIt | App, `com.dordavid.WearIt` |
| WearItWidgetExtension | Home Screen widget |
| WearItTests | Unit tests (Swift Testing) |
| WearItUITests | Template UI tests |

One shared scheme, `WearIt`. iOS 18.5+. No package manager.

## Launch
`WearItApp` -> `AppBootstrapper` (ModelContainer) -> `BootstrapView` (credential check,
critical migrations, profile merge) -> `AppGateView` -> `RootView`.
The gate shows `RootView` when signed in or sign-in was skipped; otherwise
`OnboardingView` or `SignInView`. Backfills, weather and notifications run after readiness.

## Navigation
- Outfits: `OutfitPlannerView` -> Profile -> Settings; Stats; Style Swipe
- Calendar: `CalendarLookView` -> look editor, trip packing, place picker
- Wardrobe: `WardrobeView` -> `EditGarmentView`, unavailable items
- Shopping: `ShopPicksView` -> product details, purchase, filters
- Add: `AddGarmentView` -> camera, crop, barcode, link, label

`RootView` owns tab selection. The `wearit://` scheme, App Intents and
notifications route through it.

## State
- Views read SwiftData with `@Query` and keep local `@State`. There is no view-model layer.
- Environment objects: `WeatherCenter`, `AuthManager`, `CloudKitSyncMonitor`.
- Other services are mostly `shared` singletons. Heavy work uses actors or detached tasks.
- Older types use `ObservableObject`; some newer ones use `@Observable`. Follow the file.
- Cross-screen events use the names in `Helpers/Notifications.swift`.

## Persistence
| Store | Contents |
|---|---|
| SwiftData, `Application Support/WearIt.store` | 14 models, private CloudKit database |
| `Application Support/WearItImages` | Photos; main garment photo syncs as a CKAsset |
| Application Support | Exposure log, visual feature prints |
| Caches | Shop catalog |
| UserDefaults | Preferences, migration flags, shopping feedback, trips |
| App Group defaults and files | Widget snapshot, command queue, thumbnails |
| Keychain | Apple user identifier |

Additional garment photos are local only. Migrations live in `DataMigrationService`.

## Network
There is no WearIt server and no shared HTTP client. Services call `URLSession` directly.
- Weather: WeatherKit, Open-Meteo
- Products: Barcode Lookup, Ralph Lauren QR, shop pages (`WKWebView` as last resort)
- Shopping: nightly GitHub Action -> `catalog-data` branch -> `ShopCatalogService`
- Sync: CloudKit

## Main flows
- Recommend: garments + weather + calendar + history -> `AIRecommender` -> `DayPlan` slots
- Complete the look: `LookCompletionView` -> `ShopPicksEngine.completions` -> `ShopRankingWorker` -> `PurchaseScorer.completions`
- Taste: `DecisionLog` -> `TasteModelStore` (train, exam) -> `LookSelection` -> look order in `AIRecommender`
- Learn: wear, swaps and feedback -> `RecommendationEvent`, `WearEvent`, `RecoState`
- Widget: app writes a snapshot -> widget queues taps -> `WidgetCommandService`
  applies them when the app becomes active
- Shopping: catalog -> `ProductFieldMapper` -> `PurchaseScorer` -> `ShopPicksView`

## Known debt
- `OutfitPlannerView.swift` has about 6,900 lines.
- Most saves use `try?`, so failures are silent.
- `ContentView`, `OutfitView` and `DeepLabSegmenter` appear unused.
