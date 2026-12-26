"""Exercise the executable using actual LSP byte framing."""

import json
import os
from pathlib import Path
import select
import subprocess
import time
import unittest


class StdioTest(unittest.TestCase):
    def setUp(self):
        executable = Path(__file__).resolve().parent.parent / "bin" / "lsp-org-mode"
        self.server = subprocess.Popen(
            [str(executable)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            bufsize=0,
        )
        self.addCleanup(self.server.stdin.close)
        self.addCleanup(self.server.stdout.close)
        self.addCleanup(self.stop_server)
        self.uri = "file:///tmp/日本語🌱.org"
        self.document = {"uri": self.uri}
        self.received = bytearray()

    def stop_server(self):
        if self.server.poll() is None:
            self.server.stdin.close()
            try:
                self.server.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.server.kill()
                self.server.wait()

    @staticmethod
    def frame(body):
        header = (
            f"content-length: {len(body)}\r\n"
            "Content-Type: application/vscode-jsonrpc; charset=utf-8\r\n\r\n"
        )
        return header.encode("ascii") + body

    def send_body(self, body):
        self.server.stdin.write(self.frame(body))

    def request_frame(self, method, params=None, request_id=None):
        request = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            request["params"] = params
        if request_id is not None:
            request["id"] = request_id
        return self.frame(json.dumps(request, ensure_ascii=False, indent=2).encode("utf-8"))

    def send(self, method, params=None, request_id=None):
        self.server.stdin.write(self.request_frame(method, params, request_id))

    def read_more(self, deadline):
        stream = self.server.stdout
        remaining = max(0, deadline - time.monotonic())
        self.assertTrue(select.select([stream], [], [], remaining)[0], "LSP response timed out")
        chunk = os.read(stream.fileno(), 65536)
        self.assertTrue(chunk, "unexpected end of response")
        self.received.extend(chunk)

    def receive(self):
        deadline = time.monotonic() + 10
        while (separator := self.received.find(b"\r\n\r\n")) < 0:
            self.read_more(deadline)
        header = self.received[:separator]
        lengths = [
            value
            for name, value in (line.split(b":", 1) for line in header.split(b"\r\n"))
            if name.lower() == b"content-length"
        ]
        self.assertEqual(len(lengths), 1)
        start = separator + 4
        end = start + int(lengths[0])
        while len(self.received) < end:
            self.read_more(deadline)
        body = bytes(self.received[start:end])
        del self.received[:end]
        return json.loads(body.decode("utf-8"))

    def result(self, request_id):
        response = self.receive()
        self.assertEqual(response["id"], request_id)
        self.assertNotIn("error", response)
        return response["result"]

    def diagnostics(self):
        notification = self.receive()
        self.assertEqual(notification["method"], "textDocument/publishDiagnostics")
        self.assertEqual(notification["params"]["uri"], self.uri)
        return notification["params"]["diagnostics"]

    def test_null_shutdown_and_exit_params(self):
        self.send("initialize", {"capabilities": {}}, 1)
        self.result(1)
        self.send("initialized", {})
        self.send_body(b'{"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}')
        self.assertIsNone(self.result(2))
        self.send_body(b'{"jsonrpc":"2.0","method":"exit","params":null}')
        self.assertEqual(self.server.wait(timeout=10), 0)

    def test_org_session(self):
        self.send("initialize", {
            "capabilities": {"textDocument": {
                "semanticTokens": {"tokenTypes": []},
                "documentSymbol": {"hierarchicalDocumentSymbolSupport": True},
            }}
        }, "init")
        response = self.receive()
        capabilities = response["result"]["capabilities"]
        self.assertEqual(response["id"], "init")
        self.assertEqual(capabilities["textDocumentSync"], {"openClose": True, "change": 2})
        self.assertEqual(capabilities["semanticTokensProvider"]["legend"]["tokenModifiers"], [])
        self.assertTrue(capabilities["documentSymbolProvider"])
        self.send("initialized", {})

        self.send("textDocument/didOpen", {"textDocument": {
            **self.document, "text": "* 日本語🌱\n#+begin_src em\n(+ 1 2)\n"
        }})
        self.assertEqual(self.diagnostics()[0]["range"]["start"]["line"], 1)
        self.send("textDocument/completion", {
            "textDocument": self.document, "position": {"line": 1, "character": 14},
        }, 1)
        items = self.result(1)["items"]
        elisp = next(item for item in items if item["label"] == "emacs-lisp")
        self.assertEqual(elisp["textEdit"]["range"]["start"]["character"], 12)

        self.send("textDocument/didChange", {
            "textDocument": self.document,
            "contentChanges": [{"text": ("* 日本語🌱\n#+begin_src emacs-lisp\n(+ 1 2)\n#+end_src\n\n"
                          "** Table\n| 日 | a|\n| x|🌱 |")}],
        })
        self.assertEqual(self.diagnostics(), [])
        self.send("textDocument/didChange", {
            "textDocument": self.document,
            "contentChanges": [{
                "range": {
                    "start": {"line": 0, "character": 5},
                    "end": {"line": 0, "character": 7},
                },
                "text": "!",
            }],
        })
        self.assertEqual(self.diagnostics(), [])
        self.send("textDocument/semanticTokens/full", {"textDocument": self.document}, 2)
        self.assertEqual(self.result(2)["data"][:3], [0, 0, 6])
        self.send("textDocument/foldingRange", {"textDocument": self.document}, 3)
        self.assertEqual(self.result(3), [
            {"startLine": 0, "endLine": 7}, {"startLine": 1, "endLine": 3},
            {"startLine": 5, "endLine": 7},
        ])

        self.send("textDocument/documentSymbol", {"textDocument": self.document}, 4)
        parent, = self.result(4)
        self.assertEqual(parent["name"], "日本語!")
        self.assertEqual(parent["children"][0]["name"], "Table")
        self.assertEqual(parent["range"]["end"], {"line": 7, "character": 8})

        self.send("textDocument/codeAction", {
            "textDocument": self.document,
            "range": {
                "start": {"line": 7, "character": 2},
                "end": {"line": 7, "character": 2},
            },
            "context": {"diagnostics": []},
        }, 5)
        action, = self.result(5)
        self.assertEqual(action["title"], "Align table")
        self.send("codeAction/resolve", action, 6)
        edit, = self.result(6)["edit"]["changes"][self.uri]
        self.assertEqual(edit["range"]["start"], {"line": 6, "character": 0})
        self.assertIn("🌱", edit["newText"])
        self.assertNotEqual(edit["newText"], "| 日 | a|\n| x|🌱 |")

        self.send("textDocument/didClose", {"textDocument": self.document})
        self.assertEqual(self.diagnostics(), [])
        self.send("textDocument/documentSymbol", {"textDocument": self.document}, 7)
        self.assertEqual(self.receive()["error"]["code"], -32603)

        self.send_body(b"{")
        self.assertEqual(self.receive()["error"]["code"], -32700)
        self.send("unknown/method", request_id=8)
        self.assertEqual(self.receive()["error"]["code"], -32601)
        self.send("shutdown", request_id=9)
        self.assertIsNone(self.result(9))
        self.send("exit")
        self.assertEqual(self.server.wait(timeout=10), 0)

    def test_fragmented_utf8_and_pipelined_flat_symbols(self):
        self.send("initialize", {
            "capabilities": {"textDocument": {
                "documentSymbol": {"hierarchicalDocumentSymbolSupport": False},
            }},
        }, 1)
        self.assertTrue(self.result(1)["capabilities"]["documentSymbolProvider"])

        # Split inside a UTF-8 character, then append two requests immediately.
        opening = self.request_frame("textDocument/didOpen", {"textDocument": {
            **self.document, "text": "* 親🌱\r\n** 子é\r\n* 別",
        }})
        split = opening.index("🌱".encode("utf-8")) + 1
        self.server.stdin.write(opening[:split])
        self.server.stdin.write(
            opening[split:]
            + self.request_frame("textDocument/documentSymbol", {"textDocument": self.document}, 2)
            + self.request_frame("textDocument/foldingRange", {"textDocument": self.document}, 3)
        )
        self.assertEqual(self.diagnostics(), [])
        parent, child, sibling = self.result(2)
        self.assertEqual(parent["name"], "親🌱")
        self.assertEqual(child["name"], "子é")
        self.assertEqual(child["containerName"], "親🌱")
        self.assertNotIn("containerName", sibling)
        self.assertEqual(parent["location"], {"uri": self.uri, "range": {
            "start": {"line": 0, "character": 2}, "end": {"line": 0, "character": 5},
        }})
        self.assertEqual(self.result(3), [{"startLine": 0, "endLine": 1}])
        self.send("shutdown", request_id=4)
        self.assertIsNone(self.result(4))
        self.send("exit")
        self.assertEqual(self.server.wait(timeout=10), 0)


if __name__ == "__main__":
    unittest.main()
