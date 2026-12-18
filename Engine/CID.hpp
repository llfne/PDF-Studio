#include <limits.h>
#include <mach-o/dyld.h>
static NSString *b64(string const &bytes) {
    return [[NSData dataWithBytes:bytes.data() length:bytes.size()] base64EncodedStringWithOptions:0];
}
static string from64(NSString *text) {
    NSData *bytes = [[NSData alloc] initWithBase64EncodedString:text options:0];
    if (!bytes.length)
        throw runtime_error("字体处理结果不完整");
    return string((char const *)bytes.bytes, bytes.length);
}
static NSDictionary *fontWorker(NSDictionary *req) {
    char path[PATH_MAX], resolved[PATH_MAX];
    uint32_t len = sizeof(path);
    if (_NSGetExecutablePath(path, &len) || !realpath(path, resolved))
        throw runtime_error("无法定位字体引擎");
    NSString *worker =
        [[ns(resolved) stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"FontEngine"];
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:worker];
    NSPipe *inPipe = [NSPipe pipe], *outPipe = [NSPipe pipe];
    task.standardInput = inPipe;
    task.standardOutput = outPipe;
    if (![task launchAndReturnError:nil])
        throw runtime_error("无法启动内置字体引擎");
    auto bytes = [NSJSONSerialization dataWithJSONObject:req options:0 error:nil];
    NSError *error = nil;
    [inPipe.fileHandleForWriting writeData:bytes error:&error];
    [inPipe.fileHandleForWriting closeFile];
    auto data = [outPipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    NSDictionary *result = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (error || task.terminationStatus || ![result isKindOfClass:NSDictionary.class])
        throw runtime_error("字体处理失败，请检查字体文件");
    if (result[@"error"])
        throw runtime_error(str(result[@"error"]));
    return result;
}
// Preserve source streams for simple and Identity fonts. For other composite
// encodings, record only the displayed string operands, never inline image data.
struct TextOperand {
    size_t offset, length;
    QPDFObjGen font;
    Obj value;
};
struct TextStream {
    Obj owner;
    vector<TextOperand> operands;
};
using Replacements = map<QPDFObjGen, map<string, string>>;
static void normalizeText(QPDF &pdf, TextStream &stream, Replacements const &tables) {
    auto &edits = stream.operands;
    if (none_of(edits.begin(), edits.end(), [&](auto &e) { return tables.count(e.font); }))
        return;
    Pl_Buffer source("font encoding");
    QPDFPageObjectHelper(stream.owner).pipeContents(&source);
    auto input = source.getString();
    string output;
    size_t cursor = 0;
    for (auto &edit : edits) {
        auto table = tables.find(edit.font);
        if (table == tables.end())
            continue;
        if (edit.offset < cursor || edit.offset > input.size() || edit.length > input.size() - edit.offset)
            throw runtime_error("文字位置不一致，已停止替换");
        auto value = Obj::parse(input.substr(edit.offset, edit.length));
        if (value.unparse() != edit.value.unparse())
            throw runtime_error("文字内容不一致，已停止替换");
        auto convert = [&](Obj v) {
            if (!v.isString() || v.getStringValue().empty())
                return v;
            auto found = table->second.find(v.getStringValue());
            if (found == table->second.end())
                throw runtime_error("缺少文字对应关系");
            return Obj::newString(found->second);
        };
        if (value.isArray()) {
            auto array = Obj::newArray();
            for (auto v : value.getArrayAsVector())
                array.appendItem(convert(v));
            value = array;
        } else
            value = convert(value);
        output.append(input, cursor, edit.offset - cursor);
        output += value.unparse();
        cursor = edit.offset + edit.length;
    }
    output.append(input, cursor);
    if (stream.owner.isStream())
        stream.owner.replaceStreamData(output, Obj::newNull(), Obj::newNull());
    else
        stream.owner.replaceKey("/Contents", pdf.newStream(output));
}
struct FontUsage : Obj::ParserCallbacks {
    map<QPDFObjGen, set<string>> &usage;
    Obj resources, current = Obj::newNull();
    vector<Obj> args, stack;
    set<QPDFObjGen> &forms;
    vector<shared_ptr<TextStream>> &streams;
    shared_ptr<TextStream> stream;
    size_t argOffset = 0, argLength = 0;
    int depth;
    FontUsage(map<QPDFObjGen, set<string>> &u, Obj r, set<QPDFObjGen> &f, vector<shared_ptr<TextStream>> &all,
              Obj owner, int level = 0)
        : usage(u), resources(r), forms(f), streams(all), stream(make_shared<TextStream>()), depth(level) {
        stream->owner = owner;
        streams.push_back(stream);
    }
    void record(Obj v) {
        if (!v.isString() || !current.isDictionary())
            return;
        auto it = usage.find(current.getObjGen());
        if (it != usage.end())
            it->second.insert(v.getStringValue());
    }
    void handleObject(Obj v, size_t offset, size_t length) override {
        if (!v.isOperator()) {
            argOffset = offset;
            argLength = length;
            args.push_back(v);
            return;
        }
        auto op = v.getOperatorValue();
        if ((op == "Tj" || op == "TJ" || op == "'" || op == "\"") && !args.empty() &&
            current.isDictionary() && usage.count(current.getObjGen()) &&
            current.getKey("/Subtype").isNameAndEquals("/Type0") &&
            !current.getKey("/Encoding").isNameAndEquals("/Identity-H") &&
            !current.getKey("/Encoding").isNameAndEquals("/Identity-V"))
            stream->operands.push_back({argOffset, argLength, current.getObjGen(), args.back()});
        if (op == "Tf" && args.size() >= 2 && args[args.size() - 2].isName())
            current = entry(entry(resources, "/Font"), args[args.size() - 2].getName());
        else if (op == "q")
            stack.push_back(current);
        else if (op == "Q" && !stack.empty()) {
            current = stack.back();
            stack.pop_back();
        } else if ((op == "Tj" || op == "'" || op == "\"") && !args.empty())
            record(args.back());
        else if (op == "TJ" && !args.empty() && args.back().isArray())
            for (auto v : args.back().getArrayAsVector())
                record(v);
        else if (op == "Do" && depth < 24 && !args.empty() && args.back().isName()) {
            auto form = entry(entry(resources, "/XObject"), args.back().getName());
            if (form.isStream() && nameOf(form.getDict().getKey("/Subtype")) == "/Form" &&
                forms.insert(form.getObjGen()).second) {
                auto res = form.getDict().getKey("/Resources");
                FontUsage child(usage, res.isDictionary() ? res : resources, forms, streams, form, depth + 1);
                child.current = current;
                form.parseAsContents(&child);
            }
        }
        args.clear();
    }
    void handleEOF() override {}
};
static NSString *stream64(Obj s, size_t limit) {
    auto data = s.getStreamData();
    if (data->getSize() > limit)
        throw runtime_error("字体数据超限");
    return [[NSData dataWithBytes:data->getBuffer() length:data->getSize()] base64EncodedStringWithOptions:0];
}
static void embedFont(QPDF &d, NSDictionary *spec) {
    vector<Obj> fonts;
    map<QPDFObjGen, set<string>> shown;
    for (auto font : d.getAllObjects()) {
        if (!font.isDictionary() || nameOf(font.getKey("/Type")) != "/Font" ||
            nameOf(font.getKey("/BaseFont")) != str(spec[@"match"]))
            continue;
        string sub = nameOf(font.getKey("/Subtype"));
        if (sub == "/CIDFontType0" || sub == "/CIDFontType2")
            continue;
        if (sub == "/Type3")
            throw runtime_error("Type 3 字体可能含彩色绘图，已保留原件");
        fonts.push_back(font);
        shown[font.getObjGen()] = {};
    }
    if (fonts.empty())
        throw runtime_error("没有找到可替换的字体对象");
    set<QPDFObjGen> forms;
    vector<shared_ptr<TextStream>> streams;
    for (auto page : d.getAllPages()) {
        QPDFPageObjectHelper ph(page);
        FontUsage parser(shown, ph.getAttribute("/Resources", false), forms, streams, page);
        ph.parseContents(&parser);
    }
    NSMutableArray *request = [NSMutableArray array];
    vector<Obj> active;
    for (auto font : fonts) {
        auto &text = shown[font.getObjGen()];
        if (text.empty())
            continue;
        active.push_back(font);
        auto enc = font.getKey("/Encoding");
        auto encoding = enc.isDictionary() ? enc.getKey("/BaseEncoding") : enc;
        bool composite = font.getKey("/Subtype").isNameAndEquals("/Type0");
        NSMutableDictionary *item =
            [@{@"composite" : @(composite),
               @"encoding" : ns(nameOf(encoding))} mutableCopy];
        NSMutableArray *runs = [NSMutableArray array];
        for (auto const &s : text)
            [runs addObject:b64(s)];
        item[@"runs"] = runs;
        auto uni = font.getKey("/ToUnicode");
        if (uni.isStream())
            item[@"unicode"] = stream64(uni, 16777216);
        if (enc.isStream())
            item[@"cmap"] = stream64(enc, 16777216);
        if (composite) {
            auto a = font.getKey("/DescendantFonts");
            if (!a.isArray() || a.getArrayNItems() != 1 || !a.getArrayItem(0).isDictionary())
                throw runtime_error("复合字体结构不完整");
            auto child = a.getArrayItem(0);
            item[@"ordering"] = textOf(entry(child.getKey("/CIDSystemInfo"), "/Ordering"));
            auto original = entry(child.getKey("/FontDescriptor"), "/FontFile2");
            auto gid = child.getKey("/CIDToGIDMap");
            if (!uni.isStream() && original.isStream()) {
                item[@"original"] = stream64(original, 100 * 1024 * 1024);
                if (gid.isStream())
                    item[@"originalMap"] = stream64(gid, 131072);
            }
        } else {
            auto diff = entry(enc, "/Differences");
            if (diff.isArray()) {
                NSMutableDictionary *dict = [NSMutableDictionary dictionary];
                int k = 0;
                for (auto part : diff.getArrayAsVector()) {
                    if (part.isInteger())
                        k = int(part.getIntValue() & 255);
                    else if (part.isName() && k < 256) {
                        dict[@(k).stringValue] = ns(part.getName().substr(1));
                        ++k;
                    }
                }
                item[@"diff"] = dict;
            }
        }
        [request addObject:item];
    }
    if (!request.count)
        throw runtime_error("页面或表单中未找到此字体绘制的文本");
    auto result = fontWorker(@{@"font" : spec, @"sources" : request});
    NSArray *plans = result[@"plans"];
    if (plans.count != active.size())
        throw runtime_error("字体映射数量不符");
    auto name = "/" + str(result[@"name"]);
    auto data = from64(result[@"data"]);
    auto stream = d.newStream(data);
    stream.getDict().replaceKey("/Length1", Obj::newInteger(data.size()));
    auto desc = Obj::parse("<< /Type /FontDescriptor /Flags 32 /StemV 80 /ItalicAngle 0 >>");
    desc.replaceKey("/FontName", Obj::newName(name));
    desc.replaceKey("/FontFile2", stream);
    for (NSString *key in @[ @"Ascent", @"Descent", @"CapHeight" ])
        desc.replaceKey("/" + str(key), n([result[key] doubleValue]));
    auto bbox = Obj::newArray();
    for (NSNumber *v in result[@"box"])
        bbox.appendItem(n(v.doubleValue));
    desc.replaceKey("/FontBBox", bbox);
    desc = d.makeIndirectObject(desc);
    Replacements tables;
    for (size_t i = 0; i < active.size(); i++) {
        auto font = active[i];
        NSDictionary *plan = plans[i];
        bool simple = !font.getKey("/Subtype").isNameAndEquals("/Type0");
        auto child =
            simple ? Obj::parse(
                         "<< /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> >>")
                   : font.getKey("/DescendantFonts").getArrayItem(0).shallowCopy();
        if (plan[@"mode"]) {
            font.replaceKey("/Encoding", Obj::newName(str(plan[@"mode"])));
            child.replaceKey("/CIDSystemInfo",
                             Obj::parse("<< /Registry (Adobe) /Ordering (Identity) /Supplement 0 >>"));
            auto &runs = tables[font.getObjGen()];
            for (NSString *key in plan[@"runs"])
                runs.emplace(from64(key), from64(plan[@"runs"][key]));
        }
        if (simple) {
            auto widths = font.getKey("/Widths"), first = font.getKey("/FirstChar");
            auto w = Obj::newArray();
            if (widths.isArray() && first.isInteger() && widths.getArrayNItems() > 0) {
                w.appendItem(first);
                w.appendItem(widths);
            } else {
                auto arr = Obj::newArray();
                for (NSNumber *width in plan[@"widths"])
                    arr.appendItem(n(width.doubleValue));
                w.appendItem(Obj::newInteger(0));
                w.appendItem(arr);
            }
            child.replaceKey("/W", w);
            auto cmap = d.newStream(from64(plan[@"encoding"]));
            cmap.getDict().replaceKey("/Type", Obj::newName("/CMap"));
            cmap.getDict().replaceKey("/CMapName", Obj::newName("/StudioByte"));
            cmap.getDict().replaceKey("/CIDSystemInfo", child.getKey("/CIDSystemInfo"));
            font.replaceKey("/Encoding", cmap);
            for (auto k : {"/Widths", "/FirstChar", "/LastChar", "/FontDescriptor", "/Name"})
                font.removeKey(k);
        }
        child.replaceKey("/Type", Obj::newName("/Font"));
        child.replaceKey("/Subtype", Obj::newName("/CIDFontType2"));
        child.replaceKey("/BaseFont", Obj::newName(name));
        child.replaceKey("/CIDToGIDMap", d.newStream(from64(plan[@"map"])));
        child.replaceKey("/FontDescriptor", desc);
        auto arr = Obj::newArray();
        arr.appendItem(d.makeIndirectObject(child));
        font.replaceKey("/DescendantFonts", arr);
        font.replaceKey("/Subtype", Obj::newName("/Type0"));
        font.replaceKey("/BaseFont", Obj::newName(name));
        font.replaceKey("/ToUnicode", d.newStream(from64(plan[@"unicode"])));
    }
    if (!tables.empty())
        for (auto &stream : streams)
            normalizeText(d, *stream, tables);
}
