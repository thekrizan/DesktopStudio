# Display Management — Milestone 4 status

## Identity

`StudioDisplay` is rebuilt from the current `NSScreen.screens` list. It records the Core Graphics display UUID, vendor/model/serial, built-in flag, localized screen name, full and visible frame in logical points, backing scale and available refresh rate. Display array indices are never persisted.

The assignment key is the Core Graphics UUID string. A secondary fingerprint uses vendor/model/serial where a serial is exposed; otherwise it uses vendor/model/built-in/name. A fingerprint match is accepted only when unique among saved assignment candidates and unique among connected displays. Identical external monitors that report no distinct serial require a user to select/repair the mapping.

Positions/frames are descriptive geometry only; wallpaper assignment is display identity based. Negative coordinates and Retina scale are stored as doubles/scale metadata. Display arrangements are changed in macOS System Settings, not Studio.

## Assignment and persistence

- `sameOnAll`: `activeID` is applied to each connected display and display assignment records are reconciled.
- `independent`: each display uses its own saved wallpaper UUID, pause intent and scaling mode.
- A missing wallpaper row is preserved in the assignment document and shown as an unavailable assignment for repair.
- A disconnected display's assignment is retained. Outputs and players are released for the removed screen only.
- Reconnection attempts exact UUID and then a unique fingerprint. Ambiguous identity does not overwrite a neighbor's assignment. Applying a wallpaper, changing pause state, or changing scaling after a unique fingerprint match migrates the assignment to the current Core Graphics UUID and refreshes display metadata while retaining existing pause/scaling preferences where applicable.
- New display fallback is stored in `studio.newDisplayPolicy` and offers primary wallpaper, current wallpaper, ask, or leave unchanged. Current implementation applies this policy in independent assignment mode; same-on-all inherently assigns the shared wallpaper to all connected screens.

## UI

The Displays destination shows a geometry map, connected screen metadata, same/per-display mode, wallpaper picker, per-display play/pause in independent mode, next, and scaling controls. Settings exposes current screens, assignment mode and default new-display behavior. The menu-bar popover exposes a Displays submenu with per-screen wallpaper label and independent controls.

## Runtime boundary

The code uses public AppKit/Core Graphics APIs and `NSApplication.didChangeScreenParametersNotification`. No private WindowServer hooks, Finder injection, Accessibility or Screen Recording permission was added. This code has not yet been manually exercised against the actual internal/external pair. The feature does not claim the following are verified: independent simultaneous videos, hot-plug cleanup, restoration, duplicate-monitor fingerprint resolution, desktop window layering on both screens, Mission Control, Spaces, full-screen apps, sleep/wake or prolonged playback.

Same on All now selects one `PlaybackSession` per shared wallpaper and attaches each display's AVPlayerLayer to that player's output. Independent mode keys each session by both display and wallpaper, so replacing a wallpaper cannot reuse that display's prior AVQueuePlayer while the old output is being torn down; two displays with the same media still have independent sessions and transport state. Session-key identity has unit coverage. This is an implementation prototype; multiple AVPlayerLayer presentation, drift, unplug cleanup, and system-wide resource effects remain unverified on physical displays.

### Manual runtime checklist

1. Confirm `NSScreen.screens` in the running app matches the physical display arrangement and names.
2. Apply one validated video in Same on All; verify both desktop surfaces and Finder click behavior.
3. Choose Different Per Display and apply distinct validated videos; verify the built-in screen remains unchanged while changing the external screen and vice versa.
4. Pause one display, then global pause/resume; verify each intended state.
5. Disconnect/reconnect the external monitor; confirm only its output is destroyed/recreated and saved assignment returns.
6. Repeat with an identical-model external display without serial; ensure ambiguous identity is shown for re-selection.
7. Change arrangement/resolution, sleep/wake, lock/unlock, enter Mission Control/Spaces and full-screen, and leave active playback for at least an hour.
