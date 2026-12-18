import AppKit
import PDFKit

@main struct Test {
    static func main() throws {
        let url = URL(fileURLWithPath: "build/fixtures/cid.pdf")
        let ttf = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Arial Unicode.ttf")
        if !FileManager.default.fileExists(atPath: ttf.path) {
            print("SKIP: Arial Unicode not installed")
            return
        }
        let opts = try fontOptions(ttf, match: "/Original")
        let response = try Engine.read(url, "")
        let file = Source(
            url: url, password: "", pages: response.pages!, encrypted: false, signed: false, warning: false,
            stamp: try FileStamp(url))
        let dst = url.deletingLastPathComponent().appendingPathComponent("cid-" + UUID().uuidString + ".pdf")
        _ = try file.changedCopy(options: ["font": opts], target: dst)
        for (artifact, expected) in [("recovered.pdf", "中文"), ("mixed-fixed.pdf", "中A文"), ("rebuilt.pdf", "中文ABC")] {
            let pdf = PDFDocument(url: url.deletingLastPathComponent().appendingPathComponent(artifact))
            guard let text = pdf?.page(at: 0)?.string, text.contains(expected) else {
                throw Problem("PDFKit 未读回 " + artifact)
            }
        }
        print("PASS: native PDFKit finds Chinese and mixed-width text after GBK and TrueType recovery")
        print("CID result", dst.path)
    }
}
