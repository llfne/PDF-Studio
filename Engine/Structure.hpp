#include <qpdf/Pl_StdioFile.hh>
#include <fcntl.h>
static void exportStructure(QPDF &doc, NSString *path, bool json) {
    auto name = str(path);
    int fd = open(name.c_str(), O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0)
        throw runtime_error("无法创建结构文件");
    FILE *fp = fdopen(fd, "wb");
    if (!fp) {
        close(fd);
        unlink(name.c_str());
        throw runtime_error("无法写入结构文件");
    }
    unique_ptr<FILE, decltype(&fclose)> guard(fp, fclose);
    try {
        if (json) {
            Pl_StdioFile pipe("qpdf-json", fp);
            doc.writeJSON(2, &pipe, qpdf_dl_none, qpdf_sj_inline, "", {});
            pipe.finish();
        } else {
            fprintf(fp, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<pdf version=\"%s\">\n",
                    doc.getPDFVersion().c_str());
            auto binary = [&](const unsigned char *bytes, size_t length) {
                for (size_t k = 0; k < length; k += 3 * 65536)
                    @autoreleasepool {
                        auto chunk = [NSData dataWithBytesNoCopy:(void *)(bytes + k)
                                                          length:min(length - k, size_t(3 * 65536))
                                                    freeWhenDone:NO];
                        auto value = [chunk base64EncodedDataWithOptions:0];
                        if (fwrite(value.bytes, 1, value.length, fp) != value.length)
                            throw runtime_error("结构导出写入失败");
                    }
            };
            auto syntax = [&](string const &src) {
                fputs("<syntax encoding=\"base64\">", fp);
                binary((unsigned char const *)src.data(), src.size());
                fputs("</syntax>", fp);
            };
            fputs("<trailer>", fp);
            syntax(doc.getTrailer().unparseResolved());
            fputs("</trailer>\n", fp);
            for (auto obj : doc.getAllObjects())
                @autoreleasepool {
                    fprintf(fp, "<object number=\"%d\" generation=\"%d\" type=\"%s\">", obj.getObjectID(),
                            obj.getGeneration(), obj.getTypeName());
                    if (obj.isStream()) {
                        syntax(obj.getDict().unparseResolved());
                        auto b = obj.getRawStreamData();
                        fputs("<stream encoding=\"base64\">", fp);
                        binary(b->getBuffer(), b->getSize());
                        fputs("</stream>", fp);
                    } else
                        syntax(obj.unparseResolved());
                    fputs("</object>\n", fp);
                }
            fputs("</pdf>\n", fp);
        }
        if (fflush(fp) || ferror(fp))
            throw runtime_error("写入不完整，请检查剩余空间");
    } catch (...) {
        unlink(name.c_str());
        throw;
    }
}
static void editNode(QPDF &d, NSDictionary *op) {
    int number = [op[@"number"] intValue], generation = [op[@"generation"] intValue];
    auto obj = d.getObject(number, generation);
    if (obj.isStream())
        obj = obj.getDict();
    string key = str(op[@"key"]);
    bool remove = [op[@"remove"] boolValue];
    auto value = [&]() {
        if ([op[@"text"] boolValue])
            return txt(op[@"value"]);
        string source = str(op[@"value"]);
        if (source.empty() || source == "<large object>" || source.size() > 1048576)
            throw runtime_error("请输入有效的 PDF 对象值");
        return Obj::parse(&d, source);
    };
    if (obj.isArray()) {
        if (key.empty() || key.size() > 9 || key.find_first_not_of("0123456789") != string::npos)
            throw runtime_error("数组索引从 0 开始");
        int i = stoi(key);
        if (i > obj.getArrayNItems() || (remove && i == obj.getArrayNItems()))
            throw runtime_error("数组索引超出范围");
        if (remove)
            obj.eraseItem(i);
        else if (i == obj.getArrayNItems())
            obj.appendItem(value());
        else
            obj.setArrayItem(i, value());
        return;
    }
    if (!obj.isDictionary()) {
        if (remove || key != "value" || obj.isNull())
            throw runtime_error("请使用 value 修改独立数值或字符串");
        auto replacement = value();
        if (replacement.isIndirect() || replacement.getTypeCode() != obj.getTypeCode())
            throw runtime_error("独立对象需保留原类型");
        d.replaceObject(number, generation, replacement);
        return;
    }
    static set<string> protectedKeys = {"/Length", "/Filter",  "/DecodeParms", "/Pages",
                                        "/Kids",   "/Parent",  "/Count",       "/Type",
                                        "/Root",   "/Encrypt", "/Prev",        "/XRefStm"};
    if (key.size() < 2 || key[0] != '/' || protectedKeys.contains(key) ||
        key.find_first_of(" \t\r\n") != string::npos)
        throw runtime_error("该结构键无法安全修改");
    if (remove)
        obj.removeKey(key);
    else
        obj.replaceKey(key, value());
}
