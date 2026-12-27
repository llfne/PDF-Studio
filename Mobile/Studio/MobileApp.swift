import SwiftUI
import PhotosUI
import VisionKit
import UniformTypeIdentifiers

@main struct StudioApp: App {
    @StateObject private var studio = MobileStudio()
    @Environment(\.scenePhase) private var phase
    @State private var selection = [PhotosPickerItem]()
    private let types: [UTType] = [.pdf, .image] + ["docx","pptx"].compactMap { UTType(filenameExtension: $0) }

    var body: some Scene {
        WindowGroup {
            ZStack {
                Group {
                    if studio.pages.isEmpty { Library(studio: studio) }
                    else { EditorView(studio: studio) }
                }
                .disabled(!studio.busy.isEmpty)
                if !studio.busy.isEmpty {
                    Color.black.opacity(0.12).ignoresSafeArea()
                    ProgressView(studio.busy).padding(26).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                } else if !studio.toast.isEmpty {
                    VStack {
                        Text(studio.toast).font(.subheadline).padding().background(.thickMaterial, in: Capsule())
                        Spacer()
                    }.padding(.top, 60).allowsHitTesting(false)
                }
            }
            .tint(Color(red: 0.15, green: 0.36, blue: 0.91))
            .onOpenURL { url in
                if studio.busy.isEmpty && studio.panel == nil { studio.load([url]) }
                else { studio.error = "请先完成当前操作，再重新打开文件。" }
            }
            .onChange(of: phase) { if $0 == .background { studio.save() } }
            .confirmationDialog("添加页面", isPresented: $studio.adding) {
                Button("从文件导入") { studio.files = true }
                Button("从照片导入") { studio.photos = true }
                if VNDocumentCameraViewController.isSupported {
                    Button("扫描纸质文稿") { studio.camera = true }
                }
            }
            .fileImporter(isPresented: $studio.files, allowedContentTypes: types, allowsMultipleSelection: true) { result in
                do { studio.load(try result.get()) }
                catch { studio.error = error.localizedDescription }
            }
            .photosPicker(isPresented: $studio.photos, selection: $selection, selectionBehavior: .ordered, matching: .images)
            .onChange(of: selection) { items in
                guard !items.isEmpty else { return }
                selection = []
                studio.collect(items.count) { try await items[$0].loadTransferable(type: Data.self) }
            }
            .fullScreenCover(isPresented: $studio.camera) { Scanner(studio: studio).ignoresSafeArea() }
            .sheet(item: $studio.panel) { panel in
                switch panel {
                case .ink: InkView(studio: studio).interactiveDismissDisabled()
                case .result(let url): SharePDF(url: url)
                case .text(let text): Details(studio: studio, text: text)
                case .info: Details(studio: studio, text: nil)
                }
            }
            .alert("PDF Studio", isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } })) {
                Button("好") { studio.error = nil }
            } message: { Text(studio.error ?? "") }
            #if DEBUG
            .task {
                if CommandLine.arguments.contains("-sample"), studio.pages.isEmpty { studio.sample() }
            }
            #endif
        }
    }
}

