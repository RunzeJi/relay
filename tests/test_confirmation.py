import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import desktop


class ConfirmationTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.base = Path(scratch.name).resolve()
        self.project = self.base / "项目 with spaces"
        self.project.mkdir()

    def test_session_path_survives_confirmation(self):
        for source in ("claude", "codex"):
            req = dict(source=source, project=str(self.project), skill=False,
                       path=str(ROOT/"examples"/(source+".jsonl")),
                       target=str(self.base/"custom destination"/("long-name-" * 10)/source))
            token = desktop.run(dict(req, action="preview"))["token"]
            plan = desktop.run(dict(req, action="plan", token=token))
            dest = Path(plan["destination"])
            self.assertEqual(dest.suffix, ".jsonl")
            self.assertFalse(dest.parent.exists())
            args = dict(req, action="apply", token=token, plannedID=plan["sid"],
                        plannedAt=plan["plannedAt"], approvedPath=str(dest))
            with self.assertRaises(ValueError):
                desktop.run(dict(args, target=str(self.base/"elsewhere")))
            self.assertFalse(dest.parent.exists())
            with patch("native.new_id", side_effect=AssertionError("new ID during confirmation")):
                # Path preparation must reuse the reviewed ID. Rows generate their own message IDs later.
                with patch("desktop.storage.output", side_effect=FileExistsError):
                    with self.assertRaises(FileExistsError):
                        desktop.run(args)
            saved = desktop.run(args)
            self.assertEqual(saved["saved"], str(dest))
            self.assertEqual(saved["sid"], plan["sid"])
            before = dest.read_bytes()
            with self.assertRaises(ValueError):
                desktop.run(args)
            self.assertEqual(dest.read_bytes(), before)

    def test_custom_skill_directory(self):
        src = self.base/"custom library"/"sample"
        src.mkdir(parents=True)
        (src/"SKILL.md").write_text("# Example")
        dst = self.base/"custom output"
        req = dict(skill=True, source="opencode", targetClient="pi", path=str(src),
                   root=str(src.parent), target=str(dst))
        preview = desktop.run(dict(req, action="preview"))
        self.assertEqual(preview["destination"], str(dst/"sample"))
        self.assertFalse(dst.exists())
        args = dict(req, action="apply", token=preview["token"], approvedPath=preview["destination"])
        with self.assertRaises(ValueError):
            desktop.run(dict(args, target=str(self.base/"changed")))
        self.assertFalse(dst.exists())
        self.assertEqual(desktop.run(args)["saved"], preview["destination"])

    def test_project_must_be_explicit_and_still_exist(self):
        req = dict(source="codex", skill=False, path=str(ROOT/"examples/codex.jsonl"),
                   target=str(self.base/"target"))
        req["token"] = desktop.run(dict(req, action="preview"))["token"]
        for bad in ("", ".", str(self.base/"gone"), req["path"]):
            with self.assertRaisesRegex(ValueError, "目标工程"):
                desktop.run(dict(req, action="plan", project=bad))
        plan = desktop.run(dict(req, action="plan", project=str(self.project)))
        self.project.rmdir()
        with self.assertRaisesRegex(ValueError, "目标工程"):
            desktop.run(dict(req, action="apply", project=str(self.project), approvedPath=plan["destination"],
                             plannedID=plan["sid"], plannedAt=plan["plannedAt"]))
        self.assertFalse(Path(req["target"]).exists())

    def test_default_claude_resume_preserves_normal_settings_location(self):
        req = dict(source="codex", skill=False, path=str(ROOT/"examples/codex.jsonl"),
                   project=str(self.project), target=str(self.base/".claude"))
        req["token"] = desktop.run(dict(req, action="preview"))["token"]
        with patch.object(Path, "home", return_value=self.base):
            plan = desktop.run(dict(req, action="plan"))
            saved = desktop.run(dict(req, action="apply", approvedPath=plan["destination"],
                                     plannedID=plan["sid"], plannedAt=plan["plannedAt"]))
        self.assertIn("env -u CLAUDE_CONFIG_DIR claude --resume " + plan["sid"], saved["resume"])
