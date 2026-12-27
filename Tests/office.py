"""Generate Office fixtures and check exported pages independently with pypdf and PDFium."""
import subprocess
import sys
from pathlib import Path

from PIL import Image
from pypdf import PdfReader, PdfWriter
from pypdfium2 import PdfDocument

root = Path(sys.argv[1])
red = (210, 24, 42)
blue = (26, 83, 208)
a4 = (210 * 72 / 25.4, 297 * 72 / 25.4)


def prepare(app):
    from docx import Document
    from docx.oxml.ns import qn
    from docx.shared import Mm
    from pptx import Presentation
    from pptx.dml.color import RGBColor
    from pptx.enum.shapes import MSO_SHAPE
    from pptx.util import Pt

    pic = root / "image.png"
    Image.new("RGB", (240, 120), red).save(pic)
    doc = Document()
    section = doc.sections[0]
    section.page_width, section.page_height = Mm(210), Mm(297)
    section.top_margin = section.left_margin = Mm(25.4)
    # Specify inline spacing. Otherwise different readers apply different defaults.
    picture = doc.add_picture(str(pic), width=Mm(50.8))
    picture._inline.set("distL", "0")
    picture._inline.set("distR", "0")
    doc.add_paragraph("WordFirst")
    table = doc.add_table(rows=1, cols=2)
    table.cell(0, 0).text = "TableLeft"
    table.cell(0, 1).text = "TableRight"
    doc.add_page_break()
    doc.add_paragraph("WordSecond")
    chinese = doc.add_paragraph().add_run("中文页面测试")
    chinese.font.name = "PingFang SC"
    chinese._element.rPr.rFonts.set(qn("w:eastAsia"), "PingFang SC")
    docx = root / "讲义 01.DOCX"
    doc.save(docx)

    deck = Presentation()
    deck.slide_width, deck.slide_height = Pt(960), Pt(540)
    for i, title in enumerate(["SlideFirst", "SlideSecond"]):
        slide = deck.slides.add_slide(deck.slide_layouts[6])
        slide.shapes.add_textbox(Pt(40), Pt(50), Pt(420), Pt(48)).text = title
        shape = slide.shapes.add_shape(
            MSO_SHAPE.RECTANGLE, Pt(120 + i * 400), Pt(200), Pt(200), Pt(100))
        shape.fill.solid()
        shape.fill.fore_color.rgb = RGBColor(*blue)
        shape.line.fill.background()
    pptx = root / "slides.PPTX"
    deck.save(pptx)
    hidden = deck.slides.add_slide(deck.slide_layouts[6])
    hidden._element.set("show", "0")
    hidden.shapes.add_textbox(Pt(40), Pt(50), Pt(420), Pt(48)).text = "HiddenSlide"
    deck.save(root / "hidden.pptx")

    for src, ext in [(docx, "doc"), (pptx, "ppt")]:
        subprocess.run([
            app / "Contents/MacOS/soffice", "-env:UserInstallation=" + (root / "profile").as_uri(),
            "--headless", "--convert-to", ext, "--outdir", root, src,
        ], check=True, timeout=90)
        assert src.with_suffix("." + ext).is_file()
    pdf = PdfWriter()
    pdf.add_blank_page(width=300, height=450)
    pdf.write(root / "original.pdf")
    (root / "broken.docx").write_bytes(b"not an office file")
    (root / "broken.doc").write_bytes(bytes.fromhex("d0cf11e0a1b11ae1") + b"some invalid data\n" * 150)
    (root / "legacy #1.doc").write_bytes(rb"{\rtf1\ansi\b LegacyRTF\b0\par Second line}")


def verify():
    legacy = PdfReader(root / "legacy.pdf").pages
    assert len(legacy) == 1 and "LegacyRTF" in legacy[0].extract_text()
    print("PASS: RTF-based DOC renders text, corrupt OLE rejected, hidden slide omitted")
    merged = root / "merged.pdf"
    pages = PdfReader(merged).pages
    # A 25.4 mm expansion adds exactly 72 points to the right of every page.
    word = [(a4, "WordFirst"), (a4, "WordSecond")]
    deck = [((960, 540), "SlideFirst"), ((960, 540), "SlideSecond")]
    expected = word + [((300, 450), "")] + deck + word + deck + [((a4[0], a4[0] / 2), "")]
    assert len(pages) == len(expected)
    for index, ((width, height), title) in enumerate(expected):
        page = pages[index]
        assert abs(float(page.mediabox.width) - width - 72) < 0.5, (index, page.mediabox)
        assert abs(float(page.mediabox.height) - height) < 0.5, (index, page.mediabox)
        text = page.extract_text()
        assert title in text, (index, text)
        if title == "WordFirst":
            assert "TableLeft" in text and "TableRight" in text, text

    def check_color(index, x, y, color):
        actual = image.getpixel((x, y))
        assert max(abs(a - b) for a, b in zip(color, actual)) < 8, (index, x, y, actual)

    white = (255, 255, 255)
    with PdfDocument(str(merged)) as document:
        for index, (_, title) in enumerate(expected):
            page = document[index]
            if index == 1:
                text = page.get_textpage().get_text_bounded()
                assert "中文页面测试" in "".join(text.split()), repr(text)
            image = page.render(scale=1).to_pil().convert("RGB")
            check_color(index, image.width - 36, 100, white)
            if title == "WordFirst":
                for x, color in [(66, white), (78, red), (210, red), (222, white)]:
                    check_color(index, x, 110, color)
            elif title.startswith("Slide"):
                left = 120 if title == "SlideFirst" else 520
                for dx, dy, color in [(-4, 50, white), (4, 4, blue), (196, 96, blue), (204, 50, white)]:
                    check_color(index, left + dx, 200 + dy, color)
            elif index == len(pages) - 1:
                check_color(index, 200, 150, red)
    print("PASS: DOC/X and PPT/X page sizes, Chinese and Latin text, table, image and shape locations, blank margin and merge order")


if sys.argv[2] == "prepare":
    prepare(Path(sys.argv[3]))
else:
    verify()
