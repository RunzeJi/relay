import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import desktop
import guardian
import history


class GuardianTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        self.path = self.home/"sessions/2026/12/01/rollout-guardian.jsonl"
        self.path.parent.mkdir(parents=True)
        self.meta = dict(type="session_meta", payload=dict(source={"subagent":{"other":"guardian"}}))
        self.args = dict(skill=False, source="codex", path=str(self.path), root=str(self.home),
                         target=str(self.home/"dst"), project=str(self.home))

    def write(self, *rows):
        self.path.write_text("\n".join(json.dumps(row) for row in rows) + "\n")

    @staticmethod
    def msg(role, value, **flags):
        return dict(type="response_item", payload=dict(type="message", role=role, content=value, **flags))

    def test_same_name_ordinary(self):
        self.write(dict(type="session_meta", payload=dict(source="cli")),
                   self.msg("user", "Guardian Review"), self.msg("assistant", '{"outcome":"allow"}'))
        entry = desktop.run(dict(self.args, action="index"))["entries"][0]
        self.assertEqual(entry["title"], "Guardian Review")
        self.assertNotIn("approval", entry)
        self.assertEqual(desktop.run(dict(self.args, action="preview"))["status"], "ready")

    def test_nested_and_mirrors(self):
        self.write(self.meta, self.msg("user", [
            dict(type="input_text", text='{"command":"CONTEXT_ONLY"}'),
            dict(type="input_text", text="Planned action JSON:"),
            dict(type="input_text", text=json.dumps(dict(arguments=json.dumps(dict(command=["echo", "two words"])),
                                                         description="summary")))]),
            self.msg("assistant", json.dumps(dict(result=json.dumps(dict(outcome="allow", risk_level="low", rationale="local"))))),
            dict(type="event_msg", payload=dict(type="task_complete", last_agent_message='{"outcome":"deny"}')),
            self.msg("user", dict(original_command="example", chars="PRIVATE_INPUT")),
            self.msg("assistant", dict(outcome="future")))
        preview = desktop.run(dict(self.args, action="preview"))
        self.assertNotIn("messages", preview)
        self.assertNotIn("CONTEXT_ONLY", str(preview))
        self.assertNotIn("PRIVATE_INPUT", str(preview))
        a, b = preview["approvals"]
        self.assertEqual(a, dict(command="echo 'two words'", detail="summary", timestamp="", outcome="allow", risk="low", rationale="local"))
        self.assertEqual(b, dict(command="example", outcome="unknown", timestamp=""))

    def test_privacy_and_missing_fields(self):
        self.write(self.meta, self.msg("developer", {"command":"PRIVATE"}),
                   self.msg("user", {"command":"PRIVATE"}, hidden=True),
                   self.msg("user", {"command":"echo --token PRIVATE"}),
                   self.msg("assistant", {"risk_level":"low","outcome":"allow","rationale":"PRIVATE"}, channel="analysis"),
                   dict(type="event_msg",payload=dict(type="turn_aborted")),
                   self.msg("user", dict(tool="shell", command="echo ok", description="<system>PRIVATE")),
                   self.msg("assistant", dict(outcome="deny", rationale="sk-proj-PRIVATE0123456789")))
        data = desktop.run(dict(self.args, action="preview"))
        self.assertNotIn("PRIVATE", str(data))
        self.assertNotIn("outcome", data["approvals"][0])
        self.assertNotIn("risk", data["approvals"][1])
        self.assertEqual(data["approvals"][1]["outcome"], "deny")

    def test_list_title(self):
        def title():
            return desktop.run(dict(self.args, action="index"))["entries"][0]["title"]
        self.write(self.meta, self.msg("user", dict(command="echo first")), self.msg("assistant", dict(outcome="allow")),
                   self.msg("user", dict(command="echo second", description="Check\n the index")))
        self.assertEqual(title(), "Check the index")
        # Credentials and hidden context never become a label.
        self.write(self.meta, self.msg("user", dict(command="echo safe")),
                   self.msg("user", dict(command="echo --token PRIVATE")),
                   self.msg("user", dict(command="PRIVATE"), hidden=True))
        self.assertEqual(title(), "echo safe")
        self.write(self.meta)
        self.assertEqual(title(), "")

    def test_guarded_everywhere(self):
        self.write(self.meta, self.msg("user", dict(command="echo example")))
        row = desktop.run(dict(self.args, action="index"))["entries"][0]
        self.assertTrue(row["approval"])
        with self.assertRaises(ValueError):
            history.read(self.path, "claude")
        for op in ["export", "handoff", "plan", "apply"]:
            with self.assertRaisesRegex(ValueError, "自动审批"):
                desktop.run(dict(self.args, action=op, token=desktop.fingerprint(self.path), output=str(self.home/"out")))
        self.assertFalse((self.home/"out").exists())
        self.assertFalse((self.home/"dst").exists())
