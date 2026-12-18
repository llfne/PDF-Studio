import AppKit
import Foundation

@main struct Tests {
    static func main() throws {
        let folder = URL(fileURLWithPath: "build/fixtures/media-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        print("media folder", folder.path)
        let url = URL(fileURLWithPath: "build/fixtures/原始.pdf")
        let response = try Engine.read(url, "")
        let src = Source(
            url: url, password: "", pages: response.pages!, encrypted: false, signed: false, warning: false,
            stamp: try FileStamp(url), details: response.details!)
        let extracted = try Media.extract(src, order: [1, 2, 3, 4], folder: folder) { _ in }
        print(extracted)
        precondition(extracted.contains("1 张独立"))
        for name in ["tint", "soft", "jpeg"] {
            let testURL = url.deletingLastPathComponent().appendingPathComponent(name + ".pdf")
            let test = Source(
                url: testURL, password: "", pages: try Engine.read(testURL, "").pages!, encrypted: false,
                signed: false, warning: false, stamp: try FileStamp(testURL))
            let msg = try Media.extract(test, order: [1], folder: folder) { _ in }
            print(name, msg)
            guard msg.contains("1 张独立") && msg.contains("跳过 0") else { throw Problem(msg) }
        }
        let count = try Media.render(src, order: [1, 3], folder: folder, dpi: 144, ext: "png") { _ in }
        precondition(count == 2)
        let first = folder.appendingPathComponent("原始_0001.png")
        let scan = folder.appendingPathComponent("scan.pdf")
        try imagePDF([first], widthMM: 144).write(to: scan)
        let pages = try Engine.read(scan, "").pages!
        precondition(abs(pages[0].width - 144) < 0.01)
        let imageFile = Source(
            url: scan, password: "", pages: pages, encrypted: false, signed: false, warning: false,
            stamp: try FileStamp(scan))
        let fontURL = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Arial.ttf")
        if FileManager.default.fileExists(atPath: fontURL.path) {
            let opts = try fontOptions(fontURL, match: "/Helvetica")
            _ = try src.changedCopy(options: ["font": opts], target: folder.appendingPathComponent("font.pdf"))
        }
        print("PASS: extract/PNG/images to PDF/font")
        let overlay = folder.appendingPathComponent("layer.pdf")
        let result = try Media.ocr(imageFile, selection: [1], layer: overlay) { _ in }
        print("OCR", result)
        if result.isEmpty { throw Problem("missing OCR text") }
        _ = try imageFile.changedCopy(
            options: ["ocr": overlay.path], target: folder.appendingPathComponent("search.pdf"))
        print("PASS: OCR")
    }
}
