from pathlib import Path
import json
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import desktop
import handoff
import history
import native
import storage


def visible(path):
    return [(m.role, m.text, m.timestamp) for m in history.read(path).messages]


class BridgeTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.project = self.root / "示例 Project_a.b"
        self.project.mkdir()
        self.data = self.root / "source.jsonl"

    def cli(self, *args, ok=True):
        p = subprocess.run([ROOT / "bridge", *args], text=True, capture_output=True,
                           env=dict(HOME=str(self.root), PATH="/bin:/usr/bin", LANG="en_US.UTF-8"))
        self.assertEqual(p.returncode, 0 if ok else 2, p.stderr)
        return p.stdout + p.stderr

    def rows(self, *rows):
        self.data.write_text("".join(json.dumps(r) + "\n" for r in rows))
        return history.read(self.data)

    def roundtrip(self, src, dst):
        path = ROOT / "examples" / (src + ".jsonl")
        expected = visible(path)
        self.assertEqual([r for r, _, _ in expected], ["user", "assistant"] * 2)
        for target in (dst, src):
            bundle = self.root / (target + ".jsonl")
            self.cli("export", path, "-o", bundle)
            self.assertNotIn("SYNTHETIC_", bundle.read_text())
            self.assertEqual(visible(bundle), expected)
            self.assertEqual(bundle.stat().st_mode & 0o777, 0o600)
            dest = self.root / target
            args = ["import", bundle, "--to", target, "--project", self.project, "--home", dest]
            self.cli(*args)
            self.assertFalse(dest.exists())
            out = self.cli(*args, "--apply")
            [path] = native.files(target, dest)
            self.assertEqual(visible(path), expected)
            self.assertNotIn("BRIDGE_Q1", out)
            self.assertIn("resume", out)
            self.assertIn(str(path), self.cli("list", "--from", target, "--home", dest))
            if target == "claude":
                parent = None
                for row in map(json.loads, path.read_text().splitlines()):
                    self.assertEqual(row["parentUuid"], parent)
                    parent = row["uuid"]

    def test_codex_claude_codex(self):
        self.roundtrip("codex", "claude")

    def test_claude_codex_claude(self):
        self.roundtrip("claude", "codex")

    def test_handoff_both(self):
        for src in ("codex", "claude"):
            out = self.root / (src + ".md")
            args = ["handoff", ROOT / "examples" / (src + ".jsonl"), "-o", out]
            self.cli(*args)
            doc = out.read_text()
            for s in ("BRIDGE_Q1", "BRIDGE_A2", "src/demo.py", "python3 -m unittest", "下一步", "决策", "可见记录", "工具", "L"):
                self.assertIn(s, doc)
            self.assertNotIn("SYNTHETIC_", doc)
            self.cli(*args, ok=False)
            self.assertEqual(out.read_text(), doc)

    def test_codex_safe_fields(self):
        def msg(role, text, **kw):
            return dict(type="response_item", payload=dict(type="message", role=role, content=text, **kw))
        def event(text):
            return dict(type="event_msg", payload=dict(type="user_message", message=text))
        chat = self.rows(msg("developer", "PRIVATE"), msg("user", "# AGENTS.md\nPRIVATE"),
                         msg("assistant", "PRIVATE", channel="analysis"),
                         msg("user", "<environment_context>PRIVATE"),
                         msg("user", "hello"), event("hello"), event("hello"),
                         msg("assistant", "api_key=PRIVATE"), event("only-event"),
                         dict(type="response_item", payload=dict(type="function_call_output", output="PRIVATE")))
        self.assertEqual([m.text for m in chat.messages], ["hello", "hello", "[已遮盖]", "only-event"])
        self.assertNotIn("PRIVATE", handoff.render(chat))

    def test_claude_media_branch_and_redaction(self):
        def user(uid, parent, content, **kw):
            return dict(type="user", uuid=uid, parentUuid=parent, message=dict(content=content), **kw)
        chat = self.rows(user("a", None, "hello"), user("b", "a", "PRIVATE"),
                         user("c", "a", [dict(type="image", data="PRIVATE"), dict(type="text", text="yes")]),
                         user("d", "c", "PRIVATE", isMeta=True), user("e", "d", "PRIVATE", toolUseResult={}),
                         user("f", "e", "PRIVATE", isSidechain=True),
                         user("g", "e", [dict(type="tool_result", content="PRIVATE")]),
                         user("h", "g", "Bearer PRIVATE"))
        self.assertEqual([m.text for m in chat.messages], ["hello", "yes", "[已遮盖]"])
        self.assertNotIn("PRIVATE", handoff.render(chat))
        self.assertEqual(chat.counts["media"], 1)
        self.assertEqual(chat.counts["tool"], 2)

    def test_broken_line_and_media_only(self):
        self.rows(dict(type="user", message=dict(content=[dict(type="image", data="PRIVATE")])))
        dest = self.root / "dest"
        args = ["import", self.data, "--to", "codex", "--project", self.project, "--home", dest, "--apply"]
        self.cli(*args, ok=False)
        self.assertFalse(dest.exists())
        with self.data.open("ab") as f:
            f.write(b'{"type":"user","message":{"content":"valid"}}\n{broken\n')
        self.cli(*args, ok=False)
        self.assertFalse(dest.exists())
        self.cli(*args, "--allow-partial")
        [file] = native.files("codex", dest)
        self.assertEqual(visible(file)[0][:2], ("user", "valid"))

    def test_skill_copy_roundtrip_conflict(self):
        src = self.root / ".codex/skills/notes"
        (src / "refs").mkdir(parents=True)
        (src / "SKILL.md").write_text("name: notes")
        (src / "refs/info.bin").write_bytes(bytes(range(256)))
        (src / "script").write_text("exit 1")
        (src / "script").chmod(0o755)
        args = ["skills", "--from", "codex", "--to", "claude", "--name", "notes"]
        dst = self.root / ".claude/skills/notes"
        self.cli(*args)
        self.assertFalse(dst.exists())
        self.cli(*args, "--apply", ok=False)
        self.cli(*args, "--apply", "--accept-risk")
        self.assertTrue(os.access(dst / "script", os.X_OK))
        (dst / "SKILL.md").write_text("existing")
        self.cli(*args, "--apply", ok=False)
        self.assertEqual((dst / "SKILL.md").read_text(), "existing")
        self.cli("skills", "--from", "claude", "--to", "codex", "--name", "notes",
                 "--target-dir", self.root / "back", "--apply", "--accept-risk")
        self.assertEqual((self.root / "back/notes/refs/info.bin").read_bytes(), bytes(range(256)))

    def test_skill_unsafe_sources(self):
        src = self.root / "notes"
        src.mkdir()
        (src / "SKILL.md").touch()
        (src / "link").symlink_to(self.root)
        with self.assertRaises(ValueError):
            storage.inventory(src, self.root / "target")
        (src / "link").unlink()
        for name in (".claude-plugin", "plugins", ".system", ".env", ".codex-plugin"):
            (src / name).mkdir()
            with self.assertRaises(ValueError):
                storage.inventory(src, self.root / "target")
            (src / name).rmdir()
        self.cli("skills", "--from", "claude", "--to", "codex", "--name", "../foo", "--apply", ok=False)

    def test_skill_exclusive_publish(self):
        a, b = self.root / "a", self.root / "b"
        a.mkdir()
        b.mkdir()
        with self.assertRaises(OSError):
            storage.publish_dir(a, b)
        self.assertTrue(a.exists() and b.exists())

    def test_desktop_changed_source(self):
        self.rows(dict(type="user", message=dict(content="before")))
        args = dict(source="claude", target=str(self.root / "target"), project=str(self.project),
                    skill=False, path=str(self.data), action="preview")
        reply = desktop.run(args)
        args.update(token=reply["token"], action="plan")
        desktop.run(args)
        self.assertFalse((self.root / "target").exists())
        self.rows(dict(type="user", message=dict(content="changed after preview")))
        args["action"] = "apply"
        with self.assertRaises(ValueError):
            desktop.run(args)
        self.assertFalse((self.root / "target").exists())

    def test_language_and_original_messages(self):
        for client in ("claude", "codex"):
            example = ROOT / "examples" / (client + ".jsonl")
            out = self.root / (client + ".md")
            summary = self.cli("--lang", "en", "handoff", example, "-o", out)
            self.assertIn("Tool calls or results", summary)
            doc = out.read_text()
            self.assertIn("## Visible transcript", doc)
            self.assertIn("## Decisions, constraints and rationale", doc)
            self.assertIn("BRIDGE_Q2 测试结果如何？", doc)
            self.assertNotIn("SYNTHETIC_", doc)
            self.assertIn("Destination already exists", self.cli("--lang", "en", "export", example, "-o", out, ok=False))
            self.assertIn("预览，未写入", self.cli("--lang", "zh-Hans", "import", example,
                "--to", "claude" if client == "codex" else "codex", "--project", self.project))

    def test_desktop_both_directions(self):
        for client in ("claude", "codex"):
            target = "claude" if client == "codex" else "codex"
            src = ROOT / "examples" / (client + ".jsonl")
            args = dict(source=client, path=str(src), project=str(self.project), skill=False,
                        target=str(self.root / target), language="en")
            try:
                reply = desktop.run(dict(args, action="preview"))
                self.assertTrue(reply["omitted"].get("tool"))
                args.update(token=reply["token"])
                plan = desktop.run(dict(args, action="plan"))
                self.assertFalse(Path(plan["destination"]).exists())
                with self.assertRaises(ValueError):
                    desktop.run(dict(args, action="apply"))
                saved = desktop.run(dict(args, action="apply", approvedPath=plan["destination"],
                                         plannedID=plan["sid"], plannedAt=plan["plannedAt"]))
                self.assertEqual(visible(src), visible(Path(saved["saved"])))
                self.assertIn(saved["sid"], saved["resume"])
                self.assertIn(target, saved["resume"])
            finally:
                desktop.l10n.lang = "zh-Hans"

    def test_swift_localization_catalog(self):
        import re
        catalog = json.loads((ROOT / "en.json").read_text())
        for path in (ROOT / "mac").glob("*.swift"):
            for key in re.findall(r'\bL\("([^"]*)"\)', path.read_text()):
                self.assertTrue(catalog.get(key), key)
