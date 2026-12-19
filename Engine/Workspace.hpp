// These operations work on the selected page tree before it is serialized.
static void insertBlanks(QPDF &doc, NSArray *blanks) {
    for (NSDictionary *row in blanks) {
        NSUInteger i = [row[@"at"] unsignedIntegerValue];
        double w = [row[@"w"] doubleValue], h = [row[@"h"] doubleValue];
        double unit = [row[@"unit"] doubleValue];
        auto const &pages = doc.getAllPages();
        if (i > pages.size() || !(w > 0 && h > 0 && w < 1e8 && h < 1e8 && unit > 0 && unit <= 75000))
            throw runtime_error("插入空白页的尺寸或位置无效");
        auto p = doc.makeIndirectObject(Obj::parse("<< /Type /Page /Resources << >> /Rotate 0 >>"));
        auto rect = Obj::newArray(vector<Obj>{n(0), n(0), n(w), n(h)});
        p.replaceKey("/MediaBox", rect);
        p.replaceKey("/CropBox", rect);
        if (unit != 1)
            p.replaceKey("/UserUnit", n(unit));
        if (i == pages.size())
            doc.addPage(p, false);
        else
            doc.addPageAt(p, true, pages[i]);
    }
}

// Clone annotation arrays before editing: qpdf can share them across repeated pages.
static void trimAnnotations(QPDF &doc, Obj page, NSArray *box) {
    auto list = page.getKey("/Annots");
    if (!list.isArray() || !box.count)
        return;
    auto output = Obj::newArray();
    for (auto a : list.getArrayAsVector()) {
        auto rect = entry(a, "/Rect");
        if (!rect.isRectangle() || nameOf(entry(a, "/Subtype")) == "/Widget" || a.hasKey("/Popup") ||
            a.hasKey("/Parent") || a.hasKey("/IRT"))
            throw runtime_error("此页含表单或关联批注，请先排除此页再切分");
        auto b = rect.getArrayAsRectangle();
        if (max(b.llx, b.urx) <= [box[0] doubleValue] || max(b.lly, b.ury) <= [box[1] doubleValue] ||
            min(b.llx, b.urx) >= [box[2] doubleValue] || min(b.lly, b.ury) >= [box[3] doubleValue])
            continue;
        auto copy = a.shallowCopy();
        copy.replaceKey("/P", page);
        output.appendItem(doc.makeIndirectObject(copy));
    }
    page.replaceKey("/Annots", output);
}

static void alignAnnotations(Obj page, NSArray *matrix) {
    auto list = page.getKey("/Annots");
    if (!list.isArray())
        return;
    double v[6];
    for (int i = 0; i < 6; ++i)
        v[i] = [matrix[i] doubleValue];
    auto point = [&](double x, double y) {
        return pair{v[0] * x + v[2] * y + v[4], v[1] * x + v[3] * y + v[5]};
    };
    auto transform = [&](Obj array) {
        if (!array.isArray() || array.getArrayNItems() % 2)
            throw runtime_error("批注坐标无效，已停止纠偏");
        auto out = Obj::newArray();
        for (int j = 0; j < array.getArrayNItems(); j += 2) {
            auto x = array.getArrayItem(j), y = array.getArrayItem(j + 1);
            if (!x.isNumber() || !y.isNumber())
                throw runtime_error("批注坐标无效，已停止纠偏");
            auto [u, w] = point(x.getNumericValue(), y.getNumericValue());
            out.appendItem(n(u));
            out.appendItem(n(w));
        }
        return out;
    };
    for (auto a : list.getArrayAsVector()) {
        auto rect = entry(a, "/Rect");
        if (!rect.isRectangle() || a.hasKey("/AP") || nameOf(entry(a, "/Subtype")) == "/Widget" ||
            a.hasKey("/RD") || a.hasKey("/Path"))
            throw runtime_error("纠偏范围含表单或复杂批注，为防止错位，请仅选择普通扫描页");
        auto b = rect.getArrayAsRectangle();
        double l = INFINITY, r = -INFINITY, t = -INFINITY, u = INFINITY;
        for (double x : {b.llx, b.urx})
            for (double y : {b.lly, b.ury}) {
                auto [xx, yy] = point(x, y);
                l = min(l, xx);
                r = max(r, xx);
                u = min(u, yy);
                t = max(t, yy);
            }
        a.replaceKey("/Rect", Obj::newArray(vector<Obj>{n(l), n(u), n(r), n(t)}));
        for (auto key : {"/QuadPoints", "/L", "/Vertices", "/CL"})
            if (a.hasKey(key))
                a.replaceKey(key, transform(a.getKey(key)));
        if (a.hasKey("/InkList")) {
            auto out = Obj::newArray();
            for (auto path : a.getKey("/InkList").getArrayAsVector())
                out.appendItem(transform(path));
            a.replaceKey("/InkList", out);
        }
    }
}

