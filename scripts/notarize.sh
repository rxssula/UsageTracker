#!/usr/bin/env bash
# Notarizes and staples the packaged artifacts. Requires a paid Apple Developer
# Program membership and a stored notarytool keychain profile; see
# docs/RELEASING.md for the one-time setup.
#
# Required environment:
#   DEVELOPER_ID    e.g. "Developer ID Application: Your Name (TEAMID)"
#   NOTARY_PROFILE  the name passed to: xcrun notarytool store-credentials
#
# Run scripts/package.sh first, then this script. Notarization covers two
# submissions, because Gatekeeper checks the app and the disk image separately:
#
#   1. submit the zip (which contains the app), wait, staple the app
#   2. repackage zip and dmg so both contain the stapled app
#   3. sign the dmg with the Developer ID, submit the dmg, wait, staple the dmg
#   4. validate both with stapler and spctl
#
# Nothing here uploads to a release -- that stays a manual step.

set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME=UsageTracker
APP_DIR="build/$APP_NAME.app"
VERSION="${VERSION:-$(tr -d '[:space:]' < VERSION)}"
ZIP="dist/$APP_NAME-$VERSION.zip"
DMG="dist/$APP_NAME-$VERSION.dmg"

if [ -z "${DEVELOPER_ID:-}" ]; then
  echo "error: DEVELOPER_ID is not set (e.g. \"Developer ID Application: Your Name (TEAMID)\")" >&2
  exit 1
fi
if [ -z "${NOTARY_PROFILE:-}" ]; then
  echo "error: NOTARY_PROFILE is not set (see: xcrun notarytool store-credentials --help)" >&2
  exit 1
fi
if [ ! -f "$ZIP" ] || [ ! -d "$APP_DIR" ]; then
  echo "error: $ZIP or $APP_DIR not found; run scripts/package.sh first" >&2
  exit 1
fi

# Refuse to notarize an ad-hoc signed build: it would be rejected, and the
# confusing failure downstream is worse than failing here.
if ! codesign -dvv "$APP_DIR" 2>&1 | grep -q "Authority=Developer ID Application"; then
  echo "error: $APP_DIR is not signed with a Developer ID certificate." >&2
  echo "       Re-run: DEVELOPER_ID=\"$DEVELOPER_ID\" scripts/package.sh" >&2
  exit 1
fi

echo "==> Submitting $ZIP for notarization (profile: $NOTARY_PROFILE)"
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait

echo "==> Stapling ticket to $APP_DIR"
xcrun stapler staple "$APP_DIR"

# Re-packaging after stapling is fine: the ticket is a file inside the bundle
# (Contents/CodeResources), not part of the code signature, so re-zipping the
# stapled app still ships it.
echo "==> Re-packaging so the distributed zip and dmg contain the stapled app"
SKIP_BUILD=1 scripts/package.sh

# The disk image has its own signature and its own ticket, so it has to be
# signed and submitted separately even though it contains a notarized app.
echo "==> Signing $DMG with the Developer ID"
codesign --force --timestamp --sign "$DEVELOPER_ID" "$DMG"

echo "==> Submitting $DMG for notarization (profile: $NOTARY_PROFILE)"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait

echo "==> Stapling ticket to $DMG"
xcrun stapler staple "$DMG"

echo "==> Validating: app"
codesign --verify --strict "$APP_DIR"
xcrun stapler validate "$APP_DIR"
spctl -a -t exec -vv "$APP_DIR"

echo "==> Validating: disk image"
xcrun stapler validate "$DMG"
spctl -a -t open --context context:primary-signature -vv "$DMG"

# Signing and stapling the dmg rewrote it after package.sh wrote SHA256SUMS, so
# the file carried over from that run is stale. Rewrite it against the final files.
echo "==> Refreshing dist/SHA256SUMS"
(
  cd dist
  shasum -a 256 "$(basename "$ZIP")" "$(basename "$DMG")" > SHA256SUMS
)

echo
echo "==> Notarized artifacts (final digests)"
shasum -a 256 "$ZIP" "$DMG"
echo
echo "Both files are now the notarized, stapled versions. Next: attach them and"
echo "dist/SHA256SUMS to a GitHub release (see docs/RELEASING.md)."
