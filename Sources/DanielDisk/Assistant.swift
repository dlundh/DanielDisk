import Foundation
import SwiftUI

// MARK: - Cleanup proposals

/// One thing the assistant suggests removing. Parsed from a ```danieldisk-cleanup JSON block.
struct ProposalItem: Codable, Identifiable {
    var id = UUID()
    var title: String?
    var path: String?
    var kind: String            // "trash" | "simruntime" | "command"
    var runtime_id: String?
    var command: String?
    var size_bytes: Int64?
    var reason: String?
    var risk: String?           // "safe" | "review"
    var blocked: String?        // set by the app, never by the model

    enum CodingKeys: String, CodingKey {
        case title, path, kind, runtime_id, command, size_bytes, reason, risk
    }

    var label: String {
        if let title, !title.isEmpty { return title }
        if let path { return (path as NSString).lastPathComponent }
        return command ?? runtime_id ?? kind
    }
}

private struct ProposalPayload: Codable {
    var summary: String?
    var items: [ProposalItem]
}

@MainActor
final class Proposal: ObservableObject, Identifiable {
    enum State: Equatable { case pending, running, done(String) }
    let id = UUID()
    let summary: String?
    @Published var items: [ProposalItem]
    @Published var selected: Set<UUID>
    @Published var state: State = .pending
    @Published var skipTrash = false

    init(summary: String?, items: [ProposalItem]) {
        self.summary = summary
        self.items = items
        self.selected = Set(items.filter { $0.blocked == nil && ($0.risk ?? "safe") == "safe" }.map(\.id))
    }

    var selectedSize: Int64 {
        items.filter { selected.contains($0.id) }.reduce(0) { $0 + ($1.size_bytes ?? 0) }
    }
}

/// Cleanup commands the app will run on the assistant's behalf. Anything else is refused.
enum CommandAllowlist {
    static let exact: Set<String> = [
        "xcrun simctl delete unavailable",
        "brew cleanup --prune=all", "brew cleanup",
        "npm cache clean --force", "yarn cache clean", "pnpm store prune",
        "dotnet nuget locals http-cache --clear", "pod cache clean --all",
        "conda clean --all -y", "pip cache purge", "pip3 cache purge",
        "docker builder prune -af", "docker image prune -f", "docker image prune -af",
        "go clean -modcache", "gem cleanup",
    ]

    static func allows(_ command: String) -> Bool {
        let c = command.trimmingCharacters(in: .whitespaces)
        if exact.contains(c) { return true }
        // Individual simulator devices: xcrun simctl delete <UDID>
        return c.range(of: #"^xcrun simctl delete [0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"#,
                       options: .regularExpression) != nil
    }
}

// MARK: - Chat

enum ChatKind {
    case user(String)
    case assistant(String)
    case tool(String)
    case status(String)
    case error(String)
    case proposal(Proposal)
}

struct ChatItem: Identifiable {
    let id = UUID()
    var kind: ChatKind
}

@MainActor
final class AssistantModel: ObservableObject {
    @Published var items: [ChatItem] = []
    @Published var running = false
    @Published var draft = ""
    weak var app: AppModel?

    private var sessionID: String?
    private var needsContext = true
    private var pendingReport: String?
    private var process: Process?
    private var lineBuffer = Data()
    private var stderrTail = ""
    private var gotResult = false

