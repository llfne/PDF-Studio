import PDFKit
import UniformTypeIdentifiers

// Both the private stdio session and an explicitly shared window use the same
// workspace operations. Keep UI state on the main actor and PDF work off it.
@MainActor struct MCPWorkspace {
    let model: Studio
    private var live: Bool { !model.isolated }

    static func call(_ params: JSONObject, on model: Studio) async -> JSONObject {
        do {
            try Task.checkCancellation()
            guard let name = params["name"] as? String,
                let tool = MCPTool.all.first(where: { $0.name == name }),
                params["arguments"] == nil || params["arguments"] is JSONObject
            else { throw Problem("无效的 MCP 工具请求") }
            let arguments = params["arguments"] as? JSONObject ?? [:]
            try tool.validate(arguments)
            let session = Self(model: model)
            let live = session.live
            if name == "pdf_workspace" { return try session.status().payload() }
            guard model.busy.isEmpty, !model.tools, !model.restoring, model.notice.isEmpty,
                !live || (NSApp.modalWindow == nil && model.mainWindow?.attachedSheet == nil)
            else { throw Problem("工作区正忙，请先完成当前操作或关闭弹窗。") }
            if live { model.log("MCP · " + name) }
            if name == "pdf_history" {
                let redo = arguments["action"] as? String == "redo"
                guard let step = redo ? model.future.last : model.past.last else { throw Problem("没有对应的历史记录") }
                try step.file?.check()
                model.travel(redo: redo)
                return try session.status().payload()
            }
            model.busy = "智能体正在处理文稿…"
            defer { model.finish() }
            let operation = Task { try await session.perform(name, arguments) }
            if live {
                // Let the window's Stop button cancel the same work as disabling the bridge.
                model.task = Task {
                    await withTaskCancellationHandler(
                        operation: { _ = await operation.result },
                        onCancel: { operation.cancel() })
                }
            }
            let value = try await withTaskCancellationHandler(
                operation: { try await operation.value },
                onCancel: { operation.cancel() })
            return try value.payload()
        } catch is CancellationError {
            return MCPResult.failure("操作已取消")
        } catch { return MCPResult.failure(error.localizedDescription) }
    }

    static func windowRequest(_ data: Data, model: Studio) async -> Data {
        let params = (try? JSONSerialization.jsonObject(with: data) as? JSONObject) ?? [:]
        let result = await call(params, on: model)
        return (try? JSONSerialization.data(withJSONObject: result)) ?? Data()
    }

    private func describe(_ f: Source) -> JSONObject {
        let recipe = model.design.value(f.id)
        var design: JSONObject = [
            "edges": recipe.edges, "units": recipe.relative ? "fraction" : "mm",
            "mirror": recipe.mirror, "scope": recipe.scope.rawValue, "pages": recipe.range,
            "pattern": String(describing: recipe.note?.pattern ?? .plain),
            "gap": recipe.note?.gap ?? 6,
        ]
        if let paper = recipe.paper { design["fixedSizeMM"] = [paper.width, paper.height] }
        return [
            "id": f.id.uuidString, "name": f.name, "path": f.original.path, "pageCount": f.pages.count,
            "workingCopy": f.folder != nil, "encrypted": f.encrypted, "signed": f.signed, "warning": f.warning,
            "design": design,
        ]
    }

    private func status() -> MCPResult {
        var state: JSONObject = [
            "workspace": live ? "window" : "private", "documents": model.files.map(describe),
            "canUndo": !model.past.isEmpty, "canRedo": !model.future.isEmpty,
            "officeInstalled": OfficeImport.renderer != nil,
        ]
        if let undo = model.past.last { state["undoName"] = undo.name }
        if let redo = model.future.last { state["redoName"] = redo.name }
        if let file = model.current {
            state["selectedId"] = file.id.uuidString
            state["page"] = model.number + 1
        }
        return MCPResult(state)
    }

    private func document(_ id: String?) throws -> Source {
        if let id {
            guard let uuid = UUID(uuidString: id), let f = model.files.first(where: { $0.id == uuid })
            else { throw Problem("找不到文稿，请用 pdf_workspace 获取当前工作区的 ID。") }
            return f
        }
        guard let f = model.current else { throw Problem("请先使用 pdf_import 导入文稿。") }
        return f
    }

    private func documents(_ args: JSONObject) throws -> [Source] {
        guard let ids = args["documentIds"] as? [String] else {
            return [try document(args["documentId"] as? String)]
        }
        let files = try ids.map { try document($0) }
        guard Set(files.map(\.id)).count == files.count else { throw Problem("列表中有重复的文稿 ID。") }
        return files
    }

