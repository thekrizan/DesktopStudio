# Third-party notices

## Product dependencies

No source code or assets from WallFlow or LiveWall are part of Studio. Their local Git checkouts are research-only, excluded from the main repository, and retain their own histories and complete license files. They are not linked as Swift packages, targets or runtime dependencies.

The current Studio source imports only Apple frameworks (SwiftUI, AppKit, AVFoundation, UniformTypeIdentifiers, ImageIO and OSLog); no external package dependency is declared. Do not add a reference component as a product dependency. If a future implementation uses third-party code, add the exact repository, commit, license text and modifications here before integration.

## Remote content sources

Studio no longer ships or presents the previous 15-image Wikimedia Commons starter collection. The old manifest and view were removed. `Resources/live-wallpapers.json` contains fourteen official NASA/NOAA source listings with per-item page, direct URL, credit and source-rights references. No video bytes are bundled. Ten NOAA and four NASA media files have passed isolated Studio import and playback checks; each contains an audio track whose content and rights remain unassessed, so the files are not cleared for Studio redistribution. Their SHA-256 pins protect against byte changes but do not authenticate the manifest or grant rights. Six unverified NASA SVS URLs were removed after download failures so Discover does not expose broken candidates. See [ASSET_CATALOGUE.md](ASSET_CATALOGUE.md) for per-item evidence. Preserve source attribution in every local library record.

Studio can query the Wallhaven public SFW API for externally hosted search results. These are third-party discoveries, not Studio assets, and search results do not grant a redistribution licence. The app links to the Wallhaven source page. Community provider behavior and current API availability remain subject to runtime verification. Wallhaven API documentation: https://wallhaven.cc/help/api.

Reddit and other community destinations are outbound search links only. Studio does not scrape community pages or rehost their media. No third-party code dependency is currently included.
