#!/bin/zsh
# Builds an ad-hoc (release-testing) .ipa for the Fenfa portal: ios/export/FinanzVault.ipa
# It installs on every iPad and iPhone whose UDID is in the Apple Developer account.
#   ios/export-ipa.sh          version from project.yml
#   ios/export-ipa.sh 0.2      another version
# The build number is the time, so the portal always sees a newer build.
set -euo pipefail
cd "${0:A:h}"
source ../tools/ids.sh
need_team
xcodegen --quiet
work=~/Library/Developer/FinanzVault/ios-release
log=$work/export.log
mkdir -p $work
rm -rf $work/FinanzVault.xcarchive $work/export
fill_ids ExportOptions.plist > $work/ExportOptions.plist
version=()
[[ -n "${1:-}" ]] && version=(MARKETING_VERSION=$1)
fail() { grep -E 'error:' $log | sort -u | head -20; echo "failed, see $log"; exit 1 }

xcodebuild archive -project FinanzVault.xcodeproj -scheme FinanzVaultMobile -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath $work/build -archivePath $work/FinanzVault.xcarchive \
  -allowProvisioningUpdates CURRENT_PROJECT_VERSION=$(date +%Y%m%d%H%M) $version > $log 2>&1 || fail
xcodebuild -exportArchive -archivePath $work/FinanzVault.xcarchive -exportOptionsPlist $work/ExportOptions.plist \
  -exportPath $work/export -allowProvisioningUpdates >> $log 2>&1 || fail

mkdir -p export
cp $work/export/FinanzVault.ipa export/FinanzVault.ipa
echo "IPA: $PWD/export/FinanzVault.ipa"
