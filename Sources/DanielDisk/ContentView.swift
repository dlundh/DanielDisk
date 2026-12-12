import SwiftUI
import QuickLook

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var showQuickWins = false

    var body: some View {
        Group {
            switch model.phase {
            case .home: HomeView(showQuickWins: $showQuickWins)
            case .scanning: ScanningView()
            case .results: ResultsView()
            }
        }
        .quickLookPreview($model.previewURL)
        .inspector(isPresented: $model.showAssistant) {
            AssistantView()
                .inspectorColumnWidth(min: 340, ideal: 420, max: 640)
        }
        .sheet(isPresented: $showQuickWins) { QuickWinsView() }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                if model.phase == .results {
                    Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                        .disabled(!model.canGoBack).help("Back")
                    Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                        .disabled(!model.canGoForward).help("Forward")
                    Button { model.goUp() } label: { Image(systemName: "arrow.up") }
                        .disabled(!model.canGoUp).help("Enclosing folder")
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if model.phase != .home {
                    Button { model.goHome() } label: { Label("Disks", systemImage: "internaldrive") }
                        .help("Back to the disk list")
                }
                if model.phase == .results {
                    Button { model.rescan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                }
                Button { showQuickWins = true } label: { Label("Quick Wins", systemImage: "bolt") }
                    .help("Developer caches and other safe cleanups")
                Button { model.showAssistant.toggle() } label: { Label("Assistant", systemImage: "sparkles") }
                    .help("Ask Claude to find space you can free (⌘K)")
            }
        }
        .navigationTitle(model.root?.name ?? "DanielDisk")
    }
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @Binding var showQuickWins: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !Permissions.hasFullDiskAccess { FullDiskAccessBanner() }
                Text("Disks").font(.title2.bold())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16)], spacing: 16) {
                    ForEach(model.volumes) { VolumeCard(volume: $0) }
                }
                HStack(spacing: 12) {
                    Button { model.scanFolder() } label: {
                        Label("Scan a Folder…", systemImage: "folder.badge.gearshape")
                    }
                    Button { showQuickWins = true } label: {
                        Label("Quick Wins", systemImage: "bolt")
                    }
                    Button { model.showAssistant = true } label: {
                        Label("Ask the Assistant", systemImage: "sparkles")
                    }
                    Spacer()
                    Button { model.refreshVolumes() } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh disks")
                }
                .controlSize(.large)
            }
            .padding(24)
        }
    }
}

struct VolumeCard: View {
    @EnvironmentObject var model: AppModel
    let volume: VolumeInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: volume.isInternal ? "internaldrive.fill" : "externaldrive.fill")
                    .font(.title)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text(volume.name).font(.headline)
                    Text("\(Fmt.bytes(volume.available)) free of \(Fmt.bytes(volume.total))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Scan") { model.scan(volume: volume) }
                    .buttonStyle(.borderedProminent)
            }
            UsageBar(parts: [
                (Double(volume.used - volume.purgeable), Color.accentColor, "Used"),
                (Double(volume.purgeable), Color.orange, "Purgeable"),
                (Double(volume.available), Color.secondary.opacity(0.2), "Free"),
            ])
            .frame(height: 10)
            if volume.purgeable > 0 {
                Text("\(Fmt.bytes(volume.purgeable)) purgeable — macOS will free it when needed")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.separator))
    }
}

struct UsageBar: View {
    let parts: [(Double, Color, String)]
    var body: some View {
        GeometryReader { geo in
            let total = max(1, parts.reduce(0) { $0 + max(0, $1.0) })
            HStack(spacing: 0) {
                ForEach(parts.indices, id: \.self) { i in
                    Rectangle().fill(parts[i].1)
                        .frame(width: geo.size.width * max(0, parts[i].0) / total)
                        .help("\(parts[i].2): \(Fmt.bytes(Int64(parts[i].0)))")
                }
            }
            .clipShape(Capsule())
        }
    }
}

