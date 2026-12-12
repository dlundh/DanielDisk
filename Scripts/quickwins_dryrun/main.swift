// Dry run: prints what each Quick Win would remove and what it keeps. Deletes nothing.
import AppKit

var running = Set<String>()
for app in NSWorkspace.shared.runningApplications {
    if let id = app.bundleIdentifier { running.insert(id) }
    for word in (app.localizedName ?? "").lowercased().split(separator: " ") where word.count >= 4 { running.insert("app." + word) }
}
for item in QuickWin.all {
    switch item.cleanup {
    case .trashTargets:
        let t = QuickWin.targets(for: item.id, path: item.path, runningBundleIDs: running)
        let size = t.paths.reduce(Int64(0)) { $0 + Scanner.quickSize(of: $1) }
        print("[\(item.risk.label)] \(item.title): would move \(t.paths.count) items (\(Fmt.bytes(size))) to Trash")
        for p in t.paths.prefix(8) { print("    - \((p as NSString).lastPathComponent)") }
        if t.paths.count > 8 { print("    … +\(t.paths.count - 8) more") }
        if !t.kept.isEmpty { print("    keeps: \(t.kept.joined(separator: ", "))") }
    case .command(let c):
        print("[\(item.risk.label)] \(item.title): would run `\(c)` (\(Fmt.bytes(Scanner.quickSize(of: item.path))) in folder)")
    case .simRuntimes:
        let rts = SimRuntime.load()
        let prot = SimRuntime.protectionReasons(rts)
        print("[\(item.risk.label)] \(item.title):")
        for r in rts { print("    - \(r.title) \(Fmt.bytes(r.size)): \(prot[r.id].map { "KEPT (\($0))" } ?? "selectable")") }
    case .emptyTrash:
        print("[\(item.risk.label)] \(item.title): \(Fmt.bytes(Scanner.quickSize(of: item.path)))")
    case .revealOnly:
        print("[\(item.risk.label)] \(item.title): review only")
    }
}
