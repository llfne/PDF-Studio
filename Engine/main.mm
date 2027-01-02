#import <Foundation/Foundation.h>
#include <arpa/inet.h>
#include <cmath>
#include <qpdf/QPDF.hh>
#include <qpdf/QPDFExc.hh>
#include <qpdf/QPDFJob.hh>
#include <qpdf/QPDFPageObjectHelper.hh>

using Obj = QPDFObjectHandle;
using namespace std;

static string str(NSString *value) { return value ? value.UTF8String : ""; }
static string num(double x) { return Obj::newReal(x, 9).unparse(); }
#include "Tools.hpp"
#include "Workspace.hpp"
#include "Reading.hpp"
static NSDictionary *inspect(NSDictionary *input, NSDictionary *request) {
    QPDF doc;
    doc.processFile(str(input[@"path"]).c_str(), str(input[@"password"]).c_str());
    if (request[@"validateStreams"]) {
        for (auto object : doc.getAllObjects()) {
            if (!object.isStream())
                continue;
            auto length = object.getDict().getKey("/Length");
            if (!length.isInteger() || length.getIntValue() < 0 ||
                uint64_t(length.getIntValue()) != object.getRawStreamData()->getSize())
                throw runtime_error("批注流长度无效");
        }
    }
    if (request[@"privacy"]) {
        auto root = doc.getRoot();
        auto names = root.getKey("/Names");
        int annots = 0;
        bool actions = root.hasKey("/OpenAction") || root.hasKey("/AA") || entry(names,"/JavaScript").isDictionary();
        bool attached = root.hasKey("/AF") || !entry(names,"/EmbeddedFiles").isNull();
        bool metadata = doc.getTrailer().hasKey("/Info") || root.hasKey("/Metadata");
        for (auto page:doc.getAllPages()) {
            auto list = page.getKey("/Annots");
            actions |= page.hasKey("/AA");
            attached |= page.hasKey("/AF");
            metadata |= page.hasKey("/Metadata");
            if (!list.isArray()) continue;
            annots += list.getArrayNItems();
            for (auto a:list.getArrayAsVector()) {
                attached |= nameOf(entry(a,"/Subtype")) == "/FileAttachment";
                actions |= !entry(a,"/A").isNull() || !entry(a,"/AA").isNull();
            }
        }
        return @{@"message":[NSString stringWithFormat:@"元数据 %@  ·  附件 %@  ·  表单 %@  ·  动作入口 %@  ·  批注及链接 %d 个",
            metadata ? @"有":@"未检出",attached ? @"有":@"未检出",root.hasKey("/AcroForm") ? @"有":@"未检出",actions ? @"有":@"未检出",annots]};
    }
    if (request[@"dump"]) {
        exportStructure(doc, request[@"dump"], [request[@"json"] boolValue]);
        return @{@"message" : @"已导出结构和二进制流"};
    }
    if (request[@"pageInfo"]) {
        NSMutableArray *settings = [NSMutableArray array];
        int i = 0;
        for (auto p : doc.getAllPages()) {
            QPDFPageObjectHelper page(p);
            NSMutableDictionary *rects = [NSMutableDictionary dictionary];
            for (auto key : {"/MediaBox", "/CropBox", "/ArtBox", "/TrimBox", "/BleedBox"}) {
                auto rect = (string(key) == "/MediaBox"  ? page.getMediaBox()
                             : string(key) == "/CropBox" ? page.getCropBox()
                                                         : p.getKey(key));
                if (!rect.isRectangle())
                    continue;
                NSMutableArray *numbers = [NSMutableArray array];
                for (auto value : rect.getArrayAsVector())
                    [numbers addObject:@(value.getNumericValue())];
                rects[ns(key)] = numbers;
            }
            auto r = page.getAttribute("/Rotate", false);
            [settings addObject:@{
                @"pages" : @[ @(++i) ],
                @"rotation" : @(r.isInteger() ? int((r.getIntValue() % 360 + 360) % 360) : 0),
                @"rects" : rects
            }];
        }
        return @{@"settings" : settings};
    }
    if (request[@"stream"]) {
        NSDictionary *ref = request[@"stream"];
        auto v = doc.getObject([ref[@"number"] intValue], [ref[@"generation"] intValue]);
        if (!v.isStream())
            throw runtime_error("请选择流对象");
        auto bytes = [ref[@"decode"] boolValue] ? v.getStreamData(qpdf_dl_generalized) : v.getRawStreamData();
        NSData *data = [NSData dataWithBytes:bytes->getBuffer() length:bytes->getSize()];
        return @{@"streamData" : [data base64EncodedStringWithOptions:0]};
    }
    if (request[@"scan"])
        return scanObjects(doc);
    NSMutableArray *result = [NSMutableArray array];
    for (auto p : doc.getAllPages()) {
        QPDFPageObjectHelper page(p);
        auto mb = page.getMediaBox(), cb = page.getCropBox();
        if (!mb.isRectangle())
            throw runtime_error("页面缺少有效的 MediaBox");
        auto m = mb.getArrayAsRectangle(), c = cb.isRectangle() ? cb.getArrayAsRectangle() : m;
        double x = max(min(m.llx, m.urx), min(c.llx, c.urx)), y = max(min(m.lly, m.ury), min(c.lly, c.ury));
        double w = min(max(m.llx, m.urx), max(c.llx, c.urx)) - x,
               h = min(max(m.lly, m.ury), max(c.lly, c.ury)) - y;
        auto rot = page.getAttribute("/Rotate", false), u = p.getKey("/UserUnit");
        int r = rot.isInteger() ? int(rot.getIntValue() % 360 + 360) % 360 : 0;
        double unit = u.isNumber() ? u.getNumericValue() : 1;
        if (r % 90 || !(unit > 0 && unit <= 75000 && w > 0 && h > 0 && w < 1e8 && h < 1e8 && abs(x) < 1e10 &&
                        abs(y) < 1e10))
            throw runtime_error("页面尺寸或旋转角度无效");
        [result addObject:@{
            @"x" : @(x),
            @"y" : @(y),
            @"w" : @(w),
            @"h" : @(h),
            @"rotation" : @(r),
            @"unit" : @(unit)
        }];
    }
    bool restricted = doc.isEncrypted() && !doc.ownerPasswordMatched() && !doc.allowModifyOther();
    return @{
        @"pages" : result,
        @"details" : details(doc),
        @"encrypted" : @(doc.isEncrypted()),
        @"restricted" : @(restricted),
        @"signedForm" :
            @((doc.getRoot().hasKey("/AcroForm") && doc.getRoot().getKey("/AcroForm").hasKey("/SigFlags")) ||
              doc.getRoot().hasKey("/Perms")),
        @"warning" : @(doc.anyWarnings())
    };
}

