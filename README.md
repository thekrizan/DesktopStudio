# Studio

Studio is an original native macOS desktop-personalisation project. WallFlow and LiveWall are local read-only research references, not code dependencies. See [ENGINE_RESEARCH.md](ENGINE_RESEARCH.md) and [ENGINE_ARCHITECTURE.md](ENGINE_ARCHITECTURE.md).

## Current status

Studio is a native macOS 14+ application with an original wallpaper engine, persistent menu-bar controls, managed local imports, a local library and wallpaper restoration. The owner has manually verified application launch, menu-bar controls, desktop video playback, Play/Pause and library presence on this Mac. This phase adds distinct Discover, Library, Collections, Community and Widgets destinations; a 15-entry Commons catalogue; Wallhaven SFW search; settings and a WidgetKit extension. Build and automated-test status for this phase is recorded in [PROGRESS.md](PROGRESS.md). Widget installation, catalogue downloads, Wallhaven requests and broader desktop lifecycle behavior are not claimed as runtime-verified here.

## Build and test

Requires Xcode and macOS 14 or later. Build the app and run the portable library tests:

```sh
xcodebuild -project Studio.xcodeproj -scheme Studio -configuration Debug -destination 'platform=macOS' build
swift test
```

In restricted environments, SwiftPM may require `--disable-sandbox` and writable module/scratch paths, for example `SWIFT_MODULECACHE_PATH=/private/tmp/StudioModuleCache CLANG_MODULE_CACHE_PATH=/private/tmp/StudioModuleCache swift test --disable-sandbox --scratch-path /private/tmp/StudioSwiftBuild`.

The Xcode target produces a macOS 14 `.app`. The package is retained for `swift test`. The app has not been code-signed for distribution. Reference builds are documented in `REFERENCE_BASELINES.md`.

## Local research sources

`ReferenceSources/*-upstream` are Git checkouts with independent histories and are excluded from the Studio repository. Their current commit pins are in `references.lock`.