    static let claudePath: String? = {
        let h = NSHomeDirectory()
        let candidates = [h + "/.local/bin/claude", h + "/.claude/local/claude", "/opt/homebrew/bin/claude",
                          "/usr/local/bin/claude", h + "/.npm-global/bin/claude"]
        if let p = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return p }
        let found = Shell.run("command -v claude").output.trimmingCharacters(in: .whitespacesAndNewlines)
        return found.hasPrefix("/") ? found : nil
    }()

    static let readOnlyTools = [
        "Read", "Glob", "Grep", "LS",
        "Bash(du:*)", "Bash(ls:*)", "Bash(stat:*)", "Bash(df:*)", "Bash(file:*)", "Bash(mdls:*)",
        "Bash(plutil -p:*)", "Bash(defaults read:*)", "Bash(tmutil listlocalsnapshots:*)",
        "Bash(xcrun simctl list:*)", "Bash(xcrun simctl runtime list:*)", "Bash(xcodebuild -version:*)",
        "Bash(sort:*)", "Bash(head:*)", "Bash(tail:*)", "Bash(wc:*)",
    ]
    static let blockedTools = ["Write", "Edit", "MultiEdit", "NotebookEdit", "WebFetch", "WebSearch", "Task"]

    static let systemPrompt = """
    You are the storage assistant built into DanielDisk, a disk space app for macOS. The user may develop \
    apps in Xcode. Help them free space without disrupting their work.

    How you work:
    - Each conversation starts with a <context> briefing: disks, Xcode DerivedData mapped to projects with \
    last-used dates, simulator runtimes and devices, archives, and the largest folders from the latest scan.
    - Investigate with your read-only tools (du, ls, stat, plutil -p, mdls, xcrun simctl list, Read, Glob, Grep). \
    Measure with `du -sh` (or `du -sk` for exact bytes) before quoting a size.
    - You cannot delete or modify anything yourself. To suggest cleanup, end your reply with ONE fenced block \
    whose language is `danieldisk-cleanup`, containing JSON:
      {"summary": "...", "items": [{"title": "...", "kind": "trash", "path": "/abs/path", "size_bytes": 123, \
    "reason": "...", "risk": "safe"}]}
      kind "trash": a file/folder to remove (absolute path). kind "simruntime": a simulator runtime, give \
    "runtime_id" from the context. kind "command": a tool's own cleanup command, only one of: \
    \(CommandAllowlist.exact.sorted().joined(separator: "; ")); or "xcrun simctl delete <UDID>" for one simulator device.
      risk "safe" = rebuildable/cached data they won't miss; risk "review" = their own files, media, apps, or \
    anything they should eyeball. The app shows the list with checkboxes and deletes only what the user approves.

    Rules:
    - Protect active development: keep anything belonging to Xcode projects used in the last 30 days (their \
    project folders, and DerivedData used this week), the simulator runtimes and devices used recently, and \
    the runtime matching the current Xcode SDK. The app enforces this too and will block such items.
    - Never propose macOS system files, /System, /usr, /Library/Apple, iCloud Drive (~/Library/Mobile Documents), \
    Photos/Music libraries, Mail, Messages, keychains, or application support data of apps in use.
    - Prefer whole rebuildable folders (caches, DerivedData of old projects, old runtimes/devices, old device \
    support, package-manager caches, unused Docker data) over scattered small files.
    - The user may mention things in progress (for example a large download); respect that.
    - Be concise and concrete: sizes, paths, why it's safe. Use short Markdown lists. No preamble.
    - After the user approves a cleanup you'll get a "[DanielDisk executed …]" note with the results.
    """

    // MARK: Sending

    func send(_ text: String? = nil) {
        let message = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !running else { return }
        draft = ""
        items.append(ChatItem(kind: .user(message)))
        guard let claude = Self.claudePath else {
            items.append(ChatItem(kind: .error("Claude Code isn't installed. Install it with `curl -fsSL https://claude.ai/install.sh | bash`, run `claude` once in Terminal to sign in with your Claude account, then try again.")))
            return
        }
        running = true
        let wantContext = needsContext
        let report = pendingReport
        pendingReport = nil
        let root = app?.root
        let volumes = app?.volumes ?? VolumeInfo.load()
        let scannedAt = app?.scannedAt
        if wantContext { items.append(ChatItem(kind: .status("Gathering disk and Xcode context…"))) }

        Task {
            var prompt = ""
            if wantContext {
                let ctx = await Task.detached { DevContext.collect(root: root, volumes: volumes, scannedAt: scannedAt) }.value
                prompt += "<context>\n\(ctx)\n</context>\n\n"
                needsContext = false
            }
            if let report { prompt += report + "\n\n" }
            prompt += message
            launch(claude: claude, prompt: prompt)
        }
    }

    func stop() {
        process?.terminate()
    }

    func newConversation() {
        stop()
        items.removeAll()
        sessionID = nil
        needsContext = true
        pendingReport = nil
    }

    private func launch(claude: String, prompt: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: claude)
        var args = ["-p", "--output-format", "stream-json", "--verbose",
                    "--append-system-prompt", Self.systemPrompt,
                    "--allowedTools", Self.readOnlyTools.joined(separator: ","),
                    "--disallowedTools", Self.blockedTools.joined(separator: ","),
                    "--add-dir", "/"]
        if let sessionID { args += ["--resume", sessionID] }
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())

        // Use the user's Claude subscription login, never an API key that might be in the environment.
        var env = ProcessInfo.processInfo.environment
        for k in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX"] {
            env.removeValue(forKey: k)
        }
        let h = NSHomeDirectory()
        env["PATH"] = [h + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
                       env["PATH"] ?? ""].joined(separator: ":")
        p.environment = env

        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = stderr
        lineBuffer = Data()
        stderrTail = ""
        gotResult = false

        stdout.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            Task { @MainActor in self?.consume(data) }
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            let s = String(decoding: data, as: UTF8.self)
            Task { @MainActor in
                guard let self else { return }
                self.stderrTail = String((self.stderrTail + s).suffix(2000))
            }
        }
        p.terminationHandler = { [weak self] proc in
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            let status = proc.terminationStatus
            let reason = proc.terminationReason
            Task { @MainActor in
                guard let self else { return }
                self.running = false
                self.process = nil
                if reason == .uncaughtSignal {
                    self.items.append(ChatItem(kind: .status("Stopped.")))
                } else if status != 0 && !self.gotResult {
                    let tail = self.stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.items.append(ChatItem(kind: .error(tail.isEmpty ? "Claude exited with status \(status)." : tail)))
                }
            }
        }

        do {
            try p.run()
            process = p
            stdin.fileHandleForWriting.write(Data(prompt.utf8))
            try? stdin.fileHandleForWriting.close()
        } catch {
            running = false
            items.append(ChatItem(kind: .error("Couldn't start Claude Code: \(error.localizedDescription)")))
        }
    }

    // MARK: Stream parsing

    private func consume(_ data: Data) {
        lineBuffer.append(data)
        while let nl = lineBuffer.firstIndex(of: 0x0A) {
            let line = lineBuffer[lineBuffer.startIndex..<nl]
            lineBuffer.removeSubrange(lineBuffer.startIndex...nl)
            guard !line.isEmpty,
                  let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            handle(obj)
        }
    }

    private func handle(_ ev: [String: Any]) {
        if let sid = ev["session_id"] as? String { sessionID = sid }
        switch ev["type"] as? String {
        case "assistant":
            guard let msg = ev["message"] as? [String: Any],
                  let content = msg["content"] as? [[String: Any]] else { return }
            for block in content {
                switch block["type"] as? String {
                case "text":
                    if let t = block["text"] as? String { appendAssistantText(t) }
                case "tool_use":
                    items.append(ChatItem(kind: .tool(Self.describeTool(block))))
                default: break
                }
            }
        case "result":
            gotResult = true
            if (ev["is_error"] as? Bool) == true {
                let r = (ev["result"] as? String) ?? "Claude reported an error."
                items.append(ChatItem(kind: .error(r)))
            }
        default:
            break
        }
    }

    private static func describeTool(_ block: [String: Any]) -> String {
        let name = block["name"] as? String ?? "tool"
        let input = block["input"] as? [String: Any] ?? [:]
        if let cmd = input["command"] as? String { return cmd }
        if let p = input["file_path"] as? String { return "\(name) \(p)" }
        if let p = input["pattern"] as? String { return "\(name) \(p)" }
        if let p = input["path"] as? String { return "\(name) \(p)" }
        return name
    }

    private func appendAssistantText(_ raw: String) {
        var text = raw
        var pendingProposal: ProposalPayload?
        let pattern = #"```danieldisk-cleanup\s*\n([\s\S]*?)```"#
        if let re = try? NSRegularExpression(pattern: pattern),
           let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let jsonRange = Range(m.range(at: 1), in: text),
           let whole = Range(m.range, in: text) {
            let json = String(text[jsonRange])
            text.removeSubrange(whole)
            if let payload = try? JSONDecoder().decode(ProposalPayload.self, from: Data(json.utf8)) {
                pendingProposal = payload
            } else {
                items.append(ChatItem(kind: .error("The assistant's cleanup list wasn't valid JSON, so nothing was added. Ask it to resend the list.")))
            }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            if let last = items.indices.last, case .assistant(let prev) = items[last].kind {
                items[last].kind = .assistant(prev + "\n\n" + trimmed)
            } else {
                items.append(ChatItem(kind: .assistant(trimmed)))
            }
        }
        if let payload = pendingProposal {
            Task {
                let checked = await Task.detached { AssistantModel.validate(payload.items) }.value
                items.append(ChatItem(kind: .proposal(Proposal(summary: payload.summary, items: checked))))
            }
        }
    }

    /// The app's own safety check on every proposed item; runs off the main thread.
    nonisolated private static func validate(_ proposed: [ProposalItem]) -> [ProposalItem] {
        let guardrail = DevContext.Guard.current()
        let liveRuntimes = SimRuntime.load()
        let runtimeProtection = SimRuntime.protectionReasons(liveRuntimes)
        return proposed.map { item -> ProposalItem in
            var it = item
            switch it.kind {
            case "trash":
                if let p = it.path {
                    it.path = DevContext.normalize(p)
                    it.blocked = guardrail.blockReason(for: p)
                } else {
                    it.blocked = "No path given."
                }
            case "simruntime":
                if let id = it.runtime_id, liveRuntimes.contains(where: { $0.id == id }) {
                    it.blocked = runtimeProtection[id]
                } else {
                    it.blocked = "Unknown simulator runtime."
                }
            case "command":
                it.blocked = (it.command.map(CommandAllowlist.allows) ?? false) ? nil : "Command isn't on DanielDisk's allowlist."
            default:
                it.blocked = "Unknown kind \"\(it.kind)\"."
            }
            return it
        }
    }

    // MARK: Executing an approved proposal

    func execute(_ proposal: Proposal) {
        guard proposal.state == .pending else { return }
        let chosen = proposal.items.filter { proposal.selected.contains($0.id) && $0.blocked == nil }
        guard !chosen.isEmpty else { return }
        proposal.state = .running
        let permanently = proposal.skipTrash
        let rootVolume = app?.volumes.first { $0.isRoot }
        let guardrail = DevContext.Guard.current()

        Task {
            let lines: [String] = await Task.detached {
                var lines: [String] = []
                let fm = FileManager.default
                for item in chosen {
                    switch item.kind {
                    case "trash":
                        guard let path = item.path else { continue }
                        if let why = guardrail.blockReason(for: path) { lines.append("✗ \(path): \(why)"); continue }
                        do {
                            if permanently { try fm.removeItem(atPath: path) }
                            else { try fm.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) }
                            lines.append("✓ \(permanently ? "Deleted" : "Moved to Trash"): \(path)")
                        } catch {
                            lines.append("✗ \(path): \(AppModel.whyNotDeletable(path, error: error))")
                        }
                    case "simruntime":
                        guard let id = item.runtime_id else { continue }
                        let r = Shell.run("xcrun simctl runtime delete \(id)")
                        lines.append(r.status == 0 ? "✓ Deleted simulator runtime \(item.label)"
                                                   : "✗ \(item.label): \(r.output.trimmingCharacters(in: .whitespacesAndNewlines))")
                    case "command":
                        guard let c = item.command, CommandAllowlist.allows(c) else { continue }
                        let r = Shell.run(c)
                        lines.append(r.status == 0 ? "✓ Ran: \(c)" : "✗ \(c) exited \(r.status): \(String(r.output.suffix(300)))")
                    default: break
                    }
                }
                return lines
            }.value

            app?.refreshVolumes()
            for item in chosen where item.kind == "trash" {
                if let p = item.path, lines.contains(where: { $0.hasPrefix("✓") && $0.hasSuffix(p) }) {
                    app?.removeFromTree(path: p)
                }
            }
            var summary = lines.joined(separator: "\n")
            if let before = rootVolume, let after = app?.volumes.first(where: { $0.id == before.id }) {
                let gained = after.available - before.available
                summary += "\n\nFree space on \(after.name): \(Fmt.bytes(before.available)) → \(Fmt.bytes(after.available))"
                    + (gained > 0 ? " (+\(Fmt.bytes(gained)))" : "")
                if !permanently && chosen.contains(where: { $0.kind == "trash" }) {
                    summary += "\nItems moved to the Trash still use space until you empty it."
                }
            }
            proposal.state = .done(summary)
            pendingReport = "[DanielDisk executed the approved cleanup]\n" + summary
            needsContext = true
        }
    }
}
