#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/StudioPackage.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PROJECT="$ROOT/Studio.xcodeproj"
SCHEME="Studio"
CONFIGURATION="Release"
APP_NAME="Studio.app"
APP_ID="com.studio.desktop"
WIDGET_ID="com.studio.desktop.widgets"
VERSION="0.1.0"
BUILD_NUMBER="1"
IDENTITY="${STUDIO_SIGNING_IDENTITY:-}"
TEAM="${STUDIO_DEVELOPMENT_TEAM:-}"
NOTARY_PROFILE="${STUDIO_NOTARY_PROFILE:-}"
ARCHS="${STUDIO_ARCHS:-arm64 x86_64}"

if [[ -z "$IDENTITY" ]]; then
    IDENTITY="-"
    SIGN_STYLE="Manual"
    SIGNING_ALLOWED="NO"
    SIGNING_REQUIRED="NO"
    echo "No signing identity configured; building an ad-hoc signed local install."
    echo "This build is not Developer ID signed or notarized."
else
    if [[ -z "$TEAM" ]]; then
        echo "STUDIO_DEVELOPMENT_TEAM is required when STUDIO_SIGNING_IDENTITY is set." >&2
        exit 2
    fi
    SIGN_STYLE="Automatic"
    SIGNING_ALLOWED="YES"
    SIGNING_REQUIRED="YES"
    echo "Signing with configured identity: $IDENTITY"
fi

mkdir -p "$DIST"

BUILD_SETTINGS=(
    CODE_SIGN_STYLE="$SIGN_STYLE"
    CODE_SIGN_IDENTITY="$IDENTITY"
    CODE_SIGNING_ALLOWED="$SIGNING_ALLOWED"
    CODE_SIGNING_REQUIRED="$SIGNING_REQUIRED"
)
if [[ -n "$TEAM" ]]; then
    BUILD_SETTINGS+=("DEVELOPMENT_TEAM=$TEAM")
fi

xcodebuild -quiet \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination "generic/platform=macOS" \
    -derivedDataPath "$WORK/DerivedData" \
    ARCHS="$ARCHS" \
    ONLY_ACTIVE_ARCH=NO \
    "${BUILD_SETTINGS[@]}" \
    build

BUILT_APP="$WORK/DerivedData/Build/Products/$CONFIGURATION/$APP_NAME"
WIDGET="$BUILT_APP/Contents/PlugIns/StudioWidgets.appex"
[[ -d "$BUILT_APP" ]] || { echo "Release app was not produced: $BUILT_APP" >&2; exit 1; }
[[ -d "$WIDGET" ]] || { echo "Widget extension is missing from the app bundle." >&2; exit 1; }

if [[ "$IDENTITY" == "-" ]]; then
    # No provisioning profile is installed on this Mac. Sign the built code locally
    # while preserving the target entitlements; this is not Developer ID distribution.
    codesign --force --sign - --entitlements "$ROOT/Sources/Studio/Widgets/StudioWidgets.entitlements" "$WIDGET"
    codesign --force --sign - --entitlements "$ROOT/Sources/Studio/App/Studio.entitlements" "$BUILT_APP"
fi

APP_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$BUILT_APP/Contents/Info.plist")
WIDGET_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$WIDGET/Contents/Info.plist")
APP_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$BUILT_APP/Contents/Info.plist")
WIDGET_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$WIDGET/Contents/Info.plist")
APP_BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$BUILT_APP/Contents/Info.plist")
WIDGET_BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$WIDGET/Contents/Info.plist")
[[ "$APP_BUNDLE_ID" == "$APP_ID" ]] || { echo "Unexpected app bundle ID: $APP_BUNDLE_ID" >&2; exit 1; }
[[ "$WIDGET_BUNDLE_ID" == "$WIDGET_ID" ]] || { echo "Unexpected widget bundle ID: $WIDGET_BUNDLE_ID" >&2; exit 1; }
[[ "$APP_VERSION" == "$VERSION" && "$WIDGET_VERSION" == "$VERSION" ]] || { echo "Expected app and widget version $VERSION; got $APP_VERSION / $WIDGET_VERSION." >&2; exit 1; }
[[ "$APP_BUILD" == "$BUILD_NUMBER" && "$WIDGET_BUILD" == "$BUILD_NUMBER" ]] || { echo "Expected app and widget build $BUILD_NUMBER; got $APP_BUILD / $WIDGET_BUILD." >&2; exit 1; }

APP_EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$BUILT_APP/Contents/Info.plist")
WIDGET_EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$WIDGET/Contents/Info.plist")
for ARCH in arm64 x86_64; do
    lipo -verify_arch "$ARCH" "$BUILT_APP/Contents/MacOS/$APP_EXECUTABLE"
    lipo -verify_arch "$ARCH" "$WIDGET/Contents/MacOS/$WIDGET_EXECUTABLE"
