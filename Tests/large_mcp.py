"""Optional >10 GiB Mac regression using the same scans as the iOS tests.

python Mobile/Stress/make_scans.py
PYTHONPATH=build/mcp-sdk build/test-python Tests/large_mcp.py build/Products.noindex/PDFStudio

Allow ~12 GB additional disk space for a full output. Only the temporary copy
is removed. Dependencies: mcp, Pillow and pypdf.
"""
import argparse
import asyncio
import base64
from datetime import timedelta
import hashlib
import io
from pathlib import Path
import re
import tempfile
import time

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client
from PIL import Image, ImageStat
from pypdf import PdfReader


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        while data := stream.read(1024 * 1024):
            h.update(data)
    return h.digest()


def inspect(path, added_mm):
    # Passing the path directly to PdfReader may copy the entire file to RAM.
    hashes = []
    with path.open('rb') as stream:
        stream.seek(-1024, 2)
        offset = int(re.search(rb'startxref\s+(\d+)\s+%%EOF', stream.read())[1])
        assert offset > 9_999_999_999
        stream.seek(offset)
        header = stream.read(1024).split(b'stream', 1)[0]
        assert b'/XRef' in header, 'Expected an xref stream instead of fixed-width decimal offsets'
        width = int(re.search(rb'/W\s*\[\s*1\s+(\d+)', header)[1])
        assert 8 * width >= offset.bit_length()
        print(path.name, 'startxref', offset, 'offset bytes', width, flush=True)
        stream.seek(0)
        pdf = PdfReader(stream, strict=True)
        assert len(pdf.pages) == 1080
        # Test both sides of the 4 GiB and 10 GB addressing boundaries.
        for index in (1, 428, 429, 430, 540, 541, 999, 1000, 1001, 1080):
            page = pdf.pages[index - 1]
            assert f'SCAN {index:04}' in page.extract_text()
            assert abs(float(page.cropbox.width) - 595 - added_mm * 72 / 25.4) < .01
            assert abs(float(page.cropbox.height) - 842) < .01
            pixel_data = page['/Resources']['/XObject']['/Scan'].get_data()
            assert len(pixel_data) == 1536 * 2172 * 3
            hashes.append(hashlib.sha256(pixel_data).digest())
    return hashes


async def exercise(client, source, target):
    async def call(tool, **arguments):
        start = time.perf_counter()
        response = await client.call_tool('pdf_' + tool, arguments)
        assert not response.isError, response.content[0]
        print(tool, arguments.get('page', ''), round(time.perf_counter() - start, 3), 's', flush=True)
        if arguments.get('preview'):
            with Image.open(io.BytesIO(base64.b64decode(response.content[1].data))) as image:
                assert max(ImageStat.Stat(image).stddev) > 5
        return response.structuredContent

    await client.initialize()
    assert (await call('workspace'))['workspace'] == 'private'
    for path in (source, target):
        doc = await call('import', path=str(path))
        assert doc['pageCount'] == 1080 and not doc['warning']
        for number in (1, 540, 1080):
            assert (await call('select', page=number))['page'] == number
            page = await call('page', page=number, preview=True)
            assert f'SCAN {number:04}' in page['text']
        search = await call('search', query='SCAN 1080')
        assert search['matchingPages'] == 1 and search['hits'][0]['page'] == 1080
        if path == source:
            await call('set_margins', right=60, pattern='squares', gap=6)
            preview = await call('page', page=1080, preview=True)
            assert abs(preview['outputWidthMM'] - preview['widthMM'] - 60) < .01
            result = await call('export', path=str(target))
            assert result['pageCount'] == 1080
        await call('close', documentId=doc['id'])


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('binary', type=Path)
    parser.add_argument('--source', type=Path, default=Path('build/large21/scans.pdf'))
    args = parser.parse_args()
    binary = args.binary.resolve()
    if binary.suffix == '.app':
        binary /= 'Contents/MacOS/PDFStudio'
    source = args.source.resolve()
    assert source.stat().st_size > 10 * 1024 ** 3
    before = digest(source)
    with tempfile.TemporaryDirectory(prefix='large-mcp.', dir=source.parent) as folder:
        target = Path(folder) / 'notebook.pdf'
        params = StdioServerParameters(command=str(binary), args=['--mcp'], cwd=folder)
        async with stdio_client(params) as streams:
            async with ClientSession(*streams, read_timeout_seconds=timedelta(minutes=20)) as client:
                await exercise(client, source, target)
        assert inspect(source, 0) == inspect(target, 60)
        assert before == digest(source)
        print('PASS: large-file import, search, preview, 60 mm margin, export and reimport',
              source.stat().st_size, target.stat().st_size, 'bytes')


if __name__ == '__main__':
    asyncio.run(main())
