import PDFKit
import SwiftUI

struct Imposition {
    var rows = 2, cols = 2, orientation = 0, sequence = 0
    var gap = 5.0, border = 8.0, note = 0.0
    var stock = 0
    var booklet: Bool { sequence == 3 }
    var nrows: Int { booklet ? 1 : rows }
    var ncols: Int { booklet ? 2 : cols }
    var size: CGSize {
        let paper = [
            CGSize(width: 210, height: 297), CGSize(width: 297, height: 420), CGSize(width: 215.9, height: 279.4),
        ][stock]
        return booklet || orientation == 2 || (orientation == 0 && ncols > nrows)
            ? CGSize(width: paper.height, height: paper.width) : paper
    }
    func groups(_ count: Int) -> [[Int?]] {
        if booklet {
            let n = (count + 3) / 4 * 4
            return stride(from: 0, to: n / 2, by: 2).flatMap { i in
                [[n - 1 - i, i], [i + 1, n - 2 - i]].map { $0.map { $0 < count ? $0 : nil } }
            }
        }
        let k = nrows * ncols
        return stride(from: 0, to: count, by: k).map { start in
            (0..<k).map { j in
                var index = j
                if sequence == 1 { index = j % ncols * nrows + j / ncols }
                if sequence == 2 { index = j / ncols * ncols + ncols - 1 - j % ncols }
                return start + index < count ? start + index : nil
            }
        }
    }
    func write(_ source: Source, to url: URL, style: NotePaper, progress: (Int) -> Void) throws {
        guard !source.encrypted else { throw Problem("请先用所有者密码另存解除保护的副本，再拼版") }
        try source.check()
        let doc = try source.textDocument()
        let w = (size.width - border * 2 - Double(ncols - 1) * gap) / Double(ncols)
        let h = (size.height - border * 2 - Double(nrows - 1) * gap) / Double(nrows)
        guard min(w, h) >= 5 else { throw Problem("格子太小，请减少间距、页边距或行列数") }
        let scale = 72.0 / 25.4
        var pageBox = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".layout-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let ctx = CGContext(temp as CFURL, mediaBox: &pageBox, nil) else { throw Problem("无法创建拼版文件") }
        let sheets = groups(source.pages.count)
        for (i, items) in sheets.enumerated() {
            try Task.checkCancellation()
            progress(i + 1)
            ctx.beginPDFPage(nil)
            ctx.scaleBy(x: scale, y: scale)
            for (slot, index) in items.enumerated() {
                guard let index, let page = doc.page(at: index) else { continue }
                let x = border + Double(slot % ncols) * (w + gap)
                let y = size.height - border - Double(slot / ncols) * (h + gap) - h
                let sidebar = w * note / 100
                let p = source.pages[index]
                let rect = CGRect(x: x, y: y, width: w - sidebar, height: h)
                let rw = p.width / p.mm
                let rh = p.height / p.mm
                let k = min(rect.width / rw, rect.height / rh)
                ctx.saveGState()
                ctx.clip(to: rect)
                ctx.translateBy(x: rect.midX - rw * k / 2, y: rect.midY - rh * k / 2)
                ctx.scaleBy(x: k, y: k)
                // Draw into a PDF context so text and vector artwork stay scalable.
                page.draw(with: .cropBox, to: ctx)
                ctx.restoreGState()
                if sidebar > 0 {
                    ctx.saveGState()
                    ctx.translateBy(x: x + w - sidebar, y: y + h)
                    ctx.scaleBy(x: 1, y: -1)
                    style.single.draw(ctx, size: CGSize(width: sidebar, height: h), original: .null)
                    ctx.restoreGState()
                }
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        let scratch = try RevisionFolder()
        defer { withExtendedLifetime(scratch) {} }
        let verified = scratch.url.appendingPathComponent("sheets.pdf")
        _ = try Engine.write(
            inputs: [["path": temp.path]], boxes: Array(repeating: [], count: sheets.count), options: [:],
            files: [source], target: verified)
        let check = try Engine.call(["inputs": [["path": verified.path]], "validateStreams": true])
        guard check.pages?.count == sheets.count, check.warning == false else { throw Problem("拼版校验失败") }
        try source.check()
        try Task.checkCancellation()
        try FileManager.default.copyItem(at: verified, to: url)
    }
}
extension Toolbox {
    @ViewBuilder var impositionPanel: some View {
        Section("每张纸的版式") {
            HStack {
                ForEach([2, 4, 6, 9], id: \.self) { n in
                    Button("\(n) 合 1") {
                        imposition.sequence = 0
                        imposition.cols = n == 9 ? 3 : 2
                        imposition.rows = n / imposition.cols
                    }
                }
                Button("讲义 + 笔记") {
                    imposition.sequence = 0
                    imposition.cols = 1
                    imposition.rows = 3
                    imposition.note = 36
                }
            }
            Picker("页序", selection: $imposition.sequence) {
                Text("先行后列").tag(0)
                Text("先列后行").tag(1)
                Text("从右向左").tag(2)
                Text("小册子").tag(3)
            }
            if !imposition.booklet {
                Stepper("行数 \(imposition.rows)", value: $imposition.rows, in: 1...8)
                Stepper("列数 \(imposition.cols)", value: $imposition.cols, in: 1...8)
                Picker("方向", selection: $imposition.orientation) {
                    Text("自动").tag(0)
                    Text("纵向").tag(1)
                    Text("横向").tag(2)
                }
            } else {
                Text("横向双面打印，短边翻转。自动补空白到 4 的倍数。")
            }
            Picker("纸张", selection: $imposition.stock) {
                Text("A4").tag(0)
                Text("A3").tag(1)
                Text("Letter").tag(2)
            }
            Slider(value: $imposition.gap, in: 0...25, step: 0.5) { Text("间距 \(decimal(imposition.gap)) mm") }
            Slider(value: $imposition.border, in: 0...30, step: 0.5) {
                Text("外边距 \(decimal(imposition.border)) mm")
            }
            Slider(value: $imposition.note, in: 0...60, step: 1) { Text("右侧笔记 \(Int(imposition.note))%") }
        }
        Section {
            let config = imposition
            let pages = config.groups(file.pages.count)
            Text("预计 \(pages.count) 张版面 · 批注按可见外观绘制。链接、目录及表单交互将丢失。").foregroundStyle(.secondary)
            primary("预览拼版", "核对纸张与阅读顺序") {
                let note = design.note?.single ?? NotePaper(pattern: .lines)
                let origins = pages.map { items in
                    PageOrigin(
                        number: nil, spec: nil,
                        label: "拼版 " + items.compactMap { $0.map { String($0 + 1) } }.joined(separator: ","))
                }
                process("正在拼版…", review: true, origins: origins) { target in
                    try config.write(file, to: target, style: note, progress: progress)
                    return "已生成 \(pages.count) 张版面，请核对页面和批注。"
                }
            }
        }
    }
}
