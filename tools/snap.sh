#!/bin/zsh
# Snapshots of every page in light and dark, with seed data, on a fresh test store.
# Usage: tools/snap.sh            all pages
#        APP_SNAPSHOT_PAGES=all,settings tools/snap.sh
#        tools/snap.sh -AppleShowScrollBars Always     see the scroll bars as people with a mouse see them
set -u
store=/tmp/FinanzVault-test/db.fvault
shots=/tmp/FinanzVault-shots
# A crashed run leaves saved window state, and the next launch would wait on a "reopen windows?" alert.
export FV_CHANNEL=dev
source ${0:A:h}/ids.sh
app=$dev_app/Contents/MacOS/FinanzVault
rm -rf ~/Library/Saved\ Application\ State/$FV_ID.savedState
# Seed data only fills an empty store, so start from nothing.
rm -rf ${store:h}
rm -rf $shots
APP_STORE=$store APP_SEED=1 APP_SNAPSHOT=$shots $app "$@" -AppleLanguages "(${APP_LANG:-de})"
