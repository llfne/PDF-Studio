import SwiftUI

struct Inspector: View {
    @ObservedObject var model: Studio
    @State private var side = 2
    @State private var typed = ""
    @State private var editing: Int?
    @State private var more = false
    private let directions = ["左", "上", "右", "下"]
    private var rel: Bool { model.recipe.relative }
    private var uniform: Bool { model.recipe.paper != nil }
    private var kind: Int { uniform ? 2 : rel ? 1 : 0 }
    func changeMode(_ value: Int) {
        guard value != kind else { return }
        var changes = model.recipe
        model.linkage = 0
        if value == 2 {
            changes.paper = model.lastTarget ?? Paper()
            model.viewMode = .guides
            model.recipe = changes
            return
        }
        if let p = changes.paper { model.lastTarget = p }
        changes.paper = nil
        if (value == 1) != rel {
            let width = model.spec?.width ?? 1
            let height = model.spec?.height ?? 1
            for i in 0..<4 {
                guard let v = Recipe.parse(changes.edges[i]) else { return }
                let base = i % 2 == 0 ? width : height
                changes.edges[i] = decimal(value == 1 ? v / base : v * base, 8)
            }
            changes.relative = value == 1
        }
        model.recipe = changes
    }
    func sizeField(_ horizontal: Bool) -> some View {
        let key: WritableKeyPath<Paper, String> = horizontal ? \.width : \.height
        return HStack {
            Text(horizontal ? "宽" : "高")
            TextField(
                "",
                text: Binding(
                    get: { model.recipe.paper?[keyPath: key] ?? "" },
                    set: { model.setTarget(horizontal, $0) })
            ).textFieldStyle(.roundedBorder)
            Text("mm").foregroundStyle(.secondary)
        }.help("按页面显示方向填写成品尺寸，单位毫米")
    }
    var paperControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sizeField(true)
                sizeField(false)
            }
            HStack {
                Button("A4") { model.recipe.paper = Paper() }.help("210 × 297 mm")
                Button("A3") { model.recipe.paper = Paper(width: "297", height: "420") }.help("297 × 420 mm")
                Button("横竖互换") {
                    if let p = model.recipe.paper { model.recipe.paper = Paper(width: p.height, height: p.width) }
                }.help("交换纸张宽度与高度")
                Button("最大宽高") {
                    var w = 0.0
                    var h = 0.0
                    for f in model.files {
                        for p in f.pages {
                            w = max(w, p.width)
                            h = max(h, p.height)
                        }
                    }
                    model.recipe.paper = Paper(
                        width: decimal(ceil(w * 10000) / 10000, 4), height: decimal(ceil(h * 10000) / 10000, 4))
                }.help("用全部导入页的最大宽和最大高，补足留白")
            }.controlSize(.small)
            Toggle("锁定宽高比", isOn: $model.prefs.lockRatio)
            Text("内容居中，原比例不变。小纸张会裁切，大纸张会留白。").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var issue: String? {
        do {
            let rule = try model.recipe.compile()
            if let p = model.spec { return rule.validate(p, model.number + 1) }
            return nil
        } catch { return error.localizedDescription }
    }
    @State private var confirmSync = false
    @FocusState private var focus: Int?
    private var factor: Double { rel ? 1 : model.prefs.unit.divisor }
    func field(_ index: Int) -> some View {
        let selected = focus == index
        let label = directions[index]
        let raw = model.recipe.edges[index]
        return HStack(spacing: 2) {
            Text(LocalizedStringKey(label)).foregroundStyle(.secondary)
            TextField(
                "0",
                text: Binding(
                    get: {
                        let text = model.recipe.edges[index]
                        if editing == index && selected, let val = Recipe.parse(typed),
                            let mm = Recipe.parse(text), abs(val * factor - mm) < 1e-7
                        {
                            return typed
                        }
                        guard factor != 1, let n = Recipe.parse(text), !text.isEmpty else { return text }
                        return decimal(n / factor, 6)
                    },
                    set: { v in
                        side = index
                        typed = v
                        editing = index
                        if factor != 1, let n = Recipe.parse(v), !v.isEmpty {
                            model.setEdge(index, decimal(n * factor, 8))
                        } else {
                            model.setEdge(index, v)
                        }
                    })
            )
            .focused($focus, equals: index)
            .onChange(of: focus) {
                if $0 == index { side = index }
                if $0 != editing { editing = nil }
            }
            .onMoveCommand { d in
                guard d == .up || d == .down else { return }
                let unit = rel ? 0.01 : factor
                let step = NSEvent.modifierFlags.contains(.shift) ? unit * 10 : unit
                model.setEdge(index, decimal((Recipe.parse(raw) ?? 0) + (d == .up ? step : -step), 8))
            }
            .accessibilityLabel(label + "边距").textFieldStyle(.plain).multilineTextAlignment(.trailing)
            .monospacedDigit()
            Button {
                model.setEdge(index, "0", link: 0)
            } label: {
                Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.secondary)
            }.buttonStyle(.plain).help("只重置" + label + "边").opacity(raw == "0" && !selected ? 0.25 : 0.75)
        }.padding(.horizontal, 7).frame(height: 32)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7).stroke(
                    selected ? model.prefs.tint : Color.secondary.opacity(0.3))
            )
            .help(label + "边，正数扩展，负数裁切。方向键微调，按 ⇧ 加速。")
    }
    var marginPanel: some View {
        VStack(spacing: 9) {
            Picker("调整方式", selection: Binding(get: { kind }, set: changeMode)) {
                (Text("边距") + Text(" · " + model.prefs.unit.rawValue)).tag(0)
                Text("倍数").tag(1)
                Text("统一尺寸").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            if uniform {
                paperControls
            } else {
                field(1).frame(width: 99)
                HStack(spacing: 9) {
                    field(0)
                    ZStack {
                        RoundedRectangle(cornerRadius: 4).fill(.background).shadow(
                            color: .black.opacity(0.11), radius: 2, y: 1)
                        RoundedRectangle(cornerRadius: 3).stroke(
                            model.prefs.tint.opacity(0.68), style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                        ).padding(5)
                        Image(systemName: model.linkage == 0 ? "arrow.up.left.and.arrow.down.right" : "link")
                            .foregroundStyle(model.prefs.tint)
                    }.frame(width: 48, height: 58)
                    field(2)
                }
                field(3).frame(width: 99)
                Picker("联动", selection: $model.linkage) {
                    Text("独立").tag(0)
                    Text("左右").tag(1)
                    Text("上下").tag(2)
                    Text("四边").tag(3)
                }.labelsHidden().pickerStyle(.segmented).help("联动在下次输入时生效，不会清空已有边距")
                if !rel {
                    let number = Recipe.parse(model.recipe.edges[side]) ?? 0
                    HStack {
                        Text(directions[side] + "边").font(.callout)
                        Slider(
                            value: Binding(get: { number }, set: { model.setEdge(side, decimal($0, 3)) }),
                            in: min(-40, number)...max(150, number), step: 0.5,
                            onEditingChanged: model.editingSlider)
                        Text(decimal(number / factor, model.prefs.decimals) + " " + model.prefs.unit.rawValue)
                            .font(.caption).monospacedDigit()
                    }
                }
                HStack {
                    Text("正数扩边，负数裁切").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Menu("快捷设置") {
                        Button("右侧加 70 mm") {
                            model.setEdge(2, rel ? decimal(70 / (model.spec?.width ?? 210), 8) : "70", link: 0)
                        }
                        Button("四边等宽") { model.setEdge(side, model.recipe.edges[side], link: 3) }
                        Button("左右对称") {
                            let i = side == 2 ? 2 : 0
                            model.setEdge(i, model.recipe.edges[i], link: 1)
                        }
                        Button("上下对称") {
                            let i = side == 3 ? 3 : 1
                            model.setEdge(i, model.recipe.edges[i], link: 2)
                        }
                        Button("清零四边") { model.recipe.edges = ["0", "0", "0", "0"] }
                    }.fixedSize().controlSize(.small)
                }
            }
        }
    }
    var adjustments: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("页面设计").font(.title3.bold())
                Spacer()
                Menu("预设") {
                    Button("保存为预设…") { model.savePreset() }.disabled(issue != nil)
                    ForEach(model.presets) { item in Button(item.name) { model.recipe = item.recipe } }
                    if !model.presets.isEmpty {
                        Menu("删除预设") {
                            ForEach(model.presets) { item in
                                Button(item.name) { model.presets.removeAll { $0.name == item.name } }
                            }
                        }
                    }
                }.fixedSize()
                Button {
                    model.linkage = 0
                    side = 2
                    model.recipe = Recipe()
                    model.viewMode = .guides
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }.buttonStyle(.borderless).help("重置页面设计，可撤销")
            }
            if model.files.count > 1 {
                Picker(
                    "设置范围",
                    selection: Binding(
                        get: { model.design.independent },
                        set: { on in
                            if on { model.useIndependent(true) } else { confirmSync = true }
                        })
                ) {
                    Text("全部文稿").tag(false)
                    Text("分别设置").tag(true)
                }.labelsHidden().pickerStyle(.segmented)
                    .confirmationDialog("把当前参数同步到所有文稿？", isPresented: $confirmSync) {
                        Button("同步并继续联动") { model.useIndependent(false) }
                        Button("只同步一次") { model.synchronizeDesign() }
                    }
                if model.design.independent { Button("同步当前设计到全部…") { confirmSync = true }.buttonStyle(.link) }
            }
            Picker("编辑区域", selection: $model.showPaper) {
                Text("页面边距").tag(false)
                Text("笔记纸").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if model.showPaper {
                PaperControls(model: model)
            } else {
                marginPanel
                Button {
                    model.showPaper = true
                } label: {
                    HStack {
                        PaperChip(value: model.recipe.note ?? NotePaper()).frame(width: 50)
                        Text(
                            model.recipe.note?.divided == true
                                ? "分区纸样"
                                : (model.recipe.note?.pattern.rawValue ?? "空白") + " · "
                                    + (model.recipe.note?.stock.rawValue ?? "素纸"))
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.padding(8).background(Color.secondary.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).help("设置纸样、颜色、材质和间距")
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            Divider()
            DisclosureGroup("范围与装订", isExpanded: $more) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("应用到").fontWeight(.semibold)
                        Spacer()
                        Picker("页面范围", selection: $model.recipe.scope) {
                            ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().fixedSize().help("只调整每份文件中符合条件的页面，其余页面原样保留")
                    }
                    if model.recipe.scope == .range {
                        TextField("例如 1, 3-5, 8", text: $model.recipe.range).help("每个文稿从第 1 页分别计数，不存在的页码会跳过")
                    }
                    if !uniform { Toggle("偶数页左右镜像", isOn: $model.recipe.mirror).help("在每份文件的偶数页交换左右边距，适合双面装订") }
                }.padding(.top, 10)
            }
            if model.recipe.scope != .all && !more {
                Text(model.recipe.scope.rawValue + " " + model.recipe.range).foregroundStyle(.secondary)
            }
            if model.files.count == 1 && model.recipe != Recipe() {
                Button("应用到工作副本") { model.bakeMargins() }.disabled(issue != nil)
                    .help("固定当前边距并重置参数，再继续使用其他工具。可撤销。")
            }
        }
    }
    var output: some View {
        VStack(alignment: .leading, spacing: 11) {
            if model.files.count > 1 || model.mode != .separate {
                Picker("导出方式", selection: $model.mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).help("保留各文件、按列表合并，或按页数、页段、书签拆分")
            } else {
                HStack {
                    Text("导出当前文稿").foregroundStyle(.secondary)
                    Spacer()
                    Button("按页拆分…") { model.mode = .split }.buttonStyle(.link)
                }
            }
            if model.mode == .merge {
                Toggle("按文件名添加上级书签", isOn: $model.chapters).help("自动保留文档内书签，按合并顺序更新目标页码")
                if model.chapters {
                    Picker("上级样式", selection: $model.chapterStyle) {
                        Text("常规").tag(0)
                        Text("粗体").tag(1)
                        Text("斜体").tag(2)
                    }.help("右键左侧文稿可设置书签名称")
                }
            }
            if model.mode == .split {
                Toggle("为分卷添加上级书签", isOn: $model.splitTitle).help("以原文件名和页码范围命名，保留分卷内的书签")
                Picker("拆分方式", selection: $model.splitMode) {
                    Text("固定页数").tag(SplitMode.fixed)
                    Text("指定页段").tag(SplitMode.ranges)
                    Text("按书签分章").tag(SplitMode.chapters)
                }.help("按页数、页段或书签指向的页码拆分")
                if model.splitMode == .chapters {
                    Stepper("使用前 \(model.chapterDepth) 级书签", value: $model.chapterDepth, in: 1...64)
                        .help("每个不同的起始页生成一份，首章前的内容单独保留")
                    Text("同页书签合并，目录前页单独保留。").font(.caption).foregroundStyle(.secondary)
                } else if model.splitMode == .ranges {
                    TextField("例如 1-3, 5, 8-10", text: $model.sections).help("每段输出一份 PDF，未指定的页不导出")
                    Text("每段单独导出，逗号分隔。").font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("每")
                        TextField("1", text: $model.split).frame(width: 52).help("最后一份可少于设定页数")
                        Text("页拆为一份 PDF")
                    }
                }
            } else if model.files.count > 1 {
                Text(
                    model.mode == .merge
                        ? (model.files.count < 2 ? "请再导入一份文稿。" : "按左侧顺序合并为一份 PDF。") : "另存为新文件，保留原件。"
                ).font(.callout).foregroundStyle(.secondary)
            }
            Button {
                model.export()
            } label: {
                Label(
                    LocalizedStringKey(
                        model.mode == .merge ? "合并导出…" : (model.mode == .split ? "拆分导出…" : "导出 PDF…")),
                    systemImage: "square.and.arrow.up"
                ).frame(maxWidth: .infinity).frame(height: 25)
            }.buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(
                    (model.mode == .split && model.splitMode == .ranges ? model.rule == nil : issue != nil)
                        || (model.mode == .merge && model.files.count < 2)
                )
                .help("选择保存位置并导出全部文稿  ⌘E")
        }.padding(17)
    }
    var body: some View {
        VStack(spacing: 0) {
            ScrollView { adjustments.padding([12, 16, 20][model.prefs.density] as CGFloat) }
            Divider()
            output
        }
    }
}
