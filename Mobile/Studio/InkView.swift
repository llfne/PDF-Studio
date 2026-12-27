import SwiftUI
import PencilKit

struct InkView: View {
    @ObservedObject var studio: MobileStudio
    @State private var canvas = PKCanvasView()
    @State private var image: UIImage?
    @State private var size = CGSize.zero
    @State private var mode = 0
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button("取消") { studio.panel = nil }
                Spacer()
                Text("第 \(studio.index + 1) 页").font(.headline)
                Spacer()
                Button("完成") {
                    studio.applyInk(canvas.drawing.strokes.isEmpty ? nil : canvas.drawing.dataRepresentation())
                    studio.panel = nil
                }.bold().disabled(image == nil)
            }.padding()
            GeometryReader { proxy in
                if let image {
                    let scale = min(proxy.size.width / size.width, proxy.size.height / size.height)
                    ZStack {
                        Image(uiImage: image).resizable()
                        DrawingSurface(canvas: canvas, mode: mode)
                    }
                    .frame(width: size.width, height: size.height).clipped()
                    .scaleEffect(scale).position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                } else if let failure { Text(failure).padding() }
                else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.background(Color(uiColor: .secondarySystemBackground))
            HStack(spacing: 15) {
                Button { canvas.undoManager?.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .accessibilityLabel("撤销笔划")
                Picker("工具", selection: $mode) {
                    Text("钢笔").tag(0)
                    Text("荧光笔").tag(1)
                    Text("橡皮").tag(2)
                }.pickerStyle(.segmented)
                Button("清空", role: .destructive) { canvas.drawing = PKDrawing() }.fixedSize()
            }.padding()
        }
        .task {
            guard var page = studio.current else { return }
            do {
                if let data = page.ink { canvas.drawing = try PKDrawing(data: data) }
                page.ink = nil
                let settings = studio.recipe, index = studio.index, clean = page
                size = try MobileEngine.size(page, recipe: settings, index: index)
                image = try await Task.detached {
                    try MobileEngine.preview(clean, recipe: settings, index: index, maxPixel: 2000)
                }.value
            } catch { failure = error.localizedDescription }
        }
    }
}

private struct DrawingSurface: UIViewRepresentable {
    let canvas: PKCanvasView
    let mode: Int
    func makeUIView(context: Context) -> PKCanvasView {
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.drawingPolicy = .anyInput
        canvas.accessibilityIdentifier = "inkCanvas"
        return canvas
    }
    func updateUIView(_ view: PKCanvasView, context: Context) {
        switch mode {
        case 0: view.tool = PKInkingTool(.pen, color: .systemBlue, width: 3)
        case 1: view.tool = PKInkingTool(.marker, color: .systemYellow, width: 18)
        default: view.tool = PKEraserTool(.vector)
        }
    }
}
