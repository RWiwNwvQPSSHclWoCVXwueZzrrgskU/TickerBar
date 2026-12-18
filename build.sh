#!/bin/bash
# Compiles TickerBar.swift into "Ticker Bar.app" in this folder.
set -e
cd "$(dirname "$0")"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Apple's command line tools are missing. Run this, let it finish, then try again:"
  echo "  xcode-select --install"
  exit 1
fi

APP="Ticker Bar.app"
mkdir -p "$APP/Contents/MacOS"
echo "Compiling..."
xcrun swiftc -O -swift-version 5 -parse-as-library \
  -target "$(uname -m)-apple-macos13.0" \
  TickerBar.swift -o "$APP/Contents/MacOS/TickerBar.new"
mv -f "$APP/Contents/MacOS/TickerBar.new" "$APP/Contents/MacOS/TickerBar"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Ticker Bar</string>
  <key>CFBundleIdentifier</key><string>local.tickerbar</string>
  <key>CFBundleExecutable</key><string>TickerBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.3</string>
  <key>CFBundleVersion</key><string>4</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

echo "Done. Open it with:  open \"$APP\""
