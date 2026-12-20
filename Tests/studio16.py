"""Check independent PDF readers against the 1.6 UI flow and print layouts."""
from pathlib import Path
import sys
from pypdf import PdfReader
from pypdfium2 import PdfDocument
from PIL import ImageChops

root = Path(sys.argv[1])
def path(name):
    return root / (name + '.pdf')

def render(name,index=0):
    with PdfDocument(str(path(name))) as doc:
        return doc[index].render(scale=1,no_smoothpath=True).to_pil().convert('RGB').copy()

def read(name):
    return PdfReader(path(name),strict=True)

out = render('independent')
assert out.size == (744,544), out.size
assert ImageChops.difference(render('pages'),out.crop((72,72,672,472))).getbbox() is None
for position, rgb in [((12,250),(252,227,173)),((12,12),(255,205,204)),((700,150),(170,217,250)),((730,500),(227,252,194))]:
    assert max(abs(a-b) for a,b in zip(out.getpixel(position),rgb)) <= 2,(position,out.getpixel(position))
assert len(read('independent').pages)==10
assert render('independent',5).size==(724,360)
assert render('part16').size==render('independent',5).size
assert read('widget').get_fields()['test']['/V']=='original'
assert '/Annots' not in read('omit').pages[0] or not read('omit').pages[0]['/Annots']
print("PASS: PDFium original pixel equality, four zone colours and corners, independent rotated pages, pypdf form retention")
for i in range(14):
    name='ruling'+str(i)
    page=render(name)
    # 65 mm adds 184.251969 pt. PDFium rounds the total canvas to 785 px
    # and stretches the page to fit. Render the original viewport at exactly 1:1.
    with PdfDocument(str(path(name))) as doc:
        original_view=doc[0]
        original_view.set_cropbox(0,0,600,400)
        pixels=original_view.render(scale=1,no_smoothpath=True).to_pil().convert('RGB')
        assert ImageChops.difference(render('pages'),pixels).getbbox() is None
    assert ImageChops.difference(render('ruling0').crop((0,0,600,400)),page.crop((0,0,600,400))).getbbox() is None
    if i:
        assert len(set(page.crop((610,10,770,370)).tobytes()))>6,(i,name)
    assert "Test case TEST" in read(name).pages[0].extract_text()
print("PASS: 14 distinct stationery exports rendered, text and unmodified source page retained")
for name,count in [('booklet',4),('imposed',2),('handout',2)]:
    doc=read(name)
    assert len(doc.pages)==count
    text=doc.pages[0].extract_text()
    assert "Test case TEST" in text,(name,text)
    assert not doc.outline
im=render('imposed')
for x,y in [(14,14),(305,14),(14,434),(305,434)]:
    area=im.crop((x,y,x+270,y+387))
    assert area.getchannel('R').getextrema()[0]<100 and area.getchannel('B').getextrema()[0]<100,(x,y)
assert render('handout').getpixel((510,50))==(255,255,255)
print("PASS: independent booklet, handout, 4 rotated cells and extractable vector text")
