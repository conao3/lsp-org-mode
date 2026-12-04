"""Exercise the executable using actual LSP byte framing."""

import json
from pathlib import Path
import select
import subprocess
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

    def stop_server(self):
        if self.server.poll() is None:
            self.server.stdin.close()
            try:
                self.server.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.server.kill()
                self.server.wait()

    def send_body(self, body):
        header = (
            f"content-length: {len(body)}\r\n"
            "Content-Type: application/vscode-jsonrpc; charset=utf-8\r\n\r\n"
        )
        self.server.stdin.write(header.encode() + body)

    def send(self, method, params=None, request_id=None):
        request = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            request["params"] = params
        if request_id is not None:
            request["id"] = request_id
        self.send_body(json.dumps(request, ensure_ascii=False, indent=2).encode())

    def receive(self):
        stream = self.server.stdout
        self.assertTrue(select.select([stream], [], [], 10)[0], "no LSP response")
        length = int(stream.readline().split(b":")[1])
        self.assertEqual(stream.readline(), b"\r\n")
        body = bytearray()
        while len(body) < length:
            self.assertTrue(select.select([stream], [], [], 10)[0], "short response")
            chunk = stream.read(length - len(body))
            self.assertTrue(chunk, "unexpected end of response")
            body.extend(chunk)
        return json.loads(body)

    def diagnostics(self):
        notification = self.receive()
        self.assertEqual(notification["method"], "textDocument/publishDiagnostics")
        self.assertEqual(notification["params"]["uri"], self.uri)
        return notification["params"]["diagnostics"]

    def test_org_session(self):
        self.send("initialize", {
            "capabilities": {"textDocument": {"semanticTokens": {"tokenTypes": []}}}
        }, "init")
        response = self.receive()
        capabilities = response["result"]["capabilities"]
        self.assertEqual(response["id"], "init")
        self.assertEqual(capabilities["textDocumentSync"], {"openClose": True, "change": 2})
        self.assertEqual(capabilities["semanticTokensProvider"]["legend"]["tokenModifiers"], [])
        self.send("initialized", {})

        self.send("textDocument/didOpen", {"textDocument": {
            **self.document, "text": "* 日本語🌱\n#+begin_src em\n(+ 1 2)\n"
        }})
        self.assertEqual(self.diagnostics()[0]["range"]["start"]["line"], 1)
        self.send("textDocument/completion", {
            "textDocument": self.document, "position": {"line": 1, "character": 14},
        }, 1)
        items = self.receive()["result"]["items"]
        elisp = next(item for item in items if item["label"] == "emacs-lisp")
        self.assertEqual(elisp["textEdit"]["range"]["start"]["character"], 12)

        self.send("textDocument/didChange", {
            "textDocument": self.document,
            "contentChanges": [{"text": "* 日本語🌱\n#+begin_src emacs-lisp\n(+ 1 2)\n#+end_src\n"}],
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
        self.assertEqual(self.receive()["result"]["data"][:3], [0, 0, 6])
        self.send("textDocument/foldingRange", {"textDocument": self.document}, 3)
        self.assertEqual(self.receive()["result"], [
            {"startLine": 0, "endLine": 3}, {"startLine": 1, "endLine": 3},
        ])
        self.send("textDocument/didClose", {"textDocument": self.document})
        self.assertEqual(self.diagnostics(), [])

        self.send_body(b"{")
        self.assertEqual(self.receive()["error"]["code"], -32700)
        self.send("unknown/method", request_id=4)
        self.assertEqual(self.receive()["error"]["code"], -32601)
        self.send("shutdown", request_id=5)
        self.assertIsNone(self.receive()["result"])
        self.send("exit")
        self.assertEqual(self.server.wait(timeout=10), 0)


if __name__ == "__main__":
    unittest.main()
