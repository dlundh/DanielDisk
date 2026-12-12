// Renders docs/screenshot.png from made-up demo data (no real files or paths are shown).
// Built and run by Scripts/readme_screenshot.sh.
import AppKit
import SwiftUI

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "screenshot.png"
let GB: Int64 = 1_000_000_000
let MB: Int64 = 1_000_000

func file(_ name: String, _ size: Int64) -> Node {
    let n = Node(name: name, isDirectory: false)
    n.size = size
    n.fileCount = 1
    return n
}
func small(_ count: Int, _ size: Int64) -> Node {
    let n = Node(name: "\(count) small files", isDirectory: false)
    n.isAggregate = true
    n.size = size
    n.fileCount = count
    return n
}
func dir(_ name: String, _ kids: [Node]) -> Node {
    let n = Node(name: name, isDirectory: true)
    for k in kids { k.parent = n; n.children.append(k) }
    return n
}
func blob(_ name: String, _ size: Int64, files: Int = 400) -> Node {
    dir(name, [file("data-\(name.lowercased()).bin", size * 7 / 10), small(files, size * 3 / 10)])
}

@MainActor
func render() throws {
    let root = dir("Macintosh HD", [
        dir("Users", [
            dir("alex", [
                dir("Library", [
                    dir("Developer", [
                        dir("Xcode", [
                            dir("DerivedData", [blob("WeatherApp-abc123", 9 * GB), blob("Notes-def456", 6 * GB),
                                                blob("OldPrototype-ghi789", 4 * GB)]),
                            blob("iOS DeviceSupport", 14 * GB),
                            blob("Archives", 3 * GB),
                        ]),
                        dir("CoreSimulator", [blob("Devices", 22 * GB, files: 9000), blob("Caches", 2 * GB)]),
                    ]),
                    blob("Caches", 18 * GB, files: 30000),
                    blob("Containers", 26 * GB, files: 50000),
                    blob("Application Support", 31 * GB, files: 60000),
                    blob("Mail", 7 * GB, files: 40000),
                ]),
                dir("Movies", [file("Conference talk 4K.mov", 38 * GB), file("Drone footage.mov", 21 * GB), small(40, 3 * GB)]),
                dir("Documents", [blob("Projects", 24 * GB, files: 80000), blob("Archive", 11 * GB), small(900, 2 * GB)]),
                blob("Pictures", 64 * GB, files: 20000),
                blob("Music", 19 * GB, files: 6000),
                dir("Downloads", [file("Xcode_old.xip", 11 * GB), file("ubuntu-arm64.iso", 3 * GB), small(300, 4 * GB)]),
                blob(".npm", 9 * GB, files: 140000),
                blob(".docker", 16 * GB, files: 2000),
            ]),
            blob("Shared", 2 * GB),
        ]),
        dir("Applications", [blob("Xcode.app", 12 * GB, files: 90000), blob("Games", 58 * GB), blob("Logic Pro.app", 7 * GB),
                             small(4000, 9 * GB)]),
        dir("Library", [blob("Developer", 16 * GB), blob("Application Support", 8 * GB), small(20000, 5 * GB)]),
        dir("private", [blob("var", 14 * GB, files: 30000)]),
        dir("opt", [blob("homebrew", 6 * GB, files: 70000)]),
    ])
    root.basePath = "/System/Volumes/Data"
    root.finalize()

    let volume = VolumeInfo(url: URL(fileURLWithPath: "/"), name: "Macintosh HD",
                            total: 1_000 * GB, available: 462 * GB, availableImportant: 480 * GB,
                            isRoot: true, isInternal: true)

    let model = AppModel()
    model.root = root
    model.focus = root
    model.scannedVolume = volume
    model.scanSeconds = 14.2
    model.phase = .results
    // Show the chart with the Developer folder hovered so its path and size appear in the centre.
    let developer = root.child(named: "Users")?.child(named: "alex")?.child(named: "Library")?.child(named: "Developer")
    model.hovered = developer

    let assistant = AssistantModel()
    assistant.app = model
    assistant.items = [
        ChatItem(kind: .user("Find space I can safely free without touching my recent Xcode projects")),
        ChatItem(kind: .tool("du -sh ~/Library/Developer/Xcode/DerivedData/* ~/Library/Developer/Xcode/iOS\\ DeviceSupport")),
        ChatItem(kind: .tool("xcrun simctl list devices")),
        ChatItem(kind: .assistant("""
        **WeatherApp** and **Notes** were built in Xcode this week, so I've left them and their simulators alone.

        Safe to remove (all rebuildable):
        - **OldPrototype** build data, not opened in 5 months
        - **iOS DeviceSupport** for iOS versions no connected device runs anymore
        - **9 simulator devices** whose runtime is no longer installed
        - **npm cache**, which npm refills on demand
        """)),
    ]
    let proposal = Proposal(summary: "Free about 32 GB of rebuildable developer data", items: [
        ProposalItem(title: "OldPrototype build data", path: "~/Library/Developer/Xcode/DerivedData/OldPrototype-ghi789",
                     kind: "trash", size_bytes: 4 * GB, reason: "Last built 5 months ago; Xcode rebuilds it if needed.", risk: "safe"),
        ProposalItem(title: "iOS DeviceSupport (old iOS versions)", path: "~/Library/Developer/Xcode/iOS DeviceSupport",
                     kind: "trash", size_bytes: 14 * GB, reason: "Debug symbols Xcode re-downloads when a device connects.", risk: "safe"),
        ProposalItem(title: "Unavailable simulator devices", kind: "command", command: "xcrun simctl delete unavailable",
                     size_bytes: 5 * GB, reason: "Devices for runtimes that are no longer installed.", risk: "safe"),
        ProposalItem(title: "npm cache", kind: "command", command: "npm cache clean --force",
                     size_bytes: 9 * GB, reason: "Downloaded package tarballs.", risk: "safe"),
    ])
    assistant.items.append(ChatItem(kind: .proposal(proposal)))

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.appearance = NSAppearance(named: .darkAqua)

    let content = HStack(spacing: 0) {
        ResultsView()
        Divider()
        AssistantView().frame(width: 420)
    }
    .environmentObject(model)
    .environmentObject(assistant)
    .frame(width: 1440, height: 860)
    .background(Color(nsColor: .windowBackgroundColor))

    let size = NSSize(width: 1440, height: 860)
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    let host = NSHostingView(rootView: content)
    host.frame = NSRect(origin: .zero, size: size)
    window.contentView = host
    window.orderFrontRegardless()

    // Let SwiftUI lay out, load the list and draw the chart.
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    host.layoutSubtreeIfNeeded()
    host.display()
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))

    // Render at 2x so the image is sharp on Retina screens.
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { fatalError("no bitmap") }
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("no png") }
    try png.write(to: URL(fileURLWithPath: out))
    print("wrote \(out) \(rep.pixelsWide)x\(rep.pixelsHigh)")
}

MainActor.assumeIsolated {
    do { try render() } catch { print("error: \(error)"); exit(1) }
}
