"""Optional end-to-end check using the official Python MCP client.

PYTHONPATH=build/mcp-sdk build/test-python Tests/mcp_sdk.py build/Products.noindex/PDFStudio [--office]
"""
import argparse
import asyncio
import base64
import io
import json
import tempfile
from datetime import timedelta
from pathlib import Path

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client
from PIL import Image
from pypdf import PdfReader
from reportlab.pdfgen.canvas import Canvas


def make_pdf(path, titles):
    pdf = Canvas(str(path), pagesize=(360, 288))
    for title in titles:
        pdf.drawString(36, 225, title)
        pdf.showPage()
    pdf.save()


async def check(client, root, office):
    info = await client.initialize()
    assert info.serverInfo.name == "pdf-studio" and info.capabilities.tools is not None
    await client.send_ping()
    listing = await client.list_tools()
    names = {t.name for t in listing.tools}
    assert len(names) == len(listing.tools)
    assert {"pdf_workspace", "pdf_connect_window", "pdf_import", "pdf_select", "pdf_page",
            "pdf_search", "pdf_set_margins", "pdf_arrange", "pdf_compress", "pdf_export",
            "pdf_close", "pdf_history", "pdf_stamp", "pdf_process_scan"} <= names
    print("PASS: Python MCP SDK handshake, ping and tool discovery", info.protocolVersion)

    async def call(name, **args):
        result = await client.call_tool(name, args)
        assert not result.isError, (name, result.content[0])
        data = result.structuredContent
        assert isinstance(data, dict) and json.loads(result.content[0].text) == data
        if args.get("preview"):
            preview = result.content[1]
            assert preview.type == "image" and preview.mimeType == "image/jpeg"
            with Image.open(io.BytesIO(base64.b64decode(preview.data, validate=True))) as image:
                assert image.format == "JPEG"
                assert abs(image.width / image.height - data["outputWidthMM"] / data["outputHeightMM"]) < 0.01
                image.verify()
        return data

    async def reject(name, **args):
        result = await client.call_tool(name, args)
        assert result.isError and result.content[0].text, (name, args)
        return result.content[0].text

    state = await call("pdf_workspace")
    assert state["workspace"] == "private" and state["documents"] == []
    await reject("pdf_connect_window", workspace="window")
    await reject("pdf_import", path="not-absolute.pdf")
    a, b = root / "讲义 #1.pdf", root / "手册.pdf"
    make_pdf(a, ["FirstPage", "SecondPage"])
    make_pdf(b, ["ThirdPage"])
    original = (a.read_bytes(), b.read_bytes())
    first = await call("pdf_import", path=str(a))
    second = await call("pdf_import", path=str(b))
    assert (first["pageCount"], second["pageCount"]) == (2, 1)
    aid, bid = first["id"], second["id"]
    state = await call("pdf_workspace")
    assert state["selectedId"] == bid and [f["id"] for f in state["documents"]] == [aid, bid]
    await call("pdf_select", documentId=aid, page=2)
    page = await call("pdf_page")
    assert "SecondPage" in page["text"] and abs(page["widthMM"] - 127) < 0.01
    assert (await call("pdf_page", textOffset=6))["text"].startswith("Page")
    await reject("pdf_page", textOffset=800)
    hits = await call("pdf_search", query="firstpage")
    assert hits["matchingPages"] == 1 and hits["hits"][0]["page"] == 1
    assert hits["hits"][0]["count"] == 1 and "FirstPage" in hits["hits"][0]["excerpt"]
    await reject("pdf_page", page=0)
    await reject("pdf_page", page=3)
    await reject("pdf_set_margins", right=True)
    await reject("pdf_set_margins", left=-128)
    print("PASS: private workspace, Unicode paths, selection, search and invalid inputs")

    damaged = root / "damaged.pdf"
    damaged.write_bytes(b"not a PDF")
    long_pdf = root / "long.pdf"
    make_pdf(long_pdf, ["Keyword"] * 102 + [""])
    initial = await call("pdf_workspace")
    await reject("pdf_import")
    await reject("pdf_import", path=str(a), paths=[str(b)])
    await reject("pdf_import", paths=[str(a), str(a)])
    await reject("pdf_import", paths=[str(a), "relative.pdf"])
    await reject("pdf_import", paths=[])
    message = await reject("pdf_import", paths=[str(b), str(long_pdf), str(damaged)])
    assert damaged.name in message and (await call("pdf_workspace")) == initial
    batch = await call("pdf_import", paths=[str(long_pdf), str(a), str(b)])
    assert batch["pageCount"] == 106 and batch["selectedId"] == bid
    long_id = batch["documents"][0]["id"]
    assert batch["documentIds"] == [long_id, aid, bid]
    first_hits = await call("pdf_search", documentId=long_id, query="keyword")
    assert first_hits["matchingPages"] == 102 and len(first_hits["hits"]) == 100
    next_hits = await call("pdf_search", documentId=long_id, query="keyword", offset=first_hits["nextOffset"])
    assert [item["page"] for item in next_hits["hits"]] == [101, 102] and "nextOffset" not in next_hits
    await reject("pdf_search", query="Keyword", offset=-1)
    blank = await call("pdf_page", documentId=long_id, page=103)
    assert not blank["hasText"] and "pdf_process_scan" in blank["hint"]
    await call("pdf_close", documentId=long_id)
    await call("pdf_select", documentId=aid, page=2)
    await reject("pdf_set_margins", documentId=aid, documentIds=[bid], right=12)
    await reject("pdf_set_margins", documentIds=[aid, bid], right=12, pages="2")
    assert (await call("pdf_workspace")) == initial
    margins = await call("pdf_set_margins", documentIds=[aid, bid], right=12, pattern="dots")
    assert margins["selectedId"] == aid and margins["page"] == 2
    assert all(doc["design"]["edges"][2] == "12" for doc in margins["documents"])
    single = root / "one.pdf"
    await reject("pdf_export", documentId=aid, documentIds=[bid], path=str(single))
    await call("pdf_export", documentId=bid, path=str(single))
    assert PdfReader(single).pages[0].extract_text().strip() == "ThirdPage"
    rolled_back = await call("pdf_history", action="undo")
    assert not rolled_back["canUndo"] and rolled_back["documents"] == initial["documents"]
    print("PASS: atomic batch import and design, preserved selection, single export, search pagination and OCR hint")

    await call("pdf_set_margins", documentId=aid, right=25.4, pattern="squares", gap=6, pages="1")
    page = await call("pdf_page", documentId=aid, page=1, preview=True)
    assert abs(page["outputWidthMM"] - 152.4) < 0.01
    assert abs((await call("pdf_page", documentId=aid, page=2))["outputWidthMM"] - 127) < 0.01
    await call("pdf_history", action="undo")
    assert abs((await call("pdf_page", documentId=aid, page=1))["outputWidthMM"] - 127) < 0.01
    await call("pdf_history", action="redo")
    merged = root / "merged.pdf"
    merged_info = await call("pdf_export", documentIds=[bid, aid], path=str(merged))
    assert merged_info["pageCount"] == 3 and merged_info["path"] == str(merged)
    pages = PdfReader(merged).pages
    assert [p.extract_text().strip() for p in pages] == ["ThirdPage", "FirstPage", "SecondPage"]
    assert [round(float(p.mediabox.width)) for p in pages] == [360, 432, 360]
    saved = merged.read_bytes()
    await reject("pdf_export", path=str(merged))
    await reject("pdf_export", path=str(a))
    invalid = root / "invalid.pdf"
    await reject("pdf_export", documentIds=[aid, aid], path=str(invalid))
    await reject("pdf_export", documentIds=[aid], firstPage=2, lastPage=1, path=str(invalid))
    assert not invalid.exists()
    assert merged.read_bytes() == saved
    print("PASS: per-page design, JPEG preview, undo/redo, merge order and overwrite refusal")

    await call("pdf_arrange", documentId=aid, order="2-1,2", rotate="90")
    part = root / "part.pdf"
    await call("pdf_export", documentIds=[aid], firstPage=2, lastPage=3, path=str(part))
    pages = PdfReader(part).pages
    assert [p.extract_text().strip() for p in pages] == ["FirstPage", "SecondPage"]
    assert all(p.rotation == 90 for p in pages)
    await call("pdf_history", action="undo")
    assert "FirstPage" in (await call("pdf_page", documentId=aid, page=1))["text"]
    await reject("pdf_process_scan", documentId=bid)
    await call("pdf_process_scan", documentId=bid, trim=True, ocr=True)
    assert (await call("pdf_page", documentId=bid))["widthMM"] < 127
    await call("pdf_history", action="undo")
    await call("pdf_stamp", documentId=bid, header="QAheader", numbered=True)
    assert "QAheader" in (await call("pdf_page", documentId=bid))["text"]
    await call("pdf_history", action="undo")
    print("PASS: reversible scan workflow, header and page numbers")
    await call("pdf_compress", documentId=bid, quality="lossless")
    await call("pdf_close", documentId=bid)
    assert [f["id"] for f in (await call("pdf_workspace"))["documents"]] == [aid]
    await call("pdf_close", documentId=aid)
    assert not (await call("pdf_workspace"))["canUndo"]
    fresh = await call("pdf_import", path=str(a))
    assert fresh["design"]["edges"] == ["0"] * 4
    await call("pdf_close", documentId=fresh["id"])
    assert (a.read_bytes(), b.read_bytes()) == original
    print("PASS: reorder, duplicate, rotate, range export, compression and source preservation")

    if office:
        assert state["officeInstalled"], "Missing bundled Office renderer"
        from docx import Document
        from pptx import Presentation
        from pptx.util import Pt

        doc = Document()
        doc.add_paragraph("OfficeWord")
        word = root / "讲义.docx"
        doc.save(word)
        deck = Presentation()
        slide = deck.slides.add_slide(deck.slide_layouts[6])
        slide.shapes.add_textbox(Pt(20), Pt(20), Pt(300), Pt(60)).text = "OfficeSlide"
        slides = root / "课件.pptx"
        deck.save(slides)
        chinese = Document()
        chinese.add_paragraph("湖光与山脊  ·  观察记录")
        chinese_file = root / "观察.docx"
        chinese.save(chinese_file)
        imported = await call("pdf_import", paths=[str(p) for p in (word, slides, chinese_file)])
        ids = imported["documentIds"][:2]
        assert "观察记录" in (await call("pdf_page"))["text"]
        assert (await call("pdf_search", query="观察记录"))["matchingPages"] == 1
        out = root / "office.pdf"
        await call("pdf_export", documentIds=ids, path=str(out))
        pages = PdfReader(out).pages
        assert [p.extract_text().strip() for p in pages] == ["OfficeWord", "OfficeSlide"]
        assert pages[0].mediabox.height > pages[0].mediabox.width
        assert pages[1].mediabox.width > pages[1].mediabox.height
        print("PASS: mixed Office batch, Chinese reading order and search, SDK export")


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path, help="PDFStudio executable or PDF Studio.app")
    parser.add_argument("--office", action="store_true", help="Also exercise the bundled offline Office renderer")
    args = parser.parse_args()
    binary = args.binary.resolve()
    if binary.suffix == ".app":
        binary /= "Contents/MacOS/PDFStudio"
    if not binary.is_file() or b"pdf_connect_window" not in binary.read_bytes():
        parser.error("Choose an MCP-enabled PDFStudio executable to avoid launching an older GUI.")
    with tempfile.TemporaryDirectory(prefix="mcp-sdk.", dir=Path(__file__).resolve().parents[1] / "build") as tmp:
        root = Path(tmp)
        home = root / "home"
        home.mkdir()
        server = StdioServerParameters(
            command=str(binary), args=["--mcp"], cwd=root,
            env={"HOME": str(home), "CFFIXED_USER_HOME": str(home), "TMPDIR": tmp},
        )
        async with stdio_client(server) as streams:
            async with ClientSession(*streams, read_timeout_seconds=timedelta(seconds=90)) as client:
                await check(client, root, args.office)


if __name__ == "__main__":
    asyncio.run(main())
