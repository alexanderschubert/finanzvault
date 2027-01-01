#!/bin/zsh
# Runs the in-app self-test against a fresh store in /tmp. Exit code 0 when every check passed.
set -u
export FV_CHANNEL=dev
source ${0:A:h}/ids.sh
rm -rf ~/Library/Saved\ Application\ State/$FV_ID.savedState
store=/tmp/FinanzVault-self/db.fvault
rm -rf ${store:h}
# The language first: a value left over at the end counts as a file to open, and then no window comes.
APP_SYNC=${store:h}/sync/FinanzVault.fvault APP_STORE=$store $dev_app/Contents/MacOS/FinanzVault -AppleLanguages "(${APP_LANG:-de})" --selftest "$@"
