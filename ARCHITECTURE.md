# Studio architecture status

Studio is intended to be an original native macOS application. WallFlow and LiveWall live only in ignored local research checkouts; they are not product dependencies or code foundations.

## Current source state

Studio is a SwiftUI/AppKit macOS application built by `Studio.xcodeproj`; `Package.swift` remains the unit-test harness. `StudioApp` owns a `Library`, `DesktopEngine` and `DesktopWidgetManager`. The library stores media and wallpaper state; the engine owns per-display AVQueuePlayer/AVPlayerLooper sessions; the widget manager owns declarative Scene/layout persistence and macOS 15+ desktop-level widget windows. The existing WidgetKit extension remains a separate system-managed path on macOS 14+. Community discovery is behind a Wallhaven provider actor; live video sources remain separate from managed media until validation and explicit import.

The schema-2 shared video content manifest has fourteen NASA/NOAA records with measured assets and SHA-256 pins; rows remain source-only until downloaded and imported. Still, Dynamic HEIC, interactive-scene and website catalogues are not yet represented. The app defines twenty widget kinds; twenty desktop surfaces are currently addable on macOS 15+; Audio Visualiser is opt-in and requires microphone access. The Now Playing surface controls Studio's assigned wallpaper on its display; it does not read other apps' media sessions. Physical desktop compositing/input validation is still an open gate. Five validated first-party Scene presets can be installed, and saved Scenes can be switched, created empty, duplicated, imported from, and exported to declarative JSON packages. Scene switching replaces widget windows and attempts safe wallpaper restoration. Package schema v1 cannot preserve multiple wallpapers per display or multiple displays of the same built-in/external role. Native picker/runtime rendering validation remains incomplete. The website is not implemented.

## Target boundary

The existing AVQueuePlayer/AVPlayerLooper surface path remains owned by `DesktopEngine`. `DisplayTopologyManager` queries current AppKit screens and Core Graphics display metadata. Each connected display has a stable UUID-based assignment key, a conservative vendor/model/serial-or-name fingerprint, a playback output and an optional persisted scaling/pause setting. Same on All shares a playback session for identical wallpaper assignments; Independent mode creates one session per display to preserve transport independence. The shared-session implementation is a prototype pending physical multi-display presentation, synchronization, and system-resource measurements. The `Library` observable object remains the durable source of assignments and is shared by the UI and menu bar. AppKit surfaces/player layer attachment remain MainActor-owned. Remote catalogue entries are separate from local `Wallpaper` records until a validated import commits.

## Product lifecycle

One menu-bar application process owns the library, gallery window, playback engine and provider operations. Closing the gallery does not quit the menu-bar app. Quit tears down engine sessions and observers after state changes have already been persisted. Startup restores library state and asks the engine to reconcile per-display outputs. Multi-display desktop behaviour is not yet verified against physical screens; hot-plug, sleep/wake and power policy remain runtime verification work.

## Milestone 3 host boundary

`Sources/Studio/DesktopExperience/DesktopHostLab.swift` remains a separate host experiment. The product runtime is implemented in `DesktopWidgetManager.swift`, uses public SwiftUI `.windowLevel(.desktop)` on macOS 15+, and persists a declarative schema in `DesktopWidgetDocument.swift`. Desktop pixels and Finder interaction remain an explicit runtime gate. See [DESKTOP_WIDGET_ENGINE.md](DESKTOP_WIDGET_ENGINE.md).
