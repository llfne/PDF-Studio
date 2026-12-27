import AppKit

extension Studio {
    // Render through the export pipeline so paper, margin scopes and rotation
    // match the output, independently of zoom and editor overlays.
    nonisolated static func pagePNG(_ source: Source, at index: Int, recipe: Recipe, policy: Preferences) throws
        -> Data
    {
        let rule = try recipe.compile()
        guard source.pages.indices.contains(index) else { throw Problem("页码超出范围") }
        if let reason = rule.validate(source.pages[index], index + 1) { throw Problem(reason) }
        let folder = try RevisionFolder()
        let job = Job(
            files: [source], range: index..<(index + 1), name: source.name, rules: [source.id: rule],
            policy: policy)
        _ = try job.write(to: folder.url.appendingPathComponent(source.url.lastPathComponent), rule: rule)
        let page = try source.revision(folder)
        guard let bitmap = Renderer(page, includeAnnotations: true).raster(0, 2400),
            let image = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])
        else {
            throw Problem("无法生成本页图片")
        }
        return image
    }

    func copyPageImage(to board: NSPasteboard = .general) {
        guard let source = current, busy.isEmpty, !tools else { return }
        let settings = recipe
        let index = number
        let options = prefs
        busy = "正在生成本页图片…"
        task = Task {
            defer { finish() }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try Self.pagePNG(source, at: index, recipe: settings, policy: options)
                }.value
                try Task.checkCancellation()
                board.clearContents()
                guard board.setData(data, forType: .png) else { throw Problem("无法写入剪贴板") }
                log("已复制第 \(index+1) 页图片")
            } catch is CancellationError {} catch { notice = error.localizedDescription }
        }
    }
}
