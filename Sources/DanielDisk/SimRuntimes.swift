import SwiftUI

/// An installed iOS/watchOS/tvOS/visionOS Simulator runtime, as reported by `xcrun simctl runtime list -j`.
/// Since Xcode 15 these live as signed disk images under /System/Library/AssetsV2, which System
/// Integrity Protection guards; only CoreSimulator (via simctl) may delete them.
struct SimRuntime: Identifiable, Hashable {
    let id: String
    let platform: String
    let version: String
    let build: String
    let size: Int64
    let lastUsed: Date?
    let deletable: Bool

    static let assetsPath = "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime"

    var title: String { "\(platform) \(version) (\(build))" }

    /// Why this runtime can't be selected for deletion, if anything protects it.
    static func protectionReasons(_ all: [SimRuntime]) -> [String: String] {
        var reasons: [String: String] = [:]
        let recent = Date().addingTimeInterval(-30 * 86_400)
        for r in all where (r.lastUsed ?? .distantPast) >= recent {
            reasons[r.id] = "Used in the last 30 days"
        }
        // The newest runtime per platform is what new simulators and the current Xcode use.
        func versionKey(_ v: String) -> [Int] { v.split(separator: ".").map { Int($0) ?? 0 } }
        for platform in Set(all.map(\.platform)) {
            let newest = all.filter { $0.platform == platform }
                .max { versionKey($0.version).lexicographicallyPrecedes(versionKey($1.version)) }
            if let n = newest, reasons[n.id] == nil { reasons[n.id] = "Newest \(platform) runtime" }
        }
        for r in all where !r.deletable { reasons[r.id] = "Xcode marks it as not deletable" }
        return reasons
    }

    static func load() -> [SimRuntime] {
        let r = Shell.run("xcrun simctl runtime list -j")
        guard r.status == 0, let start = r.output.firstIndex(of: "{"),
              let data = String(r.output[start...]).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [] }
        let iso = ISO8601DateFormatter()
        return json.map { key, v in
            let platformID = (v["platformIdentifier"] as? String) ?? ""
            let platform: String
            switch platformID.split(separator: ".").last.map(String.init) ?? "" {
            case "iphonesimulator": platform = "iOS"
            case "appletvsimulator": platform = "tvOS"
            case "watchsimulator": platform = "watchOS"
            case "xrsimulator": platform = "visionOS"
            default: platform = "Simulator"
            }
            return SimRuntime(id: key,
                              platform: platform,
                              version: (v["version"] as? String) ?? "?",
                              build: (v["build"] as? String) ?? "",
                              size: (v["sizeBytes"] as? NSNumber)?.int64Value ?? 0,
                              lastUsed: (v["lastUsedAt"] as? String).flatMap { iso.date(from: $0) },
                              deletable: (v["deletable"] as? Bool) ?? true)
        }
        .sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
    }

    static func delete(_ ids: [String]) -> String {
        ids.map { id in
            let r = Shell.run("xcrun simctl runtime delete \(id)")
            return r.status == 0 ? "Deleted \(id)" : "Failed \(id): \(r.output.trimmingCharacters(in: .whitespacesAndNewlines))"
        }.joined(separator: "\n")
    }
}

struct SimRuntimesView: View {
    @Environment(\.dismiss) private var dismiss
    var onChange: () -> Void = {}

    @State private var runtimes: [SimRuntime] = []
    @State private var protected: [String: String] = [:]
    @State private var selected: Set<String> = []
    @State private var loading = true
    @State private var working = false
    @State private var confirming = false
    @State private var log: String?

    private var selectedSize: Int64 {
        runtimes.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.size }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Simulator runtimes").font(.title2.bold())
            Text("Xcode keeps every simulator runtime you've downloaded. They're protected by macOS, so they can only be removed through Xcode's simulator tools, which is what this does. Anything you delete can be downloaded again from Xcode › Settings › Components.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if loading {
                ProgressView("Asking Xcode…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if runtimes.isEmpty {
                Text("No simulator runtimes installed.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(runtimes) { rt in
                    HStack {
                        Toggle(isOn: Binding(get: { selected.contains(rt.id) },
                                             set: { on in if on { selected.insert(rt.id) } else { selected.remove(rt.id) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rt.title)
                                Text(rt.lastUsed.map { "Last used \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Never used")
                                    .font(.caption).foregroundStyle(.secondary)
                                if let why = protected[rt.id] {
                                    Label("Kept: \(why)", systemImage: "lock.fill").font(.caption).foregroundStyle(.green)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                        .disabled(protected[rt.id] != nil || working)
                        Spacer()
                        Text(Fmt.bytes(rt.size)).monospacedDigit()
                    }
                }
                .listStyle(.inset)
            }

            if let log {
                ScrollView {
                    Text(log).font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                .frame(maxHeight: 80)
            }

            HStack {
                Button("Select unused for 90+ days") {
                    let cutoff = Date().addingTimeInterval(-90 * 86_400)
                    selected = Set(runtimes.filter { protected[$0.id] == nil && ($0.lastUsed ?? .distantPast) < cutoff }.map(\.id))
                }
                .disabled(loading || working)
                Spacer()
                Button("Done") { dismiss() }
                Button(working ? "Deleting…" : "Delete \(selected.count) (\(Fmt.bytes(selectedSize)))") { confirming = true }
                    .buttonStyle(.borderedProminent).tint(.red)
                    .disabled(selected.isEmpty || working)
            }
        }
        .padding(22)
        .frame(width: 620, height: 560)
        .task { await reload() }
        .confirmationDialog("Delete \(selected.count) simulator runtimes?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete \(Fmt.bytes(selectedSize))", role: .destructive) { deleteSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can download them again from Xcode › Settings › Components.")
        }
    }

    private func reload() async {
        loading = true
        runtimes = await Task.detached { SimRuntime.load() }.value
        protected = SimRuntime.protectionReasons(runtimes)
        selected = selected.intersection(runtimes.filter { protected[$0.id] == nil }.map(\.id))
        loading = false
    }

    private func deleteSelected() {
        working = true
        let ids = Array(selected)
        Task {
            log = await Task.detached { SimRuntime.delete(ids) }.value
            selected = []
            working = false
            onChange()
            await reload()
        }
    }
}
