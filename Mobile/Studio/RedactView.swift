import PDFKit
import SwiftUI

struct RedactView: View {
    @ObservedObject var studio: MobileStudio
    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var marks = RedactEngine.Marks()
    @State private var preview: (index: Int, image: CGImage)?
    @State private var zoom = false
    @State private var panning = false
    @State private var confirm = false
    @State private var problem: String?
    @State private var result: RedactCopy?
    @State private var task: Task<Void, Never>?
    @State private var completed = 0

    init(studio: MobileStudio) {
        self.studio = studio
        _index = State(initialValue: studio.index)
    }

    private var count: Int { marks.values.reduce(0) { $0 + $1.count } }

    var body: some View {
        NavigationStack {
            Group {
                if let result {
                    review(result)
                } else if let task {
                    VStack(spacing: 18) {
                        ProgressView("正在重绘并检查 \(completed) / \(studio.pages.count) 页",
                                     value: Double(completed), total: Double(studio.pages.count))
                        Button("取消生成", role: .cancel) { task.cancel() }
                    }.padding()
                } else {
                    editor
                }
            }
            .navigationTitle(result == nil ? "安全涂销" : "检查涂销副本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil ? "关闭" : "返回调整") {
                        if result == nil { dismiss() } else { result = nil }
                    }.disabled(task != nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if result != nil {
                        Button("完成") { dismiss() }
                    } else {
                        Button("生成副本") { confirm = true }
                            .disabled(count == 0 || task != nil)
                            .accessibilityIdentifier("redactGenerate")
                    }
                }
            }
            .alert("永久涂销 \(count) 处？", isPresented: $confirm) {
                Button("取消", role: .cancel) {}
                Button("涂销并生成副本", role: .destructive, action: generate)
            } message: {
                Text("副本中的黑块无法移除。全部 \(studio.pages.count) 页将转为图片，失去可选文字、链接和可编辑批注，文件可能变大。原稿仍含敏感信息，分享前请逐页核对副本。")
            }
            .alert("无法处理文稿", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("好") { problem = nil }
            } message: { Text(problem ?? "") }
        }
        .disabled(!studio.busy.isEmpty)
        .overlay { if !studio.busy.isEmpty { ProgressView(studio.busy).padding().background(.regularMaterial, in: Capsule()) } }
        .interactiveDismissDisabled(task != nil || !studio.busy.isEmpty)
    }

    private var editor: some View {
        VStack(spacing: 8) {
            Text(panning ? "拖动查看页面，切回框选后可添加黑块。" : "拖动框选敏感内容，边缘请多留一点。只在副本中永久涂黑。")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            ZStack {
                Color(uiColor: .secondarySystemBackground)
                if let preview, preview.index == index {
                    RedactCanvas(image: preview.image, marks: Binding(get: { marks[preview.index] ?? [] }, set: { marks[preview.index] = $0 }),
                                 zoom: zoom, panning: panning)
                        .id(index)
                } else {
                    ProgressView()
                }
            }.task(id: index) { await render(index) }
            HStack {
                Button { index -= 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(index == 0).accessibilityLabel("上一页").accessibilityIdentifier("redactPrevious")
                Menu {
                    ForEach(studio.pages.indices, id: \.self) { i in
                        Button("第 \(i + 1) 页 · \(marks[i]?.count ?? 0) 处") { index = i }
                    }
                } label: { Text("\(index + 1) / \(studio.pages.count)").monospacedDigit() }
                Button { index += 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(index + 1 >= studio.pages.count).accessibilityLabel("下一页").accessibilityIdentifier("redactNext")
                Spacer()
                Button {
                    zoom.toggle()
                    panning = zoom
                } label: {
                    Image(systemName: zoom ? "minus.magnifyingglass" : "plus.magnifyingglass")
                }.accessibilityLabel(zoom ? "还原大小" : "放大页面")
                Button(panning ? "切回框选" : "平移") { panning.toggle() }.disabled(!zoom)
            }.buttonStyle(.bordered).padding(.horizontal)
            HStack {
                Text("本页 \(marks[index]?.count ?? 0) 处 · 共 \(count) 处").font(.footnote)
                Spacer()
                Button("撤销") { _ = marks[index]?.popLast() }.accessibilityIdentifier("redactUndo")
                Button("清空本页", role: .destructive) { marks[index] = nil }
            }.disabled(marks[index]?.isEmpty ?? true).padding(.horizontal).padding(.bottom, 8)
        }
    }

    private func review(_ output: RedactCopy) -> some View {
        VStack(spacing: 12) {
            RedactPreview(url: output.file)
            Text("已检查全部 \(studio.pages.count) 页的图片结构。请放大核对 \(count) 处黑块及周边内容。原稿未修改，关闭前请保存副本。")
                .font(.footnote).padding(.horizontal)
            HStack {
                ShareLink(item: output.file) {
                    Label("存储或分享", systemImage: "square.and.arrow.up")
                }.buttonStyle(.bordered).accessibilityIdentifier("redactShare")
                Button("继续编辑副本") {
                    guard studio.busy.isEmpty else { return }
                    Task {
                        do { try await studio.adoptCopy(output.file) }
                        catch { problem = "未能保存，副本仍可分享。"+error.localizedDescription }
                    }
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("redactContinue")
            }.padding(.bottom)
        }
    }

    private func render(_ i: Int) async {
        guard studio.pages.indices.contains(i) else { return }
        preview = nil
        let page = studio.pages[i], recipe = studio.recipe
        let work = Task.detached(priority: .userInitiated) {
            let size = try MobileEngine.size(page, recipe: recipe, index: i)
            return try RedactEngine.raster(page, recipe: recipe, index: i, size: size, marks: [], maxPixel: 2400)
        }
        do {
            let image = try await withTaskCancellationHandler(operation: { try await work.value },
                                                              onCancel: { work.cancel() })
            try Task.checkCancellation()
            preview = (i, image)
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func generate() {
        guard task == nil else { return }
        let pages = studio.pages, recipe = studio.recipe, selected = marks
        completed = 0
        preview = nil
        task = Task {
            defer { task = nil }
            let work = Task.detached(priority: .userInitiated) {
                let output = try RedactCopy()
                let marker = try PendingFiles.start(output.folder)
                defer { PendingFiles.finish(marker) }
                try RedactEngine.export(pages, recipe: recipe, marks: selected, to: output.file) { n in
                    Task { @MainActor in completed = n }
                }
                return output
            }
            do {
                let output = try await withTaskCancellationHandler(operation: { try await work.value },
                                                                   onCancel: { work.cancel() })
                try Task.checkCancellation()
                result = output
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}

private struct RedactCanvas: View {
    let image: CGImage
    @Binding var marks: [CGRect]
    let zoom: Bool
    let panning: Bool
    @GestureState private var draft: CGRect?

    var body: some View {
        GeometryReader { proxy in
            let ratio = min(proxy.size.width / CGFloat(image.width), proxy.size.height / CGFloat(image.height))
            let scale = ratio * (zoom ? 3 : 1)
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    Image(decorative: image, scale: 1).resizable()
                    ForEach(marks.indices, id: \.self) { i in block(marks[i], size) }
                    if let draft { block(draft, size).opacity(0.65) }
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2)
                    .updating($draft) { value, state, _ in
                        state = RedactEngine.selection(from: value.startLocation, to: value.location, in: size)
                    }
                    .onEnded { value in
                        if let rect = RedactEngine.selection(from: value.startLocation, to: value.location, in: size) {
                            marks.append(rect)
                        }
                    }, including: panning ? .none : .all)
                .accessibilityElement(children: .ignore).accessibilityLabel("涂销区域")
                .accessibilityIdentifier("redactCanvas")
                .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
            }
            .scrollDisabled(!panning)
        }
    }

    private func block(_ rect: CGRect, _ size: CGSize) -> some View {
        Rectangle().fill(.black).frame(width: rect.width * size.width, height: rect.height * size.height)
            .offset(x: rect.minX * size.width, y: rect.minY * size.height)
    }
}

private final class RedactCopy {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var file: URL { folder.appendingPathComponent("已涂销副本.pdf") }

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }
}

private struct RedactPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(url: url)
        view.autoScales = true
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {}
}
