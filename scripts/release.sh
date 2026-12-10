#!/bin/sh
# Build → notarize → staple → appcast, for one GitHub Release. Usage: scripts/release.sh <version> <build-number>
# Out: dist/release/Stub-<version>.zip + dist/release/appcast.xml (Info.plist's SUFeedURL reads it from releases/latest).
# Notary auth: ASC_KEY_PATH + ASC_KEY_ID + ASC_ISSUER_ID (CI), else keychain profile $NOTARY_PROFILE (default stub-notary).
# EdDSA key: SPARKLE_ED_KEY (CI), else keychain account stub-sparkle. SKIP_NOTARIZE=1 for a local dry run.
set -e
cd "$(dirname "$0")/.."
V=${1:?version, e.g. 1.2.0}
N=${2:?build number; Sparkle compares it, so it must grow every release}
./scripts/build.sh MARKETING_VERSION="$V" CURRENT_PROJECT_VERSION="$N"

if [ -z "$SKIP_NOTARIZE" ]; then
  if [ -n "$ASC_KEY_ID" ]; then
    xcrun notarytool submit dist/Stub.zip --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait
  else
    xcrun notarytool submit dist/Stub.zip --keychain-profile "${NOTARY_PROFILE:-stub-notary}" --wait
  fi
  xcrun stapler staple dist/Stub.app # fails unless the submission was accepted
fi

mkdir dist/release
ditto -c -k --keepParent dist/Stub.app "dist/release/Stub-$V.zip"
bin=build/SourcePackages/artifacts/sparkle/Sparkle/bin
url="https://github.com/Sma1lboy/stub/releases/download/v$V/"
# ponytail: the appcast only lists this release (no deltas, no history); Sparkle only needs the newest.
if [ -n "$SPARKLE_ED_KEY" ]; then
  printf %s "$SPARKLE_ED_KEY" | "$bin/generate_appcast" --ed-key-file - --download-url-prefix "$url" dist/release
else
  "$bin/generate_appcast" --account stub-sparkle --download-url-prefix "$url" dist/release
fi
echo "dist/release ready: $(ls dist/release | tr '\n' ' ')"
