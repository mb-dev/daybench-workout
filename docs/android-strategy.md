# Android Strategy

Android is a native Kotlin twin of the iOS app. The goal is behavioral parity,
not a smaller Android product.

The apps share content files, fixtures, behavior contracts, page structure, and
product decisions, but not runtime code. Android should feel native on Android,
but it should not invent different workout logic, different screen concepts, or
different interpretation of history.

The iOS app remains the reference implementation for program resolution,
progression, scoring, and session behavior. Android conforms through checked-in
JSON definitions, golden fixtures, and mirrored flow tests.

KMP is out of scope. It shares Kotlin into iOS, not Swift into Android, and
would force a rewrite of a Swift core that is already stable.

## Shared Contract

- Content files are shared:
  - `content/programs/*.json`
  - `content/packs/*.json`
- Existing plan fixtures are shared:
  - `WorkoutCore/Tests/WorkoutCoreTests/Fixtures/plans/*.json`
- Add progression fixtures from `SlotTargetEngine`.
- Add scoring fixtures from `LoggedSetScoring`.
- GitHub Connect uses the same device flow, Contents API, ETag fetch,
  validation, and activate-by-content-hash model.
- History, progress, streaks, and “this week” counts come only from actual
  sessions started on real dates. The fixed schedule drives planned/upcoming
  views only.

## Android Repo Shape

Android lives in this repo under `android/` and uses package
`com.moshechen.workoutapp`.

```text
android/
  settings.gradle.kts
  build.gradle.kts
  core/src/main/kotlin/com/moshechen/workoutapp/core/
  flow/src/main/kotlin/com/moshechen/workoutapp/flow/
  app/src/main/kotlin/com/moshechen/workoutapp/app/
```

`core` has no Android UI dependency. It owns content decoding, catalog lookup,
program resolution, target calculation, and scoring.

`flow` owns session state, session engine behavior, target/history services,
and render rows.

`app` owns Compose pages, Room, GitHub Connect, Android permissions,
notifications, and platform integrations.

## Mirror Convention

Core and flow mirror Swift files mechanically. UI mirrors product pages and
navigation surfaces 1:1. Android page files are named as pages, but each page
corresponds to the same product surface as iOS.

Supporting composables can be split differently when Android conventions need
it, but the page-level contract stays aligned.

| iOS | Android |
|---|---|
| `WorkoutCore/Sources/WorkoutCore/Catalog/ExerciseModel.swift` | `android/core/src/main/kotlin/com/moshechen/workoutapp/core/catalog/ExerciseModel.kt` |
| `WorkoutCore/Sources/WorkoutCore/Catalog/Catalog.swift` | `android/core/src/main/kotlin/com/moshechen/workoutapp/core/catalog/Catalog.kt` |
| `WorkoutCore/Sources/WorkoutCore/Program/DayPlan.swift` | `android/core/src/main/kotlin/com/moshechen/workoutapp/core/program/DayPlan.kt` |
| `WorkoutCore/Sources/WorkoutCore/Program/SessionPlan.swift` | `android/core/src/main/kotlin/com/moshechen/workoutapp/core/program/SessionPlan.kt` |
| `WorkoutCore/Sources/WorkoutCore/Program/ProgramClock.swift` | `android/core/src/main/kotlin/com/moshechen/workoutapp/core/program/ProgramClock.kt` |
| `WorkoutCore/Sources/WorkoutCore/Program/BlueprintRotation.swift` | `android/core/src/main/kotlin/com/moshechen/workoutapp/core/program/BlueprintRotation.kt` |
| `WorkoutCore/Sources/WorkoutCore/Program/SlotTargetEngine.swift` | `android/core/src/main/kotlin/com/moshechen/workoutapp/core/program/SlotTargetEngine.kt` |
| `WorkoutCore/Sources/WorkoutCore/LoggedSetScoring.swift` | `android/core/src/main/kotlin/com/moshechen/workoutapp/core/LoggedSetScoring.kt` |
| `WorkoutCore/Sources/WorkoutFlow/Engine/SessionEngine.swift` | `android/flow/src/main/kotlin/com/moshechen/workoutapp/flow/engine/SessionEngine.kt` |
| `WorkoutCore/Sources/WorkoutFlow/Engine/TargetService.swift` | `android/flow/src/main/kotlin/com/moshechen/workoutapp/flow/engine/TargetService.kt` |
| `WorkoutCore/Sources/WorkoutFlow/Engine/HistoryService.swift` | `android/flow/src/main/kotlin/com/moshechen/workoutapp/flow/engine/HistoryService.kt` |
| `WorkoutCore/Sources/WorkoutFlow/Engine/SessionRecorder.swift` | `android/flow/src/main/kotlin/com/moshechen/workoutapp/flow/engine/SessionRecorder.kt` |
| `WorkoutCore/Sources/WorkoutFlow/Engine/SessionRows.swift` | `android/flow/src/main/kotlin/com/moshechen/workoutapp/flow/engine/SessionRows.kt` |

