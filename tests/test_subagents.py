import json
from pathlib import Path
import sys
import tempfile
import unittest
from uuid import uuid4

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import desktop
import titles


class SubagentTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.dir = self.root / "sessions/2026/12/26"
        self.dir.mkdir(parents=True)
        self.main, self.child, self.other = (str(uuid4()) for _ in range(3))

    def write(self, filename, payload):
        path = self.dir / ("rollout-" + filename + ".jsonl")
        row = dict(type="response_item", payload=dict(role="user", type="message", content="inherited prompt"))
        path.write_text(json.dumps(dict(type="session_meta", payload=payload)) + "\n" + json.dumps(row))
        return path

    def test_exact_thread_id_and_canonical_copy(self):
        self.write(self.other, dict(id=self.main, source="cli"))
        original = self.write(self.main, dict(id=self.main, source="vscode"))
        spawn = dict(parent_thread_id=self.main, depth=1, agent_nickname="Atlas", agent_path="/root/atlas")
        path = self.write(self.child, dict(id=self.child, session_id=self.other,
                                           source=dict(subagent=dict(thread_spawn=spawn))))
        (self.root/"session_index.jsonl").write_text(json.dumps(dict(id=self.main, thread_name="parent title")))
        rows = desktop.index("codex", self.root)["entries"]
        self.assertEqual(len(rows), 2)
        by_id = {r["threadID"]: r for r in rows}
        self.assertEqual(by_id[self.main]["path"], str(original))
        child = by_id[self.child]
        self.assertEqual(child["title"], "Atlas")
        self.assertEqual(child["identity"]["exactID"], self.child)
        self.assertEqual(child["identity"]["parentID"], self.main)
        self.assertEqual(child["identity"]["agentRole"], "")
        self.assertEqual(child["identity"]["agentDepth"], 1)
        preview = desktop.run(dict(action="preview", skill=False, source="codex", path=str(path),
                                   detectSource=True, target=str(self.root/"destination")))
        self.assertEqual(preview["identity"], child["identity"])

    def test_unknown_is_not_inferred_from_titles_session_id_or_filename(self):
        self.write(self.main, dict(session_id=self.child, parent_thread_id=self.other, agent_role="worker"))
        item = desktop.index("codex", self.root)["entries"][0]
        self.assertEqual(item["identity"]["recordType"], "unknown")
        self.assertIsNone(item["identity"]["exactID"])
        self.assertNotIn("parentID", item["identity"])
        self.assertEqual(titles.thread_details(dict(source="future"))["recordType"], "unknown")
        self.assertEqual(titles.thread_details(dict(source={"subagent":{"other":"guardian"}}))["recordType"], "approval")

    def test_conflicting_and_invalid_parent_ids(self):
        meta = dict(id=self.child, session_id=self.main, parent_thread_id=self.other,
                    source=dict(subagent=dict(thread_spawn=dict(parent_thread_id=self.main, agent_role="explorer"))))
        self.assertIsNone(titles.thread_details(meta)["parentID"])
        del meta["parent_thread_id"]
        meta["source"]["subagent"]["thread_spawn"]["parent_thread_id"] = "not-an-id"
        info = titles.thread_details(meta)
        self.assertEqual(info["recordType"], "subagent")
        self.assertIsNone(info["parentID"])
        self.assertEqual(info["agentRole"], "explorer")
