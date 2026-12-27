#!/bin/zsh
# Measures clicks in the sidebar with thousands of made-up bookings on a store in /tmp.
# SAMPLE=1 also writes where the time goes to /tmp/FinanzVault-speed.txt.
set -u
source ${0:A:h}/ids.sh
store=/tmp/FinanzVault-speed/db.fvault
rm -rf ${store:h}
APP_SYNC=${store:h}/sync/FinanzVault.fvault APP_STORE=$store $dev_app/Contents/MacOS/FinanzVault --speed "$@" 2>/dev/null &
pid=$!
if [[ -n ${SAMPLE:-} ]]; then sleep 8; sample $pid 12 -file /tmp/FinanzVault-speed.txt >/dev/null 2>&1; fi
wait $pid
