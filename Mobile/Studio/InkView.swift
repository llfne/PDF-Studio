import SwiftUI
import PencilKit

struct InkView: View {
    @ObservedObject var studio: MobileStudio
    @Environment(\.scenePhase) private var scenePhase
    @State private var canvas = PKCanvasView()
    @State private var image: UIImage?
    @State private var size = CGSize.zero
    @State private var mode = 0
    @State private var failure: String?
    @State private var saveProblem: String?
    @State private var discard = false
    @State private var clear = false
    @State private var fit = 0
    @State private var pen = Color.blue
    @State private var highlighter = Color.yellow
    @State private var penWidth = 3.0
    @State private var markerWidth = 18.0
    @State private var settings = false
    @AppStorage("ink.pencilOnly") private var pencilOnly = false
    @State private var loadedID: UUID?
    @State private var baseline: Data?

    private var ready: Bool { image != nil && loadedID == studio.current?.id }
    private var strokes: Data? { canvas.drawing.strokes.isEmpty ? nil : canvas.drawing.dataRepresentation() }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button("取消") {
                    if ready && strokes != baseline { discard = true }
                    else { studio.handwriting = false }
                }.frame(minWidth: 44, minHeight: 44)
                Spacer(minLength: 0)
                action("上一页", "chevron.left") { turn(-1) }
                    .disabled(studio.index == 0 || (!ready && failure == nil))
                Text("\(studio.index + 1) / \(studio.pages.count)").monospacedDigit()
                    .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.68)
                action("下一页", "chevron.right") { turn(1) }
                    .disabled(studio.index + 1 >= studio.pages.count || (!ready && failure == nil))
                Spacer(minLength: 0)
                Button("完成") {
                    if commit() { studio.handwriting = false }
                }.fontWeight(.semibold).frame(minWidth: 44, minHeight: 44).disabled(!ready)
            }.padding(.horizontal, 10)
            Divider()
            ZStack {
                Color(uiColor: .secondarySystemBackground)
                if ready, let image {
                    InkSurface(canvas: canvas, image: image, size: size, tool: tool,
                               pencilOnly: pencilOnly, reset: fit)
                        .id(loadedID)
                } else if let failure {
                    Text(failure).padding()
                } else {
                    ProgressView()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 0) {
                action("撤销笔划", "arrow.uturn.backward") { canvas.undoManager?.undo() }
                action("重做笔划", "arrow.uturn.forward") { canvas.undoManager?.redo() }
                Spacer(minLength: 0)
                ForEach(0..<3, id: \.self) { i in
                    Button {
                        if mode == i && i < 2 { settings = true }
                        mode = i
                    } label: {
                        Image(systemName: ["pencil.tip", "highlighter", "eraser"][i])
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(i == 0 ? pen : i == 1 ? highlighter : .primary)
                            .frame(width: 40,height: 38)
                            .background(mode == i ? Color.accentColor.opacity(0.14) : .clear,
                                        in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(mode == i ? Color.accentColor : .clear))
                            .frame(width: 44,height: 48).contentShape(Rectangle())
                    }
                    .accessibilityLabel(["钢笔", "荧光笔", "橡皮"][i])
                    .accessibilityAddTraits(mode == i ? .isSelected : [])
                }
                Spacer(minLength: 0)
                action("适合页面", "arrow.down.right.and.arrow.up.left") { fit += 1 }
                Menu {
                    Button { settings = true } label: { Label("颜色与粗细", systemImage: "paintpalette") }
                    if UIDevice.current.userInterfaceIdiom == .pad {
                        Toggle("仅用 Apple Pencil 书写", isOn: $pencilOnly)
                    }
                    Button(role: .destructive) { clear = true } label: {
                        Label("清空本页笔迹", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("手写设置")
            }
            .disabled(!ready).padding(.horizontal, 4).frame(maxWidth: 600)
        }
        .tint(.accentColor)
        .task(id: studio.current?.id) { await prepare() }
        .onChange(of: scenePhase) { phase in if phase == .background { commit() } }
        .confirmationDialog("放弃本页未保存的笔迹？", isPresented: $discard, titleVisibility: .visible) {
            Button("放弃本页修改", role: .destructive) { studio.handwriting = false }
            Button("继续书写", role: .cancel) {}
        } message: { Text("翻页或切到后台时已保存的笔迹会保留。") }
        .confirmationDialog("清空本页所有笔迹？", isPresented: $clear, titleVisibility: .visible) {
            Button("清空本页", role: .destructive) {
                let previous = canvas.drawing
                canvas.undoManager?.registerUndo(withTarget: canvas) { $0.drawing = previous }
                canvas.drawing = PKDrawing()
            }
            Button("取消", role: .cancel) {}
        }
        .alert("本页保存失败", isPresented: Binding(get: { saveProblem != nil }, set: { if !$0 { saveProblem = nil } })) {
            Button("好") { saveProblem = nil }
        } message: { Text(saveProblem ?? "") }
        .sheet(isPresented: $settings) { options }
    }

    private func action(_ title: String, _ symbol: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol).frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(title)
    }

    private var tool: PKTool {
        switch mode {
        case 0: return PKInkingTool(.pen, color: UIColor(pen), width: penWidth)
        case 1: return PKInkingTool(.marker, color: UIColor(highlighter), width: markerWidth)
        default: return PKEraserTool(.vector)
        }
    }

    private var options: some View {
        NavigationStack {
            Form {
                Section("钢笔") {
                    ColorPicker("颜色", selection: $pen, supportsOpacity: false)
                    Slider(value: $penWidth, in: 1...10, step: 0.5) { Text("钢笔粗细") }
                    Capsule().fill(pen).frame(height: penWidth)
                }
                Section("荧光笔") {
                    ColorPicker("颜色", selection: $highlighter, supportsOpacity: false)
                    Slider(value: $markerWidth, in: 6...36, step: 1) { Text("荧光笔粗细") }
                    Capsule().fill(highlighter.opacity(0.55)).frame(height: markerWidth)
                }
                Text("双指缩放或移动页面。翻页、切到后台或点完成时自动保存。").font(.footnote)
            }
            .navigationTitle("笔触").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { settings = false } }
        }
    }

    @discardableResult private func commit() -> Bool {
        guard ready else { return true }
        let draft = strokes
        guard draft != baseline else { return true }
        guard studio.applyInk(draft) else {
            saveProblem = studio.error ?? "未能保存笔迹，请重试。"
            studio.error = nil
            return false
        }
        baseline = draft
        return true
    }

    private func turn(_ delta: Int) {
        let next = studio.index + delta
        guard studio.pages.indices.contains(next) else { return }
        guard commit() else { return }
        image = nil
        loadedID = nil
        failure = nil
        studio.index = next
        studio.save()
    }

    private func prepare() async {
        guard var page = studio.current else { return }
        do {
            let drawing = try page.ink.map { try PKDrawing(data: $0) } ?? PKDrawing()
            page.ink = nil
            let settings = studio.recipe, index = studio.index, clean = page
            let bounds = try MobileEngine.size(page, recipe: settings, index: index)
            let preview = try await Task.detached(priority: .userInitiated) {
                try MobileEngine.preview(clean, recipe: settings, index: index, maxPixel: 2400)
            }.value
            guard !Task.isCancelled, studio.current?.id == page.id else { return }
            let fresh = PKCanvasView()
            fresh.drawing = drawing
            canvas = fresh
            baseline = strokes
            size = bounds
            loadedID = page.id
            image = preview
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
}

// The drawing always uses PDF points. Zoom the paper and PencilKit together,
// so the same strokes stay registered when the window changes size.
private struct InkSurface: UIViewRepresentable {
    let canvas: PKCanvasView
    let image: UIImage
    let size: CGSize
    let tool: PKTool
    let pencilOnly: Bool
    let reset: Int

    func makeUIView(context: Context) -> WritingScrollView {
        let scroll = WritingScrollView()
        scroll.sheet.frame = CGRect(origin: .zero, size: size)
        scroll.sheet.clipsToBounds = true
        let paper = UIImageView(image: image)
        paper.frame = scroll.sheet.bounds
        scroll.sheet.addSubview(paper)
        canvas.frame = scroll.sheet.bounds
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.accessibilityIdentifier = "inkCanvas"
        scroll.sheet.addSubview(canvas)
        scroll.addSubview(scroll.sheet)
        scroll.contentSize = size
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = scroll
        scroll.delaysContentTouches = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        return scroll
    }

    func updateUIView(_ scroll: WritingScrollView, context: Context) {
        canvas.tool = tool
        let only = UIDevice.current.userInterfaceIdiom == .pad && pencilOnly
        canvas.drawingPolicy = only ? .pencilOnly : .anyInput
        scroll.panGestureRecognizer.minimumNumberOfTouches = only ? 1 : 2
        if scroll.reset != reset {
            scroll.reset = reset
            scroll.fit()
        }
    }
}

private final class WritingScrollView: UIScrollView, UIScrollViewDelegate {
    let sheet = UIView()
    var reset = 0
    private var previous = CGSize.zero
    override func layoutSubviews() {
        super.layoutSubviews()
        if previous != bounds.size {
            previous = bounds.size
            fit()
        }
        centerPaper()
    }
    func fit() {
        guard bounds.width > 0, bounds.height > 0, sheet.bounds.width > 0, sheet.bounds.height > 0 else { return }
        let fit = min(bounds.width / sheet.bounds.width, bounds.height / sheet.bounds.height)
        maximumZoomScale = max(maximumZoomScale, fit * 6)
        minimumZoomScale = fit
        maximumZoomScale = fit * 6
        zoomScale = fit
        contentOffset = .zero
        centerPaper()
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { sheet }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPaper() }
    private func centerPaper() {
        sheet.center = CGPoint(x: max(bounds.width, contentSize.width)/2, y: max(bounds.height, contentSize.height)/2)
    }
}
