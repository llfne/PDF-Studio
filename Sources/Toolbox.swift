import SwiftUI
import UniformTypeIdentifiers

enum Tool: String, CaseIterable {
    case grid = "页面总览"
    case scanPages = "裁白边与双页切分"
    case stationery = "水印与页眉页脚"
    case compress = "智能压缩"
    case markup = "阅读与批注"
    case scanLab = "扫描增强"
    case flow = "批量工作流"
    case privacy = "隐私与加密"
    case impose = "页面拼版"
    case pages = "页面整理"
    case size = "统一尺寸"
    case bookmarks = "书签编辑"
    case generate = "生成书签"
    case properties = "文档属性"
    case links = "页面链接"
    case labels = "页码与阅读"
    case clean = "清理与压缩"
    case pictures = "图片转 PDF"
    case render = "页面转图片"
    case extract = "提取图片"
    case ocr = "文字识别"
    case rename = "批量命名"
    case fonts = "字体嵌入"
    case objects = "结构探查"
    var hint: String {
        switch self {
        case .markup: return "高亮、书写、签名或框选涂销"
        case .scanLab: return "去黑边、转正、识别重复页、净化背景"
        case .flow: return "按顺序处理多个文件"
        case .privacy: return "检查常见隐私信息，设置密码与权限"
        case .grid: return "选择、拖动、旋转、复制、删除或插入空白页"
        case .scanPages: return "按内容自动裁边，或把一页分成左右两页"
        case .stationery: return "在纸面添加文字、图片水印和页码"
        case .compress: return "压缩图片或尝试指定文件大小"
        case .impose: return "将多页讲义拼在同一张纸上，预留笔记区"
        case .pages: return "提取、删除、重排、旋转页面，或纠正扫描倾斜"
        case .size: return "指定纸张宽高和对齐方式，保持原内容比例"
        case .bookmarks: return "编辑书签层级、位置与样式，查找替换或导入导出目录"
        case .generate: return "根据标题、目录文本或固定页数生成书签"
        case .properties: return "修改题名、作者、关键词等文档信息"
        case .links: return "添加、编辑或删除网页链接和文稿内的跳转"
        case .labels: return "设置分段页码、初始视图和阅读方向"
        case .clean: return "选择要移除的内容，压缩或着色黑白扫描图"
        case .pictures: return "将多张图片合成为指定宽度的 PDF"
        case .render: return "按指定分辨率将整页保存为图片"
        case .extract: return "直接读取原件中嵌入的图片，复用图片只保存一次"
        case .ocr: return "在本机识别扫描页，保存文字或创建可搜索副本"
        case .rename: return "用文档属性批量命名副本，保留原文件"
        case .fonts: return "列出文档字体，选择 TTF、OTF 或字体集中的字面，检查字符覆盖并嵌入"
        case .objects: return "浏览对象引用树，检查或编辑字典并导出流和 XML"
        }
    }
    var icon: String {
        switch self {
        case .markup: return "pencil.tip"
        case .scanLab: return "doc.viewfinder"
        case .flow: return "square.stack.3d.up"
        case .privacy: return "lock.shield"
        case .grid: return "square.grid.2x2"
        case .scanPages: return "crop"
        case .stationery: return "textformat"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .impose: return "rectangle.split.2x2"
        case .pages: return "rectangle.stack"
        case .size: return "rectangle.expand.vertical"
        case .bookmarks: return "bookmark"
        case .generate: return "text.badge.plus"
        case .properties: return "doc.text"
        case .links: return "link"
        case .labels: return "book"
        case .clean: return "wand.and.stars"
        case .pictures: return "photo.stack"
        case .render: return "photo"
        case .extract: return "photo.on.rectangle"
        case .ocr: return "text.viewfinder"
        case .rename: return "character.cursor.ibeam"
        case .fonts: return "character.book.closed"
        case .objects: return "list.bullet.indent"
        }
    }
}
struct Toolbox: View {
    let file: Source, initialPage: Int, all: [Source]
    let importCopy: (URL) -> Void
    @Environment(\.dismiss) var dismiss
    let applyRevision: (Source, String) -> Void
    var design = Recipe()
    var designs = [UUID: Recipe]()
    @ObservedObject var studio = Studio.shared
    @State var tool = Tool.grid
    @State private var filter = ""
    @State private var section = 0
    @State var imposition = Imposition()
    var visibleTools: [Tool] {
        let list =
            section == 0
            ? Tool.allCases
            : (section == 1 ? studio.prefs.favorites : studio.prefs.recent).compactMap { Tool(rawValue: $0) }
        return list.filter {
            filter.isEmpty
                || ($0.rawValue + " " + $0.hint + ($0 == .ocr ? " OCR" : "")).localizedCaseInsensitiveContains(
                    filter)
        }
    }
    func visitTool(_ new: Tool) {
        studio.startTool = new.rawValue
        studio.recentlyUsed(new.rawValue)
        if (new == .fonts || new == .objects) && nodes.isEmpty { scan() }
    }
    @State var strokes = [Stroke]()
    @State var findings = [ScanFinding]()
    @State var omitted = Set<Int>()
    @State var contrast = 40.0
    @State var audit = ""
    @State var openKey = ""
    @State var confirmKey = ""
    @State var masterKey = ""
    @State var confirmMaster = ""
    @State var printing = true
    @State var copying = false
    @State var modifying = false
    @State var flow =
        (try? JSONDecoder().decode(Flow.self, from: UserDefaults.standard.data(forKey: "workflow15") ?? Data()))
        ?? Flow()
    @State var report = ""
    @State var retryIDs = Set<UUID>()
    @State var correctionPage = 1
    @State var preview: ReviewItem?
    @State var committing = false
    @State var confirmClose = false
    @State var stage = true
    @State var skipText = true
    @State var trimming = true
    @State var scanRange = ""
    @State var padding = "3"
    @State var fraction = 50.0
    @State var rightFirst = false
    @State var stamp = Stationery()
    @State var compression = Compression()
    @State var grid = GridState()
    @State var running = false
    @State var operation: Task<Void, Never>?
    @State var status = ""
    @State var result: URL?
    @State var pageList = ""
    @State var action = 0
    @State var rotate = 90
    @State var width = "210"
    @State var height = "297"
    @State var anchor = 0
    @State var exchange = LegacyInfo()
    @State var importedInfo = false
    @State var metadata = [String: String]()
    @State var mode = "/UseNone"
    @State var layout = "/SinglePage"
    @State var rtl = false
    @State var prefix = ""
    @State var start = "1"
    @State var style = "/D"
    @State var setReading = true
    @State var setLabel = false
    @State var clearMeta = false
    @State var actions = false
    @State var clean = false
    @State var bw = false
    @State var bwMode = "auto"
    @State var compact = false
    @State var richPictures = true
    @State var dedup = true
    @State var minimumPixels = "0"
    @State var unlock = false
    @State var ownerKey = ""
    @State var address = "https://"
    @State var linkPage = "1"
    @State var lx = "10"
    @State var ly = "10"
    @State var lw = "45"
    @State var lh = "10"
    @State var linkIndex = -1
    @State var linkRemove = false
    @State var images = [URL]()
    @State var imageWidth = "210"
    @State var dpi = 150
    @State var format = "png"
    @State var imageRange = ""
    @State var ocrRange = ""
    @State var ocrRecords = LegacyOCR.Pages()
    @State var recognised = ""
    @State var tocOffset = 0
    @State var template = "{作者} - {标题}"
    @State var pendingNodes = [[String: Any]]()
    @State var nodes = [ObjectInfo]()
    @State var tree = [ReferenceNode]()
    @State var hierarchy = false
    @State var nodeID: Int?
    @State var key = ""
    @State var nodeValue = ""
    @State var textValue = false
    @State var deleteKey = false
    @State var search = ""
    @State var sourceFont = ""
    @State var fontURL: URL?
    @State var faces = [String]()
    @State var face = 0
    @State var marks = [Mark]()
    @State var selected: Int?
    @State var undo = [[Mark]]()
    @State var pattern = ""
    @State var replace = ""
    @State var xpath = false
    @State var matched = Set<Int>()
    @State var offset = 0
    @State var generator = 0
    @State var heading = ""
    @State var fontSize = "14"
    @State var toc = ""
    @State var interval = 5
    @State var targetPage = "1"
    @State var destinationX = "0"
    @State var destinationY = "0"
    @State var magnification = "1"
    @State var showReader = false
    @State var readerPage = 0
    @State var readerRTL = false
    @State var batchStyle = 0
    @State var filterFont = ""
    @State var filterPages = ""
    @State var filterTop = ""
    @State var filterLeft = ""
    @State var dropNotes = false
    @State var dropForms = false
    @State var dropThumbs = false
    @State var dropText = false
    @State var dropMarks = false
    @State var dropAttachments = false
    @State var tint = false
    @State var ink = "173D77"
    @State var paper = "FAF9F3"
    @State var extraLabels = ""
    @State var clipMarks = [Mark]()
    @State var batchColor = "0066CC"
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "wrench.and.screwdriver.fill").foregroundStyle(Color.accentColor)
                Text("文稿工具箱").font(.title3.bold())
                Divider().frame(height: 18)
                Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                Text("\(file.pages.count) 页").foregroundStyle(.secondary)
                Button {
                    studio.help(tool.rawValue)
                } label: {
                    Image(systemName: "questionmark.circle")
                }.help("当前工具的帮助")
                Button("完成") { if strokes.isEmpty && grid.past.isEmpty { dismiss() } else { confirmClose = true } }
                    .keyboardShortcut(.cancelAction).disabled(running).help(
                        "关闭工具箱，未导出的临时设置将丢弃")
            }.padding(16)
            Divider()
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("搜索工具", text: $filter).textFieldStyle(.roundedBorder).padding(.bottom, 6)
                        Picker("工具", selection: $section) {
                            Text("全部").tag(0)
                            Text("收藏").tag(1)
                            Text("最近").tag(2)
                        }.pickerStyle(.segmented).labelsHidden().padding(.bottom, 6)
                        if visibleTools.isEmpty { Text("暂无匹配工具").foregroundStyle(.secondary).padding(12) }
                        ForEach(visibleTools, id: \.self) { entry in
                            if section == 0, filter.isEmpty, let title = groupName(entry) {
                                Text(title).font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 8)
                                    .padding(.leading, 10)
                            }
                            Button {
                                status = ""
                                result = nil
                                tool = entry

                            } label: {
                                HStack {
                                    Image(systemName: entry.icon).frame(width: 21)
                                    Text(entry.rawValue)
                                    Spacer()
                                }.padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundColor(entry == tool ? studio.prefs.tint : .primary)
                                .background(
                                    entry == tool ? studio.prefs.tint.opacity(0.12) : .clear,
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                                .help(entry.hint).contextMenu {
                                    Button(studio.prefs.favorites.contains(entry.rawValue) ? "取消收藏" : "收藏到快捷栏") {
                                        studio.toggleFavorite(entry.rawValue)
                                    }
                                }
                        }
                    }.padding(10)
                }.frame(width: 184).background(.regularMaterial)
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(tool.rawValue).font(.system(size: 21, weight: .semibold))
                        Spacer()
                        Button {
                            studio.toggleFavorite(tool.rawValue)
                        } label: {
                            Image(
                                systemName: studio.prefs.favorites.contains(tool.rawValue) ? "star.fill" : "star")
                        }.buttonStyle(.borderless).help("在主窗口快捷栏显示")
                        if file.signed {
                            Label("另存将影响签名", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    }.padding([.horizontal, .top], 20)
                    if tool == .markup {
                        MarkupCanvas(
                            file: file, strokes: $strokes,
                            submit: { items, flat in
                                process("正在生成副本…", review: true) { target in
                                    if items.first?.pen == .redact {
                                        let masks = Dictionary(grouping: items, by: { $0.page }).mapValues {
                                            $0.map(\.rect)
                                        }
                                        try file.imageOnly(to: target, masks: masks, progress: progress)
                                        return "已重建整份图像副本，请核对所有涂销区域。"
                                    }
                                    try file.annotate(items, flatten: flat, target: target)
                                    return "新增 \(items.count) 处标记，请核对批注和链接。"
                                }
                            }, page: initialPage - 1)
                    } else if tool == .grid {
                        PageGrid(file: file, state: $grid) { items in
                            process(
                                "页面整理", review: true,
                                origins: items.map {
                                    $0.blank
                                        ? PageOrigin(number: nil, spec: nil, label: "新增空白页")
                                        : file.provenance($0.source)
                                }
                            ) { target in
                                let warning = try file.arrange(items, target: target)
                                return "共 \(items.count) 页。请检查书签、链接及表单。" + (warning ? "文稿含修复警告。" : "")
                            }
                        }
                    } else if tool == .bookmarks {
                        bookmarkEditor
                    } else if tool == .objects {
                        objectEditor
                    } else {
                        Form {
                            switch tool {
                            case .impose: impositionPanel
                            case .scanLab, .privacy, .flow: labTools
                            case .compress, .scanPages, .stationery: processingTools
                            case .pages, .size: pageTools
                            case .generate: generatorTools
                            case .properties, .links, .labels, .clean: documentTools
                            case .pictures, .render, .extract, .ocr: pictureTools
                            case .fonts, .rename: otherTools
                            default: EmptyView()
                            }
                        }.formStyle(.grouped).id(tool)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.disabled(running)
            Divider()
            HStack(spacing: 12) {
                if running { ProgressView().controlSize(.small) }
                if ![
                    .impose, .markup, .flow, .privacy, .scanLab, .grid, .compress, .stationery, .scanPages,
                    .pictures,
                    .extract, .render, .rename,
                ].contains(
                    tool)
                {
                    Toggle("先预览 PDF", isOn: $stage).disabled(running).help("预览后可应用到工作副本，关闭此选项则直接另存")
                }
                Text(status.isEmpty ? "基于当前文稿处理。主窗口未应用的边距会在最终导出时叠加。" : status)
                    .foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled).help(status)
                Spacer()
                if let result, !running {
                    if result.pathExtension.lowercased() == "pdf" && !result.hasDirectoryPath {
                        Button("导入副本继续编辑") {
                            importCopy(result)
                            dismiss()
                        }.help("将新文件加入主窗口，保留原文稿和当前边距设置")
                    }
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([result]) }
                }
                if running {
                    Button("停止") {
                        operation?.cancel()
                        status = "正在停止…"
                    }
                }
            }.padding(.horizontal, 17).frame(minHeight: 48)
        }.frame(width: 940, height: 634)
            .sheet(item: $preview, onDismiss: { if committing { dismiss() } }) { item in
                let next = item.source
                RevisionReview(
                    original: file, next: next, message: item.message, initialPage: initialPage,
                    apply: {
                        applyRevision(next, tool.rawValue)
                        committing = true
                        preview = nil
                    },
                    save: {
                        guard let dest = saveURL(tool.rawValue) else { return }
                        preview = nil
                        run("正在另存副本…") {
                            _ = try Job(files: [next], name: next.name).write(to: dest, rule: Recipe().compile())
                            return "已另存副本。"
                        } finished: { _ in
                            result = dest
                        }
                    })
            }
            .interactiveDismissDisabled(running || !strokes.isEmpty || !grid.past.isEmpty)
            .alert("关闭工具箱？", isPresented: $confirmClose) {
                Button("继续编辑", role: .cancel) {}
                Button("放弃临时编辑", role: .destructive) { dismiss() }
            } message: {
                Text("页面总览或批注中的临时编辑将丢失。已另存的文件不受影响。")
            }
            .onChange(of: tool) { visitTool($0) }
            .onAppear {
                guard grid.tiles.isEmpty else { return }
                compression.level = studio.prefs.compression
                visitTool(tool)
                grid = GridState(file.pages.count, initialPage - 1)
                marks = file.details.marks
                metadata = file.details.meta
                exchange = legacyDetails(file.details)
                readerPage = initialPage - 1
                linkPage = String(initialPage)
                if !marks.isEmpty { choose(0) }
            }
    }
    func run(_ label: String, work: @escaping () throws -> String, finished: @escaping (String) -> Void = { _ in })
    {
        guard !running else { return }
        status = label
        result = nil
        running = true
        operation = Task {
            defer {
                running = false
                operation = nil
            }
            let worker = Task.detached(priority: .userInitiated) { try work() }
            do {
                let message = try await withTaskCancellationHandler(
                    operation: { try await worker.value }, onCancel: { worker.cancel() })
                status = message
                finished(message)
            } catch is CancellationError { status = "操作已停止，已写入的文件会保留。" } catch {
                status = error.localizedDescription
            }
        }
    }
    func progress(_ page: Int) {
        if file.pages.count > 200 && page % 10 != 1 { return }
        DispatchQueue.main.async { if running { status = "正在处理第 \(page) 页…" } }
    }
    func attempt(_ body: () throws -> Void) {
        do { try body() } catch {
            result = nil
            status = error.localizedDescription
        }
    }
    func saveURL(_ suffix: String, _ type: UTType = .pdf) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = file.name + "_" + suffix + "." + (type.preferredFilenameExtension ?? "pdf")
        panel.prompt = "保存副本"
        panel.message = "请选择新文件名，已有文件不会被覆盖。"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        if FileManager.default.fileExists(atPath: url.path) {
            status = "文件已存在，请使用新的文件名。"
            return nil
        }
        return url
    }
    func folder() -> URL? {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.prompt = "选择目标文件夹"
        return p.runModal() == .OK ? p.url : nil
    }
    func saveData(_ suffix: String, _ type: UTType, _ data: Data) {
        guard let target = saveURL(suffix, type) else { return }
        attempt {
            try data.write(to: target, options: .withoutOverwriting)
            status = "已保存 \(target.lastPathComponent)"
            result = target
        }
    }
    func copyPDF(_ options: [String: Any], order: [Int]? = nil, boxes: [[Double]]? = nil) {
        let key = options["unprotect"] as? Bool == true && !file.details.owner ? ownerKey : nil
        ownerKey = ""
        process(
            "正在写入并校验 PDF…", review: stage && options["unprotect"] as? Bool != true,
            origins: order?.map { file.provenance($0 - 1) }
        ) { target in
            var stats = ""
            let warning = try file.changedCopy(
                order: order, boxes: boxes, options: options, target: target, ownerKey: key
            ) { response in
                if options["bw"] as? Bool == true {
                    stats = "黑白图片重压缩 \(response.changedImages ?? 0) 张，保留 \(response.keptImages ?? 0) 张。"
                }
            }
            if options["bw"] as? Bool == true || options["compact"] as? Bool == true {
                if let before = file.stamp?.size, let after = try? FileStamp(target).size {
                    stats +=
                        " 文件大小 \(ByteCountFormatter.string(fromByteCount:before,countStyle:.file)) → \(ByteCountFormatter.string(fromByteCount:after,countStyle:.file))。"
                }
            }
            return (warning ? "请核对原件异常警告。" : "已生成副本。") + stats
        }
    }
    func number(_ value: String) throws -> Double {
        guard !value.isEmpty, let n = Recipe.parse(value) else { throw Problem("请填写有效数值") }
        return n
    }
    func indices(_ text: String) throws -> [Int] {
        try text.isEmpty ? Array(1...file.pages.count) : pageOrder(text, count: file.pages.count)
    }
    func field(_ label: String, _ value: Binding<String>, _ unit: String = "mm") -> some View {
        HStack {
            Text(label)
            TextField("", text: value).labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 90)
            Text(unit).foregroundStyle(.secondary)
        }
    }
    func primary(
        _ label: String = "导出 PDF…", _ hint: String = "保存为新文件，保留原件", _ action: @escaping () throws -> Void
    ) -> some View {
        Button(label) { attempt(action) }.buttonStyle(.borderedProminent).help(hint)
    }
    @ViewBuilder var pageTools: some View {
        if tool == .pages {
            Section("按当前页码操作") {
                Picker("操作", selection: $action) {
                    Text("提取与重排").tag(0)
                    Text("删除指定页").tag(1)
                    Text("旋转").tag(2)
                    Text("倒序").tag(3)
                    Text("扫描纠偏").tag(4)
                }.pickerStyle(.segmented)
                if action != 3 {
                    TextField("页码", text: $pageList, prompt: Text("例如 3-1, 5, 7-9"))
                    Text("支持倒序页段。提取时按输入顺序输出，旋转时留空表示全部页面。").foregroundStyle(.secondary)
                }
                if action == 4 {
                    Text("根据横排文字估算轻微倾斜并把整页旋转至纸张内。适合扫描件，同步普通链接及批注坐标，复杂外观或表单会停止处理。").foregroundStyle(.secondary)
                }
                if action == 2 {
                    Picker("顺时针", selection: $rotate) { ForEach([90, 180, 270], id: \.self) { Text("\($0)°") } }
                }
                primary {
                    if action == 4 {
                        let pages = Set(try indices(pageList))
                        process("正在分析扫描页…", review: stage) { target in
                            let matrices = try deskewOptions(file, selection: pages, progress: progress)
                            let changed = matrices.filter { !$0.isEmpty }.count
                            guard changed > 0 else { throw Problem("未检测到可靠倾斜，没有生成文件。") }
                            _ = try file.changedCopy(options: ["deskew": matrices], target: target)
                            return "已纠正 \(changed) 页，请核对结果。"
                        }
                    } else if action == 2 {
                        let selection = Set(try indices(pageList))
                        let angles = file.pages.enumerated().map {
                            ($1.rotation + (selection.contains($0 + 1) ? rotate : 0)) % 360
                        }
                        copyPDF(["rotations": angles])
                    } else {
                        let order =
                            action == 3
                            ? Array((1...file.pages.count).reversed())
                            : try pageOrder(pageList, count: file.pages.count, exclude: action == 1)
                        copyPDF([:], order: order)
                    }
                }
            }
            Section("原稿阅读") {
                Toggle("从右向左翻页", isOn: $readerRTL)
                Button("打开阅读窗口") { showReader = true }.help("阅读原始页面，定位书签目标")
            }.sheet(isPresented: $showReader) { reader }
        } else {
            Section("统一可见页面的宽高") {
                HStack {
                    field("宽", $width)
                    field("高", $height)
                    Spacer()
                    Button("A4") {
                        width = "210"
                        height = "297"
                    }
                    Button("A3") {
                        width = "297"
                        height = "420"
                    }
                    Button("横竖互换") {
                        let w = width
                        width = height
                        height = w
                    }
                    Button("最大宽高") {
                        width = decimal(file.pages.map(\.width).max() ?? 210, 5)
                        height = decimal(file.pages.map(\.height).max() ?? 297, 5)
                    }
                }
                Picker("内容对齐", selection: $anchor) {
                    Text("居中").tag(0)
                    Text("左上").tag(1)
                    Text("右上").tag(2)
                }
                Text("不缩放内容。目标纸张较小时会裁切页面，较大时留白。").foregroundStyle(.secondary)
                primary {
                    let w = try number(width)
                    let h = try number(height)
                    let boxes = try file.pages.map { p -> [Double] in
                        guard min(w, h) > 0, w <= 14400 * p.mm, h <= 14400 * p.mm else {
                            throw Problem("请检查目标纸张的尺寸")
                        }
                        let dx = w - p.width
                        let dy = h - p.height
                        let l = anchor == 0 ? dx / 2 : (anchor == 1 ? 0 : dx)
                        let t = anchor == 0 ? dy / 2 : 0
                        return p.box(Margins(left: l, top: t, right: dx - l, bottom: dy - t))
                    }
                    copyPDF([:], boxes: boxes)
                }
            }
        }
    }
    @ViewBuilder var documentTools: some View {
        if tool == .properties {
            Section("PDF 文档信息") {
                ForEach(["Title", "Author", "Subject", "Keywords", "Creator", "Producer"], id: \.self) { k in
                    TextField(
                        [
                            "Title": "标题", "Author": "作者", "Subject": "主题", "Keywords": "关键词", "Creator": "创建工具",
                            "Producer": "生成程序",
                        ][k] ?? k, text: Binding(get: { metadata[k] ?? "" }, set: { metadata[k] = $0 }))
                }
                Text("修改 Info 字典。独立的 XMP 记录可能包含旧值。").foregroundStyle(.secondary)
                primary { copyPDF(["metadata": metadata]) }
            }
        } else if tool == .links {
            Section("页面链接") {
                Picker("操作对象", selection: $linkIndex) {
                    Text("新增链接").tag(-1)
                    ForEach(file.details.links.indices, id: \.self) { i in
                        let l = file.details.links[i]
                        Text("第 \(l.page) 页 · " + (l.url.isEmpty ? "内部或其他链接" : l.url)).tag(i)
                    }
                }.onChange(of: linkIndex) { i in
                    linkRemove = false
                    if i >= 0 { address = file.details.links[i].url }
                }
                if linkIndex < 0 {
                    TextField("所在页", text: $linkPage)
                    HStack {
                        field("距左", $lx)
                        field("距上", $ly)
                        field("宽", $lw)
                        field("高", $lh)
                    }
                } else {
                    Toggle("删除这条链接", isOn: $linkRemove)
                }
                if !linkRemove { TextField("目标网址或文档页码", text: $address, prompt: Text("https://example.org 或 3")) }
                primary {
                    var link = [String: Any]()
                    if linkIndex >= 0 {
                        let l = file.details.links[linkIndex]
                        link = ["page": l.page, "index": l.index, "remove": linkRemove]
                    } else {
                        guard let i = Int(linkPage), i > 0, file.pages.indices.contains(i - 1) else {
                            throw Problem("所在页无效")
                        }
                        let p = file.pages[i - 1]
                        let x = try number(lx)
                        let y = try number(ly)
                        let w = try number(lw)
                        let h = try number(lh)
                        guard x >= 0, y >= 0, w > 0, h > 0, x + w <= p.width, y + h <= p.height else {
                            throw Problem("链接区域必须落在页面内")
                        }
                        let a = p.pdfPoint(x, y)
                        let b = p.pdfPoint(x + w, y + h)
                        link = [
                            "page": i, "index": -1,
                            "rect": [min(a[0], b[0]), min(a[1], b[1]), max(a[0], b[0]), max(a[1], b[1])],
                        ]
                    }
                    if !linkRemove {
                        if let i = Int(address), i > 0, i <= file.pages.count {
                            link["target"] = i
                        } else if let url = URL(string: address),
                            ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil
                        {
                            link["url"] = url.absoluteString
                        } else {
                            throw Problem("请输入有效的网页地址或页码")
                        }
                    }
                    copyPDF(["linkEdits": [link]])
                }
            }
        } else if tool == .labels {
            Section {
                Toggle("设置阅读器打开方式", isOn: $setReading)
                if setReading {
                    Picker("侧栏", selection: $mode) {
                        Text("隐藏").tag("/UseNone")
                        Text("书签").tag("/UseOutlines")
                        Text("缩略图").tag("/UseThumbs")
                        Text("全屏").tag("/FullScreen")
                    }
                    Picker("页面布局", selection: $layout) {
                        Text("单页").tag("/SinglePage")
                        Text("连续").tag("/OneColumn")
                        Text("双页左起").tag("/TwoPageLeft")
                        Text("双页右起").tag("/TwoPageRight")
                    }
                    Toggle("从右向左阅读", isOn: $rtl)
                }
            }
            Section {
                Toggle("设置逻辑页码", isOn: $setLabel)
                if setLabel {
                    Picker("样式", selection: $style) {
                        Text("1, 2, 3").tag("/D")
                        Text("i, ii, iii").tag("/r")
                        Text("I, II, III").tag("/R")
                        Text("A, B, C").tag("/A")
                        Text("a, b, c").tag("/a")
                    }
                    TextField("起始编号", text: $start)
                    TextField("前缀", text: $prefix)
                    TextField("追加分段", text: $extraLabels, prompt: Text("例如 6:D:1:正文, 25:A:1:附录"))
                    Text("分段依次填写物理页、样式、起始编号和前缀。样式为 D、r、R、a 或 A。").font(.caption).foregroundStyle(.secondary)
                }
                Text("逻辑页码显示在支持此功能的阅读器里，不会印到纸面。").foregroundStyle(.secondary)
                primary {
                    var options = [String: Any]()
                    if setReading { options = ["view": mode, "layout": layout, "rtl": rtl] }
                    if setLabel {
                        guard let n = Int(start), n > 0, n < 100_000_000 else { throw Problem("请使用有效的正整数") }
                        var segments: [[String: Any]] = [
                            ["page": 1, "prefix": prefix, "style": style, "start": n]
                        ]
                        var previous = 1
                        for part in extraLabels.replacingOccurrences(of: "，", with: ",").split(separator: ",") {
                            let pieces = part.components(separatedBy: ":").map {
                                $0.trimmingCharacters(in: .whitespaces)
                            }
                            guard (3...4).contains(pieces.count), let page = Int(pieces[0]), page > previous,
                                page <= file.pages.count, ["D", "r", "R", "A", "a"].contains(pieces[1]),
                                let num = Int(pieces[2]), num > 0, num < 100_000_000
                            else { throw Problem("追加分段格式有误，页码需要从小到大排列") }
                            segments.append([
                                "page": page, "prefix": pieces.count == 4 ? pieces[3] : "",
                                "style": "/" + pieces[1], "start": num,
                            ])
                            previous = page
                        }
                        options["labelSections"] = segments
                    }
                    guard !options.isEmpty else { throw Problem("请至少选择一项设置") }
                    copyPDF(options)
                }
            }
        } else {
            Section("按需选择") {
                Toggle("移除文档打开动作、附加动作及常见脚本入口", isOn: $actions)
                Toggle("清理未引用的页面资源", isOn: $clean)
                Toggle("压缩文档结构及无损数据流", isOn: $compact).help("合并小对象，使用最高级别 Flate，不降低图片分辨率")
                Toggle("无损重压缩 1 位黑白图像", isOn: $bw).help("解码后逐像素校验，只在编码更小时替换")
                if bw {
                    Picker("压缩方式", selection: $bwMode) {
                        Text("自动选择较小结果").tag("auto")
                        Text("JBIG2 无损 · 算术或 MMR").tag("jbig2")
                        Text("CCITT Group 4").tag("g4")
                        Text("Flate").tag("flate")
                    }
                    Text("只替换验证通过且更小的图像流。整个 PDF 大小还会受其他对象影响。").font(.caption).foregroundStyle(.secondary)
                }
                Toggle("移除文档 Info 和 XMP 元数据", isOn: $clearMeta)
                Toggle("移除页面缩略图", isOn: $dropThumbs)
                Toggle("移除全部书签", isOn: $dropMarks)
                Toggle("移除附件目录和页面附件", isOn: $dropAttachments)
                Toggle("移除批注和链接，保留表单控件", isOn: $dropNotes)
                Toggle("移除表单及其控件", isOn: $dropForms)
                Toggle("移除页面主内容中的文字块，保留图像和图形", isOn: $dropText)
                Toggle("黑白扫描图着色", isOn: $tint)
                if tint {
                    HStack {
                        field("深色 #", $ink, "")
                        field("浅色 #", $paper, "")
                    }
                }
                if file.encrypted {
                    Toggle("移除打开密码与打印、复制限制", isOn: $unlock).help("仅在验证文档所有者密码后生成未加密副本")
                    if unlock && !file.details.owner { SecureField("所有者密码", text: $ownerKey) }
                }
                Text("清理会影响部分表单或交互功能。不会彻底清除隐藏信息或敏感文字。").foregroundStyle(.secondary)
                primary {
                    if tint {
                        try validateColor(ink)
                        try validateColor(paper)
                    }
                    if unlock && !file.details.owner && ownerKey.isEmpty { throw Problem("请填写所有者密码") }
                    copyPDF([
                        "dropNotes": dropNotes, "dropThumbs": dropThumbs, "dropForms": dropForms,
                        "dropText": dropText, "dropMarks": dropMarks, "dropAttachments": dropAttachments,
                        "tint": tint, "ink": ink, "paper": paper,
                        "cleanActions": actions, "clean": clean, "bw": bw, "bwMode": bwMode, "compact": compact,
                        "clearMeta": clearMeta,
                        "unprotect": unlock,
                    ])
                }
            }
        }
    }
}
