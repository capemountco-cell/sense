#!/usr/bin/env bash
# Packages the Release build as Payload/Sense.app zipped into dist/Sense.ipa.
# Nested bundles get an ad-hoc signature carrying their entitlements (HealthKit, app group),
# so sideloading tools such as Sideloadly know which capabilities to request when they re-sign.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Build/Products/Release-iphoneos/Sense.app"
[ -d "$APP" ] || { echo "error: $APP not found"; exit 1; }

WIDGET="$APP/PlugIns/SenseWidgets.appex"
WATCH="$APP/Watch/SenseWatch.app"
[ -d "$WIDGET" ] || { echo "error: widget extension missing"; exit 1; }
[ -d "$WATCH" ] || { echo "error: watch app missing"; exit 1; }

codesign --force --sign - --entitlements SenseWidgets/SenseWidgets.entitlements "$WIDGET"
codesign --force --sign - --entitlements SenseWatch/SenseWatch.entitlements "$WATCH"
codesign --force --sign - --entitlements Sense/Sense.entitlements "$APP"

rm -rf dist && mkdir -p dist/Payload
cp -R "$APP" dist/Payload/
(cd dist && zip -qry Sense.ipa Payload)
rm -rf dist/Payload

echo "Bundle contents:"
find "$APP" -maxdepth 3 -name "*.app" -o -maxdepth 3 -name "*.appex" | sed 's/^/  /'
plutil -p "$APP/Info.plist" | grep -E "CFBundleIdentifier|CFBundleShortVersionString|MinimumOSVersion"
ls -la dist/Sense.ipa
