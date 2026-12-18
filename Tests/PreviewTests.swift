import AppKit

@main struct PreviewTests {
    static func main() throws {
        for name in ["Resources/山海手记.pdf", "build/fixtures/旋转.pdf", "build/fixtures/加密.pdf"] {
            let url = URL(fileURLWithPath: name)
            let key = name.contains("加密") ? "studio123" : ""
            let info = try Engine.read(url, key)
            guard let pages = info.pages else { throw Problem(info.error ?? "inspection failure") }
            let renderer = Renderer(
                Source(
                    url: url, password: key, pages: pages, encrypted: !key.isEmpty, signed: false, warning: false,
                    stamp: nil))
            for i in pages.indices {
                guard let image = renderer.raster(i, 1280) else { throw Problem("preview failure") }
                let bitmap = NSBitmapImageRep(cgImage: image)
                if name.hasPrefix("Resources") {
                    let color = bitmap.colorAt(x: 8, y: image.height - 8)!.usingColorSpace(.deviceRGB)!
                    precondition(color.redComponent < 0.6)
                }
                try bitmap.representation(using: .png, properties: [:])!.write(
                    to: URL(fileURLWithPath: "build/fixtures/\(url.lastPathComponent)-\(i).png"))
            }
        }
        print("PASS: full-bleed 1280px raster, AES preview, rotated documents")
    }
}