// Preserve the original content streams. An outer clipping path keeps hidden
// bleed and printer marks out of newly added white space.
static void resizePage(QPDF &doc, Obj p, NSArray *values) {
    if (!values.count)
        return;
    if (values.count != 8)
        throw runtime_error("页面数据不完整");
    double v[8];
    for (int i = 0; i < 8; i++) {
        v[i] = [values[i] doubleValue];
        if (!isfinite(v[i]))
            throw runtime_error("页面尺寸无效");
    }
    if (v[2] <= v[0] || v[3] <= v[1])
        throw runtime_error("裁切后页面为空");
    if ((v[0] < v[4] || v[1] < v[5] || v[2] > v[6] || v[3] > v[7]) && p.hasKey("/Contents")) {
        QPDFPageObjectHelper page(p);
        string clip = "q\n" + num(v[4]) + " " + num(v[5]) + " " + num(v[6] - v[4]) + " " + num(v[7] - v[5]) +
                      " re W n\n";
        page.addPageContents(doc.newStream(clip), true);
        page.addPageContents(doc.newStream("\nQ\n"), false);
    }
    auto rect = Obj::newArray();
    for (int i = 0; i < 4; i++)
        rect.appendItem(Obj::newReal(v[i], 9));
    p.replaceKey("/MediaBox", rect);
    p.replaceKey("/CropBox", rect);
    for (auto k : {"/TrimBox", "/ArtBox", "/BleedBox"}) {
        if (!p.hasKey(k))
            continue;
        auto old = p.getKey(k);
        if (!old.isRectangle()) {
            p.removeKey(k);
            continue;
        }
        auto b = old.getArrayAsRectangle();
        b.llx = max(b.llx, v[0]);
        b.lly = max(b.lly, v[1]);
        b.urx = min(b.urx, v[2]);
        b.ury = min(b.ury, v[3]);
        if (b.urx > b.llx && b.ury > b.lly)
            p.replaceKey(k, Obj::newArray(b));
        else
            p.removeKey(k);
    }
}

