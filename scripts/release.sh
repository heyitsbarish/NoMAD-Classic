#!/bin/bash
# Build, sign, notarize and zip a universal NoMAD.app from the current checkout.
#
# One-time setup: xcrun notarytool store-credentials nomad-notary --team-id <TEAM>
# Overrides: TEAM_ID, NOTARY_PROFILE. Pass --skip-notarize for a local test build.
set -euo pipefail

cd "$(dirname "$0")/.."
TEAM_ID="${TEAM_ID:-NCBVVZDQ45}"
NOTARY_PROFILE="${NOTARY_PROFILE:-nomad-notary}"
OUT="$PWD/build"
APP="$OUT/NoMAD.app"

mkdir -p "$OUT"
rm -rf "$APP" "$OUT/DerivedData"

# The scheme writes the commit count into Info.plist and resets it afterwards,
# but not if the build fails.
trap '/usr/libexec/PlistBuddy -c "Set :CFBundleVersion DEVELOPMENT" NoMAD/Info.plist' EXIT

echo "Building..."
if ! xcodebuild -project NoMAD.xcodeproj -scheme NoMAD -configuration Release \
    -derivedDataPath "$OUT/DerivedData" -destination 'generic/platform=macOS' \
    ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build > "$OUT/build.log" 2>&1; then
    grep 'error:' "$OUT/build.log" || tail -20 "$OUT/build.log"
    exit 1
fi
ditto "$OUT/DerivedData/Build/Products/Release/NoMAD.app" "$APP"

echo "Signing..."
codesign --force --options runtime --timestamp \
    --entitlements NoMAD/NoMAD.entitlements \
    --sign "Developer ID Application: Barish Madanoglu ($TEAM_ID)" "$APP"
codesign --verify --strict --deep "$APP"

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
ZIP="$OUT/NoMAD-Classic-$VERSION-universal.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

if [[ "${1:-}" != "--skip-notarize" ]]; then
    echo "Notarizing..."
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    # fails if notarization was rejected
    xcrun stapler staple "$APP"
    spctl --assess --type execute --verbose "$APP"
    rm "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
fi

lipo -archs "$APP/Contents/MacOS/NoMAD"
shasum -a 256 "$ZIP"
