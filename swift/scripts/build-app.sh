#!/usr/bin/env bash
# Bundles the release UsageWidgetApp + UsageWidgetStatusline binaries into a
# real .app so LSUIElement, SMAppService (autostart), and Launch Services
# icon/menu-bar behavior all work correctly (none of that applies to a bare
# `swift run`/`swift build` binary).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SWIFT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
STAGING_DIR="$SWIFT_DIR/.build/staging"
APP_DIR="$STAGING_DIR/UsageWidget.app"
PLIST="$APP_DIR/Contents/Info.plist"
ICON_SOURCE="$SWIFT_DIR/Sources/UsageWidgetApp/Resources/AppIcon-glass.png"
ICONSET_DIR="$STAGING_DIR/UsageWidget.iconset"
APP_VERSION="${APP_VERSION:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

if [[ ! "$APP_VERSION" =~ ^[0-9]+([.][0-9]+){1,3}$ ]]; then
    echo "Invalid APP_VERSION: $APP_VERSION" >&2
    exit 2
fi
if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+([.][0-9]+)*$ ]]; then
    echo "Invalid BUILD_NUMBER: $BUILD_NUMBER" >&2
    exit 2
fi

if [[ ! -f "$ICON_SOURCE" ]]; then
    echo "Missing app icon: $ICON_SOURCE" >&2
    exit 2
fi

BUILD_ARGS=(-c release --package-path "$SWIFT_DIR")
if [[ "${SWIFT_DISABLE_SANDBOX:-0}" == "1" ]]; then
    BUILD_ARGS+=(--disable-sandbox)
fi
if [[ "${UNIVERSAL_BUILD:-0}" == "1" ]]; then
    # Build slices with SwiftPM's native builder, then combine them. Passing
    # both architectures to SwiftPM selects XCBuild, unavailable in CLT.
    swift build "${BUILD_ARGS[@]}" --arch arm64
    ARM64_DIR="$(swift build "${BUILD_ARGS[@]}" --arch arm64 --show-bin-path)"
    swift build "${BUILD_ARGS[@]}" --arch x86_64
    X86_DIR="$(swift build "${BUILD_ARGS[@]}" --arch x86_64 --show-bin-path)"
    BUILD_DIR="$SWIFT_DIR/.build/universal-release"
    mkdir -p "$BUILD_DIR"
    for executable in UsageWidgetApp UsageWidgetStatusline; do
        lipo -create "$ARM64_DIR/$executable" "$X86_DIR/$executable" -output "$BUILD_DIR/$executable"
        lipo "$BUILD_DIR/$executable" -verify_arch arm64 x86_64
    done
    RESOURCE_DIR="$ARM64_DIR"
else
    swift build "${BUILD_ARGS[@]}"
    BUILD_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
    RESOURCE_DIR="$BUILD_DIR"
fi

mkdir -p "$STAGING_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BUILD_DIR/UsageWidgetApp" "$APP_DIR/Contents/MacOS/UsageWidget"
cp "$BUILD_DIR/UsageWidgetStatusline" "$APP_DIR/Contents/Resources/UsageWidgetStatusline"
cp "$SWIFT_DIR/Sources/UsageWidgetApp/Resources/Info.plist" "$PLIST"

rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"
make_icon() {
    local size="$1"
    local filename="$2"
    sips -s format png -z "$size" "$size" "$ICON_SOURCE" --out "$ICONSET_DIR/$filename" >/dev/null
}
make_icon 16 icon_16x16.png
make_icon 32 icon_16x16@2x.png
make_icon 32 icon_32x32.png
make_icon 64 icon_32x32@2x.png
make_icon 128 icon_128x128.png
make_icon 256 icon_128x128@2x.png
make_icon 256 icon_256x256.png
make_icon 512 icon_256x256@2x.png
make_icon 512 icon_512x512.png
make_icon 1024 icon_512x512@2x.png
iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"

while IFS= read -r -d '' bundle; do
    ditto "$bundle" "$APP_DIR/Contents/Resources/$(basename "$bundle")"
done < <(find "$RESOURCE_DIR" -maxdepth 1 -type d -name '*.bundle' -print0)

SIGN_ARGS=(--force --options runtime --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    SIGN_ARGS+=(--timestamp=none)
else
    SIGN_ARGS+=(--timestamp)
fi

codesign "${SIGN_ARGS[@]}" "$APP_DIR/Contents/Resources/UsageWidgetStatusline"
codesign "${SIGN_ARGS[@]}" "$APP_DIR"
plutil -lint "$PLIST"
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "Built $APP_DIR"
