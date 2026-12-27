"""Smoke-test the shipped Office renderer via stdio without local plug-ins or tools."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile


with tempfile.TemporaryDirectory(dir=Path(sys.argv[2]).resolve()) as tmp:
    folder = Path(tmp)
    source = folder / "离线导入.doc"
    source.write_bytes(rb"{\rtf1\ansi\b EmbeddedOfficeTest\b0\par}")
    target = folder / "output.pdf"
    requests = [dict(jsonrpc="2.0", id=0, method="initialize",
                     params=dict(protocolVersion="2025-11-25", clientInfo=dict(name="offline", version="1"),
                                 capabilities={})),
                dict(jsonrpc="2.0", method="notifications/initialized")]
    for index, (name, args) in enumerate([
        ("pdf_workspace", {}),
        ("pdf_import", {"path": str(source)}),
        ("pdf_page", {"page": 1}),
        ("pdf_export", {"path": str(target)}),
    ], start=1):
        requests.append(dict(jsonrpc="2.0", id=index, method="tools/call",
                             params=dict(name=name, arguments=args)))
    data = "".join(json.dumps(req) + "\n" for req in requests)
    result = subprocess.run([sys.argv[1], "--mcp"], text=True, input=data, stdout=subprocess.PIPE, check=True,
                            timeout=120, cwd=tmp, env=dict(PATH="", HOME=tmp, CFFIXED_USER_HOME=tmp, TMPDIR=tmp))
    replies = [json.loads(line) for line in result.stdout.splitlines()]
    assert [reply["id"] for reply in replies] == list(range(5)), replies
    for reply in replies[1:]:
        assert not reply["result"]["isError"], reply
    assert replies[1]["result"]["structuredContent"]["officeInstalled"]
    assert "EmbeddedOfficeTest" in replies[3]["result"]["structuredContent"]["text"]
    assert target.read_bytes().startswith(b"%PDF-")
    assert not (folder / "Library/Application Support/PDF Studio/PlugIns").exists()
    print("PASS: built-in Office import, page text and export with an empty user home and PATH")