// Only ordinary RGB image XObjects are eligible. Leave text, vectors, indexed colours,
// colour profiles, masks and alternate decodes alone.
static bool photoCandidate(Obj image, int limit, double quality) {
    auto m = image.getDict();
    if (!m.getKey("/ColorSpace").isNameAndEquals("/DeviceRGB") || !m.getKey("/BitsPerComponent").isInteger() ||
        m.getKey("/BitsPerComponent").getIntValue() != 8)
        return false;
    for (auto key : {"/SMask", "/Mask", "/Decode", "/ImageMask", "/Alternates", "/SMaskInData", "/F"})
        if (m.hasKey(key))
            return false;
    auto width = m.getKey("/Width"), height = m.getKey("/Height");
    if (!width.isInteger() || !height.isInteger())
        return false;
    auto w = width.getIntValue(), h = height.getIntValue();
    if (min(w, h) < 64 || max(w, h) > 20000 || w * h < 65536 || w * h > 32000000)
        return false;
    auto filters = m.getKey("/Filter");
    for (auto f : filters.isArray() ? filters.getArrayAsVector() : vector<Obj>{filters})
        if (!f.isNull() && !f.isNameAndEquals("/DCTDecode") && !f.isNameAndEquals("/FlateDecode") &&
            !f.isNameAndEquals("/ASCII85Decode"))
            return false;
    auto bytes = image.getStreamData(qpdf_dl_all);
    if (bytes->getSize() != size_t(w * h * 3))
        return false;
    auto src = CGDataProviderCreateWithData(nullptr, bytes->getBuffer(), bytes->getSize(), nullptr);
    auto rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto raw = CGImageCreate(w, h, 8, 24, w * 3, rgb, kCGImageAlphaNone, src, nullptr, false,
                             kCGRenderingIntentDefault);
    CGDataProviderRelease(src);
    double scale = min(1., double(limit) / max(w, h));
    size_t x = max(1L, lround(w * scale)), y = max(1L, lround(h * scale));
    auto ctx = CGBitmapContextCreate(nullptr, x, y, 8, 0, rgb, kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(rgb);
    if (!ctx || !raw) {
        if (ctx)
            CGContextRelease(ctx);
        if (raw)
            CGImageRelease(raw);
        return false;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, x, y), raw);
    CGImageRelease(raw);
    auto scaled = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!scaled)
        return false;
    auto data = [NSMutableData data];
    auto dest =
        CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data, CFSTR("public.jpeg"), 1, nullptr);
    bool ok = false;
    if (dest) {
        CGImageDestinationAddImage(
            dest, scaled,
            (__bridge CFDictionaryRef)
                @{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality : @(quality)});
        ok = CGImageDestinationFinalize(dest);
        CFRelease(dest);
    }
    CGImageRelease(scaled);
    if (!ok || !data.length || data.length >= image.getRawStreamData()->getSize())
        return false;
    auto check = CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr);
    if (!check)
        return false;
    auto decoded = CGImageSourceCreateImageAtIndex(check, 0, nullptr);
    CFRelease(check);
    if (!decoded)
        return false;
    ok = CGImageGetWidth(decoded) == x && CGImageGetHeight(decoded) == y &&
         CGColorSpaceGetModel(CGImageGetColorSpace(decoded)) == kCGColorSpaceModelRGB;
    CGImageRelease(decoded);
    if (!ok)
        return false;
    image.replaceStreamData(string((char const *)data.bytes, data.length), Obj::newName("/DCTDecode"),
                            Obj::newNull());
    m.replaceKey("/Width", Obj::newInteger(x));
    m.replaceKey("/Height", Obj::newInteger(y));
    return true;
}
static void optimizePhotos(QPDF &doc, NSDictionary *opt) {
    int limit = [opt[@"edge"] intValue];
    double quality = [opt[@"quality"] doubleValue];
    if (limit < 512 || limit > 8192 || !(quality >= 0.2 && quality <= 1))
        throw runtime_error("图片压缩参数无效");
    for (auto image : doc.getAllObjects()) {
        if (!image.isStream() || !image.getDict().getKey("/Subtype").isNameAndEquals("/Image"))
            continue;
        @autoreleasepool {
            if (photoCandidate(image, limit, quality))
                ++changedImages;
            else
                ++keptImages;
        }
    }
}
