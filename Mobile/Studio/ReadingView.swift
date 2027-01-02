import SwiftUI
import UIKit

struct ReadingView: View {
    @ObservedObject var studio: MobileStudio
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage("readingMode") private var mode = ReadingMode.continuous
    @State private var controls = true
    @State private var zoom = 100
    @State private var reset = 0
    @State private var jump = false
    @State private var destination = ""
    @State private var failure: String?
    @State private var sizes: [CGSize] = []
    @State private var position: Int
    private let pages: [MobilePage]
    private let recipe: Recipe

    init(studio: MobileStudio) {
        self.studio = studio
        pages = studio.pages
        recipe = studio.recipe
        _position = State(initialValue: studio.index)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sizes.isEmpty {
                ProgressView("正在准备阅读…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ReadingSurface(
                    pages: pages, recipe: recipe, sizes: sizes, mode: mode, reset: reset,
                    position: $position, zoom: $zoom, step: step
                ) {
                    if !voiceOver { controls.toggle() }
                }
                .id(mode)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("第 \(position + 1) 页，共 \(pages.count) 页")
                .accessibilityHint("上下轻扫翻页")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: step(1)
                    case .decrement: step(-1)
                    @unknown default: break
                    }
                }
            }
            if controls || voiceOver {
                Divider()
                HStack(spacing: 0) {
                    Button("完成") { dismiss() }
                        .frame(minWidth: 48, minHeight: 44).accessibilityIdentifier("readingDone")
                        .keyboardShortcut(.escape, modifiers: [])
                    Spacer(minLength: 0)
                    directionButton(-1)
                    Button {
                        destination = ""
                        jump = true
                    } label: {
                        Text(label)
                            .font(.subheadline.monospacedDigit().weight(.medium))
                            .lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.primary)
                            .frame(minWidth: 56, minHeight: 44)
                    }
                    .accessibilityLabel("跳转到页面")
                    .accessibilityValue(label)
                    .accessibilityIdentifier("readingPosition")
                    .keyboardShortcut("g")
                    directionButton(1)
                    Spacer(minLength: 0)
                    Button {
                        reset += 1
                    } label: {
                        if zoom > 100 {
                            Text("\(zoom)%").font(.caption.monospacedDigit()).lineLimit(1)
                                .minimumScaleFactor(0.7).frame(width: 48, height: 44)
                        } else {
                            Image(systemName: "plus.magnifyingglass").frame(width: 48, height: 44)
                        }
                    }
                    .accessibilityLabel(zoom > 100 ? "还原缩放" : "放大阅读")
                    Menu {
                        ForEach(ReadingMode.allCases, id: \.self) { option in
                            Button {
                                mode = option
                            } label: {
                                Label(option.rawValue, systemImage: mode == option ? "checkmark" : option.symbol)
                            }
                        }
                    } label: {
                        Image(systemName: mode.symbol).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("阅读方式")
                    .accessibilityValue(mode.rawValue)
                }
                .padding(.horizontal, 10).padding(.vertical, 3)
                .background(.regularMaterial)
            }
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .task {
            guard sizes.isEmpty else { return }
            do {
                sizes = try await Self.measure(pages, recipe)
            } catch is CancellationError {} catch { failure = error.localizedDescription }
        }
        .onChange(of: mode) { _ in zoom = 100 }
        .onChange(of: phase) { if $0 == .inactive { savePosition() } }
        .onDisappear(perform: savePosition)
        .alert("跳转到页面", isPresented: $jump) {
            TextField("1 – \(pages.count)", text: $destination).keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("跳转") {
                if let number = Int(destination), (1...pages.count).contains(number) { position = number - 1 }
            }.disabled(!(Int(destination).map { (1...pages.count).contains($0) } ?? false))
        }
    }

    private var label: String {
        let start = position - position % 2
        if mode == .spread && start + 1 < pages.count { return "\(start + 1)–\(start + 2) / \(pages.count)" }
        return "\(position + 1) / \(pages.count)"
    }

    private func directionButton(_ delta: Int) -> some View {
        Button {
            step(delta)
        } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right").frame(width: 44, height: 44)
        }
        .accessibilityLabel(delta < 0 ? "上一页" : "下一页")
        .disabled(mode.neighbor(of: position, step: delta, count: pages.count) == nil)
        .keyboardShortcut(delta < 0 ? .leftArrow : .rightArrow, modifiers: [])
    }

    private func step(_ delta: Int) {
        if let next = mode.neighbor(of: position, step: delta, count: pages.count) { position = next }
    }

    private func savePosition() {
        guard pages.indices.contains(position),
            let i = studio.pages.firstIndex(where: { $0.id == pages[position].id })
        else { return }
        studio.index = i
    }

    private nonisolated static func measure(_ pages: [MobilePage], _ recipe: Recipe) async throws -> [CGSize] {
        try pages.enumerated().map { index, page in
            try Task.checkCancellation()
            return try MobileEngine.size(page, recipe: recipe, index: index)
        }
    }
}

