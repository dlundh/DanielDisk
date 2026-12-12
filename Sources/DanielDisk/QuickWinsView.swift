import SwiftUI
import AppKit

/// Known places where caches and build output pile up.
struct QuickWin: Identifiable {
    enum Cleanup {
        case trashTargets           // move the folders QuickWin.targets(...) picks to the Trash
        case command(String)        // run a tool's own cleanup command
        case emptyTrash
        case revealOnly             // worth a look, but a human should decide
        case simRuntimes            // opens the simulator runtime manager
    }

    enum Risk {
        case safe       // rebuildable; worst case is a re-download or a slower next build
        case caution    // has side effects worth knowing about
        case permanent  // can't be undone

        var label: String {
            switch self {
            case .safe: return "SAFE"
            case .caution: return "CAUTION"
            case .permanent: return "PERMANENT"
            }
        }
        var color: Color {
            switch self {
            case .safe: return .green
            case .caution: return .orange
            case .permanent: return .red
            }
        }
    }

    let id: String
    let title: String
    let detail: String
    let path: String
    let cleanup: Cleanup
    let risk: Risk
    /// What actually happens, in one line: side effects or what is kept.
    let note: String

    var cleanupLabel: String {
        switch cleanup {
        case .trashTargets: return "Move to Trash"
        case .command(let c): return "Run: \(c)"
        case .emptyTrash: return "Empty Trash permanently"
        case .revealOnly: return "Review in Finder"
        case .simRuntimes: return "Manage…"
        }
    }

