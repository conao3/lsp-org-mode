"""Exercise the executable using actual LSP byte framing."""

import json
import os
from pathlib import Path
import select
import subprocess
from tempfile import TemporaryDirectory
import time
import unittest


class StdioTest(unittest.TestCase):
    def open_org(self, text):
        self.send("initialize", {"capabilities": {"textDocument": {
            "documentSymbol": {"hierarchicalDocumentSymbolSupport": True},
        }}}, 1)
        caps = self.result(1)["capabilities"]
        for feature in ("documentSymbol", "foldingRange", "definition"):
            self.assertTrue(caps[feature + "Provider"])
        self.assertTrue(caps["renameProvider"]["prepareProvider"])
        self.send("initialized", {})
        self.send("textDocument/didOpen", {"textDocument": {
            **self.document, "text": text,
        }})
        self.assertEqual(self.diagnostics(), [])

    def query(self, method, line=0, character=0, error=False, **extra):
        params = {"textDocument": self.document, **extra}
        if method not in ("documentSymbol", "foldingRange"):
            params["position"] = {"line": line, "character": character}
        self.send("textDocument/" + method, params, 2)
        if error:
            self.assertEqual(self.receive()["error"]["code"], -32602)
        else:
            return self.result(2)

    @staticmethod
    def span(line, start, end):
        return {"start": {"line": line, "character": start},
                "end": {"line": line, "character": end}}

    def test_outline_and_drawers(self):
        self.open_org("* TODO 親🌱 :tag:\n:PROPERTIES:\n:CUSTOM_ID: top\n:END:\n"
                      "*** Child\n:LOGBOOK:\ntext\n:END:\n"
                      "#+begin_src text\n[[#top]]\n#+end_src\n\n* Last")
        parent, sibling = self.query("documentSymbol")
        self.assertEqual(parent["name"], "親🌱")
        self.assertEqual(parent["selectionRange"], self.span(0, 7, 10))
        self.assertEqual(parent["children"][0]["name"], "Child")
        self.assertEqual(sibling["name"], "Last")
        self.assertEqual(self.query("foldingRange"), [
            {"startLine": start, "endLine": end}
            for start, end in [(0, 10), (1, 3), (4, 10), (5, 7), (8, 10)]
        ])
        self.assertIsNone(self.query("definition", 9, 4))

    def test_internal_links_and_rename(self):
        self.open_org("* TODO A🌱 :tag:\r\n:PROPERTIES:\r\n:CUSTOM_ID: old\r\n:END:\r\n"
                      "[[*A🌱][label]] [[A🌱]]\n🌱 [[#old][old]] [[#old]] [[#older]]\n"
                      "#+begin_src text\n[[#old]] [[A🌱]]\n#+end_src\n"
                      "# [[#old]]\n[[https://example.org]]")
        title = self.span(0, 7, 10)
        custom_id = self.span(2, 12, 15)
        for line, column, target in [(4, 9, title), (4, 19, title), (5, 7, custom_id)]:
            self.assertEqual(self.query("definition", line, column),
                             {"uri": self.uri, "range": target})
        for line, column in [(5, 28), (7, 4), (9, 6), (10, 7), (0, 2)]:
            self.assertIsNone(self.query("definition", line, column))
            self.assertIsNone(self.query("prepareRename", line, column))
        for line, column in [(4, 10), (5, 12), (0, 13), (2, 3)]:
            self.assertIsNone(self.query("prepareRename", line, column))
        for line, column, span, name in [
            (0, 7, title, "A🌱"), (2, 13, custom_id, "old"),
            (4, 3, self.span(4, 3, 6), "A🌱"), (5, 7, self.span(5, 6, 9), "old"),
        ]:
            self.assertEqual(self.query("prepareRename", line, column),
                             {"range": span, "placeholder": name})
        for line, column, name, spans in [
            (5, 7, "new-id", [custom_id, self.span(5, 6, 9), self.span(5, 20, 23)]),
            (0, 7, "New title", [title, self.span(4, 3, 6), self.span(4, 18, 21)]),
        ]:
            self.assertEqual(self.query("rename", line, column, newName=name),
                             {"changes": {self.uri: [
                                 {"range": span, "newText": name} for span in spans
                             ]}})
        # Requests leave the document unchanged until the client sends edits.
        self.assertEqual(self.query("definition", 5, 7)["range"], custom_id)
        self.send("textDocument/didChange", {
            "textDocument": self.document, "contentChanges": [{"text": "[[#old]]"}],
        })
        self.assertEqual(self.diagnostics(), [])
        self.assertIsNone(self.query("definition", 0, 3))
        self.assertEqual(self.query("documentSymbol"), [])
        self.assertEqual(self.query("foldingRange"), [])

    def test_changed_todo_settings(self):
        self.open_org("* OPEN Task")
        for change, name, span in [
            ({"range": self.span(0, 0, 0), "text": "#+TODO: OPEN | CLOSED\n"},
             "Task", self.span(1, 7, 11)),
            ({"text": "* OPEN Task"}, "OPEN Task", self.span(0, 2, 11)),
        ]:
            self.send("textDocument/didChange", {
                "textDocument": self.document, "contentChanges": [change],
            })
            self.assertEqual(self.diagnostics(), [])
            symbol, = self.query("documentSymbol")
            self.assertEqual((symbol["name"], symbol["selectionRange"]), (name, span))

    def test_comment_marker_is_not_a_title(self):
        self.open_org("* Foo\n[[Foo]]\n* COMMENT Bar :tag:\n:PROPERTIES:\n"
                      ":CUSTOM_ID: old\n:END:\n[[*Bar]] [[COMMENT Bar]]")
        for name in ("COMMENT", "COMMENT New"):
            self.query("rename", 1, 2, newName=name, error=True)
        title = self.span(2, 10, 13)
        self.assertIsNone(self.query("prepareRename", 2, 2))
        self.assertEqual(self.query("prepareRename", 2, 10),
                         {"placeholder": "Bar", "range": title})
        self.assertEqual(self.query("documentSymbol")[1]["selectionRange"], title)
        self.assertEqual(self.query("definition", 6, 3)["range"], title)
        self.assertIsNone(self.query("definition", 6, 12))
        edits = self.query("rename", 6, 3, newName="Commentary")["changes"][self.uri]
        self.assertEqual([e["range"] for e in edits], [title, self.span(6, 3, 6)])
        self.query("rename", 4, 12, newName="COMMENT")

    def test_rejected_renames(self):
        self.open_org("* Same\n* Same\n[[*Same]]\n* Other\n:PROPERTIES:\n"
                      ":CUSTOM_ID: abc\n:END:\n* Last\n:PROPERTIES:\n:CUSTOM_ID: xyz\n:END:")
        self.assertIsNone(self.query("definition", 2, 4))
        self.assertIsNone(self.query("prepareRename", 0, 2))
        for line, col, bad in [(2, 4, "x"), (3, 2, "Last"), (5, 12, "xyz"),
                               (5, 12, "two words"), (3, 2, "TODO Danger"),
                               (3, 2, "a]b"), (3, 2, "a\nb"), (3, 2, "")]:
            with self.subTest(bad=bad):
                self.query("rename", line, col, error=True, newName=bad)

    def test_explicit_targets_take_precedence(self):
        self.open_org("* Here\n[[Here]] [[*Here]]\n<<Here>> <<Taken>>")
        self.assertIsNone(self.query("definition", 1, 3))
        self.assertIsNone(self.query("prepareRename", 1, 3))
        self.query("rename", 0, 2, error=True, newName="Taken")
        edits = self.query("rename", 1, 12, newName="There")["changes"][self.uri]
        self.assertEqual([e["range"] for e in edits],
                         [self.span(0, 2, 6), self.span(1, 12, 16)])

    def test_local_files(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            self.uri = (root / "main file.org").as_uri()
            self.document = {"uri": self.uri}
            target = root / "other 🌱.org"
            target.write_text("#+TODO: OPEN | CLOSED\n* OPEN Disk\n", encoding="utf-8")
            self.open_org("[[file:other 🌱.org]]\n[[file:other 🌱.org::*Disk]]\n"
                          "[[file:other 🌱.org::#live]]\n[[file:missing.org]]\n"
                          "[[file:/ssh:host:/tmp/test.org]]")
            for line, span in [(0, self.span(0, 0, 0)), (1, self.span(1, 7, 11))]:
                self.assertEqual(self.query("definition", line, 4),
                                 {"uri": target.as_uri(), "range": span})
            for line in (2, 3, 4):
                self.assertIsNone(self.query("definition", line, 4))
            self.send("textDocument/didOpen", {"textDocument": {
                "uri": target.as_uri(),
                "text": "* Buffer\n:PROPERTIES:\n:CUSTOM_ID: live\n:END:",
            }})
            self.assertEqual(self.receive()["params"]["uri"], target.as_uri())
            self.assertIsNone(self.query("definition", 1, 4))
            self.assertEqual(self.query("definition", 2, 4),
                             {"uri": target.as_uri(), "range": self.span(2, 12, 16)})
            self.assertIsNone(self.query("prepareRename", 2, 4))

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
