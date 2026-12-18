from pathlib import Path
from reportlab.pdfgen import canvas
from reportlab.lib.utils import ImageReader
from PIL import Image
from pypdf import PdfReader,PdfWriter
from pypdf.generic import NameObject,NumberObject
import subprocess,json,sys
folder=Path('build/fixtures')
folder.mkdir(exist_ok=True)
exe=sys.argv[1] if len(sys.argv)>1 else 'build/PDFEngine'
src=folder/'原始.pdf'
c=canvas.Canvas(str(src),pagesize=(320,460))
for i in range(4):
    c.setFont('Helvetica',22)
    c.drawString(45,330,'Studio / Page %s'%(i+1))
    c.setFillColorRGB(.2,.4,.75)
    c.circle(135,240,55,fill=1,stroke=0)
    c.drawImage(ImageReader(Image.new('RGB',(40,40),'orange')),180,115,80,80)
    c.setFillColorRGB(1,0,0)
    c.rect(-55,40,50,90,stroke=0,fill=1)
    c.linkURL('https://example.org',(45,330,175,355))
    c.showPage()
c.save()
def call(req):
    p=subprocess.run([exe],input=json.dumps(req).encode(),stdout=subprocess.PIPE,check=True)
    return json.loads(p.stdout)
def inp(path,pw='',**kw):return dict(path=str(path),password=pw,**kw)
def export(inputs,name,boxes):
    output=folder/(name+'.pdf')
    r=call(dict(inputs=inputs,output=str(output),boxes=boxes))
    assert 'error' not in r,r
    return PdfReader(output,password=inputs[0]['password'] if len(inputs)==1 and inputs[0]['password'] else None)
pw='studio123'
enc=folder/'加密.pdf'
w=PdfWriter(clone_from=src)
w.encrypt(pw,algorithm='AES-256')
w.write(enc)
assert call(dict(inputs=[inp(enc)]))['error']=='password'
assert call(dict(inputs=[inp(enc,pw)]))['encrypted']
w=PdfWriter(clone_from=src)
for i,p in enumerate(w.pages):
    p.rotate(i*90)
    p.cropbox.lower_left=(10,25)
    p[NameObject('/UserUnit')]=NumberObject(i+1)
rot=folder/'旋转.pdf'
w.write(rot)
meta=call(dict(inputs=[inp(rot)]))
assert [(p['rotation'],p['unit'],p['w']) for p in meta['pages']]==[(90*i,i+1,310) for i in range(4)]
boxes=[[-320,0,320,430,0,0,320,460],[],[],[]]
for x in [inp(src),inp(enc,pw)]:
    out=export([x],'modified'+('Enc' if x['password'] else ''),boxes)
    before,after=PdfReader(src).pages[0],out.pages[0]
    assert out.is_encrypted==bool(x['password'])
    assert list(after.cropbox)==[-320,0,320,430]
    assert before['/Contents']._data==after['/Contents'][1].get_object()._data
    assert before.extract_text()==after.extract_text()
    assert after.images[0].data==before.images[0].data and len(after['/Annots'])==1
    split=export([dict(x,range='2-3')],'split',boxes[1:3])
    assert len(split.pages)==2 and 'Page 2' in split.pages[0].extract_text()
merged=export([inp(enc,pw),inp(src)],'merged',boxes*2)
assert len(merged.pages)==8 and 'Page 1' in merged.pages[4].extract_text()
print('PASS: AES, password prompt, rotation, UserUnit, raw streams, text, image, annotation, split, merge')
