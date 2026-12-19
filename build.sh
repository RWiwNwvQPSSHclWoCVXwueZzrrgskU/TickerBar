#!/bin/bash
# Compiles TickerBar.swift into "Ticker Bar.app" in this folder.
set -e
cd "$(dirname "$0")"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Apple's command line tools are missing. Run this, let it finish, then try again:"
  echo "  xcode-select --install"
  exit 1
fi


# App icon: put AppIcon.png (a square picture, ideally 1024 x 1024) or AppIcon.icns next to this script.
# A .png is turned into the .icns macOS needs. Without either, the app gets the plain default icon.
make_icon() {   # make_icon <Resources folder>  -> prints "yes" if an icon was added
  local res="$1"
  if [ -f AppIcon.icns ]; then cp AppIcon.icns "$res/AppIcon.icns"; echo yes; return; fi
  [ -f AppIcon.png ] || return 0
  local set; set="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$set"
  for s in 16 32 128 256 512; do
    sips -z $s $s AppIcon.png --out "$set/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) AppIcon.png --out "$set/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$set" -o "$res/AppIcon.icns" && echo yes
}

APP="Ticker Bar.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
echo "Compiling..."
xcrun swiftc -O -swift-version 5 -parse-as-library \
  -target "$(uname -m)-apple-macos13.0" \
  TickerBar.swift -o "$APP/Contents/MacOS/TickerBar.new"
mv -f "$APP/Contents/MacOS/TickerBar.new" "$APP/Contents/MacOS/TickerBar"

ICON_KEY=""
if [ "$(make_icon "$APP/Contents/Resources")" = "yes" ]; then
  echo "Adding app icon..."
  ICON_KEY="<key>CFBundleIconFile</key><string>AppIcon</string>"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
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
  <key>NSHighResolutionCapable</key><true/>
  $ICON_KEY
</dict></plist>
PLIST

touch "$APP"      # so Finder and the Dock show the new icon
echo "Done. Open it with:  open \"$APP\""
