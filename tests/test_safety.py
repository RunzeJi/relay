"""Defensive regression checks using private temporary fixtures only."""
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import desktop
import history
import preview
import storage


class SafetyTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name).resolve()
        self.src = self.base / "skill"
        self.src.mkdir()
        (self.src / "SKILL.md").write_text("# Sample")
        self.dest = self.base / "out"
        self.skill = dict(skill=True, source="codex", targetClient="claude",
                          path=str(self.src), target=str(self.dest))
        self.chat = self.base / "input.jsonl"
        self.chat.write_text(json.dumps(dict(type="user", message=dict(content="message one"))) + "\n")
        self.req = dict(skill=False, source="claude", target=str(self.dest),
                        path=str(self.chat), project=str(self.base))

    def test_flagged_originals_require_explicit_consent(self):
        for name, data in {"a.py": b"print(1)", "b": b"\0\1", "c": b"password=synthetic",
                           "d": b" "*30, "e": b"plain"}.items():
            (self.src / name).write_bytes(data)
        (self.src / "e").chmod(0o700)
        with patch.object(preview, "LIMIT", 24):
            report = desktop.run(dict(self.skill, action="preview"))
            self.assertEqual(report["risks"], {"a.py": ["script"], "b": ["binary"],
                                              "c": ["masked"], "d": ["truncated"], "e": ["script"]})
            self.assertNotIn("synthetic", str(report))
            args = dict(self.skill, action="apply", approvedPath=report["destination"], token=report["token"])
            with self.assertRaises(ValueError):
                desktop.run(args)
            self.assertFalse(self.dest.exists())
            copied = Path(desktop.run(dict(args, acceptRisk=True))["saved"])
            self.assertEqual((copied / "c").read_bytes(), (self.src / "c").read_bytes())

    def test_changed_content_with_same_size_and_timestamp(self):
        original = self.chat.stat()
        with patch.object(desktop, "fingerprint", return_value="same"):
            report = desktop.run(dict(self.req, action="preview"))
            self.chat.write_text(self.chat.read_text().replace("one", "two"))
            os.utime(self.chat, ns=(original.st_atime_ns, original.st_mtime_ns))
            with self.assertRaises(desktop.Stale):
                desktop.run(dict(self.req, action="export", token=report["token"], output=str(self.dest)))
        self.assertFalse(self.dest.exists())

    def test_staged_digest_mismatch_leaves_no_copy(self):
        items = storage.resources(self.src)
        with self.assertRaises(ValueError):
            storage.copy_skill(self.src, self.dest, items, {Path("SKILL.md"): "different"})
        self.assertFalse(self.dest.exists())
        self.assertEqual(list(self.base.glob(".bridge-*")), [])

    def test_session_limits_are_errors_not_partial_imports(self):
        for name, val in [("MAX_SESSION", 20), ("MAX_LINE", 10), ("MAX_ROWS", 0)]:
            with self.subTest(name=name), patch.object(history, name, val), self.assertRaises(ValueError):
                desktop.run(dict(self.req, action="preview"))
        self.assertFalse(self.dest.exists())

    def test_skill_limits_and_signing_material(self):
        for name in ["MAX_SKILL_TOTAL", "MAX_SKILL_FILE"]:
            with patch.object(storage, name, 1), self.assertRaises(ValueError):
                storage.resources(self.src)
        for name in ["profile.p12", ".netrc", "id_ed25519", "secrets.plist"]:
            path = self.src/name
            path.write_text("fixture")
            with self.assertRaises(ValueError):
                storage.resources(self.src)
            path.unlink()

    def test_linked_session_and_ancestor_are_rejected(self):
        link = self.base / "linked"
        link.symlink_to(self.chat)
        alias = self.base / "alias"
        alias.symlink_to(self.base, target_is_directory=True)
        hard = self.base / "hard"
        for path in [link, alias / self.chat.name]:
            with self.assertRaises(ValueError):
                history.read(path)
        os.link(self.chat, hard)
        with self.assertRaises(ValueError):
            history.read(hard)
        with self.assertRaises(ValueError), storage.output(alias / "out"):
            self.fail("linked destination accepted")
        self.assertFalse(self.dest.exists())

    def test_output_aborts_on_parent_change_and_keeps_other_files(self):
        parent = self.base / "dir"
        parent.mkdir()
        moved = self.base / "moved"
        with self.assertRaises(ValueError):
            with storage.output(parent / "new") as stream:
                stream.write("synthetic")
                parent.rename(moved)
                parent.mkdir()
        self.assertEqual(list(parent.iterdir()), [])
        self.assertEqual(list(moved.iterdir()), [])

    def test_write_exception_is_cleaned_up(self):
        with self.assertRaises(InterruptedError):
            with storage.output(self.dest) as stream:
                stream.write("partial")
                raise InterruptedError()
        self.assertFalse(self.dest.exists())
        self.assertEqual(list(self.base.glob(".bridge-*")), [])
