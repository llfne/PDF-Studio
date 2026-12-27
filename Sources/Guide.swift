import SwiftUI

extension Studio {
    func help(_ name: String) {
        helpSubject = name.isEmpty ? Tool.grid.rawValue : name
        if let helpWindow {
            helpWindow.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 525),
            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        panel.minSize = NSSize(width: 670, height: 430)
        panel.title = "PDF Studio 使用指南"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.contentView = NSHostingView(rootView: Guide(model: self))
        panel.center()
        helpWindow = panel
        panel.makeKeyAndOrderFront(nil)
    }
}
extension Tool {
    var instructions: String {
        switch self {
        case .impose: return "选择行列、方向和间距。双面小册子按四页补齐，按短边翻转打印。讲义模式在每个格子右边留出笔记栏。"
        case .grid: return "按 ⌘ 多选或按 ⇧ 连选。将页卡拖到目标页前，再选择「预览全部修改」。插入的空白页沿用所选尺寸。"
        case .compress: return "优先试无损。均衡和极限会缩小普通彩色图片并重新编码。指定大小按十进制 MB 尝试多个方案，达到目标即停止，达不到时保留最小候选。用滑动对比放大看小字。建议最后压缩。"
        case .markup: return "选择工具后在页面拖动。手写签名是图形。涂销会将整份文稿转为图像并移除文字层、链接、表单和批注，务必保留原稿并检查导出文件。"
        case .ocr: return "先转正和纠偏，再选择识别范围。使用逐行校对修订文字后写入已有文字层。默认跳过已有文字的页。"
        case .privacy: return "先检查隐私入口。设置不同的打开密码和权限密码，分别再次输入确认。保管好密码。权限是否生效取决于阅读器。"
        case .flow: return "选择要按顺序执行的步骤，保存步骤后选择输出文件夹。启用页面设计时各文稿沿用独立参数。失败项可以单独重试。"
        case .scanPages: return "选择自动裁白边或双页切分，留空页码代表全部。浅色内容可能误判，请放大检查。裁切只会隐藏内容。"
        case .scanLab: return "先检查转正和黑边，再核对空白或重复样本。勾选后预览移除结果。背景净化会将文稿转成图像，建议在 OCR 之前操作。"
        case .stationery: return "选择水印文字或图片，设置旋转和透明度。页脚可插入 {页码}、{总页数} 和 {文件名}。"
        case .pages: return "选择提取、删除、旋转、倒序或纠偏。页码支持 3-1,5 这样的倒序页段。"
        case .size: return "输入成品宽高并选择原稿锚点。内容不缩放，目标过小时会裁切。"
        case .bookmarks: return "选择目录条目并指定层级和页码。可导入 XML 或 TXT。重排后检查跳转。"
        case .generate: return "选择标题、页距或目录文本，设置起始页与偏移量。先检查生成的层级。"
        case .properties: return "填写标题、作者等信息并生成副本。修改 Info 字典不能保证同步全部 XMP 元数据。"
        case .links: return "指定页码和点击区域，再填写网页地址或目标页。完成后用阅读器试点链接。"
        case .labels: return "设置页码分段、阅读方向和侧栏。逻辑页码不会改变物理页面顺序。"
        case .clean: return "仅勾选确定需要删除的内容。解除保护需要所有者密码。清理功能不能代替涂销。"
        case .pictures: return "添加图片并调整顺序，设置纸张宽度。每个文件读取首帧。"
        case .render: return "选择页面、格式和 DPI。超大页面应降低分辨率。"
        case .extract: return "选择透明 PNG 或保留原始编码。设置最短边过滤小图，可关闭像素去重。"
        case .rename: return "检查文稿属性，设置命名模板。输出到新的文件夹，保留原文件。"
        case .fonts: return "先列出字体，选有许可的本地替代字体并检查字符覆盖。替换后逐页检查字距。"
        case .objects: return "导航到目标对象并查看字典或流。直接修改结构可能损坏文稿，导出的流可能含解密信息。"
        }
    }
}
struct Guide: View {
    @ObservedObject var model: Studio
    @State var query = ""
    var articles: [(String, String)] {
        let keys = model.prefs.shortcuts
        return [
            ("快速入门", "将 PDF、Word、PPT 或图片拖入窗口，或打开示例。\n在四边框输入毫米数，正数扩边，负数裁切。选择笔记纸并调整间距。\n切到成品核对尺寸。按导出按钮保存副本。"),
            (
                "Word 和 PPT",
                "拖入 DOC、DOCX、PPT 或 PPTX，也可与 PDF 和图片一起导入。首次使用时可按提示安装 LibreOffice 组件，或使用「应用程序」中的官方 LibreOffice。\n转换在本机完成，原文件保持不变。可直接搜索、整理页面、扩边或合并。按 ⌘E 保存 PDF。\n请核对字体、分页、图表和公式。缺少字体或复杂排版可能造成差异。PPT 仅转换可见幻灯片的静态画面，不含备注页和动画。加密文件请先在原应用中导出 PDF。"
            ),
            (
                "智能体与 MCP",
                "接入客户端\n在「智能体」菜单选择「复制 MCP 客户端配置」，将配置添加到支持 stdio 的客户端，重新连接。服务随客户端启动，每个连接默认使用独立工作区。\n\n操作当前窗口\n选择「智能体 → 开启 MCP 窗口控制」，然后让智能体用 pdf_connect_window 连接 window，再用 pdf_workspace 查看文稿。顶部会显示共享状态。点「关闭控制」或退出应用即可撤销授权。\n\n试着告诉智能体「给当前讲义右侧增加 60 毫米方格纸，先预览第一页，确认后另存为新 PDF」。导出需指定新的绝对路径。私有工作区会在连接结束后释放，请及时导出。\n\n只接入可信客户端。文件在本机处理，但客户端可将文字和预览发给模型。Office 转换需提前安装组件。"
            ),
            (
                "页面设计",
                "直接拖动蓝色控制点，按 ⇧ 同调四边，按 ⌥ 临时关闭吸附。点选输入框后，用上下键微调。联动仅作用于下一次修改。\n选择「笔记纸」可单独设置四边，四角使用上下边的纸样。底色与线色支持系统颜色面板中的 RGB 和十六进制输入。\n按住空格查看本次调整前的工作页。点底栏尺寸查看原页来源和工作副本尺寸。"
            ),
            (
                "键盘快捷键",
                ["导入", "导出", "搜索", "工具箱"].map {
                    ($0 == "工具箱" ? "⇧⌘" : "⌘") + (keys[$0] ?? "").uppercased() + "    " + $0
                }.joined(separator: "\n") + "\n⌘Z / ⇧⌘Z    撤销与重做\n⌘,    设置\n⌘0    适合整页\n空格    暂看原稿"
            ),
            (
                "常见问题",
                "纸样没有出现？先增加正边距，检查当前页是否在处理范围内。\n导出受阻？检查裁切量、原件是否被移动、文件重名及权限密码。\n原稿和工作页不同？应用到工作副本会固定本次变化，导入尺寸仍显示在底部。\n退出前请导出需要保留的修改。"
            ),
            (
                "更新日志",
                "1.8.0   增加本机 MCP 智能体控制，修复重新导入、撤销、恢复与 DOC 转换问题。\n1.7.0   支持 Word、PowerPoint 本机转 PDF，按需安装转换组件。\n1.6.0   多边拖拽、分区纸张、尺寸对照、独立文稿设置、拼版、快捷工具与 DMG。\n1.5.0   笔记纸、扫描增强、阅读批注、智能压缩与隐私。"
            ),
            ("第三方许可", "打开随应用提供的许可文件夹查看完整文本。包含 qpdf、IJG JPEG、PDFium、FontTools 等依赖的授权信息。"),
        ] + Tool.allCases.map { ($0.rawValue, $0.hint + "\n" + $0.instructions) }
    }
    var body: some View {
        HStack(spacing: 0) {
            VStack {
                TextField("搜索帮助", text: $query).textFieldStyle(.roundedBorder)
                ScrollView {
                    let hits = articles.filter {
                        query.isEmpty || ($0.0 + $0.1).localizedCaseInsensitiveContains(query)
                    }
                    if hits.isEmpty { Text("没有找到内容").foregroundStyle(.secondary) }
                    ForEach(hits, id: \.0) { item in
                        Button {
                            model.helpSubject = item.0
                        } label: {
                            Text(item.0).padding(7).frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    item.0 == model.helpSubject ? model.prefs.tint.opacity(0.14) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                    }
                }
            }.padding(12).frame(width: 198).background(.regularMaterial)
            Divider()
            ScrollView {
                let topic = model.helpSubject
                VStack(alignment: .leading, spacing: 20) {
                    Label(topic, systemImage: Tool(rawValue: topic)?.icon ?? "book").font(.title.bold())
                    if ["快速入门", "页面设计"].contains(topic) {
                        HStack(spacing: 18) {
                            Image(systemName: "doc").font(.system(size: 52, weight: .light))
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            HStack(spacing: 0) {
                                Rectangle().fill(.white).frame(width: 68, height: 92)
                                PaperChip(
                                    value: NotePaper(pattern: .squares, stock: .cotton, base: Stock.cotton.tint)
                                ).frame(width: 50).scaleEffect(x: 1, y: 2.75)
                            }.shadow(radius: 1)
                            Text("右侧 +70 mm\n方格 6 mm").font(.callout)
                        }.frame(maxWidth: .infinity).padding().background(
                            .quaternary, in: RoundedRectangle(cornerRadius: 12))
                    }
                    Text(articles.first { $0.0 == topic }?.1 ?? "").font(.body).lineSpacing(7).textSelection(
                        .enabled)
                    if topic == "Word 和 PPT" {
                        Button("Office 转换组件…") {
                            model.helpWindow?.orderOut(nil)
                            model.manageOffice()
                        }.disabled(!model.busy.isEmpty || model.tools)
                    } else if topic == "第三方许可",
                        let url = Bundle.main.resourceURL?.appendingPathComponent("Licenses")
                    {
                        Button("打开许可文件夹") { NSWorkspace.shared.open(url) }
                    } else if topic == "智能体与 MCP" {
                        Button("复制 MCP 客户端配置") { AgentMenu.copyConfiguration() }
                    } else if let t = Tool(rawValue: topic), model.current != nil, !model.tools {
                        Button("打开" + t.rawValue) {
                            model.helpWindow?.orderOut(nil)
                            model.openTool(topic)
                        }
                    } else if !model.tools {
                        Button("打开示例文档") {
                            model.helpWindow?.orderOut(nil)
                            model.sample()
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(26)
            }
        }.preferredColorScheme(model.prefs.scheme).tint(model.prefs.tint)
    }
}
