#!/bin/bash
# Opens a folder in DaisyDisk and times how long it stays busy (CPU time keeps rising).
D="${1:-$HOME/Library/Developer}"
APP="$(mdfind 'kMDItemCFBundleIdentifier == "com.daisydiskapp*"' | head -1)"
[ -z "$APP" ] && { echo "DaisyDisk not found"; exit 1; }
cputime() { ps -o time= -p "$1" 2>/dev/null | awk -F'[:.]' '{ if (NF==3) print ($1*60+$2)*100+$3; else print (($1*60+$2)*60+$3)*100+$4 }'; }
PID=$(pgrep -x DaisyDisk)
[ -z "$PID" ] && { open -a "$APP"; sleep 3; PID=$(pgrep -x DaisyDisk); }
start=$(python3 -c 'import time; print(time.time())')
open -a "$APP" "$D"
last=$(cputime $PID); idle=0; lastbusy=$start
while [ $idle -lt 8 ]; do
  sleep 0.25
  now=$(cputime $PID)
  if [ "$now" -gt $((last + 2)) ]; then idle=0; lastbusy=$(python3 -c 'import time; print(time.time())'); else idle=$((idle+1)); fi
  last=$now
done
python3 -c "print('DaisyDisk busy for %.1fs on $D' % ($lastbusy - $start))"
