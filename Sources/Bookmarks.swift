import PDFKit
import SwiftUI

struct ReadingView: NSViewRepresentable {
    let file: Source, page: Int
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePage
        view.displayBox = .cropBox
        view.document = PDFDocument(url: file.url)
        if view.document?.isLocked == true { _ = view.document?.unlock(withPassword: file.password) }
        view.autoScales = true
        return view
    }
    func updateNSView(_ v: PDFView, context: Context) {
        if let target = v.document?.page(at: page), target !== v.currentPage { v.go(to: target) }
    }
}
extension Toolbox {
    var reader: some View {
        VStack(spacing: 12) {
            HStack {
                Toggle("从右到左", isOn: $readerRTL)
                Spacer()
                Button(readerRTL ? "下一页" : "上一页") { readerPage += readerRTL ? 1 : -1 }.disabled(
                    readerRTL ? readerPage >= file.pages.count - 1 : readerPage == 0)
                Text("\(readerPage+1) / \(file.pages.count)").monospacedDigit()
                Button(readerRTL ? "上一页" : "下一页") { readerPage += readerRTL ? -1 : 1 }.disabled(
                    readerRTL ? readerPage == 0 : readerPage >= file.pages.count - 1)
                Spacer()
                if let m = marks.last(where: { $0.page > 0 && $0.page <= readerPage + 1 }) {
                    Text(m.title).lineLimit(1).frame(maxWidth: 138).foregroundStyle(.secondary)
                }
                Button("在此页增加书签") {
                    addMark(readerPage + 1)
                    showReader = false
                    tool = .bookmarks
                }
                Button("完成") { showReader = false }.keyboardShortcut(.cancelAction)
            }
            ReadingView(file: file, page: readerPage)
        }.padding().frame(width: 830, height: 585)
    }
    func snapshot() {
        undo.append(marks)
        if undo.count > 12 { undo.removeFirst() }
        matched = []
    }
    func choose(_ i: Int?) {
        selected = i
        if let i, marks.indices.contains(i) {
            let m = marks[i]
            readerPage = min(file.pages.count - 1, max(0, m.page - 1))
            if m.kind == "/XYZ", let args = m.args, args.count >= 3 {
                let xy = file.pages[readerPage].displayPoint(args)
                destinationX = decimal(xy[0])
                destinationY = decimal(xy[1])
                magnification = decimal(args[2] ?? 1)
            } else {
                destinationX = "0"
                destinationY = "0"
                magnification = "1"
            }
        }
    }
    func addMark(_ page: Int) {
        snapshot()
        let i = selected.map { marks.branchEnd($0) } ?? marks.count
        let level = selected.flatMap { marks.indices.contains($0) ? marks[$0].level : nil } ?? 0
        marks.insert(Mark(title: "第 \(page) 页", page: page, level: level), at: i)
        choose(i)
    }
    func binding<T>(_ index: Int, _ key: WritableKeyPath<Mark, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { marks.indices.contains(index) ? marks[index][keyPath: key] : fallback },
            set: { v in
                if marks.indices.contains(index) { marks[index][keyPath: key] = v }
            })
    }
    func updateMatched(_ change: (inout Mark) throws -> Void) throws {
        let found = try matchMarks(marks, pattern: pattern, xpath: xpath)
        guard !found.isEmpty else { throw Problem("没有匹配的书签") }
        var list = marks
        for i in found { try change(&list[i]) }
        snapshot()
        list.normalizeLevels()
        marks = list
        matched = found
        choose(found.min())
        status = "已更新 \(found.count) 条书签。"
    }
    func validateColor(_ color: String) throws {
        guard color.count == 6, color.allSatisfy(\.isHexDigit) else { throw Problem("请输入 6 位十六进制颜色，例如 0066CC") }
    }
    var bookmarkEditor: some View {
        VStack(spacing: 10) {
            HStack {
                Button("新增") { addMark(readerPage + 1) }.help("在选中项后增加书签")
                Button("删除") {
                    if let i = selected, marks.indices.contains(i) {
                        snapshot()
                        marks.deleteParent(i)
                        choose(marks.isEmpty ? nil : min(i, marks.count - 1))
                    }
                }.disabled(selected == nil).help("删除当前书签，子项保留")
                Button("撤销批改") {
                    if let rows = undo.popLast() {
                        marks = rows
                        choose(rows.isEmpty ? nil : 0)
                        matched = []
                    }
                }.disabled(undo.isEmpty)
                Button("阅读定位…") { showReader = true }.help("查看书签目标页，支持从右到左翻页")
                Spacer()
                Menu("更多") {
                    Button("复制匹配项或选中书签") {
                        let set = matched.isEmpty ? Set([selected].compactMap { $0 }) : matched
                        clipMarks = marks.indices.filter { set.contains($0) }.map { marks[$0] }
                        status = "已复制 \(clipMarks.count) 条书签。"
                    }
                    Button("粘贴书签") {
                        snapshot()
                        let i = selected.map { marks.branchEnd($0) } ?? marks.count
                        var copies = clipMarks
                        copies.normalizeLevels()
                        let level = selected.flatMap { marks.indices.contains($0) ? marks[$0].level : nil } ?? 0
                        for j in copies.indices { copies[j].level += level }
                        marks.insert(contentsOf: copies, at: i)
                        marks.normalizeLevels()
                        choose(i)
                    }.disabled(clipMarks.isEmpty)
                    Button("空目标沿用下一条书签的位置") {
                        snapshot()
                        var last: Mark?
                        for i in marks.indices.reversed() {
                            if marks[i].page > 0 {
                                last = marks[i]
                            } else if marks[i].uri == nil, let last {
                                marks[i].page = last.page
                                marks[i].kind = last.kind
                                marks[i].args = last.args
                            }
                        }
                    }
                    Divider()
                    Button("导入 PDFPatcher 信息 XML 或 TXT…") {
                        attempt {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [.xml, .plainText]
                            guard panel.runModal() == .OK, let url = panel.url else { return }
                            let data = try Data(contentsOf: url)
                            let doc =
                                try url.pathExtension.lowercased() == "xml"
                                ? readLegacy(data, count: file.pages.count)
                                : simpleDocument(data, count: file.pages.count)
                            if let rows = doc.rows { receive(rows) }
                            metadata.merge(doc.metadata) { _, new in new }
                            exchange = doc.info
                            importedInfo = true
                            status =
                                "已载入 \(doc.rows?.count ?? 0) 条书签、\(exchange.labels.count) 段页码、\(exchange.links.count) 条链接、\(exchange.settings.count) 组页面设置。更多菜单可一起保存。"
                                + (exchange.warnings.isEmpty ? "" : "已跳过 \(exchange.warnings.count) 项特殊动作或链接。")
                        }
                    }
                    Button("导出 PDFPatcher 信息 XML…") {
                        guard let target = saveURL("信息", .xml) else { return }
                        let info = exchange
                        let rows = marks
                        let meta = metadata
                        run("正在导出文档信息…") {
                            try file.check()
                            var details = info
                            if details.settings.isEmpty {
                                let r = try Engine.call(["inputs": [file.input], "pageInfo": true])
                                guard let settings = r.settings else { throw Problem(r.error ?? "无法读取页面设置") }
                                details.settings = settings
                            }
                            let data = infoXML(rows, meta: meta, extras: details, pages: file.pages.count)
                            try data.write(to: target, options: .withoutOverwriting)
                            return "已保存文档信息和页面设置。"
                        } finished: { _ in
                            result = target
                        }
                    }
                    Button("导出简易书签 TXT…") {
                        saveData("目录", .plainText, simpleData(marks, meta: metadata, labels: exchange.labels))
                    }
                    Button("另存全部导入信息，应用页面设置并追加链接…") {
                        attempt {
                            guard marks.allSatisfy(validDestination) else { throw Problem("请检查书签位置") }
                            var options = try exchange.options()
                            options["marks"] = try marks.jsonObject()
                            options["metadata"] = metadata
                            copyPDF(options)
                        }
                    }.disabled(!importedInfo)
                    Button("书签与文档属性一起另存…") {
                        attempt {
                            guard marks.allSatisfy(validDestination) else { throw Problem("书签定位无效") }
                            copyPDF(["marks": try marks.jsonObject(), "metadata": metadata])
                        }
                    }
                    Divider()
                    Button("导出书签 JSON…") { attempt { saveData("书签", .json, try JSONEncoder().encode(marks)) } }
                    Button("导入书签 JSON…") {
                        attempt {
                            let p = NSOpenPanel()
                            p.allowedContentTypes = [.json]
                            guard p.runModal() == .OK, let url = p.url else { return }
                            let rows = try JSONDecoder().decode([Mark].self, from: Data(contentsOf: url))
                            guard
                                rows.allSatisfy({
                                    $0.page >= 0 && $0.page <= file.pages.count && (0...64).contains($0.level)
                                })
                            else { throw Problem("存在无效目标页或层级") }
                            snapshot()
                            marks = rows
                            marks.normalizeLevels()
                            choose(rows.isEmpty ? nil : 0)
                        }
                    }
                    Button("导出书签 XML…") {
                        saveData("书签", .xml, markup(marks).xmlData(options: [.nodePrettyPrint]))
                    }
                    Button("恢复原始书签") {
                        snapshot()
                        marks = file.details.marks
                        choose(marks.isEmpty ? nil : 0)
                    }
                }.fixedSize()
                primary("保存书签…") {
                    for m in marks {
                        try validateColor(m.color)
                        guard validDestination(m) else { throw Problem("请检查书签目标类型和坐标") }
                        guard !m.title.isEmpty, m.page >= 0, m.page <= file.pages.count else {
                            throw Problem("有书签标题为空或目标页超出范围")
                        }
                    }
                    copyPDF(["marks": try marks.jsonObject()])
                }
            }
            HSplitView {
                List(marks.indices, id: \.self, selection: Binding(get: { selected }, set: { choose($0) })) { i in
                    let m = marks[i]
                    HStack {
                        if matched.contains(i) {
                            Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                        }
                        if m.color != "000000" {
                            let rgb = markTitleColor(m.color)
                            Circle().fill(Color(red: rgb.0, green: rgb.1, blue: rgb.2)).frame(width: 9, height: 9)
                        }
                        Text(m.title).fontWeight(m.bold ? .bold : .regular).italic(m.italic).lineLimit(1).padding(
                            .leading, CGFloat(min(m.level, 6) * 10))
                        Spacer()
                        Text(m.page > 0 ? "\(m.page)" : "—").monospacedDigit()
                    }.tag(i).help(m.title)
                }.overlay { if marks.isEmpty { Text("暂无书签，点击新增或生成书签").foregroundStyle(.secondary) } }.frame(
                    minWidth: 238)
                ScrollView {
                    if let i = selected, marks.indices.contains(i) {
                        markFields(i)
                    } else {
                        Button("生成书签…") { tool = .generate }.padding()
                    }
                }.frame(minWidth: 322, idealWidth: 350)
            }
            Divider()
            batchBookmarks
        }.padding(17).sheet(isPresented: $showReader) { reader }
    }
    func markFields(_ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            TextField("标题", text: binding(i, \.title, "")).textFieldStyle(.roundedBorder)
            HStack {
                Stepper(
                    "第 \(marks[i].level+1) 级",
                    value: Binding(
                        get: { marks.indices.contains(i) ? marks[i].level : 0 },
                        set: { level in
                            snapshot()
                            marks.adjustBranch(i, level: level)
                        }), in: 0...(i == 0 ? 0 : min(64, marks[i - 1].level + 1))
                ).help("整体调整本条及其子书签的层级")
                Spacer()
                Button("上移") {
                    snapshot()
                    let next = marks.moveBranch(i, down: false)
                    choose(next)
                }.disabled(marks.sibling(of: i, down: false) == nil).help("带着子书签一起移动到上一项之前")
                Button("下移") {
                    snapshot()
                    let next = marks.moveBranch(i, down: true)
                    choose(next)
                }.disabled(marks.sibling(of: i, down: true) == nil).help("带着子书签一起移动到下一项之后")
            }
            HStack {
                Toggle("粗体", isOn: binding(i, \.bold, false))
                Toggle("斜体", isOn: binding(i, \.italic, false))
                Toggle("折叠", isOn: binding(i, \.closed, false))
            }
            HStack {
                Text("颜色 #")
                TextField("000000", text: binding(i, \.color, "000000")).textFieldStyle(.roundedBorder)
            }
            Divider()
            HStack {
                Text("目标页")
                TextField(
                    "",
                    value: Binding(
                        get: { marks.indices.contains(i) ? marks[i].page : 1 },
                        set: { p in
                            guard marks.indices.contains(i), p > 0, p <= file.pages.count else { return }
                            marks[i].page = p
                            marks[i].uri = nil
                            choose(i)
                        }), format: .number.grouping(.never)
                ).textFieldStyle(.roundedBorder).frame(width: 65)
                Button("适合整页") {
                    marks[i].kind = "/Fit"
                    marks[i].args = nil
                    choose(i)
                }
                Text(marks[i].kind ?? "无页面目标").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                field("距左", $destinationX)
                field("距上", $destinationY)
            }
            HStack {
                field("缩放", $magnification, "倍")
                Button("应用定位") {
                    attempt {
                        let xy = try point(i)
                        marks[i].kind = "/XYZ"
                        marks[i].args = xy.map { Optional($0) }
                        status = "已更新目标坐标和缩放，保存书签后生效。"
                    }
                }.help("从目标页左上角开始计量，0 倍表示保持原缩放")
            }
        }.padding(12)
    }
    func point(_ index: Int) throws -> [Double] {
        let row = marks[index]
        guard row.page > 0, row.page <= file.pages.count else { throw Problem("请先指定目标页码") }
        let p = file.pages[row.page - 1]
        let x = try number(destinationX)
        let y = try number(destinationY)
        let zoom = try number(magnification)
        guard x >= 0, x <= p.width, y >= 0, y <= p.height, zoom >= 0, zoom <= 64 else {
            throw Problem("目标超出页面或缩放超限")
        }
        return p.pdfPoint(x, y) + [zoom]
    }
    var batchBookmarks: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("批量修改").bold()
                Text("共 \(marks.count) 条").foregroundStyle(.secondary)
                Spacer()
                ForEach(["篇", "章", "节"], id: \.self) { word in
                    Button(word) {
                        xpath = false
                        pattern = "第.+?" + word
                        searchMarks()
                    }.help("选中标题含第几" + word + "的书签")
                }
                Toggle("XPath", isOn: $xpath).help("例如 //bookmark[@level='1']，匹配第一级")
            }
            HStack {
                TextField(xpath ? "//bookmark[@level='1']" : "正则表达式，留空选全部", text: $pattern)
                Button("查找") { searchMarks() }
                TextField("替换文本", text: $replace).frame(maxWidth: 140)
                Button("替换") {
                    attempt {
                        guard !pattern.isEmpty else { throw Problem("先输入匹配规则") }
                        let regex = xpath ? nil : try NSRegularExpression(pattern: pattern)
                        try updateMatched { m in
                            m.title =
                                regex?.stringByReplacingMatches(
                                    in: m.title, range: NSRange(m.title.startIndex..., in: m.title),
                                    withTemplate: replace) ?? replace
                        }
                    }
                }.help("正则替换支持 $1 等捕获组，XPath 替换整个标题")
            }.textFieldStyle(.roundedBorder)
            HStack {
                Picker("", selection: $batchStyle) {
                    Text("页码偏移").tag(0)
                    Text("粗体").tag(1)
                    Text("斜体").tag(2)
                    Text("常规").tag(3)
                    Text("颜色").tag(4)
                    Text("缩放").tag(5)
                    Text("升一级").tag(6)
                    Text("降一级").tag(7)
                    Text("展开").tag(8)
                    Text("折叠").tag(9)
                    Text("适合整页").tag(10)
                    Text("转为大写").tag(11)
                    Text("转为小写").tag(12)
                    Text("移到页顶").tag(13)
                    Text("清除缩放").tag(14)
                    Text("指定位置").tag(15)
                    Text("指定页码").tag(16)
                    Text("清除位置").tag(17)
                }.labelsHidden().frame(width: 122)
                if batchStyle == 0 {
                    TextField("偏移", value: $offset, format: .number.grouping(.never)).frame(width: 62)
                        .textFieldStyle(.roundedBorder)
                }
                if batchStyle == 4 { field("#", $batchColor, "") }
                if batchStyle == 15 {
                    field("距左", $destinationX)
                    field("距上", $destinationY)
                }
                if batchStyle == 16 {
                    TextField("页码", text: $targetPage).frame(width: 62).textFieldStyle(.roundedBorder)
                }
                if batchStyle == 5 { field("缩放", $magnification, "倍") }
                Button("应用到匹配项") {
                    attempt {
                        try updateMatched { m in
                            switch batchStyle {
                            case 0:
                                guard (-file.pages.count...file.pages.count).contains(offset), m.page + offset > 0,
                                    m.page + offset <= file.pages.count
                                else { throw Problem("页码偏移后超出文稿范围") }
                                m.page += offset
                            case 1: m.bold = true
                            case 2: m.italic = true
                            case 3:
                                m.bold = false
                                m.italic = false
                            case 4:
                                try validateColor(batchColor)
                                m.color = batchColor
                            case 6: m.level = max(m.level - 1, 0)
                            case 7: m.level = min(64, m.level + 1)
                            case 8: m.closed = false
                            case 9: m.closed = true
                            case 10:
                                m.kind = "/Fit"
                                m.args = nil
                            case 11: m.title = m.title.uppercased()
                            case 12: m.title = m.title.lowercased()
                            case 13:
                                if m.page > 0 {
                                    let xy = file.pages[m.page - 1].pdfPoint(0, 0)
                                    m.kind = "/XYZ"
                                    m.args = [xy[0], xy[1], nil]
                                }
                            case 15:
                                guard m.page > 0 else { throw Problem("匹配项包含没有目标页的书签") }
                                let spec = file.pages[m.page - 1]
                                let x = try number(destinationX)
                                let y = try number(destinationY)
                                guard x >= 0, x <= spec.width, y >= 0, y <= spec.height else {
                                    throw Problem("定位超出目标页面")
                                }
                                let xy = spec.pdfPoint(x, y)
                                let zoom = m.kind == "/XYZ" && m.args?.count == 3 ? m.args?[2] : nil
                                m.kind = "/XYZ"
                                m.args = [xy[0], xy[1], zoom]
                            case 16:
                                guard let page = Int(targetPage), page > 0, page <= file.pages.count else {
                                    throw Problem("目标页无效")
                                }
                                m.page = page
                                m.uri = nil
                                if m.kind == nil { m.kind = "/Fit" }
                            case 17:
                                if m.kind == "/XYZ", m.args?.count == 3 { m.args = [nil, nil, m.args?[2]] }
                            case 14: if m.kind == "/XYZ", m.args?.count == 3 { m.args?[2] = nil }
                            default:
                                let zoom = try number(magnification)
                                guard zoom >= 0, zoom <= 64 else { throw Problem("缩放超出范围") }
                                let args = m.kind == "/XYZ" ? m.args ?? [] : []
                                m.kind = "/XYZ"
                                m.args = [args.count > 0 ? args[0] : nil, args.count > 1 ? args[1] : nil, zoom]
                            }
                        }
                    }
                }.help("按上方查找条件重新匹配，条件为空时应用到所有书签")
            }
        }
    }
    func searchMarks() {
        attempt {
            matched = try matchMarks(marks, pattern: pattern, xpath: xpath)
            choose(matched.min())
            status = "匹配 \(matched.count) 条书签"
        }
    }
    func receive(_ rows: [Mark]) {
        snapshot()
        marks = rows
        choose(rows.isEmpty ? nil : 0)
        tool = .bookmarks
        status = "已生成 \(rows.count) 条书签，请核对后保存。"
    }
    @ViewBuilder var generatorTools: some View {
        Section("生成后可在书签编辑器中调整") {
            Picker("来源", selection: $generator) {
                Text("每页首行").tag(0)
                Text("匹配标题").tag(1)
                Text("目录文本").tag(2)
                Text("固定间隔").tag(3)
            }.pickerStyle(.segmented)
            if generator == 1 {
                TextField("正则表达式", text: $heading, prompt: Text("例如 ^第.+[章节]"))
                TextField("字体名称包含", text: $filterFont)
                TextField("匹配页码", text: $filterPages, prompt: Text("留空全部"))
                field("最小字号", $fontSize, "pt")
                HStack {
                    field("距上不超过", $filterTop)
                    field("距左不超过", $filterLeft)
                }
                Text("位置留空表示不限。").font(.caption).foregroundStyle(.secondary)
            } else if generator == 2 {
                TextEditor(text: $toc).frame(minHeight: 152)
                Text("每行一个标题和页码，例如「第一章 引言 …… 12」。也可先识别扫描目录。").foregroundStyle(.secondary)
                Stepper("页码偏移 \(tocOffset)", value: $tocOffset, in: -file.pages.count...file.pages.count)
                Button("转到文字识别") { tool = .ocr }
            } else if generator == 3 {
                Stepper("每 \(interval) 页", value: $interval, in: 1...10000)
            }
            primary("生成并检查…", "替换编辑器中的临时书签，可撤销") {
                if generator == 2 {
                    receive(try parseTOC(toc, shift: tocOffset, count: file.pages.count))
                } else if generator == 3 {
                    receive(
                        stride(from: 1, through: file.pages.count, by: interval).map {
                            Mark(title: "第 \($0) 页", page: $0)
                        })
                } else {
                    let first = generator == 0
                    let minSize = first ? 0 : try number(fontSize)
                    let regex = first ? "" : heading
                    var settings = TitleFilter()
                    if !first {
                        settings.font = filterFont
                        settings.pages = filterPages.isEmpty ? nil : Set(try indices(filterPages))
                        settings.top = filterTop.isEmpty ? nil : try number(filterTop)
                        settings.left = filterLeft.isEmpty ? nil : try number(filterLeft)
                    }
                    let selection = settings
                    run("正在扫描标题…") {
                        try file.check()
                        let rows = try generatedMarks(
                            file, pattern: regex, minSize: minSize, firstLine: first, filter: selection)
                        awaitMain { receive(rows) }
                        return "已生成 \(rows.count) 条书签，请核对后保存。"
                    }
                }
            }
        }
    }
}
