import Foundation

enum StorageBudget {
    static let reserve: Int64 = 192 * 1024 * 1024
    static let large: Int64 = 256 * 1024 * 1024

    static func require(_ bytes: Int64, at directory: URL) throws {
        let fm = FileManager.default
        var dir = directory
        while !fm.fileExists(atPath: dir.path) && dir.path != "/" {
            let parent = dir.deletingLastPathComponent()
            guard parent != dir else { break }
            dir = parent
        }
        guard let stats = try? fm.attributesOfFileSystem(forPath: dir.path),
              let free = (stats[.systemFreeSize] as? NSNumber)?.int64Value else { return }
        try validate(bytes, free: free)
    }

    static func validate(_ bytes: Int64, free: Int64) throws {
        guard bytes >= 0, free >= reserve, bytes <= free - reserve else {
            let estimate = bytes > 0 ? "预计至少需要 " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + " 可用空间。" : ""
            throw Problem("可用空间不足。" + estimate + "请释放空间或分批导出，原稿不会被覆盖。")
        }
    }

    static func size(_ file: URL) -> Int64 {
        Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
}
