#!/bin/bash
# Prints the briefing the assistant receives, and how long it takes to gather.
cd "$(dirname "$0")/../Sources/DanielDisk"
mkdir -p /tmp/ddctx
cat > /tmp/ddctx/main.swift <<'EOF'
import Foundation
let t = Date()
let s = DevContext.collect(root: nil, volumes: VolumeInfo.load(), scannedAt: nil)
print(s)
print(String(format: "\n[gathered in %.1fs, %d chars]", Date().timeIntervalSince(t), s.count))
let g = DevContext.Guard.current()
print("Guard: projects=\(g.recentProjectDirs) builds=\(g.recentDerivedData.count)")
EOF
swiftc -O Node.swift Scanner.swift System.swift SimRuntimes.swift DevContext.swift /tmp/ddctx/main.swift -o /tmp/ddctx/ctx 2>&1 | grep error
/tmp/ddctx/ctx
