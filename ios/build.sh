#!/bin/bash
# CMF Map for iOS: an unsigned IPA (dist/CMFMap.ipa) that AltStore, SideStore or any signing tool signs with your
# Apple ID when it installs it. Needs Xcode (the Build workflow has it) and XcodeGen (brew install xcodegen).
# CMFR_APPS / CMFR_LOADER: the watch apps and App Loader built from source (the workflow's watch job).
set -euo pipefail
cd "$(dirname "$0")"
bash fetch-loader.sh
bash fetch-apps.sh
xcodegen generate --quiet
rm -rf build dist
xcodebuild -project CMFMap.xcodeproj -scheme CMFMap -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  ${VERSION:+MARKETING_VERSION=$VERSION} ${BUILD_NUMBER:+CURRENT_PROJECT_VERSION=$BUILD_NUMBER} \
  build | (command -v xcbeautify >/dev/null && xcbeautify || cat)
APP=build/Build/Products/Release-iphoneos/CMFMap.app
mkdir -p dist/Payload
cp -R "$APP" dist/Payload/
(cd dist && zip -qry CMFMap.ipa Payload && rm -rf Payload)
ls -lh dist/CMFMap.ipa