struct FullDiskAccessBanner: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Give DanielDisk Full Disk Access").font(.headline)
                Text("Without it, macOS hides Mail, Messages, Safari, other apps' containers and some system folders, and that space shows up as hidden.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings") { Permissions.openFullDiskAccessSettings() }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
    }
}

// MARK: - Scanning

struct ScanningView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text("Scanning…").font(.title2.bold())
            Text("\(Fmt.count(model.progressFiles)) files · \(Fmt.bytes(model.progressBytes))")
                .font(.title3).monospacedDigit()
            Text(model.progressPath)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 520)
            Button("Stop") { model.goHome() }.keyboardShortcut(.cancelAction)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Results

struct ResultsView: View {
    @EnvironmentObject var model: AppModel
    @State private var showHidden = false

    var body: some View {
        if let focus = model.focus, let root = model.root {
            let segments = SunburstLayout.build(from: focus)
            let colors = Dictionary(segments.filter { $0.depth == 1 }.map { (ObjectIdentifier($0.node), $0.color) },
                                    uniquingKeysWith: { a, _ in a })
            VStack(spacing: 0) {
                Breadcrumb(focus: focus)
                Divider()
                HSplitView {
                    ChildList(focus: focus, colors: colors)
                        .frame(minWidth: 300, idealWidth: 380, maxWidth: 560)
                    SunburstView(model: model, focus: focus, segments: segments)
                        .padding(16)
                        .frame(minWidth: 420)
                        .id(model.treeVersion)
                }
                Divider()
                SummaryBar(root: root, showHidden: $showHidden)
                Divider()
                CollectorBar()
            }
            .sheet(isPresented: $showHidden) { HiddenSpaceView(root: root) }
        }
    }
}

struct Breadcrumb: View {
    @EnvironmentObject var model: AppModel
    let focus: Node
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(focus.ancestry.enumerated()), id: \.offset) { i, n in
                    if i > 0 { Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary) }
                    Button(n.name) { model.drill(into: n) }
                        .buttonStyle(.plain)
                        .fontWeight(n === focus ? .semibold : .regular)
                        .foregroundStyle(n === focus ? .primary : .secondary)
                }
                Spacer(minLength: 12)
                Text(Fmt.bytes(focus.size)).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }
}

struct ChildList: View {
    @EnvironmentObject var model: AppModel
    let focus: Node
    let colors: [ObjectIdentifier: Color]

    var body: some View {
        List {
            ForEach(focus.children) { child in
                ChildRow(node: child, total: max(1, focus.size),
                         color: colors[ObjectIdentifier(child)] ?? .gray,
                         isHovered: model.hovered === child,
                         isCollected: model.isCollected(child))
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if child.isDirectory { model.drill(into: child) } else { model.quickLook(child) }
                    }
                    .onHover { inside in
                        if inside { model.hovered = child } else if model.hovered === child { model.hovered = nil }
                    }
                    .contextMenu { NodeMenu(model: model, node: child) }
                    .draggable(child.canCollect ? child.path : "") {
                        Label(child.name, systemImage: child.isDirectory ? "folder.fill" : "doc.fill")
                            .padding(6)
                    }
            }
        }
        .listStyle(.inset)
    }
}

struct ChildRow: View {
    let node: Node
    let total: Int64
    let color: Color
    let isHovered: Bool
    let isCollected: Bool

    var icon: String {
        if node.isAggregate { return "square.stack.3d.down.right" }
        if node.isRestricted { return "lock.fill" }
        return node.isDirectory ? "folder.fill" : "doc.fill"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(node.name).lineLimit(1).truncationMode(.middle)
                        .strikethrough(isCollected)
                        .foregroundStyle(isCollected ? .secondary : .primary)
                    Spacer()
                    Text(Fmt.bytes(node.size)).monospacedDigit().foregroundStyle(.secondary)
                }
                GeometryReader { geo in
                    Capsule().fill(color.opacity(0.85))
                        .frame(width: max(2, geo.size.width * Double(node.size) / Double(total)))
                }
                .frame(height: 4)
            }
        }
        .padding(.vertical, 3)
        .listRowBackground(isHovered ? Color.accentColor.opacity(0.12) : Color.clear)
    }
}

