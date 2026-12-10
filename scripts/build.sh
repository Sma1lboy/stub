#!/bin/sh
# Release build signed with Developer ID → dist/Stub.app + dist/Stub.zip.
# Notarize afterwards: xcrun notarytool submit dist/Stub.zip --keychain-profile <profile> --wait && xcrun stapler staple dist/Stub.app
set -e
cd "$(dirname "$0")/.."
python3 scripts/check-i18n.py
xcodegen -q
xcodebuild -project Stub.xcodeproj -scheme Stub -configuration Release -derivedDataPath build -quiet \
  OTHER_CODE_SIGN_FLAGS=--timestamp build
rm -rf dist && mkdir dist
cp -R build/Build/Products/Release/Stub.app dist/
codesign --verify --deep --strict dist/Stub.app
ditto -c -k --keepParent dist/Stub.app dist/Stub.zip
echo "dist/Stub.app ready"