private struct Library: View {
    @ObservedObject var studio: MobileStudio
    @State private var deleting: ProjectRecord?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Text("PDF Studio").font(.largeTitle.bold())
                    Spacer()
                    Button { studio.panel = .info } label: {
                        Image(systemName: "info.circle").font(.title2).frame(width: 44, height: 44)
                    }.accessibilityLabel("关于与帮助")
                }
                Button { studio.sample() } label: {
                    HStack(spacing: 4) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("山海手记").font(.title.bold())
                            Text("给讲义留一栏笔记").font(.subheadline)
                            Label("打开示例", systemImage: "arrow.up.right").font(.subheadline.bold())
                                .padding(.top, 15)
                        }.padding(.leading, 22).layoutPriority(1)
                        Spacer(minLength: 0)
                        if let path = Bundle.main.path(forResource: "stillwater", ofType: "png"),
                           let image = UIImage(contentsOfFile: path) {
                            Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: 265)
                                .rotationEffect(.degrees(9)).offset(y: 26).shadow(radius: 8)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 182, maxHeight: 224)
                    .foregroundColor(.white)
                    .background(LinearGradient(colors: [Color(red: 0.10, green: 0.19, blue: 0.46), .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                }.accessibilityIdentifier("openSample")
                VStack(spacing: 10) {
                    Button { studio.files = true } label: {
                        Label("导入文稿", systemImage: "folder.fill").frame(maxWidth: .infinity, minHeight: 38)
                    }.buttonStyle(.borderedProminent)
                    HStack {
                        Button { studio.photos = true } label: {
                            Label("照片", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity, minHeight: 34)
                        }
                        if VNDocumentCameraViewController.isSupported {
                            Button { studio.camera = true } label: {
                                Label("扫描", systemImage: "doc.viewfinder").frame(maxWidth: .infinity, minHeight: 34)
                            }
                        }
                    }.buttonStyle(.bordered)
                    Text("PDF、图片、DOCX 和 PPTX · 在本机处理")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text("本机文稿").font(.title2.bold())
                if studio.projects.isEmpty {
                    Text("编辑会自动存为副本，原文件保持不变。").foregroundStyle(.secondary)
                }
                LazyVStack(spacing: 10) {
                    ForEach(studio.projects) { item in
                        HStack {
                            Button { studio.open(item) } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "doc.text").font(.title2)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.title).font(.headline).lineLimit(1).foregroundColor(.primary)
                                        Text("\(item.count) 页  ·  \(item.date.formatted())").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Menu {
                                Button("删除本机副本", role: .destructive) { deleting = item }
                            } label: {
                                Image(systemName: "ellipsis").frame(width: 44, height: 44)
                            }.accessibilityLabel("文稿选项")
                        }.padding(14).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            }.padding(22).frame(maxWidth: 760)
        }
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .alert("删除本机文稿和其中的笔迹？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { studio.delete(item) }
        } message: { Text($0.title) }
    }
}

private struct SharePDF: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct Details: View {
    @ObservedObject var studio: MobileStudio
    let text: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let text {
                        Button("复制全部") { UIPasteboard.general.string = text; studio.panel = nil; studio.inform("文字已复制") }
                        Text(text).textSelection(.enabled)
                    } else {
                        Text("PDF Studio 2.0").font(.title.bold())
                        Text("从文件或照片导入文稿，在「设计」里调整留白、裁切和纸样。手写前请先定好页面尺寸。通过右上角导出按钮将成品存入「文件」或分享给其他人。")
                        Text("DOCX 和 PPTX 会自动转换。字体替换、复杂排版可能影响成品。请核对分页，遇到不支持的对象，请在原应用导出 PDF 后导入。")
                        Link("给项目点一颗星 🌟", destination: URL(string: "https://github.com/llfne/PDF-Studio")!)
                        Divider()
                        if let license = Bundle.main.url(forResource: "ZIPFoundation-LICENSE", withExtension: "txt"),
                           let notice = try? String(contentsOf: license) {
                            Text("ZIPFoundation").font(.headline)
                            Text(notice).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.padding().frame(maxWidth: .infinity, alignment: .leading)
            }.navigationTitle(text == nil ? "关于与帮助" : "本页文字").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { studio.panel = nil } }
        }
    }
}

private extension MobileStudio {
    func collect(_ count: Int, data: @escaping (Int) async throws -> Data?) {
        guard count > 0, busy.isEmpty else { return }
        busy = "正在读取图片…"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        Task {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var urls = [URL]()
                for index in 0..<count {
                    guard let bytes = try await data(index) else { throw Problem("无法读取所选图片") }
                    let url = folder.appendingPathComponent("图片-\(index+1).img")
                    try bytes.write(to: url)
                    urls.append(url)
                }
                busy = ""
                load(urls, temporary: folder)
            } catch {
                busy = ""
                try? FileManager.default.removeItem(at: folder)
                self.error = error.localizedDescription
            }
        }
    }
}

private struct Scanner: UIViewControllerRepresentable {
    let studio: MobileStudio
    func makeCoordinator() -> Handler { Handler(studio) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
    @MainActor final class Handler: NSObject, @preconcurrency VNDocumentCameraViewControllerDelegate {
        let studio: MobileStudio
        init(_ studio: MobileStudio) { self.studio = studio }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { studio.camera = false }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            studio.camera = false
            studio.error = error.localizedDescription
        }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            studio.camera = false
            studio.collect(scan.pageCount) { scan.imageOfPage(at: $0).jpegData(compressionQuality: 0.94) }
        }
    }
}
