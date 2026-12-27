import json
import re
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import desktop
import history


class AuditTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.base = Path(scratch.name).resolve()

    def write(self, *rows):
        path = self.base / "rollout-test.jsonl"
        path.write_text("\n".join(json.dumps(r) for r in rows) + "\n")
        return path

    def request(self, path, **kw):
        return dict(dict(source="codex", skill=False, path=str(path), target=str(self.base / "out"),
                         project=str(self.base)), **kw)

    def test_telemetry_is_not_reported_as_missing(self):
        text = dict(type="message", role="user", content=[dict(type="input_text", text="hello")])
        path = self.write(dict(type="session_meta", payload=dict(cwd="/demo/app")),
                          dict(type="world_state", payload=dict(full=True, state={})),
                          dict(type="token_usage_record", payload=dict(usage={})),
                          dict(type="response_item", payload=dict(type="configuration_update")),
                          dict(type="realtime_item", payload=dict(type="realtime_session_started")),
                          dict(type="response_item", payload=text))
        reply = desktop.run(self.request(path, action="preview"))
        self.assertFalse(reply["partial"])
        self.assertEqual(reply["cwd"], "/demo/app")
        # Spoken text that cannot be migrated must still require confirmation.
        path = self.write(dict(type="response_item", payload=text),
                          dict(type="realtime_item", payload=dict(type="transcript_segment", role="user", text="spoken")))
        reply = desktop.run(self.request(path, action="preview"))
        self.assertTrue(reply["partial"])
        self.assertEqual(reply["omitted"]["voice"], 1)
        rows = [dict(type="user", message=dict(role="user", content="hi")), dict(type="api-request-blob", message={}),
                dict(type="never-seen-before")]
        self.assertEqual(history.read(self.write(*rows)).counts["unknown"], 1)

    def test_voice_transcript_already_in_messages(self):
        def segment(role, text):
            return dict(type="realtime_item", payload=dict(type="transcript_segment", role=role, text=text))
        spoken = ("<realtime_delegation>\n  <input>Sort the list</input>\n  <transcript_delta>user: Hi. Sort the list\n"
                  "assistant: OK</transcript_delta>\n</realtime_delegation>")
        message = dict(type="response_item", payload=dict(type="message", role="user", content=spoken))
        rows = [segment("user", "Hi."), segment("user", "Sort the list"), segment("assistant", "OK"), message]
        path = self.write(*rows)
        chat = history.read(path)
        self.assertEqual((chat.counts["voice"], chat.counts["mirror"], chat.messages[0].text), (0, 3, spoken))
        self.assertFalse(desktop.partial_session(chat))
        self.assertEqual(desktop.title(path)[0], "Sort the list")
        # A second copy, another speaker or new words are not covered by that one line.
        for extra in (segment("assistant", "OK"), segment("assistant", "Hi."), segment("user", "Never handed over")):
            chat = history.read(self.write(*rows, extra))
            self.assertEqual(chat.counts["voice"], 1)
            self.assertTrue(desktop.partial_session(chat))

    def test_legacy_codex_rollout(self):
        path = self.write(dict(id="x", timestamp="2025-06-01T00:00:00Z", instructions=None), dict(record_type="state"),
                          dict(type="message", role="user", content=[dict(type="input_text", text="old question")]),
                          dict(type="reasoning", summary=[]),
                          dict(type="message", role="assistant", content=[dict(type="output_text", text="old answer")]))
        chat = history.read(path)
        self.assertEqual((chat.source, [m.text for m in chat.messages]), ("codex", ["old question", "old answer"]))
        self.assertFalse(chat.counts["unknown"])
        self.assertEqual(desktop.title(path)[0], "old question")

    def test_compacted_and_forked_claude_session_keeps_earlier_messages(self):
        def row(uid, parent, role, text):
            return dict(type=role, uuid=uid, parentUuid=parent, message=dict(role=role, content=text))
        rows = [row("a", None, "user", "q1"), row("b", "a", "assistant", "a1"), row("x", "a", "assistant", "abandoned"),
                row("c", "b", "user", "q2"),
                dict(type="system", subtype="compact_boundary", uuid="d", parentUuid=None, logicalParentUuid="c"),
                row("e", "d", "user", "q3")]
        chat = history.read(self.write(*rows))
        self.assertEqual([m.text for m in chat.messages], ["q1", "a1", "q2", "q3"])
        self.assertEqual((chat.counts["branch"], chat.counts["gap"]), (1, 0))
        rows[4]["logicalParentUuid"] = "not-in-file"
        self.assertEqual(history.read(self.write(*rows)).messages[-1].text, "q3")

    def test_growing_session_is_marked_stale(self):
        path = self.write(dict(type="response_item", payload=dict(type="message", role="user", content="hi")))
        token = desktop.run(self.request(path, action="preview"))["token"]
        with path.open("a") as f:
            f.write("\n")
        for action in ("plan", "apply", "export"):
            with self.assertRaises(desktop.Stale):
                desktop.run(self.request(path, action=action, token=token, output=str(self.base / "x")))

    def test_missing_session_has_readable_error(self):
        reply = desktop.dispatch(self.request(self.base / "gone.jsonl", action="preview"))
        self.assertIn("重新加载", reply["error"])
        self.assertNotIn("Errno", reply["error"])

    def test_every_literal_is_translated(self):
        en = json.loads((ROOT / "en.json").read_text())
        swift = "".join(p.read_text() for p in (ROOT / "mac").glob("*.swift"))
        python = "".join(p.read_text() for p in [*ROOT.glob("*.py"), ROOT / "bridge"])
        keys = set(re.findall(r'\bL\("([^"]*)"\)', swift)) | set(re.findall(r'\btr\("([^"]*)"\)', python))
        self.assertEqual({k for k in keys if k not in en}, set())
        self.assertFalse([k for k in en if "技能" in k])
