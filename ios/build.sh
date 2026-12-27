#!/bin/zsh
# Builds the iPhone and iPad app for the simulator and prints the path of the app.
set -euo pipefail
cd ${0:A:h}
source ../tools/ids.sh
xcodegen --quiet
out=~/Library/Developer/FinanzVault/ios-build
log=$(mktemp)
xcodebuild -project FinanzVault.xcodeproj -scheme FinanzVaultMobile -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath $out ARCHS=arm64 CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- build > $log 2>&1 || { grep -E 'error:' $log | sort -u | head -40; echo "build failed, see $log"; exit 1 }
grep -E 'warning:' $log | grep -v 'appintents' | sort -u | head -20 || true
echo $out/Build/Products/Debug-iphonesimulator/FinanzVault.app
