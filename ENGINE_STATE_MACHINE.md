# Engine state machines

## Playback session

```mermaid
stateDiagram-v2
  [*] --> idle
  idle --> preparing: apply(valid assignment)
  preparing --> readyPaused: asset/item ready
  preparing --> failed: validation/player error
  readyPaused --> playing: desiredPlay && surfaceReady
  playing --> policyPaused: blocking policy reason
  readyPaused --> policyPaused: blocking policy reason
  policyPaused --> playing: all blocking reasons clear
  playing --> readyPaused: user pause
  readyPaused --> preparing: replace media
  playing --> preparing: replace media
  failed --> preparing: bounded retry / explicit retry
  failed --> idle: clear assignment
  preparing --> idle: cancel / assignment removed
  playing --> stopping: shutdown
  readyPaused --> stopping: shutdown
  policyPaused --> stopping: shutdown
  stopping --> idle: observers removed, player detached, looper released
```

Legal state transition ownership belongs to PlaybackSessionManager. Each asynchronous prepare has a monotonically increasing generation. A completion from an old generation is discarded and its resources released. `AVPlayerItem.status`, player time-control status, `AVPlayerLooper.status/error`, and item-failure notifications produce typed events. `playing` describes desired and actual rate separately; UI should show `buffering`/`failed` rather than infer solely from a Boolean.

## User intent vs policy

`UserPlaybackIntent = playing | paused`; `PolicyBlock = Set<reason>`. Effective desire is `intent == playing && blocks.isEmpty && assignmentExists`. Policy transitions never overwrite user intent. Removing one block does not resume if another remains.

## Application reconciliation

```mermaid
stateDiagram-v2
  [*] --> loadingStore
  loadingStore --> validatingLibrary
  validatingLibrary --> discoveringDisplays
  discoveringDisplays --> reconciling: desired snapshot available
  reconciling --> running: sessions/surfaces match desired state
  reconciling --> degraded: some assignment/media/surface failed
  degraded --> reconciling: topology or media event / bounded retry
  running --> reconciling: topology, assignment, policy or app command
  running --> shuttingDown: quit
  degraded --> shuttingDown: quit
  shuttingDown --> [*]: cancel tasks, detach outputs, close store
```

Reconciliation uses desired-state snapshot + current topology/session map. Applying it twice must produce the same surfaces/assignments and must not duplicate observers/windows. Main-window close is not shutdown; explicit Quit and system termination are.

## Import transaction

`selected -> validating -> reserved -> copying -> verifying -> posterReady -> fileCommitted -> databaseCommitted`. Any failure before fileCommitted removes staging. A failure after fileCommitted but before database commit leaves a journaled orphan that startup recovery can verify and either finish inserting or remove. Duplicate hash detection returns existing record or asks policy to create a distinct entry; it never silently overwrites media.

## Current implementation mapping

The current prototype persists `activeID` and `wantsPlayback` in `LibraryDocument` schema 1. It migrates the earlier JSON array format. `DesktopEngine.apply` persists the active item before installing a still/video; `pause` and `resume` persist playback intent. It currently has no explicit typed session-state enum, buffering state, retry scheduler, or desired-vs-actual state stream. The Mermaid machine above is the target contract, not a claim that all states are implemented.
