#!/bin/bash
# Compares DanielDisk's scanner against `du -x` on a few folders.
#   Scripts/selftest.sh [folder ...]
cd "$(dirname "$0")/../Sources/DanielDisk"
T="$(mktemp -d)"
cat > "$T/main.swift" <<'EOF'
import Foundation
let p = CommandLine.arguments[1]
let t = Date()
let r = Scanner(progress: ScanProgress()).scan(path: p, displayName: p)
print(String(format: "scanner  %@  %@  %d files  %d restricted  %.2fs",
             p, Fmt.bytes(r.size), r.fileCount, r.restrictedCount, Date().timeIntervalSince(t)))
for c in r.children.prefix(4) { print("    ", c.name, Fmt.bytes(c.size)) }
print("RAW", r.size)
EOF
swiftc -O Node.swift Scanner.swift "$T/main.swift" -o "$T/scan" || exit 1
[ $# -eq 0 ] && set -- "$HOME/Library/Developer" "$HOME/.npm" "$HOME/Projects"
for d in "$@"; do
  [ -d "$d" ] || continue
  out="$("$T/scan" "$d")"
  echo "$out" | grep -v '^RAW'
  mine=$(echo "$out" | awk '/^RAW/ {print $2}')
  t0=$(date +%s)
  du_kb=$(du -sxk "$d" 2>/dev/null | cut -f1)
  echo "du       $((du_kb * 1024)) bytes ($(( $(date +%s) - t0 ))s)   scanner $mine bytes"
done
