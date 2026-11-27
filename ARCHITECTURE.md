# Studio architecture status

Studio is intended to be an original native macOS application. WallFlow and LiveWall live only in ignored local research checkouts; they are not product dependencies or code foundations.

## Current source state

Studio is a SwiftUI/AppKit macOS application built by `Studio.xcodeproj`; `Package.swift` remains the portable unit-test harness. `StudioApp` owns one `Library` and `DesktopEngine`, shared by the gallery and menu-bar surfaces. `Library` stores managed media, posters, categories, favorites, collections, SHA-256 and active playback intent in a versioned JSON document. `DesktopEngine` remains the existing original AVQueuePlayer/AVPlayerLooper and desktop surface implementation; it was deliberately not changed in Phase 2. The catalogue manifest is a separate bundled metadata resource. Community discovery is behind a Wallhaven provider actor. The `StudioWidgets` app extension shares favorite poster metadata and countdown configuration through an App Group.

Phase 2 adds UI-level state and collection workflows, source attribution on local wallpaper records, an on-demand Commons catalogue, Wallhaven SFW search, native settings surfaces, and three WidgetKit configurations. These are not all runtime verified. The local data store remains JSON rather than SQLite; durable import journaling and managed-file reconciliation across power loss are still gaps. See `RELIABILITY.md` for the implemented/remaining boundary.

## Target boundary

The engine boundaries and ownership are documented in [ENGINE_ARCHITECTURE.md](ENGINE_ARCHITECTURE.md). Keep UI commands separate from engine operations; the current `Library` observable object is shared by the UI and menu bar and is the persisted source of wallpaper intent. AppKit surfaces/player layer attachment remain MainActor-owned. Catalogue and community are separate from local wallpaper models until the user explicitly imports a catalogue asset.

## Product lifecycle

One menu-bar application process owns the library, gallery window, playback engine and provider operations. Closing the gallery does not quit the menu-bar app. Quit tears down engine sessions and observers after state changes have already been persisted. Startup restores library state and asks the engine to reconcile. Multi-display topology and power-policy work remain future engine milestones.
