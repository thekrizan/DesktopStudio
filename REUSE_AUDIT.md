# Reuse audit: research only

The project direction is an independently engineered Studio engine. WallFlow and roshworldwide/LiveWall are read-only comparison projects, not source foundations, binary dependencies or Swift package dependencies. No source or artwork from either checkout is included in Studio.

Exact local commit pins and the source-by-source research are in [references.lock](references.lock), [ENGINE_RESEARCH.md](ENGINE_RESEARCH.md), and [REFERENCE_BASELINES.md](REFERENCE_BASELINES.md). Both checkouts are separate Git repositories under `ReferenceSources/*-upstream`, excluded from the Studio repository. The full MIT license texts remain in their respective upstream checkouts.

| Subsystem | WallFlow | LiveWall | Studio decision |
|---|---|---|---|
| App lifecycle | SwiftUI app scenes + AppDelegate | manual AppKit app/delegate | Original Studio lifecycle, one process |
| Desktop window layer | borderless click-through `desktopIconWindow - 1` | similar surface level and behavior | Independently test the public AppKit layer and Space behavior |
| Video playback | per-screen `AVQueuePlayer` + `AVPlayerLooper` | per-screen `AVQueuePlayer` + `AVPlayerLooper` | Own session manager, explicit status/error state, AVFoundation backend |
| Multi-display | `CGDirectDisplayID` keyed outputs | display ID + localized name | Hardware UUID for saved identity, runtime ID only for CoreGraphics calls |
| Power policy | battery/Low Power/sleep/fullscreen approximation | sleep + window occlusion | Start with reliable event signals; best-effort coverage remains optional |
| Import | managed copies/conversion; direct final destination | managed or external references | Managed, hashed, staged, verified before record commit |
| Persistence | JSON library; UserDefaults preferences/assignments | JSON library; UserDefaults preferences/assignments | Versioned transactional repository and recovery design; current slice uses versioned atomic JSON |
| Poster cache | disk JPEG + `NSCache` | disk JPEG + async generator | Current slice stores disk posters and uses a bounded-use in-memory cache; concurrency limits remain future work |
| UI/library | search, favorites, collections, sort/filter | library, displays/settings panes | Build a local-first Discover UI with no fake remote catalog |
