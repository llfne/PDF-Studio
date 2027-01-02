import SwiftUI
import PDFKit
import ZIPFoundation

struct Delivery {
    enum Mode: String, CaseIterable {
        case one = "整份 PDF"
        case chapters = "按书签拆章"
        case every = "按固定页数拆分"
        case files = "按来源分别导出"
        case images = "逐页图片 PNG"
    }
    var mode = Mode.one
    var interval = 1
    var filename = ""
    var title = ""
    var author = ""
    var subject = ""
    var keywords = ""
    var lock = false
    var password = ""
    var owner = ""
    var printing = true
    var copying = false
    var editing = false

    func validate() throws {
        guard lock && mode != .images else { return }
        for p in [password, owner] {
            guard (1...127).contains(p.utf8.count), !p.contains("\0"), !p.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
            else { throw Problem("请填写两个密码，各不超过 127 个 UTF-8 字节，不能全为空格。") }
        }
        guard owner != password else { throw Problem("打开密码与权限密码必须不同。") }
    }

    // Flatten outlines to one destination per page. Never copy actions, scripts or URLs.
    static func titles(in doc: PDFDocument) -> [Int:String] {
        guard let root = doc.outlineRoot else { return [:] }
        var seen = Set<ObjectIdentifier>(), titles = [Int:String]()
        func walk(_ entry: PDFOutline, _ depth: Int) {
            guard depth < 64, seen.count < 10000, seen.insert(ObjectIdentifier(entry)).inserted else { return }
            if let page = (entry.destination ?? (entry.action as? PDFActionGoTo)?.destination)?.page,
               let label = entry.label?.trimmingCharacters(in:.whitespacesAndNewlines), !label.isEmpty {
                let i = doc.index(for: page)
                if i < doc.pageCount && titles[i] == nil { titles[i] = String(label.prefix(160)) }
            }
            for n in 0..<min(entry.numberOfChildren,10000) {
                if seen.count >= 10000 { break }
                if let child = entry.child(at:n) { walk(child,depth+1) }
            }
        }
        walk(root,0)
        return titles
    }

