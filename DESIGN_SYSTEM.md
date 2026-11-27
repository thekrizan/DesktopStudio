# Studio design system

## Direction

Cinematic, spacious and native. Wallpaper artwork leads; interface chrome stays quiet and legible. The current application has distinct Discover, My Library, Collections, Widgets and Community destinations, with Settings in the sidebar footer. The UI uses imported local artwork and a licensed, on-demand still-image catalogue; it does not claim to provide bundled live wallpapers or fabricated community activity.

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

Discover has a catalogue hero, category filters, local library content and curated starter assets. The catalogue lists 15 real Wikimedia Commons still-image entries with per-item source/license records; remote artwork is previewed and downloaded only on explicit request. Community provides Wallhaven search and outbound community links; its live network behavior has not yet been manually verified. Widgets has a WidgetKit extension and editor, though actual macOS registration and placement require runtime verification. Themes remain forthcoming and are not presented as an active destination.
