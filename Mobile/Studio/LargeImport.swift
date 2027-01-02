import Darwin
import Foundation

/// Copies a coordinated file into a fresh private folder. APFS can clone
/// without allocating the document again. Other providers use bounded I/O.
enum LargeImport {
    static let block = 2 * 1024 * 1024
    static let showProgressAt: Int64 = 32 * 1024 * 1024

    typealias Progress = @Sendable (Double, String) -> Void

    @discardableResult static func copy(
        _ source: URL, to target: URL, preferClone: Bool = true,
        reserve: (Int64, URL) throws -> Void = { try StorageBudget.require($0, at: $1) },
        progress: (Int64, Int64) throws -> Void = { _, _ in }
    ) throws -> Int64 {
        try Task.checkCancellation()
        let properties = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard properties.isRegularFile == true, properties.isSymbolicLink != true,
              let size = properties.fileSize, size >= 0 else { throw Problem("请选择可读取的文稿文件。") }
        let expected = Int64(size)
        let directory = target.deletingLastPathComponent()
        let fm = FileManager.default
        var ownsTarget = false
        var complete = false
        defer {
            if ownsTarget && !complete { try? fm.removeItem(at: target) }
        }
        try progress(0, expected)
        try Task.checkCancellation()
        if preferClone {
            try reserve(0, directory)
            ownsTarget = clonefile(source.path, target.path, UInt32(CLONE_NOFOLLOW | CLONE_NOOWNERCOPY)) == 0
        }
        if !ownsTarget {
            try Task.checkCancellation()
            try reserve(expected, directory)
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let descriptor = Darwin.open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode_t(S_IRUSR | S_IWUSR))
            guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            ownsTarget = true
            let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            var copied: Int64 = 0
            var nextUpdate = Date.distantPast
            while copied < expected {
                try Task.checkCancellation()
                try autoreleasepool {
                    let count = min(Int64(block), expected - copied)
                    guard let bytes = try input.read(upToCount: Int(count)), !bytes.isEmpty else {
                        throw Problem("文稿未完整读取，请先下载原文件再重试。")
                    }
                    try output.write(contentsOf: bytes)
                    copied += Int64(bytes.count)
                }
                if copied < expected && Date() >= nextUpdate {
                    try progress(copied, expected)
                    nextUpdate = Date().addingTimeInterval(0.12)
                }
            }
            try Task.checkCancellation()
            // A coordinated read should be stable. Reject truncated or
            // growing inputs rather than committing an incomplete snapshot.
            if let extra = try input.read(upToCount: 1), !extra.isEmpty {
                throw Problem("导入期间文稿发生变化，请重新选择文件。")
            }
            try output.close()
        }
        try Task.checkCancellation()
        let copy = try target.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard copy.isRegularFile == true, copy.isSymbolicLink != true, copy.fileSize == size else {
            throw Problem("副本长度与原稿不一致，请检查存储空间并重试。")
        }
        try progress(expected, expected)
        try Task.checkCancellation()
        complete = true
        return expected
    }
}

// A force quit can bypass defer while several GiB are being copied. Record
// only generated IDs, never source paths. A committed manifest always wins.
struct PendingFiles: Codable {
    private static let session = UUID()
    private static let prefix = ".marginisle-staging-"
    private let sessionID: UUID
    private let folder: UUID
    private let inputs: [UUID]?

    private struct Committed: Decodable {
        struct Item: Decodable { let folder: UUID }
        let pages: [Item]
    }

    static func start(_ folder: URL, inputs: [URL]? = nil) throws -> URL {
        let parent = folder.deletingLastPathComponent()
        guard let id = UUID(uuidString: folder.lastPathComponent) else { throw Problem("工作目录无效") }
        let names = try inputs?.map { source -> UUID in
            guard let name = UUID(uuidString: source.lastPathComponent),
                  source.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
            else { throw Problem("副本目录无效") }
            return name
        }
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let record = PendingFiles(sessionID: session, folder: id, inputs: names)
        let marker = parent.appendingPathComponent(prefix + UUID().uuidString)
        try JSONEncoder().encode(record).write(to: marker, options: .atomic)
        return marker
    }

    static func finish(_ marker: URL) { try? FileManager.default.removeItem(at: marker) }

    private static func recover(in parent: URL, temporary: Bool, sessionID: UUID) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: parent.path) else { return }
        for name in names where name.hasPrefix(prefix) && UUID(uuidString: String(name.dropFirst(prefix.count))) != nil {
            let marker = parent.appendingPathComponent(name)
            do {
                guard try marker.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]).isRegularFile == true,
                      try marker.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { continue }
                let pending = try JSONDecoder().decode(Self.self, from: Data(contentsOf: marker))
                guard pending.sessionID != sessionID, (pending.inputs == nil) == temporary else { continue }
                let dir = parent.appendingPathComponent(pending.folder.uuidString, isDirectory: true)
                guard names.contains(pending.folder.uuidString) else { finish(marker); continue }
                let props = try dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard props.isDirectory == true, props.isSymbolicLink == false else { continue }
                if let inputs = pending.inputs {
                    let children = try fm.contentsOfDirectory(atPath: dir.path)
                    var retained = Set<UUID>()
                    if children.contains("project.json") {
                        let data = try Data(contentsOf: dir.appendingPathComponent("project.json"), options: .mappedIfSafe)
                        let committed = try JSONDecoder().decode(Committed.self, from: data)
                        guard !committed.pages.isEmpty else { continue }
                        retained = Set(committed.pages.map(\.folder))
                    }
                    for id in inputs where !retained.contains(id) && children.contains(id.uuidString) {
                        try fm.removeItem(at: dir.appendingPathComponent(id.uuidString))
                    }
                    // Only remove an empty directory. Never recursively erase a project.
                    _ = rmdir(dir.path)
                } else {
                    try fm.removeItem(at: dir)
                }
                finish(marker)
            } catch {
                // Locked, unreadable or malformed metadata: retain it for a later start.
                continue
            }
        }
    }

    static func recover(library: URL, temporary: URL, sessionID: UUID? = nil) {
        recover(in: library, temporary: false, sessionID: sessionID ?? session)
        recover(in: temporary, temporary: true, sessionID: sessionID ?? session)
    }
}
