#!/bin/zsh
# Builds a Developer ID signed disk image of the Mac app for the Fenfa portal:
# export/FinanzVault.dmg, notarized by Apple.
#   tools/export-mac.sh          version from Info.plist.in
#   tools/export-mac.sh 0.2      another version
set -euo pipefail
cd "${0:A:h}/.."
root=$PWD
source tools/ids.sh
need_team
work=~/Library/Developer/FinanzVault/mac-release
archive=$work/FinanzVault.xcarchive
app=$archive/Products/Applications/FinanzVault.app
log=$work/export.log
mkdir -p $work
rm -rf $archive $work/out $work/stage
fill_ids tools/ExportOptions-mac.plist > $work/ExportOptions.plist
fail() { grep -E 'error' $log | sort -u | head -20; echo "failed, see $log"; exit 1 }

# Both kinds of Macs in one app.
swift build -c release --arch arm64 --arch x86_64 --package-path $root --scratch-path $work/build > $log 2>&1 || fail
bin=$(swift build -c release --arch arm64 --arch x86_64 --package-path $root --scratch-path $work/build --show-bin-path)/FinanzVault

mkdir -p $app/Contents/MacOS $app/Contents/Resources
cp $bin $app/Contents/MacOS/FinanzVault
build=$(date +%Y%m%d%H%M)
fill_ids Info.plist.in | sed -e "s/__BUILD__/$build/" > $app/Contents/Info.plist
[[ -n "${1:-}" ]] && /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $1" $app/Contents/Info.plist
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $app/Contents/Info.plist)
car=Resources/Assets.car
[[ -d Logos/Firmen.xcassets ]] && { tools/make_icon.sh > /dev/null; car=Logos/Assets.car; }
cp -X $car $app/Contents/Resources/Assets.car
cp -X Resources/AppIcon.icns Resources/Logo.png $app/Contents/Resources/
cp -RX Resources/de.lproj Resources/en.lproj Resources/Fonts $app/Contents/Resources/
xattr -cr $app
identity=$(security find-identity -v -p codesigning | grep -m1 -o '"Apple Development: [^"]*"' | tr -d '"')
tools/add-widget.sh $app ${bin:h}/FinanzVaultWidget "$identity" --options runtime --timestamp=none >> $log 2>&1 || fail

# An archive as Xcode writes it, so the export can sign with the Developer ID that Apple keeps.
cat > $archive/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>ArchiveVersion</key><integer>2</integer>
<key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
<key>Name</key><string>FinanzVault</string>
<key>SchemeName</key><string>FinanzVault</string>
<key>ApplicationProperties</key><dict>
<key>ApplicationPath</key><string>Applications/FinanzVault.app</string>
<key>Architectures</key><array><string>arm64</string><string>x86_64</string></array>
<key>CFBundleIdentifier</key><string>$FV_ID</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>SigningIdentity</key><string>$identity</string>
<key>Team</key><string>$FV_TEAM</string>
</dict></dict></plist>
P
xcodebuild -exportArchive -archivePath $archive -exportOptionsPlist $work/ExportOptions.plist \
  -exportPath $work/out -allowProvisioningUpdates >> $log 2>&1 || fail
app=$work/out/FinanzVault.app

# Apple checks the app, so other Macs open it without a warning. This uses the
# Apple account in Xcode and sends only the program itself.
rm -rf $work/upload $work/notarized
sed 's|<string>export</string>|<string>upload</string>|' $work/ExportOptions.plist > $work/upload.plist
if xcodebuild -exportArchive -archivePath $archive -exportOptionsPlist $work/upload.plist \
     -exportPath $work/upload -allowProvisioningUpdates >> $log 2>&1; then
  # Usually a few minutes.
  for i in {1..40}; do
    if xcodebuild -exportNotarizedApp -archivePath $archive -exportPath $work/notarized >> $log 2>&1; then
      app=$work/notarized/FinanzVault.app
      break
    fi
    sleep 15
  done
fi
xcrun stapler validate $app > /dev/null 2>&1 && echo "Notarized by Apple." || echo "NOT notarized, see $log"

mkdir -p $work/stage export
cp -R $app $work/stage/
ln -s /Applications $work/stage/Programme
hdiutil create -volname "FinanzVault $version" -srcfolder $work/stage -fs HFS+ -format UDZO -ov export/FinanzVault.dmg >> $log 2>&1 || fail
echo "FinanzVault $version ($build): $root/export/FinanzVault.dmg"
