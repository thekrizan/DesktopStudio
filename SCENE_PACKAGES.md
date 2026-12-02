# Scene packages

## Current model

`DesktopScenePackage` is a schema-versioned Codable value with a stable package ID, summary, preferred wallpaper content ID, explicit wallpaper fallback, performance-profile preference, theme tokens, and declarative widget presets. Each widget can target the primary display, all displays, built-in displays, or external displays. Older presets without a role decode as primary. A role with no matching built-in/external display falls back to the primary display. Validation bounds identifiers, widget count, layouts, widget configuration, theme values, and profile names. Package data cannot include executable code, absolute paths, or runtime objects.

`DesktopScene` stores the installed package ID and stable wallpaper content ID alongside its concrete display UUID assignment, widget instances, theme tokens, and profile. The Scene store remains atomic. The decoder supplies defaults for the added fields so schema-version-1 layouts created before packages remain readable.

## First-party packages

| Package | Preferred wallpaper | Included widgets | State |
| --- | --- | --- | --- |
| Cosmic Observatory | `nasa-black-hole-pair-simulation` | Clock & Date, World Clock, Sun & Moon, Weather | Asset is in the verified source catalogue; install/download remains user controlled. |
| Abyss | `noaa-crossota-jellyfish` | Clock & Date, Studio Now Playing | Asset is in the verified source catalogue; Now Playing controls Studio's wallpaper only. |
| Neo Tokyo | `studio:neo-tokyo-rain` | Clock & Date, Weather, Network Monitor, App Launcher, Studio Now Playing | No matching first-party media asset exists yet; installing preserves the current wallpaper. |
| Solstice | `studio:solstice-nature-dynamic` | Clock & Date, Calendar grid, Weather, Focus Timer | No matching nature/Dynamic HEIC asset exists yet; installing preserves the current wallpaper. |
| Command Centre | `nasa-earth-at-night` | CPU, Memory, Network, Storage, Developer Status, Tasks, Notes, Focus Timer | Asset is in the verified source catalogue. Developer Status still needs a user-selected Git folder. |

The Discover Scene Composer lists saved Scenes, creates an empty Scene, switches the active Scene, and saves the active layout as a named copy. Save As keeps wallpaper assignments, widget configuration and geometry, theme tokens, and performance profile while creating a new Scene ID and fresh widget IDs; the copy is detached from its first-party package. On switching, Studio closes the previous Scene's widget windows, opens the selected Scene's supported widgets, and attempts to restore its wallpaper assignments. Wallpaper changes are applied only when every connected display has a matching assignment to a locally installed media file; otherwise the current wallpapers are preserved and a notice is shown. A Scene without assignments leaves the current wallpapers untouched.

Custom Scenes can be exported as validated JSON `DesktopScenePackage` files and imported through the macOS file picker. The package contains stable wallpaper content IDs, display roles, normalized widget layout/configuration, theme tokens and the performance profile; it contains no local file paths or executable code. Import validates the complete schema and layout before writing a new Scene. If the referenced wallpaper is not in the library, widgets are still installed and the current wallpaper is preserved. Export is restricted when it would lose meaning: the package schema currently supports one wallpaper across all displays and one built-in plus one external display role, so mixed wallpaper assignments, partial assignments, multiple displays of one role, or disconnected widget displays are rejected with an explanation. Lock/group editor metadata is not currently represented by the package format.

First-party package installation applies a matching locally imported wallpaper by stable content ID to connected displays, records the assignment for each stable display UUID, and places widgets according to each preset's display role. A missing wallpaper does not replace the current desktop. The widget surfaces consume the package's background and accent tokens. This provides one wallpaper across displays; packages still cannot choose different wallpaper assets per display.

Custom exports with no wallpaper use the schema's `studio:scene-wallpaper-unassigned` sentinel. Import resolves that sentinel to no wallpaper preference, so a widgets-only Scene keeps the current wallpaper without raising a false missing-asset warning.

## Limits and next work

- `performanceProfile` controls the shared system-monitor sampler: Automatic uses a five-second interval, Efficient 15 seconds, and Maximum two seconds. Low Power Mode imposes at least 15 seconds; fair/serious/critical thermal states and warning/critical memory pressure impose longer intervals. These profiles do not yet change AVPlayer decoding, video quality, wallpaper frame rate, or scene rendering. The interval policy is unit-tested, but CPU/energy savings have not been benchmarked.
- Per-display widget roles are stored as concrete stable display UUIDs at installation. User Scene switching, Save As, validated JSON import and constrained export are implemented. Different wallpaper assets per display are not representable in package schema v1. Widget Scene persistence and wallpaper-library persistence are separate stores; applying wallpapers is guarded against partial/missing assignments but is not a cross-store transaction.
- The first-party packages are defined in Swift rather than shipped as separate signed JSON files. External package signatures and trust UI are not implemented.
- Neo Tokyo and Solstice intentionally refer to stable IDs not yet present in the catalogue. Their explicit fallback is to keep the current wallpaper.
- Runtime desktop-level visibility, Finder interaction, Spaces behavior, package import/export through native pickers, Scene switching, and actual preset application remain unverified on this machine. Automated tests cover package validation/coding, custom Scene export and semantic rejection cases, legacy Scene decoding, installation persistence, Save As copying, and unavailable-wallpaper fallback.