    private func batchResult(_ files: [Source]) -> MCPResult {
        var info: JSONObject = [
            "documents": files.map(describe), "documentIds": files.map { $0.id.uuidString },
            "pageCount": files.reduce(0) { $0 + $1.pages.count },
        ]
        if let current = model.current {
            info["selectedId"] = current.id.uuidString
            info["page"] = model.number + 1
        }
        return MCPResult(info)
    }

    private func path(_ path: String, output: Bool) throws -> URL {
        guard path.hasPrefix("/"), !path.hasSuffix("/") else {
            throw Problem("请提供本机文件的绝对路径。")
        }
        let url = URL(fileURLWithPath: path, isDirectory: false)
        let ext = url.pathExtension.lowercased()
        if output {
            guard ext == "pdf" else { throw Problem("仅可导出为 .pdf 文件。") }
            guard !FileManager.default.fileExists(atPath: path),
                (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) == nil
            else { throw Problem("目标文件已存在，请换一个新文件名。") }
        } else {
            guard
                ext == "pdf" || OfficeImport.accepts(url)
                    || UTType(filenameExtension: ext)?.conforms(to: .image) == true
            else { throw Problem("仅支持本机 PDF、图片、Word 和 PPT。") }
            _ = try FileStamp(url)
        }
        return url
    }

