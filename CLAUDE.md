# WearIt: Claude Code

iOS wardrobe and outfit planner. SwiftUI + SwiftData + CloudKit, iOS 18.5+,
Swift 5 mode, no third-party packages. English and Hebrew (RTL).

Shared rules and the progress log: @AGENTS.md
System overview: read ARCHITECTURE.md before cross-cutting work.

## Rules for every session
- Never launch, boot, install to, or run the iOS Simulator (or `xcrun simctl`).
  Dor builds and runs it.
- Never run `xcodebuild` or the test suite unless Dor asks. Report "not built, not tested".
- Match the existing patterns in the folder you are editing. Do not refactor unrelated code.
- Never commit or push unless asked. The tree may hold Dor's uncommitted work: never discard it.
- The repo is public. Never put keys or personal data in tracked files, including
  `project.pbxproj`. Secrets go in `Config/Secrets.xcconfig` (git-ignored).

## Where things go
- `WearIt/Models`: SwiftData models, enums. `Logic`: scoring and rules.
- `WearIt/Services`: I/O, network, sync. `UI`: design system. `Views`: screens.
- `WearIt/` is a synchronized Xcode folder: every file in it ships in the app.
  Notes go in `design-docs/`, tools in `scripts/`. `docs/` is a public website.

## Do not break
- Models: new properties are optional or have defaults. No `.unique`, no required relationships.
- New `@Model`: add it to `AppBootstrapper`, `AccountDataService` delete, and export.
- `DayPlan`: write slot assignments, not only flat ID arrays. Change wear status
  only through the `LookWearStatus` helpers.
- `FeatureSpace`: append only and bump `RecoState.currentVersion`. Never reorder `Category`.
- Profile: resolve through `CurrentUser`. Never create a `UserProfile` elsewhere.
- Widget types are duplicated in `WearItWidget/WidgetShared.swift` and `Services/Widget*`.
  Change both.
- Seasons: read `garment.seasons`, not `seasonSuitability`.
- Saves trigger CloudKit pushes: no save per keystroke. The planner uses `persistDayPlan`.
- No image decoding on the main thread.

## Conventions
- Put user-facing strings in both `en.lproj` and `he.lproj`. Check RTL.
- Use `DS` tokens and `GlassKit`. Appearance follows the system.
- Product text goes through `ProductFieldMapper`.
- Gate newer APIs with `#available` and a fallback.
- New tests use Swift Testing (`@Test`).

## Finishing
- Review the diff, then update the `AGENTS.md` progress log and `docs/LEARNINGS.md`.
- Tell Dor what to check in Xcode.
