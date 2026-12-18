"""Large page tree with a small shared content stream, mixed sizes and rotations."""
from pathlib import Path
import subprocess,json,sys
from pypdf import PdfWriter,PdfReader
from pypdf.generic import DecodedStreamObject, NameObject
folder=Path('build/fixtures')
w=PdfWriter()
stream=DecodedStreamObject()
stream.set_data(b'0 0 1 rg 18 30 100 120 re f')
obj=w._add_object(stream)
for i in range(1000):
    p=w.add_blank_page(337+i%13,486+i%31)
    p.rotate((i%4)*90)
    p[NameObject("/Contents")]=obj
source=folder/"long.pdf"
target=folder/"long-output.pdf"
w.write(source)
def call(**options):
    data=dict(inputs=[dict(path=str(source),password='')],**options)
    response=json.loads(subprocess.run([sys.argv[1]],input=json.dumps(data).encode(),stdout=subprocess.PIPE,check=True,timeout=60).stdout)
    assert 'error' not in response,response
    return response
pages=call()['pages']
assert len(pages)==1000
boxes=[[-20,0,p['w'],p['h']-10,0,0,p['w'],p['h']] for p in pages]
call(output=str(target),boxes=boxes)
output=PdfReader(target)
assert len(output.pages)==1000
for i,p in enumerate(output.pages):
    assert p.rotation==(i%4)*90 and list(p.cropbox)==boxes[i][:4]
    assert p['/Contents'][1].get_object().get_data()==stream.get_data()
print("PASS: 1000 mixed-size pages, rotations, shared content and output bounds")
