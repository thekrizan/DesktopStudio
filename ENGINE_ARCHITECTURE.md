# Studio wallpaper engine architecture

## Design goals

Own the orchestration, identity, state, reconciliation, persistence boundary, policy and recovery behavior. AVFoundation remains the decoder/renderer. Reference checkouts are research-only; the engine target must never depend on them.

```mermaid
flowchart LR
  UI[SwiftUI Gallery / Menu Bar] -->|commands| C[WallpaperStateCoordinator]
  C <--> DB[LibraryRepository / SQLite]
  C --> T[DisplayTopologyManager]
  C --> P[PlaybackPolicyEngine]
  C --> R[RecoveryManager]
  C --> S[DesktopSurfaceManager]
  S -->|surface handle| X[PlaybackSessionManager]
  X --> AV[AVPlayer / AVQueuePlayer + AVPlayerLooper]
  M[MediaPipeline] --> DB
  M --> CACHE[Poster Cache]
```

## Ownership and boundaries

- **WallpaperStateCoordinator (`@MainActor` initially):** authoritative user-visible state and command serialization. Exposes immutable snapshots/`AsyncStream` updates; receives apply, preview, pause, resume, next, assignment, import-completed and topology-changed commands. It does not perform media probing or blocking disk I/O.
- **DisplayTopologyManager:** maps `NSScreen` snapshots to `DisplayDescriptor` records, registers CoreGraphics reconfiguration callbacks, coalesces changes, then publishes a new topology on MainActor. Stable `CGDisplayCreateUUIDFromDisplayID` identity is preferred for saved association; `CGDirectDisplayID` is runtime-only and can change across attach/boot/hardware changes. Name/resolution are labels/diagnostics, not the key. Preserve assignments for currently absent UUIDs.
- **DesktopSurfaceManager:** owns exactly one surface per connected display UUID, maps CoreGraphics display UUID/runtime ID to current NSScreen geometry, creates click-through AppKit windows and reconciles their visibility/Space behavior. No player objects live in the UI.
- **PlaybackSessionManager:** owns sessions and all player/item/looper/KVO/notification lifetimes. A session belongs to an assignment + current surface generation. Apple describes `AVPlayerLooper` as the queue-player API for looping an item [here](https://developer.apple.com/documentation/avfoundation/avplayerlooper). It is the current prototype candidate, not a claim of gap-free behavior for arbitrary encodes. failures/status and item failures flow into explicit session events. A single session fans its player layer to output only when experiments show safe; per-display independent playback may require distinct players for independent policy/audio/timing. Measure rather than assume.
- **MediaPipeline:** async metadata validation and poster creation with bounded concurrency, cancellation, resource limits, content-type inspection and atomic cache output. It never creates long-lived playback players for cards.
- **PlaybackPolicyEngine:** computes a reason set (user pause, sleep, battery policy, visibility estimate, no assignment, recovery hold); desired playing is true only if no blocking reasons. Inputs are event signals; one coalesced timer may be used for APIs without events and must stop when no relevant wallpaper is active.
- **Persistence:** repository actor owns SQLite connection and schema. Files live under Application Support in content-addressed/UUID-managed path; import journal coordinates filesystem and SQLite transactions. Writes are immediate for user intent and assignments.
- **RecoveryManager:** idempotent startup and runtime reconciler, bounded retries with jittered backoff and generation tokens. Failed recovery leaves a stable static desktop and explanatory diagnostics; never spins a player restart loop.

## Display APIs and limits

Use `CGDisplayRegisterReconfigurationCallback`/remove callback to receive added, removed and changed display IDs, and `CGDisplayCreateUUIDFromDisplayID` for hardware identity. Apple documents the display callback and removal lifecycle [here](https://developer.apple.com/documentation/coregraphics/cgdisplayregisterreconfigurationcallback) and the AppKit Space behaviors [here](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct). Callback does minimal work and schedules a MainActor refresh after the callback; removed IDs may no longer be queried. `NSScreen.screens` is refreshed after the notification, and geometry conversion is tested with arrangement/orientation changes. Treat screen enumeration index as non-identity.

AppKit documents Space/Mission Control collection behaviors including `.canJoinAllSpaces`, `.stationary`, `.ignoresCycle` and `.fullScreenNone`; those are preferences, not a guarantee that all Spaces/Stage Manager/fullscreen combinations keep a desktop wallpaper visible. Proposed surface level `desktopIconWindow - 1` is a hypothesis to verify in a live app; these APIs do not provide a contractual “wallpaper under Finder icons on every desktop context” guarantee. If a supported configuration fails, Studio will report a limitation and use a native still fallback. Never use private APIs or process injection.

Fullscreen detection has no identified general public API that authoritatively reports every fullscreen app and exact covered physical screen. Window-list geometry can be used only as a best-effort heuristic and should be documented as approximate; do not request Screen Recording or Accessibility merely to improve a power policy. Initially policy will prioritize screen sleep/wake, app lifecycle and explicit user settings; coverage pause is opt-in/best-effort.

## Playback experiment gate

Compare `AVPlayerLooper` on one `AVQueuePlayer`, replacing an `AVPlayerItem`, and a small AssetWriter-generated loop fixture. Measure loop boundary gaps/audio continuity (audio defaults muted), startup latency, timebase drift and resource release using known-good CFR/VFR H.264 and HEVC clips. Do not hand-seek to time zero as the presumed seamless implementation. Build the chosen path as a narrow `PlaybackBackend` seam only after measurement; the first production backend stays AVFoundation.

## Import and state flow

`MediaPipeline.inspect` -> validated metadata -> reserve import journal row -> stream copy to unique staging file while hashing -> flush/close -> verify size/readability and poster -> rename on same volume -> SQLite transaction inserts item + journal committed -> snapshot emits. Failure deletes staging and leaves no library row. Startup scans journal/staging and completes cleanup or safe recovery idempotently. `apply` persists assignment before engine reconcile, so the desired state survives a crash before surface/player creation.

## Concurrency

UIKit does not enter the design. All AppKit windows and player-layer attachment are MainActor isolated. Persistence is a dedicated actor around a serialized SQLite connection; media decode/probe tasks run in bounded utility tasks and return Sendable value records. Cancellation generations prevent old async imports/player readiness from overwriting newer intent. No blocking `DispatchGroup.wait` on MainActor.

## Diagnostics

Use `Logger(subsystem: "com.studio.desktop", category: ...)`, stable wallpaper/display pseudonymous UUIDs, state transition reasons, media type/duration/dimensions and error domains/codes. Do not log full paths or media contents. Provide an exportable diagnostic bundle later with user review and redaction.

## Current implementation boundary

`Sources/Studio/WallpaperEngine/DesktopEngine.swift` is the first original single-display prototype. It owns notification, surface and playback resources together; this is intentionally narrower than the target decomposition above. It currently creates output only on `NSScreen.main` and uses `NSApplication.didChangeScreenParametersNotification`, not a CoreGraphics reconfiguration registration. No different-per-display assignments exist yet. Keep this explicit until a tested topology manager/session boundary lands.
