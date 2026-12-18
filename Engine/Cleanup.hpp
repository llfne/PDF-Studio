#include <qpdf/Pl_Buffer.hh>
// Opt-in transformations kept separate from the default page-box path.
class StripText : public Obj::TokenFilter {
    bool inside = false;
    void handleToken(QPDFTokenizer::Token const &t) override {
        if (t.isWord("BT")) {
            inside = true;
            write(" ");
        } else if (t.isWord("ET")) {
            inside = false;
            write(" ");
        } else if (!inside)
            writeToken(t);
    }
    void handleEOF() override {
        if (inside)
            throw runtime_error("页面文本块不完整，已中止");
    }
};

static void cleanup(QPDF &d, NSDictionary *opts) {
    auto root = d.getRoot();
    bool notes = [opts[@"dropNotes"] boolValue], forms = [opts[@"dropForms"] boolValue],
         attachments = [opts[@"dropAttachments"] boolValue], text = [opts[@"dropText"] boolValue],
         thumbs = [opts[@"dropThumbs"] boolValue];
    if ([opts[@"dropMarks"] boolValue])
        root.removeKey("/Outlines");
    if (forms)
        root.removeKey("/AcroForm");
    if (attachments) {
        auto names = root.getKey("/Names");
        if (names.isDictionary())
            names.removeKey("/EmbeddedFiles");
        root.removeKey("/AF");
        root.removeKey("/Collection");
    }
    if (text || thumbs || notes || forms || attachments)
        for (auto p : d.getAllPages()) {
            if (thumbs)
                p.removeKey("/Thumb");
            if (text && p.hasKey("/Contents")) {
                StripText filter;
                Pl_Buffer out("strip");
                QPDFPageObjectHelper(p).filterContents(&filter, &out);
                p.replaceKey("/Contents", d.newStream(out.getString()));
            }
            if (attachments)
                p.removeKey("/AF");
            if ((notes || forms || attachments) && p.getKey("/Annots").isArray()) {
                auto keep = Obj::newArray();
                for (auto a : p.getKey("/Annots").getArrayAsVector()) {
                    auto kind = nameOf(entry(a, "/Subtype"));
                    if ((notes && kind != "/Widget") || (forms && kind == "/Widget") ||
                        (attachments && kind == "/FileAttachment"))
                        continue;
                    keep.appendItem(a);
                }
                if (keep.getArrayNItems())
                    p.replaceKey("/Annots", keep);
                else
                    p.removeKey("/Annots");
            }
        }
    if ([opts[@"tint"] boolValue]) {
        int changed = 0;
        for (auto v : d.getAllObjects()) {
            if (!v.isStream())
                continue;
            auto m = v.getDict(), bits = m.getKey("/BitsPerComponent");
            if (nameOf(m.getKey("/Subtype")) != "/Image" ||
                nameOf(m.getKey("/ColorSpace")) != "/DeviceGray" || !bits.isInteger() ||
                bits.getIntValue() != 1)
                continue;
            auto ink = str(opts[@"ink"]) + str(opts[@"paper"]);
            if (ink.size() != 12 || ink.find_first_not_of("0123456789abcdefABCDEF") != string::npos)
                throw runtime_error("颜色值无效");
            m.replaceKey("/ColorSpace", Obj::parse("[ /Indexed /DeviceRGB 1 <" + ink + "> ]"));
            changed++;
        }
        if (!changed)
            throw runtime_error("没有可着色的 DeviceGray 单色图像");
    }
}
static void setLabels(QPDF &d, NSArray *rows) {
    auto labels = Obj::newDictionary(), nums = Obj::newArray();
    for (NSDictionary *l in rows) {
        auto item = Obj::newDictionary();
        if (str(l[@"style"]) != "-")
            item.replaceKey("/S", Obj::newName(str(l[@"style"])));
        item.replaceKey("/St", Obj::newInteger([l[@"start"] intValue]));
        item.replaceKey("/P", txt(l[@"prefix"]));
        nums.appendItem(Obj::newInteger(max(0, [l[@"page"] intValue] - 1)));
        nums.appendItem(item);
    }
    labels.replaceKey("/Nums", nums);
    d.getRoot().replaceKey("/PageLabels", labels);
}
