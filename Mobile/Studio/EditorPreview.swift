import SwiftUI
import UIKit

struct RenderKey: Equatable {
    let pageID: UUID
    let index: Int
    let rotation: Int
    let ink: Data?
    let design: Recipe
    let pixels: CGFloat
}

// Keep only the newest rendering per page at each size. Check the complete
// design (including parity and ink) before reusing a cached thumbnail.
private final class CachedSheet {
    let key: RenderKey
    let image: UIImage
    init(_ key: RenderKey, _ image: UIImage) {
        self.key = key
        self.image = image
    }
}

actor SheetImages {
    static let shared = SheetImages()
    private let cache = NSCache<NSString, CachedSheet>()
    init() {
        cache.totalCostLimit = 48 * 1024 * 1024
        cache.countLimit = 65
    }

    func discardCachedImages() { cache.removeAllObjects() }

    func render(_ page: MobilePage, key: RenderKey) throws -> UIImage {
        try Task.checkCancellation()
        let cacheID = "\(page.id)-\(key.pixels)" as NSString
        if let hit = cache.object(forKey: cacheID), hit.key == key { return hit.image }
        let image = try autoreleasepool {
            try MobileEngine.preview(page, recipe: key.design, index: key.index, maxPixel: key.pixels)
        }
        try Task.checkCancellation()
        if let bitmap = image.cgImage {
            cache.setObject(CachedSheet(key, image), forKey: cacheID, cost: bitmap.bytesPerRow * bitmap.height)
        }
        return image
    }
}

struct EditorPreview: View {
    let page: MobilePage
    let index: Int
    let recipe: Recipe
    var pixels: CGFloat = 240
    var zoomable = false
    var swipe: (Int) -> Void = { _ in }

    var resetZoom: Int = 0
    var zoomChanged: (Int) -> Void = { _ in }

    @State private var sheet: CachedSheet?
    @State private var failure: String?

    var body: some View {
        let key = RenderKey(
            pageID: page.id, index: index, rotation: page.rotation, ink: page.ink, design: recipe, pixels: pixels)
        ZStack {
            if let sheet, sheet.key.pageID == key.pageID, sheet.key == key || (zoomable && failure == nil) {
                if zoomable {
                    ZoomedSheet(sheet: sheet, swipe: swipe, reset: resetZoom, report: zoomChanged)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("第 \(index + 1) 页，\(page.name)")
                        .accessibilityIdentifier("editorCanvas")
                        .accessibilityHint("双击放大，左右轻扫翻页")
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: swipe(1)
                            case .decrement: swipe(-1)
                            @unknown default: break
                            }
                        }
                } else {
                    Image(uiImage: sheet.image).resizable().scaledToFit()
                        .shadow(color: .black.opacity(0.14), radius: 3, y: 2)
                        .accessibilityHidden(true)
                }
            } else if let failure {
                if zoomable {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.secondary).padding()
                } else {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A lazy stack can retain the state of off-screen cells indefinitely.
        // Keep only bounded NSCache entries when a thumbnail leaves the screen.
        .onDisappear { if !zoomable { sheet = nil } }
        .task(id: key, priority: zoomable ? .userInitiated : .utility) {
            failure = nil
            do {
                let image = try await SheetImages.shared.render(page, key: key)
                try Task.checkCancellation()
                sheet = CachedSheet(key, image)
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}

private struct ZoomedSheet: UIViewRepresentable {
    let sheet: CachedSheet
    let swipe: (Int) -> Void
    let reset: Int
    let report: (Int) -> Void

    func makeUIView(context: Context) -> PaperScrollView {
        let view = PaperScrollView()
        view.reset = reset
        return view
    }
    func updateUIView(_ scroll: PaperScrollView, context: Context) {
        scroll.swipe = swipe
        scroll.report = report
        scroll.display(sheet)
        if scroll.reset != reset {
            scroll.reset = reset
            scroll.setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }
}

private final class PaperScrollView: UIScrollView, UIScrollViewDelegate {
    private let paper = UIImageView()
    private var previousSize = CGSize.zero
    private var previous: RenderKey?
    var report: (Int) -> Void = { _ in }
    var reset = 0
    var swipe: (Int) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        contentInsetAdjustmentBehavior = .never
        delegate = self
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        maximumZoomScale = 6
        paper.layer.shadowColor = UIColor.black.cgColor
        paper.layer.shadowOffset = CGSize(width: 0, height: 5)
        paper.layer.shadowOpacity = 0.18
        paper.layer.shadowRadius = 9
        addSubview(paper)
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
        for direction: UISwipeGestureRecognizer.Direction in [.left, .right] {
            let gesture = UISwipeGestureRecognizer(target: self, action: #selector(handledSwipe(_:)))
            gesture.direction = direction
            addGestureRecognizer(gesture)
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    func display(_ sheet: CachedSheet) {
        guard paper.image !== sheet.image else { return }
        let old = previous
        previous = sheet.key
        paper.image = sheet.image
        // A sharper render after a user zoom must never reset that zoom.
        if old?.design == sheet.key.design && old?.rotation == sheet.key.rotation { return }
        previousSize = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image = paper.image, bounds.width > 36, bounds.height > 36 else { return }
        if bounds.size != previousSize {
            let oldScale = previousSize == .zero ? 1 : zoomScale
            let oldCenter = paper.convert(
                CGPoint(
                    x: bounds.minX + previousSize.width / 2,
                    y: bounds.minY + previousSize.height / 2), from: self)
            let fraction = CGPoint(
                x: oldCenter.x / max(1, paper.bounds.width),
                y: oldCenter.y / max(1, paper.bounds.height))
            previousSize = bounds.size
            setZoomScale(1, animated: false)
            let inset: CGFloat = bounds.width > 550 ? 30 : 17
            let scale = min(
                (bounds.width - 2 * inset) / image.size.width, (bounds.height - 2 * inset) / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            paper.frame = CGRect(origin: .zero, size: size)
            paper.layer.shadowPath = UIBezierPath(rect: paper.bounds).cgPath
            contentSize = size
            setZoomScale(oldScale, animated: false)
            contentOffset = CGPoint(
                x: max(
                    0, min(contentSize.width - bounds.width, fraction.x * contentSize.width - bounds.width / 2)),
                y: max(
                    0, min(contentSize.height - bounds.height, fraction.y * contentSize.height - bounds.height / 2)
                ))
            reportScale()
        }
        centerPage()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { paper }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPage() }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        reportScale()
    }

    private func reportScale() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.report(Int((self.zoomScale * 100).rounded()))
        }
    }

    private func centerPage() {
        paper.center = CGPoint(
            x: max(bounds.width, paper.frame.width) / 2, y: max(bounds.height, paper.frame.height) / 2)
    }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled)
        } else {
            let p = tap.location(in: paper)
            let w = bounds.width / 2.5
            let h = bounds.height / 2.5
            zoom(
                to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h),
                animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    @objc private func handledSwipe(_ recognizer: UISwipeGestureRecognizer) {
        guard zoomScale <= 1.01 else { return }
        swipe(recognizer.direction == .left ? 1 : -1)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UISwipeGestureRecognizer { return zoomScale <= 1.01 }
        if gestureRecognizer === panGestureRecognizer && zoomScale <= 1.01 { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}