private struct ReadingSurface: UIViewRepresentable {
    let pages: [MobilePage]
    let recipe: Recipe
    let sizes: [CGSize]
    let mode: ReadingMode
    let reset: Int
    @Binding var position: Int
    @Binding var zoom: Int
    let step: (Int) -> Void
    let toggleControls: () -> Void

    func makeUIView(context: Context) -> ReadingScrollView {
        ReadingScrollView(self)
    }

    func updateUIView(_ view: ReadingScrollView, context: Context) { view.update(self) }
}

private final class ReadingScrollView: UIScrollView, UIScrollViewDelegate {
    private var source: ReadingSurface
    private var layout: ReadingLayout?
    private var viewport = CGSize.zero
    private let canvas = UIView()
    private var tiles = [Int: ReadingTile]()
    private var current: Int
    private var updating = false

    init(_ source: ReadingSurface) {
        self.source = source
        current = source.position
        super.init(frame: .zero)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = source.mode == .continuous
        maximumZoomScale = 6
        addSubview(canvas)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(singleTap))
        single.require(toFail: double)
        addGestureRecognizer(double)
        addGestureRecognizer(single)
        if source.mode != .continuous {
            for direction: UISwipeGestureRecognizer.Direction in [.left, .right] {
                let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swipe(_:)))
                swipe.direction = direction
                addGestureRecognizer(swipe)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(_:)") }

    func update(_ new: ReadingSurface) {
        let reset = source.reset != new.reset
        source = new
        guard let layout else { return }
        if new.position != current {
            current = new.position
            if source.mode == .continuous {
                updating = true
                setContentOffset(target(layout), animated: false)
                updating = false
                drawVisible()
            } else if layout.rect(for: current) == nil {
                viewport = .zero
                setNeedsLayout()
            }
        }
        if reset { toggleZoom(at: canvas.convert(CGPoint(x: bounds.midX, y: bounds.midY), from: self)) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !updating, bounds.width > 32, bounds.height > 32 else { return }
        if bounds.size != viewport {
            updating = true
            defer { updating = false }
            let old = viewport
            let oldScale = old == .zero ? 1 : zoomScale
            var anchor: CGPoint?
            if old != .zero, let frame = layout?.rect(for: current) {
                anchor = CGPoint(
                    x: ((bounds.minX + old.width / 2) / oldScale - frame.minX) / frame.width,
                    y: ((bounds.minY + old.height / 2) / oldScale - frame.minY) / frame.height)
            }
            viewport = bounds.size
            let plan = ReadingLayout(viewport: viewport, pages: source.sizes, index: current, mode: source.mode)
            layout = plan
            setZoomScale(1, animated: false)
            canvas.frame = CGRect(origin: .zero, size: plan.size)
            contentSize = plan.size
            setZoomScale(oldScale, animated: false)
            contentOffset = target(plan, anchor: anchor)
            reportZoom()
        }
        drawVisible()
    }

    private func target(_ plan: ReadingLayout, anchor: CGPoint? = nil) -> CGPoint {
        guard let frame = plan.rect(for: current) else { return .zero }
        var offset = CGPoint.zero
        if let anchor {
            offset.x = (frame.minX + anchor.x * frame.width) * zoomScale - bounds.width / 2
            offset.y = (frame.minY + anchor.y * frame.height) * zoomScale - bounds.height / 2
        } else if source.mode == .continuous {
            offset.x = bounds.minX
            offset.y = frame.minY * zoomScale - 10
        }
        return CGPoint(
            x: max(0, min(contentSize.width - bounds.width, offset.x)),
            y: max(0, min(contentSize.height - bounds.height, offset.y)))
    }

    private func drawVisible() {
        guard let layout else { return }
        let visible = canvas.convert(bounds, from: self)
        let range = layout.visible(in: visible.insetBy(dx: 0, dy: -visible.height * 0.18))
        for key in tiles.keys where !range.contains(key) {
            tiles.removeValue(forKey: key)?.removeFromSuperview()
        }
        for index in range {
            guard let rect = layout.rect(for: index) else { continue }
            let tile = tiles[index] ?? ReadingTile()
            if tiles[index] == nil {
                tiles[index] = tile
                canvas.addSubview(tile)
            }
            tile.frame = rect
            tile.display(
                page: source.pages[index], index: index, recipe: source.recipe,
                scale: isZooming ? 1 : zoomScale)
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !updating, !isZooming, source.mode == .continuous, isDragging || isDecelerating,
            let layout
        else { return }
        let y = canvas.convert(bounds, from: self).midY
        let page: Int
        if bounds.minY <= 0 {
            page = 0
        } else if bounds.maxY >= contentSize.height {
            page = source.pages.count - 1
        } else {
            page = layout.nearestPage(to: y)
        }
        if current != page {
            current = page
            source.position = page
        }
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard !updating else { return }
        reportZoom()
        drawVisible()
    }

    private func reportZoom() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.source.zoom = Int((self.zoomScale * 100).rounded())
        }
    }

