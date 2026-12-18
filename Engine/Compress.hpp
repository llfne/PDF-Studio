// Encode only generic bitmap regions. No text recognition, symbol matching or
// shared dictionaries. Each candidate is decoded and compared before adoption.
#include "../Vendor/jbig2enc/jbig2arith.h"
namespace Bilevel {
extern "C" {
void *TIFFFdOpen(int, const char *, const char *);
int TIFFSetField(void *, uint32_t, ...);
long TIFFWriteEncodedStrip(void *, uint32_t, void *, long);
void TIFFClose(void *);
}
static string group4(string bytes, unsigned w, unsigned h) {
    for (char &ch : bytes)
        ch = ~ch; // TIFF WhiteIsZero
    string path = str([NSTemporaryDirectory() stringByAppendingPathComponent:@"studio-XXXXXX"]);
    int fd = mkstemp(path.data());
    if (fd < 0)
        return {};
    unlink(path.c_str());
    int writer = dup(fd);
    if (writer < 0) {
        close(fd);
        return {};
    }
    auto t = TIFFFdOpen(writer, "memory", "wl");
    if (!t) {
        close(writer);
        close(fd);
        return {};
    }
    bool ok = TIFFSetField(t, 256, w) && TIFFSetField(t, 257, h) && TIFFSetField(t, 258, 1) &&
              TIFFSetField(t, 259, 4) && TIFFSetField(t, 262, 0) && TIFFSetField(t, 277, 1) &&
              TIFFSetField(t, 278, h) && TIFFSetField(t, 284, 1) &&
              TIFFWriteEncodedStrip(t, 0, bytes.data(), bytes.size()) > 0;
    TIFFClose(t);
    auto size = lseek(fd, 0, SEEK_END);
    if (!ok || size <= 8 || size > 128 * 1024 * 1024) {
        close(fd);
        return {};
    }
    string data(size, 0);
    auto got = pread(fd, data.data(), size, 0);
    close(fd);
    if (got != size)
        return {};
    auto readInt = [&](size_t pos) -> uint32_t {
        uint32_t v = 0;
        if (pos + 4 <= data.size())
            memcpy(&v, data.data() + pos, 4);
        return v;
    };
    size_t offset = readInt(4);
    if (offset + 2 > data.size())
        return {};
    unsigned fields = readInt(offset) & 65535;
    size_t start = 0, len = 0;
    for (unsigned i = 0; i < fields; ++i) {
        size_t p = offset + 2 + i * 12;
        if (p + 12 > data.size())
            return {};
        int tag = readInt(p) & 65535;
        if (tag == 273)
            start = readInt(p + 8);
        if (tag == 279)
            len = readInt(p + 8);
    }
    if (!start || !len || start + len > data.size())
        return {};
    return data.substr(start, len);
}
static string big(uint32_t v) {
    uint32_t n = htonl(v);
    return string((char *)&n, 4);
}
static string arithmetic(string const &data, unsigned w, unsigned h) {
    size_t stride = (w + 31) / 32;
    vector<uint32_t> packed(stride * h, 0);
    for (unsigned y = 0; y < h; y++)
        for (unsigned x = 0; x < w; x++)
            if (!(data[y * ((w + 7) / 8) + x / 8] & (0x80 >> (x % 8))))
                packed[stride * y + x / 32] |= uint32_t(1) << (31 - x % 32);
    jbig2enc_ctx context{};
    jbig2enc_init(&context);
    jbig2enc_bitimage(&context, (uint8_t *)packed.data(), w, h, true);
    jbig2enc_final(&context);
    string encoded(jbig2enc_datasize(&context), 0);
    jbig2enc_tobuffer(&context, (uint8_t *)encoded.data());
    jbig2enc_dealloc(&context);
    return encoded;
}
static string jbig2(string const &mmr, unsigned w, unsigned h, bool arith = false) {
    auto segment = [](int id, int type, string const &payload) {
        return big(id) + char(type) + char(0) + char(1) + big(payload.size()) + payload;
    };
    auto geometry = big(w) + big(h) + big(0) + big(0);
    return segment(1, 48, geometry + string(3, 0)) +
           segment(2, 38,
                   geometry + char(0) +
                       (arith ? string("\x08\x03\xff\xfd\xff\x02\xfe\xfe\xfe", 9) : string(1, 1)) + mmr);
}
static string decoded(string const &stream, string const &filters, unsigned w, unsigned h) {
    using namespace Pictures;
    Pictures::init();
    auto sw = to_string(w), sh = to_string(h);
    string pdf = "%PDF-1.7\n";
    vector<size_t> starts;
    auto object = [&](string const &value) {
        starts.push_back(pdf.size());
        pdf += to_string(starts.size()) + " 0 obj\n" + value + "\nendobj\n";
    };
    object("<< /Type /Catalog /Pages 2 0 R >>");
    object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>");
    object("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 10 10] /Resources << /XObject << /I 5 0 R >> >> "
           "/Contents 4 0 R >>");
    object("<< /Length 6 >>\nstream\n/I Do\nendstream");
    object("<< /Type /XObject /Subtype /Image /ColorSpace /DeviceGray /BitsPerComponent 1 /Width " + sw +
           " /Height " + sh + " " + filters + " /Length " + to_string(stream.size()) + " >>\nstream\n" +
           stream + "\nendstream");
    size_t xref = pdf.size();
    pdf += "xref\n0 6\n0000000000 65535 f \n";
    for (auto p : starts) {
        char s[32];
        snprintf(s, sizeof(s), "%010zu 00000 n \n", p);
        pdf += s;
    }
    pdf += "trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n" + to_string(xref) + "\n%%EOF\n";
    Pictures::Handle doc(FPDF_LoadMemDocument64(pdf.data(), pdf.size(), nullptr), FPDF_CloseDocument);
    if (!doc)
        return {};
    Pictures::Handle page(FPDF_LoadPage(doc.get(), 0), FPDF_ClosePage);
    if (!page)
        return {};
    auto image = FPDFPage_GetObject(page.get(), 0);
    if (!image)
        return {};
    Pictures::Handle bitmap(FPDFImageObj_GetBitmap(image), FPDFBitmap_Destroy);
    auto pixels = rgba(bitmap.get(), w, h);
    if (pixels.empty())
        return {};
    size_t row = (w + 7) / 8;
    string packed(row * h, 0);
    for (unsigned y = 0; y < h; y++)
        for (unsigned x = 0; x < w; x++) {
            unsigned char sample = pixels[4 * (size_t(y) * w + x)];
            if (sample != 0 && sample != 255)
                return {};
            if (sample)
                packed[row * y + x / 8] |= 0x80 >> (x % 8);
        }
    return packed;
}
static bool compress(Obj obj, string mode) {
    auto m = obj.getDict();
    if (!m.getKey("/Width").isInteger() || !m.getKey("/Height").isInteger())
        return false;
    auto width = m.getKey("/Width").getIntValue(), height = m.getKey("/Height").getIntValue();
    if (width <= 0 || height <= 0 || width > 100000 || height > 100000 || width * height > 64000000)
        return false;
    unsigned w = width, h = height;
    auto raw = obj.getRawStreamData();
    auto f = m.getKey("/Filter");
    string bytes;
    if (f.isNameAndEquals("/CCITTFaxDecode")) {
        auto params = m.getKey("/DecodeParms");
        string dict = "<< ";
        for (auto key : {"/K", "/Columns", "/Rows", "/EndOfLine", "/EncodedByteAlign", "/EndOfBlock",
                         "/BlackIs1", "/DamagedRowsBeforeError"}) {
            auto value = entry(params, key);
            if (value.isInteger() || value.isBool())
                dict += string(key) + " " + value.unparse() + " ";
        }
        bytes = decoded(string((char *)raw->getBuffer(), raw->getSize()),
                        "/Filter /CCITTFaxDecode /DecodeParms " + dict + ">>", w, h);
    } else {
        if (!f.isNull() && !f.isNameAndEquals("/FlateDecode") && !f.isNameAndEquals("/LZWDecode") &&
            !f.isNameAndEquals("/RunLengthDecode"))
            return false;
        auto b = obj.getStreamData(qpdf_dl_specialized);
        bytes.assign((char *)b->getBuffer(), b->getSize());
    }
    size_t row = (w + 7) / 8;
    if (bytes.size() != row * h)
        return false;
    string best, codec, parms;
    size_t limit = raw->getSize();
    auto candidate = [&](string const &encoded, string filter, string params) {
        if (encoded.empty() || encoded.size() + params.size() >= limit)
            return;
        auto check =
            decoded(encoded, "/Filter " + filter + (params.empty() ? "" : " /DecodeParms " + params), w, h);
        if (check.size() != bytes.size())
            return;
        unsigned char mask = (w % 8) ? (0xff << (8 - w % 8)) : 255;
        for (unsigned y = 0; y < h; y++) {
            auto i = y * row;
            if (memcmp(bytes.data() + i, check.data() + i, row - 1) ||
                ((bytes[i + row - 1] ^ check[i + row - 1]) & mask))
                return;
        }
        best = encoded;
        codec = filter;
        parms = params;
        limit = best.size() + params.size();
    };
    if (mode.empty() || mode == "auto" || mode == "flate") {
        uLongf len = compressBound(bytes.size());
        string out(len, 0);
        if (compress2((Bytef *)out.data(), &len, (Bytef *)bytes.data(), bytes.size(), 9) == Z_OK) {
            out.resize(len);
            candidate(out, "/FlateDecode", "");
        }
    }
    if (mode == "auto" || mode == "jbig2" || mode == "g4") {
        string g = group4(bytes, w, h);
        if (!g.empty()) {
            if (mode != "g4")
                candidate(jbig2(g, w, h), "/JBIG2Decode", "");
            if (mode != "jbig2")
                candidate(g, "/CCITTFaxDecode",
                          "<< /K -1 /Columns " + to_string(w) + " /Rows " + to_string(h) + " >>");
        }
    }
    if (mode == "auto" || mode == "jbig2" || mode == "arith")
        candidate(jbig2(arithmetic(bytes, w, h), w, h, true), "/JBIG2Decode", "");
    if (best.empty())
        return false;
    obj.replaceStreamData(best, Obj::newName(codec), parms.empty() ? Obj::newNull() : Obj::parse(parms));
    return true;
}
} // namespace Bilevel
