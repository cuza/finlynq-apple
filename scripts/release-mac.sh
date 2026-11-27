#!/bin/zsh
# Builds a Developer ID signed, notarized Finlynq.app and a Finlynq.dmg in build/release.
# Needs a "Developer ID Application" certificate and a notarytool keychain profile, created once with:
#   xcrun notarytool store-credentials finlynq-notary --key <AuthKey.p8> --key-id <id> --issuer <issuer id>
# NOTARY_PROFILE picks another profile name. SKIP_NOTARIZE=1 only builds and signs.
set -euo pipefail
cd "$(dirname "$0")/.."

PROFILE=${NOTARY_PROFILE:-finlynq-notary}
OUT=build/release
APP=$OUT/Finlynq.app
DMG=$OUT/Finlynq.dmg
IDENTITY="Developer ID Application"
TEAM=$( [ -f Config/Local.xcconfig ] && sed -n 's/^ *DEVELOPMENT_TEAM *= *\([A-Z0-9]*\).*/\1/p' Config/Local.xcconfig | head -n 1 || true)
[ -n "$TEAM" ] || { echo "Set DEVELOPMENT_TEAM in Config/Local.xcconfig"; exit 1; }

rm -rf $OUT && mkdir -p $OUT
xcodegen generate --quiet
xcodebuild archive -project Finlynq.xcodeproj -scheme Finlynq -configuration Release \
  -destination 'generic/platform=macOS' -archivePath $OUT/Finlynq.xcarchive -quiet \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM=$TEAM PROVISIONING_PROFILE_SPECIFIER= \
  ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS=--timestamp
ditto $OUT/Finlynq.xcarchive/Products/Applications/Finlynq.app $APP
codesign --verify --strict --deep $APP

notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$2"
}

if [ -z "${SKIP_NOTARIZE:-}" ]; then
  ditto -c -k --keepParent $APP $OUT/Finlynq.zip
  notarize $OUT/Finlynq.zip $APP
  rm $OUT/Finlynq.zip
fi

# The DMG holds the stapled app and a link to /Applications to drag it onto.
mkdir $OUT/dmg && ditto $APP $OUT/dmg/Finlynq.app && ln -s /Applications $OUT/dmg/Applications
hdiutil create -volname Finlynq -srcfolder $OUT/dmg -format UDZO -ov $DMG -quiet
rm -rf $OUT/dmg
codesign --sign "$IDENTITY" --timestamp $DMG
[ -n "${SKIP_NOTARIZE:-}" ] || { notarize $DMG $DMG; spctl --assess --type open --context context:primary-signature -v $DMG; }
spctl --assess --type execute -v $APP || true
echo "Built $APP and $DMG"
