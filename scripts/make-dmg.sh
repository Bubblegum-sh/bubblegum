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
#   With either set (and SIGN_IDENTITY), the DMG is notarized and the ticket stapled.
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

# dmgbuild lives in a private venv under build/, so nothing is installed system-wide.
VENV="build/.venv"
if [ ! -x "$VENV/bin/dmgbuild" ]; then
  python3 -m venv "$VENV"
  "$VENV/bin/pip" install --quiet --disable-pip-version-check "dmgbuild>=1.6,<2"
fi

rm -f "$DMG" build/Bubblegum.dmg build/Bubblegum*.dmg.sha256
"$VENV/bin/dmgbuild" -s scripts/dmg_settings.py -D app="$APP" "Bubblegum" "$DMG"

SIGN_IDENTITY="${SIGN_IDENTITY:-}"
if [ -n "$SIGN_IDENTITY" ] && [ "$SIGN_IDENTITY" != "-" ]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
  codesign --verify --strict --verbose=2 "$DMG"

  NOTARY_AUTH=""
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    NOTARY_AUTH="--keychain-profile $NOTARY_PROFILE${NOTARY_KEYCHAIN:+ --keychain $NOTARY_KEYCHAIN}"
  elif [ -n "${NOTARY_KEY:-}" ]; then
    NOTARY_AUTH="--key $NOTARY_KEY --key-id ${NOTARY_KEY_ID:?} --issuer ${NOTARY_ISSUER:?}"
  fi
  if [ -n "$NOTARY_AUTH" ]; then
    # On failure: xcrun notarytool log <submission-id> <same auth flags>
    # shellcheck disable=SC2086
    xcrun notarytool submit "$DMG" $NOTARY_AUTH --wait --timeout 30m
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
  else
    echo "note: no NOTARY_PROFILE / NOTARY_KEY, so the DMG is signed but not notarized" >&2
  fi
fi

cp "$DMG" build/Bubblegum.dmg
(cd build && shasum -a 256 "Bubblegum-$VERSION.dmg" > "Bubblegum-$VERSION.dmg.sha256" && shasum -a 256 Bubblegum.dmg > Bubblegum.dmg.sha256)
echo "Built $ROOT/$DMG"
