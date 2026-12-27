// A font fallback can put a Han glyph in a different PDF text object, before
// its neighbours in the content stream. Only consider tightly spaced horizontal
// runs with identical baselines and uniform em widths. Never modify the PDF.
namespace Reading {
using Pictures::Ref;
using Pictures::Handle;
extern "C" {
Ref FPDFText_LoadPage(Ref);
void FPDFText_ClosePage(Ref);
int FPDFText_CountChars(Ref);
unsigned FPDFText_GetUnicode(Ref, int);
int FPDFText_IsGenerated(Ref, int);
int FPDFText_GetCharOrigin(Ref, int, double *, double *);
double FPDFText_GetFontSize(Ref, int);
float FPDFText_GetCharAngle(Ref, int);
}
static NSDictionary *runs(NSDictionary *input, int index) {
    Pictures::init();
    Handle doc(Pictures::FPDF_LoadDocument(str(input[@"path"]).c_str(), str(input[@"password"]).c_str()),
               Pictures::FPDF_CloseDocument);
    if (!doc) return @{};
    Handle page(Pictures::FPDF_LoadPage(doc.get(), index), Pictures::FPDF_ClosePage);
    if (!page) return @{};
    Handle text(FPDFText_LoadPage(page.get()), FPDFText_ClosePage);
    Ref t = text.get();
    if (!t) return @{};
    const int count = FPDFText_CountChars(t);
    if (count > 200000) return @{};
    NSMutableArray *out = [NSMutableArray array];
    vector<pair<double,unichar>> line;
    double baseline = 0, size = 0;
    auto flush = [&]() {
        if (line.size() > 1 && line.size() <= 512 && !is_sorted(line.begin(), line.end())) {
            sort(line.begin(), line.end());
            vector<unichar> chars;
            for (size_t i = 0; i < line.size(); ++i) {
                if (i && abs((line[i].first - line[i-1].first) / size - 1) > .18) break;
                chars.push_back(line[i].second);
            }
            if (chars.size() == line.size())
                [out addObject:[NSString stringWithCharacters:chars.data() length:chars.size()]];
        }
        line.clear();
    };
    for (int i = 0; i < count; ++i) {
        unsigned u = FPDFText_GetUnicode(t,i);
        if (u == 32 && FPDFText_IsGenerated(t,i) == 1) continue;
        double x, y, em = FPDFText_GetFontSize(t,i);
        if (u < 0x3400 || u > 0x9fff || !FPDFText_GetCharOrigin(t,i,&x,&y) ||
            !isfinite(x) || !isfinite(y) || !isfinite(em) || em <= 0 || abs(FPDFText_GetCharAngle(t,i)) > .01) {
            flush();
            continue;
        }
        if (abs(baseline - y) > em * .08 || abs(size - em) > em * .05) flush();
        if (line.empty()) { baseline = y; size = em; }
        line.emplace_back(x, unichar(u));
    }
    flush();
    return @{@"hanRuns":out};
}
}
