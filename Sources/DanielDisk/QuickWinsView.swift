import SwiftUI
import AppKit

/// Known places where caches and build output pile up.
struct QuickWin: Identifiable {
    enum Cleanup {
        case trashContents          // move everything inside the folder to the Trash
        case command(String)        // run a tool's own cleanup command
        case emptyTrash
        case revealOnly             // worth a look, but a human should decide
        case simRuntimes            // opens the simulator runtime manager
    }

    let id: String
    let title: String
    let detail: String
    let path: String
    let cleanup: Cleanup

    var cleanupLabel: String {
        switch cleanup {
        case .trashContents: return "Move contents to Trash"
        case .command(let c): return "Run: \(c)"
        case .emptyTrash: return "Empty Trash"
        case .revealOnly: return "Review in Finder"
        case .simRuntimes: return "Manage…"
        }
    }

    static var all: [QuickWin] {
        let h = NSHomeDirectory()
        return [
            QuickWin(id: "trash", title: "Trash", detail: "Files in the Trash still take up disk space.",
                     path: h + "/.Trash", cleanup: .emptyTrash),
            QuickWin(id: "deriveddata", title: "Xcode DerivedData", detail: "Build intermediates. Xcode rebuilds them as needed.",
                     path: h + "/Library/Developer/Xcode/DerivedData", cleanup: .trashContents),
            QuickWin(id: "devicesupport", title: "Xcode device support", detail: "Debug symbols for every iOS version a device has run.",
                     path: h + "/Library/Developer/Xcode/iOS DeviceSupport", cleanup: .trashContents),
            QuickWin(id: "simruntimes", title: "Simulator runtimes", detail: "iOS/watchOS/tvOS runtimes, ~8 GB each. Protected by macOS; removed through Xcode's tools.",
                     path: SimRuntime.assetsPath, cleanup: .simRuntimes),
            QuickWin(id: "simulators", title: "Simulator devices", detail: "Removes simulator devices whose runtime is no longer installed.",
                     path: h + "/Library/Developer/CoreSimulator", cleanup: .command("xcrun simctl delete unavailable")),
            QuickWin(id: "archives", title: "Xcode Archives", detail: "Old app archives. Keep the ones you may need for crash symbols.",
                     path: h + "/Library/Developer/Xcode/Archives", cleanup: .revealOnly),
            QuickWin(id: "caches", title: "App caches", detail: "~/Library/Caches. Apps recreate what they need.",
                     path: h + "/Library/Caches", cleanup: .trashContents),
            QuickWin(id: "brew", title: "Homebrew", detail: "Old downloads and outdated versions.",
                     path: h + "/Library/Caches/Homebrew", cleanup: .command("brew cleanup --prune=all")),
            QuickWin(id: "npm", title: "npm cache", detail: "Downloaded package tarballs.",
                     path: h + "/.npm", cleanup: .command("npm cache clean --force")),
            QuickWin(id: "yarn", title: "Yarn cache", detail: "Downloaded package tarballs.",
                     path: h + "/Library/Caches/Yarn", cleanup: .command("yarn cache clean")),
            QuickWin(id: "nuget", title: "NuGet packages", detail: "Global package folder for .NET restores.",
                     path: h + "/.nuget/packages", cleanup: .command("dotnet nuget locals all --clear")),
            QuickWin(id: "gradle", title: "Gradle caches", detail: "Dependency and build caches for Android/Java.",
                     path: h + "/.gradle/caches", cleanup: .trashContents),
            QuickWin(id: "pods", title: "CocoaPods cache", detail: "Downloaded pods.",
                     path: h + "/Library/Caches/CocoaPods", cleanup: .command("pod cache clean --all")),
            QuickWin(id: "conda", title: "Conda packages", detail: "Cached package tarballs and unused packages.",
                     path: h + "/miniconda3/pkgs", cleanup: .command("conda clean --all -y")),
            QuickWin(id: "docker", title: "Docker Desktop", detail: "Unused images, containers and build cache.",
                     path: h + "/Library/Containers/com.docker.docker", cleanup: .command("docker system prune -af")),
            QuickWin(id: "orbstack", title: "OrbStack", detail: "Unused images, containers and build cache.",
                     path: h + "/Library/Group Containers/HUAQ24HBR6.dev.orbstack", cleanup: .command("docker system prune -af")),
            QuickWin(id: "ollama", title: "Ollama models", detail: "Downloaded LLM weights. Remove models with `ollama rm`.",
                     path: h + "/.ollama/models", cleanup: .revealOnly),
            QuickWin(id: "iosbackups", title: "iPhone/iPad backups", detail: "Local device backups.",
                     path: h + "/Library/Application Support/MobileSync/Backup", cleanup: .revealOnly),
        ].filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

struct QuickWinsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var items: [QuickWin] = QuickWin.all
    @State private var sizes: [String: Int64] = [:]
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
            Text("Caches and build output that are safe to clear. Each one asks before doing anything.")
                .font(.callout).foregroundStyle(.secondary)

            List(sortedItems) { item in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.headline)
                        Text(item.detail).font(.caption).foregroundStyle(.secondary)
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
                    .help("Reveal in Finder")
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
        .frame(width: 680, height: 600)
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
            if let item = confirm { Text(item.path) }
        }
    }

    /// The runtime folder is unreadable without root, so ask simctl for the sizes instead.
    nonisolated static func runtimeTotal() -> Int64 {
        SimRuntime.load().reduce(0) { $0 + $1.size }
    }

    private var sortedItems: [QuickWin] {
        items.sorted { (sizes[$0.id] ?? -1) > (sizes[$1.id] ?? -1) }
    }

    private func measureAll() async {
        await withTaskGroup(of: (String, Int64).self) { group in
            for item in items {
                let path = item.path
                if case .simRuntimes = item.cleanup {
                    group.addTask { (item.id, QuickWinsView.runtimeTotal()) }
                } else {
                    group.addTask { (item.id, Scanner.quickSize(of: path)) }
                }
            }
            for await (id, size) in group { sizes[id] = size }
        }
    }

    private func run(_ item: QuickWin) {
        busy.insert(item.id)
        Task {
            let log: String = await Task.detached { () -> String in
                switch item.cleanup {
                case .trashContents:
                    let fm = FileManager.default
                    let base = URL(fileURLWithPath: item.path)
                    let kids = (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
                    var failed = 0
                    for k in kids { do { try fm.trashItem(at: k, resultingItemURL: nil) } catch { failed += 1 } }
                    return "Moved \(kids.count - failed) items to the Trash" + (failed > 0 ? " (\(failed) in use or protected)" : "") + ". Empty the Trash to free the space."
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
            let path = item.path
            sizes[item.id] = await Task.detached { Scanner.quickSize(of: path) }.value
            if let trash = items.first(where: { $0.id == "trash" }) {
                let tp = trash.path
                sizes["trash"] = await Task.detached { Scanner.quickSize(of: tp) }.value
            }
        }
    }
}
