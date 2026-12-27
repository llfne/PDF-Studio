import SwiftUI
import UniformTypeIdentifiers

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = Studio.shared
        if !model.busy.isEmpty || model.tools { return .terminateCancel }
        return !model.prefs.confirm || !model.hasPending || model.confirmDiscard("退出并放弃未导出的修改？")
            ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) {
        WindowBridge.shared.stop()
        Studio.shared.rememberSession()
        Studio.shared.trackingSession = false
        UserDefaults.standard.removeObject(forKey: SessionState.key)
        RevisionFolder.cleanup()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func application(_ application: NSApplication, open urls: [URL]) { Studio.shared.load(urls) }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        let model = Studio.shared
        model.configure()
        let interrupted = UserDefaults.standard.data(forKey: SessionState.key) != nil
        model.resumeSession()
        if !interrupted { model.restoreLastFiles() }
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in
            if e.keyCode == 49 && e.type == .keyUp && model.peeking {
                model.peeking = false
                return nil
            }
            guard !model.tools, model.busy.isEmpty, model.current != nil, NSApp.keyWindow === model.mainWindow,
                !(NSApp.keyWindow?.firstResponder is NSTextView), e.type == .keyDown
            else { return e }
            if e.keyCode == 49 && e.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                model.peeking = true
                return nil
            }
            if e.charactersIgnoringModifiers?.lowercased() == "z", e.modifierFlags.contains(.command) {
                model.travel(redo: e.modifierFlags.contains(.shift))
                return nil
            }
            return e
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in model.peeking = false }
        }
    }
}
#if !VIEW_TEST
    @main enum StudioEntry {
        @MainActor static func main() {
            if CommandLine.arguments.dropFirst().first == "--mcp" {
                MCPServer.run()
            } else {
                PDFStudioApp.main()
            }
        }
    }

    struct PDFStudioApp: App {
        @NSApplicationDelegateAdaptor(Delegate.self) var delegate
        @StateObject var studio = Studio.shared
        var body: some Scene {
            Window("PDF Studio", id: "main") {
                Content(model: studio).frame(minWidth: 920, minHeight: 600)
                    .navigationTitle(studio.current?.name ?? "PDF Studio")
                    .toolbar {
                        if studio.current != nil && studio.busy.isEmpty && !studio.tools {
                            StudioToolbar(model: studio)
                        }
                    }
                    .background(WindowObserver(model: studio))
                    .environment(\.locale, studio.uiLocale)
            }.defaultSize(width: 1240, height: 800)
                .commands {
                    CommandGroup(replacing: .newItem) {
                        Button("导入文稿或图片…") { studio.open() }.keyboardShortcut(studio.key("导入"))
                        Button("导出…") { studio.export() }.keyboardShortcut(studio.key("导出")).disabled(
                            studio.files.isEmpty || !studio.busy.isEmpty)
                    }
                    CommandGroup(replacing: .help) {
                        Button("PDF Studio 使用指南") { studio.help("快速入门") }.keyboardShortcut(
                            "?", modifiers: .command)
                        Button("当前工具的帮助") { studio.help(studio.tools ? studio.startTool : "页面设计") }
                        ForEach(["快速入门", "Word 和 PPT", "键盘快捷键", "常见问题", "更新日志", "第三方许可"], id: \.self) { topic in
                            Button(topic) { studio.help(topic) }
                        }
                        Divider()
                        Button("打开示例文档") { studio.sample() }
                        Button("反馈问题…") { studio.visit("issues") }
                        Button("🌟 去 GitHub 点个 Star") { studio.visit("") }
                    }
                    CommandGroup(after: .undoRedo) {
                        Button("撤销工作区修改") { studio.travel(redo: false) }.keyboardShortcut(
                            "z", modifiers: [.command, .option]
                        )
                        .disabled(studio.past.isEmpty || studio.tools || !studio.busy.isEmpty)
                        Button("重做工作区修改") { studio.travel(redo: true) }.keyboardShortcut(
                            "z", modifiers: [.command, .option, .shift]
                        )
                        .disabled(studio.future.isEmpty || studio.tools || !studio.busy.isEmpty)
                    }
                    CommandMenu("智能体") {
                        AgentMenu(model: studio)
                    }
                    CommandMenu("预览") {
                        Button("复制本页图片") { studio.copyPageImage() }
                            .keyboardShortcut("c", modifiers: [.command, .shift])
                            .disabled(studio.files.isEmpty || studio.tools || !studio.busy.isEmpty)
                        Button("文稿工具箱") { studio.openTool() }.keyboardShortcut(
                            studio.key("工具箱"), modifiers: [.command, .shift])
                        Toggle("隐藏文稿栏", isOn: $studio.prefs.hiddenLeft)
                        Toggle("隐藏页面设计", isOn: $studio.prefs.hiddenRight)
                        Toggle("标尺", isOn: $studio.prefs.ruler)
                        Toggle("边距吸附", isOn: $studio.prefs.sticky)
                        Button("恢复面板布局") {
                            studio.prefs.hiddenLeft = false
                            studio.prefs.hiddenRight = false
                            studio.prefs.sidebar = 202
                            studio.prefs.inspector = 316
                        }
                        Divider()
                        Button("全文搜索") { studio.searching.toggle() }.keyboardShortcut(studio.key("搜索"))
                            .disabled(studio.files.isEmpty || studio.tools || !studio.busy.isEmpty)
                        Button("放大") { studio.zoom = min(6, studio.zoom * 1.2) }.keyboardShortcut("=")
                        Button("缩小") { studio.zoom = max(0.35, studio.zoom / 1.2) }.keyboardShortcut("-")
                        Button("适合整页") {
                            studio.fitWidth = false
                            studio.zoom = 1
                        }.keyboardShortcut("0")
                        Divider()
                        Button("上一页") { studio.go(studio.number - 1) }.keyboardShortcut(.upArrow)
                        Button("下一页") { studio.go(studio.number + 1) }.keyboardShortcut(.downArrow)
                    }
                }
            Settings {
                SettingsPanel(model: studio).environment(\.locale, studio.uiLocale).preferredColorScheme(
                    studio.prefs.scheme
                ).tint(studio.prefs.tint)
            }
        }
    }

