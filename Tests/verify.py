"""Independent PDF readers verify only artifacts produced during this run."""
from pathlib import Path
from sys import argv
from pypdf import PdfReader
from pypdfium2 import PdfDocument

def bitmap(path):
    with PdfDocument(str(path)) as document:
        image = document[0].render(scale=1.5).to_pil().copy()
        return image.size, image.tobytes()

def artifact(log, prefix):
    return next((Path(line[len(prefix):]) for line in Path(log).read_text().splitlines()
                 if line.startswith(prefix)), None)

folder = artifact(argv[1], "media folder ")
assert folder is not None
searchable = folder / "search.pdf"
original = folder / "scan.pdf"
assert "Studio" in PdfReader(searchable).pages[0].extract_text()
assert not PdfReader(original).pages[0].extract_text()
assert bitmap(original) == bitmap(searchable)
print("PASS: independent OCR text extraction and pixel equality at 108 dpi")
cid = artifact(argv[1], "CID result ")
if cid:
    page = PdfReader(cid).pages[0]
    assert "中文ABC" in page.extract_text()
    assert page["/Resources"]["/Font"]["/F1"]["/DescendantFonts"][0].get_object()["/FontDescriptor"]["/FontFile2"].get_data()
    assert len(set(bitmap(cid)[1])) > 1
    print("PASS: CID TrueType font embedded, Chinese and Latin text, nonblank render")
from PIL import Image
palette = Image.open(folder / "tint_0001_img001.png").convert("RGB")
assert palette.getpixel((0,0)) == (255,255,255) and palette.getpixel((0,70)) == (17,51,68)
mask = Image.open(folder / "soft_0001_img001_mask.png").convert("L")
assert list(mask.tobytes()) == [120,255]
print("PASS: 1-bit indexed RGB palette and 8-bit soft mask extraction")
assert (folder / "jpeg_0001_img001.jpg").read_bytes() == (folder.parent / "raw-photo.jpg").read_bytes()
print("PASS: original DCT JPEG bytes preserved during extraction")
from PIL import ImageChops
# A translation may change PDFium's curve antialiasing by one shade.
# Compare both normal output and a second render with only path smoothing disabled.
with PdfDocument(str(folder.parent/"modified.pdf")) as doc, PdfDocument(str(folder.parent/"原始.pdf")) as original_doc:
    for hard_edges in (False, True):
        def rgb(document):
            return document[0].render(no_smoothpath=hard_edges).to_pil().convert("RGB")
        image, page = rgb(doc), rgb(original_doc)
        assert image.size == (640,430)
        assert image.crop((0,0,320,430)).getextrema()==((255,255),)*3
        diff=ImageChops.difference(page.crop((0,30,320,460)), image.crop((320,0,640,430)))
        delta=max(ch[1] for ch in diff.getextrema())
        changed=sum(x>0 for x in diff.tobytes())
        if hard_edges:
            assert changed == 0
        else:
            print(f"PDFium, 72 dpi, smoothing on, {changed} differing channels, largest delta {delta}/255")
            assert delta <= 1 and changed <= 32
print("PASS: exact white expansion, crop, original pixels with path smoothing disabled, bounded edge antialiasing at 72 dpi")
