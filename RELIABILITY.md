# Reliability status

## Implemented in the current slice

- Library files are copied into Application Support. File access scope begins before the readability check and is released after import.
- SHA-256 is streamed in 1 MiB chunks, checked for existing duplicates and verified again after copy.
- Video metadata and a poster are generated from the staged file. Staging names retain `.mov`/`.mp4`/`.jpg` final extensions so media readers can identify types.
- Media and poster are moved to managed final names before the record is inserted. A catalog write failure rolls back the in-process record and removes the new files.
- Startup deletes hidden `.importing` files. The earlier JSON array migrates to a schema-versioned document. Missing managed media is excluded from the in-memory library; corrupt catalog bytes are copied to a timestamped recovery file instead of silently overwritten.
- Active wallpaper ID and play intent are persisted immediately in the JSON document. Index replacement uses `Data.write(.atomic)`.
- The video surface uses AVQueuePlayer + AVPlayerLooper; teardown pauses players, removes notification/KVO observers and releases loopers/windows.
- The 15-entry catalogue stores source, creator, licence and attribution metadata separately from library records. Assets download only after an explicit per-item action, are restricted to Commons HTTPS URLs and image MIME types, capped at 120 MiB, and then pass through the existing managed import validation/hash path. Failed/cancelled temporary downloads are removed by the view task. Remote content is never represented as locally installed before import completes.
- Catalogue downloads compute and persist a local SHA-256 through managed import, but the manifest currently has no pinned source checksums and therefore does not compare bytes to an expected digest. Download progress is indeterminate rather than byte-counted.
- Library schema v3 decoding supplies defaults for newly added metadata. Collections are persisted with the wallpaper document.
- WidgetKit reads its shared favorite image and countdown from an App Group container and requests timeline refresh when values change. Xcode builds the extension, but signed app-group access and widget registration have not yet been confirmed at runtime.

A real built-in 3840×2160, 90-second system video was imported during an actual app run. A managed `.mov`, 90 KB JPEG poster and metadata catalog entry were written. CUA timed out after the file picker closed, so I did not verify the resulting card visually or apply the video to the desktop. This is a narrow import-path observation, not proof of crash safety or general media compatibility.

## Gaps

There is no durable import journal across power loss after final file promotion, SQLite transaction, routine rotating backup, robust playback retry/backoff, sleep/wake policy, display UUID assignment, bounded concurrent import queue, thermal/battery policy, or cancellation mechanism for managed copying. Catalogue download cancellation does not provide byte progress/resume. The current UI shows import errors, while the existing playback engine only exposes an error message. Widget extension App Group reads can fail in unsigned/local builds. The full matrix is in [ENGINE_FAILURE_MODES.md](ENGINE_FAILURE_MODES.md).

## Intended reliability contract

Persist user intent before reconciling runtime state. Use transactional storage for library metadata and file journal states for filesystem imports. Preserve corrupt stores for recovery rather than silently interpreting them as empty. Keep all transitions idempotent, retries bounded, callbacks/tokens owned and removed, and static fallback non-destructive to the user's macOS desktop picture. Validate through tests and actual-Mac manual cases before shipping.
