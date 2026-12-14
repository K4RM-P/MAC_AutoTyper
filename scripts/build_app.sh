#!/bin/bash
# Builds "Human Typer.app" with SwiftPM (no Xcode needed) and signs it.
#   scripts/build_app.sh            build into ./build
#   scripts/build_app.sh --install  also copy to /Applications (quits a running copy first)
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE_ID="com.local.humantyper"
swift build -c release --product HumanTyper 2>&1 | grep -vE "search path" || true
BIN="$(swift build -c release --show-bin-path)/HumanTyper"
APP="build/Human Typer.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/HumanTyper"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Human Typer</string>
  <key>CFBundleDisplayName</key><string>Human Typer</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>HumanTyper</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# Sign with a stable identity so macOS keeps the Accessibility grant across rebuilds: an Apple Development
# certificate if there is one, otherwise the self-signed "Human Typer Local Signing" certificate in the login
# keychain (see README). Ad-hoc is the last resort: its identity changes every build, so the grant is lost.
IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -p codesigning | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "Human Typer Local Signing".*/\1/p' | head -1)"
fi
if [ -n "$IDENTITY" ]; then
  codesign --force --options runtime --sign "$IDENTITY" "$APP"; echo "Signed with: $IDENTITY"
else
  codesign --force --options runtime --sign - "$APP"
  echo "Signed ad-hoc. macOS will ask for Accessibility again after every rebuild; reset with:"
  echo "  tccutil reset Accessibility $BUNDLE_ID"
fi

if [ "${1:-}" = "--install" ]; then
  osascript -e 'tell application "Human Typer" to quit' >/dev/null 2>&1 || true
  sleep 1
  rm -rf "/Applications/Human Typer.app"
  cp -R "$APP" "/Applications/Human Typer.app"
  echo "Installed to /Applications/Human Typer.app"
fi
echo "Built $APP"
