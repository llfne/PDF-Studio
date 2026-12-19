from pathlib import Path
from sys import argv
from pypdf import PdfReader
from pypdfium2 import PdfDocument
from reportlab.pdfgen.canvas import Canvas
from PIL import ImageChops
folder=Path(argv[1])
def path(name):
    return folder/(name+'.pdf')
if argv[2]=='prepare':
    c=Canvas(str(path("scan15")),pagesize=(600,400))
    for i in range(2):
        c.rect(0,0,20,400,stroke=0,fill=1)
        c.setFont("Helvetica",22)
        c.drawString(90,200,"Sample document text 123")
        c.showPage()
    c.showPage()
    c.save()
    exit(0)
def render(name,i=0):
    with PdfDocument(str(path(name))) as doc:
        return doc[i].render(scale=1,no_smoothpath=True).to_pil().convert("RGB").copy()
for i in range(4):
    before=render('rotated',i)
    note=render('note',i)
    assert note.height==before.height and abs(note.width-before.width-144/(i+1))<=1
    assert not ImageChops.difference(before,note.crop((0,0,before.width,before.height))).getbbox(),i
    assert note.getpixel((note.width-8,20))[2]<205
for i in range(6):
    out=render('paper-'+str(i))
    patch=out.crop((610,10,810,820))
    if i: assert len(set(patch.tobytes()))>8,i
assert len(PdfReader(path('note-merged')).pages)==8 and len(PdfReader(path('note-split')).pages)==2
assert PdfReader(path('enc-paper'),password='studio123').is_encrypted
assert 'Test case TEST' in PdfReader(path('note')).pages[0].extract_text()
print('PASS: PDFium verifies paper textures, rotated note areas and exact original page pixels')
locked=PdfReader(path('protected'),password='reader-15')
assert locked.trailer['/Encrypt']['/V']==5
assert int(locked.trailer['/Encrypt']['/P']) & 28 == 0
assert 'Test case TEST' in locked.pages[0].extract_text()
from pypdf.generic import IndirectObject
for name in ("annotated","flattened"):
    strict=PdfReader(path(name),strict=True)
    for gen,items in strict.xref.items():
        for index in items:
            if index>0:
                strict.get_object(IndirectObject(index,gen,strict))
print("PASS: strict independent parsing of all annotation output objects")
annots=PdfReader(path("annotated")).pages[0]['/Annots']
assert len(annots)>=10
kinds={a.get_object()['/Subtype'] for a in annots}
assert {'/Ink','/Text','/Square','/Highlight','/Underline','/StrikeOut','/FreeText'}<=kinds,kinds
flat=PdfReader(path('flattened')).pages[0]
assert not flat.get('/Annots'),flat.get('/Annots')
assert ImageChops.difference(render('flattened'),render('pages')).getbbox()
print('PASS: independent AES-256 permissions, annotation subtypes and flattened appearance')
masked=PdfReader(path('masked'))
assert not masked.outline and not masked.attachments and b'Test case' not in path('masked').read_bytes()
for i,p in enumerate(masked.pages):
    assert not p.extract_text() and not p.get('/Annots') and not p.get('/Resources').get('/Font')
    images=list(p.images)
    assert len(images)==1
    if i==0:
        im=images[0].image.convert('RGB')
        region=im.crop((1,int(im.height*.46),int(im.width*.49),int(im.height*.74)))
        assert region.getbbox() is None
assert render('masked').getpixel((120,240))==(0,0,0)
assert render('masked').getpixel((410,210))==render('pages').getpixel((410,210))
assert render('cleaned').getpixel((410,210))!=render('pages').getpixel((410,210))
print('PASS: opaque black pixels verified inside extracted bitmap, no source text layer, attachments, links or outlines')
