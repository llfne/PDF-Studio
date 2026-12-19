#include <qpdf/QPDFOutlineDocumentHelper.hh>
#include <qpdf/QPDFOutlineObjectHelper.hh>
#include <qpdf/Buffer.hh>
#include <zlib.h>
#include <map>
#include <set>
#include <functional>

static NSString *ns(string const &s) { return [NSString stringWithUTF8String:s.c_str()] ?: @"�"; }
static Obj n(double x) { return Obj::newReal(x, 7); }
static Obj txt(NSString *s) { return Obj::newUnicodeString(str(s)); }
static string nameOf(Obj v) { return v.isName() ? v.getName() : ""; }
static NSString *textOf(Obj v) { return v.isString() ? ns(v.getUTF8Value()) : @""; }
static Obj entry(Obj v, string k) { return v.isDictionary() ? v.getKey(k) : Obj::newNull(); }
static NSArray *readMarks(QPDF &d) {
    NSMutableArray *result = [NSMutableArray array];
    map<QPDFObjGen, int> index;
    int i = 0;
    for (auto p : d.getAllPages())
        index[p.getObjGen()] = ++i;
    QPDFOutlineDocumentHelper outline(d);
    set<QPDFObjGen> seen;
    function<void(QPDFOutlineObjectHelper &, int)> add = [&](QPDFOutlineObjectHelper &item, int depth) {
        auto obj = item.getObjectHandle();
        if (depth > 64 || result.count > 100000 || !seen.insert(obj.getObjGen()).second)
            return;
        auto dest = item.getDest(), page = item.getDestPage();
        auto flags = obj.getKey("/F"), color = obj.getKey("/C");
        int style = flags.isInteger() ? int(flags.getIntValue()) : 0;
        double rgb[3] = {0, 0, 0};
        if (color.isArray() && color.getArrayNItems() == 3)
            for (int j = 0; j < 3; ++j) {
                auto v = color.getArrayItem(j);
                if (v.isNumber())
                    rgb[j] = clamp(v.getNumericValue(), 0., 1.);
            }
        NSString *hex = [NSString stringWithFormat:@"%02X%02X%02X", int(round(rgb[0] * 255)),
                                                   int(round(rgb[1] * 255)), int(round(rgb[2] * 255))];
        NSMutableDictionary *row = [@{
            @"title" : ns(item.getTitle()),
            @"page" : @(index[page.getObjGen()]),
            @"level" : @(depth),
            @"color" : hex,
            @"bold" : @((style & 2) != 0),
            @"italic" : @((style & 1) != 0),
            @"closed" : @(item.getCount() < 0)
        } mutableCopy];
        if (dest.isArray() && dest.getArrayNItems() >= 2) {
            string kind = nameOf(dest.getArrayItem(1));
            row[@"kind"] = ns(kind);
            NSMutableArray *args = [NSMutableArray array];
            for (int j = 2; j < dest.getArrayNItems() && j < 6; j++) {
                auto v = dest.getArrayItem(j);
                [args addObject:v.isNumber() ? (id) @(v.getNumericValue()) : [NSNull null]];
            }
            if (args.count)
                row[@"args"] = args;
        }
        auto action = obj.getKey("/A");
        if (nameOf(entry(action, "/S")) == "/URI")
            row[@"uri"] = textOf(entry(action, "/URI"));
        [result addObject:row];
        for (auto kid : item.getKids())
            add(kid, depth + 1);
    };
    for (auto kid : outline.getTopLevelOutlines())
        add(kid, 0);
    return result;
}
static void writeMarks(QPDF &d, NSArray *rows) {
    auto root = d.getRoot();
    if (!rows.count) {
        root.removeKey("/Outlines");
        return;
    }
    auto outline = d.makeIndirectObject(Obj::parse("<< /Type /Outlines >>"));
    root.replaceKey("/Outlines", outline);
    auto const &pages = d.getAllPages();
    vector<Obj> stack{outline}, nodes{outline};
    vector<int> parents{-1}, depthIndex{0}, counts{0};
    vector<bool> closed{false};
    for (NSDictionary *row in rows) {
        int level = clamp([row[@"level"] intValue], 0, min(64, int(stack.size() - 1))),
            p = [row[@"page"] intValue];
        stack.resize(level + 1);
        depthIndex.resize(level + 1);
        Obj parent = stack.back(), prev = parent.getKey("/Last"),
            node = d.makeIndirectObject(Obj::newDictionary());
        node.replaceKey("/Parent", parent);
        node.replaceKey("/Title", txt(row[@"title"]));
        if (prev.isNull())
            parent.replaceKey("/First", node);
        else {
            node.replaceKey("/Prev", prev);
            prev.replaceKey("/Next", node);
        }
        parent.replaceKey("/Last", node);
        if (p >= 1 && p <= int(pages.size())) {
            string kind = str(row[@"kind"]);
            if (kind.empty())
                kind = "/Fit";
            auto dest = Obj::newArray();
            dest.appendItem(pages[p - 1]);
            dest.appendItem(Obj::newName(kind));
            for (id v in row[@"args"])
                dest.appendItem(v == [NSNull null] ? Obj::newNull() : n([v doubleValue]));
            node.replaceKey("/Dest", dest);
        } else if ([row[@"uri"] length]) {
            auto a = Obj::parse("<< /S /URI >>");
            a.replaceKey("/URI", txt(row[@"uri"]));
            node.replaceKey("/A", a);
        }
        int style = ([row[@"bold"] boolValue] ? 2 : 0) | ([row[@"italic"] boolValue] ? 1 : 0);
        node.replaceKey("/F", Obj::newInteger(style));
        unsigned long color = strtoul(str(row[@"color"]).c_str(), nullptr, 16);
        auto rgb = Obj::newArray();
        for (int shift : {16, 8, 0})
            rgb.appendItem(n(((color >> shift) & 255) / 255.));
        node.replaceKey("/C", rgb);
        parents.push_back(depthIndex.back());
        depthIndex.push_back(int(nodes.size()));
        counts.push_back(0);
        closed.push_back([row[@"closed"] boolValue]);
        nodes.push_back(node);
        stack.push_back(node);
    }
    for (int i = int(nodes.size()) - 1; i >= 0; i--) {
        if (counts[i])
            nodes[i].replaceKey("/Count", Obj::newInteger(closed[i] ? -counts[i] : counts[i]));
        if (i)
            counts[parents[i]] += 1 + (closed[i] ? 0 : counts[i]);
    }
}
static NSDictionary *details(QPDF &doc) {
    auto info = doc.getTrailer().getKey("/Info");
    NSMutableDictionary *meta = [NSMutableDictionary dictionary];
    for (NSString *k in @[ @"Title", @"Author", @"Subject", @"Keywords", @"Creator", @"Producer" ])
        meta[k] = textOf(entry(info, "/" + str(k)));
    NSMutableArray *links = [NSMutableArray array];
    auto root = doc.getRoot();
    NSMutableDictionary *prefs = [NSMutableDictionary dictionary];
    for (auto key : {"/PageLayout", "/PageMode"})
        if (root.getKey(key).isName())
            prefs[ns(key)] = ns(root.getKey(key).getName());
    auto viewer = root.getKey("/ViewerPreferences");
    if (viewer.isDictionary())
        for (auto const &pair : viewer.getDictAsMap()) {
            auto v = pair.second;
            if (v.isBool() || v.isName())
                prefs[ns(pair.first)] = ns(v.unparse());
        }
    NSMutableArray *labels = [NSMutableArray array];
    if (root.hasKey("/PageLabels")) {
        set<QPDFObjGen> seen;
        function<void(Obj, int)> visit = [&](Obj obj, int depth) {
            if (depth > 32 || !obj.isDictionary() ||
                (obj.isIndirect() && !seen.insert(obj.getObjGen()).second))
                return;
            auto nums = obj.getKey("/Nums"), kids = obj.getKey("/Kids");
            if (kids.isArray())
                for (auto kid : kids.getArrayAsVector())
                    visit(kid, depth + 1);
            if (nums.isArray())
                for (int i = 0; i + 1 < nums.getArrayNItems(); i += 2) {
                    auto pn = nums.getArrayItem(i), l = nums.getArrayItem(i + 1);
                    if (!pn.isInteger() || !l.isDictionary() || pn.getIntValue() < 0 ||
                        pn.getIntValue() > 100000000)
                        continue;
                    auto st = l.getKey("/St"), style = l.getKey("/S");
                    [labels addObject:@{
                        @"page" : @(pn.getIntValue() + 1),
                        @"start" : @(st.isInteger() ? st.getIntValue() : 1),
                        @"style" : style.isName() ? ns(style.getName()) : @"-",
                        @"prefix" : textOf(l.getKey("/P"))
                    }];
                }
        };
        visit(root.getKey("/PageLabels"), 0);
    }
    map<QPDFObjGen, int> pageIndex;
    int pi = 0;
    for (auto p : doc.getAllPages())
        pageIndex[p.getObjGen()] = ++pi;
    int i = 0;
    for (auto p : doc.getAllPages()) {
        ++i;
        auto annots = p.getKey("/Annots");
        if (!annots.isArray())
            continue;
        for (int j = 0; j < annots.getArrayNItems(); j++) {
            auto a = annots.getArrayItem(j);
            if (nameOf(entry(a, "/Subtype")) != "/Link")
                continue;
            auto rect = entry(a, "/Rect"), dest = entry(a, "/Dest");
            if (!dest.isArray())
                dest = entry(entry(a, "/A"), "/D");
            int target = 0;
            if (dest.isArray() && dest.getArrayNItems() && dest.getArrayItem(0).isIndirect())
                target = pageIndex[dest.getArrayItem(0).getObjGen()];
            NSMutableArray *coords = [NSMutableArray array];
            if (rect.isRectangle())
                for (auto v : rect.getArrayAsVector())
                    [coords addObject:@(v.getNumericValue())];
            [links addObject:@{
                @"target" : @(target),
                @"rect" : coords,
                @"page" : @(i),
                @"index" : @(j),
                @"url" : textOf(entry(entry(a, "/A"), "/URI"))
            }];
        }
    }
    NSArray *marks = @[];
    bool failed = false;
    try {
        marks = readMarks(doc);
    } catch (exception const &) {
        failed = true;
    }
    return @{
        @"meta" : meta,
        @"labels" : labels,
        @"preferences" : prefs,
        @"links" : links,
        @"marks" : marks,
        @"owner" : @(!doc.isEncrypted() || doc.ownerPasswordMatched()),
        @"outlineFailed" : @(failed)
    };
}
static NSDictionary *scanObjects(QPDF &doc) {
    NSMutableArray *rows = [NSMutableArray array];
    for (auto v : doc.getAllObjects()) {
        auto dict = v.isStream() ? v.getDict() : v;
        NSMutableDictionary *keys = [NSMutableDictionary dictionary];
        auto put = [&](string name, string value) {
            keys[ns(name)] = value.size() > 65536 ? @"<large object>" : ns(value);
        };
        string type = dict.getTypeName();
        if (dict.isDictionary()) {
            for (auto &kv : dict.getDictAsMap())
                put(kv.first, kv.second.unparse());
            type = nameOf(dict.getKey("/Type")) + " " + nameOf(dict.getKey("/Subtype"));
            if (type == " ")
                type = "dictionary";
        } else if (dict.isArray()) {
            for (int j = 0; j < dict.getArrayNItems(); ++j)
                put(to_string(j), dict.getArrayItem(j).unparse());
        } else
            put("value", dict.unparseResolved());
        [rows addObject:@{
            @"number" : @(v.getObjectID()),
            @"generation" : @(v.getGeneration()),
            @"type" : ns(type),
            @"stream" : @(v.isStream()),
            @"keys" : keys
        }];
    }
    return @{@"objects" : rows};
}
static void updateLinks(QPDF &d, NSDictionary *opt) {
    auto const &pages = d.getAllPages();
    for (NSDictionary *op in opt[@"linkEdits"]) {
        int page = [op[@"page"] intValue] - 1, idx = [op[@"index"] intValue];
        if (page < 0 || page >= int(pages.size()))
            throw runtime_error("链接页码超出范围");
        auto p = pages[page], arr = p.getKey("/Annots");
        arr = arr.isArray() ? arr.shallowCopy() : Obj::newArray();
        p.replaceKey("/Annots", arr);
        auto a = Obj::parse("<< /Type /Annot /Subtype /Link /Border [0 0 0] >>");
        if (idx >= 0) {
            if (idx >= arr.getArrayNItems())
                throw runtime_error("链接索引失效");
            if ([op[@"remove"] boolValue]) {
                arr.eraseItem(idx);
                continue;
            }
            a = arr.getArrayItem(idx);
            a.removeKey("/Dest");
        } else {
            auto rect = Obj::newArray();
            for (NSNumber *v in op[@"rect"])
                rect.appendItem(n(v.doubleValue));
            a.replaceKey("/Rect", rect);
            if (!rect.isRectangle())
                throw runtime_error("链接坐标无效");
        }
        int target = [op[@"target"] intValue];
        if (target > 0 && target <= int(pages.size())) {
            a.removeKey("/A");
            auto dest = Obj::newArray();
            dest.appendItem(pages[target - 1]);
            dest.appendItem(Obj::newName("/Fit"));
            a.replaceKey("/Dest", dest);
        } else {
            auto action = Obj::parse("<< /S /URI >>");
            action.replaceKey("/URI", Obj::newString(str(op[@"url"])));
            a.replaceKey("/A", action);
        }
        if (idx < 0) {
            auto same = [&](Obj old) {
                auto rect = entry(old, "/Rect");
                if (nameOf(entry(old, "/Subtype")) != "/Link" || !rect.isRectangle())
                    return false;
                for (int j = 0; j < 4; j++)
                    if (abs(rect.getArrayItem(j).getNumericValue() -
                            a.getKey("/Rect").getArrayItem(j).getNumericValue()) > 0.001)
                        return false;
                auto act = entry(old, "/A");
                if (target <= 0)
                    return nameOf(entry(act, "/S")) == "/URI" &&
                           [textOf(entry(act, "/URI")) isEqualToString:op[@"url"]];
                auto dest = old.getKey("/Dest");
                if (!dest.isArray() && nameOf(entry(act, "/S")) == "/GoTo")
                    dest = entry(act, "/D");
                return target <= int(pages.size()) && dest.isArray() && dest.getArrayNItems() == 2 &&
                       dest.getArrayItem(0).isSameObjectAs(pages[target-1]) &&
                       dest.getArrayItem(1).isNameAndEquals("/Fit");
            };
            auto items = arr.getArrayAsVector();
            if (none_of(items.begin(), items.end(), same))
                arr.appendItem(d.makeIndirectObject(a));
        }
    }
}
#include "Pictures.hpp"
#include "Compress.hpp"
static thread_local int changedImages = 0, keptImages = 0;
static void recompressBW(QPDF &d, string mode) {
    for (auto v : d.getAllObjects()) {
        if (!v.isStream())
            continue;
        auto m = v.getDict(), bits = m.getKey("/BitsPerComponent");
        if (nameOf(m.getKey("/Subtype")) != "/Image" || !bits.isInteger() || bits.getIntValue() != 1)
            continue;
        if (!m.getKey("/ColorSpace").isNameAndEquals("/DeviceGray") && !m.getKey("/ColorSpace").isArray() &&
            !m.hasKey("/ImageMask"))
            continue;
        if (m.getKey("/ColorSpace").isArray() &&
            !m.getKey("/ColorSpace").getArrayItem(0).isNameAndEquals("/Indexed"))
            continue;
        try {
            if (Bilevel::compress(v, mode)) {
                changedImages++;
                continue;
            }
        } catch (exception const &) {
        }
        keptImages++;
    }
}
#include "Cleanup.hpp"
#include "Structure.hpp"
static void applyTools(QPDF &d, NSDictionary *opt) {
    auto root = d.getRoot(), trailer = d.getTrailer();
    if (opt[@"marks"])
        writeMarks(d, opt[@"marks"]);
    if (opt[@"metadata"]) {
        auto info = trailer.getKey("/Info");
        if (!info.isDictionary()) {
            info = d.makeIndirectObject(Obj::newDictionary());
            trailer.replaceKey("/Info", info);
        }
        for (NSString *key in opt[@"metadata"]) {
            NSString *value = opt[@"metadata"][key];
            if (value.length)
                info.replaceKey("/" + str(key), txt(value));
            else
                info.removeKey("/" + str(key));
        }
    }
    if ([opt[@"clearMeta"] boolValue]) {
        root.removeKey("/Metadata");
        trailer.removeKey("/Info");
    }
    if (opt[@"view"])
        root.replaceKey("/PageMode", Obj::newName(str(opt[@"view"])));
    if (opt[@"layout"])
        root.replaceKey("/PageLayout", Obj::newName(str(opt[@"layout"])));
    if (opt[@"rtl"]) {
        auto prefs = root.getKey("/ViewerPreferences");
        if (!prefs.isDictionary())
            prefs = Obj::newDictionary();
        prefs.replaceKey("/Direction", Obj::newName([opt[@"rtl"] boolValue] ? "/R2L" : "/L2R"));
        root.replaceKey("/ViewerPreferences", prefs);
    }
    if (opt[@"viewerFlags"]) {
        auto vp = root.getKey("/ViewerPreferences");
        if (!vp.isDictionary())
            vp = Obj::newDictionary();
        for (NSString *key in opt[@"viewerFlags"])
            vp.replaceKey(str(key), Obj::newBool([opt[@"viewerFlags"][key] boolValue]));
        root.replaceKey("/ViewerPreferences", vp);
    }
    if (opt[@"labels"])
        setLabels(d, @[ opt[@"labels"] ]);
    if (opt[@"labelSections"])
        setLabels(d, opt[@"labelSections"]);
    cleanup(d, opt);
    if ([opt[@"cleanActions"] boolValue]) {
        root.removeKey("/OpenAction");
        root.removeKey("/AA");
        auto names = root.getKey("/Names");
        if (names.isDictionary())
            names.removeKey("/JavaScript");
        for (auto v : d.getAllObjects())
            if (v.isDictionary()) {
                v.removeKey("/AA");
                auto a = v.getKey("/A");
                auto s = nameOf(entry(a, "/S"));
                if (s == "/JavaScript" || s == "/Launch")
                    v.removeKey("/A");
            }
    }
    if (opt[@"pageSettings"]) {
        auto const &pages = d.getAllPages();
        for (NSDictionary *row in opt[@"pageSettings"]) {
            for (NSNumber *index in row[@"pages"]) {
                if (index.intValue <= 0 || index.intValue > int(pages.size()))
                    throw runtime_error("页面范围不正确");
                auto p = pages.at(index.intValue - 1);
                p.replaceKey("/Rotate", Obj::newInteger([row[@"rotation"] intValue]));
                for (auto k : {"/MediaBox", "/CropBox", "/TrimBox", "/BleedBox", "/ArtBox"}) {
                    NSArray *a = row[@"rects"][ns(k)];
                    if (a.count != 4)
                        continue;
                    auto rect = Obj::newArray();
                    for (NSNumber *coord in a)
                        rect.appendItem(n(coord.doubleValue));
                    p.replaceKey(k, rect);
                }
                QPDFPageObjectHelper ph(p);
                auto m = ph.getMediaBox().getArrayAsRectangle(), c = ph.getCropBox().getArrayAsRectangle();
                if (max(m.llx, c.llx) >= min(m.urx, c.urx) || max(m.lly, c.lly) >= min(m.ury, c.ury))
                    throw runtime_error("截取边框与页面边框没有交集");
            }
        }
    }
    if (opt[@"rotations"]) {
        int i = 0;
        for (auto p : d.getAllPages()) {
            NSNumber *angle = opt[@"rotations"][i++];
            p.replaceKey("/Rotate", Obj::newInteger(angle.intValue));
        }
    }
    if (opt[@"linkEdits"])
        updateLinks(d, opt);
    if ([opt[@"bw"] boolValue])
        recompressBW(d, str(opt[@"bwMode"]));
    if (opt[@"node"])
        editNode(d, opt[@"node"]);
    for (NSDictionary *op in opt[@"nodes"])
        editNode(d, op);
}

