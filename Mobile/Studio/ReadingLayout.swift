import CoreGraphics

enum ReadingMode: String, CaseIterable {
    case single = "单页"
    case continuous = "连续滚动"
    case spread = "双页"

    var symbol: String {
        switch self {
        case .single: return "doc"
        case .continuous: return "rectangle.portrait.on.rectangle.portrait"
        case .spread: return "book"
        }
    }

    func neighbor(of page: Int, step: Int, count: Int) -> Int? {
        let next = self == .spread ? (page / 2 + step) * 2 : page + step
        return (0..<count).contains(next) ? next : nil
    }
}

// All rectangles are in unzoomed canvas points. Continuous scrolling keeps only
// geometry for distant pages, never their decoded bitmaps or UIKit views.
struct ReadingLayout {
    let first: Int
    let frames: [CGRect]
    let size: CGSize

    init(viewport: CGSize, pages: [CGSize], index: Int, mode: ReadingMode) {
        let gap: CGFloat = viewport.width >= 600 ? 18 : 10
        let available = max(1, viewport.width - gap * 2)
        guard pages.indices.contains(index) else {
            first = 0
            frames = []
            size = viewport
            return
        }
        if mode == .continuous {
            first = 0
            var y = gap
            var rows: [CGRect] = []
            rows.reserveCapacity(pages.count)
            for page in pages {
                // Cap panoramic scans so a malformed narrow page cannot cause
                // enormous offsets or completely disappear from the viewport.
                let scale = min(available / page.width, 4 * viewport.height / page.height)
                let frame = CGRect(
                    x: (viewport.width - page.width * scale) / 2, y: y,
                    width: page.width * scale, height: page.height * scale)
                rows.append(frame)
                y += max(44, frame.height) + gap
            }
            let height = max(viewport.height, y)
            frames = y < height ? rows.map { $0.offsetBy(dx: 0, dy: (height - y) / 2) } : rows
            size = CGSize(width: viewport.width, height: height)
        } else {
            let two = mode == .spread
            let start = two ? index - index % 2 : index
            let end = min(pages.count, start + (two ? 2 : 1))
            let group = pages[start..<end]
            let width = group.reduce(CGFloat.zero) { $0 + $1.width }
            let height = group.map(\.height).max() ?? 1
            let gutter = group.count == 2 ? gap : 0
            let ratio = min(max(1, available - gutter) / width, max(1, viewport.height - 2 * gap) / height)
            var x = (viewport.width - width * ratio - gutter) / 2
            frames = group.map { page in
                defer { x += page.width * ratio + gap }
                return CGRect(
                    x: x, y: (viewport.height - page.height * ratio) / 2,
                    width: page.width * ratio, height: page.height * ratio)
            }
            first = start
            size = viewport
        }
    }

    func rect(for index: Int) -> CGRect? {
        guard frames.indices.contains(index - first) else { return nil }
        return frames[index - first]
    }

    // First frame whose bottom reaches y. Continuous frames are monotonically ordered.
    private func lowerBound(_ y: CGFloat) -> Int {
        var low = 0
        var high = frames.count
        while low < high {
            let middle = low + (high - low) / 2
            if frames[middle].maxY < y { low = middle + 1 } else { high = middle }
        }
        return low
    }

    func nearestPage(to y: CGFloat) -> Int {
        let i = lowerBound(y)
        guard i > 0 else { return first }
        if i == frames.count || y - frames[i - 1].maxY < frames[i].minY - y { return first + i - 1 }
        return first + i
    }

    func visible(in bounds: CGRect) -> Range<Int> {
        if frames.count <= 2 { return first..<(first + frames.count) }
        let start = lowerBound(bounds.minY)
        var end = start
        while end < frames.count && frames[end].minY <= bounds.maxY { end += 1 }
        return (first + start)..<(first + end)
    }
}
