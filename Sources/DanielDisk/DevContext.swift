import Foundation

/// What the assistant needs to know about the developer setup so it can tell
/// "rebuildable leftovers" from "the project being worked on this week".
struct XcodeProjectUse {
    let derivedDataPath: String
    let workspacePath: String
    let lastAccessed: Date?
    let size: Int64
}

enum DevContext {
    static let home = NSHomeDirectory()
    static let recentProjectDays: Double = 30
    static let recentBuildDays: Double = 7

    static func derivedData(measure: Bool = true) -> [XcodeProjectUse] {
        let base = home + "/Library/Developer/Xcode/DerivedData"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []
        return names.compactMap { name -> XcodeProjectUse? in
            let dir = base + "/" + name
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue,
                  name != "ModuleCache.noindex" else { return nil }
            var workspace = "(unknown)"
            var accessed: Date?
            if let data = FileManager.default.contents(atPath: dir + "/info.plist"),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                workspace = (plist["WorkspacePath"] as? String) ?? workspace
                accessed = plist["LastAccessedDate"] as? Date
            }
            if accessed == nil {
                accessed = (try? FileManager.default.attributesOfItem(atPath: dir))?[.modificationDate] as? Date
            }
            return XcodeProjectUse(derivedDataPath: dir, workspacePath: workspace,
                                   lastAccessed: accessed, size: measure ? Scanner.quickSize(of: dir) : 0)
        }
        .sorted { ($0.lastAccessed ?? .distantPast) > ($1.lastAccessed ?? .distantPast) }
    }

    /// Folders the app will refuse to delete no matter what the assistant proposes.
    struct Guard {
        let recentProjectDirs: [String]   // project folders opened in Xcode within 30 days
        let recentDerivedData: [String]   // their build data, used within 7 days

        static func current() -> Guard {
            let now = Date()
            let dd = DevContext.derivedData(measure: false)
            let projects = dd.filter { now.timeIntervalSince($0.lastAccessed ?? .distantPast) < DevContext.recentProjectDays * 86_400 }
                .filter { $0.workspacePath.hasPrefix("/") && !$0.workspacePath.hasPrefix("/var/folders/")
                    && !$0.workspacePath.hasPrefix("/private/var/folders/") }
                .map { URL(fileURLWithPath: $0.workspacePath).deletingLastPathComponent().path }
            let uniqueProjects = Array(Set(projects)).sorted()
            let builds = dd.filter { now.timeIntervalSince($0.lastAccessed ?? .distantPast) < DevContext.recentBuildDays * 86_400 }
                .map(\.derivedDataPath)
            return Guard(recentProjectDirs: uniqueProjects.filter { $0.count > 1 }, recentDerivedData: builds)
        }

        func blockReason(for rawPath: String) -> String? {
            let path = DevContext.normalize(rawPath)
            guard path.hasPrefix("/") else { return "Not an absolute path." }
            let comps = path.split(separator: "/")
            if comps.count < 3 { return "Too close to the top of the disk to delete safely." }
            let deniedPrefixes = ["/System/", "/usr/", "/bin/", "/sbin/", "/private/var/db/", "/Library/Apple/",
                                  "/private/var/vm/", home + "/Library/Mobile Documents/"]
            if deniedPrefixes.contains(where: { path.hasPrefix($0) }) { return "Part of macOS or iCloud Drive." }
            let protectedRoots = [home, home + "/Library", home + "/Documents", home + "/Desktop", home + "/Downloads",
                                  home + "/Pictures", home + "/Movies", home + "/Music", "/Applications", "/Library", "/Users"]
            if protectedRoots.contains(path) { return "Top-level folder." }
            for p in recentProjectDirs where path == p || p.hasPrefix(path + "/") || path.hasPrefix(p + "/") {
                return "Inside or containing a project you opened in Xcode in the last 30 days."
            }
            for d in recentDerivedData where path == d || d.hasPrefix(path + "/") {
                return "Build data for a project you used in Xcode this week."
            }
            if !FileManager.default.fileExists(atPath: path) { return "Doesn't exist (already gone?)." }
            return nil
        }
    }

    static func normalize(_ path: String) -> String {
        var p = (path as NSString).expandingTildeInPath
        if p.hasPrefix("/System/Volumes/Data/") { p = String(p.dropFirst("/System/Volumes/Data".count)) }
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    private static func display(_ path: String) -> String {
        let p = normalize(path)
        return p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p
    }

    private static func ago(_ d: Date?) -> String {
        guard let d else { return "never" }
        let days = Int(Date().timeIntervalSince(d) / 86_400)
        return days == 0 ? "today" : days == 1 ? "1 day ago" : "\(days) days ago"
    }

    /// The briefing sent with the first message of a conversation (and after every cleanup).
    static func collect(root: Node?, volumes: [VolumeInfo], scannedAt: Date?) -> String {
        var out: [String] = []
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        out.append("Now: \(df.string(from: Date()))  Home: \(home)")

        out.append("\n## Disks")
        for v in volumes {
            out.append("- \(v.name)\(v.isRoot ? " (startup)" : ""): \(Fmt.bytes(v.used)) used, \(Fmt.bytes(v.available)) free, \(Fmt.bytes(v.purgeable)) purgeable, \(Fmt.bytes(v.total)) total")
        }

        out.append("\n## Xcode")
        let xv = Shell.run("xcodebuild -version 2>/dev/null | head -1").output.trimmingCharacters(in: .whitespacesAndNewlines)
        if !xv.isEmpty { out.append(xv) }
        let dd = derivedData()
        out.append("DerivedData (most recently used first; folder → project it builds):")
        for d in dd.prefix(40) {
            out.append("- \(display(d.derivedDataPath)) → \(display(d.workspacePath)) · \(Fmt.bytes(d.size)) · last used \(ago(d.lastAccessed))")
        }
        if dd.isEmpty { out.append("- (none)") }

        let archives = home + "/Library/Developer/Xcode/Archives"
        if let days = try? FileManager.default.contentsOfDirectory(atPath: archives) {
            let sized = days.filter { !$0.hasPrefix(".") }.map { ($0, Scanner.quickSize(of: archives + "/" + $0)) }
            out.append("Archives: \(Fmt.bytes(sized.reduce(0) { $0 + $1.1 })) in \(sized.count) day folders (\(sized.sorted { $0.0 > $1.0 }.prefix(6).map { "\($0.0) \(Fmt.bytes($0.1))" }.joined(separator: ", ")))")
        }

        out.append("\n## Simulator runtimes (delete only via kind \"simruntime\")")
        let runtimes = SimRuntime.load()
        for r in runtimes {
            out.append("- \(r.title) id=\(r.id) · \(Fmt.bytes(r.size)) · last used \(ago(r.lastUsed))")
        }
        if runtimes.isEmpty { out.append("- (none)") }

        out.append("\n## Simulator devices (largest first)")
        out.append(contentsOf: simulatorDevices().prefix(25))

        if let root {
            out.append("\n## DanielDisk scan of \(root.name)\(scannedAt.map { " (\(ago($0)))" } ?? "")")
            out.append("Found \(Fmt.bytes(root.size)) in \(Fmt.count(root.fileCount)) files; \(root.restrictedCount) unreadable folders.")
            out.append("Largest folders (≥ 1 GB, up to 6 levels deep):")
            var big: [(String, Int64)] = []
            func walk(_ n: Node, _ depth: Int) {
                for c in n.children where c.isDirectory && c.size >= 1 << 30 {
                    big.append((c.path, c.size))
                    if depth < 6 { walk(c, depth + 1) }
                }
            }
            walk(root, 1)
            for (p, s) in big.sorted(by: { $0.1 > $1.1 }).prefix(90) {
                out.append("- \(Fmt.bytes(s))  \(display(p))")
            }
        } else {
            out.append("\n## Scan\nNo DanielDisk scan has been run yet; measure with du as needed.")
        }
        return out.joined(separator: "\n")
    }

    private static func simulatorDevices() -> [String] {
        let r = Shell.run("xcrun simctl list devices -j")
        guard let start = r.output.firstIndex(of: "{"),
              let data = String(r.output[start...]).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = json["devices"] as? [String: [[String: Any]]] else { return ["- (simctl unavailable)"] }
        let iso = ISO8601DateFormatter()
        var rows: [(Int64, String)] = []
        for (runtime, list) in devices {
            let rt = runtime.replacingOccurrences(of: "com.apple.CoreSimulator.SimRuntime.", with: "")
            for d in list {
                let size = ((d["dataPathSize"] as? NSNumber)?.int64Value ?? 0) + ((d["logPathSize"] as? NSNumber)?.int64Value ?? 0)
                let last = (d["lastBootedAt"] as? String).flatMap { iso.date(from: $0) }
                let avail = (d["isAvailable"] as? Bool) ?? true
                rows.append((size, "- \(d["name"] as? String ?? "?") [\(rt)] udid=\(d["udid"] as? String ?? "?") · \(Fmt.bytes(size)) · last booted \(ago(last))\(avail ? "" : " · UNAVAILABLE (runtime missing)")"))
            }
        }
        return rows.sorted { $0.0 > $1.0 }.map(\.1)
    }
}
