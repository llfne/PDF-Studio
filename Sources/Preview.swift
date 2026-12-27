import PDFKit
import SwiftUI

// All accesses to the Core Graphics document are serialized off the UI thread.
final class Renderer {
    let queue = OperationQueue()
    let source: Source
    var anchor = 0
    private let includeAnnotations: Bool
    private var annotated: PDFDocument?
    var pdf: CGPDFDocument? { didSet { if pdf == nil { annotated = nil } } }
    init(_ file: Source, includeAnnotations: Bool = false) {
        self.includeAnnotations = includeAnnotations
        source = file
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
    }
    func raster(_ i: Int, _ pixels: Int) -> CGImage? {
        guard source.pages.indices.contains(i), pixels > 0 else { return nil }
        if pdf == nil {
            pdf = CGPDFDocument(source.url as CFURL)
            if let pdf, !pdf.isUnlocked { _ = source.password.withCString { pdf.unlockWithPassword($0) } }
        }
        guard let pdf, pdf.isUnlocked, let page = pdf.page(at: i + 1) else { return nil }
        let s = source.pages[i]
        let k = Double(pixels) / max(s.width, s.height)
        let w = max(1, Int(round(s.width * k)))
        let h = max(1, Int(round(s.height * k)))
        guard
            let c = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fill(rect)
        c.interpolationQuality = .high
        // Use the exact same visible bounds as the writer, including inherited
        // boxes, nonzero origins and display rotation. Match every backing pixel.
        c.scaleBy(
            x: Double(w) / (s.rotation % 180 == 0 ? s.w : s.h), y: Double(h) / (s.rotation % 180 == 0 ? s.h : s.w))
        switch s.rotation {
        case 90:
            c.translateBy(x: 0, y: s.w)
            c.rotate(by: -.pi / 2)
        case 180:
            c.translateBy(x: s.w, y: s.h)
            c.rotate(by: .pi)
        case 270:
            c.translateBy(x: s.h, y: 0)
            c.rotate(by: .pi / 2)
        default: break
        }
        c.translateBy(x: -s.x, y: -s.y)
        c.drawPDFPage(page)
        // Keep OCR, pixel analysis and redaction on the original content stream.
        if includeAnnotations, let dictionary = page.dictionary {
            var array: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(dictionary, "Annots", &array), let array, CGPDFArrayGetCount(array) > 0 {
                if annotated == nil {
                    annotated = PDFDocument(url: source.url)
                    if annotated?.isLocked == true { _ = annotated?.unlock(withPassword: source.password) }
                }
                for annotation in annotated?.page(at: i)?.annotations ?? [] where annotation.shouldDisplay {
                    c.saveGState()
                    annotation.draw(with: .cropBox, in: c)
                    c.restoreGState()
                }
            }
        }
        return c.makeImage()
    }
}

