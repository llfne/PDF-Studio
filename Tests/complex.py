from pypdf import PdfReader,PdfWriter
from pypdf.generic import DictionaryObject,NameObject,TextStringObject,NumberObject,DecodedStreamObject,ArrayObject
from pathlib import Path
from hashlib import sha256
import json,sys,subprocess
folder=Path("build/fixtures")
exe=sys.argv[1] if len(sys.argv)>1 else 'build/PDFEngine'
def call(req):
    p=subprocess.run([exe],input=json.dumps(req).encode(),stdout=subprocess.PIPE,check=True)
    return json.loads(p.stdout)
def write(filename,source,options,count=1,key=''):
    dst=folder/filename
    result=call(dict(inputs=[dict(path=str(folder/source),password=key)],output=str(dst),boxes=[[]]*count,options=options))
    assert 'error' not in result,result
    return PdfReader(dst)
def dictionary(**kw):
    return DictionaryObject({NameObject('/'+k):NameObject('/'+v) if isinstance(v,str) else NumberObject(v) if isinstance(v,int) else v for k,v in kw.items()})
w=PdfWriter()
def stream(data):
    s=DecodedStreamObject()
    s.set_data(data)
    return w._add_object(s)
p=w.add_blank_page(width=320,height=460)
cmap=b"""/CIDInit /ProcSet findresource begin 12 dict begin begincmap
/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def
/CMapName /Studio def /CMapType 2 def
1 begincodespacerange <0000> <FFFF> endcodespacerange
2 beginbfchar
<0001> <4E2D>
<0002> <6587>
endbfchar
1 beginbfrange <0003> <0005> <0041> endbfrange
endcmap CMapName currentdict /CMap defineresource pop end end"""
cid=dictionary(Type='Font',Subtype='CIDFontType2',BaseFont='Original',CIDSystemInfo=dictionary(Registry=TextStringObject('Adobe'),Ordering=TextStringObject('Identity'),Supplement=0),DW=1000)
type0=dictionary(Type='Font',Subtype='Type0',BaseFont='Original',Encoding='Identity-H',DescendantFonts=ArrayObject([w._add_object(cid)]),ToUnicode=stream(cmap))
p[NameObject('/Resources')]=dictionary(Font=dictionary(F1=w._add_object(type0)))
p[NameObject('/Contents')]=stream(b'BT /F1 30 Tf 20 295 Td <00010002000300040005> Tj ET')
w.write(folder/'cid.pdf')
w=PdfWriter()
p=w.add_blank_page(width=512,height=512)
bitmap=DecodedStreamObject()
bitmap.set_data((b'\xff'*64*64+b'\0'*64*64)*4)
bitmap.update(dictionary(Type='XObject',Subtype='Image',BitsPerComponent=1,ColorSpace="DeviceGray",Width=512,Height=512))
p[NameObject('/Resources')]=dictionary(XObject=dictionary(Photo=w._add_object(bitmap)))
p[NameObject('/Contents')]=stream(b'q 512 0 0 512 0 0 cm /Photo Do Q')
w.write(folder/'bw.pdf')
mono=write('bwcompressed.pdf','bw.pdf',dict(bw=True))
image=mono.pages[0]['/Resources']['/XObject']['/Photo']
assert image['/Filter']=='/FlateDecode' and image.get_data()==bitmap.get_data()
ink=write('tint.pdf','bw.pdf',dict(tint=True,paper='FFFFFF',ink='113344'))
assert ink.pages[0]['/Resources']['/XObject']['/Photo']['/ColorSpace'][0]=='/Indexed'
removed=write('removed.pdf','原始.pdf',dict(dropText=True,dropNotes=True),4)
assert all(not p.extract_text() and not p.get('/Annots') and len(p.images)==1 for p in removed.pages)
labels=write('labels.pdf','原始.pdf',dict(labelSections=[dict(page=1,start=1,style='/r',prefix=''),dict(page=3,start=5,style='/D',prefix='A')]),4)
assert labels.page_labels==['i','ii','A5','A6'],labels.page_labels
unlocked=write('unlock.pdf','加密.pdf',dict(unprotect=True),4,'studio123')
assert not unlocked.is_encrypted
w=PdfWriter(clone_from=folder/'原始.pdf')
w.encrypt('open','owner',algorithm="AES-256")
w.write(folder/'restricted.pdf')
result=call(dict(inputs=[dict(path=str(folder/'restricted.pdf'),password='open')],output=str(folder/'denied.pdf'),boxes=[[]]*4,options=dict(unprotect=True)))
assert 'error' in result
assert 'error' in call(dict(inputs=[dict(path='Tests/complex.py')]))
print("PASS: lossless monochrome Flate, two-colour palette, text and annotation removal, sectional labels, owner validation, broken input")
w=PdfWriter()
p=w.add_blank_page(width=128,height=64)
pic=DecodedStreamObject()
mask=DecodedStreamObject()
mask.set_data(bytes([120,255]))
mask.update(dictionary(Type='XObject',Subtype='Image',BitsPerComponent=8,ColorSpace="DeviceGray",Width=2,Height=1))
pic.set_data(bytes([123,20,225,40,50,100]))
pic.update(dictionary(Type='XObject',Subtype='Image',BitsPerComponent=8,ColorSpace="DeviceRGB",Width=2,Height=1,SMask=w._add_object(mask)))
p[NameObject('/Resources')]=dictionary(XObject=dictionary(Picture=w._add_object(pic)))
p[NameObject('/Contents')]=stream(b'q 128 0 0 64 0 0 cm /Picture Do Q')
w.write(folder/'soft.pdf')
from PIL import Image
jpeg=folder/'raw-photo.jpg'
Image.new("RGB",(156,100),(103,109,18)).save(jpeg,quality=91)
w=PdfWriter()
p=w.add_blank_page(width=156,height=100)
pic=DecodedStreamObject()
pic.set_data(jpeg.read_bytes())
pic.update(dictionary(Type='XObject',Subtype='Image',BitsPerComponent=8,ColorSpace="DeviceRGB",Width=156,Height=100,Filter="DCTDecode"))
p[NameObject('/Resources')]=dictionary(XObject=dictionary(Picture=w._add_object(pic)))
p[NameObject('/Contents')]=stream(b'q 156 0 0 100 0 0 cm /Picture Do Q')
w.write(folder/'jpeg.pdf')
