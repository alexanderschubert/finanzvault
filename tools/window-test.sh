#!/bin/zsh
# Closes the window, quits, and starts again: the window has to come back.
set -u
source ${0:A:h}/ids.sh
app=$dev_app/Contents/MacOS/FinanzVault
store=/tmp/FinanzVault-window/db.fvault
rm -rf ${store:h}
for step in close check; do
  APP_SYNC=${store:h}/sync/x.fvault APP_STORE=$store APP_WINDOWTEST=$step perl -e 'alarm 30; exec @ARGV' $app 2>/dev/null | grep WINDOWTEST
done
# Many at once: that is when a window was missing.
for n in {1..8}; do
  rm -rf /tmp/FinanzVault-window$n
  (APP_SYNC=/tmp/FinanzVault-window$n/sync/x.fvault APP_STORE=/tmp/FinanzVault-window$n/db.fvault APP_WINDOWTEST=check perl -e 'alarm 40; exec @ARGV' $app 2>/dev/null | grep -E 'WINDOWTEST|LAUNCH' | tr '\n' ' '; echo) &
done
wait
