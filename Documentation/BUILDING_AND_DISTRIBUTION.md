# Building and distributing Studio

## Local Release app and DMG

Run `scripts/package-macos.sh` from any directory. It builds the `Studio` scheme in Release configuration for `arm64` and `x86_64`, verifies marketing version `0.1.0` / build `1`, checks the app and WidgetKit extension bundle identifiers, verifies the embedded extension and signature, creates the DMG, and inspects its mounted contents. It creates:

- `dist/Studio.app`
- `dist/Studio.dmg`

The DMG contains only `Studio.app` and an `/Applications` shortcut. The script uses a temporary DerivedData directory and removes it when packaging finishes. It does not package the source tree or the user's Application Support library.

When no signing identity is supplied, the script produces an ad-hoc signed local build. It is not Developer ID signed or notarized; Gatekeeper may require the user to open it through Finder's context menu. Ad-hoc signatures are for local use and do not establish public distribution trust.

## Developer ID signing and notarization

Install and configure a valid **Developer ID Application** certificate and provisioning profiles for both `com.studio.desktop` and `com.studio.desktop.widgets`, including the `group.com.studio.desktop` application group. The project uses automatic signing; Studio does not create or download certificates or profiles.

Store a `notarytool` credential profile in the login keychain using Apple's `xcrun notarytool store-credentials` flow. Then run:

```sh
STUDIO_SIGNING_IDENTITY="Developer ID Application: Example Name (TEAMID)" \
STUDIO_DEVELOPMENT_TEAM="TEAMID" \
STUDIO_NOTARY_PROFILE="studio-notary" \
scripts/package-macos.sh
```

The script will build with that identity, sign the DMG, submit it for notarization, wait for Apple's result, staple the ticket, and validate the stapled image. A missing identity or notary profile is never reported as notarized.

## Data location and runtime independence

Studio's wallpaper library continues to use `~/Library/Application Support/Studio/`. The app bundle contains its runtime resources and embedded WidgetKit extension. Runtime paths must be resolved from the bundle or Application Support, never from the source checkout or DerivedData.

The app is sandboxed. Import requires the user-selected file access granted by the native picker. Network and microphone entitlements remain those in the app target. The widget target keeps its own sandbox and app-group entitlement.

## Local verification

After packaging, inspect the bundle with:

```sh
codesign --verify --deep --strict --verbose=2 dist/Studio.app
codesign -dv --verbose=2 dist/Studio.app
plutil -p dist/Studio.app/Contents/Info.plist
hdiutil verify dist/Studio.dmg
```

Install by opening the DMG and dragging Studio to Applications. Open Studio from Applications; quitting Xcode is not required for the installed app to run.