## Page Parity

Android pages mirror iOS navigable surfaces 1:1. A page can use Android-native
layout and navigation, but it must expose the same decisions, state, and actions.

| Product surface | iOS | Android |
|---|---|---|
| App shell and tabs | `RootView.swift`, `AppTab.swift` | `AppRoot.kt`, `AppTab.kt` |
| Home | `HomeView.swift` | `HomePage.kt` |
| Program picker | `ProgramPickerView.swift` | `ProgramPickerPage.kt` |
| Session start | `SessionStartViews.swift` | `SessionStartPage.kt` |
| Active session | `ActiveSessionView.swift` | `SessionPage.kt` |
| Session complete | `SessionCompleteView.swift` | `SessionCompletePage.kt` |
| Entry sheet | `EntrySheetView.swift` | `EntrySheet.kt` |
| Progress | `ProgressView.swift` | `ProgressPage.kt` |
| Progress detail screens | `ProgressDetailScreens.swift` | `ProgressDetailPage.kt` |
| Program | `ProgramView.swift` | `ProgramPage.kt` |
| Workout detail | `WorkoutDetailView.swift` | `WorkoutDetailPage.kt` |
| Program settings | `ProgramSettingsSheet.swift` | `ProgramSettingsSheet.kt` |
| Wave timeline | `WaveTimelineDetailView.swift` | `WaveTimelinePage.kt` |
| Workout configuration | `WorkoutConfigureView.swift` | `WorkoutConfigurePage.kt` |
| Exercise detail | `ExerciseDetailLink.swift`, progress exercise screens | `ExercisePage.kt` |
| Profile | `ProfileView.swift` | `ProfilePage.kt` |
| GitHub Connect | `GitHubConnectCard.swift` | `GitHubConnectPanel.kt` |
| Body weight | `ProfileBodyWeightCard.swift` | `BodyWeightPanel.kt` |
| Equipment | `ProfileEquipmentCard.swift` | `EquipmentPanel.kt` |

Page parity does not require identical file counts below the page. It does
require that every iOS page-level state, action, and navigation outcome has an
Android equivalent unless the difference is explicitly platform-only.

## Platform Equivalents

| iOS | Android |
|---|---|
| SwiftUI | Jetpack Compose |
| SwiftData | Room |
| HealthKit | Health Connect |
| WatchConnectivity | Wear OS / Health Services |
| Live Activities | Ongoing notification |
| Widgets | Glance widgets or native app widgets |
| SF Symbols | Material Symbols |
| iOS navigation/back | Android navigation/back |

Platform equivalents are not scope reductions. If iOS has a platform surface,
Android should have the closest Android-native equivalent, tracked as parity work.

## Bring-Up Sequence

This is implementation order, not product scope reduction.

1. Harden iOS fixture export: keep `SessionPlan` fixtures, add target fixtures,
   and add scoring fixtures to `content-export`.
2. Scaffold Android: Gradle modules, Kotlin serialization, Compose, Room, and
   tests that can read repo content and fixtures.
3. Port `core` bottom-up until all content and plan fixtures pass.
4. Port `flow`: session state, restore, target/history services, Room-backed
   recording, and mirrored scenario tests.
5. Build page parity in Compose: Home, session start, active session, session
   complete, Progress, Program, workout detail, configuration, Exercise, Profile,
   and onboarding.
6. Add GitHub Connect: device flow, Contents API, ETags, validation, activation.
7. Add Android platform equivalents: ongoing notification, Health Connect,
   widgets, and Wear OS as their iOS counterparts become relevant.
8. Ship internal test builds only when known parity gaps are documented and
   intentional, not hidden under an MVP label.

## Parity Gates

- Kotlin decodes the same content files as iOS.
- Kotlin `SessionPlan` output matches every checked-in plan fixture.
- Kotlin target and scoring output matches iOS-exported fixtures.
- Android flow tests cover the same behavioral claims as the iOS scenario driver:
  start, restore, straight sets, slot-major order, rest-pause, ramp logging,
  steady blocks, edit persisted rounds, and completion.
- Android pages expose the same user decisions as iOS pages.
- Any platform-only difference is named in the doc or an issue before release.

## Sync Discipline

- iOS is the reference implementation.
- Fixtures regenerate only via `swift run content-export`.
- Kotlin conforms to fixtures instead of redefining expected behavior.
- Any PR changing a mirrored Swift core/flow file states Android mirror status:
  updated, not applicable, or deferred with an issue.
- Any PR changing an iOS page-level behavior states Android page parity status:
  updated, not applicable, or deferred with an issue.
- Schema changes land with both platform decoders before content uses the new
  shape.
