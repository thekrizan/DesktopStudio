# Third-party notices

## Product dependencies

No source code or assets from WallFlow or LiveWall are part of Studio. Their local Git checkouts are research-only, excluded from the main repository, and retain their own histories and complete license files. They are not linked as Swift packages, targets or runtime dependencies.

The current Studio source imports only Apple frameworks (SwiftUI, AppKit, AVFoundation, UniformTypeIdentifiers, ImageIO and OSLog); no external package dependency is declared. Do not add a reference component as a product dependency. If a future implementation uses third-party code, add the exact repository, commit, license text and modifications here before integration.

## Remote content sources

Studio includes a metadata-only starter catalogue in `Resources/starter-wallpapers.json` containing 15 Wikimedia Commons works. No wallpaper bytes are bundled. Each entry records the exact Commons file page, creator, licence, licence URL and attribution string. The per-file rights are not interchangeable; preserve each record when an item is imported or redistributed. See [ASSET_CATALOGUE.md](ASSET_CATALOGUE.md) for the readable inventory. Commons content may have additional source-specific notices; the manifest records the licence shown on the individual file page at research time. Users explicitly initiate each download.

Studio can query the Wallhaven public SFW API for externally hosted search results. These are third-party discoveries, not Studio assets, and search results do not grant a redistribution licence. The app links to the Wallhaven source page. Community provider behavior and current API availability remain subject to runtime verification. Wallhaven API documentation: https://wallhaven.cc/help/api.

Reddit and other community destinations are outbound search links only. Studio does not scrape community pages or rehost their media. No third-party code dependency is currently included.
