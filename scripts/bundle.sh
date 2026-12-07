#!/bin/sh
# Build Matu.app: a release build, wrapped in an app bundle with its
# Info.plist, then signed with a local self-signed certificate (no developer
# account needed).
#
#   scripts/bundle.sh                    # -> build/Matu.app, local certificate
#   MATU_SIGN=adhoc scripts/bundle.sh    # ad-hoc signature (release builds)
#
# By default it needs the certificate from scripts/make-signing-cert.sh (run
# once per Mac), so macOS keeps the app's permissions across rebuilds (see
# "sign" below). The release workflow, which has no such certificate, asks
# for an ad-hoc signature explicitly.
set -eu

cd "$(dirname "$0")/.."

APP=build/Matu.app
# Stable identifier: macOS keys permissions to it.
BUNDLE_ID=app.matu.Matu
VERSION=0.1.0-beta.1
# CFBundleVersion must be numbers and dots only, so a prerelease suffix such as
# "-beta.1" is dropped there; the version people see keeps it.
BUILD_NUMBER="${VERSION%%-*}"
SIGN="${MATU_SIGN:-local}"
case "$SIGN" in
local | adhoc) ;;
*)
  echo "error: MATU_SIGN must be \"local\" or \"adhoc\", not \"$SIGN\"" >&2
  exit 1
  ;;
esac

echo "==> release build"
swift build -c release --product Matu
BIN="$(swift build -c release --show-bin-path)/Matu"
[ -x "$BIN" ] || { echo "error: no executable at $BIN" >&2; exit 1; }
# The read-only MCP server for AI tools; Settings > AI tools (MCP) points at
# its copy inside the bundle.
swift build -c release --product matu-mcp
MCP="$(swift build -c release --show-bin-path)/matu-mcp"
[ -x "$MCP" ] || { echo "error: no executable at $MCP" >&2; exit 1; }

echo "==> bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Matu"
cp "$MCP" "$APP/Contents/MacOS/matu-mcp"
# Bundled fonts (Inter, IBM Plex Mono) and their SIL Open Font Licences,
# vendored in Resources/Fonts. Registered at launch; a missing
# file falls back to the system font with a logged warning.
rm -rf "$APP/Contents/Resources/Fonts"
cp -R Resources/Fonts "$APP/Contents/Resources/Fonts"
# Third-party licences: FluidAudio (Apache 2.0, linked into the binary) and the
# CC BY 4.0 notice for the voice models it downloads on request.
rm -rf "$APP/Contents/Resources/Licenses"
cp -R Resources/Licenses "$APP/Contents/Resources/Licenses"
# App icon: the Matu mark, ಮಾತು written as "ma". A menu-bar app has no Dock
# icon, so it shows in Finder, System Settings and the app switcher.
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat >"$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Matu</string>
  <key>CFBundleDisplayName</key><string>Matu</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>Matu</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <!-- Menu-bar app: no Dock icon. -->
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Matu records your microphone during meetings you choose to record. Audio stays on your Mac.</string>
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>Matu transcribes your recordings on this Mac. Audio is never sent anywhere.</string>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>Matu reads your calendar to name recordings after the meeting you're in, list who is attending, and pick a notes template. Events never leave your Mac.</string>
</dict>
</plist>
EOF
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> sign"
# macOS privacy controls (TCC) remember a permission against the designated
# requirement. An ad-hoc signature's requirement is the build's hash, so every
# rebuild lost its microphone and screen-audio permissions while System
# Settings still showed "Matu" switched on (2026-12-01). With this
# certificate the requirement is the identifier plus the certificate, stable
# across rebuilds and not claimable by another app. No ad-hoc fallback: a
# missing certificate stops the build rather than silently resetting
# permissions.
# MATU_SIGN=adhoc is the one exception, asked for by name: the release
# workflow's builds are ad-hoc signed until there is a Developer ID.
if [ "$SIGN" = adhoc ]; then
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
  codesign --verify --strict "$APP"
  echo "==> built $APP (ad-hoc signed)"
  exit 0
fi
IDENTITY="Matu Local Code Signing"
security find-identity -v -p codesigning | grep -q "\"$IDENTITY\"" || {
  echo "error: no valid \"$IDENTITY\" certificate; run scripts/make-signing-cert.sh once" >&2
  exit 1
}
codesign --force --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$APP"
codesign --verify --strict "$APP"

echo "==> built $APP"
