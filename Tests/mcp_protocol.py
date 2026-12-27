"""Dependency-free protocol and local window smoke tests. No real user session is touched."""
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time


def wait_for(path):
    deadline = time.monotonic() + 15
    while not path.exists():
        if time.monotonic() > deadline:
            raise TimeoutError(path)
        time.sleep(.04)


def test(root):
    env = dict(os.environ, HOME=str(root), CFFIXED_USER_HOME=str(root), TMPDIR=str(root))
    server = subprocess.Popen([sys.argv[1], "--mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              text=True, env=env)
    host = None

    def send(msg, response=True):
        wire = json.dumps(msg) if not isinstance(msg, str) else msg
        server.stdin.write(wire + "\n")
        server.stdin.flush()
        if response:
            assert select.select([server.stdout], [], [], 15)[0], "No MCP response"
            return json.loads(server.stdout.readline())

    counter = 0

    def rpc(method, params=None):
        nonlocal counter
        counter += 1
        ident = str(counter) if counter % 2 else counter
        msg = send(dict(jsonrpc="2.0", id=ident, method=method, params=params or {}))
        assert msg["jsonrpc"] == "2.0" and msg["id"] == ident, msg
        return msg

    def call(name, fail=False, **arguments):
        result = rpc("tools/call", dict(name=name, arguments=arguments))["result"]
        assert result["isError"] == fail, result
        if not fail:
            return result["structuredContent"]

    try:
        assert send("{")["error"]["code"] == -32700
        assert rpc("tools/list")["error"]["code"] == -32002
        info = rpc("initialize", dict(protocolVersion="2025-03-26", capabilities={},
                                      clientInfo=dict(name="test", version="1")))["result"]
        assert info["protocolVersion"] == "2025-03-26"
        send(dict(jsonrpc="2.0", method="notifications/initialized"), False)
        assert rpc("ping")["result"] == {}
        assert rpc("unknown")["error"]["code"] == -32601
        assert rpc("tools/call", dict(name="missing"))["error"]["code"] == -32602
        tools = rpc("tools/list")["result"]["tools"]
        assert len(tools) >= 14 and all(t["inputSchema"]["type"] == "object" for t in tools)
        call("pdf_connect_window", fail=True, workspace="window")
        call("pdf_import", fail=True, path=str(Path("build/fixtures/加密.pdf").resolve()))
        call("pdf_select", fail=True, page=1.5)
        call("pdf_export", fail=True, path=str(root / "bad.pdf"), documentIds=[])
        assert not (root / "bad.pdf").exists()
        assert call("pdf_workspace")["documents"] == []
        print("PASS: MCP negotiation, framing, request IDs, errors and noninteractive input validation")
        if len(sys.argv) < 3:
            return
        host = subprocess.Popen([sys.argv[2], "--mcp-window", str(root)], env=env)
        endpoint = root / "Library/Application Support/PDF Studio/MCP/window.json"
        wait_for(endpoint)
        assert endpoint.stat().st_mode & 0o077 == 0
        call("pdf_connect_window", workspace="window")
        src = Path("Resources/山海手记.pdf").resolve()
        doc = call("pdf_import", path=str(src))
        assert call("pdf_workspace")["workspace"] == "window"
        call("pdf_set_margins", right=24, pattern="dots")
        preview = call("pdf_page", page=1, preview=True)
        assert abs(preview["outputWidthMM"] - 234) < .01
        call("pdf_close", fail=True, documentId=doc["id"])
        call("pdf_connect_window", workspace="private")
        assert call("pdf_workspace")["documents"] == []
        call("pdf_connect_window", workspace="window")
        (root / "stop").touch()
        wait_for(root / "restarted")
        call("pdf_workspace", fail=True)
        # A disconnected client must not silently write to another workspace.
        call("pdf_set_margins", fail=True, right=8)
        call("pdf_connect_window", workspace="window")
        assert call("pdf_workspace")["selectedId"] == doc["id"]
        call("pdf_history", action="undo")
        (root / "finish").touch()
        assert host.wait(timeout=10) == 0
        assert not endpoint.exists()
        call("pdf_workspace", fail=True)
        print("PASS: live window control, private isolation, revoked credentials and cross-process undo")
    finally:
        if host and host.poll() is None:
            host.terminate()
            host.wait(timeout=5)
        server.stdin.close()
        try:
            assert server.wait(timeout=10) == 0
        except subprocess.TimeoutExpired:
            server.kill()
            server.wait()
            raise


with tempfile.TemporaryDirectory(prefix="mcp-test.", dir=Path("build").resolve()) as temp:
    test(Path(temp))
