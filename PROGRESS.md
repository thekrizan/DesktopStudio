# Progress log

## 2026-11-27 — Continuation audit and original engine prototype

- Inspected the existing SwiftUI prototype, tests, docs, root Git state and both local reference trees.
- Confirmed WallFlow and LiveWall remotes, exact commit SHAs, clean upstream worktrees, MIT LICENSE files, schemes, deployment targets, project settings and source structures. No reference source is incorporated into Studio.
- Reviewed lifecycle, desktop window, playback, topology, import, media metadata, persistence, menu and policy implementations. The evidence and limitations are in [ENGINE_RESEARCH.md](ENGINE_RESEARCH.md).
- Recorded the prior successful upstream builds reported in the handoff. Repeat builds in this sandbox were blocked by Swift macro plugin sandboxing (LiveWall) and restricted user-cache access during package resolution (WallFlow); the handoff results are not presented as independently reproduced here.
- Wrote the engine research, reference baseline, architecture, state machine, failure mode, benchmark, design system, reliability and product architecture documents.
- Refactored the existing prototype into app, library, Discover and wallpaper-engine source areas; added a macOS 14 Xcode app target and shared scheme with menu-bar app metadata and sandbox entitlements.
- Implemented a versioned atomic JSON catalog, legacy-array migration, active wallpaper/play-intent persistence, managed staged imports, streaming SHA-256 duplicate detection, media metadata validation, cached poster generation and interrupted staging cleanup.
- Implemented an original one-display AppKit desktop surface and AVQueuePlayer/AVPlayerLooper playback prototype with click-through window behavior, player teardown and static image fallback. Window layering and playback are not yet verified on the desktop.
- Added five XCTest cases covering model coding, managed import/hash duplicate/state restoration, interrupted staging cleanup, legacy catalog migration, and corrupt/unsupported media rejection.
- `swift build --disable-sandbox` succeeded. `swift test --disable-sandbox` passed all five tests.
- Xcode Debug ARM64 app build succeeded using the Studio scheme. `xcodebuild analyze` also succeeded. The build log contains the expected App Intents metadata warning because Studio does not link AppIntents; CoreSimulator service diagnostics were emitted even though the target is macOS.
- Launched the built app and verified the Discover empty state through its accessibility tree. Imported a built-in 3840×2160, 90-second system video; the managed movie, JPEG poster and catalog entry were written. Accessibility automation timed out after the file picker closed, so card rendering, menu-bar interaction and live playback remain unverified. The wallpaper was not applied.
- A synthetic video generation attempt failed because this environment reported no AVFoundation encoder. No generated fixture or third-party sample art was added.
- Multi-display, sleep/wake, fullscreen behavior, actual desktop layering, shutdown restoration and extended playback remain unverified.

## Current prototype boundary

The working app is a functional local library/import foundation and a one-display engine prototype. It is not yet a reliable shipping wallpaper engine. Display topology, independent display assignments, power policy, durable import journaling, bounded playback recovery, and actual desktop behavior still require implementation and real-Mac verification. See [RELIABILITY.md](RELIABILITY.md) and [ENGINE_FAILURE_MODES.md](ENGINE_FAILURE_MODES.md).

## 2026-11-27 — Phase 2 product expansion

- Preserved `Sources/Studio/WallpaperEngine/DesktopEngine.swift`; no upstream implementation was merged or copied.
- Reworked the main navigation into distinct Discover, My Library, Collections, Widgets and Community destinations with a persistent Settings entry. Added local favorites, search/type/category filters, sorting, wallpaper details, editable collections and a catalogue hero/starter collection.
- Added a metadata-only, versioned starter catalogue of 15 Wikimedia Commons still works with per-file creator, file page, license and attribution. Distribution is per-item/on-demand; no artwork bytes or prototype macOS sample video are bundled. Network retrieval of each individual work is still not verified. Null upstream size/hash fields are explicitly unknown; local managed import computes SHA-256 for duplicate detection, with no source digest comparison.
- Added an on-demand Wallhaven SFW provider and community UI, source details and outbound Reddit search links. Provider parsing is unit-tested, but the live remote service and its current rate behavior were not exercised during this build session.
- Added native Settings surfaces. Appearance mode/accent and countdown date are persisted. Other capabilities are described as current behavior or forthcoming rather than exposed as inactive switches. Library removal/storage management and launch-at-login remain unimplemented.
- Added three WidgetKit widgets (Clock & Date, Favourite Wallpaper and Countdown), app-group data sharing, and the macOS Edit Widgets guidance. Corrected and verified the extension point in the built appex Info.plist. Xcode builds the extension, but signing, widget registration, placement, refresh and shared-container runtime are still unverified.
- Runtime inspection of the built app showed distinct Discover and My Library content, the existing local imported wallpaper, the catalogue entries, the Widgets gallery, and General/Appearance Settings. Screenshots were observed through computer-use capture; no PNG screenshot artifacts were saved in the repository. No catalogue download was initiated and no playback/apply action was used in this inspection.
- `swift test --disable-sandbox --scratch-path /private/tmp/StudioPhase2SwiftBuild` passed 7 tests, 0 failures. Tests cover import/deduplication/persistence, corrupt input, migration, interrupted import cleanup, catalogue metadata and Wallhaven decoding.
- Xcode Debug ARM64 app + extension build succeeded with `OTHER_SWIFT_FLAGS=-disable-sandbox`. `xcodebuild analyze` exited successfully. The first build attempt exposed a real widget-gallery closure type error, which was fixed. Bundle inspection confirmed the catalogue resource and `com.apple.widgetkit-extension` point identifier.
- `plutil -lint` passed for the Xcode project, app entitlements, widget entitlements and WidgetKit extension Info.plist. Manifest JSON parses and contains 15 unique works across seven listed categories (4 Nature, 3 Space, 2 Abstract, 2 Architecture, 1 Cyberpunk & City, 1 Minimal, 2 Atmospheric). No anime work is included.
- Xcode emitted environmental diagnostics about unavailable CoreSimulator services, restricted user cache/log paths, malformed local provisioning profile and a destination ambiguity. These did not prevent the macOS build or static analysis. These diagnostics are not Studio compiler warnings. No manual sleep/wake, fullscreen/Spaces, physical widget placement, Wallhaven request, downloaded asset playback, or multi-display check was performed.
- Docs updated: `README.md`, `ARCHITECTURE.md`, `DESIGN_SYSTEM.md`, `RELIABILITY.md`, and `THIRD_PARTY_NOTICES.md`; added `ASSET_CATALOGUE.md`.

## Current product boundary

Phase 2 now has a materially broader native UI, local collection workflows, a licensed metadata catalogue, SFW community search, Settings and a buildable WidgetKit extension. It is not yet the complete acceptance milestone: live Wallhaven/API behavior, source downloads and playback of newly acquired assets, downloaded-media cancellation/progress, widget runtime, settings persistence across app restart, saved screenshot artifacts, and manual engine lifecycle/benchmark cases remain to verify. See [RELIABILITY.md](RELIABILITY.md), [ENGINE_BENCHMARKS.md](ENGINE_BENCHMARKS.md) and [ASSET_CATALOGUE.md](ASSET_CATALOGUE.md).
