import SwiftUI
import UniformTypeIdentifiers

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = Studio.shared
        if !model.busy.isEmpty || model.tools { return .terminateCancel }
        return !model.hasRevisions || model.confirmDiscard("退出并放弃会话中的工作副本？") ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) {
        Studio.shared.trackingSession = false
        UserDefaults.standard.removeObject(forKey: SessionState.key)
        Studio.shared.releaseImports()
        RevisionFolder.cleanup()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func application(_ application: NSApplication, open urls: [URL]) { Studio.shared.load(urls) }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        Studio.shared.resumeSession()
    }
}
#if !VIEW_TEST
    @main struct PDFStudioApp: App {
        @NSApplicationDelegateAdaptor(Delegate.self) var delegate
        @StateObject var studio = Studio.shared
        var body: some Scene {
            Window("PDF Studio", id: "main") {
                Content(model: studio).frame(minWidth: 996, minHeight: 640)
            }.defaultSize(width: 1240, height: 800)
                .commands {
                    CommandGroup(replacing: .newItem) {
                        Button("导入 PDF 或图片…") { studio.open() }.keyboardShortcut("o")
                        Button("导出…") { studio.export() }.keyboardShortcut("e").disabled(
                            studio.files.isEmpty || !studio.busy.isEmpty)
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
                    CommandMenu("预览") {
                        Button("全文搜索") { studio.searching.toggle() }.keyboardShortcut("f")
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
        }
    }

#endif

struct Content: View {
    @ObservedObject var model: Studio
    @State private var dropping = false
    @State private var pendingEdit: (Source, String)?
    var body: some View {
        ZStack {
            if model.files.isEmpty {
                Welcome(model: model)
            } else {
                HStack(spacing: 0) {
                    Sidebar(model: model).frame(width: 190).background(.regularMaterial)
                    Divider()
                    Workspace(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    Inspector(model: model).frame(width: 310).background(Color(nsColor: .windowBackgroundColor))
                }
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
        .tint(Color.sea)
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
                    design: model.recipe, tool: Tool(rawValue: model.startTool) ?? .grid
                ).tint(Color.sea)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let list = urls.filter {
                $0.isFileURL
                    && ($0.pathExtension.lowercased() == "pdf"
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
                        Label("导入 PDF 或图片", systemImage: "plus").frame(width: 165, height: 25)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large).help("选择 PDF 和图片文件  ⌘O")
                    Text("也可拖入多份 PDF 或图片，混合合并").foregroundStyle(.secondary)
                }.frame(width: 442, height: 133).background(
                    .background.opacity(0.48), in: RoundedRectangle(cornerRadius: 18)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18).strokeBorder(
                        .secondary.opacity(0.38), style: StrokeStyle(lineWidth: 1.3, dash: [6, 5]))
                ).padding(.top, 14)
                Button("打开示例，试试页面扩展") {
                    if let url = Bundle.main.url(forResource: "山海手记", withExtension: "pdf") { model.load([url]) }
                }.buttonStyle(.link).help("使用内置三页 PDF 体验预览和导出")
                HStack(spacing: 28) {
                    Label("无损调整", systemImage: "crop")
                    Label("合并与拆分", systemImage: "square.stack")
                    Label("本机批处理", systemImage: "lock")
                }.foregroundStyle(.secondary).font(.callout).padding(.top, 32)
            }
        }
    }
}

struct Sidebar: View {
    @ObservedObject var model: Studio
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("文稿").font(.title3.bold())
                Spacer()
                Button {
                    model.open()
                } label: {
                    Label("导入", systemImage: "plus")
                }.help("添加 PDF 或图片  ⌘O")
            }.padding(16)
            Button {
                model.startTool = ""
                model.tools = true
            } label: {
                Label("文稿工具箱…", systemImage: "wrench.and.screwdriver").frame(maxWidth: .infinity).padding(
                    .vertical, 4)
            }
            .keyboardShortcut("t", modifiers: [.command, .shift]).help("整理页面、编辑书签、转换图片、识别文字及更多工具").padding(
                .horizontal, 12
            ).padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 4) {
                ForEach([Tool.grid, .markup, .scanLab, .compress, .flow], id: \.self) { entry in
                    Button {
                        model.startTool = entry.rawValue
                        model.tools = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: entry.icon).foregroundStyle(Color.sea).frame(width: 19)
                            Text(entry.rawValue)
                            Spacer()
                        }.padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 16)
            Divider().padding(.vertical, 12)
            HStack {
                Button {
                    model.travel(redo: false)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(model.past.isEmpty).help("撤销 " + (model.past.last?.name ?? ""))
                Button {
                    model.travel(redo: true)
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(model.future.isEmpty).help("重做 " + (model.future.last?.name ?? ""))
                Spacer()
                Button {
                    model.searching.toggle()
                } label: {
                    Label("搜索", systemImage: "magnifyingglass")
                }.help("全文搜索 ⌘F")
            }.buttonStyle(.borderless).padding(.horizontal, 18).padding(.bottom, 12)
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(model.files) { file in
                        let active = model.selected == file.id
                        Button {
                            model.select(file)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: file.encrypted ? "lock.doc.fill" : "doc.text.fill").font(.title2)
                                    .foregroundColor(active ? .white : .accentColor)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(
                                        model.mode == .merge && model.chapters
                                            ? (model.chapterNames[file.id] ?? file.name) : file.name
                                    ).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                                    Text(
                                        "\(file.pages.count) 页" + (file.encrypted ? " · 已加密" : "")
                                            + (file.warning ? " · 需核对" : "")
                                            + (file.folder != nil ? " · 工作副本" : "")
                                    ).font(.caption).opacity(0.78)
                                }
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundColor(active ? .white : .primary)
                            .background(
                                active ? Color.sea : Color.clear, in: RoundedRectangle(cornerRadius: 9)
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
            Text("\(model.files.count) 份文稿   ·   共 \(model.count) 页").foregroundStyle(.secondary).font(.callout)
                .padding(.bottom, 14)
        }
    }
}
struct Workspace: View {
    @ObservedObject var model: Studio
    @State private var pageText = ""
    @FocusState private var editing: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("预览", selection: $model.viewMode) {
                    ForEach(ViewMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 174).help("编辑显示范围标记，成品展示导出尺寸，原稿显示初始页面")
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
                Button(model.fitWidth ? "适合整页" : "适合宽度") {
                    model.fitWidth.toggle()
                    model.zoom = 1
                }.help("在整页和适合窗口宽度之间切换")
            }.buttonStyle(.borderless).padding(.horizontal, 16).frame(height: 54)
            Divider()
            if let file = model.current {
                if model.searching { SearchPanel(model: model, file: file).id(file.url) }
                Preview(model: model, source: file).background(Color(nsColor: .underPageBackgroundColor))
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
                    if let spec = model.spec, let rule = model.rule, rule.validate(spec, model.number + 1) == nil {
                        let m = rule.margins(spec, model.number + 1)
                        Text(
                            "\(decimal(spec.width+m.left+m.right,1)) × \(decimal(spec.height+m.top+m.bottom,1)) mm"
                        ).monospacedDigit().foregroundStyle(.secondary)
                    } else if model.viewMode == .guides {
                        HStack(spacing: 5) {
                            Circle().fill(.blue).frame(width: 8)
                            Text("扩展")
                            Circle().fill(.red).frame(width: 8).padding(.leading, 7)
                            Text("裁切")
                        }.help("颜色与虚线仅用于预览，不会导出")
                    } else {
                        Text(model.viewMode == .final ? "成品尺寸预览" : "原始页面")
                    }
                }.font(.callout).buttonStyle(.borderless).padding(.horizontal, 18).frame(height: 45)
            }
        }
    }
}
