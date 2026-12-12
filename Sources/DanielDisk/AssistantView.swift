import SwiftUI

struct AssistantView: View {
    @EnvironmentObject var assistant: AssistantModel
    @FocusState private var inputFocused: Bool

    private let suggestions = [
        "Find space I can safely free without touching my recent Xcode projects",
        "What's using the most space, and what of it is rebuildable?",
        "Clean up old simulators, device support and build caches",
        "Which package-manager and Docker caches can go?",
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if assistant.items.isEmpty { emptyState }
                        ForEach(assistant.items) { item in
                            ChatRow(item: item).id(item.id)
                        }
                        if assistant.running {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Thinking…").font(.caption).foregroundStyle(.secondary)
                            }
                            .id("thinking")
                        }
                    }
                    .padding(12)
                }
                .onChange(of: assistant.items.count) { _, _ in
                    withAnimation {
                        if assistant.running {
                            proxy.scrollTo("thinking", anchor: .bottom)
                        } else if let last = assistant.items.last?.id {
                            proxy.scrollTo(last, anchor: .bottom)
                        }
                    }
                }
            }
            Divider()
            composer
        }
        .frame(minWidth: 340)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack {
            Image(systemName: "sparkles").foregroundStyle(.purple)
            Text("Assistant").font(.headline)
            Spacer()
            Button { assistant.newConversation() } label: { Image(systemName: "square.and.pencil") }
                .buttonStyle(.borderless)
                .help("New conversation")
                .disabled(assistant.items.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ask me to find space you can free. I read your disk, Xcode projects and simulators, and suggest cleanups. Nothing is deleted until you approve it.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(suggestions, id: \.self) { s in
                Button { assistant.send(s) } label: {
                    Text(s).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.purple.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            if AssistantModel.claudePath == nil {
                Label("Claude Code isn't installed on this Mac.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Text("Runs on your Claude subscription through Claude Code.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask about your disk…", text: $assistant.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .focused($inputFocused)
                .onSubmit { assistant.send() }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
            if assistant.running {
                Button { assistant.stop() } label: { Image(systemName: "stop.circle.fill").font(.title2) }
                    .buttonStyle(.borderless).help("Stop")
            } else {
                Button { assistant.send() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    .buttonStyle(.borderless)
                    .disabled(assistant.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(10)
        .onAppear { inputFocused = true }
    }
}

struct ChatRow: View {
    let item: ChatItem

    var body: some View {
        switch item.kind {
        case .user(let t):
            HStack {
                Spacer(minLength: 40)
                Text(t).textSelection(.enabled)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.18)))
            }
        case .assistant(let t):
            MarkdownText(t)
        case .tool(let t):
            Label { Text(t).lineLimit(2).truncationMode(.middle) } icon: { Image(systemName: "terminal") }
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
        case .status(let t):
            Text(t).font(.caption).foregroundStyle(.secondary)
        case .error(let t):
            Label(t, systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(.red).textSelection(.enabled)
        case .proposal(let p):
            ProposalCard(proposal: p)
        }
    }
}

/// Paragraph-level Markdown: each line is rendered with inline formatting (bold, code, links),
/// lines starting with "- " or "* " become bullets, and "#" lines become headings.
struct MarkdownText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, raw in
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.isEmpty {
                    Spacer().frame(height: 2)
                } else if line.hasPrefix("#") {
                    inline(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)).font(.headline)
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                        inline(String(line.dropFirst(2)))
                    }
                    .padding(.leading, raw.hasPrefix("  ") ? 14 : 0)
                } else {
                    inline(line)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ s: String) -> Text {
        if let a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(a)
        }
        return Text(s)
    }
}

struct ProposalCard: View {
    @EnvironmentObject var assistant: AssistantModel
    @ObservedObject var proposal: Proposal
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "checklist").foregroundStyle(.purple)
                Text(proposal.summary ?? "Suggested cleanup").font(.headline)
            }
            ForEach($proposal.items) { $item in
                row(item)
            }
            switch proposal.state {
            case .pending:
                Toggle("Skip Trash (frees space immediately)", isOn: $proposal.skipTrash)
                    .toggleStyle(.checkbox).font(.caption)
                HStack {
                    Text("\(proposal.selected.count) selected · \(Fmt.bytes(proposal.selectedSize))")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("Clean selected…") { confirming = true }
                        .buttonStyle(.borderedProminent).tint(.red)
                        .disabled(proposal.selected.isEmpty)
                }
            case .running:
                HStack { ProgressView().controlSize(.small); Text("Cleaning…").font(.caption) }
            case .done(let log):
                Text(log).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.green.opacity(0.08)))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.separator))
        .confirmationDialog("Clean \(proposal.selected.count) items (\(Fmt.bytes(proposal.selectedSize)))?",
                            isPresented: $confirming, titleVisibility: .visible) {
            Button(proposal.skipTrash ? "Delete permanently" : "Clean up", role: .destructive) {
                assistant.execute(proposal)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(proposal.skipTrash
                 ? "Files are deleted immediately and can't be recovered. Simulator runtimes can be re-downloaded in Xcode."
                 : "Files go to the Trash. Simulator runtimes and tool caches are removed by their own tools.")
        }
    }

    @ViewBuilder
    private func row(_ item: ProposalItem) -> some View {
        let isOn = Binding(
            get: { proposal.selected.contains(item.id) },
            set: { on in if on { proposal.selected.insert(item.id) } else { proposal.selected.remove(item.id) } })
        HStack(alignment: .top, spacing: 8) {
            Toggle("", isOn: isOn)
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(item.blocked != nil || proposal.state != .pending)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(item.label).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    if item.risk == "review" {
                        Text("REVIEW").font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.25)))
                    }
                    Spacer()
                    if let s = item.size_bytes { Text(Fmt.bytes(s)).monospacedDigit().foregroundStyle(.secondary) }
                }
                if let p = item.path {
                    Text(p).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                } else if let c = item.command {
                    Text(c).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
                }
                if let r = item.reason { Text(r).font(.caption).foregroundStyle(.secondary) }
                if let b = item.blocked {
                    Label(b, systemImage: "hand.raised.fill").font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .opacity(item.blocked == nil ? 1 : 0.6)
    }
}
