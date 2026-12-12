import SwiftUI

struct HiddenSpaceView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let root: Node

    @State private var snapshots: [String] = []
    @State private var loading = true
    @State private var working = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Where the hidden space is").font(.title2.bold())

            if let v = model.scannedVolume {
                let hidden = max(0, v.used - root.size - v.purgeable)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    row("Used on disk", v.used)
                    row("Found by the scan", root.size)
                    row("Purgeable (macOS frees it on demand)", v.purgeable)
                    row("Hidden", hidden).bold()
                }
            }

            Text("Hidden space usually comes from:").font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                bullet("Local Time Machine and APFS snapshots, which keep deleted files around.")
                bullet("Other volumes in the same APFS container: the sealed macOS system, Preboot, Recovery and the VM swap volume.")
                if root.restrictedCount > 0 {
                    bullet("\(Fmt.count(root.restrictedCount)) folders DanielDisk couldn't read. Granting Full Disk Access and rescanning will show them.")
                }
                bullet("APFS clones: copies that share blocks are counted in full by the scan, so this can also make hidden space look smaller than it is.")
            }
            .font(.callout)

            Divider()

            HStack {
                Text("Local Time Machine snapshots").font(.headline)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
            }
            if !loading {
                if snapshots.isEmpty {
                    Text("None on this disk.").foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(snapshots, id: \.self) { Text($0).font(.system(.body, design: .monospaced)) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 140)
                    Button(working ? "Deleting…" : "Delete all \(snapshots.count) snapshots…") { deleteAll() }
                        .disabled(working)
                    Text("Asks for your administrator password. Time Machine backups on your backup drive aren't affected.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }

            HStack {
                if !Permissions.hasFullDiskAccess {
                    Button("Open Full Disk Access Settings") { Permissions.openFullDiskAccessSettings() }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .task { await load() }
    }

    private func row(_ title: String, _ bytes: Int64) -> some View {
        GridRow {
            Text(title)
            Text(Fmt.bytes(bytes)).monospacedDigit().gridColumnAlignment(.trailing)
        }
    }

    private func bullet(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) { Text("•"); Text(s) }
    }

    private func load() async {
        loading = true
        let vol = model.scannedVolume?.isRoot == true ? "/" : (model.scannedVolume?.url.path ?? "/")
        let list = await Task.detached { Snapshots.timeMachine(volume: vol) }.value
        snapshots = list
        loading = false
    }

    private func deleteAll() {
        working = true
        let dates = snapshots
        Task {
            let result = await Task.detached { Snapshots.deleteTimeMachine(dates) }.value
            working = false
            message = result.ok ? "Snapshots deleted. Rescan to see the space you got back." : result.output
            model.refreshVolumes()
            await load()
        }
    }
}
