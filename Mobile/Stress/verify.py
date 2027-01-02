"""Independently compare every source raster and output placement with pypdf.
Usage: python verify.py scans.pdf iphone.pdf [ipad.pdf] [--mac notebook.pdf]
"""
import hashlib
import re
import argparse
from pypdf import PdfReader

def image_hash(reader, stream, ref):
    # Seek to each image separately. Retaining pypdf's resolved image objects
    # would cache every scan and invalidate the low-memory verification.
    stream.seek(reader.xref[ref.generation][ref.idnum])
    head = stream.read(768)
    content = re.search(rb'>>\s*stream\r?\n', head)
    assert content and b'/Subtype /Image' in head[:content.start()]
    size = int(re.search(rb'/Length\s+(\d+)', head).group(1))
    assert size == 1536 * 2172 * 3
    stream.seek(content.end()-len(head), 1)
    digest=hashlib.sha256()
    while size:
        chunk=stream.read(min(size, 1024**2))
        assert chunk
        digest.update(chunk)
        size -= len(chunk)
    return digest.digest()

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("source")
parser.add_argument("mobile", nargs="*")
parser.add_argument("--mac", help="Mac MCP output, 60 mm on the right, original page order")
args = parser.parse_args()
if not args.mac and not args.mobile:
    parser.error("provide at least one output")
with open(args.source, "rb") as f:
    ref = PdfReader(f, strict=True)
    assert len(ref.pages) == 1080
    expected = [image_hash(ref,f,p["/Resources"]["/XObject"].raw_get("/Scan")) for p in ref.pages]
    assert len(set(expected)) == 1080
    print("Verified source images",len(expected),flush=True)

for path in args.mobile + ([args.mac] if args.mac else []):
    mobile = path != args.mac
    with open(path,"rb") as f:
        reader=PdfReader(f,strict=True)
        assert len(reader.pages) == 1080
        f.seek(-128,2)
        offset=int(re.search(rb'startxref\s+(\d+)',f.read(128)).group(1))
        assert offset > 10**10
        f.seek(offset)
        assert re.search(rb'/W\s*\[\s*1\s+[5-8]\s+',f.read(1024))
        for i,p in enumerate(reader.pages):
            source=(i-1)%1080 if mobile else i
            width,height=(842,595) if mobile and i==541 else (595,842)
            assert abs(float(p.mediabox.width)-width-60*72/25.4)<0.01 and abs(float(p.mediabox.height)-height)<0.01
            form=p["/Resources"]["/XObject"]["/MIPage"] if mobile else p
            assert f'SCAN {source+1:04}' in p.extract_text(), i
            assert image_hash(reader,f,form["/Resources"]["/XObject"].raw_get("/Scan")) == expected[source], i
        print("PASS",path,"xref",offset,"1080/1080 image hashes, text, order and page geometry",flush=True)
