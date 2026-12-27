import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import desktop


class MixedSessions(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        self.uid = "878b6b7d-6d7f-4b9e-8e6c-11b782a415a3"
        self.codex = self.home/".codex/sessions/2026/10/01"/("rollout-" + self.uid + ".jsonl")
        self.claude = self.home/".claude/projects/test"/(self.uid + ".jsonl")
        for path in [self.codex, self.claude]:
            path.parent.mkdir(parents=True)
        self.args = dict(source="codex", root=str(self.home/".codex"), target=str(self.home/".claude"),
                         skill=False, combined=True, project=str(self.home))

    def test_identity_dates_and_warnings(self):
        self.codex.write_text('{"type":"event_msg","timestamp":"2026-01-01T00:00:00Z","payload":{"type":"user_message","message":"same"}}\n'
                              '{"type":"event_msg","timestamp":"2026-10-01T00:00:00Z","payload":{"type":"task_complete"}}\ninvalid\n')
        self.claude.write_text('{"type":"user","message":{"role":"user","content":"same"}}\n')
        os.utime(self.codex, (100, 100))
        with patch("history.read", side_effect=AssertionError("full scan in initial index")):
            entries = desktop.run(dict(self.args, action="index"))["entries"]
        self.assertEqual({e["client"] for e in entries}, {"codex", "claude"})
        self.assertEqual({e["threadID"] for e in entries}, {self.uid})
        self.assertEqual({e["title"] for e in entries}, {"same"})
        info = desktop.run(dict(self.args, action="summaries", items=entries))["summaries"]
        self.assertEqual([(r["status"], r["date"]) for r in info], [("warning", 1767225600), ("ready", 0)])
        for entry, summary in zip(entries, info):
            preview = desktop.run(dict(self.args, source=entry["client"], action="preview", path=entry["path"]))
            for field in ["status", "date", "partial"]:
                self.assertEqual(summary[field], preview[field])
            self.assertEqual(summary["revision"], preview["revision"])

    def test_invalid_missing_and_wrong_format(self):
        self.codex.write_text("invalid\n")
        item = dict(client="codex", path=str(self.codex))
        def status():
            return desktop.summaries([item])["summaries"][0]["status"]
        self.assertEqual(status(), "blocked")
        self.codex.write_text('{"type":"user","message":{"content":"wrong client"}}\n')
        self.assertEqual(status(), "blocked")
        self.codex.unlink()
        self.assertEqual(status(), "unreadable")

    def test_markdown_is_unchanged_in_both_directions(self):
        doc = "## Heading\n**bold** [docs](https://example.com)\n~~~swift\n    " + "xyz"*500 + "\n~~~"
        self.codex.write_text(json.dumps(dict(type="response_item", payload=dict(type="message", role="user", content=doc))))
        req = dict(self.args, path=str(self.codex))
        for client in ("codex", "claude"):
            preview = desktop.run(dict(req, action="preview"))
            req["token"] = preview["token"]
            plan = desktop.run(dict(req, action="plan"))
            saved = desktop.run(dict(req, action="apply", plannedID=plan["sid"], plannedAt=plan["plannedAt"],
                                     approvedPath=plan["destination"]))
            req.update(path=saved["saved"], source="claude" if client == "codex" else "codex",
                       root=req["target"], target=req["root"])
            read = desktop.run(dict(req, action="preview"))
            self.assertEqual([m["text"] for m in read["messages"]], [doc])