// Classic cross-reference entries have a ten-digit offset field. A single
// large scan, merged volumes or a paper layer can cross that boundary.
// Switch at 4 GiB to leave headroom for newly created PDF objects.
static bool needsWideOffsets(NSArray *inputs, NSDictionary *options) {
    uint64_t remaining = uint64_t{1} << 32;
    auto count = [&](NSString *path) {
        if (!path)
            return false;
        auto attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
        if (!attrs || attrs.fileSize >= remaining)
            return true;
        remaining -= attrs.fileSize;
        return false;
    };
    for (NSDictionary *item in inputs)
        if (count(item[@"path"]))
            return true;
    return count(options[@"overlay"]) || count(options[@"ocr"]);
}

static NSDictionary *run(NSDictionary *request) {
    if (request[@"fontFaces"])
        return fontWorker(request);
    NSArray *inputs = request[@"inputs"];
    NSDictionary *first = inputs.firstObject;
    if (!first)
        throw runtime_error("没有输入文件");
    if (request[@"hanRuns"])
        return Reading::runs(first, [request[@"hanRuns"] intValue]);
    if (request[@"pictures"])
        return Pictures::extract(first, request[@"pictures"]);
    if (!request[@"output"])
        return inspect(first, request);
    NSDictionary *opt = request[@"options"];
    QPDFJob job;
    auto config = job.config();
    if (inputs.count == 1)
        config->inputFile(str(first[@"path"]))->password(str(first[@"password"]));
    else
        config->emptyInput();
    config->outputFile(str(request[@"output"]));
    if ([opt[@"compact"] boolValue])
        config->decodeLevel("generalized")
            ->compressStreams("y")
            ->recompressFlate()
            ->compressionLevel("9");
    else
        config->decodeLevel("none")->compressStreams("n");
    if ([opt[@"compact"] boolValue] || needsWideOffsets(inputs, opt))
        config->objectStreams("generate")->minVersion("1.5");
    else if (opt[@"overlay"] || opt[@"font"] || ([opt[@"bw"] boolValue] && ![opt[@"bwMode"] isEqual:@"flate"] &&
                              ![opt[@"bwMode"] isEqual:@"g4"]))
        config->minVersion("1.4");
    NSDictionary *security = opt[@"protect"];
    if (security) {
        string user = str(security[@"user"]), owner = str(security[@"owner"]);
        if (inputs.count!=1 || user.empty() || owner.empty() || user==owner || user.size()>127 || owner.size()>127)
            throw runtime_error("请使用两组不同的密码，每组最多 127 字节");
        config->encrypt(256,user,owner)->print([security[@"print"] boolValue] ? "full":"none")
          ->modify([security[@"modify"] boolValue] ? "all":"none")
          ->extract([security[@"copy"] boolValue] ? "y":"n")->endEncrypt();
    }
    if ([opt[@"unprotect"] boolValue]) {
        QPDF check;
        check.processFile(str(first[@"path"]).c_str(), str(first[@"password"]).c_str());
        if (check.isEncrypted() && !check.ownerPasswordMatched())
            throw runtime_error("请使用所有者密码");
        config->decrypt();
    }
    if ([opt[@"clean"] boolValue])
        config->removeUnreferencedResources("yes");
    if (inputs.count > 1 || first[@"range"]) {
        auto pages = config->pages();
        for (NSDictionary *item in inputs) {
            pages->file(inputs.count == 1 ? "." : str(item[@"path"]))
                ->range(item[@"range"] ? str(item[@"range"]) : "1-z");
            if (inputs.count > 1)
                pages->password(str(item[@"password"]));
        }
        pages->endPages();
    }
    config->checkConfiguration();
    auto pdf = job.createQPDF();
    if (!pdf)
        throw runtime_error("读取文件失败");
    NSArray *boxes = request[@"boxes"];
    insertBlanks(*pdf, opt[@"blanks"]);
    auto pages = pdf->getAllPages();
    if (pages.size() != boxes.count)
        throw runtime_error("页数与预览不符，请重新导入");
    for (size_t i = 0; i < pages.size(); i++)
        resizePage(*pdf, pages[i], boxes[i]);
    if ([opt[@"splitSpreads"] boolValue])
        for (size_t i = 0; i < pages.size(); i++)
            trimAnnotations(*pdf, pages[i], boxes[i]);
    if ([opt[@"duplicatePages"] boolValue] && pdf->getRoot().hasKey("/AcroForm"))
        throw runtime_error("此文稿包含表单，复制页面可能导致字段联动。请先另存不含表单的副本。");
    if (opt[@"photos"])
        optimizePhotos(*pdf, opt[@"photos"]);
    if (opt)
        applyTools(*pdf, opt);
    if ([opt[@"omitMarks"] boolValue]) pdf->getRoot().removeKey("/Outlines");
    if ([opt[@"omitNotes"] boolValue] || [opt[@"omitLinks"] boolValue]) {
        for (auto page : pages) {
            auto list = page.getKey("/Annots");
            if (!list.isArray()) continue;
            auto kept = Obj::newArray();
            for (auto a : list.getArrayAsVector()) {
                auto subtype = a.getKey("/Subtype");
                bool link = subtype.isNameAndEquals("/Link");
                if (subtype.isNameAndEquals("/Widget") ||
                    ![opt[link ? @"omitLinks":@"omitNotes"] boolValue]) kept.appendItem(a);
            }
            page.replaceKey("/Annots", kept);
        }
    }
    if (opt[@"deskew"]) {
        NSArray *changes = opt[@"deskew"];
        if (changes.count != pages.size())
            throw runtime_error("纠偏页数与文稿不符");
        for (size_t i = 0; i < pages.size(); ++i) {
            NSArray *coord = changes[i];
            if (coord.count != 10)
                continue;
            alignAnnotations(pages[i], coord);
            string prefix = "q ";
            for (int j = 0; j < 10; ++j) {
                if (j == 6)
                    prefix += "cm ";
                prefix += num([coord[j] doubleValue]) + " ";
            }
            QPDFPageObjectHelper ph(pages[i]);
            ph.addPageContents(pdf->newStream(prefix + "re W n\n"), true);
            ph.addPageContents(pdf->newStream("\nQ\n"), false);
        }
    }
    if (opt[@"ocr"])
        addLayer(*pdf, opt[@"ocr"], true, opt[@"ocrPages"]);
    if (opt[@"overlay"])
        addLayer(*pdf, opt[@"overlay"], false, opt[@"overlayPages"]);
    if (opt[@"font"])
        embedFont(*pdf, opt[@"font"]);
    job.writeQPDF(*pdf);
    QPDF verification;
    // A file we just wrote must open without reconstructing a broken xref.
    verification.setAttemptRecovery(false);
    verification.processFile(str(request[@"output"]).c_str(),
                             security ? str(security[@"user"]).c_str() : (inputs.count == 1 ? str(first[@"password"]).c_str() : ""));
    if (verification.getAllPages().size() != boxes.count ||
        (inputs.count == 1 &&
         verification.isEncrypted() != (security != nil || (pdf->isEncrypted() && ![opt[@"unprotect"] boolValue]))))
        throw runtime_error("导出文件验证失败");
    if (security) {
        QPDF master;
        master.processFile(str(request[@"output"]).c_str(),str(security[@"owner"]).c_str());
        if (!master.ownerPasswordMatched() || !verification.userPasswordMatched())
            throw runtime_error("密码校验失败");
    }
    for (size_t i = 0; i < boxes.count; i++) {
        NSArray *wanted = boxes[i];
        if (!wanted.count)
            continue;
        QPDFPageObjectHelper ph(verification.getAllPages()[i]);
        for (auto v : {ph.getMediaBox(), ph.getCropBox()}) {
            if (!v.isRectangle())
                throw runtime_error("页面边界验证失败");
            for (int j = 0; j < 4; j++)
                if (abs(v.getArrayItem(j).getNumericValue() - [wanted[j] doubleValue]) > 0.000001)
                    throw runtime_error("页面边界与预览不一致");
        }
    }
    return @{
        @"changedImages" : @(changedImages),
        @"keptImages" : @(keptImages),
        @"warning" : @(job.getExitCode() != 0 || verification.anyWarnings())
    };
}

int main() {
    @autoreleasepool {
        NSDictionary *answer;
        try {
            auto data = [[NSFileHandle fileHandleWithStandardInput] readDataToEndOfFile];
            NSDictionary *request = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            answer = run(request);
        } catch (QPDFExc const &e) {
            answer = @{
                @"error" : e.getErrorCode() == qpdf_e_password
                    ? @"password"
                    : ([NSString stringWithUTF8String:e.what()] ?: @"无法解析 PDF")
            };
        } catch (exception const &e) {
            answer = @{@"error" : [NSString stringWithUTF8String:e.what()] ?: @"处理失败"};
        }
        NSData *data = [NSJSONSerialization dataWithJSONObject:answer options:0 error:nil];
        [[NSFileHandle fileHandleWithStandardOutput] writeData:data];
    }
}
