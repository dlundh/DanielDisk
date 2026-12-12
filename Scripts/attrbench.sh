#!/bin/bash
# Which getattrlistbulk attribute is expensive? Single thread, warm cache.
D="${1:-$HOME/Library/Developer}"
cd "$(dirname "$0")" && ./bench.sh "$D" 0 >/dev/null 2>&1   # builds /tmp/ddscan and warms cache
run() { printf '%-34s' "$1"; DD_THREADS=1 DD_MASK="$2" /usr/bin/time -p /tmp/ddscan "$D" 2>&1 | grep -E '^(real|sys)' | tr '\n' ' '; echo; }
run "all (name,err,dev,type,fileid|links,alloc)" "ffffffff,ffffffff"
run "no ERROR"                    "dfffffff,ffffffff"
run "no FILEID"                   "fdffffff,ffffffff"
run "no DEVID"                    "fffffffd,ffffffff"
run "no LINKCOUNT"                "ffffffff,fffffffe"
run "no ALLOCSIZE"                "ffffffff,fffffffb"
run "name+type only"              "00000009,00000000"
echo DONE
