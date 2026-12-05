#!/bin/bash
# Archive -> upload to App Store Connect -> texts -> screenshots -> attach build -> submit for review.
set -euo pipefail
cd "$(dirname "$0")/.."
# dotfiles travel without the dot in the zip
if [ -f gitignore.txt ]; then mv -f gitignore.txt .gitignore; fi
if [ -f zenodo.json ]; then mv -f zenodo.json .zenodo.json; fi
VERSION=$(/usr/bin/awk -F' = ' '/MARKETING_VERSION/{gsub(/;/,"",$2); print $2; exit}' Agogik.xcodeproj/project.pbxproj)
BUILD=$(/usr/bin/awk -F' = ' '/CURRENT_PROJECT_VERSION/{gsub(/;/,"",$2); print $2; exit}' Agogik.xcodeproj/project.pbxproj)
echo "Agogik $VERSION ($BUILD)"
# App Store Connect API key (App Manager): asks once and keeps it in the login keychain
node tools/asc.mjs key >/dev/null 2>&1 || bash tools/asc-key.sh
set +e; node tools/asc.mjs check >/dev/null; RC=$?; set -e
if [ "$RC" = 3 ]; then
  echo "App Store Connect > App Information > Content Rights: answer it once (the app uses public-domain recordings and scores), then press Enter."
  open "https://appstoreconnect.apple.com/apps/6842303274/distribution/info" || true
  read -r _
fi
if [ "${1:-}" != "--skip-upload" ]; then
rm -rf build/Agogik.xcarchive build/export
xcodebuild -project Agogik.xcodeproj -scheme Agogik -configuration Release -destination "generic/platform=iOS" \
  -archivePath build/Agogik.xcarchive -allowProvisioningUpdates archive -quiet
xcodebuild -exportArchive -archivePath build/Agogik.xcarchive -exportOptionsPlist tools/ExportOptions.plist \
  -exportPath build/export -allowProvisioningUpdates
fi
bash tools/screenshots.sh
node tools/asc.mjs texts "release-notes/$VERSION.json"
node tools/asc.mjs shots tools/screenshots "release-notes/$VERSION.json"
node tools/asc.mjs iap tools/screenshots/review-plan.png
node tools/asc.mjs submit "$VERSION" "$BUILD"