struct SummaryBar: View {
    @EnvironmentObject var model: AppModel
    let root: Node
    @Binding var showHidden: Bool

    var body: some View {
        HStack(spacing: 14) {
            if let v = model.scannedVolume {
                let hidden = max(0, v.used - root.size - v.purgeable)
                UsageBar(parts: [
                    (Double(root.size), Color.accentColor, "Scanned"),
                    (Double(hidden), Color.purple, "Hidden"),
                    (Double(v.purgeable), Color.orange, "Purgeable"),
                    (Double(v.available), Color.secondary.opacity(0.2), "Free"),
                ])
                .frame(width: 220, height: 10)
                legend(.accentColor, "Scanned", root.size)
                legend(.purple, "Hidden", hidden)
                legend(.orange, "Purgeable", v.purgeable)
                legend(.secondary, "Free", v.available)
                Button("Explain hidden space…") { showHidden = true }.controlSize(.small)
            } else {
                Text("\(Fmt.bytes(root.size)) in \(Fmt.count(root.fileCount)) files")
            }
            Spacer()
            if root.restrictedCount > 0 {
                Label("\(Fmt.count(root.restrictedCount)) folders not readable", systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .help("Grant Full Disk Access in System Settings › Privacy & Security, then rescan.")
            }
            Text(String(format: "scanned in %.1fs", model.scanSeconds))
                .font(.caption).foregroundStyle(.tertiary)
        }
        .font(.caption)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private func legend(_ c: Color, _ title: String, _ bytes: Int64) -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 8, height: 8)
            Text("\(title) \(Fmt.bytes(bytes))").monospacedDigit()
        }
    }
}

// MARK: - Collector

struct CollectorBar: View {
    @EnvironmentObject var model: AppModel
    @State private var permanently = false
    @State private var countdown: Int?
    @State private var isTargeted = false
    @State private var failures: [String] = []

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.title2)
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
            if model.collector.isEmpty {
                Text("Drag files and folders here to collect them for deletion")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.collector) { n in
                            HStack(spacing: 4) {
                                Image(systemName: n.isDirectory ? "folder.fill" : "doc.fill")
                                Text(n.name).lineLimit(1)
                                Text(Fmt.bytes(n.size)).foregroundStyle(.secondary).monospacedDigit()
                                Button { model.uncollect(n) } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                        }
                    }
                }
                Toggle("Skip Trash", isOn: $permanently)
                    .toggleStyle(.checkbox)
                    .help("Delete right away instead of moving to the Trash. Space in the Trash is not freed until you empty it.")
                if let c = countdown {
                    Button("Cancel (\(c))") { countdown = nil }
                        .buttonStyle(.bordered)
                } else {
                    Button {
                        startCountdown()
                    } label: {
                        Text("Delete \(Fmt.bytes(model.collectedSize))")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(isTargeted ? Color.accentColor.opacity(0.1) : Color.clear)
        .dropDestination(for: String.self) { items, _ in
            for p in items where !p.isEmpty { model.collect(path: p) }
            return true
        } isTargeted: { isTargeted = $0 }
        .alert("Some items could not be deleted", isPresented: .constant(!failures.isEmpty)) {
            Button("OK") { failures = [] }
        } message: {
            Text(failures.joined(separator: "\n\n"))
        }
    }

    private func startCountdown() {
        countdown = 3
        tick()
    }

    private func tick() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let c = countdown else { return }
            if c <= 1 {
                countdown = nil
                failures = model.deleteCollected(permanently: permanently)
            } else {
                countdown = c - 1
                tick()
            }
        }
    }
}
