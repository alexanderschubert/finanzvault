#!/bin/zsh
# Full-size pictures for the App Store, with sample data and no logos of real banks.
# Usage: ios/store-shots.sh <simulator id> <folder> page page …   (page or page:dark)
set -eu
device=$1 out=$2; shift 2
app=~/Library/Developer/FinanzVault/ios-build/Build/Products/Debug-iphonesimulator/FinanzVault.app
source ${0:A:h}/../tools/ids.sh
id=$FV_ID.mobile
mkdir -p $out
xcrun simctl bootstatus $device >/dev/null
xcrun simctl install $device $app
xcrun simctl status_bar $device override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
shot() {
  local page=${1%%:*} mode=light; [[ $1 == *:dark ]] && mode=dark
  xcrun simctl ui $device appearance $mode
  store=/tmp/FinanzVault-phone/$device; rm -rf $store; mkdir -p $store
  SIMCTL_CHILD_APP_STORE=$store/db.fvault SIMCTL_CHILD_APP_SEED=1 SIMCTL_CHILD_APP_PLAIN=1 SIMCTL_CHILD_APP_ACCENT=brand SIMCTL_CHILD_APP_PAGE=$page \
    xcrun simctl launch --terminate-running-process $device $id >/dev/null
  sleep 5
  xcrun simctl io $device screenshot $out/$page-$mode.png >/dev/null 2>&1
}
# The first start after installing takes longer.
shot $1
for page in "$@"; do shot $page; done
xcrun simctl ui $device appearance light
xcrun simctl status_bar $device clear
