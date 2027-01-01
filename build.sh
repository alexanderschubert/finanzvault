#!/bin/zsh
# Builds the app for work on FinanzVault and installs it to "~/Applications/FinanzVault Dev.app".
# It has its own id, settings, and database. The app for others comes from tools/release.sh.
# Build products live in ~/Library/Developer/FinanzVault, outside the repo
# (and outside Dropbox or iCloud, which would try to sync them).
#
# Usage: ./build.sh            release build, install
#        ./build.sh --debug    debug build, install
#        ./build.sh --open     install, then quit the running copy and open the new one
set -euo pipefail
here=${0:A:h}
export FV_CHANNEL=dev
source "$here/tools/ids.sh"
name="FinanzVault"
scratch="$HOME/Library/Developer/$name/build"
config=release
[[ " $* " == *" --debug "* ]] && config=debug

# Sign with your Apple Development certificate when you have one (Xcode >
# Settings > Accounts). Otherwise sign ad hoc, which is fine for your own Mac.
identity="${SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -o '"Apple Development: [^"]*"' | tr -d '"' || true)
fi
[[ -n "$identity" ]] || identity=-

build_log=$(mktemp)
build_ok=1
swift build -c "$config" --package-path "$here" --scratch-path "$scratch" > "$build_log" 2>&1 || build_ok=0
grep -E "error|warning|Build complete" "$build_log" | grep -v "^\[" || true
rm -f "$build_log"
[[ "$build_ok" == 1 ]] || { echo "build failed"; exit 1; }
bin="$scratch/$config/$name"
[[ -x "$bin" ]] || { echo "build failed"; exit 1; }
# swift build can report success while an edited file failed to compile. Catch that.
# The widgets are a program of their own.
widget="$scratch/$config/FinanzVaultWidget"
[[ -x "$widget" ]] || { echo "build failed: no widgets"; exit 1; }
stale=$( { find "$here/Sources" -name '*.swift' -not -path '*/FinanzVaultWidget/*' -newer "$bin"; find "$here/Sources/FinanzVaultWidget" -name '*.swift' -newer "$widget"; } | head -1)
if [[ -n "$stale" ]]; then
  echo "build failed: binary is older than $stale"
  swift build -c $config --package-path "$here" --scratch-path "$scratch" 2>&1 | grep -E "error" | head -20
  exit 1
fi

app="$dev_app"
mkdir -p "$HOME/Applications"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/$name"
fill_ids "$here/Info.plist.in" | sed -e "s/__BUILD__/$(date +%Y%m%d%H%M)/" > "$app/Contents/Info.plist"
# The icon: Icon/AppIcon.icon -> Resources/Assets.car + AppIcon.icns, rebuilt when it changed.
# With logos of your own in Logos/Firmen.xcassets (never in git) the app gets Logos/Assets.car, which has both.
if [[ -d "$here/Icon/AppIcon.icon" ]]; then
  car="$here/Resources/Assets.car" sources=("$here/Icon/AppIcon.icon")
  [[ -d "$here/Logos/Firmen.xcassets" ]] && { car="$here/Logos/Assets.car"; sources+=("$here/Logos/Firmen.xcassets"); }
  if [[ ! -f "$car" || -n "$(find "${sources[@]}" -newer "$car" | head -1)" ]]; then
    "$here/tools/make_icon.sh"
  fi
  cp -X "$car" "$here/Resources/AppIcon.icns" "$app/Contents/Resources/"
fi
cp -X "$here/Resources/Logo.png" "$app/Contents/Resources/"
cp -RX "$here/Resources/de.lproj" "$here/Resources/en.lproj" "$app/Contents/Resources/"
# The font for big numbers.
cp -RX "$here/Resources/Fonts" "$app/Contents/Resources/"
xattr -cr "$app"
"$here/tools/add-widget.sh" "$app" "$widget" "$identity" 2>&1 | grep -v "replacing existing signature" || true
codesign --verify --deep --strict "$app" || { echo "signature is broken"; exit 1; }
echo "installed $app (signed: ${identity})"

if [[ " $* " == *" --open "* ]]; then
  osascript -e "quit app id \"$FV_ID\"" 2>/dev/null || true
  sleep 0.5
  open "$app"
fi
