import SwiftUI

struct StudioLayout: View {
    @ObservedObject var model: Studio
    @Environment(\.accessibilityReduceMotion) var reduced
    @State var dragWidth: Double?
    func divider(_ right: Bool, limit: Double) -> some View {
        Rectangle().fill(Color.clear).frame(width: 7).overlay(Divider()).contentShape(Rectangle())
            .onHover { over in if over { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { v in
                    if dragWidth == nil { dragWidth = right ? model.prefs.inspector : model.prefs.sidebar }
                    let x = (dragWidth ?? 0) + v.translation.width * (right ? -1 : 1)
                    if right {
                        model.prefs.inspector = max(294, min(limit, x))
                    } else {
                        model.prefs.sidebar = max(166, min(limit, x))
                    }
                }.onEnded { _ in dragWidth = nil })
    }
    var body: some View {
        GeometryReader { geo in
            let p = model.prefs
            let maxRight = min(440, geo.size.width - (p.hiddenLeft ? 402 : 576))
            let maxLeft = min(348, geo.size.width - (p.hiddenRight ? 402 : min(maxRight, p.inspector) + 416))
            HStack(spacing: 0) {
                if !p.hiddenLeft {
                    Sidebar(model: model).frame(width: max(166, min(p.sidebar, maxLeft))).background(
                        .regularMaterial)
                    divider(false, limit: maxLeft)
                }
                Workspace(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
                if !p.hiddenRight {
                    divider(true, limit: maxRight)
                    Inspector(model: model).frame(width: min(p.inspector, maxRight)).background(
                        Color(nsColor: .windowBackgroundColor))
                }
            }.animation(
                reduced || !p.motion ? nil : .easeOut(duration: 0.16), value: [p.hiddenLeft, p.hiddenRight])
        }
    }
}
struct StudioToolbar: ToolbarContent {
    @ObservedObject var model: Studio
    @ToolbarContentBuilder var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                model.prefs.hiddenLeft.toggle()
            } label: {
                Image(systemName: "sidebar.left")
            }.help("显示或隐藏文稿栏")
            Button {
                model.open()
            } label: {
                Label("导入", systemImage: "plus")
            }.help("选择 PDF、Word、PPT 或图片  ⌘O")
        }
        ToolbarItemGroup {
            Button {
                model.travel(redo: false)
            } label: {
                Label("撤销", systemImage: "arrow.uturn.backward")
            }.disabled(model.past.isEmpty).help("撤销 " + (model.past.last?.name ?? ""))
            Button {
                model.travel(redo: true)
            } label: {
                Label("重做", systemImage: "arrow.uturn.forward")
            }.disabled(model.future.isEmpty).help("重做 " + (model.future.last?.name ?? ""))
            Button {
                model.viewMode = model.viewMode == .compare ? .guides : .compare
            } label: {
                Label("对比", systemImage: "rectangle.split.2x1")
            }.help("对比工作页与成品")
            Button {
                model.searching.toggle()
            } label: {
                Label("搜索", systemImage: "magnifyingglass")
            }
            Button {
                model.openTool()
            } label: {
                Label("工具箱", systemImage: "wrench.and.screwdriver")
            }.help("文稿工具箱")
            Button {
                model.export()
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
            }.help("保存新副本")
            Button {
                model.prefs.hiddenRight.toggle()
            } label: {
                Image(systemName: "sidebar.right")
            }.help("显示或隐藏页面设计")
        }
    }
}
struct ThumbRail: View {
    let file: Source
    @ObservedObject var model: Studio
    @State var store: ThumbnailStore?
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if let store {
                        ForEach(file.pages.indices, id: \.self) { i in
                            Button {
                                model.go(i)
                            } label: {
                                VStack {
                                    TileImage(store: store, tile: Tile(i), page: file.pages[i], size: 112)
                                    Text("第 \(i+1) 页").font(.caption)
                                }.padding(7).frame(maxWidth: .infinity).contentShape(Rectangle())
                                    .background(
                                        model.number == i ? model.prefs.tint.opacity(0.14) : .clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                            }.buttonStyle(.plain).id(i)
                        }
                    }
                }.padding(9)
            }.onChange(of: model.page) { proxy.scrollTo($0, anchor: .center) }
                .task(id: model.cacheEpoch) {
                    store = ThumbnailStore(file, megabytes: model.prefs.economical ? 12 : model.prefs.cacheMB / 4)
                    await Task.yield()
                    proxy.scrollTo(model.number, anchor: .center)
                }
        }
    }
}
struct FavoriteStrip: View {
    @ObservedObject var model: Studio
    var body: some View {
        HStack(spacing: 10) {
            Button {
                model.openTool()
            } label: {
                Label("文稿工具箱", systemImage: "square.grid.2x2")
            }.controlSize(.small)
            Divider().frame(height: 14)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(model.prefs.favorites, id: \.self) { name in
                        if let tool = Tool(rawValue: name) {
                            Button {
                                model.openTool(name)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: tool.icon)
                                    if model.prefs.labels { Text(tool.rawValue).font(.callout) }
                                }
                            }.buttonStyle(.plain).help(name + " · " + tool.hint)
                        }
                    }
                }
            }
            Menu {
                ForEach(Tool.allCases, id: \.self) { t in
                    Button {
                        model.toggleFavorite(t.rawValue)
                    } label: {
                        if model.prefs.favorites.contains(t.rawValue) {
                            Label(t.rawValue, systemImage: "checkmark")
                        } else {
                            Text(t.rawValue)
                        }
                    }
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
            }.fixedSize().menuStyle(.borderlessButton).help("自定义快捷工具")
        }.padding(.horizontal, 13).frame(height: 35)
    }
}
struct StatusSizes: View {
    @ObservedObject var model: Studio
    let file: Source
    @State var detail = false
    func formatted(_ p: PageSpec) -> String { model.prefs.format(p.width, p.height) }
    var body: some View {
        let i = model.number
        let p = file.pages[i]
        let source = file.provenance(i)
        let original = source.spec.map(formatted) ?? source.label
        let rule = model.rule
        let m = rule?.margins(p, i + 1) ?? Margins()
        let error = rule?.validate(p, i + 1)
        let valid = rule != nil && error == nil
        let w = p.width + m.left + m.right
        let h = p.height + m.top + m.bottom
        let result = valid ? model.prefs.format(w, h) : "参数无效"
        let delta = source.spec.map { model.prefs.format(w - $0.width, h - $0.height) } ?? "—"
        let target = PageSpec(x: 0, y: 0, w: w / p.mm, h: h / p.mm, rotation: 0, unit: p.unit)
        Button {
            detail.toggle()
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    (Text("原始") + Text(" " + original)).foregroundStyle(.secondary)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    (Text("成品") + Text(" " + result)).fontWeight(.medium)
                    if valid { (Text("变化") + Text(" " + delta)).foregroundStyle(.secondary) }
                }.fixedSize()
                VStack(alignment: .trailing, spacing: 3) {
                    (Text("原始") + Text(" " + original)).foregroundStyle(.secondary)
                    (Text("成品") + Text(" " + result)).fontWeight(.medium)
                }.font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.75)
            }.monospacedDigit().contentShape(Rectangle())
        }.buttonStyle(.plain).help("查看纸张、页面来源和变化，或修改成品尺寸").popover(isPresented: $detail) {
            VStack(alignment: .leading, spacing: 10) {
                Text(source.label + (file.mixedSizes ? " · 混合尺寸" : "")).font(.headline)
                if let s = source.spec { Text("导入原页  " + s.paperName + "  " + formatted(s)) }
                Text("工作副本  " + p.paperName + "  " + formatted(p))
                if valid {
                    Text("预计导出  " + target.paperName + "  " + result + (w > h ? "  横向" : "  纵向")).bold()
                    Text("较原页变化  " + delta)
                    if rule?.matches(i + 1) == false { Text("当前页不在处理范围内").foregroundStyle(.orange) }
                    Button("修改目标尺寸…") {
                        if model.recipe.paper == nil {
                            model.recipe.paper = Paper(width: decimal(w, 6), height: decimal(h, 6))
                        }
                        model.prefs.hiddenRight = false
                        model.showPaper = false
                        detail = false
                    }
                } else {
                    Text(error ?? "请核对边距输入").foregroundStyle(.red)
                }
            }.padding(18)
        }
    }
}
struct WindowObserver: NSViewRepresentable {
    @ObservedObject var model: Studio
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let w = nsView.window else { return }
            model.mainWindow = w
            let name = model.prefs.rememberWindow ? "Studio16.main" : ""
            if w.frameAutosaveName != name {
                w.setFrameAutosaveName(name)
                if !name.isEmpty { w.setFrameUsingName(name) }
            }
            w.toolbar?.displayMode = model.prefs.labels ? .iconAndLabel : .iconOnly
        }
    }
}
