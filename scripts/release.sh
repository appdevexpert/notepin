#!/bin/zsh
# Build, sign, notarize and publish a NotePin for Mac release.
#
#   scripts/release.sh 1.0.1 2 "What changed, one line"      # full release
#   scripts/release.sh 1.0.1 2 "..." --dry-run               # everything except notarize + deploy
#
# One-time setup (needs your Apple ID or an App Store Connect API key):
#   xcrun notarytool store-credentials notepin
# The Sparkle signing key lives in the login keychain under account "notepin".
set -euo pipefail

VERSION=${1:?version, e.g. 1.0.1}
BUILD=${2:?build number, must increase every release}
NOTES=${3:?one-line release note}
DRY=${4:-}

ROOT=${0:A:h:h}
APPLE=$ROOT/apple
DIST=$ROOT/dist
WEB=$ROOT/web
IDENTITY="Developer ID Application: Appeneure Technologies Private limited (34MJDM3T45)"
SITE=https://www.notepin.dev
PROFILE=notepin
REPO=appdevexpert/notepin   # update archives are GitHub Release assets
SPARKLE=$APPLE/build/SourcePackages/artifacts/sparkle/Sparkle/bin
APP=$APPLE/build/Build/Products/Release/NotePin.app
mkdir -p $DIST
gh auth status >/dev/null 2>&1 || { echo "gh is not signed in (gh auth login)"; exit 1; }
[[ -f $APPLE/Config/Official.xcconfig ]] || { echo "missing apple/Config/Official.xcconfig (see Official.xcconfig.example)"; exit 1; }

echo "== build $VERSION ($BUILD)"
cd $APPLE
xcodegen generate >/dev/null
xcodebuild -project NotePin.xcodeproj -scheme NotePinBar -configuration Release \
  -derivedDataPath build -destination 'platform=macOS' \
  MARKETING_VERSION=$VERSION CURRENT_PROJECT_VERSION=$BUILD build | grep -E "error:|BUILD (SUCCEEDED|FAILED)" | sort -u
codesign --verify --deep --strict $APP
if codesign -d --entitlements - $APP 2>/dev/null | grep -q get-task-allow; then
  echo "app has get-task-allow; notarization would reject it"; exit 1
fi
[[ $(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" $APP/Contents/Info.plist) == $VERSION ]] || { echo "version mismatch"; exit 1; }
for k in SUFeedURL SUPublicEDKey NPPolarOrganization NPPostHogKey; do
  [[ -n $(/usr/libexec/PlistBuddy -c "Print $k" $APP/Contents/Info.plist 2>/dev/null) ]] || { echo "$k is empty: check Official.xcconfig"; exit 1; }
done
[[ $(/usr/libexec/PlistBuddy -c "Print NPLicenseRequired" $APP/Contents/Info.plist) == YES ]] || { echo "license check is off in this build"; exit 1; }

echo "== dmg"
DMG=$DIST/NotePin-$VERSION.dmg
rm -f $DMG
create-dmg --volname "NotePin" --window-size 540 360 --icon-size 112 \
  --icon "NotePin.app" 140 170 --app-drop-link 400 170 --hide-extension "NotePin.app" \
  --codesign "$IDENTITY" $DMG $APP >/dev/null

if [[ $DRY != --dry-run ]]; then
  echo "== notarize (a few minutes)"
  xcrun notarytool submit $DMG --keychain-profile $PROFILE --wait
  xcrun stapler staple $DMG
  xcrun stapler staple $APP
  spctl -a -t open --context context:primary-signature -v $DMG
fi

echo "== update archive"
ZIP=$DIST/NotePin-$VERSION.zip
ZIP_URL=https://github.com/$REPO/releases/download/v$VERSION/NotePin-$VERSION.zip
rm -f $ZIP
ditto -c -k --sequesterRsrc --keepParent $APP $ZIP
SIG=$($SPARKLE/sign_update --account notepin $ZIP)

echo "== appcast"
python3 - $WEB/appcast.xml "$VERSION" "$BUILD" "$NOTES" "$ZIP_URL" "$SIG" <<'EOF'
import sys, html, email.utils
path, version, build, notes, url, sig = sys.argv[1:]
xml = open(path).read()
if f"<sparkle:version>{build}</sparkle:version>" in xml:
    sys.exit(f"build {build} is already in the appcast")
item = f"""    <item>
      <title>Version {html.escape(version)}</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description><![CDATA[<p>{html.escape(notes)}</p>]]></description>
      <enclosure url="{url}" {sig} type="application/octet-stream"/>
    </item>
"""
marker = "    <!-- Sparkle items go here, newest first. -->\n"
xml = xml.replace(marker, marker + item, 1) if marker in xml else xml.replace("  </channel>", item + "  </channel>", 1)
open(path, "w").write(xml)
EOF
xmllint --noout $WEB/appcast.xml

cp $DMG $DIST/NotePin.dmg
if [[ $DRY == --dry-run ]]; then
  echo "== dry run done: $DMG (not notarized), appcast updated locally, nothing deployed"
  echo "   undo the local appcast entry with: git checkout web/appcast.xml"
  exit 0
fi

echo "== GitHub release v$VERSION"
gh release create v$VERSION $ZIP --repo $REPO --title "NotePin $VERSION" --notes "$NOTES"
curl -sfIL $ZIP_URL | grep -q "^HTTP/2 200" || { echo "update archive not downloadable at $ZIP_URL"; exit 1; }

echo "== deploy site + appcast"
cd $WEB && vercel deploy --prod --yes >/dev/null
curl -sf $SITE/appcast.xml | grep -q "<sparkle:version>$BUILD</sparkle:version>" && echo "appcast live"
echo "update archive: $ZIP_URL"
echo "   commit and push web/appcast.xml so the repo matches the live feed."
echo "== done. Upload $DMG to the Polar product (Benefits > File downloads) so buyers get it."
