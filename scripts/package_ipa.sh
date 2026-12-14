#!/usr/bin/env bash
# Packages the Release build into installable .ipa files in dist/:
#   Sense.ipa             bundle ID com.capemount.sense (paid developer accounts, AltStore, etc.)
#   Sense-<TEAM>.ipa      bundle ID com.capemount.sense.<TEAM> for each team ID in SENSE_TEAM_IDS.
#                         Sideloadly with a free Apple ID renames the iPhone app to <id>.<TEAM> but
#                         leaves the watch app's WKCompanionAppBundleIdentifier pointing at the old
#                         ID, so iOS refuses the install. These copies already carry the team ID in
#                         every bundle (app, widget, watch app, companion key, App Group).
#   Sense-iPhone-only.ipa no watch app, for when the watch app can't be installed at all.
# Nested bundles get an ad-hoc signature carrying their entitlements (HealthKit, App Group),
# so sideloading tools know which capabilities to request when they re-sign.
set -euo pipefail
cd "$(dirname "$0")/.."

BASE_ID="com.capemount.sense"
APP="build/Build/Products/Release-iphoneos/Sense.app"
[ -d "$APP" ] || { echo "error: $APP not found"; exit 1; }
[ -d "$APP/PlugIns/SenseWidgets.appex" ] || { echo "error: widget extension missing"; exit 1; }
[ -d "$APP/Watch/SenseWatch.app" ] || { echo "error: watch app missing"; exit 1; }

PB=/usr/libexec/PlistBuddy
WORK="$(mktemp -d)"
rm -rf dist && mkdir -p dist
DIST="$(pwd)/dist"

# make_ipa <bundle id> <output name> [nowatch]
make_ipa() {
  local id="$1" out="$2" mode="${3:-}"
  local group="group.$id"
  local root="$WORK/$out"
  mkdir -p "$root/Payload"
  cp -R "$APP" "$root/Payload/"
  local app="$root/Payload/Sense.app"
  local widget="$app/PlugIns/SenseWidgets.appex"
  local watch="$app/Watch/SenseWatch.app"
  rm -rf "$app/_CodeSignature" "$widget/_CodeSignature" "$watch/_CodeSignature"

  $PB -c "Set :CFBundleIdentifier $id" "$app/Info.plist"
  $PB -c "Set :SenseAppGroup $group" "$app/Info.plist"
  $PB -c "Set :CFBundleIdentifier $id.widgets" "$widget/Info.plist"
  $PB -c "Set :SenseAppGroup $group" "$widget/Info.plist"

  sed "s/group\.$BASE_ID/$group/" Sense/Sense.entitlements > "$WORK/app.entitlements"
  sed "s/group\.$BASE_ID/$group/" SenseWidgets/SenseWidgets.entitlements > "$WORK/widget.entitlements"

  if [ "$mode" = "nowatch" ]; then
    rm -rf "$app/Watch"
  else
    $PB -c "Set :CFBundleIdentifier $id.watchkitapp" "$watch/Info.plist"
    $PB -c "Set :WKCompanionAppBundleIdentifier $id" "$watch/Info.plist"
    codesign --force --sign - --entitlements SenseWatch/SenseWatch.entitlements "$watch"
  fi
  codesign --force --sign - --entitlements "$WORK/widget.entitlements" "$widget"
  codesign --force --sign - --entitlements "$WORK/app.entitlements" "$app"

  (cd "$root" && zip -qry "$DIST/$out.ipa" Payload)

  echo "== dist/$out.ipa"
  echo "  app:       $($PB -c 'Print :CFBundleIdentifier' "$app/Info.plist")"
  echo "  widget:    $($PB -c 'Print :CFBundleIdentifier' "$widget/Info.plist")"
  if [ -d "$app/Watch" ]; then
    echo "  watch:     $($PB -c 'Print :CFBundleIdentifier' "$watch/Info.plist")"
    echo "  companion: $($PB -c 'Print :WKCompanionAppBundleIdentifier' "$watch/Info.plist")"
  else
    echo "  watch:     (not included)"
  fi
  echo "  app group: $(codesign -d --entitlements :- "$app" 2>/dev/null | grep -o 'group\.[^<]*' | head -1)"
}

make_ipa "$BASE_ID" "Sense"
for team in ${SENSE_TEAM_IDS:-}; do
  make_ipa "$BASE_ID.$team" "Sense-$team"
done
make_ipa "$BASE_ID" "Sense-iPhone-only" nowatch

rm -rf "$WORK"
ls -la dist
