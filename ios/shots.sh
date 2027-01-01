#!/bin/zsh
# Pictures of pages with sample data in the simulator.
# Usage: ios/shots.sh <simulator id> <folder> <light|dark> page page …   (pages: see PhoneTest in Phone.swift)
set -eu
device=$1 out=$2 mode=$3; shift 3
app=~/Library/Developer/FinanzVault/ios-build/Build/Products/Debug-iphonesimulator/FinanzVault.app
source ${0:A:h}/../tools/ids.sh
id=$FV_ID.mobile
mkdir -p $out
# Opens the window for a period of one's own.
if [[ -n ${APP_PERIOD:-} ]]; then export SIMCTL_CHILD_APP_PERIOD=1; fi
xcrun simctl install $device $app
xcrun simctl ui $device appearance $mode
for page in "$@"; do
  store=/tmp/FinanzVault-phone/$device
  rm -rf $store; mkdir -p $store
  SIMCTL_CHILD_APP_STORE=$store/db.fvault SIMCTL_CHILD_APP_SEED=1 SIMCTL_CHILD_APP_PLAIN=${APP_PLAIN:-} SIMCTL_CHILD_APP_ACCENT=${APP_ACCENT:-brand} SIMCTL_CHILD_APP_PAGE=$page xcrun simctl launch --terminate-running-process $device $id -AppleLanguages "(${APP_LANG:-de})" >/dev/null
  sleep 3.5
  xcrun simctl io $device screenshot $out/$page-$mode.png >/dev/null 2>&1
  sips -Z 1100 $out/$page-$mode.png >/dev/null
done
