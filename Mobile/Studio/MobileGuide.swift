import SwiftUI

struct MobileGuide: View {
    @ObservedObject var studio: MobileStudio
    private let guide = "https://llfne.github.io/MarginIsle/"
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.1"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("页边屿").font(.largeTitle.bold())
                            Text(version).font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.tint.opacity(0.1), in: Capsule())
                        }
                        Text("从讲义开始，或新建一本自己的笔记。")
                        Text("文稿在本机处理，编辑自动保存在资料库。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.padding(.vertical, 6)
                }
                Section("快速上手") {
                    tip("给讲义留出一栏", "rectangle.split.2x1",
                        "导入文稿后，打开「设计」或右侧面板，设置右侧留白和纸样。双面打印可启用偶数页镜像。先定好版式，再开始手写。")
                    tip("阅读和搜索", "book",
                        "在编辑区进入「专注阅读」，可以单页翻看、连续滚动或双页对照。搜索能找到已有文字和书签。扫描件请先用「工具」加入 OCR 文字层，再点「继续编辑」。")
                    tip("写笔记或加一张纸", "pencil.tip",
                        "点「手写」，双指缩放或移动。再点选中的笔可调颜色和粗细。翻页、切到后台和点完成时保存笔迹。想加整张纸，点「更多 → 插入笔记纸」。")
                    tip("处理 Word 和 PPT", "doc.on.doc",
                        "移动端可离线导入 DOCX、PPTX。请对照原稿检查换行、分页和图片。缺少字体、复杂图表或旧版 DOC、PPT 时，可先在原应用中导出 PDF。")
                    tip("存储、分享和加密", "square.and.arrow.up",
                        "点右上角导出按钮，选「保存到文件」另存 PDF。普通导出不加密，手写会合并到页面。要保护 PDF，请选「拆分、图片与加密」。ZIP 容器与文件名不加密。")
                    tip("处理大型 PDF", "externaldrive",
                        "请先下载原件，在本机为项目、临时文件和成品留足空间。导入和导出可以取消。只需分享几页时，点导出按钮选「选择页面导出」。")
                    tip("如何移除敏感文字", "eraser",
                        "点「更多 → 隐私涂销」，框选内容并核对涂销副本。所有页面会变成图片。原项目仍含原文。裁切和画笔遮盖不能替代涂销。")
                }
                Section {
                    Link(destination: URL(string: guide + "privacy.html")!) { Label("隐私政策", systemImage: "hand.raised") }
                    Link(destination: URL(string: guide + "support.html")!) { Label("使用帮助与反馈", systemImage: "questionmark.circle") }
                    Link(destination: URL(string: "https://github.com/llfne/MarginIsle")!) {
                        Label("在 GitHub 给项目点星", systemImage: "star")
                    }
                } header: { Text("隐私与支持") } footer: {
                    Text("项目保存在这台设备上。可从资料库菜单删除。删除应用前，请把需要的文稿另存到「文件」。外部链接将打开浏览器。")
                }
                Section("开源许可") {
                    notice("qpdf 与 IJG JPEG", "PDFCore-LICENSE")
                    notice("ZIPFoundation", "ZIPFoundation-LICENSE")
                }
            }
            .navigationTitle("关于与帮助").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { studio.panel = nil } }
        }
    }

    private func tip(_ title: String, _ icon: String, _ detail: String) -> some View {
        DisclosureGroup {
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
        } label: { Label(title, systemImage: icon) }
    }

    private func notice(_ name: String, _ file: String) -> some View {
        NavigationLink(name) {
            ScrollView {
                if let url = Bundle.main.url(forResource: file, withExtension: "txt"),
                   let content = try? String(contentsOf: url, encoding: .utf8) {
                    Text(content).font(.caption).textSelection(.enabled).padding()
                }
            }.navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        }
    }
}
