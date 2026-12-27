#!/bin/zsh
# Plays an update with a copy: an app that says it is older takes the published kind of
# file, checks it, and puts it in its own place. Never touches the installed apps or real data.
#   tools/update-test.sh <FinanzVault.dmg>     made by tools/export-mac.sh
set -euo pipefail
dmg=${1:A}
cd "${0:A:h}/.."
source tools/ids.sh
need_team
work=$(mktemp -d) app=$work/apps/FinanzVault.app
mkdir -p $work/apps $work/disk $work/store
hdiutil attach -nobrowse -readonly -mountpoint $work/disk $dmg > /dev/null 2>&1
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $work/disk/FinanzVault.app/Contents/Info.plist)
identity=$(security find-identity -v -p codesigning | grep -m1 -o '"Apple Development: [^"]*"' | tr -d '"')
older() {
  rm -rf $app; ditto $work/disk/FinanzVault.app $app
  /usr/libexec/PlistBuddy -c 'Set :CFBundleShortVersionString 0.1' $app/Contents/Info.plist
  codesign --force --sign "$identity" $app > /dev/null 2>&1
}
feed() { # file version sum
  print -r -- "{\"tag_name\":\"v$2\",\"draft\":false,\"prerelease\":false,\"body\":\"\",\"assets\":[{\"name\":\"FinanzVault.dmg\",\"size\":$(stat -f %z $1),\"digest\":\"sha256:$3\",\"browser_download_url\":\"file://$1\"}]}" > $work/feed.json
}
run() { APP_STORE=/tmp/FinanzVault-update/db.fvault APP_UPDATE_FEED=$work/feed.json perl -e 'alarm 60; exec @ARGV' $app/Contents/MacOS/FinanzVault 2>/dev/null | grep UPDATE || true }
has() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $app/Contents/Info.plist }
result() { [[ "$2" == "$3" ]] && echo "PASS $1" || { echo "FAIL $1: $4"; failed=1 } }
failed=0
rm -rf /tmp/FinanzVault-update; mkdir -p /tmp/FinanzVault-update
sum=$(shasum -a 256 $dmg | cut -d' ' -f1)

older; feed $dmg $version $(printf 'a%.0s' {1..64}); out=$(run); result "a changed file is refused" "$(has)" 0.1 "$out"
older; feed $dmg 99.9 $sum; out=$(run); result "another version than announced is refused" "$(has)" 0.1 "$out"
# The right name, but not from the developer.
mkdir $work/fake; ditto $work/disk/FinanzVault.app $work/fake/FinanzVault.app; codesign --force --deep --sign - $work/fake/FinanzVault.app > /dev/null 2>&1
hdiutil create -volname x -srcfolder $work/fake -format UDZO $work/fake.dmg > /dev/null 2>&1
older; feed $work/fake.dmg $version $(shasum -a 256 $work/fake.dmg | cut -d' ' -f1); out=$(run); result "a foreign signature is refused" "$(has)" 0.1 "$out"
older; feed $dmg $version $sum; out=$(run); result "the right one is installed" "$(has)" $version "$out"
xcrun stapler validate $app > /dev/null 2>&1 && codesign --verify --deep --strict $app 2>/dev/null && ok=1 || ok=0; result "it is complete and approved by Apple" $ok 1 ""
out=$(run); [[ "$out" == *"none"* ]] && ok=1 || ok=0; result "then there is nothing newer" $ok 1 "$out"
hdiutil detach $work/disk > /dev/null 2>&1 || true
rm -rf $work /tmp/FinanzVault-update
exit $failed