    func finish(_ input: URL, marks: [String], to url: URL, parts: [URL] = [],
                backgrounds: [[String: Any]] = [], progress: (Double) -> Void = { _ in }) throws {
        try validate()
        let fm = FileManager.default
        guard !fm.fileExists(atPath:url.path) else { throw Problem("文件已存在，请另存副本。") }
        let next = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? fm.removeItem(at:next) }
        var settings: [String:Any] = ["marks": marks, "Title": title, "Author": author, "Subject": subject, "Keywords": keywords]
        if lock {
            settings["openPassword"] = password
            settings["ownerPassword"] = owner
            settings["copy"] = copying
            settings["edit"] = editing
            settings["print"] = printing
        }
        let large = !backgrounds.isEmpty || !parts.isEmpty || StorageBudget.size(input) >= StorageBudget.large
        settings["parts"] = parts.map(\.path)
        settings["backgrounds"] = backgrounds
        settings["large"] = large
        var spaceError: Error?
        var last = -1
        let message = MIWritePDF(input.path, next.path, settings) { percent in
            if Task.isCancelled || spaceError != nil { return false }
            if Int(percent) > last {
                if large {
                    do { try StorageBudget.require(0, at: next.deletingLastPathComponent()) }
                    catch { spaceError = error; return false }
                }
                last = Int(percent)
                progress(Double(percent) / 100)
            }
            return true
        }
        try Task.checkCancellation()
        if let spaceError { throw spaceError }
        if let message { throw Problem(message) }
        guard let pdf = PDFDocument(url:next), pdf.isEncrypted == lock,
              !lock || (pdf.isLocked && pdf.unlock(withPassword: password)),
              pdf.pageCount == marks.count else { throw Problem("输出页数或密码校验失败。") }
        try Task.checkCancellation()
        try fm.moveItem(at:next,to:url)
    }

    func groups(_ pages: [MobilePage]) throws -> [[Int]] {
        guard !pages.isEmpty else { throw Problem("文稿为空") }
        switch mode {
        case .one: return [Array(pages.indices)]
        case .chapters:
            var starts = pages.indices.filter { $0 == 0 || pages[$0].bookmark != nil }
            guard starts.count > 1 else { throw Problem("请先在第二页或后面的页面添加章节书签。") }
            starts.append(pages.count)
            return zip(starts,starts.dropFirst()).map { Array($0..<$1) }
        case .every, .images:
            guard interval > 0 && interval <= 10000 else { throw Problem("每份页数应在 1 到 10000 之间。") }
            let step = mode == .every ? interval : 1
            return stride(from:0,to:pages.count,by:step).map { Array($0..<min(pages.count,$0+step)) }
        case .files:
            var order = [URL](), groups = [URL:[Int]]()
            for (i,page) in pages.enumerated() {
                if groups[page.sourceURL] == nil { order.append(page.sourceURL) }
                groups[page.sourceURL,default:[]].append(i)
            }
            return order.compactMap { groups[$0] }
        }
    }

    func deliver(_ pages: [MobilePage], recipe: Recipe, to folder: URL,
                 progress: (Double) -> Void = { _ in }) throws -> URL {
        try Task.checkCancellation()
        let groups = try groups(pages)
        try validate()
        let fm = FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:false)
        var success = false
        defer { if !success { try? fm.removeItem(at:folder) } }
        let prefix = FileOutput.stem(filename.isEmpty ? pages[0].name : filename)
        if mode == .one {
            let url = folder.appendingPathComponent(prefix + "-成品.pdf")
            try MobileEngine.export(pages,recipe:recipe,indices:groups[0],to:url,delivery:self,progress:progress)
            try Task.checkCancellation()
            success = true
            return url
        }
        let output = folder.appendingPathComponent(prefix + "-分件.zip")
        let archive = try Archive(url:output,accessMode:.create)
        for (number,indices) in groups.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                func report(_ fraction: Double) {
                    progress((Double(number) + fraction) / Double(groups.count))
                }
                let first = pages[indices[0]]
                let label = mode == .chapters ? (first.bookmark ?? "前言") : (mode == .files ? first.name : prefix)
                let safe = label.components(separatedBy:CharacterSet(charactersIn:"/\\:*?\"<>|").union(.controlCharacters)).joined(separator:"-")
                let ext = mode == .images ? ".png" : ".pdf"
                let name = String(format:"%04d-",number+1) + (lock && mode != .images ? "文稿" : FileOutput.stem(safe)) + ext
                let part = folder.appendingPathComponent(name)
                defer { try? fm.removeItem(at:part) }
                if mode == .images {
                    guard let data = try MobileEngine.preview(first,recipe:recipe,index:indices[0],maxPixel:2400).pngData()
                    else { throw Problem("无法生成本页图片") }
                    try data.write(to:part)
                    report(0.75)
                } else {
                    try MobileEngine.export(pages, recipe: recipe, indices: indices, to: part, delivery: self) {
                        report(0.75 * $0)
                    }
                }
                try Task.checkCancellation()
                let length = StorageBudget.size(part)
                guard length > 0 else { throw Problem("无法读取导出分件。") }
                try StorageBudget.require(length, at: folder)
                let handle = try FileHandle(forReadingFrom: part)
                defer { try? handle.close() }
                // Preserve ZIP64 offsets. Check cancellation while adding a single
                // large chapter, including the last entry of the archive.
                var lastStep = -1
                try archive.addEntry(with: name, type: .file, uncompressedSize: length,
                                     bufferSize: 1024 * 1024) { position, count in
                    try Task.checkCancellation()
                    return try autoreleasepool {
                        let bytes = try handle.read(upToCount: count) ?? Data()
                        guard bytes.count == count else { throw Problem("分件读取不完整。") }
                        let fraction = Double(position + Int64(count)) / Double(length)
                        let step = Int(fraction * 100)
                        if step != lastStep {
                            lastStep = step
                            report(0.75 + 0.25 * fraction)
                        }
                        return bytes
                    }
                }
                try Task.checkCancellation()
            }
        }
        guard try Archive(url:output,accessMode:.read).reduce(0, { n, _ in n + 1 }) == groups.count
        else { throw Problem("分件数量校验失败") }
        try Task.checkCancellation()
        success = true
        return output
    }
}
