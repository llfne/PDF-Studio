import Foundation
import PDFKit

@main struct LegacyTests {
    static func folderURL(_ url: URL, _ name: String) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(name + UUID().uuidString + ".pdf")
    }
    static func inputSource(_ url: URL, _ info: Response) throws -> Source {
        Source(
            url: url, password: "", pages: info.pages!, encrypted: false, signed: false, warning: false,
            stamp: try FileStamp(url))
    }
    static func main() throws {
        let xml = Data(
            """
            <?xml version="1.0" encoding="UTF-8"?>
            <PDF信息 程序版本="0.3.3">
            <度量单位 单位="毫米"/>
            <文档信息 标题="图集" 作者="工作室" 关键字="旧档"/>
            <阅读器设定 显示文档标题="是" 阅读方向="从右到左" 初始模式="显示文档书签" 页面布局="双页连续"/>
            <页码样式><样式 实际页码="1" 样式="小写罗马数字"/><样式 实际页码="3" 样式="数字" 起始页码="7" 页码前缀="P"/></页码样式>
            <页面设置><页面 页码范围="1-2" 页面边框="0 0 210 297" 截取边框="0 0 190 280" 旋转角度="90"/></页面设置>
            <文档书签>
            <书签 文本="一" 页码="1" 动作="转到页面" 默认打开="否" 样式="粗斜体" 显示方式="坐标缩放" 左="25.4" 上="保持不变" 比例="1.25" 红="1" 绿="0" 蓝="0.5">
            <书签 文本="二" 页码="3" 动作="转到页面" 显示方式="适合区域" 左="0" 下="0" 右="25.4" 上="50.8"/></书签>
            <书签 文本="网址" 动作="打开网址" 路径="https://example.org"/>
            <书签 文本="脚本" 动作="执行脚本"/>
            </文档书签>
            <页面链接><链接 页码="2" 左="5" 下="10" 右="25" 上="15"><链接动作 动作="转到页面" 页码="4"/></链接></页面链接>
            </PDF信息>
            """.utf8)
        let doc = try readLegacy(xml, count: 4)
        let rows = doc.rows!
        precondition(
            rows.count == 4 && rows[0].closed && rows[0].color == "FF0080" && rows[0].bold && rows[0].italic)
        precondition(abs(rows[0].args![0]! - 72) < 1e-6 && rows[0].args![1] == nil && rows[0].args![2] == 1.25)
        precondition(rows[1].level == 1 && rows[1].kind == "/FitR" && abs(rows[1].args![3]! - 144) < 1e-6)
        precondition(rows[2].uri == "https://example.org" && doc.info.warnings.count == 1)
        let back = try readLegacy(infoXML(rows, meta: doc.metadata, extras: doc.info), count: 4)
        precondition(back.rows == rows && back.metadata == doc.metadata && back.info.labels == doc.info.labels)
        let url = URL(fileURLWithPath: "build/fixtures/原始.pdf")
        let r = try Engine.read(url, "")
        let file = Source(
            url: url, password: "", pages: r.pages!, encrypted: false, signed: false, warning: false,
            stamp: try FileStamp(url), details: r.details!)
        var opts = try doc.info.options()
        opts["marks"] = try rows.jsonObject()
        opts["metadata"] = doc.metadata
        let dest = url.deletingLastPathComponent().appendingPathComponent("legacy-" + UUID().uuidString + ".pdf")
        _ = try file.changedCopy(options: opts, target: dest)
        let reopened = try Engine.read(dest, "")
        precondition(
            reopened.pages![0].rotation == 90 && abs(reopened.pages![0].height - 190) < 0.001
                && reopened.pages![2].rotation == 0)
        let settings = try Engine.call(["inputs": [["path": dest.path]], "pageInfo": true]).settings!
        precondition(settings.count == 4 && settings[1].rotation == 90)
        print("PASS: legacy page ranges, rotation, MediaBox and CropBox")
        let loaded = reopened.details!
        let check = legacyDetails(loaded)
        precondition(
            check.labels == doc.info.labels && check.reader == doc.info.reader && loaded.meta["Title"] == "图集")
        precondition(check.links.contains { $0.target == 4 && $0.page == 2 })
        let pdf = PDFDocument(url: dest)!
        precondition(pdf.page(at: 2)?.label == "P7")
        print(
            "PASS: legacy XML styles, colour, dimensions, XYZ, FitR, safe actions, viewer flags, labels, links and PDF readback"
        )
        let txt =
            "#版本=0.3.3\r\n#作者=作者甲\r\n#首页页码=2\r\n#缩进标记=--\r\n#打开书签=是\r\n#页码样式=1,i,前\r\n序 ………… １\r\n--章节 …… ２\r\n"
        let simple = try simpleDocument(Data(txt.utf8), count: 4)
        precondition(
            simple.rows?.map(\.title) == ["序", "章节"] && simple.rows?.map(\.page) == [2, 3]
                && simple.rows![1].level == 1)
        let decoded = try simpleDocument(
            simpleData(simple.rows!, meta: simple.metadata, labels: simple.info.labels), count: 4)
        precondition(
            decoded.rows == simple.rows && decoded.metadata == simple.metadata
                && decoded.info.labels == simple.info.labels)
        precondition((try? simpleDocument(Data("#缩进标记=\nA 1".utf8), count: 4)) == nil)
        let lines = [
            1: [OCRLine(text: "Page One", box: CGRect(x: 0.1, y: 0.4, width: 0.4, height: 0.1))],
            3: [OCRLine(text: "竖排", box: CGRect(x: 0.2, y: 0.3, width: 0.1, height: 0.4), vertical: true)],
        ]
        let oldOCR = LegacyOCR.export(lines, pages: reopened.pages!)
        let loadedOCR = try LegacyOCR.read(oldOCR, pages: reopened.pages!)
        precondition(
            loadedOCR[1]?.first?.text == "Page One" && abs(loadedOCR[1]![0].box.minY - 0.4) < 0.001
                && loadedOCR[3]![0].vertical)
        let temp = folderURL(dest, "ocr")
        _ = try Media.ocr(inputSource(dest, reopened), selection: [1, 3], layer: temp, imported: loadedOCR) { _ in
        }
        let destOCR = folderURL(dest, "ocrPDF")
        _ = try inputSource(dest, reopened).changedCopy(options: ["ocr": temp.path], target: destOCR)
        let ocrPDF = PDFDocument(url: destOCR)!
        precondition(ocrPDF.page(at: 0)?.string?.contains("Page One") == true)
        print("PASS: OCR XML positions and searchable PDF overlay on rotated page")
        print(
            "PASS: legacy TXT custom indentation, full-width digits, page offset, labels, metadata and roundtrip")
    }
}
