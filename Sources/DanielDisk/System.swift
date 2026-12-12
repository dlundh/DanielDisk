import Foundation
import AppKit

struct VolumeInfo: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let total: Int64
    let available: Int64
    let availableImportant: Int64
    let isRoot: Bool
    let isInternal: Bool

    var used: Int64 { max(0, total - available) }
    /// Space macOS can free on its own (caches, iCloud-evictable files, old snapshots).
    var purgeable: Int64 { max(0, availableImportant - available) }

    /// On the startup disk the user's data lives on the Data volume, not the sealed system snapshot.
    var scanPath: String {
        if isRoot, FileManager.default.fileExists(atPath: "/System/Volumes/Data") {
            return "/System/Volumes/Data"
        }
        return url.path
    }

    static func load() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeIsRootFileSystemKey,
            .volumeIsInternalKey, .volumeIsBrowsableKey,
        ]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                                         options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.volumeIsBrowsable ?? true,
                  let total = v.volumeTotalCapacity, total > 0 else { return nil }
            let avail = Int64(v.volumeAvailableCapacity ?? 0)
            return VolumeInfo(url: url,
                              name: v.volumeName ?? url.lastPathComponent,
                              total: Int64(total),
                              available: avail,
                              availableImportant: v.volumeAvailableCapacityForImportantUsage ?? avail,
                              isRoot: v.volumeIsRootFileSystem ?? false,
                              isInternal: v.volumeIsInternal ?? false)
        }
        .sorted { ($0.isRoot ? 0 : 1, $0.name) < ($1.isRoot ? 0 : 1, $1.name) }
    }
}

enum Shell {
    /// Runs a command through a login zsh so Homebrew, docker, xcrun etc. are on PATH.
    @discardableResult
    static func run(_ command: String) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", command]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Runs a command as root after the standard macOS admin password prompt.
    static func runAsAdmin(_ command: String) -> (ok: Bool, output: String) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            return (false, (error[NSAppleScript.errorMessage] as? String) ?? "Failed")
        }
        return (true, result?.stringValue ?? "")
    }
}

enum Snapshots {
    /// Local Time Machine snapshots, e.g. "2026-12-11-101010".
    static func timeMachine(volume: String = "/") -> [String] {
        let out = Shell.run("/usr/bin/tmutil listlocalsnapshots \(shellQuote(volume))").output
        return out.split(separator: "\n").compactMap { line in
            let s = String(line)
            guard let r = s.range(of: "com.apple.TimeMachine.") else { return nil }
            return s[r.upperBound...].replacingOccurrences(of: ".local", with: "")
        }
    }

    static func deleteTimeMachine(_ dates: [String]) -> (ok: Bool, output: String) {
        guard !dates.isEmpty else { return (true, "") }
        let cmd = dates.map { "/usr/bin/tmutil deletelocalsnapshots \($0)" }.joined(separator: "; ")
        return Shell.runAsAdmin(cmd)
    }
}

enum Permissions {
    /// Folders that macOS hides from apps without Full Disk Access.
    static var hasFullDiskAccess: Bool {
        let probe = NSHomeDirectory() + "/Library/Safari"
        return (try? FileManager.default.contentsOfDirectory(atPath: probe)) != nil
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}

func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
