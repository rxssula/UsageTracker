#!/usr/bin/env bash
# Builds the app and packages it for download:
#   dist/UsageTracker-<version>.zip
#   dist/UsageTracker-<version>.dmg   (app + /Applications symlink)
#   dist/SHA256SUMS                   (the two lines above, paths relative to dist/)
#
# Run scripts/build-app.sh (or this script) first; this script builds unless
# SKIP_BUILD=1 is set, in which case it repackages the existing
# build/UsageTracker.app (used by scripts/notarize.sh after stapling).
#
# Same environment variables as scripts/build-app.sh apply (VERSION, BUNDLE_ID,
# DEVELOPER_ID, ...). Uses only built-in macOS tools (ditto, hdiutil, shasum).

set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME=UsageTracker
APP_DIR="build/$APP_NAME.app"
VERSION="${VERSION:-$(tr -d '[:space:]' < VERSION)}"

if [ -z "$VERSION" ]; then
  echo "error: VERSION is empty" >&2
  exit 1
fi

ZIP="dist/$APP_NAME-$VERSION.zip"
DMG="dist/$APP_NAME-$VERSION.dmg"

if [ "${SKIP_BUILD:-0}" != "1" ]; then
  scripts/build-app.sh
fi

if [ ! -d "$APP_DIR" ]; then
  echo "error: $APP_DIR not found; run scripts/build-app.sh first" >&2
  exit 1
fi

mkdir -p dist
rm -f "$ZIP" "$DMG"

# Build products pick up a com.apple.provenance extended attribute from the
# toolchain. Left in place, ditto writes AppleDouble "._*" entries into the zip,
# and tools that extract them as ordinary files (unzip, many CI images) drop
# junk next to the bundle's contents, which breaks the code signature with
# "a sealed resource is missing or invalid".
#
# On current macOS, provenance comes back after it is removed, so the
# "xattr -cr" below is best effort only. What actually keeps the archives clean
# is "ditto --noextattr": do not drop that flag. The AppleDouble check after
# zipping is the backstop that catches it if either step regresses.
#
# Removing xattrs is also safe for a stapled build: the notarization ticket is a
# file inside the bundle (Contents/CodeResources), not an extended attribute, and
# re-packaging a stapled app does not invalidate it. scripts/notarize.sh
# re-validates the ticket after this script repackages.
echo "==> Stripping extended attributes from $APP_DIR (best effort; provenance returns)"
xattr -cr "$APP_DIR"

echo "==> Verifying signature after stripping"
codesign --verify --strict "$APP_DIR"

echo "==> Creating $ZIP"
ditto -c -k --keepParent --norsrc --noextattr "$APP_DIR" "$ZIP"

# The listing is captured first: under pipefail, "unzip -Z1 | grep -q" can let
# grep exit early, SIGPIPE unzip, and skip this guard entirely.
ZIP_ENTRIES="$(unzip -Z1 "$ZIP")"
if grep -q '/\._' <<<"$ZIP_ENTRIES"; then
  echo "error: $ZIP contains AppleDouble (._*) entries; extraction will break the signature" >&2
  exit 1
fi

echo "==> Creating $DMG"
STAGE="build/dmg-stage"
rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto --norsrc --noextattr "$APP_DIR" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create \
  -volname "$APP_NAME $VERSION" \
  -srcfolder "$STAGE" \
  -fs HFS+ \
  -format UDZO \
  -ov \
  "$DMG" >/dev/null
rm -rf "$STAGE"

# Relative paths, so "cd dist && shasum -a 256 -c SHA256SUMS" works for anyone
# who downloads the artifacts and this file into one folder.
echo "==> Writing dist/SHA256SUMS"
(
  cd dist
  shasum -a 256 "$(basename "$ZIP")" "$(basename "$DMG")" > SHA256SUMS
)

echo
echo "==> Artifacts"
for f in "$ZIP" "$DMG"; do
  printf '    %-40s %8s  %s\n' "$f" "$(du -h "$f" | cut -f1 | tr -d ' ')" "$(shasum -a 256 "$f" | cut -d' ' -f1)"
done
echo
echo "    SHA-256 (final digests):"
shasum -a 256 "$ZIP" "$DMG"