#endif

struct Content: View {
    @ObservedObject var model: Studio
    @ObservedObject private var bridge = WindowBridge.shared
    @State private var dropping = false
    @State private var pendingEdit: (Source, String)?
    var body: some View {
        ZStack {
            if model.files.isEmpty {
                Welcome(model: model)
            } else {
                StudioLayout(model: model)
            }
            if dropping {
                RoundedRectangle(cornerRadius: 16).fill(Color.accentColor.opacity(0.12)).overlay(
                    RoundedRectangle(cornerRadius: 16).strokeBorder(
                        Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [7]))
                ).padding(10).allowsHitTesting(false)
            }
            if !model.busy.isEmpty {
                Color.black.opacity(0.16).ignoresSafeArea()
                HStack(spacing: 16) {
                    ProgressView().controlSize(.small)
                    Text(model.busy).lineLimit(2).frame(maxWidth: 320)
                    Button("停止") { model.task?.cancel() }.help("完成当前文件后停止")
                }.padding(24).background(.thickMaterial, in: RoundedRectangle(cornerRadius: 16)).shadow(radius: 14)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if bridge.enabled {
                HStack(spacing: 10) {
                    Image(systemName: "link").foregroundStyle(model.prefs.tint)
                    Text("MCP 窗口控制已开启").fontWeight(.medium)
                    Spacer()
                    Button("关闭控制") { bridge.stop() }
                }
                .font(.callout).padding(.horizontal, 16).padding(.vertical, 6)
                .background(model.prefs.tint.opacity(0.09))
            }
        }
        .tint(model.prefs.tint)
        .onChange(of: model.prefs.cacheMB) { _ in model.clearCache() }
        .onChange(of: model.prefs.economical) { _ in model.clearCache() }
        .preferredColorScheme(model.prefs.scheme)
        .sheet(
            isPresented: $model.tools,
            onDismiss: {
                // The old grid still references the original page indices until its sheet is gone.
                if let edit = pendingEdit {
                    model.apply(edit.0, named: edit.1)
                    pendingEdit = nil
                }
                if model.busy.isEmpty { model.finish() }
            }
        ) {
            if let file = model.current {
                Toolbox(
                    file: file, initialPage: model.number + 1, all: model.files,
                    importCopy: { model.pending.append($0) }, applyRevision: { pendingEdit = ($0, $1) },
                    design: model.recipe,
                    designs: Dictionary(
                        uniqueKeysWithValues: model.files.map { ($0.id, model.design.value($0.id)) }),
                    tool: Tool(rawValue: model.startTool) ?? .grid
                ).tint(model.prefs.tint)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let list = urls.filter {
                $0.isFileURL
                    && ($0.pathExtension.lowercased() == "pdf" || OfficeImport.accepts($0)
                        || UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true)
            }
            guard !list.isEmpty else { return false }
            model.load(list)
            return true
        } isTargeted: {
            dropping = $0
        }
        .alert(
            "PDF Studio",
            isPresented: Binding(
                get: { !model.notice.isEmpty },
                set: {
                    if !$0 {
                        model.notice = ""
                        if !model.pending.isEmpty { DispatchQueue.main.async { model.finish() } }
                    }
                })
        ) {
            if let url = model.result {
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Button("好", role: .cancel) {}
        } message: {
            Text(model.notice)
        }
    }
}

struct Welcome: View {
    @ObservedObject var model: Studio
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if model.prefs.startup == 1 {
                Button("导入文稿或图片…") { model.open() }.buttonStyle(.borderedProminent)
            } else {
                RadialGradient(
                    colors: [Color.accentColor.opacity(0.10), .clear], center: UnitPoint(x: 0.5, y: 0.34),
                    startRadius: 12, endRadius: 390)
                VStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 132, height: 132)
                    Text("PDF Studio").font(.system(size: 38, weight: .bold, design: .rounded))
                    Text("给讲义加一栏笔记，或整理整本扫描书。").font(.title3).foregroundStyle(.secondary)
                    VStack(spacing: 14) {
                        Button {
                            model.open()
                        } label: {
                            Label("导入文稿或图片", systemImage: "plus").frame(width: 165, height: 25)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large).help("选择 PDF、Word、PPT 或图片  ⌘O")
                        Text("可混合拖入 PDF、Word、PPT 和图片").foregroundStyle(.secondary)
                    }.frame(width: 442, height: 133).background(
                        .background.opacity(0.48), in: RoundedRectangle(cornerRadius: 18)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18).strokeBorder(
                            .secondary.opacity(0.38), style: StrokeStyle(lineWidth: 1.3, dash: [6, 5]))
                    ).padding(.top, 14)
                    Button("打开示例，试试页面扩展") {
                        if let url = Bundle.main.url(forResource: "山海手记", withExtension: "pdf") {
                            model.load([url])
                        }
                    }.buttonStyle(.link).help("使用内置三页 PDF 体验预览和导出")
                    HStack(spacing: 28) {
                        Label("无损调整", systemImage: "crop")
                        Label("合并与拆分", systemImage: "square.stack")
                        Label("本机批处理", systemImage: "lock")
                    }.foregroundStyle(.secondary).font(.callout).padding(.top, 14)
                    Button {
                        model.visit("")
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "star.fill").foregroundStyle(.yellow)
                            Text("去 GitHub 点个 Star")
                            Image(systemName: "arrow.up.right").font(.caption2)
                        }
                    }.buttonStyle(.link).font(.callout).help("打开 PDF Studio 项目主页")
                }
            }
        }
    }
}

