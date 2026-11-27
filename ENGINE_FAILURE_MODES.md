# Engine failure modes and recovery policy

| Failure | Detection | Response | Bound / invariant |
|---|---|---|---|
| Missing or unreadable media | import validation; startup file check; AVAsset/item failure | mark unavailable, keep metadata/assignment for user repair, apply fallback | do not delete valid metadata automatically |
| Unsupported codec/container | AVAsset load/playback error | show supported container/codec guidance; offer still fallback if poster exists | no external transcoder unless explicitly bundled/validated later |
| Corrupt/truncated media | metadata/poster generation or item failure | reject import or mark playback failed; retain diagnostics | no record before verified managed file |
| Disk full / permission error | copy, fsync, rename, SQLite error | abort, delete staging if possible, report actionable error | no partial library record |
| Crash mid-import | nonterminal import journal / staging entry | reconcile journal, verify hash and staged file, complete or clean safely | idempotent; never promote unverified bytes |
| Corrupt SQLite/catalog | SQLite open/integrity error | preserve original, copy to quarantine/recovery file, attempt last known-good backup, offer export/repair | never replace with empty library silently |
| Display disconnect | CoreGraphics callback / AppKit notification | detach its surface/player; preserve UUID assignment | one surface/session per connected display, no stale reference |
| Display returns with new CG ID | UUID mapping and topology snapshot | reconnect assignment by UUID; update runtime ID | enumeration order/name do not define identity |
| Player fails during prepare/play | item/player status and failure notification | pause, release observers/looper, static fallback, bounded retry | exponential backoff with cap and attempt budget; explicit user retry resets budget |
| Old async prepare finishes late | session generation mismatch | release result, ignore event | no stale media can replace current assignment |
| Sleep/wake | workspace power notifications | pause all outputs, then revalidate topology/media and reconcile after wake | repeated notifications safe |
| Fullscreen/coverage false positive | best-effort heuristic disagrees with user experience | allow policy disable; do not block correctness or assignment | coverage optimization never required for wallpaper playback |
| Surface lost/reordered | window lifecycle/topology reconciliation | rebuild one expected surface, reattach session output | idempotent no duplicate windows |
| Shutdown during work | task cancellation | cancel import/prepare tasks, finish/rollback journal, detach layer, remove KVO/tokens | bounded shutdown; committed records remain durable |
| Poster cache missing/corrupt | image decode/cache miss | regenerate from source asynchronously; use neutral placeholder until ready | preview decoder work is bounded |

## Runtime fallback ladder

1. Resume/recreate the current AVFoundation session once after transient failure.
2. Rebuild the surface/session from desired persisted state with capped backoff.
3. Display the cached poster as a still in the Studio-owned surface or let the existing macOS desktop picture remain unchanged; do not overwrite the user's native desktop picture without explicit consent.
4. Keep the app/menu controls responsive and report the failing display/media in local diagnostics.

The exact fallback that works behind icons is a runtime experiment; if the surface mechanism is not reliable for a given macOS context, do not represent a normal app window as equivalent to desktop wallpaper.

## Current prototype coverage

Implemented: reject unsupported extensions, ImageIO/AVAsset content probing, managed copy, SHA-256 comparison and post-copy verification, staged media/poster names that retain their file extensions, atomic file promotion before catalog insertion, cleanup of staging artifacts on startup, cleanup of final files if catalog persistence fails in-process, missing-file filtering at load, corrupt-catalog recovery copy, stored still-image fallback, player teardown, notification removal and media error reporting. These paths are covered only where identified in the tests/verification log; they are not all runtime-tested.

Not implemented: a transaction journal spanning power loss between final file promotion and catalog commit, routine rotating catalog backups, real static fallback on video failure at every display, bounded retries/backoff, a typed error-to-retry policy, display UUID persistence/assignments, thermal/battery policy, authoritative fullscreen detection, task cancellation for an in-progress import, and migration rollback if the upgraded catalog write itself fails. The current schema therefore still has a small orphan-file crash window.
