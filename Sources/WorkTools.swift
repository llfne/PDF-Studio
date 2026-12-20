import PDFKit
import SwiftUI

struct ReviewItem: Identifiable {
    let id = UUID()
    let source: Source
    let message: String
}
extension Toolbox {
    func groupName(_ entry: Tool) -> String? {
        switch entry {
        case .grid: return "工作台"
        case .pages: return "页面与目录"
        case .properties: return "文档设置"
        case .pictures: return "图像与文字"
        case .rename: return "批量与高级"
        default: return nil
        }
    }

    func process(
        _ title: String, review: Bool, origins: [PageOrigin]? = nil, work: @escaping (URL) throws -> String
    ) {
        attempt {
            let dir = review ? try RevisionFolder() : nil
            guard
                let target = dir?.url.appendingPathComponent(file.url.lastPathComponent) ?? saveURL(tool.rawValue)
            else { return }
            var staged: Source?
            run(title) {
                let message = try work(target)
                if let dir {
                    try Task.checkCancellation()
                    staged = try file.revision(dir)
                    if let origins {
                        guard origins.count == staged?.pages.count else { throw Problem("页码来源数量不一致") }
                        staged?.ancestry = origins
                    }
                    try Task.checkCancellation()
                }
                return message
            } finished: { message in
                if let staged {
                    preview = ReviewItem(source: staged, message: message)
                } else {
                    result = target
                }
            }
        }
    }
    @ViewBuilder var processingTools: some View {
        if tool == .scanPages {
            Section("扫描页面") {
                Picker("操作", selection: $trimming) {
                    Text("自动裁白边").tag(true)
                    Text("双页切分").tag(false)
                }.pickerStyle(.segmented)
                TextField("页码", text: $scanRange, prompt: Text("留空处理全部，例如 2-5, 8"))
                if trimming {
                    field("保留白边", $padding)
                    Text("逐页检测近白背景，保留空白页。浅色内容、阴影和装订线可能影响结果，请对照预览。")
                } else {
                    Slider(value: $fraction, in: 10...90, step: 0.5) { Text("距左边 \(decimal(fraction))%") }
                    Toggle("先右页，后左页", isOn: $rightFirst)
                    Text("按显示方向纵切，未选择的页面保留。书签指向切分后的第一页。")
                }
                Text("裁切与切分只改变可见范围，不能抹除敏感信息。").foregroundStyle(.secondary)
                primary("生成对比预览", "核对后可应用或另存") {
                    let selected = Set(try indices(scanRange))
                    if trimming {
                        let pad = try number(padding)
                        process("正在分析白边…", review: true) { target in
                            let n = try file.cropWhite(selected, padding: pad, target: target, progress: progress)
                            return "已裁切 \(n) 页。请核对四边与浅色内容。"
                        }
                    } else {
                        let ratio = fraction / 100
                        let rtl = rightFirst
                        let sources = file.pages.indices.flatMap { i -> [PageOrigin] in
                            let source = file.provenance(i)
                            guard selected.contains(i + 1) else { return [source] }
                            return (rtl ? ["右半页", "左半页"] : ["左半页", "右半页"]).map { name in
                                var item = source
                                item.label += " · " + name
                                return item
                            }
                        }
                        process("正在切分…", review: true, origins: sources) { target in
                            _ = try file.splitSpreads(selected, fraction: ratio, rtl: rtl, target: target)
                            return "已切分 \(selected.count) 页。请检查切分线与阅读顺序。"
                        }
                    }
                }
            }
        } else if tool == .compress {
            Section("比较候选文件，保留最小结果") {
                Picker("模式", selection: $compression.level) {
                    ForEach(Compression.names.indices, id: \.self) { i in Text(Compression.names[i]).tag(i) }
                }.pickerStyle(.segmented)
                if compression.level == 4 { field("目标大小", $compression.megabytes, "MB") }
                if compression.level == 5 {
                    Slider(value: $compression.quality, in: 20...100, step: 1) {
                        Text("JPEG 质量 \(Int(compression.quality))%")
                    }
                    Slider(value: $compression.edge, in: 600...6000, step: 100) {
                        Text("最长边 \(Int(compression.edge)) px")
                    }
                }
                Text("无损模式优化结构及黑白图。其他模式可能缩小并有损重编码普通 RGB 图片，保留文字与矢量图。蒙版、特殊色彩及超大图片会跳过。")
                Text("目标大小按 1 MB = 1,000,000 字节计算，无法保证达到。建议最后执行压缩。").foregroundStyle(.secondary)
                primary("试压并对比", "对比文件大小与页面质量") {
                    let settings = compression
                    process("正在试压…", review: true) { target in
                        try settings.write(file, to: target) { i in
                            DispatchQueue.main.async { status = "正在比较第 \(i) 个压缩方案…" }
                        }
                    }
                }
            }
        } else {
            Section("水印") {
                if let logo = stamp.logo {
                    HStack {
                        Text(logo.lastPathComponent)
                        Button("移除图片") { stamp.logo = nil }
                    }
                } else {
                    TextField("文字", text: $stamp.mark, prompt: Text("留空不添加水印"))
                    Button("选择图片…") {
                        let p = NSOpenPanel()
                        p.allowedContentTypes = [.image]
                        if p.runModal() == .OK { stamp.logo = p.url }
                    }
                }
                if stamp.logo != nil || !stamp.mark.isEmpty {
                    Slider(value: $stamp.opacity, in: 1...100, step: 1) { Text("不透明度 \(Int(stamp.opacity))%") }
                    Slider(value: $stamp.angle, in: -90...90, step: 1) { Text("角度 \(Int(stamp.angle))°") }
                    Toggle("平铺", isOn: $stamp.tile)
                }
            }
            Section("页眉、页脚与可见页码") {
                TextField("页眉", text: $stamp.header)
                TextField("页脚", text: $stamp.footer)
                Text("可插入 {文件名}、{日期}、{页码}、{总页数}。自定义页码格式时可关闭自动页码。").foregroundStyle(.secondary)
                Toggle("自动添加页码", isOn: $stamp.numbered)
                if stamp.numbered {
                    Toggle("奇偶页靠外侧", isOn: $stamp.outside)
                    Toggle("罗马数字", isOn: $stamp.roman)
                }
                Slider(value: $stamp.size, in: 7...24, step: 1) { Text("字号 \(Int(stamp.size)) pt") }
                HStack {
                    field("跳过开头", $stamp.skip, "页")
                    field("起始页码", $stamp.start, "")
                }
                TextField("应用范围", text: $stamp.range, prompt: Text("留空全部，使用原页码，例如 3-10"))
                primary("生成对比预览", "核对后可应用或另存") {
                    let settings = stamp
                    process("正在生成图层…", review: true) { target in
                        try settings.write(file, to: target, progress: progress)
                    }
                }
            }
        }
    }
}

