import PDFKit
import SwiftUI

enum Pen: String, CaseIterable {
    case highlight = "高亮"
    case underline = "下划线"
    case strike = "删除线"
    case text = "文字"
    case note = "便签"
    case box = "方框"
    case arrow = "箭头"
    case ink = "画笔"
    case signature = "手写签名"
    case redact = "涂销"
    var free: Bool { self == .ink || self == .signature }
}
struct Stroke: Identifiable {
    let id = UUID()
    var page: Int, pen: Pen, points: [CGPoint], text: String, color: Int
    var rect: CGRect {
        points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.standardized
    }
    func annotation(_ spec: PageSpec) -> PDFAnnotation {
        func convert(_ point: CGPoint) -> CGPoint {
            let a = spec.pdfPoint(point.x * spec.width, point.y * spec.height)
            return CGPoint(x: a[0], y: a[1])
        }
        let coords = points.map(convert)
        var box = coords.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let type: PDFAnnotationSubtype
        switch pen {
        case .highlight: type = .highlight
        case .underline: type = .underline
        case .strike: type = .strikeOut
        case .note: type = .text
        case .text: type = .freeText
        case .box: type = .square
        default:
            type = .ink
            box = box.insetBy(dx: -2 / spec.unit, dy: -2 / spec.unit)
        }
        let a = PDFAnnotation(bounds: box, forType: type, withProperties: nil)
        let col = NSColor(cgColor: NotePaper.color(color)) ?? .systemBlue
        a.color = pen == .highlight ? col.withAlphaComponent(0.45) : col
        if pen == .note || pen == .text {
            a.contents = text
            if pen == .text {
                a.font =
                    NSFont(name: "Helvetica", size: 14 / spec.unit) ?? NSFont.systemFont(ofSize: 14 / spec.unit)
                a.fontColor = col
                a.color = .clear
                a.setValue(spec.rotation, forAnnotationKey: .init(rawValue: "/Rotate"))
            }
        }
        if pen == .highlight || pen == .underline || pen == .strike {
            let r = rect
            a.quadrilateralPoints = [
                CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY),
                CGPoint(x: r.maxX, y: r.maxY),
            ].map { p in
                let pt = convert(p)
                return NSValue(point: CGPoint(x: pt.x - box.minX, y: pt.y - box.minY))
            }
        }
        if type == .ink || type == .square {
            let border = PDFBorder()
            border.lineWidth = 1.8 / spec.unit
            a.border = border
        }
        if type == .ink {
            let path = NSBezierPath()
            let points = coords.map { CGPoint(x: $0.x - box.minX, y: $0.y - box.minY) }
            path.move(to: points[0])
            for p in points.dropFirst() { path.line(to: p) }
            if pen == .arrow, let last = points.last {
                let angle = atan2(last.y - points[0].y, last.x - points[0].x)
                for offset in [-0.45, 0.45] {
                    path.move(to: last)
                    path.line(
                        to: CGPoint(
                            x: last.x - 10 * cos(angle + offset) / spec.unit,
                            y: last.y - 10 * sin(angle + offset) / spec.unit))
                }
            }
            a.add(path)
        }
        return a
    }
}
extension Source {
    func annotate(_ strokes: [Stroke], flatten: Bool, target: URL) throws {
        guard !encrypted else { throw Problem("如需修改批注，请先用所有者密码另存解除保护的副本") }
        let doc = try textDocument()
        for mark in strokes {
            guard mark.pen != .redact, mark.points.count >= 2, let p = doc.page(at: mark.page) else {
                throw Problem("批注位置无效")
            }
            p.addAnnotation(mark.annotation(pages[mark.page]))
        }
        let tmp = target.deletingLastPathComponent().appendingPathComponent(".studio-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let scratch = try RevisionFolder()
        defer { withExtendedLifetime(scratch) {} }
        let raw = scratch.url.appendingPathComponent("annotations.pdf")
        guard doc.write(to: raw, withOptions: flatten ? [.burnInAnnotationsOption: true] : [:]) else {
            throw Problem("批注保存失败")
        }
        // PDFKit can omit /Length on subset font streams. Rewrite through qpdf
        // before any reader opens the copy, then force validation of lazy objects.
        _ = try Engine.write(
            inputs: [["path": raw.path]], boxes: Array(repeating: [], count: pages.count),
            options: [:], files: [self], target: tmp)
        let info = try Engine.call(["inputs": [["path": tmp.path]], "validateStreams": true])
        guard let verify = PDFDocument(url: tmp), verify.pageCount == pages.count else {
            throw Problem("无法读回批注副本")
        }
        guard info.pages?.count == pages.count, info.warning == false else { throw Problem("无法验证批注副本") }
        try check()
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: tmp, to: target)
    }
}
struct BookReader: NSViewRepresentable {
    let file: Source
    var spread: Bool
    var index: Int
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.document = try? file.textDocument()
        v.autoScales = true
        v.displayMode = spread ? .twoUpContinuous : .singlePageContinuous
        if let p = v.document?.page(at: index) { v.go(to: p) }
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) {
        v.displayMode = spread ? .twoUpContinuous : .singlePageContinuous
    }
}
struct MarkupCanvas: View {
    let file: Source
    @Binding var strokes: [Stroke]
    let submit: ([Stroke], Bool) -> Void
    @State var page: Int
    @State private var pen = Pen.highlight
    @State private var draft = [CGPoint]()
    @State private var text = ""
    @State private var colour = 0xe89016
    @State private var flatten = false
    @State private var reading = false
    @State private var spread = false
    @State private var bg: CGImage?
    @State private var zoom = 1.0
    @State private var failure = ""
    var redacting: Bool { pen == .redact }
    func render(_ mark: Stroke, _ context: inout GraphicsContext, _ size: CGSize) {
        let col = Color(cgColor: NotePaper.color(mark.color))
        let r = mark.rect.applying(CGAffineTransform(scaleX: size.width, y: size.height))
        switch mark.pen {
        case .highlight, .redact:
            context.fill(Path(r), with: .color(mark.pen == .redact ? .black : col.opacity(0.42)))
        case .text, .note: context.draw(Text(mark.text).foregroundColor(col), in: r)
        case .box: context.stroke(Path(r), with: .color(col), lineWidth: 2)
        case .underline, .strike:
            context.fill(
                Path(CGRect(x: r.minX, y: mark.pen == .underline ? r.maxY : r.midY, width: r.width, height: 2)),
                with: .color(col))
        default:
            var path = Path()
            let pts = mark.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            path.addLines(pts)
            if mark.pen == .arrow, let end = pts.last, let start = pts.first {
                let a = atan2(end.y - start.y, end.x - start.x)
                for d in [-0.45, 0.45] {
                    path.move(to: end)
                    path.addLine(to: CGPoint(x: end.x - 10 * cos(a + d), y: end.y - 10 * sin(a + d)))
                }
            }
            context.stroke(path, with: .color(col), lineWidth: 2)
        }
    }
    var canvas: some View {
        GeometryReader { area in
            let spec = file.pages[page]
            let k = max(0, min((area.size.width - 20) / spec.width, (area.size.height - 20) / spec.height)) * zoom
            let size = CGSize(width: max(1, spec.width * k), height: max(1, spec.height * k))
            ScrollView([.horizontal, .vertical]) {
                ZStack {
                    if let bg {
                        Image(decorative: bg, scale: 2).resizable()
                        Canvas { context, dimensions in
                            for mark in strokes where mark.page == page { render(mark, &context, dimensions) }
                            if !draft.isEmpty {
                                render(
                                    Stroke(page: page, pen: pen, points: draft, text: text, color: colour),
                                    &context, dimensions)
                            }
                        }.contentShape(Rectangle()).gesture(
                            DragGesture(minimumDistance: 1).onChanged { value in
                                func unit(_ p: CGPoint) -> CGPoint {
                                    CGPoint(
                                        x: min(1, max(0, p.x / size.width)), y: min(1, max(0, p.y / size.height)))
                                }
                                if draft.isEmpty || !pen.free { draft = [unit(value.startLocation)] }
                                draft.append(unit(value.location))
                            }.onEnded { _ in
                                let mark = Stroke(page: page, pen: pen, points: draft, text: text, color: colour)
                                draft = []
                                guard mark.points.count >= 2, pen.free || pen == .arrow || !mark.rect.isEmpty
                                else { return }
                                if (pen == .text || pen == .note) && text.isEmpty {
                                    failure = "请先输入批注文字"
                                    return
                                }
                                failure = ""
                                strokes.append(mark)
                            })
                    } else if failure.isEmpty {
                        ProgressView()
                    }
                }.frame(width: size.width, height: size.height).background(.white).shadow(radius: 2).padding(8)
                    .frame(minWidth: area.size.width, minHeight: area.size.height)
            }.background(Color(nsColor: .underPageBackgroundColor))
        }.task(id: page) {
            bg = nil
            failure = ""
            let src = file
            let i = page
            let im = await Task.detached { Renderer(src).raster(i, 1900) }.value
            if !Task.isCancelled {
                bg = im
                if im == nil { failure = "无法绘制此页" }
            }
        }
    }
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Toggle("阅读", isOn: $reading).toggleStyle(.button)
                if reading {
                    Toggle("双页", isOn: $spread)
                    Text("连续滚动 · 可选择并复制文字")
                } else {
                    Picker("", selection: $pen) {
                        ForEach(Pen.allCases, id: \.self) { p in
                            Text(p.rawValue).tag(p).disabled(
                                !strokes.isEmpty && (p == .redact) != (strokes.first?.pen == .redact))
                        }
                    }.labelsHidden().frame(width: 112)
                    if !redacting {
                        ForEach([0xe89016, 0x11776b, 0x176be0, 0xd33957, 0x161d28], id: \.self) { value in
                            Button {
                                colour = value
                            } label: {
                                Circle().fill(Color(cgColor: NotePaper.color(value))).frame(width: 15, height: 15)
                                    .padding(2).overlay(Circle().stroke(value == colour ? Color.primary : .clear))
                            }.buttonStyle(.plain)
                        }
                    }
                    if pen == .text || pen == .note { TextField("输入后在页面拖框", text: $text).frame(maxWidth: 145) }
                    Spacer()
                    Button("撤销") { _ = strokes.popLast() }.disabled(strokes.isEmpty)
                    Menu("\(strokes.count) 处") {
                        ForEach(strokes) { mark in
                            Button("第 \(mark.page+1) 页 · " + mark.pen.rawValue) { page = mark.page }
                        }
                        Divider()
                        Button("清空新增标记") { strokes = [] }
                    }.fixedSize()
                }
            }
            if reading {
                BookReader(file: file, spread: spread, index: page)
            } else {
                canvas
                Text(
                    !failure.isEmpty
                        ? failure
                        : redacting
                            ? "拖框永久涂销。整份文稿将重建为图像，失去原文字、链接、附件和批注。请逐页核对。"
                            : pen == .signature ? "拖动手写签名，可分多笔书写。手写图形不提供证书签名。" : "在页面拖动标记。编辑底图不含旧批注，请在对比预览中核对。"
                ).font(.caption).foregroundStyle(redacting ? Color.orange : .secondary)
                HStack {
                    Stepper("第 \(page+1) / \(file.pages.count) 页", value: $page, in: 0...(file.pages.count - 1))
                        .fixedSize()
                    Slider(value: $zoom, in: 1...4).frame(width: 90)
                    Spacer()
                    if !redacting { Toggle("扁平化批注", isOn: $flatten) }
                    Button(redacting ? "预览涂销副本" : "对比预览") { submit(strokes, flatten) }
                        .buttonStyle(.borderedProminent).disabled(
                            strokes.isEmpty && !flatten || redacting && strokes.isEmpty)
                }
            }
        }.padding(16)
            .onAppear {
                if let previous = strokes.last {
                    pen = previous.pen
                    page = previous.page
                }
            }
            .onChange(of: page) { _ in draft = [] }
    }
}
