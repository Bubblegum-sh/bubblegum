#!/bin/sh
# Builds a release Bubblegum.app and packages it as a drag-to-Applications disk image (dmgbuild,
# layout in scripts/dmg_settings.py).
# Output: build/Bubblegum-<version>.dmg (+ build/Bubblegum.dmg, the stable name the README links to)
# and a .sha256 next to each.
#
# Optional environment (the release workflow sets these; locally they're all optional):
#   SIGN_IDENTITY   Developer ID Application identity (name or SHA-1). Signs the app and the DMG.
#                   Without it the app is signed ad-hoc and the DMG is left unsigned.
#   NOTARY_PROFILE  notarytool keychain profile (`xcrun notarytool store-credentials <name> …`).
#   NOTARY_KEY, NOTARY_KEY_ID, NOTARY_ISSUER
#                   …or an App Store Connect API key: path to the .p8, its Key ID, the Issuer ID.
#   NOTARY_KEYCHAIN Keychain that holds NOTARY_PROFILE, if not the default one.
#   With either set (and SIGN_IDENTITY), the app and then the DMG are notarized and each gets its
#   ticket stapled, so a copy of the app in /Applications passes Gatekeeper offline too.
#   SKIP_BUILD=1    Package the existing build/Bubblegum.app instead of rebuilding it.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [ "${SKIP_BUILD:-0}" != "1" ]; then
  scripts/build-app.sh release
fi

VERSION="$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' Sources/BubblegumCore/AppVersion.swift)"
APP="build/Bubblegum.app"
DMG="build/Bubblegum-$VERSION.dmg"
[ -d "$APP" ] || { echo "error: $APP not found" >&2; exit 1; }

# Signing and notarization. The notarytool auth flags go in the positional parameters (POSIX sh
# has no arrays), so paths with spaces survive.
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
SIGNED=false
[ -n "$SIGN_IDENTITY" ] && [ "$SIGN_IDENTITY" != "-" ] && SIGNED=true
set --
if [ -n "${NOTARY_PROFILE:-}" ]; then
  set -- --keychain-profile "$NOTARY_PROFILE"
  [ -n "${NOTARY_KEYCHAIN:-}" ] && set -- "$@" --keychain "$NOTARY_KEYCHAIN"
elif [ -n "${NOTARY_KEY:-}" ]; then
  set -- --key "$NOTARY_KEY" --key-id "${NOTARY_KEY_ID:?}" --issuer "${NOTARY_ISSUER:?}"
fi
if [ $# -gt 0 ] && [ "$SIGNED" != true ]; then
  echo "error: NOTARY_PROFILE / NOTARY_KEY is set but SIGN_IDENTITY isn't; notarization needs a Developer ID signature" >&2
  exit 1
fi
NOTARIZE=false
[ $# -gt 0 ] && NOTARIZE=true
[ "$SIGNED" = true ] && [ "$NOTARIZE" != true ] && \
  echo "note: no NOTARY_PROFILE / NOTARY_KEY, so the app and DMG are signed but not notarized" >&2

# On failure: xcrun notarytool log <submission-id> <same auth flags>
notarize() {
  file="$1"; shift
  xcrun notarytool submit "$file" "$@" --wait --timeout 30m
}

if [ "$NOTARIZE" = true ]; then
  ZIP="build/Bubblegum-$VERSION-notarize.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  notarize "$ZIP" "$@"
  rm -f "$ZIP"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
fi

# dmgbuild lives in a private venv under build/, so nothing is installed system-wide. Rebuilt when
# its Python is gone (e.g. after a Homebrew upgrade) or dmgbuild no longer imports.
VENV="build/.venv"
if ! "$VENV/bin/python" -c 'import dmgbuild' >/dev/null 2>&1; then
  rm -rf "$VENV"
  python3 -m venv "$VENV"
  "$VENV/bin/pip" install --quiet --disable-pip-version-check "dmgbuild>=1.6,<2"
fi

rm -f "$DMG" build/Bubblegum.dmg build/Bubblegum*.dmg.sha256
"$VENV/bin/dmgbuild" -s scripts/dmg_settings.py -D app="$APP" "Bubblegum $VERSION" "$DMG"

if [ "$SIGNED" = true ]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
  codesign --verify --strict --verbose=2 "$DMG"
  if [ "$NOTARIZE" = true ]; then
    notarize "$DMG" "$@"
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
  fi
fi

cp "$DMG" build/Bubblegum.dmg
(cd build && shasum -a 256 "Bubblegum-$VERSION.dmg" > "Bubblegum-$VERSION.dmg.sha256" && shasum -a 256 Bubblegum.dmg > Bubblegum.dmg.sha256)
echo "Built $ROOT/$DMG"
