"""Generate deterministic inputs, then check output with readers independent of qpdf."""
import io
import sys
from pathlib import Path
from PIL import Image, ImageChops
from pypdf import PdfReader, PdfWriter
from pypdf.generic import NameObject, NumberObject
from pypdfium2 import PdfDocument
from reportlab.pdfgen.canvas import Canvas
from reportlab.lib.utils import ImageReader

folder = Path(sys.argv[1])
def path(name):
    return folder / (name + ".pdf")

def render(name, index=0):
    with PdfDocument(str(path(name))) as pdf:
        return pdf[index].render(scale=1, no_smoothpath=True).to_pil().convert("RGB").copy()

if sys.argv[2] == "prepare":
    c = Canvas(str(path("pages")), pagesize=(600, 400))
    for i in range(4):
        c.bookmarkPage(str(i))
        c.addOutlineEntry("Chapter "+str(i+1), str(i))
        c.setFillColorRGB(.8,.05,.12)
        c.rect(50,60,180,280,fill=1,stroke=0)
        c.setFillColorRGB(.08,.24,.8)
        c.rect(340,90,190,250,fill=1,stroke=0)
        c.linkURL("https://example.org",(60,90,160,120))
        if i == 0:
            c.setFillColorRGB(1,1,1)
            c.drawString(80,160,"Test case TEST")
        c.showPage()
    c.showPage()
    c.save()
    writer=PdfWriter(clone_from=path("pages"))
    for i,p in enumerate(writer.pages[:4]):
        p.rotate(i*90)
        p.cropbox.lower_left=(10,20)
        p.cropbox.upper_right=(590,380)
        p[NameObject("/UserUnit")] = NumberObject(i+1)
    writer.write(path("rotated"))
    im = Image.frombytes("RGB",(1580,1100),bytes((x*x//7+x//1301)%256 for x in range(1580*1100*3)))
    im.save(folder/"image.png")
    jpeg=io.BytesIO()
    im.save(jpeg,format="JPEG",quality=96)
    c = Canvas(str(path("photo")),pagesize=(600,500))
    for image in (im,io.BytesIO(jpeg.getvalue())):
        c.drawImage(ImageReader(image),10,40,570,430)
        c.drawString(10,20,"Do not rasterize me")
        c.showPage()
    c.save()
    c = Canvas(str(path("form")), pagesize=(600,400))
    c.acroForm.textfield(name="test",x=40,y=100,width=220,height=30,value="original")
    c.showPage()
    c.save()
    c = Canvas(str(path("large")), pagesize=(600,500))
    c.drawImage(ImageReader(io.BytesIO(jpeg.getvalue())),0,0,600,500)
    c.showPage()
    c.save()
    src = PdfReader(path("large"))
    writer = PdfWriter()
    for i in range(1000):
        writer.add_page(src.pages[0]).rotate(i%4*90)
    writer.write(path("large-scan"))
    print("PASS: workspace fixtures generated")
    sys.exit(0)

for index in range(4):
    before = render("rotated",index)
    left = render("spreads",index*2)
    right = render("spreads",index*2+1)
    combined = Image.new("RGB",(left.width+right.width,left.height))
    combined.paste(left)
    combined.paste(right,(left.width,0))
    assert before.size == combined.size
    assert not ImageChops.difference(before,combined).getbbox(), index
    crop=render("cropped",index)
    expected=(480,280) if index % 2 == 0 else (280,480)
    assert all(0 <= actual-ref <= 3 for actual,ref in zip(crop.size,expected)),crop.size
    assert ImageChops.difference(crop,Image.new("RGB",crop.size,"white")).getbbox()
    stamp=render("stamp",index)
    assert before.size == stamp.size
    diff=ImageChops.difference(before,stamp)
    if index==0:
        assert not diff.getbbox()
    else:
        assert diff.crop((0,0,stamp.width,stamp.height//5)).getbbox()
        assert diff.crop((0,stamp.height*4//5,stamp.width,stamp.height)).getbbox()
        assert diff.crop((0,stamp.height//4,stamp.width,stamp.height*3//4)).getbbox()
assert len(PdfReader(path("spreads")).pages)==9
assert len(PdfReader(path("spreads")).outline)==4
assert len(PdfReader(path("grid")).pages)==5
assert not PdfReader(path("grid")).pages[1].extract_text()
assert PdfReader(path("grid")).pages[0].rotation==90
assert "Header" in PdfReader(path("stamp")).pages[1].extract_text()
assert "Test case TEST" in PdfReader(path("stamp")).pages[0].extract_text()
assert "Test case TEST" in PdfReader(path("chain")).pages[0].extract_text()
print("PASS: PDFium pixel-perfect reassembly, 4 rotations with UserUnit, crop and visible overlay placement, text extraction")
compressed=PdfReader(path("compressed"))
for i,p in enumerate(compressed.pages):
    assert "Do not rasterize me" in p.extract_text()
    o=next(iter(p["/Resources"]["/XObject"].values())).get_object()
    assert o["/Width"] <= 1280 and o["/Filter"] == "/DCTDecode"
    assert len(set(render("compressed",i).tobytes())) > 50
assert path("compressed").stat().st_size < path("photo").stat().st_size
assert render("mixed",0).tobytes()==render("pages",0).tobytes()
assert "Studio" in PdfReader(path("mixed")).pages[1].extract_text()
assert render("logo").tobytes()!=render("pages").tobytes()
print("PASS: RGB Flate/JPEG compression, live text and mixed OCR layer, image watermark")
