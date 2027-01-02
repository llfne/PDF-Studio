import PDFKit
import SwiftUI

struct ToolsView: View {
    @ObservedObject var studio: MobileStudio
    @Environment(\.dismiss) private var dismiss
    @State private var options = ToolsOptions()
    @State private var result: ToolsOutput?
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var progress = 0.0
    @State private var sharing = false

    private var selection: [Int]? { try? options.selection(studio.pages.count) }

    var body: some View {
        NavigationStack {
            Group {
                if let result { preview(result) }
                else if task != nil { processing }
                else { settings }
            }
            .navigationTitle(result == nil ? "文稿工具箱" : "预览副本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil ? "关闭" : "返回调整") {
                        if result != nil { result = nil } else { dismiss() }
                    }.disabled(task != nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if result != nil {
                        Button("完成") { dismiss() }
                    } else {
                        Button("生成副本", action: generate)
                            .disabled(task != nil || selection == nil)
                            .accessibilityIdentifier("toolsGenerate")
                    }
                }
            }
            .alert("无法处理文稿", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好") { error = nil }
            } message: { Text(error ?? "") }
        }
        .disabled(!studio.busy.isEmpty)
        .overlay { if !studio.busy.isEmpty { ProgressView(studio.busy).padding().background(.regularMaterial, in: Capsule()) } }
        .interactiveDismissDisabled(task != nil || !studio.busy.isEmpty)
        .sheet(isPresented: $sharing) {
            if let result { ToolsShare(output: result) }
        }
    }

    private var settings: some View {
        Form {
            Section {
                HStack {
                    Text("页码")
                    TextField("全部 \(studio.pages.count) 页", text: $options.range)
                        .keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("toolsRange")
                }
                if let indices = selection {
                    let sheets = options.layout.sheets(indices)
                    Text("已选 \(indices.count) 页，输出 \(sheets.count) 页 PDF")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("请输入 1 到 \(studio.pages.count) 范围内的页码").font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("处理范围")
            } footer: {
                Text("留空处理全部页面，或输入 1, 3-5。按当前顺序应用纸样、留白和手写，再叠加下方选项。")
            }
            Section {
                Toggle(isOn: $options.ocr) {
                    Label("OCR 可搜索文字层", systemImage: "text.viewfinder")
                }.accessibilityIdentifier("toolsOCR")
                HStack {
                    Label("压缩", systemImage: "arrow.down.right.and.arrow.up.left")
                    Picker("图片压缩", selection: $options.compression) {
                        ForEach(ToolsOptions.Compression.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                    }.pickerStyle(.segmented).labelsHidden()
                }
                if options.compression != .off {
                    Toggle("压缩时转为灰度", isOn: $options.grayscale)
                    Toggle("文字页也转为图片", isOn: $options.includeTextPages)
                    if options.includeTextPages {
                        Text(options.ocr ? "原文字层会被 OCR 结果替代，请核对识别内容。" : "文字页将失去可选文字及矢量清晰度。")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
            } header: {
                Text("扫描与压缩")
            } footer: {
                Text(options.compression == .off
                    ? "本机识别中英文并写入 PDF。有文字的页面会跳过，混合文稿可选择压缩文字页后重新识别。"
                    : "仅对图片页进行 JPEG 有损压缩，默认保留文字页。压缩后最长边 \(Int(options.compression.settings.longEdge)) 像素，体积可能增大。")
            }
            Section {
                TextField("文字水印", text: $options.watermark).accessibilityIdentifier("toolsWatermark")
                if !options.mark.isEmpty {
                    HStack {
                        Text("不透明度 \(Int((options.opacity * 100).rounded()))%").font(.footnote).monospacedDigit()
                        Slider(value: $options.opacity, in: 0.05...0.60, step: 0.05).accessibilityLabel("水印不透明度")
                    }
                }
                TextField("页眉文字", text: $options.header).accessibilityIdentifier("toolsHeader")
                Toggle("底部添加页码", isOn: $options.numbers).accessibilityIdentifier("toolsNumbers")
                if options.numbers {
                    Stepper("起始页码 \(options.firstNumber)", value: $options.firstNumber, in: 1...9999)
                }
            } header: {
                Text("水印与页码")
            } footer: {
                Text("水印和页眉可留空。按选中页连续编号，拼版前加入。请检查标记是否遮挡原文。")
            }
            Section {
                Picker("排版方式", selection: $options.layout) {
                    ForEach(ToolsOptions.Layout.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                }.accessibilityIdentifier("toolsLayout")
            } header: {
                Text("讲义拼版")
            } footer: {
                Text(layoutHelp)
            }
            Button(action: generate) {
                Label("生成并预览副本", systemImage: "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }.disabled(selection == nil)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var layoutHelp: String {
        switch options.layout {
        case .original: return "保留每页的成品尺寸。"
        case .single: return "等比缩放并居中放入 A4 竖版纸。"
        case .booklet: return "自动补空白页至 4 的倍数。用 A4 纸横向双面打印，短边翻转后对折，左侧装订。"
        default: return "在 A4 纸上先从左到右，再从上到下排列。内容会等比缩放。"
        }
    }

    private var processing: some View {
        VStack(spacing: 22) {
            ProgressView(value: progress) {
                Text(progress >= 1 ? "正在校验副本…" : "正在本机生成副本…")
            } currentValueLabel: {
                Text(progress, format: .percent).monospacedDigit()
            }
            Button("取消处理") { task?.cancel() }
        }.padding(36)
    }

    private func preview(_ output: ToolsOutput) -> some View {
        VStack(spacing: 0) {
            Text(output.report).font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(.horizontal).padding(.bottom, 8)
            ToolsDocument(url: output.file)
            VStack(spacing: 10) {
                HStack {
                    Button { sharing = true } label: {
                        Label("存储或分享", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 35)
                    }.buttonStyle(.bordered).accessibilityIdentifier("toolsShare")
                    Button { openCopy(output) } label: {
                        Label("继续编辑", systemImage: "pencil")
                            .frame(maxWidth: .infinity, minHeight: 35)
                    }.buttonStyle(.borderedProminent).accessibilityIdentifier("toolsContinue")
                }
                Text("继续编辑会创建新文稿。关闭预览前请保存需要的副本，原项目保留在本机。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(14)
        }
    }

    private func openCopy(_ output: ToolsOutput) {
        guard studio.busy.isEmpty else { return }
        Task {
            do { try await studio.adoptCopy(output.file) }
            catch { self.error = "未能保存，副本仍可分享。"+error.localizedDescription }
        }
    }

    private func generate() {
        guard task == nil, !studio.pages.isEmpty else { return }
        let pages = studio.pages, recipe = studio.recipe, settings = options
        let name = FileOutput.stem(studio.projectTitle) + "-处理副本.pdf"
        progress = 0
        task = Task {
            defer { task = nil }
            let work = Task.detached(priority: .userInitiated) {
                let output = try ToolsOutput(name: name)
                let marker = try PendingFiles.start(output.folder)
                defer { PendingFiles.finish(marker) }
                let info = try ToolsEngine.process(pages, recipe: recipe, options: settings, to: output.file) { fraction in
                    Task { @MainActor in progress = fraction }
                }
                output.prepareReport(info)
                return output
            }
            do {
                let output = try await withTaskCancellationHandler(operation: {
                    try await work.value
                }, onCancel: { work.cancel() })
                try Task.checkCancellation()
                result = output
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

private final class ToolsOutput {
    let folder: URL
    let file: URL
    var report = ""

    init(name: String) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        file = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    func prepareReport(_ info: ToolsSummary) {
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        var parts = ["\(info.sheets) 页", ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)]
        if info.compressed > 0 { parts.append("压缩 \(info.compressed) 页") }
        if info.recognized > 0 { parts.append("识别 \(info.recognized) 页") }
        if info.existing > 0 { parts.append("保留文字 \(info.existing) 页") }
        if info.empty > 0 { parts.append("\(info.empty) 页未识别到文字") }
        report = parts.joined(separator: " · ")
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }
}

private struct ToolsDocument: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(url: url)
        view.autoScales = true
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}

private struct ToolsShare: UIViewControllerRepresentable {
    let output: ToolsOutput
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [output.file], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