    static var all: [QuickWin] {
        let h = NSHomeDirectory()
        return [
            QuickWin(id: "trash", title: "Trash", detail: "Files in the Trash still take up disk space.",
                     path: h + "/.Trash", cleanup: .emptyTrash, risk: .permanent,
                     note: "Everything in the Trash is deleted for good."),
            QuickWin(id: "deriveddata", title: "Xcode DerivedData (old projects)",
                     detail: "Build output for projects you haven't opened in Xcode for 30+ days.",
                     path: h + "/Library/Developer/Xcode/DerivedData", cleanup: .trashTargets, risk: .safe,
                     note: "Keeps build data for recently used projects and Xcode's shared module caches."),
            QuickWin(id: "devicesupport", title: "Xcode device support",
                     detail: "Debug symbols for every iOS version a connected device has run.",
                     path: h + "/Library/Developer/Xcode/iOS DeviceSupport", cleanup: .trashTargets, risk: .safe,
                     note: "Xcode copies symbols again the next time a device connects (takes a few minutes)."),
            QuickWin(id: "simruntimes", title: "Simulator runtimes",
                     detail: "iOS/watchOS/tvOS runtimes, ~8 GB each. Protected by macOS; removed through Xcode's tools.",
                     path: SimRuntime.assetsPath, cleanup: .simRuntimes, risk: .safe,
                     note: "Runtimes used in the last 30 days and the newest one per platform can't be selected."),
            QuickWin(id: "simulators", title: "Simulator devices (orphaned)",
                     detail: "Simulator devices whose runtime is no longer installed.",
                     path: h + "/Library/Developer/CoreSimulator", cleanup: .command("xcrun simctl delete unavailable"), risk: .safe,
                     note: "Only devices that can no longer boot are removed. Working simulators are untouched."),
            QuickWin(id: "archives", title: "Xcode Archives",
                     detail: "App archives you built for distribution.",
                     path: h + "/Library/Developer/Xcode/Archives", cleanup: .revealOnly, risk: .caution,
                     note: "Contain the dSYMs needed to read crash reports from released builds. Review by hand."),
            QuickWin(id: "caches", title: "App caches",
                     detail: "~/Library/Caches for apps that aren't running.",
                     path: h + "/Library/Caches", cleanup: .trashTargets, risk: .caution,
                     note: "Skips running apps, macOS's own caches, and apps that keep offline data there (Spotify, Steam…). Apps rebuild the rest, so first launches may be slower."),
            QuickWin(id: "brew", title: "Homebrew", detail: "Old downloads and outdated versions.",
                     path: h + "/Library/Caches/Homebrew", cleanup: .command("brew cleanup --prune=all"), risk: .safe,
                     note: "Installed formulae and casks stay; only old versions and downloads go."),
            QuickWin(id: "npm", title: "npm cache", detail: "Downloaded package tarballs.",
                     path: h + "/.npm", cleanup: .command("npm cache clean --force"), risk: .safe,
                     note: "Next install re-downloads packages. Projects' node_modules are untouched."),
            QuickWin(id: "yarn", title: "Yarn cache", detail: "Downloaded package tarballs.",
                     path: h + "/Library/Caches/Yarn", cleanup: .command("yarn cache clean"), risk: .safe,
                     note: "Next install re-downloads packages."),
            QuickWin(id: "nuget", title: "NuGet download cache", detail: "HTTP cache of .NET package downloads.",
                     path: h + "/.local/share/NuGet/http-cache", cleanup: .command("dotnet nuget locals http-cache --clear"), risk: .safe,
                     note: "The global packages folder your builds use is kept, so restores still work offline and with private feeds."),
            QuickWin(id: "gradle", title: "Gradle caches", detail: "Dependency and build caches for Android/Java.",
                     path: h + "/.gradle/caches", cleanup: .trashTargets, risk: .safe,
                     note: "Next Gradle build re-downloads dependencies and is slower."),
            QuickWin(id: "pods", title: "CocoaPods cache", detail: "Downloaded pods.",
                     path: h + "/Library/Caches/CocoaPods", cleanup: .command("pod cache clean --all"), risk: .safe,
                     note: "Projects' Pods folders are untouched; pod install re-downloads as needed."),
            QuickWin(id: "conda", title: "Conda packages", detail: "Cached package tarballs and unused packages.",
                     path: h + "/miniconda3/pkgs", cleanup: .command("conda clean --all -y"), risk: .safe,
                     note: "Environments are kept; only packages no environment uses are removed."),
            QuickWin(id: "docker", title: "Docker build cache", detail: "Docker Desktop build cache and dangling images.",
                     path: h + "/Library/Containers/com.docker.docker",
                     cleanup: .command("docker builder prune -af && docker image prune -f"), risk: .safe,
                     note: "Containers (running or stopped), tagged images and volumes are kept."),
            QuickWin(id: "orbstack", title: "OrbStack build cache", detail: "OrbStack build cache and dangling images.",
                     path: h + "/Library/Group Containers/HUAQ24HBR6.dev.orbstack",
                     cleanup: .command("docker builder prune -af && docker image prune -f"), risk: .safe,
                     note: "Containers (running or stopped), tagged images and volumes are kept."),
            QuickWin(id: "ollama", title: "Ollama models", detail: "Downloaded LLM weights. Remove models with `ollama rm`.",
                     path: h + "/.ollama/models", cleanup: .revealOnly, risk: .caution,
                     note: "Large re-downloads if you need a model again. Review by hand."),
            QuickWin(id: "iosbackups", title: "iPhone/iPad backups", detail: "Local device backups.",
                     path: h + "/Library/Application Support/MobileSync/Backup", cleanup: .revealOnly, risk: .caution,
                     note: "May be the only copy of a device's data. Manage in Finder › your device."),
        ].filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Cache folders that hold data people would miss (offline media, game downloads, the Claude CLI itself),
    /// or that have their own Quick Win entry and would otherwise be counted twice.
    static let cacheKeep: Set<String> = [
        "com.spotify.client", "Steam", "com.valvesoftware.steam", "claude-cli-nodejs",
        "Homebrew", "Yarn", "CocoaPods", "com.docker.docker", "JetBrains", "Google",
    ]

    /// True if the folder or anything directly inside it changed after `date`: the cache is in active use.
    nonisolated static func recentlyModified(_ path: String, since date: Date) -> Bool {
        let fm = FileManager.default
        func mtime(_ p: String) -> Date? { (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date }
        if let m = mtime(path), m > date { return true }
        let kids = (try? fm.contentsOfDirectory(atPath: path)) ?? []
        return kids.prefix(500).contains { (mtime(path + "/" + $0) ?? .distantPast) > date }
    }

    /// The folders a .trashTargets item would move to the Trash, plus a note about what it keeps.
    nonisolated static func targets(for id: String, path: String, runningBundleIDs: Set<String>) -> (paths: [String], kept: [String]) {
        let fm = FileManager.default
        let children = ((try? fm.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") }
        switch id {
        case "deriveddata":
            let cutoff = Date().addingTimeInterval(-DevContext.recentProjectDays * 86_400)
            var paths: [String] = []
            var kept: [String] = []
            for d in DevContext.derivedData(measure: false) {
                let name = (d.derivedDataPath as NSString).lastPathComponent
                if name.hasSuffix(".noindex") || name.hasPrefix("SDK") { continue } // shared by every project
                if (d.lastAccessed ?? .distantPast) >= cutoff {
                    let project = (d.workspacePath as NSString).lastPathComponent
                    kept.append(project.hasPrefix("(") ? name : project)
                } else {
                    paths.append(d.derivedDataPath)
                }
            }
            return (paths, Array(Set(kept)).sorted())
        case "caches":
            // Names running apps go by: bundle IDs plus their app names, e.g. "brave" matches BraveSoftware.
            let appTokens = Set(runningBundleIDs.flatMap { id -> [String] in
                // "com.brave.Browser" → brave, browser; "app.brave" → brave
                id.split(separator: ".").dropFirst().map { String($0).lowercased() }
            }.filter { $0.count >= 4 })
            let dayAgo = Date().addingTimeInterval(-86_400)
            var paths: [String] = []
            var kept: [String] = []
            for c in children {
                let full = path + "/" + c
                if c.hasPrefix("com.apple.") || cacheKeep.contains(c) { continue }
                let lower = c.lowercased()
                if runningBundleIDs.contains(c) || appTokens.contains(where: { lower.contains($0) }) {
                    kept.append(c)
                    continue
                }
                if recentlyModified(full, since: dayAgo) {
                    kept.append(c)
                    continue
                }
                paths.append(full)
            }
            return (paths, kept.sorted())
        default:
            return (children.map { path + "/" + $0 }, [])
        }
    }
}

struct QuickWinsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var assistant: AssistantModel
    @State private var items: [QuickWin] = QuickWin.all
    @State private var sizes: [String: Int64] = [:]
    @State private var keptNotes: [String: String] = [:]
    @State private var busy: Set<String> = []
    @State private var confirm: QuickWin?
    @State private var output: String?
    @State private var showRuntimes = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Quick Wins").font(.title2.bold())
                Spacer()
                if sizes.count < items.count { ProgressView().controlSize(.small) }
                Text("Total \(Fmt.bytes(sizes.values.reduce(0, +)))").monospacedDigit().foregroundStyle(.secondary)
            }
            Text("Caches and build output that can be rebuilt. Each one asks before doing anything; use ✨ to have the assistant check an item against your current projects first.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List(sortedItems) { item in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(item.title).font(.headline)
                            Text(item.risk.label)
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(item.risk.color.opacity(0.22)))
                                .foregroundStyle(item.risk.color)
                        }
                        Text(item.detail).font(.caption).foregroundStyle(.secondary)
                        Text(item.note).font(.caption).foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let kept = keptNotes[item.id] {
                            Label(kept, systemImage: "lock.fill").font(.caption).foregroundStyle(.green)
                        }
                    }
                    Spacer()
                    if let s = sizes[item.id] {
                        Text(Fmt.bytes(s)).monospacedDigit()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .buttonStyle(.borderless)
                    .help("Reveal in Finder")
                    Button { review(item) } label: { Image(systemName: "sparkles") }
                        .buttonStyle(.borderless)
                        .help("Ask the assistant to check this against your current projects")
                    if case .revealOnly = item.cleanup {
                        EmptyView()
                    } else if case .simRuntimes = item.cleanup {
                        Button("Manage…") { showRuntimes = true }
                    } else {
                        Button(busy.contains(item.id) ? "Cleaning…" : "Clean") { confirm = item }
                            .disabled(busy.contains(item.id) || (sizes[item.id] ?? 0) == 0)
                    }
                }
                .padding(.vertical, 4)
            }
            .listStyle(.inset)

            if let output {
                ScrollView {
                    Text(output).font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                .frame(maxHeight: 90)
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 760, height: 640)
        .task { await measureAll() }
        .sheet(isPresented: $showRuntimes) {
            SimRuntimesView {
                Task { sizes["simruntimes"] = await Task.detached { QuickWinsView.runtimeTotal() }.value }
            }
        }
        .confirmationDialog(confirm.map { "Clean \($0.title)?" } ?? "",
                            isPresented: .constant(confirm != nil), titleVisibility: .visible) {
            if let item = confirm {
                Button(item.cleanupLabel, role: .destructive) { run(item); confirm = nil }
            }
            Button("Cancel", role: .cancel) { confirm = nil }
        } message: {
            if let item = confirm { Text(item.note) }
        }
    }

    /// The runtime folder is unreadable without root, so ask simctl for the sizes instead.
    nonisolated static func runtimeTotal() -> Int64 {
        SimRuntime.load().reduce(0) { $0 + $1.size }
    }

    private var sortedItems: [QuickWin] {
        items.sorted { (sizes[$0.id] ?? -1) > (sizes[$1.id] ?? -1) }
    }

    /// Bundle IDs of running apps plus their names (lowercased, no spaces), so caches named after
    /// either are recognised as in use.
    private var runningBundleIDs: Set<String> {
        var s = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { s.insert(id) }
            for word in (app.localizedName ?? "").lowercased().split(separator: " ") where word.count >= 4 {
                s.insert("app." + word)
            }
        }
        return s
    }

    private func review(_ item: QuickWin) {
        let prompt = """
        Before I use Quick Wins › "\(item.title)" (\(item.path)), check it against my setup. \
        What's in there, what would be removed, and could any of it affect projects or tools I've used recently? \
        If parts are safe, propose exactly those.
        """
        dismiss()
        model.showAssistant = true
        assistant.send(prompt)
    }

    private func measureAll() async {
        let running = runningBundleIDs
        await withTaskGroup(of: (String, Int64, String?).self) { group in
            for item in items {
                let path = item.path
                let id = item.id
                switch item.cleanup {
                case .simRuntimes:
                    group.addTask { (id, QuickWinsView.runtimeTotal(), nil) }
                case .trashTargets:
                    group.addTask {
                        let t = QuickWin.targets(for: id, path: path, runningBundleIDs: running)
                        let size = t.paths.reduce(Int64(0)) { $0 + Scanner.quickSize(of: $1) }
                        let note: String? = t.kept.isEmpty ? nil : (id == "caches"
                        ? "Keeps \(t.kept.count) caches in use (open apps or used today)"
                        : "Keeps: " + t.kept.prefix(6).joined(separator: ", ") + (t.kept.count > 6 ? " +\(t.kept.count - 6) more" : ""))
                        return (id, size, note)
                    }
                default:
                    group.addTask { (id, Scanner.quickSize(of: path), nil) }
                }
            }
            for await (id, size, note) in group {
                sizes[id] = size
                keptNotes[id] = note
            }
        }
    }

    private func run(_ item: QuickWin) {
        busy.insert(item.id)
        let running = runningBundleIDs
        Task {
            let log: String = await Task.detached { () -> String in
                switch item.cleanup {
                case .trashTargets:
                    let fm = FileManager.default
                    let targets = QuickWin.targets(for: item.id, path: item.path, runningBundleIDs: running).paths
                    var failed = 0
                    for t in targets { do { try fm.trashItem(at: URL(fileURLWithPath: t), resultingItemURL: nil) } catch { failed += 1 } }
                    return "Moved \(targets.count - failed) items to the Trash"
                        + (failed > 0 ? " (\(failed) in use or protected)" : "") + ". Empty the Trash to free the space."
                case .command(let c):
                    let r = Shell.run(c)
                    return "$ \(c)\n" + r.output.suffix(4000)
                case .emptyTrash:
                    let r = Shell.run("osascript -e 'tell application \"Finder\" to empty trash'")
                    return r.status == 0 ? "Trash emptied." : r.output
                case .revealOnly, .simRuntimes:
                    return ""
                }
            }.value
            output = log
            busy.remove(item.id)
            model.refreshVolumes()
            await measureAll()
        }
    }
}
