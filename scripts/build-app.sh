#!/bin/sh
# Builds "build/Bubblegum.app" with SwiftPM and signs it ad-hoc.
# Usage: scripts/build-app.sh [debug|release]   (default: release)
set -eu

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# SwiftUI's macros ship with Xcode, not the Command Line Tools.
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

ICONSET_SRC="Resources/Assets.xcassets/AppIcon.appiconset"
if [ ! -f "$ICONSET_SRC/icon_512x512@2x.png" ]; then
  swift scripts/make-icon.swift "$ICONSET_SRC"
fi

# Universal binary: build each architecture on its own scratch path and join them with lipo.
# One `swift build --arch arm64 --arch x86_64` isn't reliable across SwiftPM versions: under
# Swift 6.3 (Xcode 26) --show-bin-path names a folder without the binary, and newer SwiftPM
# leaves an arm64-only binary in Products/. The host architecture must build; the other one
# may fail (e.g. a toolchain without it), and then the app is host-only, with a warning.
HOST_ARCH="$(uname -m)"
SPARKLE=""
set --
for ARCH in arm64 x86_64; do
  SCRATCH=".build/arch-$ARCH"
  if swift build -c "$CONFIG" --arch "$ARCH" --scratch-path "$SCRATCH"; then
    ARCH_BIN="$(swift build -c "$CONFIG" --arch "$ARCH" --scratch-path "$SCRATCH" --show-bin-path)/Bubblegum"
    if [ ! -f "$ARCH_BIN" ] || [ "$(lipo -archs "$ARCH_BIN")" != "$ARCH" ]; then
      echo "error: expected a $ARCH binary at $ARCH_BIN" >&2
      exit 1
    fi
    set -- "$@" "$ARCH_BIN"
    # Sparkle (BUB-39) ships as a universal framework; SwiftPM copies it next to the binary.
    [ -n "$SPARKLE" ] || SPARKLE="$(dirname "$ARCH_BIN")/Sparkle.framework"
  elif [ "$ARCH" = "$HOST_ARCH" ]; then
    exit 1
  else
    echo "warning: the $ARCH build failed; Bubblegum.app will be $HOST_ARCH only" >&2
  fi
done

APP="build/Bubblegum.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/Bubblegum" "$@"

# Sparkle.framework goes in Contents/Frameworks (ditto keeps its symlinks), found through an rpath.
if [ ! -d "$SPARKLE" ]; then
  echo "error: Sparkle.framework not found at $SPARKLE" >&2
  exit 1
fi
mkdir -p "$APP/Contents/Frameworks"
ditto "$SPARKLE" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Bubblegum"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Version comes from Sources/BubblegumCore/AppVersion.swift (single source).
VERSION="$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/BubblegumCore/AppVersion.swift)"
BUILD="$(sed -n 's/.*static let build = "\(.*\)".*/\1/p' Sources/BubblegumCore/AppVersion.swift)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"

# Asset catalog (AppIcon + AccentColor, the brand pink used by system buttons).
if xcrun --find actool >/dev/null 2>&1; then
  xcrun actool Resources/Assets.xcassets --compile "$APP/Contents/Resources" \
    --platform macosx --minimum-deployment-target 14.0 \
    --app-icon AppIcon --accent-color AccentColor \
    --output-partial-info-plist "$(mktemp -d)/assets.plist" >/dev/null
else
  echo "warning: actool not found (install Xcode); AccentColor will fall back to the system accent" >&2
fi

# .icns from the asset set (also covers builds without actool)
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
cp "$ICONSET_SRC"/icon_*.png "$ICONSET/"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Hardened runtime with the microphone entitlement (dictation, BUB-34): a notarized build
# needs both, and without the entitlement the hardened runtime denies the microphone.
# SIGN_IDENTITY="Developer ID Application: …" signs for notarization; ad-hoc otherwise.
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
if [ "$SIGN_IDENTITY" = "-" ]; then
  TIMESTAMP="--timestamp=none"
else
  TIMESTAMP="--timestamp"
fi
sign() { codesign --force --sign "$SIGN_IDENTITY" $TIMESTAMP --options runtime "$@"; }

# Sparkle's helpers first, inside out, then the framework (Sparkle's documented order; no --deep).
FW="$APP/Contents/Frameworks/Sparkle.framework"
sign "$FW/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$FW/Versions/B/XPCServices/Downloader.xpc"
sign "$FW/Versions/B/Autoupdate"
sign "$FW/Versions/B/Updater.app"
sign "$FW"

ENTITLEMENTS=Resources/Bubblegum.entitlements
if [ "$SIGN_IDENTITY" = "-" ]; then
  # Ad-hoc signatures have no Team ID, so library validation would refuse Sparkle.framework.
  # Local builds only: a Developer ID build signs both with the same team and keeps validation on.
  ENTITLEMENTS="$(mktemp -d)/Bubblegum.entitlements"
  cp Resources/Bubblegum.entitlements "$ENTITLEMENTS"
  /usr/libexec/PlistBuddy -c "Add :com.apple.security.cs.disable-library-validation bool true" "$ENTITLEMENTS"
fi
sign --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $ROOT/$APP"