private struct Sheet {
    var area, original, final: CGRect
}
final class PaperCanvas: NSView {
    override var isFlipped: Bool { true }
    private var sheets = [Sheet]()
    private var renderer: Renderer?
    private var cache = NSCache<NSNumber, CGImage>()
    private var pending = [Int: Operation]()
    private var failed = Set<Int>()
    private var previousSize = CGSize.zero
    private var recipe = Recipe(), mode = ViewMode.guides, zoom = 1.0, widthFit = false
    private var jump: Jump?
    private var changing = false
    private var visibleIndex = 0
    var reported: Int?
    var report: ((Int, UUID) -> Void)?
    var pinch: ((CGFloat) -> Void)?
    var options = Preferences()
    var position = 0.5
    var epoch = 0
    weak var studio: Studio?
    private var drag: (side: Int, index: Int, start: CGPoint, initial: Double, scale: Double)?
    private var indicator: String?
    func configure(_ prefs: Preferences, _ epoch: Int, _ split: Double) {
        if prefs != options || split != position || self.epoch != epoch {
            if self.epoch != epoch || prefs.quality != options.quality || prefs.economical != options.economical {
                cache.removeAllObjects()
                pending.values.forEach { $0.cancel() }
                pending.removeAll()
            }
            options = prefs
            position = split
            self.epoch = epoch
            cache.totalCostLimit = (prefs.economical ? 48 : prefs.cacheMB) * 1024 * 1024
            scrolled()
            needsDisplay = true
        }
    }
    override func mouseDown(with event: NSEvent) {
        guard !sheets.isEmpty, let f = renderer?.source, let studio, studio.busy.isEmpty else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let index = first(pt.y)
        let b = sheets[index].final
        if mode == .compare {
            drag = (4, index, pt, 0, 1)
            mouseDragged(with: event)
            return
        }
        guard mode == .guides, let r = try? recipe.compile(), r.paper == nil, r.matches(index + 1),
            b.insetBy(dx: -12, dy: -12).contains(pt)
        else { return }
        let edges = [abs(pt.x - b.minX), abs(pt.y - b.minY), abs(pt.x - b.maxX), abs(pt.y - b.maxY)]
        guard let edge = edges.indices.min(by: { edges[$0] < edges[$1] }), edges[edge] <= 11 else { return }
        let p = f.pages[index]
        let m = r.margins(p, index + 1)
        let start = [m.left, m.top, m.right, m.bottom][edge]
        drag = (edge, index, event.locationInWindow, start, sheets[index].original.width / p.width)
        studio.editingSlider(true)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let d = drag, let studio, sheets.indices.contains(d.index) else { return }
        if d.side == 4 {
            let b = sheets[d.index].area
            studio.comparePosition = max(
                0, min(1, (convert(event.locationInWindow, from: nil).x - b.minX) / b.width))
            return
        }
        let dx = event.locationInWindow.x - d.start.x
        let dy = event.locationInWindow.y - d.start.y
        let n = d.initial + [-dx, dy, dx, -dy][d.side] / d.scale
        let snap = options.sticky && !event.modifierFlags.contains(.option)
        let mm = snap ? n.rounded() : (n * 10).rounded() / 10
        indicator =
            ["左", "上", "右", "下"][d.side] + "  " + decimal(mm / options.unit.divisor, options.decimals) + " "
            + options.unit.rawValue
        studio.dragEdge(index: d.side, page: d.index, millimetres: mm, all: event.modifierFlags.contains(.shift))
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        if let d = drag, d.side != 4 { studio?.editingSlider(false) }
        drag = nil
        indicator = nil
        needsDisplay = true
    }
    override func resetCursorRects() {
        guard mode == .guides, recipe.paper == nil else { return }
        for s in sheets where s.area.intersects(visibleRect) {
            for x in [s.final.minX, s.final.maxX] {
                addCursorRect(
                    CGRect(x: x - 6, y: s.final.minY, width: 12, height: s.final.height), cursor: .resizeLeftRight)
            }
            for y in [s.final.minY, s.final.maxY] {
                addCursorRect(
                    CGRect(x: s.final.minX, y: y - 6, width: s.final.width, height: 12), cursor: .resizeUpDown)
            }
        }
    }
    private func controls(_ c: CGContext, _ s: Sheet, _ i: Int) {
        let b = s.final
        let accent = NSColor(options.tint).cgColor
        if mode == .guides, recipe.paper == nil, let rule = try? recipe.compile(), rule.matches(i + 1) {
            c.setFillColor(accent)
            for p in [
                CGPoint(x: b.midX, y: b.minY), CGPoint(x: b.midX, y: b.maxY), CGPoint(x: b.minX, y: b.midY),
                CGPoint(x: b.maxX, y: b.midY),
            ] {
                c.fillEllipse(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
            }
            if let indicator, drag?.index == i {
                let rect = CGRect(x: b.midX - 47, y: b.midY - 14, width: 94, height: 28)
                NSColor.black.withAlphaComponent(0.82).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
                (indicator as NSString).draw(
                    at: CGPoint(x: rect.minX + 10, y: rect.minY + 6),
                    withAttributes: [.foregroundColor: NSColor.white])
            }
            if options.ruler, let spec = renderer?.source.pages[i] {
                let scale = s.original.width / spec.width
                let step = max(10, ceil(32 / scale / 10) * 10)
                c.setStrokeColor(NSColor.secondaryLabelColor.cgColor)
                c.setLineWidth(1)
                for t in stride(from: 0.0, to: b.width / scale, by: step) {
                    let x = b.minX + t * scale
                    c.move(to: CGPoint(x: x, y: b.minY - 6))
                    c.addLine(to: CGPoint(x: x, y: b.minY - 2))
                    (decimal(t, 0) as NSString).draw(
                        at: CGPoint(x: x - 3, y: b.minY - 20),
                        withAttributes: [
                            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor,
                        ])
                }
                for t in stride(from: 0.0, to: b.height / scale, by: step) {
                    let y = b.minY + t * scale
                    c.move(to: CGPoint(x: b.minX - 7, y: y))
                    c.addLine(to: CGPoint(x: b.minX - 2, y: y))
                    (decimal(t, 0) as NSString).draw(
                        at: CGPoint(x: b.minX - 26, y: y - 6),
                        withAttributes: [
                            .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.secondaryLabelColor,
                        ])
                }
                c.strokePath()
            }
        }
        if mode == .compare {
            let x = s.area.minX + s.area.width * position
            c.setFillColor(accent)
            c.fill(CGRect(x: x - 1, y: s.area.minY, width: 2, height: s.area.height))
            c.fillEllipse(in: CGRect(x: x - 6, y: s.area.midY - 6, width: 12, height: 12))
        }
    }
    override func magnify(with event: NSEvent) { pinch?(event.magnification) }
    func attach(_ scroll: NSScrollView) {
        cache.totalCostLimit = 156 * 1024 * 1024
        let clip = scroll.contentView
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
        NotificationCenter.default.addObserver(
            self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: clip)
    }
    @objc private func resized() {
        if !changing && previousSize != enclosingScrollView?.contentSize { layoutPages(nil) }
    }
    func refresh(_ file: Source, _ recipe: Recipe, _ mode: ViewMode, _ zoom: Double, _ fit: Bool, _ jump: Jump) {
        let reset = renderer?.source.contentID != file.contentID
        let rebuild = reset || recipe != self.recipe || mode != self.mode || zoom != self.zoom || fit != widthFit
        if reset {
            renderer?.queue.cancelAllOperations()
            renderer = Renderer(file, includeAnnotations: true)
            cache.removeAllObjects()
            pending.removeAll()
            failed.removeAll()
            reported = nil
        }
        self.recipe = recipe
        self.mode = mode
        self.zoom = zoom
        widthFit = fit
        let target = reset ? jump.index : (jump != self.jump ? jump.index : nil)
        self.jump = jump
        if rebuild {
            layoutPages(target)
        } else if let target, sheets.indices.contains(target), let scroll = enclosingScrollView {
            let box = sheets[target].area
            let size = scroll.contentSize
            let y = box.height > size.height ? box.minY - 26 : box.midY - size.height / 2
            scroll.contentView.scroll(
                to: CGPoint(x: scroll.contentView.bounds.minX, y: min(frame.height - size.height, max(0, y))))
            scroll.reflectScrolledClipView(scroll.contentView)
            scrolled()
        }
    }
    private func layoutPages(_ target: Int?) {
        guard let scroll = enclosingScrollView, let source = renderer?.source, !changing else { return }
        let size = scroll.contentSize
        guard size.width > 60, size.height > 60 else { return }
        changing = true
        previousSize = size
        let old = scroll.contentView.bounds
        let index = min(max(0, target ?? visibleIndex), source.pages.count - 1)
        var fx = 0.5
        var fy = 0.5
        if target == nil && sheets.indices.contains(index) {
            let rect = sheets[index].area
            fx = min(1, max(0, (old.midX - rect.minX) / rect.width))
            fy = min(1, max(0, (old.midY - rect.minY) / rect.height))
        }
        let r = try? recipe.compile()
        var y = 26.0
        var widest = size.width
        sheets = source.pages.enumerated().map { i, p in
            var m = r?.margins(p, i + 1) ?? Margins()
            if mode == .original || r?.validate(p, i + 1) != nil { m = Margins() }
            let orig = CGRect(x: 0, y: 0, width: p.width, height: p.height)
            let out = CGRect(
                x: -m.left, y: -m.top, width: p.width + m.left + m.right, height: p.height + m.top + m.bottom)
            let bounds = mode == .final ? out : orig.union(out)
            let k = min(
                32000 / max(bounds.width, bounds.height),
                zoom
                    * min(
                        (size.width - 56) / bounds.width, widthFit ? .infinity : (size.height - 52) / bounds.height
                    ))
            let area = CGRect(x: 0, y: y, width: bounds.width * k, height: bounds.height * k)
            widest = max(widest, area.width + 56)
            func scaled(_ b: CGRect) -> CGRect {
                CGRect(
                    x: (b.minX - bounds.minX) * k, y: y + (b.minY - bounds.minY) * k, width: b.width * k,
                    height: b.height * k)
            }
            let item = Sheet(area: area, original: scaled(orig), final: scaled(out))
            y += area.height + 32
            return item
        }
        let padding = max(0, (size.height - sheets[0].area.height) / 2 - 26)
        let tail = max(0, (size.height - sheets[sheets.count - 1].area.height) / 2 - 26)
        y += padding + tail
        for i in sheets.indices {
            sheets[i].area.origin.y += padding
            sheets[i].original.origin.y += padding
            sheets[i].final.origin.y += padding
            let shift = (widest - sheets[i].area.width) / 2
            sheets[i].area.origin.x = shift
            sheets[i].original.origin.x += shift
            sheets[i].final.origin.x += shift
        }
        setFrameSize(NSSize(width: widest, height: max(y - 6, size.height)))
        let b = sheets[index].area
        let top = target != nil && b.height > size.height ? b.minY - 26 : b.minY + fy * b.height - size.height / 2
        let left = target != nil && b.width > size.width ? 0 : b.minX + fx * b.width - size.width / 2
        scroll.contentView.scroll(
            to: CGPoint(
                x: max(0, min(frame.width - size.width, left)), y: max(0, min(frame.height - size.height, top))))
        scroll.reflectScrolledClipView(scroll.contentView)
        changing = false
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        scrolled()
    }
    private func first(_ y: CGFloat) -> Int {
        var lo = 0
        var hi = sheets.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sheets[mid].area.maxY + 16 < y { lo = mid + 1 } else { hi = mid }
        }
        return min(lo, max(0, sheets.count - 1))
    }
    @objc private func scrolled() {
        guard !changing, !sheets.isEmpty, let renderer else { return }
        let rect = visibleRect
        visibleIndex = first(rect.midY)
        if reported != visibleIndex {
            reported = visibleIndex
            report?(visibleIndex, renderer.source.contentID)
        }
        let range = max(0, first(rect.minY) - 1)...min(sheets.count - 1, first(rect.maxY) + 1)
        // Long scroll sessions otherwise retain Core Graphics page resources.
        if pending.isEmpty && abs(visibleIndex - renderer.anchor) >= 64 {
            renderer.anchor = visibleIndex
            renderer.queue.addOperation { [weak renderer] in renderer?.pdf = nil }
        }
        for i in Array(pending.keys) where !range.contains(i) { pending.removeValue(forKey: i)?.cancel() }
        for i in range.sorted(by: { abs($0 - visibleIndex) < abs($1 - visibleIndex) }) {
            let b = sheets[i].original
            let cap = options.economical ? 1536.0 : [2048.0, 4096.0, 6144.0][options.quality]
            let limit = i == visibleIndex ? cap : min(cap, sheets[i].area.intersects(rect) ? 2560.0 : 1280.0)
            let pixels = Int(
                min(
                    limit,
                    max(768, ceil(max(b.width, b.height) * max(2, window?.backingScaleFactor ?? 2) / 256) * 256)))
            if pending[i] != nil || failed.contains(i) { continue }
            if let img = cache.object(forKey: NSNumber(value: i)), max(img.width, img.height) >= pixels {
                continue
            }
            let operation = BlockOperation()
            operation.queuePriority = i == visibleIndex ? .veryHigh : .normal
            operation.addExecutionBlock { [weak self, weak operation, weak renderer] in
                guard let op = operation, !op.isCancelled, let renderer else { return }
                let image = autoreleasepool { renderer.raster(i, pixels) }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.pending[i] === op, !op.isCancelled else { return }
                    self.pending[i] = nil
                    if let image {
                        self.cache.setObject(
                            image, forKey: NSNumber(value: i), cost: image.bytesPerRow * image.height)
                    } else {
                        self.failed.insert(i)
                    }
                    self.setNeedsDisplay(self.sheets[i].area)
                    if i == self.visibleIndex && pixels < Int(cap) && image != nil { self.scrolled() }
                }
            }
            pending[i] = operation
            renderer.queue.addOperation(operation)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard !sheets.isEmpty, let c = NSGraphicsContext.current?.cgContext else { return }
        for i in first(dirtyRect.minY - 16)...first(dirtyRect.maxY + 16) {
            let s = sheets[i]
            c.saveGState()
            if options.shadow {
                c.setShadow(
                    offset: CGSize(width: 0, height: -2), blur: 10,
                    color: NSColor.black.withAlphaComponent(0.18).cgColor)
            }
            c.setFillColor(NSColor.white.cgColor)
            c.fill(s.area)
            if options.outline {
                c.setStrokeColor(NSColor.separatorColor.cgColor)
                c.stroke(s.area)
            }
            c.restoreGState()
            c.saveGState()
            c.clip(to: s.area)
            if let img = cache.object(forKey: NSNumber(value: i)) {
                c.saveGState()
                c.translateBy(x: s.original.minX, y: s.original.maxY)
                c.scaleBy(x: 1, y: -1)
                c.interpolationQuality = .high
                c.draw(img, in: CGRect(origin: .zero, size: s.original.size))
                c.restoreGState()
            } else {
                let text = failed.contains(i) ? "系统无法预览此页" : "正在载入…"
                (text as NSString).draw(
                    at: NSPoint(x: s.area.midX - 35, y: s.area.midY),
                    withAttributes: [.foregroundColor: NSColor.gray])
            }
            if mode == .compare {
                let divider = s.area.width * position
                c.saveGState()
                for (clip, keep) in [
                    (CGRect(x: s.area.minX, y: s.area.minY, width: divider, height: s.area.height), s.original),
                    (
                        CGRect(
                            x: s.area.minX + divider, y: s.area.minY, width: s.area.width - divider,
                            height: s.area.height), s.final
                    ),
                ] {
                    c.saveGState()
                    c.clip(to: clip)
                    c.setFillColor(NSColor(options.background).cgColor)
                    c.addRect(s.area)
                    c.addRect(keep)
                    c.fillPath(using: .evenOdd)
                    c.restoreGState()
                }
                c.restoreGState()
                c.clip(
                    to: CGRect(
                        x: s.area.minX + divider, y: s.area.minY, width: s.area.width - divider,
                        height: s.area.height))
                c.addRect(s.final)
                c.addRect(s.original.intersection(s.final))
                c.setFillColor(NSColor.white.cgColor)
                c.fillPath(using: .evenOdd)
            }
            if mode != .original, let note = recipe.note, note.active, let p = renderer?.source.pages[i],
                s.original != s.final
            {
                let k = s.original.width / p.width
                c.saveGState()
                c.translateBy(x: s.final.minX, y: s.final.minY)
                c.scaleBy(x: k, y: k)
                note.draw(
                    c, size: CGSize(width: s.final.width / k, height: s.final.height / k),
                    original: CGRect(
                        x: (s.original.minX - s.final.minX) / k, y: (s.original.minY - s.final.minY) / k,
                        width: p.width, height: p.height))
                c.restoreGState()
            }
            if mode == .guides && s.original != s.final {
                func shade(_ a: CGRect, _ b: CGRect, _ color: NSColor) {
                    c.setFillColor(color.cgColor)
                    c.addRect(a)
                    c.addRect(a.intersection(b))
                    c.fillPath(using: .evenOdd)
                }
                if recipe.note?.active != true {
                    shade(s.final, s.original, NSColor(options.tint).withAlphaComponent(0.1))
                }
                shade(s.original, s.final, NSColor.systemRed.withAlphaComponent(0.30))
                c.setStrokeColor(NSColor(options.tint).cgColor)
                c.setLineWidth(2)
                c.stroke(s.final.insetBy(dx: 0.6, dy: 0.6))
                c.setLineDash(phase: 0, lengths: [5, 4])
                c.setLineWidth(1)
                c.setStrokeColor(NSColor.darkGray.withAlphaComponent(0.7).cgColor)
                c.stroke(s.original)
            }
            c.restoreGState()
            c.saveGState()
            controls(c, s, i)
            c.restoreGState()
        }
    }
}
struct Preview: NSViewRepresentable {
    @ObservedObject var model: Studio
    let source: Source
    var reference = false
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        let canvas = PaperCanvas()
        scroll.documentView = canvas
        canvas.attach(scroll)
        canvas.studio = model
        if !reference {
            canvas.report = { [weak model, weak canvas] index, id in

                DispatchQueue.main.async { [weak canvas] in
                    if canvas?.reported == index && model?.current?.contentID == id && model?.page != index {
                        model?.page = index
                    }
                }
            }
        }
        canvas.pinch = { [weak model] d in if let model { model.zoom = min(6, max(0.35, model.zoom * (1 + d))) } }
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let canvas = scroll.documentView as? PaperCanvas else { return }
        canvas.configure(model.prefs, model.cacheEpoch, model.comparePosition)
        let mode: ViewMode =
            reference || model.peeking
            ? .original : (model.viewMode == .compare && model.sideBySide ? .final : model.viewMode)
        var jump = model.jump
        if reference { jump = Jump(index: model.number) }
        canvas.refresh(source, model.recipe, mode, model.zoom, model.fitWidth, jump)
    }
}
