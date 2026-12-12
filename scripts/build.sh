#!/bin/sh
# Release build signed with Developer ID → dist/Stub.app + dist/Stub.zip.
# Extra args go to xcodebuild, e.g. MARKETING_VERSION=1.2.0. Notarize + appcast: scripts/release.sh.
set -e
cd "$(dirname "$0")/.."
python3 scripts/check-i18n.py
xcodegen -q
xcodebuild -project Stub.xcodeproj -scheme Stub -configuration Release -derivedDataPath build -quiet \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO OTHER_CODE_SIGN_FLAGS=--timestamp "$@" build
lipo build/Build/Products/Release/Stub.app/Contents/MacOS/Stub -verify_arch arm64 x86_64
lipo build/Build/Products/Release/Stub.app/Contents/PlugIns/StubWidget.appex/Contents/MacOS/StubWidget -verify_arch arm64 x86_64
rm -rf dist && mkdir dist
cp -R build/Build/Products/Release/Stub.app dist/
# Sparkle's helpers ship ad-hoc signed; notarization needs them on Developer ID, signed inside-out.
sign() { codesign -f -s "Developer ID Application" -o runtime --timestamp "$@"; }
S=dist/Stub.app/Contents/Frameworks/Sparkle.framework
sign $S/Versions/B/XPCServices/Installer.xpc
sign --preserve-metadata=entitlements $S/Versions/B/XPCServices/Downloader.xpc
sign $S/Versions/B/Autoupdate $S/Versions/B/Updater.app $S
sign --preserve-metadata=entitlements dist/Stub.app
codesign --verify --deep --strict dist/Stub.app
if codesign -d --entitlements - dist/Stub.app 2>/dev/null | grep -q get-task-allow; then
  echo "dist/Stub.app has get-task-allow; notarization will reject it" >&2; exit 1
fi
ditto -c -k --keepParent dist/Stub.app dist/Stub.zip
echo "dist/Stub.app ready"
