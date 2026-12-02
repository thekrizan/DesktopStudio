# Studio

**Studio is a native macOS desktop-personalisation application.** This repository contains the `v0.1.0-prototype` project: a SwiftUI/AppKit application with a local wallpaper library, AVFoundation playback, menu-bar controls, a WidgetKit extension, and experimental desktop widgets and Scenes.

Studio is an early prototype. The project builds for macOS 14 and later, but not every feature has completed runtime validation. This repository does not include personal wallpapers or user-library data.

## Current capabilities

- Import and manage local image and video wallpapers in the user's Application Support library.
- Discover source-listed live wallpapers and explicitly download/import supported media.
- Play muted video wallpapers through AVFoundation with per-display assignment infrastructure.
- Use the menu-bar controls and WidgetKit extension.
- Configure desktop widget types and declarative Scene layouts. Desktop window ordering, editing interactions, and Scene application remain prototype capabilities and require manual validation on supported macOS versions.

The 20 widget kinds and five first-party Scene definitions are represented in the product model. Their real desktop behavior is not uniformly verified. Multi-display hot-plug, continuous playback/looping, sleep/wake, Lock Screen support, and drag-and-drop import are also not release-verified. Studio does not currently provide native Mac Lock Screen widgets.

## Requirements

- macOS 14 or later.
- Xcode with the macOS SDK.
- Swift 6 toolchain for the package test suite.

## Build and test

Build the app and embedded WidgetKit extension:

```sh
xcodebuild -project Studio.xcodeproj -scheme Studio -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

Run the XCTest suite through Swift Package Manager:

```sh
swift test
```

The suite uses isolated temporary fixtures. Network/media tests may be opt-in or skipped unless their documented fixtures are configured.

## Release packaging

Create a universal Release app and local DMG:

```sh
scripts/package-macos.sh
```

Outputs are written to `dist/Studio.app` and `dist/Studio.dmg`. Without a Developer ID identity, the script creates an ad-hoc locally signed build; this is not notarized and is not suitable as a public installer. See [build and distribution instructions](Documentation/BUILDING_AND_DISTRIBUTION.md).

## Architecture

- `Sources/Studio/App/` — app composition and entitlements.
- `Sources/Studio/Features/` — Discover, Library, Community, and Settings UI.
- `Sources/Studio/MediaLibrary/` — wallpaper records, imports, and persistence.
- `Sources/Studio/WallpaperEngine/` — playback and display topology.
- `Sources/Studio/DesktopExperience/` — desktop widget and Scene prototypes.
- `Sources/Studio/Widgets/` — WidgetKit extension.
- `Tests/` — XCTest coverage for models, persistence, media policy, and isolated flows.

Additional implementation notes: [architecture](ARCHITECTURE.md), [wallpaper engine](LIVE_WALLPAPER_ENGINE.md), [desktop widgets](DESKTOP_WIDGET_ENGINE.md), [display management](DISPLAY_MANAGEMENT.md), [Scene packages](SCENE_PACKAGES.md), and [reliability limits](RELIABILITY.md).

## Privacy and content

Studio stores the personal wallpaper library locally under `~/Library/Application Support/Studio/`. Personal media, metadata, and recovery snapshots are not part of this repository. No bundled sample wallpapers are included until redistribution rights are established. Network, microphone, and user-selected file access are described in the app's permissions and source.

## Contributing and reporting issues

Please include your macOS version, Mac architecture, Studio build number, relevant logs with personal paths removed, and clear reproduction steps. Do not attach private wallpaper files or library databases. There is no project license yet; redistribution and contribution licensing are therefore not granted by this prototype publication.

## Signing status

The current local environment has no Apple Development or Developer ID signing identity configured. The local package is ad-hoc signed and not notarized. Public distribution requires a Developer ID Application certificate, correctly provisioned app-group entitlements for both targets, and Apple notarization. See the distribution instructions before attempting release signing.
