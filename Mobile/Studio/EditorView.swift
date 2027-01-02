import SwiftUI

private enum EditorOverlay: Int, Identifiable {
    case design, pages, selection, search
    var id: Int { rawValue }
}

struct EditorView: View {
    @ObservedObject var studio: MobileStudio
    @Environment(\.colorScheme) private var scheme
    @State private var overlay: EditorOverlay?
    @State private var pendingExport: [Int]?
    @State private var original = false
    @State private var inspector = true
    @State private var rail = true
    @State private var jump = false
    @State private var reading = false
    @State private var zoom = 100
    @State private var resetZoom = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var destination = ""
    @State private var deleting = false

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 790 && proxy.size.height >= 520
            let showRail = wide && rail
            let showInspector = wide && inspector
            let railWidth: CGFloat = proxy.size.width > 950 ? 134 : 106
            let inspectorWidth: CGFloat = proxy.size.width > 950 ? 306 : 272
            let canvasWidth = proxy.size.width - (showRail ? railWidth : 0) - (showInspector ? inspectorWidth : 0)
            VStack(spacing: 0) {
                header(wide: wide)
                Divider()
                HStack(spacing: 0) {
                    if showRail {
                        thumbnails.frame(width: railWidth)
                        Divider()
                    }
                    VStack(spacing: 0) {
                        canvas(wide: wide)
                        Divider()
                        if wide { desktopTools(small: canvasWidth < 470) } else { mobileTools }
                    }
                    if showInspector {
                        Divider()
                        EditorInspector(studio: studio, compact: false) { inspector = false }
                            .frame(width: inspectorWidth)
                    }
                }
            }
            .background(Color(uiColor: .systemBackground))
        }
        .disabled(!studio.busy.isEmpty)
        .fullScreenCover(isPresented: $reading) { ReadingView(studio: studio) }
        .sheet(item: $overlay, onDismiss: exportAfterDismissal) { selected in
            if selected == .design {
                EditorInspector(studio: studio, compact: true) { overlay = nil }
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            } else {
                EditorPageList(studio: studio, selecting: selected == .selection, searching: selected == .search) {
                    indices in
                    pendingExport = indices
                    overlay = nil
                }
            }
        }
        .alert("跳转到页面", isPresented: $jump) {
            TextField("1 – \(studio.pages.count)", text: $destination).keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("跳转") {
                if let value = Int(destination), value >= 1, value <= studio.pages.count {
                    studio.index = value - 1
                }
            }
            .disabled(!(Int(destination).map { $0 > 0 && $0 <= studio.pages.count } ?? false))
        }
        .confirmationDialog("删除第 \(studio.index + 1) 页？", isPresented: $deleting, titleVisibility: .visible) {
            Button("删除页面", role: .destructive) { studio.remove(studio.index) }
            Button("取消", role: .cancel) {}
        }
        .onChange(of: studio.current?.id) { _ in zoom = 100 }
        .onChange(of: studio.recipe) { _ in original = false }
        .onChange(of: studio.error) { if $0 != nil { overlay = nil } }
    }

    private func exportAfterDismissal() {
        guard let indices = pendingExport else { return }
        pendingExport = nil
        studio.export(indices)
    }

    private func icon(_ title: String, _ system: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system).font(.system(size: 17, weight: .medium))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(title).help(title)
    }

    private func header(wide: Bool) -> some View {
        HStack(spacing: 0) {
            icon("返回资料库", "chevron.left") { studio.home() }
            if wide {
                icon(rail ? "收起缩略图" : "显示缩略图", "sidebar.left") { rail.toggle() }
            }
            Text(studio.projectTitle)
                .font(.headline).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            icon("撤销", "arrow.uturn.backward") { studio.undo() }
                .disabled(!studio.canUndo).keyboardShortcut("z", modifiers: .command)
            icon("重做", "arrow.uturn.forward") { studio.redo() }
                .disabled(!studio.canRedo).keyboardShortcut("z", modifiers: [.command, .shift])
            if wide {
                icon(inspector ? "收起设计面板" : "显示设计面板", "sidebar.right") { inspector.toggle() }
            }
            Menu {
                Button {
                    studio.export(saveToFiles: true)
                } label: {
                    Label("保存到文件", systemImage: "folder")
                }
                .keyboardShortcut("s")
                Button {
                    studio.export()
                } label: {
                    Label("全部导出 · \(studio.pages.count) 页", systemImage: "doc.on.doc")
                }
                if studio.pages.count > 1 {
                    Button {
                        studio.export([studio.index])
                    } label: {
                        Label("只导出当前页", systemImage: "doc")
                    }
                    Button {
                        overlay = .selection
                    } label: {
                        Label("选择页面导出…", systemImage: "checkmark.circle")
                    }
                }
                Divider()
                Button {
                    studio.panel = .delivery
                } label: {
                    Label("拆分、图片与加密", systemImage: "lock.doc")
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up")
                    if wide { Text("导出").fontWeight(.medium) }
                }
                .frame(minWidth: 44, minHeight: 44)
                .padding(.horizontal, wide ? 9 : 0)
                .foregroundStyle(.white)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 11))
            }
            .accessibilityLabel("导出 PDF").padding(.leading, 5).padding(.trailing, 12)
        }
        .padding(.leading, 4).padding(.vertical, 6)
    }

    private var thumbnails: some View {
        VStack(spacing: 0) {
            Button {
                overlay = .pages
            } label: {
                Label("整理", systemImage: "square.grid.2x2")
                    .font(.subheadline.weight(.medium)).frame(height: 48)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(IndexedPages(studio.pages), id: \.element.id) { i, page in
                            Button {
                                studio.index = i
                            } label: {
                                VStack(spacing: 6) {
                                    EditorPreview(page: page, index: i, recipe: studio.recipe)
                                        .frame(height: 104)
                                    Text("\(i + 1)").font(.caption.monospacedDigit().weight(.medium))
                                        .foregroundStyle(i == studio.index ? Color.accentColor : .secondary)
                                }
                                .padding(9)
                                .background(
                                    i == studio.index ? Color.accentColor.opacity(0.1) : .clear,
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(i == studio.index ? Color.accentColor : .clear, lineWidth: 1.5))
                            }
                            .accessibilityLabel("第 \(i + 1) 页")
                            .accessibilityAddTraits(i == studio.index ? .isSelected : [])
                            .id(page.id)
                        }
                    }
                    .padding(10)
                }
                .onAppear { if let id = studio.current?.id { proxy.scrollTo(id, anchor: .center) } }
                .onChange(of: studio.current?.id) { id in
                    if let id {
                        withAnimation(reduceMotion || studio.pages.count >= 512 ? nil : .easeOut(duration: 0.18)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }
            Divider()
            icon("添加文稿或图片", "plus") { studio.addFiles() }
        }
    }

    @ViewBuilder
    private func canvas(wide: Bool) -> some View {
        VStack(spacing: 0) {
            if let page = studio.current {
                let displayed = original ? unmarked(page) : page
                let design = original ? Recipe() : studio.recipe
                EditorPreview(
                    page: displayed, index: studio.index, recipe: design,
                    pixels: zoom >= 150 ? 3000 : wide ? 2200 : 1660, zoomable: true, swipe: advance,
                    resetZoom: resetZoom, zoomChanged: { zoom = $0 }
                )
                .id(page.id)
                if let size = try? MobileEngine.size(displayed, recipe: design, index: studio.index) {
                    HStack(spacing: 5) {
                        Text(original ? "原稿" : "成品").fontWeight(.medium)
                        Text("\(decimal(size.width * 25.4 / 72, 1)) × \(decimal(size.height * 25.4 / 72, 1)) mm")
                            .monospacedDigit()
                    }
                    .foregroundStyle(original ? Color.accentColor : .secondary).font(.caption)
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6)
                }
            }
            pageNavigation
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(scheme == .dark ? Color(white: 0.09) : Color(red: 0.93, green: 0.945, blue: 0.967))
    }

    private func unmarked(_ page: MobilePage) -> MobilePage {
        var p = page
        p.ink = nil
        return p
    }

    private func advance(_ delta: Int) {
        let index = studio.index + delta
        if studio.pages.indices.contains(index) { studio.index = index }
    }

    private var pageNavigation: some View {
        HStack(spacing: 0) {
            Button {
                reading = true
            } label: {
                Label("阅读", systemImage: "book")
                    .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityLabel("专注阅读")
            .accessibilityHint("以单页、双页或连续滚动查看成品")
            .keyboardShortcut("r")
            HStack(spacing: 0) {
                icon("上一页", "chevron.left") { advance(-1) }.disabled(studio.index == 0)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button {
                    destination = ""
                    jump = true
                } label: {
                    Text("\(studio.index + 1) / \(studio.pages.count)")
                        .font(.subheadline.monospacedDigit().weight(.medium))
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .foregroundStyle(.primary).frame(minWidth: 54, minHeight: 44)
                }
                .accessibilityLabel("跳转到页面，共 \(studio.pages.count) 页")
                .accessibilityValue("当前第 \(studio.index + 1) 页")
                .accessibilityIdentifier("editorPosition")
                .keyboardShortcut("g")
                icon("下一页", "chevron.right") { advance(1) }.disabled(studio.index + 1 >= studio.pages.count)
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
            .background(.regularMaterial, in: Capsule())
            .layoutPriority(1)
            Group {
                if zoom > 100 {
                    Button {
                        resetZoom += 1
                    } label: {
                        Text("\(zoom)%").font(.caption.monospacedDigit().weight(.semibold))
                            .lineLimit(1).minimumScaleFactor(0.7).frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("还原缩放")
                    .keyboardShortcut("0")
                } else {
                    icon("搜索文稿", "magnifyingglass") { overlay = .search }
                        .keyboardShortcut("f")
                }
            }
            .frame(minWidth: 44, maxWidth: .infinity)
        }
        .padding(.vertical, 6)
    }

    private func toolLabel(_ label: String, _ symbol: String, small: Bool) -> some View {
        let layout = small ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium))
            Text(label).font(small ? .caption : .subheadline).lineLimit(1).minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
    }

    private func editMenu(small: Bool) -> some View {
        Menu {
            Button {
                studio.addFiles()
            } label: {
                Label("添加文稿或图片", systemImage: "plus")
            }
            Button {
                studio.panel = .notebook
            } label: {
                Label("插入笔记纸", systemImage: "doc.badge.plus")
            }
            Button {
                overlay = .search
            } label: {
                Label("搜索文稿", systemImage: "magnifyingglass")
            }
            Button {
                studio.panel = .bookmarks
            } label: {
                Label("书签目录", systemImage: "bookmark")
            }
            Button {
                studio.panel = .redact
            } label: {
                Label("隐私涂销", systemImage: "eraser")
            }
            Button {
                studio.recognize()
            } label: {
                Label("识别本页文字", systemImage: "text.viewfinder")
            }
            Button {
                studio.copyPage()
            } label: {
                Label("复制本页图片", systemImage: "photo.on.rectangle")
            }
            Divider()
            Button {
                studio.rotate(studio.index)
            } label: {
                Label("顺时针旋转 90°", systemImage: "rotate.right")
            }
            .disabled(studio.current?.ink != nil)
            Button {
                studio.duplicate(studio.index)
            } label: {
                Label("复制当前页", systemImage: "doc.on.doc")
            }
            Button(role: .destructive) {
                deleting = true
            } label: {
                Label("删除当前页", systemImage: "trash")
            }
            .disabled(studio.pages.count <= 1)
        } label: {
            toolLabel("更多", "ellipsis.circle", small: small)
        }
    }

    private func comparison(small: Bool) -> some View {
        Button {
            original.toggle()
        } label: {
            toolLabel(
                original ? "看成品" : "看原稿", original ? "doc.richtext.fill" : "rectangle.split.2x1", small: small
            )
            .foregroundStyle(original ? Color.accentColor : Color.primary)
        }
        .accessibilityHint("切换显示原稿与调整后的效果")
    }

    private var mobileTools: some View {
        HStack(spacing: 0) {
            Button {
                overlay = .pages
            } label: {
                toolLabel("整理", "square.grid.2x2", small: true)
            }
            Button {
                overlay = .design
            } label: {
                toolLabel("设计", "slider.horizontal.3", small: true)
            }
            Button {
                original = false
                studio.draw()
            } label: {
                toolLabel("手写", "pencil.tip", small: true)
            }
            Button {
                studio.panel = .tools
            } label: {
                toolLabel("工具", "wrench.and.screwdriver", small: true)
            }
            comparison(small: true)
            editMenu(small: true)
        }
        .tint(.primary).padding(.vertical, 5)
    }

    private func desktopTools(small: Bool) -> some View {
        HStack(spacing: 0) {
            Button {
                overlay = .pages
            } label: {
                toolLabel("页面", "square.grid.2x2", small: small)
            }
            Button {
                original = false
                studio.draw()
            } label: {
                toolLabel("手写", "pencil.tip", small: small)
            }
            Button {
                studio.panel = .tools
            } label: {
                toolLabel("工具", "wrench.and.screwdriver", small: small)
            }
            comparison(small: small)
            editMenu(small: small)
        }
        .tint(.primary).padding(.vertical, 3)
    }
}