    @objc private func singleTap() { source.toggleControls() }
    @objc private func doubleTap(_ tap: UITapGestureRecognizer) { toggleZoom(at: tap.location(in: canvas)) }

    private func toggleZoom(at point: CGPoint) {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled)
        } else {
            let w = bounds.width / 2.5
            let h = bounds.height / 2.5
            zoom(to: CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h), animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    @objc private func swipe(_ recognizer: UISwipeGestureRecognizer) {
        source.step(recognizer.direction == .left ? 1 : -1)
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        if gesture is UISwipeGestureRecognizer { return zoomScale <= 1.01 }
        if gesture === panGestureRecognizer && source.mode != .continuous && zoomScale <= 1.01 { return false }
        return super.gestureRecognizerShouldBegin(gesture)
    }
}

private final class ReadingTile: UIImageView {
    private var work: Task<Void, Never>?
    private var resolution: CGFloat = 0
    private let spinner = UIActivityIndicatorView(style: .medium)

    init() {
        super.init(frame: .zero)
        backgroundColor = .white
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.14
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 2)
        addSubview(spinner)
        spinner.startAnimating()
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }
    deinit { work?.cancel() }

    override func layoutSubviews() {
        super.layoutSubviews()
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
        layer.shadowPath = UIBezierPath(rect: bounds).cgPath
    }

    func display(page: MobilePage, index: Int, recipe: Recipe, scale: CGFloat) {
        let desired = max(bounds.width, bounds.height) * traitCollection.displayScale * scale
        let pixels: CGFloat = desired <= 1200 ? 1200 : desired <= 2200 ? 2200 : 3000
        guard resolution < pixels else { return }
        resolution = pixels
        work?.cancel()
        let key = RenderKey(
            pageID: page.id, index: index, rotation: page.rotation,
            ink: page.ink, design: recipe, pixels: pixels)
        work = Task { [weak self] in
            do {
                let image = try await SheetImages.shared.render(page, key: key)
                guard !Task.isCancelled, let self else { return }
                self.spinner.stopAnimating()
                self.contentMode = .scaleToFill
                self.image = image
            } catch {
                guard !Task.isCancelled, let self, self.image == nil else { return }
                self.spinner.stopAnimating()
                self.contentMode = .center
                self.image = UIImage(systemName: "exclamationmark.triangle")
            }
        }
    }
}
