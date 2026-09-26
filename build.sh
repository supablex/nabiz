#!/bin/zsh
# Kullanım: ./build.sh          -> dist/Nabiz.app
#           ./build.sh install  -> ayrıca /Applications içine kopyalar ve açar
set -e
cd "$(dirname "$0")"
APP="dist/Nabiz.app"
rm -rf dist build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build
# Klasörde doğrudan derlerken "input file modified during build" hatası çıkıyor; kopyadan derle.
cp Sources/*.swift build/
# SwiftUI'nin @State makrosu yalnızca Xcode'daki eklentiyle derleniyor (Command Line Tools'ta yok).
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
PLUGINS="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"
xcrun swiftc -O -target arm64-apple-macosx14.0 -plugin-path "$PLUGINS" build/*.swift -o "$APP/Contents/MacOS/Nabiz" \
	-framework Cocoa -framework SwiftUI -framework Charts -framework Carbon -framework IOKit -framework ServiceManagement
cp Info.plist "$APP/Contents/Info.plist"
[[ -f AppIcon.icns ]] || swift Icon.swift
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null
if [[ "$1" == "install" ]]; then
	osascript -e 'tell application id "com.gurayyilmaz.nabiz" to quit' 2>/dev/null || true
	sleep 1
	rm -rf /Applications/Nabiz.app
	cp -R "$APP" /Applications/
	open /Applications/Nabiz.app
	echo "Yüklendi: /Applications/Nabiz.app"
fi
echo "Hazır: $APP"
