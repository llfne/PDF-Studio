"""Read back the actual packaged helper's results with external PDF readers."""
import json, sys, subprocess, tempfile, io, re
from pathlib import Path
from PIL import Image
from pypdf import PdfReader,PdfWriter
from pypdf.generic import NameObject as N, DictionaryObject as D, TextStringObject as T, DecodedStreamObject, NumberObject as Num
import pypdfium2 as pdfium

root=Path('build/fixtures')
exe=sys.argv[1]
def run(src,**kw):
    result=subprocess.run([exe],input=json.dumps(dict(inputs=[dict(path=str(root/src))],**kw)).encode(),
                          stdout=subprocess.PIPE,check=True,timeout=60)
    return json.loads(result.stdout)
def write(src,dst,**opts):
    path=root/dst
    result=run(src,boxes=[[]]*len(PdfReader(root/src).pages),output=str(path),options=opts)
    assert not result.get('error'),result
    return path
def view(path,scale=1):
    with pdfium.PdfDocument(str(path)) as d:
        return d[0].render(scale=scale).to_pil().convert("RGB")
def pics(src,unique=True):
    with tempfile.TemporaryDirectory() as temp:
        response=run(src,pictures=dict(pages=[1],folder=temp,dedup=unique))
        assert 'message' in response,response
        return [Image.open(p).convert('RGBA') for p in sorted(Path(temp).glob('*.png'))]

for mode,expected in [('g4','/CCITTFaxDecode'),('arith','/JBIG2Decode'),('jbig2','/JBIG2Decode'),('flate','/FlateDecode'),('auto',None)]:
    path=write('bw.pdf','coded-'+mode+'.pdf',bw=True,bwMode=mode)
    item=PdfReader(path).pages[0]['/Resources']['/XObject']['/Photo']
    assert not expected or item.get('/Filter')==expected,(mode,item)
    if item.get('/Filter')=='/JBIG2Decode': assert path.read_bytes()[:8]>=b'%PDF-1.4'
    assert path.stat().st_size < (root/'bw.pdf').stat().st_size
    assert view(path).tobytes()==view(root/'bw.pdf').tobytes()
    assert pics(path.name)[0].convert('RGB').tobytes()==view(root/'bw.pdf').tobytes()
print('PASS: CCITT Group 4, arithmetic JBIG2, JBIG2 auto, Flate, smallest candidate and 1-bit roundtrip')
compact=write('原始.pdf','compact.pdf',compact=True)
assert view(compact).tobytes()==view(root/'原始.pdf').tobytes()
assert b'/ObjStm' in compact.read_bytes()
assert pics('soft.pdf')[0].getpixel((0,0)) == (123,20,225,120)
assert pics('tint.pdf')[0].getpixel((0,70))==(17,51,68,255)
print('PASS: compact object streams, rendered pixels, soft mask RGBA and palette')

def set_stream(w,p,data):
    stream=DecodedStreamObject()
    stream.set_data(data)
    p[N('/Contents')]=w._add_object(stream)

w=PdfWriter()
p=w.add_blank_page(width=100,height=80)
chunk=b"q 50 0 0 40 0 0 cm BI /W 2 /H 1 /BPC 8 /CS /RGB ID \xff\0\0\0\xff\0 EI Q\n"
set_stream(w,p,chunk+chunk)
w.write(root/'inline.pdf')
images=pics('inline.pdf')
assert len(images)==1 and images[0].size==(2,1) and images[0].getpixel((1,0))==(0,255,0,255)
assert len(pics('inline.pdf',False))==2
print("PASS: inline images, original resolution and selectable pixel deduplication")

fontdir=Path('/System/Library/Fonts')
ttf=fontdir/'Supplemental/Arial Unicode.ttf'
def replace(src,name,match,file,face=0):
    return write(src,name,font=dict(match=match,path=str(file),face=face))

for font in [fontdir/'Helvetica.ttc',fontdir/'Hiragino Sans GB.ttc']:
    if not font.exists():continue
    options=json.loads(subprocess.run([exe],input=json.dumps(dict(fontFaces=str(font))).encode(),stdout=subprocess.PIPE,check=True).stdout)
    assert options['faces']
    dst=replace('原始.pdf',font.stem+'.pdf','/Helvetica',font,min(1,len(options['faces'])-1))
    assert 'Studio / Page 1' in PdfReader(dst).pages[0].extract_text()
    assert view(dst).crop((44,100,190,140)).getextrema()[0][0]<50
    print("PASS: collection face and outline conversion",font.name)
