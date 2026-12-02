# Studio design system

## Direction

Cinematic, spacious and native. Wallpaper artwork leads; interface chrome stays quiet and legible. The application has Discover, My Library, Collections, Widgets, Community and Displays destinations, with Settings in the sidebar footer. Discover focuses on locally validated live video and ten official NASA/NOAA source listings. Source-listed entries are clearly not downloaded or playable until an explicit transfer and AVFoundation import validation succeeds. No still artwork is presented as a live wallpaper.

## Color tokens

| Token | Hex | Use |
|---|---|---|
| canvas | `#171916` | Main dark canvas |
| sidebar | `#20221E` | Stable sidebar fallback |
| surface | `#252720` | Content surface |
| elevated | `#2D3028` | Raised controls / selected state |
| textPrimary | `#F0EEE6` | Titles and essential text |
| textSecondary | `#A5A79B` | Metadata and supporting copy |
| textMuted | `#787C72` | Low-priority labels |
| sage | `#A1AA8D` | Primary accent and selection |
| copper | `#B58A6A` | Secondary accent, sparingly |
| separator | white at 8–12% | Hairlines and grouped regions |

The app currently follows macOS appearance or persists a user-selected Light/Dark override. Native semantic control colours provide the light appearance; the full palette still needs visual QA in both modes.

Desktop widget surfaces now use the shared `StudioWidgetPalette` and `StudioWidgetMaterial` definitions in `DesktopWidgetDesignSystem.swift`. The eight curated palette values are Obsidian, Glacier, Ember, Verdant, Dusk, Rosewood, Paper and Monochrome; widgets can follow their Scene tokens or store an individual palette override. Paper and Solid Light set a light rendering environment so semantic widget text remains dark. Materials are Frosted, Tinted, Solid Dark, Solid Light, Glass, Liquid-inspired, Liquid Dark-inspired and Bare. Glass variants use SwiftUI's native Liquid Glass effect on macOS 26 and a native regular material fallback on earlier supported releases.

Desktop widget sizing is a named catalogue of Mini, Small, Medium, Large, Tall, Wide, Large Wide and Ultra Wide presets. The Gallery offers only presets declared by each widget kind. Placement uses normalized logical display coordinates and calculates a different initial footprint for each selected preset. Clock and Weather adapt their composition to compact, standard, large and wide frames; many other widget renderers still need individually art-directed compositions and visual review at every advertised size.

## Layout and type

- Use SF system typography and native control sizes.
- Spacing increments: 4, 8, 12, 16, 24, 32, 40, 48 points.
- Artwork grid: adaptive columns, preserve source aspect ratio or a deliberate consistent crop with preview. Avoid layout jumps when posters arrive.
- Radii: 6–8 for controls, 10–14 for artwork/surfaces; reserve larger radii for a small number of feature panels.
- Keep metadata on stable opaque/material surfaces when contrast over imagery is uncertain.

## Materials and accessibility

Navigation uses native split-view/sidebar conventions, artwork tiles and stable information surfaces. Do not add unsupported Liquid Glass APIs without availability checks. Respect Increase Contrast, Reduce Transparency, Reduce Motion, keyboard focus, VoiceOver labels and hit targets. Current section and tile transitions read Reduce Motion; further accessibility review remains. Motion should communicate selection, apply, or navigation; no idle ambient motion.

## Interaction components

- `ArtworkTile`: cached poster, title, compact format/resolution metadata, focus ring, keyboard activation. Hover actions are revealed contextually and duplicated in a keyboard menu.
- `SearchField`: command-F focus, Escape clear/close behavior, immediate local filtering.
- `FilterChip`: selected state conveyed by shape/text as well as color.
- `MenuBarPopover`: compact current item, actual playback status, play/pause, previous/next, recent list, import/open/settings/quit.
- `EmptyLibrary`: explain that files remain local and offer Import; no fake editorial content or community data.

## Screen composition

Discover has a video-first hero, categories backed by the official source list and the user's local library, and a live source grid with explicit download/collection installation actions. Local posters are generated during validated import; remote source posters are displayed only where a source URL is available. Community provides Wallhaven search and outbound community links; its live network behavior has not yet been manually verified. Displays provides a display map, shared/independent assignment mode, per-display wallpaper selection, playback controls and Fill/Fit/Stretch controls. These controls compile, but their physical display behavior is not yet runtime verified. Widgets has a WidgetKit extension and editor, though actual macOS registration and placement require runtime verification. Themes remain forthcoming and are not presented as an active destination.

Milestone 3 adds an engineering-only Desktop Host Lab route from the Discover toolbar and menu-bar popover. Its purpose is to compare host geometries, not to present a finished widget gallery. The sample panels use native materials for a clear composition; no conclusions about desktop placement or usability should be drawn until the unobstructed desktop and input checks in `DESKTOP_WIDGET_ENGINE.md` are completed.

The Widgets section has a searchable, category-filtered gallery for the twenty first-party desktop widget kinds. Each entry describes its data and supported sizes. The pre-add preview uses the same SwiftUI renderer as a desktop instance and shows honest loading or unavailable states for unconfigured data sources. Adding requires choosing a size and connected display; palette and material are applied to the new instance. The installed-widget inspector stores appearance settings and widget-specific clock or media options in the active Scene. Detailed permission, provider, and interaction testing is still required before the widget platform can be considered complete.
