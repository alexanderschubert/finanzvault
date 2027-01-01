#!/bin/zsh
# From the development version to the one for others. Only from main, only what GitHub has tested.
#   tools/release.sh             checks everything and builds, publishes nothing
#   tools/release.sh --publish   publishes what was built and checked before
# The app of others finds it with "Nach Updates suchen".
set -euo pipefail
cd "${0:A:h}/.."
# Only the folder "GitHub-Version" beside this one is ever published. It always shows main.
there="${PWD:h}/GitHub-Version"
if [[ "${PWD:t}" != GitHub-Version ]]; then
  git fetch -q origin
  [[ -d "$there" ]] || git worktree add -q --detach "$there" origin/main
  [[ -z "$(git -C "$there" status --porcelain)" ]] || { echo "STOPP: In $there wurde etwas geändert."; exit 1; }
  git -C "$there" checkout -q --detach origin/main
  [[ -f local.env ]] && ln -sf "$PWD/local.env" "$there/local.env"
  [[ -x "$there/tools/release.sh" ]] || { echo "STOPP: Auf main gibt es dieses Skript noch nicht."; exit 1; }
  exec "$there/tools/release.sh" "$@"
fi
source tools/ids.sh
need_team
repo=alexanderschubert/finanzvault
out="$PWD/Fertig"
stop() { echo "STOPP: $1"; exit 1 }

version=$(sed -n 's|.*<key>CFBundleShortVersionString</key><string>\(.*\)</string>.*|\1|p' Info.plist.in)
git fetch -q --tags origin
head=$(git rev-parse HEAD)
[[ -z "$(git status --porcelain)" ]] || stop "Es gibt Änderungen, die nicht in git sind."
[[ "$head" == "$(git rev-parse origin/main)" ]] || stop "Der Stand hier ist nicht main auf GitHub."
[[ -z "$(git tag -l "v$version")" ]] || stop "Version $version ist schon veröffentlicht. Erhöhe sie in Info.plist.in, ios/project.yml und website/index.html."
grep -q "MARKETING_VERSION: \"$version\"" ios/project.yml || stop "ios/project.yml hat eine andere Version."
grep -q "Version $version" website/index.html || stop "Die Webseite nennt eine andere Version."
grep -q "^## $version " CHANGELOG.md || stop "In CHANGELOG.md fehlt der Abschnitt „## $version (Datum)“."
tested=$(gh run list -R $repo -c $head -w Tests --json conclusion -q '[.[].conclusion] | index("success") != null')
[[ "$tested" == true ]] || stop "Die Tests auf GitHub sind für diesen Stand nicht bestanden oder laufen noch."
[[ ! -e Logos && -z "$(git ls-files Logos '*.imageset/*')" ]] || stop "Logos von Firmen gehören nicht in die öffentliche Version."
if git grep -qE "$FV_TEAM|${FV_ID//./\\.}"; then stop "Team-ID oder Kennung stehen im Quellcode."; fi

check() {
  local place=$(mktemp -d) app facts
  hdiutil attach -nobrowse -readonly -mountpoint $place $out/FinanzVault.dmg > /dev/null 2>&1 || stop "Die DMG lässt sich nicht öffnen."
  app=$place/FinanzVault.app facts=$place/FinanzVault.app/Contents/Info.plist
  local problem=""
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $facts)" == "$version" ]] || problem="falsche Version"
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :FinanzVaultChannel' $facts)" == release ]] || problem="keine Version für andere"
  codesign --verify --deep --strict $app 2>/dev/null || problem="Signatur ungültig"
  xcrun stapler validate $app > /dev/null 2>&1 || problem="nicht von Apple bestätigt"
  spctl -a $app 2>/dev/null || problem="macOS würde sie nicht öffnen"
  [[ "$(lipo -archs $app/Contents/MacOS/FinanzVault)" == *x86_64*arm64* ]] || problem="nicht für beide Arten von Macs"
  xcrun assetutil -I $app/Contents/Resources/Assets.car | grep -qE '"(Bank|Contract)_' && problem="enthält Logos von Firmen"
  strings -a $app/Contents/MacOS/FinanzVault | grep -qE "/Users/[a-z]" && problem="enthält private Pfade"
  hdiutil detach $place > /dev/null 2>&1 || true
  [[ -z "$problem" ]] || stop "Die App ist nicht in Ordnung: $problem."
}

if [[ "${1:-}" == --publish ]]; then
  [[ "$(cat $out/head 2>/dev/null)" == "$head" ]] || stop "Für diesen Stand wurde noch nichts gebaut. Starte zuerst tools/release.sh."
  (cd $out && shasum -c SHA256SUMS.txt > /dev/null) || stop "Die Datei hat sich seit dem Bauen geändert."
  check
  gh release create "v$version" -R $repo --target $head -t "FinanzVault $version" -F $out/notes.md $out/FinanzVault.dmg $out/SHA256SUMS.txt
  exit
fi

rm -rf "$out"; mkdir -p "$out"
tools/export-mac.sh
cp export/FinanzVault.dmg $out/
check
(cd $out && shasum -a 256 FinanzVault.dmg > SHA256SUMS.txt)
{
  echo "## Neu in $version"
  awk -v v="$version" '$1 == "##" { on = ($2 == v); next } on' CHANGELOG.md | sed '/./,$!d'
  cat <<'N'

## Installation
Ab Version 4.4 über „FinanzVault > Nach Updates suchen …“. Sonst `FinanzVault.dmg` laden, öffnen und die App in „Programme“ ziehen. Von Apple notarisiert, für Apple-Chip und Intel, ab macOS 26. Die Prüfsumme steht in `SHA256SUMS.txt`.

Für den Abruf von der Bank brauchst du eigene Zugänge: [Bank verbinden](https://github.com/alexanderschubert/finanzvault/blob/main/docs/bank-verbinden.md).
N
} > $out/notes.md
echo $head > $out/head
echo "Version $version ist gebaut und geprüft, aber noch nicht veröffentlicht: $out"
