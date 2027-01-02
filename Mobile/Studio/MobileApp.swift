import SwiftUI
import PhotosUI
import VisionKit
import UniformTypeIdentifiers

@main struct StudioApp: App {
    @StateObject private var studio = MobileStudio()
    @Environment(\.scenePhase) private var phase
    @State private var ownerPassword = ""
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
                    VStack(spacing: 16) {
                        if let value = studio.fraction {
                            ProgressView(value: value) {
                                Text(studio.busy).font(.subheadline.weight(.medium))
                            } currentValueLabel: {
                                Text(value, format: .percent).monospacedDigit()
                            }
                        } else { ProgressView(studio.busy) }
                        if let cancel = studio.cancelOperation {
                            Button("取消处理", role: .cancel, action: cancel).frame(minHeight: 44)
                        }
                    }
                    .padding(24).frame(maxWidth: 340)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)).padding()

                } else if !studio.toast.isEmpty {
                    VStack {
                        Text(studio.toast).font(.subheadline).padding().background(.thickMaterial, in: Capsule())
                        Spacer()
                    }.padding(.top, 60).allowsHitTesting(false)
                }
            }
            .tint(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.42, green: 0.71, blue: 1, alpha: 1) : UIColor(red: 0.14, green: 0.33, blue: 0.85, alpha: 1) }))
            .onOpenURL { url in studio.openExternal(url) }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                Task { await SheetImages.shared.discardCachedImages() }
            }
            .onChange(of: phase) {
                guard $0 == .background else { return }
                studio.save()
                Task { await SheetImages.shared.discardCachedImages() }
            }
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
            .fullScreenCover(isPresented: $studio.handwriting) { InkView(studio: studio).interactiveDismissDisabled() }
            .sheet(item: $studio.panel) { panel in
                switch panel {
                case .result(let url): SharePDF(url: url)
                case .saveCopy(let file):
                    SaveCopyPicker(file: file) { name in
                        studio.panel = nil
                        if let name { studio.inform("已保存「\(name)」") }
                    }
                case .text(let text): Details(studio: studio, text: text)
                case .notebook: NotebookView(studio: studio)
                case .tools: ToolsView(studio: studio)
                case .delivery: DeliveryView(studio: studio)
                case .bookmarks: BookmarksView(studio: studio)
                case .redact: RedactView(studio: studio)
                case .info: MobileGuide(studio: studio)
                }
            }
            .alert("打开加密 PDF", isPresented: Binding(get: { studio.protectedName != nil }, set: { _ in })) {
                SecureField("权限密码", text: $ownerPassword)
                Button("取消", role: .cancel) {
                    ownerPassword = ""
                    studio.answerPassword(nil)
                }
                Button("打开") {
                    studio.answerPassword(ownerPassword)
                    ownerPassword = ""
                }
            } message: {
                Text("编辑「\(studio.protectedName ?? "")」需要所有者密码。原件保持加密，密码不保存。书签、手写和普通导出不加密，分享前请在导出设置选择加密。")
            }
            .alert("页边屿", isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } })) {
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

struct SharePDF: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            FileOutput.discard(url)
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct Details: View {
    @ObservedObject var studio: MobileStudio
    let text: String
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Button("复制全部") {
                        UIPasteboard.general.string = text
                        studio.panel = nil
                        studio.inform("文字已复制")
                    }
                    Text(text).textSelection(.enabled)
                }.padding().frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("本页文字").navigationBarTitleDisplayMode(.inline)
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
