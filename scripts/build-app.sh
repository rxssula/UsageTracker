#!/usr/bin/env bash
# Builds a release binary and wraps it in build/UsageTracker.app (menu bar only).
#
# Everything below is optional and read from the environment:
#   VERSION        marketing version (CFBundleShortVersionString). Defaults to
#                  the contents of the VERSION file at the repo root.
#   BUILD_NUMBER   CFBundleVersion. Defaults to the git commit count, or 1 when
#                  the repo has no commits yet.
#   BUNDLE_ID      CFBundleIdentifier. Defaults to com.rxssula.UsageTracker;
#                  override it only if you fork the app under your own identity.
#   COPYRIGHT      NSHumanReadableCopyright. Defaults to a placeholder.
#   DEVELOPER_ID   e.g. "Developer ID Application: Your Name (TEAMID)". When set
#                  the app is signed with the hardened runtime and a secure
#                  timestamp instead of an ad-hoc signature.
#   UNIVERSAL      set to 0 to skip the universal (arm64 + x86_64) build.
#
# No entitlements file is used, and none is needed. The hardened runtime only
# restricts things the app does not do: it loads no third-party plugins or JIT
# code (so no com.apple.security.cs.* exceptions), it is not sandboxed (so no
# com.apple.security.network.client / files.* entitlements), it talks to the
# network with URLSession only, and it reads the Keychain by running
# /usr/bin/security as a separate, Apple-signed process rather than through the
# Keychain API (so no keychain-access-groups entitlement). Add an entitlements
# file only if the app starts using AppleEvents, an embedded helper binary, or
# the Keychain API directly.

set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME=UsageTracker
APP_DIR="build/$APP_NAME.app"
ICON_SRC="Resources/AppIcon.icns"

VERSION="${VERSION:-$(tr -d '[:space:]' < VERSION)}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || true)}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUNDLE_ID="${BUNDLE_ID:-com.rxssula.UsageTracker}"
COPYRIGHT="${COPYRIGHT:-Copyright © 2026 rxssula. All rights reserved.}"

# Keep LSMinimumSystemVersion in sync with the platforms: [.macOS(.vNN)] entry
# in Package.swift.
MIN_MACOS="$(grep -oE 'macOS\(\.v[0-9]+' Package.swift | grep -oE '[0-9]+' | head -1 || true)"
MIN_MACOS="${MIN_MACOS:-14}.0"

if [ -z "$VERSION" ]; then
  echo "error: VERSION is empty" >&2
  exit 1
fi

UNIVERSAL="${UNIVERSAL:-1}"
BIN_DIR=""

if [ "$UNIVERSAL" != "0" ]; then
  echo "==> Building universal binary (arm64 + x86_64)"
  if swift build -c release --arch arm64 --arch x86_64; then
    BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
  else
    echo "!!! Universal build failed; falling back to an arm64-only build" >&2
    UNIVERSAL=0
  fi
fi

if [ "$UNIVERSAL" = "0" ]; then
  echo "==> Building arm64-only binary"
  swift build -c release
  BIN_DIR="$(swift build -c release --show-bin-path)"
fi

if [ ! -f "$ICON_SRC" ]; then
  echo "error: $ICON_SRC is missing; regenerate it with: swift scripts/make-icon.swift" >&2
  exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP_DIR/Contents/MacOS/$APP_NAME"
cp "$ICON_SRC" "$APP_DIR/Contents/Resources/AppIcon.icns"

PLIST="$APP_DIR/Contents/Info.plist"

# The plist is a static template filled in with plutil, so values come from the
# environment as plain argv and never pass through shell or XML interpolation.
# A copy-pasted copyright containing &, <, >, a backtick or a backslash is
# therefore stored verbatim instead of breaking the plist.
cat > "$PLIST" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>__CFBundleExecutable__</string>
	<key>CFBundleIconFile</key>
	<string>__CFBundleIconFile__</string>
	<key>CFBundleIdentifier</key>
	<string>__CFBundleIdentifier__</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>__CFBundleName__</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>__CFBundleShortVersionString__</string>
	<key>CFBundleVersion</key>
	<string>__CFBundleVersion__</string>
	<key>LSMinimumSystemVersion</key>
	<string>__LSMinimumSystemVersion__</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSHumanReadableCopyright</key>
	<string>__NSHumanReadableCopyright__</string>
</dict>
</plist>
PLIST

plutil -replace CFBundleExecutable -string "$APP_NAME" "$PLIST"
plutil -replace CFBundleIconFile -string "AppIcon" "$PLIST"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$PLIST"
plutil -replace CFBundleName -string "$APP_NAME" "$PLIST"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$PLIST"
plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$PLIST"
plutil -replace LSMinimumSystemVersion -string "$MIN_MACOS" "$PLIST"
plutil -replace NSHumanReadableCopyright -string "$COPYRIGHT" "$PLIST"
plutil -lint "$PLIST" >/dev/null

if [ -n "${DEVELOPER_ID:-}" ]; then
  echo "==> Signing with Developer ID (hardened runtime): $DEVELOPER_ID"
  codesign --force --timestamp --options runtime \
    --identifier "$BUNDLE_ID" --sign "$DEVELOPER_ID" "$APP_DIR"
else
  echo "==> Ad-hoc signing (no Developer ID set; see docs/RELEASING.md)"
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP_DIR"
fi

echo "==> Built $APP_DIR"
echo "    version    $VERSION ($BUILD_NUMBER)"
echo "    bundle id  $BUNDLE_ID"
echo "    min macOS  $MIN_MACOS"
echo "    arches     $(lipo -archs "$APP_DIR/Contents/MacOS/$APP_NAME")"
