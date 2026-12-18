#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <CommonCrypto/CommonDigest.h>
#include <memory>

// C entry points used from the pinned arm64 build of PDFium. All handles are
// owned by the short-lived helper. No changes are written back to the input.
namespace Pictures {
using Ref = void *;
extern "C" {
void FPDF_InitLibrary();
Ref FPDF_LoadDocument(const char *, const char *);
Ref FPDF_LoadMemDocument64(const void *, size_t, const char *);
void FPDF_CloseDocument(Ref);
Ref FPDF_LoadPage(Ref, int);
void FPDF_ClosePage(Ref);
int FPDFPage_CountObjects(Ref);
Ref FPDFPage_GetObject(Ref, int);
int FPDFPageObj_GetType(Ref);
int FPDFFormObj_CountObjects(Ref);
Ref FPDFFormObj_GetObject(Ref, unsigned long);
int FPDFImageObj_GetImagePixelSize(Ref, unsigned *, unsigned *);
int FPDFImageObj_SetMatrix(Ref, double, double, double, double, double, double);
Ref FPDFImageObj_GetRenderedBitmap(Ref, Ref, Ref);
Ref FPDFImageObj_GetBitmap(Ref);
int FPDFBitmap_GetWidth(Ref);
int FPDFBitmap_GetHeight(Ref);
int FPDFBitmap_GetFormat(Ref);
int FPDFBitmap_GetStride(Ref);
void *FPDFBitmap_GetBuffer(Ref);
void FPDFBitmap_Destroy(Ref);
}
static void init() {
    static bool started = []() {
        FPDF_InitLibrary();
        return true;
    }();
    (void)started;
}
using Handle = unique_ptr<void, void (*)(void *)>;
static string rgba(Ref bmp, unsigned w, unsigned h) {
    if (!bmp || FPDFBitmap_GetWidth(bmp) != int(w) || FPDFBitmap_GetHeight(bmp) != int(h))
        return {};
    int format = FPDFBitmap_GetFormat(bmp), stride = FPDFBitmap_GetStride(bmp);
    if (format < 1 || format > 5)
        return {};
    unsigned bpp = format == 1 ? 1 : format == 2 ? 3 : 4;
    auto src = (unsigned char *)FPDFBitmap_GetBuffer(bmp);
    if (!src || stride < int(w * bpp))
        return {};
    string out(size_t(w) * h * 4, 0);
    auto dst = (unsigned char *)out.data();
    for (unsigned y = 0; y < h; y++) {
        auto p = src + size_t(y) * stride;
        for (unsigned x = 0; x < w; x++, p += bpp, dst += 4) {
            auto a = format >= 4 ? p[3] : 255;
            for (int c = 0; c < 3; c++) {
                int value = p[format == 1 ? 0 : 2 - c];
                dst[c] = format == 5 && a ? min(255, (value * 255 + a / 2) / a) : value;
            }
            dst[3] = a;
        }
    }
    return out;
}
static NSData *png(string const &data, unsigned w, unsigned h) {
    auto cs = CGColorSpaceCreateDeviceRGB();
    auto provider = CGDataProviderCreateWithData(nullptr, data.data(), data.size(), nullptr);
    auto image = CGImageCreate(w, h, 8, 32, w * 4, cs, kCGImageAlphaLast, provider, nullptr, false,
                               kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(cs);
    if (!image)
        return nil;
    NSMutableData *out = [NSMutableData data];
    auto dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out, CFSTR("public.png"), 1, nil);
    if (dest)
        CGImageDestinationAddImage(dest, image, nil);
    bool ok = dest && CGImageDestinationFinalize(dest);
    if (dest)
        CFRelease(dest);
    CGImageRelease(image);
    return ok ? out : nil;
}
static NSDictionary *extract(NSDictionary *input, NSDictionary *opts) {
    init();
    Handle doc(FPDF_LoadDocument(str(input[@"path"]).c_str(), str(input[@"password"]).c_str()),
               FPDF_CloseDocument);
    if (!doc)
        throw runtime_error("PDFium 无法读取此文件，可改用原始数据模式");
    NSString *folder = opts[@"folder"];
    int total = 0, skipped = 0, duplicates = 0, visited = 0;
    set<string> seen;
    for (NSNumber *nr in opts[@"pages"]) {
        @autoreleasepool {
            int number = nr.intValue;
            Handle page(FPDF_LoadPage(doc.get(), number - 1), FPDF_ClosePage);
            if (!page)
                throw runtime_error("读取图片所在页失败");
            function<void(Ref, int)> walk = [&](Ref parent, int depth) {
                if (depth > 32) {
                    skipped++;
                    return;
                }
                int count = depth ? FPDFFormObj_CountObjects(parent) : FPDFPage_CountObjects(parent);
                for (int i = 0; i < count; i++)
                    @autoreleasepool {
                        if (++visited > 2000000)
                            throw runtime_error("页面对象过多，请缩小提取页码范围");
                        auto obj = depth ? FPDFFormObj_GetObject(parent, i) : FPDFPage_GetObject(parent, i);
                        if (!obj)
                            continue;
                        int type = FPDFPageObj_GetType(obj);
                        if (type == 5) {
                            walk(obj, depth + 1);
                            continue;
                        }
                        if (type != 3)
                            continue;
                        unsigned w = 0, h = 0;
                        if (!FPDFImageObj_GetImagePixelSize(obj, &w, &h) || !w || !h || w > 100000 ||
                            h > 100000 || uint64_t(w) * h > 64000000) {
                            skipped++;
                            continue;
                        }
                        if (w < [opts[@"minWidth"] unsignedIntValue] ||
                            h < [opts[@"minHeight"] unsignedIntValue])
                            continue;
                        if (!FPDFImageObj_SetMatrix(obj, w, 0, 0, h, 0, 0)) {
                            skipped++;
                            continue;
                        }
                        Handle bmp(FPDFImageObj_GetRenderedBitmap(doc.get(), page.get(), obj),
                                   FPDFBitmap_Destroy);
                        auto data = rgba(bmp.get(), w, h);
                        if (data.empty()) {
                            skipped++;
                            continue;
                        }
                        if ([opts[@"dedup"] boolValue]) {
                            unsigned char hash[CC_SHA256_DIGEST_LENGTH];
                            CC_SHA256(data.data(), CC_LONG(data.size()), hash);
                            if (!seen.insert(to_string(w) + ":" + string((char *)hash, sizeof hash)).second) {
                                duplicates++;
                                continue;
                            }
                        }
                        NSData *encoded = png(data, w, h);
                        if (!encoded) {
                            skipped++;
                            continue;
                        }
                        NSString *file = [NSString stringWithFormat:@"%04d_img%04d.png", number, ++total];
                        if (![encoded writeToFile:[folder stringByAppendingPathComponent:file]
                                          options:NSDataWritingWithoutOverwriting
                                            error:nil])
                            throw runtime_error("无法保存图片，请检查目标文件夹");
                    }
            };
            walk(page.get(), 0);
        }
    }
    return @{
        @"message" :
            [NSString stringWithFormat:@"已提取 %d 张 PNG，去重 %d 张，跳过 %d 个不兼容或过大的对象。", total,
                                       duplicates, skipped]
    };
}
} // namespace Pictures
