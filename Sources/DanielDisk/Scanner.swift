import Foundation
import Darwin

/// Thread-safe progress counters shared by all scan workers.
final class ScanProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var files = 0
    private var bytes: Int64 = 0
    private var current = ""
    private var _cancelled = false

    var cancelled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _cancelled }
        set { lock.lock(); _cancelled = newValue; lock.unlock() }
    }

    func add(files f: Int, bytes b: Int64, current c: String) {
        lock.lock()
        files += f
        bytes += b
        current = c
        lock.unlock()
    }

    func snapshot() -> (files: Int, bytes: Int64, current: String) {
        lock.lock(); defer { lock.unlock() }
        return (files, bytes, current)
    }
}

/// Parallel scanner built on getattrlistbulk(2).
/// - One syscall returns name, type, allocated size, link count and inode for a whole batch
///   of directory entries, instead of one lstat per file.
/// - Every directory, at any depth, is a work item for a fixed pool of threads, so deep trees
///   (simulators, node_modules) don't end up on a single thread.
/// - Sizes are allocated bytes; hard-linked files are counted once; stays on one volume.
final class Scanner: @unchecked Sendable {
    static let smallFileThreshold: Int64 = 512 * 1024

    // getattrlist(2) attribute bits (spelled out to avoid Int32/UInt32 import quirks).
    private static let CMN_NAME: UInt32 = 0x0000_0001
    private static let CMN_DEVID: UInt32 = 0x0000_0002
    private static let CMN_OBJTYPE: UInt32 = 0x0000_0008
    private static let CMN_FILEID: UInt32 = 0x0200_0000
    private static let CMN_ERROR: UInt32 = 0x2000_0000
    private static let CMN_RETURNED_ATTRS: UInt32 = 0x8000_0000
    private static let FILE_LINKCOUNT: UInt32 = 0x0000_0001
    private static let FILE_ALLOCSIZE: UInt32 = 0x0000_0004
    private static let VREG: UInt32 = 1
    private static let VDIR: UInt32 = 2
    private static let bufferSize = 32 * 1024

    private struct InodeKey: Hashable { let dev: Int32; let ino: UInt64 }

    let progress: ScanProgress
    private let linkLock = NSLock()
    private var seenLinks = Set<InodeKey>()
    private var rootDevice: Int32 = 0

    // Fixed worker pool over a shared LIFO stack of directories. Unbounded GCD concurrency
    // spawns dozens of threads that mostly contend on filesystem locks in the kernel.
    private let workCond = NSCondition()
    private var work: [(Node, String)] = []
    private var active = 0
    private var threadCount = 1

    /// Benchmarking knob (Scripts/attrbench.sh): DD_MASK="common,file" in hex limits the requested attributes.
    static let debugMask: (UInt32, UInt32)? = {
        guard let v = ProcessInfo.processInfo.environment["DD_MASK"] else { return nil }
        let parts = v.split(separator: ",").compactMap { UInt32($0, radix: 16) }
        return parts.count == 2 ? (parts[0] | 0x8000_0000, parts[1]) : nil
    }()

    static var defaultThreads: Int {
        if let s = ProcessInfo.processInfo.environment["DD_THREADS"], let n = Int(s), n > 0 { return n }
        // Tune with Scripts/bench.sh. On APFS, throughput stops improving at around 12 threads;
        // beyond that the kernel spends more CPU on filesystem lock contention without finishing sooner.
        return max(2, min(12, ProcessInfo.processInfo.activeProcessorCount))
    }

    init(progress: ScanProgress) {
        self.progress = progress
    }

    func scan(path: String, displayName: String, threads: Int = Scanner.defaultThreads) -> Node {
        let root = Node(name: displayName, isDirectory: true)
        root.basePath = path
        var st = stat()
        if lstat(path, &st) == 0 { rootDevice = st.st_dev }
        work = [(root, path)]
        active = 0
        threadCount = threads
        let done = DispatchGroup()
        for _ in 0..<threads {
            done.enter()
            let t = Thread { [self] in
                worker()
                done.leave()
            }
            t.qualityOfService = .userInitiated
            t.start()
        }
        done.wait()
        root.finalize()
        return root
    }

