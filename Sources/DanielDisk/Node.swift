import Foundation

/// One item in the scanned tree. Directories hold children; small files in a directory
/// are folded into a single "aggregate" node to keep memory low on multi-million-file disks.
final class Node: Identifiable {
    let name: String
    let isDirectory: Bool
    var isAggregate = false
    var isRestricted = false
    var size: Int64 = 0
    var fileCount: Int = 0
    var restrictedCount: Int = 0
    var children: [Node] = []
    weak var parent: Node?
    /// Set on the root only: the absolute path that was scanned.
    var basePath: String?

    init(name: String, isDirectory: Bool, parent: Node? = nil) {
        self.name = name
        self.isDirectory = isDirectory
        self.parent = parent
    }

    var path: String {
        if let basePath { return basePath }
        guard let parent else { return name }
        let p = parent.path
        return p == "/" ? "/" + name : p + "/" + name
    }

    var url: URL { URL(fileURLWithPath: path) }

    /// Root first, self last.
    var ancestry: [Node] {
        var chain: [Node] = []
        var n: Node? = self
        while let x = n { chain.append(x); n = x.parent }
        return chain.reversed()
    }

    func isDescendant(of other: Node) -> Bool {
        var n = parent
        while let x = n {
            if x === other { return true }
            n = x.parent
        }
        return false
    }

    var canCollect: Bool { !isAggregate && parent != nil }

    /// Post-order: totals sizes and counts, sorts children largest first.
    func finalize() {
        guard isDirectory else { return }
        var total: Int64 = 0
        var files = 0
        var restricted = isRestricted ? 1 : 0
        for c in children {
            c.finalize()
            total += c.size
            files += c.fileCount
            restricted += c.restrictedCount
        }
        size = total
        fileCount = files
        restrictedCount = restricted
        children.sort { $0.size > $1.size }
    }

    func child(named name: String) -> Node? {
        children.first { $0.name == name && !$0.isAggregate }
    }
}

enum Fmt {
    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
    static func count(_ n: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: n), number: .decimal)
    }
}