if ttf.exists():
    # Missing ToUnicode on an Adobe GB1 document with actual GBK source bytes.
    w=PdfWriter(clone_from=root/'cid.pdf')
    p=w.pages[0]
    font=p['/Resources']['/Font']['/F1']
    del font['/ToUnicode']
    font[N('/Encoding')]=N('/GBK-EUC-H')
    child=font['/DescendantFonts'][0].get_object()
    child['/CIDSystemInfo'][N('/Ordering')]=T('GB1')
    text='中文'
    set_stream(w,p,b'BT /F1 30 Tf 20 295 Td <'+text.encode('gbk').hex().encode()+b'> Tj ET')
    w.write(root/'gbk.pdf')
    result=replace('gbk.pdf','recovered.pdf','/Original',ttf)
    with pdfium.PdfDocument(str(result)) as doc:
        assert text in doc[0].get_textpage().get_text_bounded()
    assert view(result).getextrema()[0][0]<50
    print('PASS: recover GBK-EUC-H / Adobe-GB1 with missing ToUnicode')
    set_stream(w,p,b'BT /F1 30 Tf 20 295 Td [<d6d041> -10 <cec4>] TJ ET')
    w.write(root/'mixed.pdf')
    result=replace('mixed.pdf','mixed-fixed.pdf','/Original',ttf)
    assert '中A文' in PdfReader(result).pages[0].extract_text()
    assert b'-10' in PdfReader(result).pages[0].get_contents().get_data()
    print('PASS: mixed one and two byte GBK, TJ kerning preserved')
    repaired=replace('cid.pdf','reverse-source.pdf','/Original',ttf)
    w=PdfWriter(clone_from=repaired)
    f=w.pages[0]['/Resources']['/Font']['/F1']
    origName=str(f['/BaseFont'])
    del f['/ToUnicode']
    w.write(root/'reverse-source.pdf')
    repaired=replace('reverse-source.pdf','rebuilt.pdf',origName,ttf)
    assert "中文ABC" in PdfReader(repaired).pages[0].extract_text()
    print("PASS: reverse embedded TrueType glyph indices when ToUnicode is missing")
    result=run('cid.pdf',boxes=[[]],output=str(root/'refused.pdf'),options=dict(font=dict(path=str(fontdir/'Supplemental/Arial.ttf'),match='/Original')))
    assert 'error' in result and not (root/'refused.pdf').exists(),result
    print("PASS: refuse unavailable Chinese glyphs before writing")


import xml.etree.ElementTree as ET
from base64 import b64decode
with tempfile.TemporaryDirectory() as tmp:
    for flag in [True,False]:
        target=Path(tmp)/('objects.json' if flag else 'objects.xml')
        response=run('原始.pdf',dump=str(target),json=flag)
        assert 'message' in response,response
        if flag:
            full=json.loads(target.read_bytes())['qpdf'][1]
            assert 'trailer' in full and any('data' in obj.get('stream',{}) for obj in full.values())
        else:
            tree=ET.parse(target)
            original=PdfReader(root/'原始.pdf').pages[0]['/Contents']._data
            assert original in [b64decode(obj.text or '') for obj in tree.findall('object/stream')]
    print("PASS: full XML restores original stream bytes, qpdf JSON includes streams and trailer")

w=PdfWriter(clone_from=root/'原始.pdf')
from pypdf.generic import ArrayObject
array=w._add_object(ArrayObject([Num(1),Num(2)]))
w.root_object[N('/Studio')]=array
w.write(root/'nodes.pdf')
nodes=run('nodes.pdf',scan=True)['objects']
ref=next(item for item in nodes if item['type']=='array' and item['keys']=={'0':'1','1':'2'})
edits=[dict(number=ref['number'],generation=ref['generation'],key='1',value='4'),dict(number=ref['number'],generation=ref['generation'],key='2',value='9')]
p=write('nodes.pdf','node-changes.pdf',nodes=edits)
assert list(PdfReader(p).root_object['/Studio'])==[1,4,9]
print('PASS: apply multiple changes to standalone array object')
