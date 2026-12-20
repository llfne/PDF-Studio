import SwiftUI
import UniformTypeIdentifiers

struct Configuration: Codable {
    var options: Preferences
    var presets: [Preset]
    func check() throws {
        _ = try options.validated()
        guard Set(presets.map(\.name)).count == presets.count,
            Set(options.favorites).count == options.favorites.count
        else { throw Problem("模板或收藏项重名") }
        for p in presets { _ = try p.recipe.compile() }
    }
}
extension Studio {
    var uiLocale: Locale {
        prefs.language == 0 ? .current : Locale(identifier: prefs.language == 1 ? "zh-Hans" : "en")
    }
    func key(_ name: String) -> KeyEquivalent { KeyEquivalent(prefs.shortcuts[name]?.first ?? "o") }
    func sample() { if let url = Bundle.main.url(forResource: "山海手记", withExtension: "pdf") { load([url]) } }
    func visit(_ page: String) {
        if let link = URL(string: "https://github.com/llfne/PDF-Studio/" + page) { NSWorkspace.shared.open(link) }
    }
}
struct SettingsPanel: View {
    @ObservedObject var model: Studio
    @State var tab = 0
    @State private var message = ""
    @State private var reset = false
    @State private var incoming: Configuration?
    let tabs = ["通用", "外观", "页面与纸张", "导出", "性能", "高级"]
    let icons = [
        "gearshape", "circle.lefthalf.filled", "doc", "square.and.arrow.up", "speedometer", "slider.horizontal.3",
    ]
    var options: Binding<Preferences> { $model.prefs }
    func list(_ name: String, _ key: WritableKeyPath<Preferences, Int>, _ values: [String]) -> some View {
        Picker(LocalizedStringKey(name), selection: options[dynamicMember: key]) {
            ForEach(values.indices, id: \.self) { i in Text(LocalizedStringKey(values[i])).tag(i) }
        }
    }
    @ViewBuilder var general: some View {
        Section("启动") {
            list("启动时", \.startup, ["欢迎页", "空白工作区", "重新打开上次的原文件"])
            Picker("导入后打开", selection: $model.prefs.startTool) {
                Text("页面设计").tag("")
                ForEach(Tool.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
            }
            Toggle("记忆窗口大小与位置", isOn: $model.prefs.rememberWindow)
            Toggle("记住上次的页面参数", isOn: $model.prefs.rememberDesign)
            Toggle("退出前提醒未导出的修改", isOn: $model.prefs.confirm)
        }
        Section {
            list("界面语言", \.language, ["跟随系统", "简体中文", "English"])
            Text("语言设置适用于工作区和设置。工具详细说明与帮助使用简体中文。").font(.caption).foregroundStyle(.secondary)
        }
        Button("恢复默认设置…") { reset = true }
    }
    @ViewBuilder var appearance: some View {
        Section {
            list("外观", \.appearance, ["跟随系统", "浅色", "深色"])
            list("强调色", \.accent, ["跟随系统", "蓝色", "靛蓝", "橙色", "粉色"])
            list("界面密度", \.density, ["紧凑", "标准", "宽松"])
            list("预览背景", \.backdrop, ["跟随系统", "窗口色", "石墨灰", "浅灰"])
        }
        Section {
            Toggle("页面阴影", isOn: $model.prefs.shadow)
            Toggle("页面边框", isOn: $model.prefs.outline)
            Toggle("面板切换动画", isOn: $model.prefs.motion)
            Toggle("工具栏显示文字", isOn: $model.prefs.labels)
        }
    }
    @ViewBuilder var paper: some View {
        Section {
            Picker("计量单位", selection: $model.prefs.unit) {
                ForEach(UnitChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Stepper("最多 \(model.prefs.decimals) 位小数", value: $model.prefs.decimals, in: 0...4)
            Toggle("默认适合宽度", isOn: $model.prefs.widthFit)
            Toggle("显示毫米标尺", isOn: $model.prefs.ruler)
            Toggle("拖动吸附至整毫米", isOn: $model.prefs.sticky)
            Toggle("选择纸样时自动扩展 70 mm", isOn: $model.prefs.autoExtend)
        }
        Section("新工作区的默认设计") {
            let r = model.prefs.initial
            Text(
                "左、上、右、下  " + r.edges.joined(separator: " / ") + (r.relative ? " 倍" : " mm") + " · "
                    + (r.note?.pattern.rawValue ?? "空白"))
            HStack {
                Button("使用当前工作区的设计") { model.prefs.initial = model.recipe }.disabled(
                    (try? model.recipe.compile()) == nil)
                Menu("从预设选择") {
                    ForEach(model.presets) { preset in Button(preset.name) { model.prefs.initial = preset.recipe }
                    }
                }.disabled(model.presets.isEmpty)
                Button("清除") { model.prefs.initial = Recipe() }
            }
            Text("包括纸张材质、间距、分区与页码范围。启用「记住上次的页面参数」时优先使用最近的设计。").font(.caption)
        }
    }
    @ViewBuilder var output: some View {
        Section {
            HStack {
                Text(model.prefs.destination.isEmpty ? "跟随系统保存位置" : model.prefs.destination).lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("选择目录…") {
                    let p = NSOpenPanel()
                    p.canChooseDirectories = true
                    p.canChooseFiles = false
                    if p.runModal() == .OK, let url = p.url { model.prefs.destination = url.path }
                }
                Button("清除") { model.prefs.destination = "" }
            }
            TextField("分别导出命名", text: $model.prefs.naming)
            Text("可用 {原名}、{日期}。示例  " + model.prefs.outputName("示例") + ".pdf").font(.caption)
            list("批量重名", \.collision, ["自动编号", "中止并提醒"])
            list("导出后", \.postExport, ["仅提示", "在访达中显示", "打开最后一份"])
            list("智能压缩默认模式", \.compression, Array(Compression.names.prefix(4)))
        }
        Section("主窗口导出时保留") {
            Toggle("书签", isOn: $model.prefs.keepMarks)
            Toggle("链接", isOn: $model.prefs.keepLinks)
            Toggle("批注", isOn: $model.prefs.keepNotes)
            Text("表单控件不随批注移除。跨文稿合并时需要核对内部跳转。").font(.caption)
        }
    }
    @ViewBuilder var performance: some View {
        Section {
            list("预览清晰度", \.quality, ["节省内存", "标准", "高清"])
            Toggle("大文件低内存模式", isOn: $model.prefs.economical)
            Stepper("预览缓存 \(model.prefs.cacheMB) MB", value: $model.prefs.cacheMB, in: 32...512, step: 16)
            Stepper("历史记录 \(model.prefs.history) 步", value: $model.prefs.history, in: 5...100, step: 5)
            Stepper("同时导出 \(model.prefs.parallel) 份", value: $model.prefs.parallel, in: 1...3)
            Text("缩略图使用预览缓存额度的四分之一。低内存模式限制渲染清晰度并串行导出。工作副本最多保留 8 步。").font(.caption)
            Button("清理预览与缩略图缓存") {
                model.clearCache()
                message = "已清理预览缓存。已应用的工作副本仍可使用。"
            }
        }
    }
    func transfer(_ save: Bool, _ templates: Bool) {
        do {
            if save {
                let p = NSSavePanel()
                p.allowedContentTypes = [.json]
                p.nameFieldStringValue = templates ? "PDF Studio 纸张模板.json" : "PDF Studio 设置.json"
                guard p.runModal() == .OK, let url = p.url else { return }
                var config = model.prefs
                config.destination = ""
                let data =
                    templates
                    ? try JSONEncoder().encode(model.presets)
                    : try JSONEncoder().encode(Configuration(options: config, presets: model.presets))
                try data.write(to: url, options: .atomic)
            } else {
                let p = NSOpenPanel()
                p.allowedContentTypes = [.json]
                guard p.runModal() == .OK, let url = p.url else { return }
                guard try FileStamp(url).size <= 32_000_000 else { throw Problem("配置文件超过 32 MB") }
                let data = try Data(contentsOf: url)
                var config: Configuration
                if templates {
                    let loaded = try JSONDecoder().decode([Preset].self, from: data)
                    config = Configuration(
                        options: model.prefs,
                        presets: model.presets.filter { p in !loaded.contains { $0.name == p.name } } + loaded)
                } else {
                    config = try JSONDecoder().decode(Configuration.self, from: data)
                }
                config.options.destination = model.prefs.destination
                try config.check()
                incoming = config
            }
        } catch { message = error.localizedDescription }
    }
    @ViewBuilder var advanced: some View {
        Section("快捷键") {
            ForEach(["导入", "导出", "搜索", "工具箱"], id: \.self) { name in
                Picker(
                    LocalizedStringKey(name),
                    selection: Binding(
                        get: { model.prefs.shortcuts[name] ?? "" },
                        set: { v in
                            if model.prefs.shortcuts.values.contains(v) {
                                message = "该快捷键已被使用"
                                return
                            }
                            model.prefs.shortcuts[name] = v
                        })
                ) {
                    ForEach(Preferences.keys, id: \.self) { k in
                        Text((name == "工具箱" ? "⇧⌘" : "⌘") + k.uppercased()).tag(k)
                    }
                }
            }
        }
        Section("设置与纸张预设") {
            HStack {
                Button("导入设置…") { transfer(false, false) }
                Button("导出设置…") { transfer(true, false) }
                Button("导入模板…") { transfer(false, true) }
                Button("导出模板…") { transfer(true, true) }
            }
            ForEach(model.presets) { item in
                HStack {
                    Text(item.name)
                    Spacer()
                    Button("删除") { model.presets.removeAll { $0.name == item.name } }
                }
            }
        }
        Section("本次运行日志") {
            Text(model.events.isEmpty ? "尚无操作" : model.events.joined(separator: "\n")).textSelection(.enabled)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(tabs.indices, id: \.self) { i in
                    Button {
                        tab = i
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: icons[i]).font(.title2)
                            Text(LocalizedStringKey(tabs[i])).font(.callout)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundStyle(tab == i ? model.prefs.tint : Color.primary)
                        .background(
                            tab == i ? model.prefs.tint.opacity(0.10) : .clear,
                            in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain)
                }
            }.padding(12)
            Divider()
            Form {
                switch tab {
                case 0: general
                case 1: appearance
                case 2: paper
                case 3: output
                case 4: performance
                default: advanced
                }
            }.formStyle(.grouped).id(tab)
        }.frame(width: 620, height: 535)
            .alert("恢复默认设置？", isPresented: $reset) {
                Button("保留", role: .cancel) {}
                Button("恢复") {
                    model.prefs = Preferences()
                    UserDefaults.standard.removeObject(forKey: "Studio.lastRecipe")
                }
            } message: {
                Text("保留文稿、工作副本和收藏的纸张预设。")
            }
            .alert("PDF Studio", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } }))
        {
            Button("好") { message = "" }
        } message: {
            Text(message)
        }
            .confirmationDialog(
                "导入配置并更新同名模板？", isPresented: Binding(get: { incoming != nil }, set: { if !$0 { incoming = nil } })
            ) {
                Button("导入") {
                    if let incoming {
                        model.prefs = incoming.options
                        model.presets = incoming.presets
                    }
                }
            }
    }
}