// PDFView uses asynchronous tiled layers that are not always ready on sheet
// presentation. A bounded page image also lets both panels use the same zoom.
private struct ComparisonPage: View {
    let file: Source
    let index: Int
    let zoom: Double
    @State private var image: CGImage?
    @State private var error = ""
    var body: some View {
        GeometryReader { area in
            let spec = file.pages[index]
            let k = max(0, min((area.size.width - 20) / spec.width, (area.size.height - 20) / spec.height)) * zoom
            ScrollView([.horizontal, .vertical]) {
                Group {
                    if let image {
                        Image(decorative: image, scale: 2).resizable().interpolation(.high)
                            .frame(width: spec.width * k, height: spec.height * k)
                            .background(.white).shadow(radius: 2).padding(8)
                    } else if !error.isEmpty {
                        Text(error).foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }.frame(minWidth: area.size.width, minHeight: area.size.height)
            }.background(Color(nsColor: .underPageBackgroundColor))
        }.task(id: index) {
            image = nil
            error = ""
            let input = file
            let i = index
            let worker = Task.detached(priority: .userInitiated) { () throws -> CGImage in
                let doc = try input.textDocument()
                let p = input.pages[i]
                let factor = 2200 / max(p.width, p.height)
                let size = CGSize(width: max(1, p.width * factor), height: max(1, p.height * factor))
                try Task.checkCancellation()
                guard let page = doc.page(at: i),
                    let result = page.thumbnail(of: size, for: .cropBox).cgImage(
                        forProposedRect: nil, context: nil, hints: nil)
                else { throw Problem("无法预览此页") }
                return result
            }
            do {
                let img = try await withTaskCancellationHandler(
                    operation: { try await worker.value }, onCancel: { worker.cancel() })
                if !Task.isCancelled { image = img }
            } catch let failure { if !Task.isCancelled { error = failure.localizedDescription } }
        }
    }
}

struct RevisionReview: View {
    let original: Source, next: Source, message: String, initialPage: Int
    let apply: () -> Void, save: () -> Void
    @Environment(\.dismiss) var close
    @State private var left = 1
    @State private var right = 1
    @State private var linked = true
    @State private var wipe = false
    @State private var fraction = 0.5
    @State private var zoom = 1.0
    func panel(_ file: Source, _ title: String, _ page: Binding<Int>) -> some View {
        VStack {
            HStack {
                Text(title).bold()
                Spacer()
                TextField("", value: page, format: .number.grouping(.never)).frame(width: 55)
                Text("/ \(file.pages.count)")
                Stepper("", value: page, in: 1...file.pages.count).labelsHidden()
            }
            ComparisonPage(file: file, index: min(file.pages.count, max(page.wrappedValue, 1)) - 1, zoom: zoom)
        }
    }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("对比预览").font(.title2.bold())
                Spacer()
                Button("适合整页") { zoom = 1 }
                Slider(value: $zoom, in: 1...5, step: 0.25).frame(width: 120)
                Text("\(Int(zoom*100))%").monospacedDigit()
                Toggle("滑动对比", isOn: $wipe)
                Toggle("同步页码", isOn: $linked)
            }
            if wipe {
                GeometryReader { area in
                    ZStack(alignment: .leading) {
                        ComparisonPage(file: next, index: min(next.pages.count, max(right, 1)) - 1, zoom: zoom)
                        ComparisonPage(
                            file: original, index: min(original.pages.count, max(left, 1)) - 1, zoom: zoom
                        )
                        .mask(alignment: .leading) { Rectangle().frame(width: area.size.width * fraction) }
                        Rectangle().fill(Color.accentColor).frame(width: 2).offset(x: area.size.width * fraction)
                    }.contentShape(Rectangle()).gesture(
                        DragGesture(minimumDistance: 0).onChanged {
                            fraction = min(1, max(0, $0.location.x / max(1, area.size.width)))
                        })
                }
                HStack {
                    Stepper("处理前 \(left)", value: $left, in: 1...original.pages.count)
                    Slider(value: $fraction, in: 0...1)
                    Stepper("处理后 \(right)", value: $right, in: 1...next.pages.count)
                }
            } else {
                HStack {
                    panel(original, "处理前", $left)
                    panel(next, "处理后", $right)
                }
            }
            HStack {
                Text(message).lineLimit(3).help(message)
                Spacer()
                Button("返回调整") { close() }.keyboardShortcut(.cancelAction)
                Button("另存副本…", action: save)
                Button("应用到工作副本", action: apply).buttonStyle(.borderedProminent)
            }
            if next.warning || next.signed {
                Text("文稿含签名或修复警告，请核对输出。修改可能使签名失效。").foregroundStyle(.orange)
            }
        }.padding(18).frame(width: 900, height: 600)
            .onAppear {
                linked = original.pages.count == next.pages.count
                left = initialPage
                right = min(initialPage, next.pages.count)
            }
            .onChange(of: left) { if linked { right = min(next.pages.count, max(1, $0)) } }
            .onChange(of: right) { if linked { left = min(original.pages.count, max(1, $0)) } }
    }
}
