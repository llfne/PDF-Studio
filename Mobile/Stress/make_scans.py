"""Build an addressable, >10 GiB PDF with unique, visible, uncompressed scans.

Run from the repository root with numpy, Pillow, pypdf and pypdfium2 installed.
The input pages are rendered from the project's own sample PDF. The file
contains no padding, sparse holes, dummy attachments or shared image objects.
"""
from pathlib import Path
import struct, sys, time
import numpy as np
import pypdfium2 as pdfium

directory = Path(sys.argv[1] if len(sys.argv) > 1 else 'build/large21')
directory.mkdir(parents=True, exist_ok=True)
count, width, height = 1080, 1536, 2172
doc = pdfium.PdfDocument("docs/original.pdf")
templates = []
for p in doc:
    image = p.render(scale=width/p.get_width()).to_pil().convert('RGB').resize((width,height))
    templates.append(np.clip(np.array(image), 5, 250) - np.uint8(4))
rng = np.random.default_rng(21)
file = directory / 'scans.pdf'
start = time.monotonic()
with file.open("xb") as f:
    def line(s): f.write(s.encode("ascii")+b"\n")
    offsets = [0]
    def begin():
        offsets.append(f.tell())
        line(f"{len(offsets)-1} 0 obj")
    line("%PDF-1.7")
    f.write(b'%\xe2\xe3\xcf\xd3\n')
    begin()
    line("<< /Type /Catalog /Pages 2 0 R >>\nendobj")
    begin()
    line(f"<< /Type /Pages /Count {count} /Kids [")
    for i in range(count):
        line(f"{4+3*i} 0 R")
    line("] >>\nendobj")
    begin()
    line("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj")
    for i in range(count):
        begin()
        line(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F 3 0 R >> /XObject << /Scan {6+3*i} 0 R >> >> /Contents {5+3*i} 0 R >>\nendobj")
        begin()
        commands = f"q 595 0 0 842 0 0 cm /Scan Do Q\nq 1 1 1 rg 435 4 155 24 re f 0 0 0 rg BT /F 15 Tf 448 10 Td (SCAN {i+1:04}) Tj ET Q"
        line(f"<< /Length {len(commands)} >>\nstream\n{commands}\nendstream\nendobj")
        begin()
        pixels = rng.integers(0, 9, (height,width,3), dtype=np.uint8)
        pixels += templates[i%len(templates)]
        line(f"<< /Type /XObject /Subtype /Image /Width {width} /Height {height} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length {pixels.nbytes} >>\nstream")
        f.write(memoryview(pixels))
        line("\nendstream\nendobj")
        if i % 100 == 99: print(i+1, f.tell(), round(time.monotonic()-start,2),flush=True)
    begin()
    # Classic xref offsets cannot represent 11-digit values.
    xref = b''.join(struct.pack('>BQH', 1 if i else 0, offset, 0 if i else 65535) for i,offset in enumerate(offsets))
    line(f"<< /Type /XRef /Root 1 0 R /W [1 8 2] /Size {len(offsets)} /Length {len(xref)} >>\nstream")
    f.write(xref)
    line(f"\nendstream\nendobj\nstartxref\n{offsets[-1]}\n%%EOF")
assert file.stat().st_size > 10 * 1024**3
from pypdf import PdfReader
with file.open('rb') as source:
    check = PdfReader(source, strict=True)
    assert len(check.pages) == count
    for n in [0, count//2, count-1]:
        page = check.pages[n]
        assert f"SCAN {n+1:04}" in page.extract_text()
        data = page["/Resources"]["/XObject"]["/Scan"].get_data()
        assert len(data) == width * height * 3 and len(set(data[:1024])) > 1
print("Verified",count,file.stat().st_size, file.stat().st_blocks*512)
(directory/'ready').write_text(str(file.stat().st_size))