done

if [[ "$IDENTITY" == "-" ]]; then
    # Xcode signs the app and extension separately, applying each target's entitlements.
    codesign --verify --deep --strict --verbose=2 "$BUILT_APP"
else
    codesign --verify --deep --strict --verbose=2 "$BUILT_APP"
fi

APP_ICON_STATE=$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$BUILT_APP/Contents/Info.plist" 2>/dev/null || echo "unset")
if [[ "$APP_ICON_STATE" == "true" ]]; then
    echo "LSUIElement is true; the app would launch as an agent, not a normal Dock app." >&2
    exit 1
fi

DITTO="$DIST/.Studio.app.new"
rm -rf "$DITTO"
ditto --rsrc --extattr "$BUILT_APP" "$DITTO"
codesign --verify --deep --strict --verbose=2 "$DITTO"

# Replace only the two package outputs owned by this script.
rm -rf "$DIST/$APP_NAME"
rm -f "$DIST/Studio.dmg"
mv "$DITTO" "$DIST/$APP_NAME"

DMG_ROOT="$WORK/dmg-root"
mkdir -p "$DMG_ROOT"
ditto --rsrc --extattr "$DIST/$APP_NAME" "$DMG_ROOT/$APP_NAME"
ln -s /Applications "$DMG_ROOT/Applications"

DMG="$DIST/Studio.dmg"
hdiutil create -volname "Studio" -srcfolder "$DMG_ROOT" -ov -format UDZO "$DMG"
hdiutil verify "$DMG"

MOUNT_POINT="$WORK/mounted-dmg"
mkdir -p "$MOUNT_POINT"
if ! hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT_POINT" "$DMG"; then
    echo "Could not mount the generated DMG; installation layout is unverified." >&2
    exit 1
fi
[[ -d "$MOUNT_POINT/$APP_NAME" ]] || { echo "Studio.app is missing from the mounted DMG." >&2; exit 1; }
[[ -L "$MOUNT_POINT/Applications" && "$(readlink "$MOUNT_POINT/Applications")" == "/Applications" ]] || { echo "DMG Applications shortcut is missing or invalid." >&2; exit 1; }
MOUNTED_APP="$MOUNT_POINT/$APP_NAME"
MOUNTED_WIDGET="$MOUNTED_APP/Contents/PlugIns/StudioWidgets.appex"
[[ -d "$MOUNTED_WIDGET" ]] || { echo "Widget extension is missing from the mounted DMG." >&2; exit 1; }
MOUNTED_APP_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$MOUNTED_APP/Contents/Info.plist")
MOUNTED_WIDGET_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$MOUNTED_WIDGET/Contents/Info.plist")
[[ "$MOUNTED_APP_ID" == "$APP_ID" && "$MOUNTED_WIDGET_ID" == "$WIDGET_ID" ]] || { echo "Unexpected bundle IDs in mounted DMG: $MOUNTED_APP_ID / $MOUNTED_WIDGET_ID" >&2; exit 1; }
codesign --verify --deep --strict "$MOUNTED_APP"
MOUNTED_APP_EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$MOUNTED_APP/Contents/Info.plist")
MOUNTED_WIDGET_EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$MOUNTED_WIDGET/Contents/Info.plist")
for ARCH in arm64 x86_64; do
    lipo -verify_arch "$ARCH" "$MOUNTED_APP/Contents/MacOS/$MOUNTED_APP_EXECUTABLE"
    lipo -verify_arch "$ARCH" "$MOUNTED_WIDGET/Contents/MacOS/$MOUNTED_WIDGET_EXECUTABLE"
done
hdiutil detach "$MOUNT_POINT"

if [[ -n "$NOTARY_PROFILE" && "$IDENTITY" != "-" ]]; then
    if [[ "$IDENTITY" != Developer\ ID\ Application:* ]]; then
        echo "Notarization requires a Developer ID Application identity." >&2
        exit 2
    fi
    codesign --force --sign "$IDENTITY" --timestamp --options runtime "$DMG"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
    echo "Notarization: accepted and stapled."
else
    echo "Notarization: not performed (Developer ID identity and notary profile required)."
fi

hdiutil verify "$DMG"

echo "Release app: $DIST/$APP_NAME"
echo "Installer image: $DMG"
echo "App bundle ID: $APP_BUNDLE_ID"
echo "Widget bundle ID: $WIDGET_BUNDLE_ID"
echo "Version: $VERSION ($BUILD_NUMBER)"
echo "Signing identity: $IDENTITY"
