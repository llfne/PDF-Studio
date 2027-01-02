#import "../PDFCore.h"
#include <qpdf/QPDF.hh>
#include <qpdf/QPDFWriter.hh>
#include <qpdf/QPDFPageObjectHelper.hh>
#include <map>
#include <cmath>
#include <qpdf/QPDFExc.hh>

using Item = QPDFObjectHandle;

static Item stringValue(NSString *value) {
    return Item::newUnicodeString(value.UTF8String ?: "");
}

static void writeOutline(QPDF &doc, NSArray<NSString *> *titles) {
    auto const &pages = doc.getAllPages();
    if (titles.count != pages.size()) throw std::runtime_error("page mismatch");
    auto root = doc.makeIndirectObject(Item::parse("<< /Type /Outlines >>"));
    auto previous = Item::newNull();
    int count = 0;
    for (NSUInteger i = 0; i < titles.count; ++i) {
        if (!titles[i].length) continue;
        auto node = doc.makeIndirectObject(Item::newDictionary());
        node.replaceKey("/Title", stringValue(titles[i]));
        node.replaceKey("/Parent", root);
        auto dest = Item::newArray();
        dest.appendItem(pages[i]);
        dest.appendItem(Item::newName("/Fit"));
        node.replaceKey("/Dest", dest);
        if (previous.isNull()) root.replaceKey("/First", node);
        else {
            previous.replaceKey("/Next", node);
            node.replaceKey("/Prev", previous);
        }
        previous = node;
        ++count;
    }
    if (!count) return;
    root.replaceKey("/Count", Item::newInteger(count));
    root.replaceKey("/Last", previous);
    doc.getRoot().replaceKey("/Outlines", root);
}

// Large sources remain file-backed until the writer has consumed their
// streams. Import only the visible page form underneath the new paper and ink.
// The page dictionary itself (interactive actions, attachments, etc.) stays out.
using Sources = std::map<std::string, std::shared_ptr<QPDF>>;
static QPDF &openSource(Sources &sources, NSString *path) {
    auto &pdf = sources[path.fileSystemRepresentation];
    if (!pdf) {
        pdf = std::make_shared<QPDF>();
        pdf->setSuppressWarnings(true);
        pdf->processFile(path.fileSystemRepresentation);
        if (pdf->isEncrypted()) throw std::runtime_error("protected input");
    }
    return *pdf;
}

static void underlay(QPDF &dest, Item page, NSDictionary *plan, Sources &sources) {
    NSString *path = plan[@"file"];
    if (!path) return;
    auto &source = openSource(sources, path);
    auto original = source.getAllPages().at([plan[@"page"] unsignedIntegerValue] - 1);
    QPDFPageObjectHelper helper(original);
    auto form = helper.getFormXObjectForPage(false);
    form.getDict().replaceKey("/BBox", helper.getCropBox());
    QPDFPageObjectHelper target(page);
    auto resources = target.getAttribute("/Resources", true);
    resources = resources.isDictionary() ? resources.shallowCopy() : Item::newDictionary();
    auto objects = resources.getKey("/XObject");
    objects = objects.isDictionary() ? objects.shallowCopy() : Item::newDictionary();
    std::string key = "/MIPage";
    while (objects.hasKey(key)) key += "_";
    objects.replaceKey(key, dest.copyForeignObject(form));
    resources.replaceKey("/XObject", objects);
    page.replaceKey("/Resources", resources);
    std::string op = "q ";
    NSArray<NSNumber *> *values = plan[@"transform"];
    if (values.count != 10) throw std::runtime_error("placement");
    for (NSUInteger i=0; i<10; ++i) {
        double n = values[i].doubleValue;
        if (!std::isfinite(n)) throw std::runtime_error("coordinate");
        op += Item::newReal(n, 9).unparse() + " ";
        if (i == 3) op += "re W n ";
    }
    target.addPageContents(dest.newStream(op + "cm " + key + " Do Q\n"), true);
}

NSString *MIWritePDF(NSString *input, NSString *output, NSDictionary<NSString *,id> *settings,
                     BOOL (NS_NOESCAPE ^proceed)(int)) {
    try {
        Sources sources;
        QPDF doc;
        doc.setSuppressWarnings(true);
        doc.processFile(input.fileSystemRepresentation);
        if (doc.isEncrypted() || doc.getAllPages().empty()) return @"请使用已打开的有效文稿";
        for (NSString *chunk in settings[@"parts"]) {
            if (!proceed(0)) return @"已取消";
            auto &part = openSource(sources, chunk);
            for (auto page: part.getAllPages()) doc.addPage(page, false);
        }
        NSArray<NSDictionary *> *plans = settings[@"backgrounds"];
        if (plans.count) {
            auto const &pages = doc.getAllPages();
            if (plans.count != pages.size()) return @"原页与笔记层数量不同，请重试";
            for (NSUInteger i=0; i<plans.count; ++i) {
                if ((i%16)==0 && !proceed(0)) return @"已取消";
                NSArray<NSDictionary *> *layers = plans[i][@"layers"];
                if (layers) {
                    for (NSDictionary *entry in layers) underlay(doc, pages.at(i), entry, sources);
                } else {
                    underlay(doc, pages.at(i), plans[i], sources);
                }
            }
        }
        writeOutline(doc, settings[@"marks"]);
        auto info = Item::newDictionary();
        for (NSString *field in @[@"Title", @"Author", @"Subject", @"Keywords"]) {
            NSString *v = settings[field];
            if (v.length) info.replaceKey(std::string("/") + field.UTF8String, stringValue(v));
        }
        auto trailer = doc.getTrailer();
        trailer.removeKey("/Info");
        doc.getRoot().removeKey("/Metadata");
        if (!info.getKeys().empty()) trailer.replaceKey("/Info", doc.makeIndirectObject(info));
        QPDFWriter writer(doc, output.fileSystemRepresentation);
        writer.setObjectStreamMode(qpdf_o_generate);
        if (plans.count) {
            writer.setDecodeLevel(qpdf_dl_none);
            writer.setCompressStreams(false);
        } else {
            writer.setCompressStreams(true);
        }
        writer.registerProgressReporter(std::make_shared<QPDFWriter::FunctionProgressReporter>(
            [proceed](int percent) {
                if (!proceed(percent)) throw std::runtime_error("cancelled");
            }));
        NSString *user = settings[@"openPassword"];
        NSString *owner = settings[@"ownerPassword"];
        if (user.length) {
            if (!owner.length || [user isEqualToString:owner]) return @"权限密码和打开密码必须不同";
            bool edit = [settings[@"edit"] boolValue];
            writer.setR6EncryptionParameters(
                user.UTF8String, owner.UTF8String, true, [settings[@"copy"] boolValue],
                edit, edit, edit, edit, [settings[@"print"] boolValue] ? qpdf_r3p_full : qpdf_r3p_none, true);
        }
        writer.write();
        if ([settings[@"large"] boolValue]) {
            QPDF check;
            check.setAttemptRecovery(false);
            check.setSuppressWarnings(true);
            check.processFile(output.fileSystemRepresentation, user.length ? user.UTF8String : "");
            if (check.getAllPages().size() != doc.getAllPages().size() || check.anyWarnings())
                return @"文件索引校验失败，请检查存储空间后重试。";
        }
        return nil;
    } catch (...) {
        // Do not surface a local path or password in a diagnostic.
        return @"无法写入 PDF 结构，请检查可用存储空间或缩小页段";
    }
}
