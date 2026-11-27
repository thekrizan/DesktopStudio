# Engine benchmark plan and results

No comparative measurements have been collected. Do not claim Studio is faster, cooler, smoother, or more battery efficient than either reference.

## Protocol

Record Mac model/chip, RAM, macOS build, Xcode build, display models/resolutions/refresh rates/scaling, power source, Low Power Mode, ambient conditions, clip SHA-256/codec/profile/bitrate/resolution/fps/duration, player policy, and start/stop timestamps. Use identical media and one external display arrangement. Run each app in a fresh login session; disable unrelated startup apps; repeat runs at least five times. Preserve raw Instruments traces and Activity Monitor / `powermetrics` samples with permission and hardware constraints noted.

1. Idle baseline for 5 minutes with menu app open and no wallpaper.
2. Active playback for 20 minutes with the same 1080p H.264 CFR clip; repeat 4K H.265 and VFR fixtures separately.
3. Four-hour playback soak, sample resident memory every minute and inspect Instruments allocations/leaks.
4. Pause for 10 minutes and verify decoder/CPU/energy reductions.
5. Add/remove external display 10 times and measure time from topology callback to correct surface/frame.
6. Cold start and crash/relaunch recovery timing; do not inject destructive crashes into the user's library.
7. Generate 500/2,000 cached posters and measure throughput, peak memory and cancellation latency.
8. Scroll 2,000-item synthetic metadata library with pre-generated posters; no player per card. Measure frame hitches and memory.
9. Stop/clear playback and measure time/resource release; inspect lingering windows, players and observers.

For Studio, WallFlow and LiveWall use the same settings where comparable, record app versions/commit IDs and note feature differences. Do not infer a winner from one run.

## Results

| Run | App/commit | Device/macOS | Workload | CPU avg/peak | Memory start/peak/end | Energy metric | dropped/stalled frames | recovery/hotplug | Notes |
|---|---|---|---|---:|---:|---|---|---|---|
| — | Not run | — | — | — | — | — | — | — | Baseline pending actual-Mac runtime work |

## Budgets

Targets are intentionally unset until a reproducible reference baseline exists. Provisional acceptance is qualitative: stable playback, no sustained memory growth, responsive library scrolling, bounded import/thumbnail concurrency, timely cleanup after pause/stop, and no repeated retry churn. Numeric budgets will be set from actual hardware measurements.
