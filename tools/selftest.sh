#!/bin/zsh
# Runs the in-app self-test against a fresh store in /tmp. Exit code 0 when every check passed.
set -u
source ${0:A:h}/ids.sh
rm -rf ~/Library/Saved\ Application\ State/$FV_ID.savedState
store=/tmp/FinanzVault-self/db.fvault
rm -rf ${store:h}
APP_SYNC=${store:h}/sync/FinanzVault.fvault APP_STORE=$store ~/Applications/FinanzVault.app/Contents/MacOS/FinanzVault --selftest
