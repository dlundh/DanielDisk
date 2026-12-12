import Foundation
import AppKit
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    enum Phase { case home, scanning, results }

    @Published var phase: Phase = .home
    @Published var volumes: [VolumeInfo] = VolumeInfo.load()
    @Published var root: Node?
    @Published var focus: Node?
    @Published var hovered: Node?
    @Published var scannedVolume: VolumeInfo?
    @Published var scanSeconds: Double = 0
    @Published var scannedAt: Date?
    @Published var showAssistant = false

    @Published var progressFiles = 0
    @Published var progressBytes: Int64 = 0
    @Published var progressPath = ""

    @Published var collector: [Node] = []
    @Published var treeVersion = 0
    @Published var previewURL: URL?
    @Published var lastError: String?

    private var backStack: [Node] = []
    private var forwardStack: [Node] = []
    private var progress: ScanProgress?
    private var timer: Timer?

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var canGoUp: Bool { focus?.parent != nil }

    // MARK: Scanning

    func refreshVolumes() { volumes = VolumeInfo.load() }

    func scan(volume: VolumeInfo) {
        scannedVolume = volume
        startScan(path: volume.scanPath, name: volume.name)
    }

    func scanFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan"
        panel.message = "Choose a folder to scan"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        scannedVolume = nil
        startScan(path: url.path, name: url.lastPathComponent)
    }

    func startScan(path: String, name: String) {
        cancelScan()
        collector = []
        root = nil
        focus = nil
        backStack = []
        forwardStack = []
        progressFiles = 0
        progressBytes = 0
        progressPath = path
        phase = .scanning

        let prog = ScanProgress()
        progress = prog
        let started = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            let s = prog.snapshot()
            Task { @MainActor in
                self?.progressFiles = s.files
                self?.progressBytes = s.bytes
                self?.progressPath = s.current
            }
        }

        Task.detached(priority: .userInitiated) {
            let result = Scanner(progress: prog).scan(path: path, displayName: name)
            await MainActor.run {
                guard self.progress === prog else { return }
                self.timer?.invalidate()
                self.timer = nil
                if prog.cancelled {
                    self.phase = .home
                    return
                }
                self.scanSeconds = Date().timeIntervalSince(started)
                self.scannedAt = Date()
                self.root = result
                self.focus = result
                self.treeVersion += 1
                self.refreshVolumes()
                if let v = self.scannedVolume {
                    self.scannedVolume = self.volumes.first { $0.id == v.id } ?? v
                }
                self.phase = .results
            }
        }
    }

    func cancelScan() {
        progress?.cancelled = true
        timer?.invalidate()
        timer = nil
    }

    func goHome() {
        cancelScan()
        progress = nil
        root = nil
        focus = nil
        collector = []
        refreshVolumes()
        phase = .home
    }

    func rescan() {
        guard let root, let base = root.basePath else { return }
        startScan(path: base, name: root.name)
    }

    // MARK: Navigation

    func drill(into node: Node) {
        guard node.isDirectory, !node.children.isEmpty, node !== focus else { return }
        if let focus { backStack.append(focus) }
        forwardStack.removeAll()
        focus = node
        hovered = nil
    }

    func goUp() {
        guard let parent = focus?.parent else { return }
        drill(into: parent)
    }

    func goBack() {
        guard let prev = backStack.popLast() else { return }
        if let focus { forwardStack.append(focus) }
        focus = prev
        hovered = nil
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        if let focus { backStack.append(focus) }
        focus = next
        hovered = nil
    }

    func node(atPath path: String) -> Node? {
        guard let root, let base = root.basePath else { return nil }
        guard path.hasPrefix(base) else { return nil }
        let rest = path.dropFirst(base.count).split(separator: "/")
        var n: Node? = root
        for comp in rest { n = n?.child(named: String(comp)) }
        return n
    }

    // MARK: Actions

    func reveal(_ node: Node) {
        NSWorkspace.shared.activateFileViewerSelecting([node.isAggregate ? node.parent!.url : node.url])
    }

    func quickLook(_ node: Node) {
        guard !node.isAggregate else { return }
        previewURL = node.url
    }

    func copyPath(_ node: Node) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(node.isAggregate ? node.parent!.path : node.path, forType: .string)
    }

    // MARK: Collector

    var collectedSize: Int64 { collector.reduce(0) { $0 + $1.size } }

    func isCollected(_ node: Node) -> Bool {
        collector.contains { $0 === node || node.isDescendant(of: $0) }
    }

    func collect(_ node: Node) {
        guard node.canCollect, !isCollected(node) else { return }
        // A folder replaces anything already collected inside it.
        collector.removeAll { $0.isDescendant(of: node) }
        collector.append(node)
    }

    func collect(path: String) {
        if let n = node(atPath: path) { collect(n) }
    }

    func uncollect(_ node: Node) {
        collector.removeAll { $0 === node }
    }

    /// Deletes everything in the collector. Returns the names that could not be removed.
    func deleteCollected(permanently: Bool) -> [String] {
        var failed: [String] = []
        let fm = FileManager.default
        for node in collector {
            do {
                if permanently {
                    try fm.removeItem(at: node.url)
                } else {
                    try fm.trashItem(at: node.url, resultingItemURL: nil)
                }
                detach(node)
            } catch {
                failed.append("\(node.name): \(AppModel.whyNotDeletable(node.path, error: error))")
            }
        }
        collector.removeAll()
        treeVersion += 1
        refreshVolumes()
        if let v = scannedVolume { scannedVolume = volumes.first { $0.id == v.id } ?? v }
        return failed
    }

    /// Plain-language reason a delete failed, with the right tool when there is one.
    nonisolated static func whyNotDeletable(_ path: String, error: Error) -> String {
        let normalized = path.replacingOccurrences(of: "/System/Volumes/Data", with: "")
        if normalized.hasPrefix(SimRuntime.assetsPath) || normalized.contains("/CoreSimulator/Volumes/") {
            return "Simulator runtime, protected by macOS. Use Quick Wins › Simulator runtimes."
        }
        var st = stat()
        if lstat(path, &st) == 0 {
            if st.st_flags & UInt32(SF_RESTRICTED) != 0 {
                return "Protected by System Integrity Protection. macOS manages this folder; not even an administrator can delete it."
            }
            if st.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE) != 0 {
                return "Locked (immutable flag). Unlock it in Finder › Get Info first."
            }
            if st.st_uid != getuid() {
                let owner = getpwuid(st.st_uid).map { String(cString: $0.pointee.pw_name) } ?? "uid \(st.st_uid)"
                return "Owned by \(owner). Deleting it needs administrator rights."
            }
        }
        if normalized.hasPrefix("/System/") || normalized.hasPrefix("/usr/") || normalized.hasPrefix("/bin/") || normalized.hasPrefix("/sbin/") {
            return "Part of macOS, protected by System Integrity Protection."
        }
        return (error as NSError).localizedFailureReason ?? error.localizedDescription
    }

    /// Drops a path the assistant cleaned up from the current scan so the chart stays accurate.
    func removeFromTree(path: String) {
        let candidates = [path, "/System/Volumes/Data" + path]
        guard let node = candidates.lazy.compactMap({ self.node(atPath: $0) }).first, node.parent != nil else { return }
        detach(node)
        treeVersion += 1
    }

    private func detach(_ node: Node) {
        guard let parent = node.parent else { return }
        parent.children.removeAll { $0 === node }
        var a: Node? = parent
        while let x = a {
            x.size -= node.size
            x.fileCount -= node.fileCount
            a = x.parent
        }
        if let focus, focus === node || focus.isDescendant(of: node) {
            self.focus = parent
        }
        backStack.removeAll { $0 === node || $0.isDescendant(of: node) }
        forwardStack.removeAll { $0 === node || $0.isDescendant(of: node) }
        if let h = hovered, h === node || h.isDescendant(of: node) { hovered = nil }
    }
}
