import SwiftUI
import UniformTypeIdentifiers

extension Toolbox {
    @ViewBuilder var pictureTools: some View {
        if tool == .pictures {
            Section("每张图片生成一页") {
                HStack {
                    Button("添加图片…") {
                        let p = NSOpenPanel()
                        p.allowedContentTypes = [.image]
                        p.allowsMultipleSelection = true
                        if p.runModal() == .OK { images += p.urls }
                    }.help("选择本机支持的图片格式，按列表顺序合并")
                    Button("清空") { images = [] }.disabled(images.isEmpty)
                    Spacer()
                    field("纸张宽度", $imageWidth)
                }
                ForEach(images.indices, id: \.self) { i in
                    HStack {
                        Text("\(i+1). " + images[i].lastPathComponent).lineLimit(1)
                        Spacer()
                        Button("上移") { if i > 0 { images.swapAt(i, i - 1) } }.disabled(i == 0)
                        Button("移除") { if images.indices.contains(i) { images.remove(at: i) } }
                    }
                }
                Text("高度跟随原图比例。生成后可在主窗口与其他 PDF 混合合并。").foregroundStyle(.secondary)
                primary("合成 PDF…") {
                    guard !images.isEmpty else { throw Problem("请先添加图片") }
                    let width = try number(imageWidth)
                    let list = images
                    guard let url = saveURL("图片合成") else { return }
                    run("正在合成…") {
                        try imagePDF(list, widthMM: width).write(to: url, options: .withoutOverwriting)
                        return "已合成 \(list.count) 页"
                    } finished: { _ in
                        result = url
                    }
                }
            }
        } else if tool == .ocr {
            Section("使用 Apple Vision 在本机识别") {
                TextField("页码", text: $ocrRange, prompt: Text("留空识别全部，例如 1-5"))
                HStack {
                    primary("识别为文本", "在下方显示可编辑文字") { try runOCR(false) }
                    primary("生成可搜索 PDF…", "添加不可见的文字层，保留原图") { try runOCR(true) }
                }
                Toggle("生成 PDF 时跳过已有可提取文字的页", isOn: $skipText)
                Text("含少量页眉或页码的扫描页也会跳过。需要强制识别时请取消勾选，注意文字重复。").foregroundStyle(.secondary)
            }
            Section("PDFPatcher 识别结果") {
                HStack {
                    primary("导入识别 XML…", "读取旧版识别文字、图像矩阵和坐标") {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.xml]
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        run("正在读取识别结果…") {
                            let imported = try LegacyOCR.read(Data(contentsOf: url), pages: file.pages)
                            let text = imported.keys.sorted().flatMap { imported[$0] ?? [] }.map(\.text).joined(
                                separator: "\n")
                            awaitMain {
                                ocrRecords = imported
                                recognised = text
                            }
                            return "已载入 \(imported.count) 页，可将这些坐标写入新 PDF。"
                        }
                    }
                    Button("导出识别 XML…") { saveData("识别结果", .xml, LegacyOCR.export(ocrRecords, pages: file.pages)) }
                        .disabled(ocrRecords.isEmpty)
                    primary("写入已有文字层…", "使用最近导入或识别的原始坐标，无需再次识别") { try runOCR(true, existing: ocrRecords) }
                        .disabled(ocrRecords.isEmpty)
                }
                Text("下方整段文本用于保存或生成目录。校对文字层时，请逐行修改并选择「写入已有文字层」。").foregroundStyle(.secondary)
                if !ocrRecords.isEmpty {
                    let pages = ocrRecords.keys.sorted()
                    let current = pages.contains(correctionPage) ? correctionPage : pages[0]
                    Picker("逐行校对", selection: Binding(get: { current }, set: { correctionPage = $0 })) {
                        ForEach(pages, id: \.self) { i in Text("第 \(i) 页").tag(i) }
                    }
                    ForEach(0..<(ocrRecords[current]?.count ?? 0), id: \.self) { i in
                        TextField(
                            "第 \(i+1) 行",
                            text: Binding(
                                get: {
                                    guard let lines = ocrRecords[current], lines.indices.contains(i) else {
                                        return ""
                                    }
                                    return lines[i].text
                                },
                                set: { v in
                                    guard var lines = ocrRecords[current], lines.indices.contains(i) else {
                                        return
                                    }
                                    lines[i] = OCRLine(text: v, box: lines[i].box, vertical: lines[i].vertical)
                                    ocrRecords[current] = lines
                                }))
                    }
                }
            }
            Section("结果") {
                TextEditor(text: $recognised).font(.body).frame(minHeight: 158)
                HStack {
                    Button("保存文本…") { saveData("文字", .plainText, Data(recognised.utf8)) }.disabled(
                        recognised.isEmpty)
                    Button("用作目录生成书签") {
                        toc = recognised
                        generator = 2
                        tool = .generate
                    }.disabled(recognised.isEmpty).help("识别目录页后提取标题和页码")
                }
            }
        } else {
            Section {
                TextField("页码", text: $imageRange, prompt: Text("留空表示全部，例如 1, 3-5"))
                if tool == .render {
                    Picker("格式", selection: $format) {
                        Text("PNG").tag("png")
                        Text("JPEG").tag("jpg")
                        Text("TIFF").tag("tiff")
                    }
                    Picker("分辨率", selection: $dpi) {
                        ForEach([72, 96, 150, 200, 300, 600], id: \.self) { Text("\($0) dpi") }
                    }
                    Text("输出页面内容，最长边不超过 10000 像素。交互式批注可能不显示。").foregroundStyle(.secondary)
                } else {
                    Picker("提取方式", selection: $richPictures) {
                        Text("透明 PNG · 含内联图").tag(true)
                        Text("保留原始编码").tag(false)
                    }.pickerStyle(.segmented).help("按图像对象提取，不截取整页")
                    if richPictures {
                        Toggle("相同像素的图片只保存一次", isOn: $dedup)
                        field("最短边至少", $minimumPixels, "像素")
                        Text("使用 PDFium 逐个解码图片，合成透明度，支持嵌套表单、内联图及部分特殊色彩空间。每张最多 6400 万像素。").foregroundStyle(
                            .secondary)
                    } else {
                        Text("原样保存独立 JPEG、JPEG 2000 数据，其他兼容图片另存为 PNG 或 TIFF。软蒙版单独保存，复用图片只保存一次。").foregroundStyle(
                            .secondary)
                    }
                }
                primary("选择文件夹并导出…") {
                    let order = try indices(imageRange)
                    let extract = tool == .extract
                    let pngMode = richPictures && extract
                    let threshold = pngMode ? (Int(minimumPixels) ?? -1) : 0
                    guard (0...100000).contains(threshold) else { throw Problem("最短边请填写 0 到 100000 之间的整数") }
                    let unique = dedup
                    let res = dpi
                    let ext = format
                    guard let dir = folder() else { return }
                    run("正在读取图片…") {
                        try file.check()
                        if pngMode {
                            return try Media.pictures(
                                file, order: order, folder: dir, threshold: threshold, unique: unique)
                        }
                        if extract {
                            return try Media.extract(file, order: order, folder: dir, progress: progress)
                        }
                        let n = try Media.render(
                            file, order: order, folder: dir, dpi: res, ext: ext, progress: progress)
                        return "已导出 \(n) 页图片。"
                    } finished: { _ in
                        result = dir
                    }
                }
            }
        }
    }
    func runOCR(_ write: Bool, existing: LegacyOCR.Pages? = nil) throws {
        let pages = try existing.map { Set($0.keys) } ?? Set(indices(ocrRange))
        let skip = write && skipText
        let work: (URL?) throws -> String = { [self] target in
            let selected = skip ? try file.needsOCR(pages) : pages
            guard !selected.isEmpty else { throw Problem("所选页已有文字层，没有重复写入。") }
            try file.check()
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: dir) }
            let layer = dir.appendingPathComponent("text.pdf")
            var saved = LegacyOCR.Pages()
            let text = try Media.ocr(
                file, selection: selected, layer: write ? layer : nil, imported: existing,
                capture: { i, lines in saved[i] = lines }, progress: progress)
            let records = saved
            awaitMain { ocrRecords = records }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw Problem("本次没有识别到文字") }
            if let target {
                _ = try file.changedCopy(
                    options: ["ocr": layer.path, "ocrPages": Array(selected)], target: target)
            }
            awaitMain { recognised = text }
            return "处理 \(selected.count) 页，跳过 \(pages.count-selected.count) 页，共 \(text.count) 个字符。"
        }
        if write {
            process("正在生成文字层…", review: stage) { try work($0) }
        } else {
            run("正在初始化本机识别…") { try work(nil) }
        }
    }
    func scan() {
        run("正在索引 PDF 对象…") {
            try file.check()
            let r = try Engine.call(["inputs": [file.input], "scan": true])
            guard let objects = r.objects else { throw Problem(r.error ?? "无法解析结构") }
            let refs = references(objects)
            awaitMain {
                tree = refs
                nodes = objects
                nodeID = objects.first?.number
                sourceFont = fontNames.first ?? ""
            }
            return "找到 \(objects.count) 个间接对象"
        }
    }
    func awaitMain(_ update: @escaping () -> Void) { DispatchQueue.main.async(execute: update) }
    var fontNames: [String] {
        Array(
            Set(
                nodes.compactMap { node -> String? in
                    guard node.keys["/Type"] == "/Font",
                        !["/CIDFontType0", "/CIDFontType2"].contains(node.keys["/Subtype"] ?? "")
                    else { return nil }
                    return node.keys["/BaseFont"]
                })
        ).sorted()
    }
    @ViewBuilder var otherTools: some View {
        if tool == .fonts {
            Section("替换并嵌入字体") {
                Picker("原字体", selection: $sourceFont) {
                    if fontNames.isEmpty { Text("未找到字体").tag("") }
                    ForEach(fontNames, id: \.self) { Text($0) }
                }
                HStack {
                    Button("选择字体文件…") {
                        let p = NSOpenPanel()
                        p.allowedContentTypes =
                            ["ttf", "otf", "ttc", "otc"].compactMap { UTType(filenameExtension: $0) } + [.font]
                        guard p.runModal() == .OK, let url = p.url else { return }
                        run("正在读取字体…") {
                            let response = try Engine.call(["fontFaces": url.path])
                            guard let list = response.faces, !list.isEmpty else {
                                throw Problem(response.error ?? "无法解析字体")
                            }
                            awaitMain {
                                fontURL = url
                                face = 0
                                faces = list
                            }
                            return "已识别 \(list.count) 个字面。"
                        }
                    }.help("支持 TrueType、OpenType、TTC 和 OTC 字体集")
                    if let fontURL { Text(fontURL.lastPathComponent) }
                }
                if !faces.isEmpty {
                    Picker("替换字面", selection: $face) {
                        ForEach(faces.indices, id: \.self) { i in Text(faces[i]).tag(i) }
                    }
                }
                Text("仅处理页面和表单中实际绘制的文字，按许可嵌入字形子集。支持部分东亚编码、连字、CFF 和默认可变字面。缺失映射时停止。请核对字距及排版。").foregroundStyle(
                    .secondary)
                primary {
                    guard let fontURL, !sourceFont.isEmpty else { throw Problem("请选择源字体和替换文件") }
                    let name = sourceFont
                    let selectedFace = face
                    process("正在校验字体并嵌入…", review: stage) { target in
                        let options = try fontOptions(fontURL, match: name, face: selectedFace)
                        _ = try file.changedCopy(options: ["font": options], target: target)
                        return "字体已嵌入，请检查成品。"
                    }
                }
            }
            Section("原文档使用的字体") { ForEach(fontNames, id: \.self) { Text($0).textSelection(.enabled) } }
        } else {
            Section("根据元数据另存全部 \(all.count) 份文稿") {
                TextField("命名规则", text: $template)
                Text("可用 {标题}、{作者}、{主题}、{原名}、{序号}。标题缺失时使用原名。").foregroundStyle(.secondary)
                primary("选择文件夹并批量复制…") {
                    guard !template.trimmingCharacters(in: .whitespaces).isEmpty else {
                        throw Problem("请填写新的命名规则")
                    }
                    guard let dir = folder() else { return }
                    let plan = all.enumerated().map { (file: $1, name: proposed($1, index: $0)) }
                    run("正在复制…") {
                        for (i, item) in plan.enumerated() {
                            try Task.checkCancellation()
                            try item.file.check()
                            let target = freshURL(dir, item.name, "pdf")
                            try FileManager.default.copyItem(at: item.file.url, to: target)
                            awaitMain { status = "已复制 \(i+1) / \(plan.count)" }
                        }
                        return "已复制 \(plan.count) 份，原始文件保持不变。"
                    } finished: { _ in
                        result = dir
                    }
                }
            }
            Section("命名预览") {
                ForEach(all.indices, id: \.self) { i in
                    LabeledContent(all[i].name, value: proposed(all[i], index: i) + ".pdf")
                }
            }
        }
    }
    func proposed(_ source: Source, index: Int) -> String {
        let values = source.details.meta
        var text = template
        let title = values["Title"] ?? ""
        for (k, v) in [
            ("标题", title.isEmpty ? source.name : title), ("作者", values["Author"] ?? ""),
            ("主题", values["Subject"] ?? ""), ("原名", source.name), ("序号", String(format: "%03d", index + 1)),
        ] { text = text.replacingOccurrences(of: "{" + k + "}", with: v) }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " -:/\n"))
        return text.isEmpty ? source.name : text
    }
    func exportStream(_ object: ObjectInfo, decoded: Bool) {
        guard let url = saveURL("stream_\(object.number)", .data) else { return }
        run("正在读取流…") {
            try file.check()
            let r = try Engine.call([
                "inputs": [file.input],
                "stream": ["number": object.number, "generation": object.generation, "decode": decoded],
            ])
            guard let data = r.streamData else { throw Problem(r.error ?? "不支持此编码") }
            try data.write(to: url, options: .withoutOverwriting)
            return "已保存 \(data.count) 字节。"
        } finished: { _ in
            result = url
        }
    }
    func currentEdit() throws -> [String: Any] {
        guard let obj = nodes.first(where: { $0.number == nodeID }), !key.isEmpty else {
            throw Problem("请选择对象并输入键或数组序号")
        }
        return [
            "number": obj.number, "generation": obj.generation, "key": key, "value": nodeValue,
            "remove": deleteKey, "text": textValue,
        ]
    }
    func dumpStructure(_ json: Bool) {
        if file.encrypted {
            let alert = NSAlert()
            alert.messageText = "结构导出文件不含密码保护"
            alert.informativeText = "完整导出可能包括所有页面文字、图片和附件。"
            alert.addButton(withTitle: "继续")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        guard let url = saveURL("完整结构", json ? .json : .xml) else { return }
        run("正在逐个导出对象…") {
            try file.check()
            let tmp = url.deletingLastPathComponent().appendingPathComponent(".studio-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: tmp) }
            let r = try Engine.call(["inputs": [file.input], "dump": tmp.path, "json": json])
            if let error = r.error { throw Problem(error) }
            try file.check()
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: tmp, to: url)
            return "已导出未加密的对象及二进制流。"
        } finished: { _ in
            result = url
        }
    }
    var objectEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle("引用树", isOn: $hierarchy).help("从 Catalog 沿间接引用展开，回指用 ↩ 标出。输入文本时切换至搜索结果")
                TextField("按对象编号、类型、键或值筛选", text: $search).textFieldStyle(.roundedBorder)
                Menu("导出结构") {
                    Button("XML 摘要…") { saveData("结构", .xml, xmlDump(nodes)) }
                    Button("完整 XML（含流）…") { dumpStructure(false) }
                    Button("qpdf JSON（含流）…") { dumpStructure(true) }
                }.disabled(nodes.isEmpty).fixedSize().help("导出原件的结构。包含流的文件可能很大，内容未加密")

            }
            HSplitView {
                Group {
                    if hierarchy && search.isEmpty {
                        List(selection: $nodeID) {
                            OutlineGroup(tree, children: \.children) { ref in
                                Text(ref.label).tag(ref.number).help(ref.label)
                            }
                        }
                    } else {
                        List(
                            nodes.filter {
                                search.isEmpty || $0.label.localizedCaseInsensitiveContains(search)
                                    || $0.keys.contains {
                                        $0.key.localizedCaseInsensitiveContains(search)
                                            || $0.value.localizedCaseInsensitiveContains(search)
                                    }
                            }, selection: $nodeID
                        ) { obj in
                            Text(obj.label).font(.system(.callout, design: .monospaced)).tag(obj.id)
                        }
                    }
                }.frame(minWidth: 175, idealWidth: 218, maxWidth: 310)
                VStack(alignment: .leading) {
                    if let current = nodes.first(where: { $0.number == nodeID }) {
                        HStack {
                            Text(current.label).bold().lineLimit(1)
                            Spacer()
                            if current.stream {
                                Menu("导出流") {
                                    Button("原始数据…") { exportStream(current, decoded: false) }
                                    Button("解码数据…") { exportStream(current, decoded: true) }
                                }.fixedSize().help("导出当前对象的数据流")
                            }
                        }
                        List(current.keys.keys.sorted(), id: \.self) { k in
                            Button {
                                key = k
                                nodeValue = current.keys[k] ?? ""
                                textValue = false
                                deleteKey = false
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(k).fontWeight(.medium).foregroundColor(.accentColor)
                                    Text(current.keys[k] ?? "").font(.system(.caption, design: .monospaced))
                                        .lineLimit(3)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("选择此键并在下方修改")
                        }
                    } else {
                        Text("选择对象查看字典").foregroundStyle(.secondary)
                    }
                }.padding(.leading, 10).frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
            }.onChange(of: nodeID) { _ in
                key = ""
                nodeValue = ""
            }
            HStack {
                TextField("/键名或数组索引", text: $key).frame(width: 132)
                TextField("PDF 语法值或文本", text: $nodeValue).disabled(deleteKey)
            }.textFieldStyle(.roundedBorder)
            HStack {
                Toggle("按纯文本写入", isOn: $textValue).disabled(deleteKey)
                Toggle("删除此键", isOn: $deleteKey)
                Spacer()
                Button("加入修改") {
                    attempt {
                        pendingNodes.append(try currentEdit())
                        key = ""
                        nodeValue = ""
                        deleteKey = false
                        status = "已暂存 \(pendingNodes.count) 处修改，列表仍显示原始值。"
                    }
                }.help("暂存后可以继续选择其他键")
                Button("撤回上次") {
                    _ = pendingNodes.popLast()
                    status = "已暂存 \(pendingNodes.count) 项"
                }.disabled(pendingNodes.isEmpty)
                primary(pendingNodes.isEmpty ? "另存当前项…" : "另存已暂存的 \(pendingNodes.count) 项…", "有暂存项时只保存已加入的修改") {
                    let ops = try pendingNodes.isEmpty ? [currentEdit()] : pendingNodes
                    copyPDF(["nodes": ops])
                }
            }
            Text("高级操作。修改字典可能影响文档显示或交互，部分核心结构键不可编辑。").font(.caption).foregroundStyle(.secondary)
        }.padding(20)
    }
}
