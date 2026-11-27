# Reference baselines

## Checkouts

| Project | Exact remote | Commit | License | Deployment target | Scheme |
|---|---|---|---|---|---|
| WallFlow | `https://github.com/ritulsingh/WallFlow.git` | `b0946f519e9b8143e223ba3a9dceeca454f206a8` | MIT, `ReferenceSources/WallFlow-upstream/LICENSE` | macOS 14.0 | `WallFlow` |
| LiveWall | `https://github.com/roshworldwide/livewall.git` | `75d5bd1cc3353077728cc5eec040c9e9e7bb0067` | MIT, `ReferenceSources/LiveWall-upstream/LICENSE` | macOS 13.0 | `LiveWall` |

Both checkouts were clean at inspection. WallFlow resolved Sparkle 2.10.0. LiveWall has no external package dependency in its project configuration. Neither project declares an XCTest target in the inspected project/scheme.

## Build record

The project continuation provided a verified prior result that both originals built successfully, including WallFlow package resolution for Sparkle 2.10.0. The prior logs/products are not present in this workspace snapshot, so exact historical invocation and output paths are unavailable.

I attempted to repeat LiveWall on this environment using Xcode 27.2 / SDK 27.2, Apple Silicon, Debug, macOS destination, ad-hoc signing disabled, and a workspace-local DerivedData path. Compilation reached Swift module emission, then failed because the sandbox denied `sandbox-exec`/Swift macro plugin execution (`SwiftUIMacros.StateMacro ... malformed response`). Simulator/CoreSimulator and user Library cache diagnostics were also denied. This is an environment failure, not evidence of a source compile error. Repeating WallFlow similarly fails earlier while SwiftPM resolves Sparkle because the tool cannot write under the user Library SwiftPM cache. Thus the project-provided successful build status is retained as user-verified; this turn did not reproduce it.

## Reproduction

From repository root on a machine with a normally writable Xcode/SwiftPM cache:

```sh
xcodebuild -project ReferenceSources/WallFlow-upstream/WallFlow.xcodeproj -scheme WallFlow -configuration Debug -destination 'platform=macOS' build
xcodebuild -project ReferenceSources/LiveWall-upstream/LiveWall.xcodeproj -scheme LiveWall -configuration Debug -destination 'platform=macOS' build
```

Launch the built `.app` product from Xcode's DerivedData `Build/Products/Debug` directory. Inspect the resolved product path with `xcodebuild -showBuildSettings ... | rg 'BUILT_PRODUCTS_DIR|FULL_PRODUCT_NAME'`. Compilation does not verify desktop layering, Spaces behavior, sleep/wake, display reconnect, import recovery, or long-run stability. Run on the actual Mac and document the observed macOS/device/display configuration.
