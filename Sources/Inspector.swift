import SwiftUI

struct Inspector: View {
    @ObservedObject var model: Studio
    @State private var linked = false
    @State private var side = 2
    @State private var custom = false
    @State private var crop = false
    @State private var more = false
    private let directions = ["左", "上", "右", "下"]
    private var rel: Bool { model.recipe.relative }
    private var uniform: Bool { model.recipe.paper != nil }
    private var kind: Int { uniform ? 2 : rel ? 1 : 0 }
    func changeMode(_ value: Int) {
        guard value != kind else { return }
        var changes = model.recipe
        linked = false
        if value == 2 {
            changes.paper = Paper()
            model.viewMode = .guides
            model.recipe = changes
            return
        }
        changes.paper = nil
        if (value == 1) != rel {
            let width = model.spec?.width ?? 1
            let height = model.spec?.height ?? 1
            for i in 0..<4 {
                let v = Recipe.parse(changes.edges[i]) ?? 0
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
                    set: { model.recipe.paper?[keyPath: key] = $0 })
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
    func set(_ index: Int, _ text: String) {
        side = index
        if linked {
            model.recipe.edges = Array(repeating: text, count: 4)
        } else {
            model.recipe.edges[index] = text
        }
        if model.viewMode == .original { model.viewMode = .guides }
    }
    func field(_ index: Int) -> some View {
        HStack(spacing: 5) {
            Text(directions[index]).foregroundStyle(.secondary)
            TextField("0", text: Binding(get: { model.recipe.edges[index] }, set: { set(index, $0) }))
                .textFieldStyle(.plain).monospacedDigit().multilineTextAlignment(.trailing).frame(minWidth: 36)
            Text(rel ? "倍" : "mm").font(.caption).foregroundStyle(.secondary)
        }.padding(.horizontal, 8).frame(height: 32)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary.opacity(0.24)))
            .help(directions[index] + "边，正数向外扩展，负数向内裁切")
    }
    @ViewBuilder var dimensions: some View {
        if let p = model.spec {
            let m = model.rule?.margins(p, model.number + 1) ?? Margins()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("原稿")
                    Spacer()
                    Text("\(decimal(p.width)) × \(decimal(p.height)) mm")
                }.foregroundStyle(.secondary)
                if let issue {
                    Text(issue).foregroundStyle(.red)
                } else {
                    HStack {
                        Text("成品")
                        Spacer()
                        Text("\(decimal(p.width+m.left+m.right)) × \(decimal(p.height+m.top+m.bottom)) mm")
                            .fontWeight(.semibold)
                    }
                    if rel && !uniform {
                        Text(
                            "左 \(decimal(m.left))　右 \(decimal(m.right))　上 \(decimal(m.top))　下 \(decimal(m.bottom)) mm"
                        ).font(.caption).foregroundStyle(.secondary)
                    }
                    if model.rule?.matches(model.number + 1) == false {
                        Text("当前页不在调整范围内").foregroundStyle(.orange)
                    }
                }
            }.font(.callout).monospacedDigit().padding(12).background(
                Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        }
    }
    private var basic: Bool {
        !custom && !rel && !uniform
            && model.recipe.edges.enumerated().allSatisfy { i, v in i == side || Recipe.parse(v) == 0 }
    }
    private var amount: Double { abs(Recipe.parse(model.recipe.edges[side]) ?? 0) }
    func adjust(_ value: Double, _ direction: Int, _ cutting: Bool) {
        var r = model.recipe
        r.paper = nil
        r.relative = false
        r.edges = Array(repeating: "0", count: 4)
        r.edges[direction] = decimal(cutting ? -value : value)
        linked = false
        side = direction
        crop = cutting
        custom = false
        model.recipe = r
        if model.viewMode == .original { model.viewMode = .guides }
    }
    var quickEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach([0, 2, 1, 3], id: \.self) { i in
                    Button {
                        adjust(amount == 0 ? (crop ? 5 : 70) : amount, i, crop)
                    } label: {
                        Label(
                            directions[i], systemImage: ["arrow.left", "arrow.up", "arrow.right", "arrow.down"][i]
                        )
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundColor(side == i ? .white : .primary)
                        .background(
                            side == i ? Color.sea : Color.secondary.opacity(0.09),
                            in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Text(crop ? "裁去" : "留白").fontWeight(.medium)
                Slider(
                    value: Binding(get: { min(amount, 150) }, set: { adjust($0, side, crop) }), in: 0...150,
                    step: 1, onEditingChanged: model.editingSlider)
                TextField(
                    "0",
                    text: Binding(
                        get: { model.recipe.edges[side].replacingOccurrences(of: "-", with: "") },
                        set: { v in
                            let t = v.replacingOccurrences(of: "-", with: "")
                            model.recipe.edges[side] = crop && !t.isEmpty ? "-" + t : t
                        })
                ).multilineTextAlignment(.center).frame(width: 46)
                Text("mm").foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                ForEach(crop ? [3, 5, 10, 20] : [20, 40, 70, 100], id: \.self) { n in
                    Button("\(n) mm") { adjust(Double(n), side, crop) }.controlSize(.small).frame(
                        maxWidth: .infinity)
                }
            }
        }
    }
    var adjustments: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("页面设计").font(.title2.bold())
                Spacer()
                Menu {
                    Button("保存为预设…") { model.savePreset() }.disabled(issue != nil)
                    ForEach(model.presets) { item in
                        Button(item.name) {
                            model.recipe = item.recipe
                            custom = true
                        }
                    }
                    if !model.presets.isEmpty {
                        Menu("删除预设") {
                            ForEach(model.presets) { item in
                                Button(item.name) { model.presets.removeAll { $0.name == item.name } }
                            }
                        }
                    }
                } label: {
                    Text("预设")
                }.fixedSize()
                Button {
                    linked = false
                    custom = false
                    side = 2
                    crop = false
                    model.recipe = Recipe()
                    model.viewMode = .guides
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }.buttonStyle(.borderless).help("重置页面设计")
            }
            Picker(
                "",
                selection: Binding(
                    get: { basic ? (crop ? 1 : 0) : 2 },
                    set: { choice in
                        if choice == 2 { custom = true } else { adjust(choice == 1 ? 5 : 70, side, choice == 1) }
                    })
            ) {
                Text("扩边").tag(0)
                Text("裁切").tag(1)
                Text("自定义").tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            if basic {
                quickEditor
            } else {
                Picker("调整方式", selection: Binding(get: { kind }, set: changeMode)) {
                    Text("绝对 · mm").tag(0)
                    Text("相对 · 倍数").tag(1)
                    Text("统一尺寸").tag(2)
                }.labelsHidden().pickerStyle(.segmented).help("绝对与相对按当前页换算。统一尺寸按目标宽高居中裁切或补白")
                if uniform {
                    paperControls
                } else {
                    Text(rel ? "左右按原宽，上下按原高。正扩展，负裁切。" : "正数向外扩展，负数向内裁切。").font(.caption).foregroundStyle(
                        .secondary)
                    VStack(spacing: 7) {
                        HStack(spacing: 10) {
                            field(0)
                            field(2)
                        }
                        HStack(spacing: 10) {
                            field(1)
                            field(3)
                        }
                    }
                    Toggle(
                        "四边联动",
                        isOn: Binding(
                            get: { linked },
                            set: {
                                linked = $0
                                if linked { set(side, model.recipe.edges[side]) }
                            })
                    )
                    .help("把最近编辑的数值应用到四边")
                }
            }
            if !basic || !crop {
                Divider()
                PaperControls(model: model)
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
            if model.files.count > 1 { Text("边距和纸张将应用到全部文稿").font(.caption).foregroundStyle(.secondary) }
            if model.files.count == 1 && model.recipe != Recipe() {
                Button("应用到工作副本") { model.bakeMargins() }.disabled(issue != nil)
                    .help("固定当前边距并重置参数，再继续使用其他工具。可撤销。")
            }
            if !basic { dimensions }
        }.onChange(of: model.recipe.edges) { values in
            if basic, let v = Recipe.parse(values[side]), v != 0 { crop = v < 0 }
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
                    model.mode == .merge ? "合并导出…" : (model.mode == .split ? "拆分导出…" : "导出 PDF…"),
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
            ScrollView { adjustments.padding(18) }
            Divider()
            output
        }
    }
}