    private func importDocuments(_ args: JSONObject) async throws -> MCPResult {
        let paths = args["paths"] as? [String] ?? [args["path"] as? String ?? ""]
        let batch = args["paths"] != nil
        var seen = Set<URL>()
        let urls = try paths.enumerated().map { index, value -> URL in
            do {
                let url = try path(value, output: false)
                guard seen.insert(url.standardizedFileURL).inserted else { throw Problem("重复的文稿路径。") }
                return url
            } catch {
                throw Problem("第 \(index+1) 项 · \(error.localizedDescription)")
            }
        }
        // Stage conversions privately. A bad file or cancellation must not leave
        // partial changes in the window, its history, or its session manifest.
        let staging = Studio(isolated: true)
        let original = model.files
        staging.files = original
        var office: URL?
        var imported = [Source]()
        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            do {
                if !staging.selectLoaded(url) {
                    let isOffice = OfficeImport.accepts(url)
                    if isOffice && office == nil {
                        office = try await OfficeImport.prepare { model.busy = $0 }
                    }
                    model.busy = "正在导入 \(index+1)/\(urls.count) · \(url.lastPathComponent)"
                    try await staging.importSource(url, office: isOffice ? office : nil, interactive: false)
                }
                guard let file = staging.current, file.original == url else { throw Problem("无法读取文稿。") }
                imported.append(file)
            } catch is CancellationError { throw CancellationError() } catch {
                throw Problem("第 \(index+1) 项「\(url.lastPathComponent)」导入失败，工作区未更改。\(error.localizedDescription)")
            }
        }
        try Task.checkCancellation()
        for file in imported { try file.check() }
        guard model.files.map(\.contentID) == original.map(\.contentID) else {
            throw Problem("导入期间工作区已更改，请检查文稿列表后重试。")
        }
        for (old, next) in zip(original, staging.files) where old.contentID != next.contentID {
            model.forget(old.id, removing: false)
        }
        model.files = staging.files
        model.select(imported.last)
        return batch ? batchResult(imported) : MCPResult(describe(imported[0]))
    }

    private func perform(_ name: String, _ args: JSONObject) async throws -> MCPResult {
        try Task.checkCancellation()
        if name == "pdf_import" { return try await importDocuments(args) }
        if name == "pdf_set_margins" { return try setMargins(args) }
        if name == "pdf_export" { return try await export(args) }
        let file = try document(args["documentId"] as? String)
        if name == "pdf_close" {
            guard !live else { throw Problem("请在窗口中手动移除文稿，避免丢失修改。") }
            model.remove(file)
            return status()
        }
        try file.check()
        let page = (args["page"] as? Int) ?? (file.id == model.selected ? model.number + 1 : 1)
        guard (1...file.pages.count).contains(page) else { throw Problem("页码超出范围，共 \(file.pages.count) 页。") }
        switch name {
        case "pdf_select":
            model.select(file)
            model.page = page - 1
            model.go(model.page)
            return status()
        case "pdf_page":
            let recipe = model.design.value(file.id)
            return try await Self.page(
                file, page, recipe, policy: model.prefs, preview: args["preview"] as? Bool == true,
                offset: args["textOffset"] as? Int ?? 0)
        case "pdf_search":
            let hits = try await Self.search(file, query: args["query"] as? String ?? "")
            let offset = args["offset"] as? Int ?? 0
            let slice = hits.dropFirst(offset).prefix(100)
            var result: JSONObject = [
                "id": file.id.uuidString, "matchingPages": hits.count, "offset": offset,
                "hits": slice.map {
                    ["page": $0.id + 1, "count": $0.count, "excerpt": $0.excerpt] as JSONObject
                },
            ]
            if offset + slice.count < hits.count { result["nextOffset"] = offset + slice.count }
            return MCPResult(result)
        case "pdf_arrange", "pdf_compress", "pdf_stamp", "pdf_process_scan":
            let next = try await Self.revision(file, name: name, args: args)
            try Task.checkCancellation()
            let labels = [
                "pdf_arrange": "整理页面", "pdf_compress": "智能压缩", "pdf_stamp": "水印与页码", "pdf_process_scan": "扫描处理",
            ]
            model.apply(next, named: labels[name] ?? name)
            return MCPResult(describe(next))
        default: throw Problem("当前工作区不支持此工具。")
        }
    }

    private func setMargins(_ args: JSONObject) throws -> MCPResult {
        let files = try documents(args)
        let edges = ["left", "top", "right", "bottom"].map { (args[$0] as? NSNumber)?.stringValue ?? "0" }
        let pages = args["pages"] as? String
        let pattern = Ruling.allCases.first { String(describing: $0) == args["pattern"] as? String } ?? .plain
        let note = pattern == .plain ? nil : NotePaper(pattern: pattern, gap: args["gap"] as? Double ?? 6)
        let recipe = Recipe(
            edges: edges, mirror: args["mirror"] as? Bool ?? false,
            scope: pages == nil ? .all : .range, range: pages ?? "", note: note)
        let rule = try recipe.compile()
        var design = model.design
        design.independent = true
        for file in files {
            try Task.checkCancellation()
            try file.check()
            guard rule.selection.allSatisfy({ $0.upperBound <= file.pages.count }) else {
                throw Problem("「\(file.name)」指定页码超出范围，共 \(file.pages.count) 页。")
            }
            try Self.validate(file, rule, file.pages.indices)
            design.items[file.id] = recipe
        }
        try Task.checkCancellation()
        model.design = design
        if args["documentIds"] != nil { return batchResult(files) }
        if model.selected != files[0].id { model.select(files[0]) }
        return MCPResult(describe(files[0]))
    }

    private nonisolated static func search(_ file: Source, query: String) async throws -> [SearchHit] {
        try file.search(query)
    }

    private nonisolated static func validate(_ file: Source, _ rule: Rule, _ indices: Range<Int>) throws {
        for i in indices {
            if let message = rule.validate(file.pages[i], i + 1) { throw Problem(file.name + " · " + message) }
        }
    }

    private nonisolated static func page(
        _ file: Source, _ page: Int, _ recipe: Recipe, policy: Preferences, preview: Bool, offset: Int
    ) async throws -> MCPResult {
        let i = page - 1
        let size = file.pages[i]
        let rule = try recipe.compile()
        try validate(file, rule, i..<page)
        let margin = rule.margins(size, page)
        let doc = try file.textDocument()
        let text = doc.page(at: i).map { file.readingText($0, index: i) } ?? ""
        let hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        func mm(_ n: Double) -> Double { (n * 1000).rounded() / 1000 }
        let maxLength = 16000
        guard let start = text.index(text.startIndex, offsetBy: offset, limitedBy: text.endIndex) else {
            throw Problem("文字偏移量超出本页范围。")
        }
        let end = text.index(start, offsetBy: maxLength, limitedBy: text.endIndex) ?? text.endIndex
        var info: JSONObject = [
            "id": file.id.uuidString, "page": page, "rotation": size.rotation,
            "pageCount": file.pages.count, "hasText": hasText,
            "widthMM": mm(size.width), "heightMM": mm(size.height),
            "outputWidthMM": mm(size.width + margin.left + margin.right),
            "outputHeightMM": mm(size.height + margin.top + margin.bottom),
            "text": String(text[start..<end]), "truncated": end != text.endIndex,
        ]
        if !hasText { info["hint"] = "本页没有可提取文字。如为扫描件，可用 pdf_process_scan 开启 ocr 后重试。" }
        if end != text.endIndex { info["nextTextOffset"] = offset + maxLength }
        guard preview else { return MCPResult(info) }
        var source = file
        var index = i
        if !margin.zero || policy.stripping {
            let folder = try RevisionFolder()
            let target = folder.url.appendingPathComponent(file.url.lastPathComponent)
            let job = Job(files: [file], range: i..<page, name: file.name, rules: [file.id: rule], policy: policy)
            _ = try job.write(to: target, rule: rule)
            source = try file.revision(folder)
            index = 0
        }
        try Task.checkCancellation()
        guard let raster = Renderer(source, includeAnnotations: true).raster(index, 1024),
            let jpeg = NSBitmapImageRep(cgImage: raster).representation(
                using: .jpeg, properties: [.compressionFactor: 0.88])
        else { throw Problem("无法渲染此页。") }
        try file.check()
        return MCPResult(info, image: jpeg)
    }

    private nonisolated static func revision(_ file: Source, name: String, args: JSONObject) async throws -> Source
    {
        let folder = try RevisionFolder()
        let target = folder.url.appendingPathComponent(file.url.lastPathComponent)
        if name == "pdf_process_scan" {
            let flow = Flow(
                borders: args["borders"] as? Bool ?? false, deskew: args["deskew"] as? Bool ?? false,
                trim: args["trim"] as? Bool ?? false, ocr: args["ocr"] as? Bool ?? false, compact: false,
                orient: args["orient"] as? Bool ?? false)
            guard flow.enabled else { throw Problem("请至少选择一个扫描处理步骤。") }
            try flow.run(file, recipe: Recipe(), to: target) { _ in }
            return try file.revision(folder)
        }
        if name == "pdf_stamp" {
            let stamp = Stationery(
                mark: args["watermark"] as? String ?? "", header: args["header"] as? String ?? "",
                footer: args["footer"] as? String ?? "", numbered: args["numbered"] as? Bool ?? false,
                range: args["pages"] as? String ?? "")
            _ = try stamp.write(file, to: target) { _ in }
            return try file.revision(folder)
        }
        if name == "pdf_compress" {
            let level =
                ["lossless", "high", "balanced", "small"].firstIndex(of: args["quality"] as? String ?? "") ?? 0
            _ = try Compression(level: level).write(file, to: target) { _ in }
            return try file.revision(folder)
        }
        let order =
            try (args["order"] as? String).map { try pageOrder($0, count: file.pages.count) }
            ?? Array(1...file.pages.count)
        let rotation = Int(args["rotate"] as? String ?? "0") ?? 0
        guard rotation != 0 || order != Array(1...file.pages.count) else { throw Problem("未指定页面变更。") }
        let tiles = order.map { index -> Tile in
            var tile = Tile(index - 1)
            tile.turn = rotation
            return tile
        }
        _ = try file.arrange(tiles, target: target)
        var next = try file.revision(folder)
        next.ancestry = order.map { file.provenance($0 - 1) }
        return next
    }

    private func export(_ args: JSONObject) async throws -> MCPResult {
        let target = try path(args["path"] as? String ?? "", output: true)
        let files = try documents(args)
        guard files.count == 1 || !files.contains(where: { $0.encrypted }) else {
            throw Problem("合并会移除加密保护，请在应用中确认并导出。")
        }
        var range: Range<Int>?
        if args["firstPage"] != nil || args["lastPage"] != nil {
            let start = args["firstPage"] as? Int ?? 1
            let end = args["lastPage"] as? Int ?? files[0].pages.count
            guard files.count == 1, start <= end, end <= files[0].pages.count else {
                throw Problem("请为单份文稿指定有效的连续页段。")
            }
            range = (start - 1)..<end
        }
        var job = Job(
            files: files, range: range, name: target.lastPathComponent,
            chapters: files.count > 1 && model.chapters,
            chapterNames: model.chapterNames, chapterStyle: model.chapterStyle)
        job.policy = model.prefs
        for f in files {
            let rule = try model.design.value(f.id).compile()
            if rule.scope == .range && !rule.selection.contains(where: { $0.lowerBound <= f.pages.count }) {
                throw Problem("「" + f.name + "」中没有符合设计范围的页码。")
            }
            try Self.validate(f, rule, range ?? f.pages.indices)
            job.rules[f.id] = rule
        }
        return try await Self.write(job, to: target)
    }

    private nonisolated static func write(_ job: Job, to target: URL) async throws -> MCPResult {
        var warnings = try Job.inspect([job])
        if job.files.contains(where: { $0.signed }) { warnings.append("副本无法保留原数字签名的有效性。") }
        try Task.checkCancellation()
        if try job.write(to: target, rule: Recipe().compile()) { warnings.append("文档含修复警告，请核对成品。") }
        let count = job.range?.count ?? job.files.reduce(0) { $0 + $1.pages.count }
        return MCPResult(["path": target.path, "pageCount": count, "warnings": warnings])
    }
}
