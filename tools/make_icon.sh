#!/bin/zsh
# Compiles Icon/AppIcon.icon (an Icon Composer file) with actool and writes:
#   Resources/Assets.car     the Liquid Glass icon (light, dark, tinted, clear)
#   Resources/AppIcon.icns   flat fallback for Finder views that read .icns
#   Logos/Assets.car         the same with the logos in Logos/Firmen.xcassets, if you have some (not in git)
# build.sh runs this when one of them changed. Run it by hand to check errors.
set -euo pipefail
here=${0:A:h}
repo=${here:h}
icon="$repo/Icon/AppIcon.icon"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$repo/Resources"

# actool fails on a missing layer image, so it doubles as the validator.
# The .icon must be named AppIcon.icon to match --app-icon, or actool
# writes nothing and still exits 0. Check the output to catch that.
pack() {
  xcrun actool "$@" --compile "$work" --platform macosx \
    --minimum-deployment-target 26.0 --app-icon AppIcon \
    --output-partial-info-plist "$work/partial.plist" \
    --output-format human-readable-text --errors --warnings >"$work/log" 2>&1 || { cat "$work/log"; exit 1; }
  [[ -f "$work/Assets.car" && -f "$work/AppIcon.icns" ]] || { cat "$work/log"; echo "actool wrote no icon"; exit 1; }
}
# The file in git only has the icon, and only changes with it.
if [[ ! -f "$repo/Resources/Assets.car" || -n "$(find "$icon" -newer "$repo/Resources/Assets.car" | head -1)" ]]; then
  pack "$icon"
  cp "$work/Assets.car" "$work/AppIcon.icns" "$repo/Resources/"
  echo "wrote Resources/Assets.car and Resources/AppIcon.icns"
fi
if [[ -d "$repo/Logos/Firmen.xcassets" ]]; then
  pack "$icon" "$repo/Logos/Firmen.xcassets"
  cp "$work/Assets.car" "$repo/Logos/"
  echo "wrote Logos/Assets.car with your own logos"
fi
