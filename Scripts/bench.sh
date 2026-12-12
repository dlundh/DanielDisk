#!/bin/bash
# Times the scanner at several thread counts on a warm cache.
#   Scripts/bench.sh [folder] [thread counts...]
#   e.g. Scripts/bench.sh /System/Volumes/Data 4 6 8 12 16
cd "$(dirname "$0")/../Sources/DanielDisk"
D="${1:-$HOME/Library/Developer}"
shift || true
COUNTS="${*:-1 2 4 6 8 12 16 24}"
mkdir -p /tmp/ddbench
cat > /tmp/ddbench/main.swift <<'EOF'
import Foundation
let p = CommandLine.arguments[1]
let t = Date()
let r = Scanner(progress: ScanProgress()).scan(path: p, displayName: p)
print(String(format: "threads=%@  %@  %d files  %.2fs",
             ProcessInfo.processInfo.environment["DD_THREADS"] ?? "default",
             Fmt.bytes(r.size), r.fileCount, Date().timeIntervalSince(t)))
EOF
swiftc -O Node.swift Scanner.swift /tmp/ddbench/main.swift -o /tmp/ddscan || exit 1
/tmp/ddscan "$D" >/dev/null   # warm the cache so every run is compared fairly
for n in $COUNTS; do
  DD_THREADS=$n /usr/bin/time -p /tmp/ddscan "$D" 2>&1 | tr '\n' ' ' | sed 's/real/ real/'
  echo
done
echo DONE
