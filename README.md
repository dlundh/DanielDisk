# DanielDisk

A fast disk space analyzer for macOS (14+), written in SwiftUI, with a built-in Claude assistant that finds space you can safely free. It's my own replacement for DaisyDisk.

![DanielDisk: sunburst of a scanned disk, size-sorted folder list, and the assistant proposing a cleanup](docs/screenshot.png)

<sub>Screenshot rendered from demo data with `Scripts/readme_screenshot.sh`.</sub>

## Features

- **Disk overview**: every mounted volume with used, purgeable and free space.
- **Fast parallel scan**: uses `getattrlistbulk` (one kernel call per batch of directory entries) with a fixed pool of worker threads. Sizes are allocated bytes, hard links are counted once, and the scan stays on one volume.
- **Interactive sunburst**: five rings deep. Hover to inspect, click a folder to zoom in, and click the center to go up. Back and forward work too.
- **Size-sorted list** next to the chart, with Reveal in Finder, Quick Look and Copy Path.
- **Collector**: drag items onto the bottom bar, review them, then delete. There's a 3-second cancel countdown, and the app explains *why* anything can't be deleted (SIP, ownership, locked).
- **Hidden space breakdown**: scanned vs. purgeable vs. hidden, plus local Time Machine snapshot cleanup.
- **Quick Wins**: sizes and one-click cleanup for Xcode DerivedData, device support, `~/Library/Caches`, Homebrew, npm, Yarn, NuGet, Gradle, CocoaPods, Conda, Docker/OrbStack and the Trash.
  - **Simulator runtimes manager**: runtimes live under SIP-protected `/System/Library/AssetsV2`, so they're removed through `xcrun simctl runtime delete`.

## Assistant (⌘K)

A chat panel that uses your **Claude subscription** through [Claude Code](https://docs.claude.com/en/docs/claude-code) (`claude -p`). Any `ANTHROPIC_API_KEY` is stripped from its environment, so it never bills API credits.

- **Briefing.** Each conversation starts with your disks, every DerivedData folder mapped to the Xcode project it builds and when it was last used, simulator runtimes and devices, Archives, and the largest folders from your latest scan.
- **Read-only.** Claude can only inspect, with `du`, `ls`, `stat`, `plutil -p`, `mdls`, `xcrun simctl list`, Read/Glob/Grep. Write and edit tools are disabled, and any other shell command is denied.
- **Proposals, not actions.** Cleanup suggestions arrive as a checklist card (a fenced `danieldisk-cleanup` JSON block). Nothing is removed until you tick items and confirm.
- **App-side guardrails.** These apply whatever the model proposes:
  - it refuses system paths, iCloud Drive, top-level folders, any Xcode project opened in the last 30 days, and its build data from the last 7 days
  - simulator runtimes are only deleted through `simctl`
  - only a short allowlist of tool cleanup commands is ever run (`brew cleanup`, `npm cache clean`, `xcrun simctl delete <UDID>`, …)

Requires Claude Code installed and signed in (`claude` once in Terminal).

## Build

```bash
./build.sh            # builds build/DanielDisk.app
./build.sh --install  # copies to /Applications and launches
```

Then grant **Full Disk Access** in System Settings › Privacy & Security › Full Disk Access. Without it, macOS hides some folders and their space appears as "hidden". If you sign with an Apple Development or Developer ID certificate, the permission stays granted across rebuilds.

## Scripts

| Script | What it does |
| --- | --- |
| `Scripts/selftest.sh [dirs]` | Compares the scanner's totals with `du -x` |
| `Scripts/bench.sh [dir] [threads…]` | Times the scanner at several thread counts |
| `Scripts/attrbench.sh` | Times each `getattrlistbulk` attribute |
| `Scripts/time_daisydisk.sh [dir]` | Times DaisyDisk on the same folder, for comparison |
| `Scripts/context_preview.sh` | Prints the briefing the assistant receives |
| `Scripts/assistant_smoketest.sh` | Runs the assistant's Claude invocation outside the app |
| `Scripts/readme_screenshot.sh` | Renders `docs/screenshot.png` from demo data |

## Keyboard

| Shortcut | Action |
| --- | --- |
| ⌘K | Show/hide the assistant |
| ⇧⌘N | New assistant conversation |
| ⌘O | Scan a folder |
| ⌘R | Rescan |
| ⌘1 | Disk list |
| ⌘[ / ⌘] | Back / Forward |
| ⌘↑ | Enclosing folder |