    private func worker() {
        // One buffer per worker for its whole life, like DaisyDisk's performWithBuffer:.
        // Allocating per directory meant an mmap/munmap pair and fresh zeroed pages each time.
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Scanner.bufferSize, alignment: 16)
        defer { buffer.deallocate() }
        while true {
            workCond.lock()
            while work.isEmpty && active > 0 { workCond.wait() }
            guard let item = work.popLast() else {
                workCond.broadcast() // everything is done; let the other workers exit
                workCond.unlock()
                return
            }
            active += 1
            workCond.unlock()

            let subdirs = progress.cancelled ? [] : scanDirectory(item.0, path: item.1, buffer: buffer)

            workCond.lock()
            work.append(contentsOf: subdirs)
            active -= 1
            if work.isEmpty && active == 0 {
                workCond.broadcast()
            } else {
                // Wake only as many sleepers as there is new work for.
                for _ in 0..<min(subdirs.count, threadCount) { workCond.signal() }
            }
            workCond.unlock()
        }
    }

    /// Total allocated size of a path (used by Quick Wins); no tree is kept.
    static func quickSize(of path: String) -> Int64 {
        var st = stat()
        guard lstat(path, &st) == 0 else { return 0 }
        if (st.st_mode & S_IFMT) != S_IFDIR { return Int64(st.st_blocks) * 512 }
        return Scanner(progress: ScanProgress()).scan(path: path, displayName: path, threads: 4).size
    }

    private func countOnce(dev: Int32, ino: UInt64) -> Bool {
        linkLock.lock()
        defer { linkLock.unlock() }
        return seenLinks.insert(InodeKey(dev: dev, ino: ino)).inserted
    }

    /// Reads one directory and returns its subdirectories for the pool to scan.
    private func scanDirectory(_ node: Node, path: String, buffer: UnsafeMutableRawPointer) -> [(Node, String)] {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else {
            node.isRestricted = true
            return []
        }
        defer { close(fd) }

        var req = attrlist()
        req.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        req.commonattr = Scanner.CMN_RETURNED_ATTRS | Scanner.CMN_NAME | Scanner.CMN_ERROR
            | Scanner.CMN_DEVID | Scanner.CMN_OBJTYPE | Scanner.CMN_FILEID
        req.fileattr = Scanner.FILE_LINKCOUNT | Scanner.FILE_ALLOCSIZE
        if let m = Scanner.debugMask { req.commonattr &= m.0; req.fileattr &= m.1 }

        var subdirs: [(Node, String)] = []
        var smallBytes: Int64 = 0
        var smallCount = 0
        var fileCount = 0
        var bytes: Int64 = 0
        let prefix = path == "/" ? "/" : path + "/"

        while true {
            let count = getattrlistbulk(fd, &req, buffer, Scanner.bufferSize, 0)
            if count <= 0 {
                if count < 0 && fileCount == 0 && subdirs.isEmpty { node.isRestricted = true }
                break
            }
            var entry = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                let length = Int(entry.loadUnaligned(as: UInt32.self))
                defer { entry += length }
                var p = entry + 4

                // attribute_set_t: common, vol, dir, file, fork
                let rCommon = p.loadUnaligned(as: UInt32.self)
                let rFile = p.loadUnaligned(fromByteOffset: 12, as: UInt32.self)
                p += 20

                if rCommon & Scanner.CMN_ERROR != 0 {
                    let err = p.loadUnaligned(as: UInt32.self)
                    p += 4
                    if err != 0 { continue }
                }

                var name = ""
                if rCommon & Scanner.CMN_NAME != 0 {
                    let off = Int(p.loadUnaligned(as: Int32.self))
                    let len = Int(p.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
                    let namePtr = (p + off).assumingMemoryBound(to: UInt8.self)
                    name = String(decoding: UnsafeBufferPointer(start: namePtr, count: max(0, len - 1)), as: UTF8.self)
                    p += 8
                }

                var dev: Int32 = rootDevice
                if rCommon & Scanner.CMN_DEVID != 0 {
                    dev = p.loadUnaligned(as: Int32.self)
                    p += 4
                }

                var type: UInt32 = 0
                if rCommon & Scanner.CMN_OBJTYPE != 0 {
                    type = p.loadUnaligned(as: UInt32.self)
                    p += 4
                }

                var inode: UInt64 = 0
                if rCommon & Scanner.CMN_FILEID != 0 {
                    inode = p.loadUnaligned(as: UInt64.self)
                    p += 8
                }

                var links: UInt32 = 1
                if rFile & Scanner.FILE_LINKCOUNT != 0 {
                    links = p.loadUnaligned(as: UInt32.self)
                    p += 4
                }

                var alloc: Int64 = 0
                if rFile & Scanner.FILE_ALLOCSIZE != 0 {
                    alloc = p.loadUnaligned(as: Int64.self)
                    p += 8
                }

                if name.isEmpty || name == "." || name == ".." { continue }

                if type == Scanner.VDIR {
                    if dev != rootDevice { continue } // another volume mounted here
                    let child = Node(name: name, isDirectory: true, parent: node)
                    node.children.append(child)
                    subdirs.append((child, prefix + name))
                    continue
                }

                if links > 1 && !countOnce(dev: dev, ino: inode) { alloc = 0 }
                fileCount += 1
                bytes += alloc
                if alloc >= Scanner.smallFileThreshold {
                    let child = Node(name: name, isDirectory: false, parent: node)
                    child.size = alloc
                    child.fileCount = 1
                    node.children.append(child)
                } else {
                    smallBytes += alloc
                    smallCount += 1
                }
            }
        }

        if smallCount > 0 {
            let agg = Node(name: smallCount == 1 ? "1 small file" : "\(Fmt.count(smallCount)) small files",
                           isDirectory: false, parent: node)
            agg.isAggregate = true
            agg.size = smallBytes
            agg.fileCount = smallCount
            node.children.append(agg)
        }
        progress.add(files: fileCount, bytes: bytes, current: path)

        // Children are fully attached before any of them is scanned, so each node's
        // children array is only ever written by the one worker that owns that node.
        return subdirs
    }
}