struct Sidebar: View {
    @ObservedObject var model: Studio
    var body: some View {
        VStack(spacing: 0) {
            Picker("侧栏", selection: $model.thumbnailMode) {
                Text("文稿").tag(false)
                Text("页面").tag(true)
            }.labelsHidden().pickerStyle(.segmented).padding(12)
            if model.thumbnailMode, let file = model.current {
                ThumbRail(file: file, model: model).id(file.contentID)
                Button("整理页面…") { model.openTool(Tool.grid.rawValue) }.padding(12)
            } else {
                HStack {
                    Text("文稿列表").font(.caption.bold()).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.open()
                    } label: {
                        Image(systemName: "plus")
                    }.buttonStyle(.borderless).help("添加文稿")
                }.padding(.horizontal, 16).padding(.bottom, 8)
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(model.files) { file in
                            let active = model.selected == file.id
                            Button {
                                model.select(file)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: file.encrypted ? "lock.doc.fill" : "doc.text.fill").font(
                                        .title2
                                    )
                                    .foregroundColor(active ? model.prefs.tint : .secondary)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(
                                            model.mode == .merge && model.chapters
                                                ? (model.chapterNames[file.id] ?? file.name) : file.name
                                        ).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                                        Text(
                                            "\(file.pages.count) 页"
                                                + (OfficeImport.accepts(file.original)
                                                    ? " · " + file.original.pathExtension.uppercased() : "")
                                                + (file.encrypted ? " · 已加密" : "")
                                                + (file.warning ? " · 需核对" : "")
                                                + (file.folder != nil ? " · 工作副本" : "")
                                        ).font(.caption).opacity(0.78)
                                    }
                                    Spacer(minLength: 0)
                                }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundColor(.primary)
                                .background(
                                    active ? model.prefs.tint.opacity(0.14) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 9)
                                )
                                .contextMenu {
                                    Button("在访达中显示") {
                                        NSWorkspace.shared.activateFileViewerSelecting([file.original])
                                    }
                                    Button("设置合并书签名称…") {
                                        if let name = model.prompt("合并书签名称", "留空将恢复原始文件名。") {
                                            model.chapterNames[file.id] = name.isEmpty ? nil : name
                                        }
                                    }
                                    Button("从列表移除") { model.remove(file) }
                                }.help(file.original.path)
                        }
                    }.padding(.horizontal, 10)
                }
                Divider()
                HStack(spacing: 14) {
                    let index = model.files.firstIndex { $0.id == model.selected } ?? 0
                    Button {
                        if index > 0 { model.swapFiles(index, index - 1) }
                    } label: {
                        Image(systemName: "arrow.up")
                    }.disabled(index == 0).help("上移文稿，改变合并顺序")
                    Button {
                        if index + 1 < model.files.count { model.swapFiles(index, index + 1) }
                    } label: {
                        Image(systemName: "arrow.down")
                    }.disabled(index + 1 >= model.files.count).help("下移文稿，改变合并顺序")
                    Spacer()
                    Button {
                        if let f = model.current { model.remove(f) }
                    } label: {
                        Label("移除", systemImage: "minus.circle")
                    }.help("从列表移除选中文稿，保留磁盘原件")
                }.buttonStyle(.borderless).padding(14)
                Text("\(model.files.count) 份文稿   ·   共 \(model.count) 页").foregroundStyle(.secondary).font(
                    .callout
                )
                .padding(.bottom, 14)
            }
        }
    }
}
struct Workspace: View {
    @ObservedObject var model: Studio
    @State private var pageText = ""
    @FocusState private var editing: Bool
    var body: some View {
        VStack(spacing: 0) {
            FavoriteStrip(model: model)
            Divider()
            HStack(spacing: 7) {
                Picker("预览", selection: $model.viewMode) {
                    ForEach(ViewMode.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 192).help("原稿为本次调整前的工作页。按住空格临时查看。")
                Spacer()
                Button {
                    model.zoom = max(0.35, model.zoom / 1.2)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }.help("缩小预览  ⌘−")
                Button("\(Int((model.zoom*100).rounded()))%") { model.zoom = 1 }.monospacedDigit().frame(width: 42)
                    .help("回到适应比例")
                Button {
                    model.zoom = min(6, model.zoom * 1.2)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }.help("放大预览  ⌘+")
                Button(LocalizedStringKey(model.fitWidth ? "适合整页" : "适合宽度")) {
                    model.fitWidth.toggle()
                    model.zoom = 1
                }.help("在整页和适合窗口宽度之间切换")
            }.buttonStyle(.borderless).padding(.horizontal, 16).frame(height: 54)
            Divider()
            if let file = model.current {
                if model.searching { SearchPanel(model: model, file: file).id(file.contentID) }
                if model.viewMode == .compare {
                    HStack {
                        Text("工作页").font(.caption)
                        Picker("对比模式", selection: $model.sideBySide) {
                            Text("滑动").tag(false)
                            Text("并排").tag(true)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 110)
                        if !model.sideBySide { Slider(value: $model.comparePosition, in: 0...1) }
                        Spacer()
                        Text("成品").font(.caption)
                    }.padding(.horizontal, 15).padding(.vertical, 6)
                }
                HStack(spacing: 1) {
                    if model.viewMode == .compare && model.sideBySide {
                        Preview(model: model, source: file, reference: true)
                        Divider()
                    }
                    Preview(model: model, source: file)
                }.background(model.prefs.background)
                Divider()
                HStack(spacing: 10) {
                    Button {
                        model.go(model.number - 1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }.disabled(model.number == 0).help("上一页")
                    TextField(
                        "",
                        text: Binding(get: { editing ? pageText : "\(model.number+1)" }, set: { pageText = $0 })
                    ).frame(width: 46).multilineTextAlignment(.center).focused($editing)
                        .onChange(of: editing) { if $0 { pageText = "\(model.number+1)" } }
                        .onSubmit {
                            if let n = Int(pageText), n > 0 { model.go(n - 1) }
                            editing = false
                        }.help("输入页码并按回车跳转")
                    Text("/ \(file.pages.count)").monospacedDigit()
                    Button {
                        model.go(model.number + 1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }.disabled(model.number + 1 >= file.pages.count).help("下一页")
                    Spacer()
                    StatusSizes(model: model, file: file)
                }.font(.callout).buttonStyle(.borderless).padding(.horizontal, 18).frame(height: 45)
            }
        }
    }
}
