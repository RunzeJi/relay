"""Local, synthetic title sources only. No network or app state required."""
import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest
from unittest.mock import patch
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import desktop
import handoff
import history
import titles


class TitleTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.base = Path(workspace.name).resolve()
        self.root = self.base / "custom codex"
        self.uid = str(uuid.uuid4())

    def rollout(self, uid, *, home=None, filename_id=None, parent=None, text="Fallback", archive=False):
        folder = (home or self.root) / ("archived_sessions" if archive else "sessions/2026/01/02")
        folder.mkdir(parents=True, exist_ok=True)
        path = folder / ("rollout-2026-01-02T03-04-05-" + (filename_id or uid) + ".jsonl")
        rows = [dict(type="session_meta", payload=dict(id=uid, session_id=parent or uid, cwd="/demo/Fern")),
                dict(type="response_item", payload=dict(role="user", type="message", content=text))]
        path.write_text("".join(json.dumps(row) + "\n" for row in rows))
        return path

    def index_file(self, pairs):
        path = self.root / "session_index.jsonl"
        path.write_text("".join(json.dumps(dict(id=uid, thread_name=label, updated_at=date)) + "\n"
                                for uid, label, date in pairs) + "{truncated\n")
        return path

    def query(self):
        return {item["threadID"]: item for item in desktop.index("codex", self.root)["entries"]}

    def test_index_rename_and_metadata_id(self):
        wrong = str(uuid.uuid4())
        path = self.rollout(self.uid, filename_id=wrong, archive=True)
        self.index_file([(self.uid, "Old", "2025-06-01T12:00:00Z"),
                         (self.uid, "New", "2025-06-02T12:00:00Z"),
                         (self.uid, "Late stale row", "2025-06-01T12:00:00Z"),
                         (self.uid, "Final", "2025-06-02T12:00:00Z"),
                         (wrong, "Wrong thread", "")])
        with patch("desktop.title", side_effect=AssertionError("unnecessary fallback")), \
             patch("titles.sqlite3.connect", side_effect=AssertionError("unnecessary database")):
            item = self.query()[self.uid]
        self.assertEqual((item["title"], item["section"], item["path"]), ("Final", "Fern", str(path)))

    def test_independent_root_and_subthread_isolation(self):
        parent = str(uuid.uuid4())
        self.rollout(self.uid, parent=parent)
        self.index_file([(parent, "Parent only", "")])
        self.assertEqual(self.query()[self.uid]["title"], "Fallback")
        other = self.base / "other"
        self.rollout(parent, home=other, text="Local history")
        (other/"session_index.jsonl").symlink_to(self.root/"session_index.jsonl")
        self.assertEqual(desktop.index("codex", other)["entries"][0]["title"], "Local history")

    def test_read_only_state_and_precedence(self):
        keys = [str(uuid.uuid4()) for _ in range(4)]
        for uid in keys:
            self.rollout(uid)
        index = self.index_file([(keys[0], "Current", "")])
        db = self.root / "state_12.sqlite"
        with sqlite3.connect(db) as c:
            c.execute("CREATE TABLE threads(id TEXT PRIMARY KEY, title TEXT, name TEXT)")
            c.executemany("INSERT INTO threads VALUES (?, ?, ?)", [(keys[0], "Old", "Earlier"),
                (keys[1], "Auto generated", "Renamed"), (keys[2], "DB title", ""),
                (keys[3], " ", None)])
        c.close()
        before = {p.name: p.read_bytes() for p in (index, db)}
        result = self.query()
        self.assertEqual([result[k]["title"] for k in keys], ["Current","Renamed","DB title","Fallback"])
        self.assertEqual({p.name:p.read_bytes() for p in self.root.iterdir() if p.is_file()}, before)

    def test_legacy_db_and_invalid_metadata(self):
        source = self.rollout(self.uid)
        db = self.root / "state_5.sqlite"
        with sqlite3.connect(db) as c:
            c.execute("CREATE TABLE threads(id TEXT PRIMARY KEY, title TEXT)")
            c.execute("INSERT INTO threads VALUES (?,?)", (self.uid, "Legacy"))
        c.close()
        self.assertEqual(self.query()[self.uid]["title"], "Legacy")
        db.write_bytes(b"bad database")
        self.assertEqual(self.query()[self.uid]["title"], "Fallback")
        self.index_file([(self.uid, "Plan\npassword=PRIVATE", "")])
        self.assertNotIn("PRIVATE", self.query()[self.uid]["title"])
        self.assertEqual(history.read(source).messages[0].text, "Fallback")

    def test_long_text_stays_complete_everywhere(self):
        text = "完整原文\n" + ("English long line " * 3600) + "\n" + ("字" * 300) + "\nEND"
        path = self.rollout(self.uid, text=text)
        args = dict(source="codex", skill=False, path=str(path), project=str(self.base),
                    target=str(self.base / "claude"))
        preview = desktop.run(dict(args, action="preview"))
        self.assertEqual(preview["messages"][0]["text"], text)
        args.update(token=preview["token"])
        bundle = self.base/"export.jsonl"
        desktop.run(dict(args, action="export", output=str(bundle)))
        self.assertEqual(history.read(bundle).messages[0].text, text)
        doc = self.base/"handoff.md"
        desktop.run(dict(args, action="handoff", output=str(doc)))
        self.assertIn(handoff.quote(text), doc.read_text())
        plan = desktop.run(dict(args, action="plan"))
        saved = desktop.run(dict(args, action="apply", plannedID=plan["sid"],
                                 plannedAt=plan["plannedAt"], approvedPath=plan["destination"]))
        self.assertEqual(history.read(Path(saved["saved"])).messages[0].text, text)
