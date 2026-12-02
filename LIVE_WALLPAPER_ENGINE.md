# Live Wallpaper Engine — Milestone 4 status

## Ownership and data flow

`DisplayTopologyManager` owns the current `NSScreen` snapshot on the main actor. It re-queries on `NSApplication.didChangeScreenParametersNotification` and reports public Core Graphics display UUID, vendor/model/serial, built-in status, name, geometry, backing scale and optional refresh rate.

`Library` is the durable source of wallpaper intent. Schema v4 adds a mode (`sameOnAll` / `independent`) and display assignment records. Schema v3 and the pre-document array format continue decoding. Existing managed media and local still images are not removed. A still remains a personal background; Discover's curated presentation is video-first.

`DesktopEngine` retains the original AppKit desktop surface and AVQueuePlayer/AVPlayerLooper path. It reconciles desired assignments against all connected screens rather than `NSScreen.main`. Each display owns an output window and AVPlayerLayer. In Same on All mode, displays assigned the same wallpaper share one `PlaybackSession` containing one queue/looper. Independent mode keys a session by display and wallpaper, preserving independent pause/failure behavior and ensuring a replacement does not reuse the outgoing wallpaper's player. Reconciliation also replaces an output if its session-sharing policy changes. Readiness and failure are observed on the queue player, because the looper clones its template item and the template may remain `.unknown` while the active queue item is ready. A local AVFoundation probe against the existing managed MP4 reproduced this distinction: template status stayed `.unknown`; queue/current-item status became `readyToPlay`, with playback time advancing at rate 1. This was the playback-start regression fixed on 2026-11-28. Apple [documents that multiple AVPlayerLayer objects may reference one player](https://developer.apple.com/documentation/avfoundation/avplayerlayer/init%28player%3A%29); whether Studio's separate desktop windows render every layer correctly, and whether session sharing reduces total system cost on this display path, still require multi-monitor validation and comparable measurements.

Assignment flow:

1. Same-on-all applies the persisted primary wallpaper ID to every current display.
2. Independent mode resolves each display by exact Core Graphics UUID, then a fingerprint only if it resolves uniquely across saved assignments and current screens.
3. A newly seen display in independent mode follows the `studio.newDisplayPolicy` preference: primary wallpaper, current wallpaper, ask, or leave unchanged.
4. Disconnect removes only that output. The saved record remains for reconnection.
5. Reconnection tries the UUID first; fingerprint fallback never chooses among ambiguous connected displays.

## Player and surface behavior

Each playback session uses an `AVQueuePlayer` with a muted `AVPlayerLooper` template. A video assignment prepares an output and preserves the prior output until the replacement window has been created. The app reports `Playing` only after the actual `AVPlayerLayer.isReadyForDisplay` KVO signal indicates that a video frame is ready, and the item status observer routes decoder failure into the display recovery path. Player time advancement alone is not treated as proof of rendered frames. Session teardown waits until the last attached output is removed, then disables looping and releases the player's items. In independent mode a per-display failure removes only that display's output; in shared mode a decoder failure affects every output attached to that session, while unrelated sessions remain isolated. A poster is used as a static fallback when available. The window remains at the existing desktop-icon-minus-one level with click-through enabled. The existing window placement path was previously manually tested for one display; the changed multi-display session behavior has not been manually tested.

Fill/Fit/Stretch map to AVPlayerLayer's resizeAspectFill/resizeAspect/resize. Still images continue to be set through public `NSWorkspace.setDesktopImageURL`.

## Memory pressure

The engine monitors public `DispatchSource.makeMemoryPressureSource` events while restored. At warning pressure it releases video outputs that are not currently meant to play; at critical pressure it switches every connected video output to its poster fallback and disposes the output window, layer, looper, queue items and player session. Still wallpapers are unaffected. A suspended display reports `Suspended`; when system pressure returns to normal, playback is rebuilt only for displays whose persisted desired state requests playback. A display the user leaves paused remains on its static fallback until resumed. This policy avoids automatic decoder restart churn while pressure remains high. It is unit-tested as a decision policy, but the OS event path and actual decoder/IOSurface reclamation have not been runtime-tested or benchmarked.

## Download/import boundary

The versioned live catalogue is metadata-only. Downloads are explicit. The transfer validates HTTPS host, status, MP4 MIME and maximum size, reports byte progress and supports task cancellation. The completed file is passed to the existing managed transactional importer. That importer hashes bytes, inspects AVFoundation playability, attempts optional poster generation and atomically commits media plus library metadata. A source row is never marked ready based on its manifest metadata alone. Import success still does not prove that a decoder can present frames; frame presentation is checked during runtime playback.

## What has and has not been verified

- Existing single-display video playback and menu-bar Play/Pause were verified by the user before this milestone.
- SwiftPM tests pass and the Studio ARM64 Debug target builds after the readiness fix. The rebuilt app was launched against the existing local library, the built-in display reported Playing, and the existing wallpaper was applied without changing or removing imported media. The independent AVFoundation probe confirms the MP4 advances; Finder desktop capture did not expose wallpaper pixels, so visible desktop-surface rendering remains unverified.
- Unit tests cover serialization, import and display matching behavior; no automated test yet hosts an AVPlayerLayer in a real desktop window.
- Session-key unit tests verify that Same on All shares only when the wallpaper ID matches, while Independent mode always keeps display-specific keys. This verifies the selection policy, not decoder count, layer presentation, frame synchronization or resource savings.
- The menu bar and main window use the same actual per-display playback summary. Mixed independent states are counted rather than collapsed to “Playing”; the transport button still reflects desired global playback state.
- No multi-display playback, hot-plug, per-display pause, same-video synchronization, Spaces, Mission Control, sleep/wake, scaling modes, actual catalogue download, video soundtrack, or AVFoundation playback of source candidates is verified in this milestone session.
- Memory-pressure policy decisions are unit-tested; actual warning/critical event delivery and memory release are not verified. See the policy description above.
- Shell DNS could not resolve `svs.gsfc.nasa.gov`; browser computer-use host also failed to initialize. Therefore the 10 source rows are not accepted as playable wallpapers.