static void addLayer(QPDF &d, NSString *path, bool invisible, NSArray *selection) {
    NSSet *selected = selection ? [NSSet setWithArray:selection] : nil;
    QPDF ocr;
    ocr.processFile(str(path).c_str());
    ocr.setImmediateCopyFrom(true);
    auto const &pages = d.getAllPages();
    auto const &layers = ocr.getAllPages();
    if (pages.size() != layers.size())
        throw runtime_error("文字层页数不符");
    for (size_t i = 0; i < pages.size(); i++) {
        if (selected && ![selected containsObject:@(i+1)])
            continue;
        auto p = pages[i];
        QPDFPageObjectHelper page(p);
        auto form = d.copyForeignObject(QPDFPageObjectHelper(layers[i]).getFormXObjectForPage(false));
        auto res = page.getAttribute("/Resources", false);
        res = res.isDictionary() ? res.shallowCopy() : Obj::newDictionary();
        p.replaceKey("/Resources", res);
        auto add = [&](string type, string prefix, Obj value) {
            auto dict = res.getKey(type);
            dict = dict.isDictionary() ? dict.shallowCopy() : Obj::newDictionary();
            int j = 1;
            while (dict.hasKey(prefix + to_string(j)))
                j++;
            string key = prefix + to_string(j);
            dict.replaceKey(key, value);
            res.replaceKey(type, dict);
            return key;
        };
        auto x = add("/XObject", "/StudioText", form);
        string effect;
        if (invisible)
            effect = add("/ExtGState", "/StudioGS", Obj::parse("<< /Type /ExtGState /ca 0 /CA 0 >>")) +
                     " gs BT 3 Tr ET ";
        auto m = page.getMediaBox().getArrayAsRectangle(), b = page.getCropBox().getArrayAsRectangle();
        double left = max(m.llx, b.llx), bottom = max(m.lly, b.lly), right = min(m.urx, b.urx),
               top = min(m.ury, b.ury);
        auto r = page.getAttribute("/Rotate", false);
        int rot = r.isInteger() ? int((r.getIntValue() % 360 + 360) % 360) : 0;
        string cm = "1 0 0 1 " + num(left) + " " + num(bottom);
        if (rot == 90)
            cm = "0 1 -1 0 " + num(right) + " " + num(bottom);
        if (rot == 180)
            cm = "-1 0 0 -1 " + num(right) + " " + num(top);
        if (rot == 270)
            cm = "0 -1 1 0 " + num(left) + " " + num(top);
        page.addPageContents(d.newStream("q\n"), true);
        page.addPageContents(d.newStream("\nQ\nq " + cm + " cm " + effect + x + " Do Q\n"),
                             false);
    }
}
#include "CID.hpp"
