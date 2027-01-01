#!/bin/zsh
# Puts the widget extension into a Mac app and signs both.
#   tools/add-widget.sh <app> <widget binary> <identity> [codesign options …]
set -euo pipefail
here="${0:A:h}/.."
source "${0:A:h}/ids.sh"
app=$1 binary=$2 identity=$3; shift 3
if [[ "$identity" == "-" || -z "$FV_TEAM" ]]; then
  # The shared folder belongs to a developer team, so without a certificate and its team there are no widgets.
  codesign --force --sign "$identity" "$@" "$app"
  exit 0
fi
appex="$app/Contents/PlugIns/FinanzVaultWidget.appex"
mkdir -p "$appex/Contents/MacOS" "$appex/Contents/Resources"
cp -RX "$here/Resources/de.lproj" "$here/Resources/en.lproj" "$appex/Contents/Resources/"
cp "$binary" "$appex/Contents/MacOS/FinanzVaultWidget"
info="$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info")
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info")
fill_ids "$here/Widget/Info-mac.plist.in" | sed -e "s/__VERSION__/$version/" -e "s/__BUILD__/$build/" > "$appex/Contents/Info.plist"
xattr -cr "$app"
rights=$(mktemp -d)
fill_ids "$here/Widget/Widget-mac.entitlements" > "$rights/widget.entitlements"
fill_ids "$here/Widget/App-mac.entitlements" > "$rights/app.entitlements"
codesign --force --sign "$identity" --entitlements "$rights/widget.entitlements" "$@" "$appex"
codesign --force --sign "$identity" --entitlements "$rights/app.entitlements" "$@" "$app"
rm -rf "$rights"
