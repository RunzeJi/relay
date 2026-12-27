import itertools
import os
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import clients
import desktop
import storage


class HarnessTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.home = self.base / "home"
        self.home.mkdir()

    def create(self, folder, body="Example"):
        folder.mkdir(parents=True)
        (folder/"SKILL.md").write_text(f"---\nname: {folder.name}\ndescription: Example\n---\n# Heading\n{body}")

    def query(self, src, dst, home=None, **options):
        home = home or self.home
        return dict(action="index", libraryHome=str(home), skillProtocol=2, skill=True, demo=True, source=src,
                    targetClient=dst, root=str(clients.primary(src, home, {})),
                    target=str(clients.primary(dst, home, {})), **options)

    def copy(self, req, folder):
        args = dict(req, action="preview", path=str(folder))
        preview = desktop.dispatch(args)
        self.assertEqual(preview["status"], "ready")
        dest = Path(preview["destination"])
        self.assertFalse(dest.exists())
        out = desktop.dispatch(dict(args, action="apply", token=preview["token"], approvedPath=str(dest), acceptRisk=True))
        self.assertEqual(Path(out["saved"]), dest)
        self.assertEqual((dest/"SKILL.md").read_bytes(), (folder/"SKILL.md").read_bytes())
        self.assertEqual((dest/"assets/data.bin").read_bytes(), bytes(range(64)))
        return dest

    def test_all_30_directions(self):
        for a, b in itertools.permutations(clients.CLIENTS, 2):
            with self.subTest(src=a, dst=b):
                home = self.base/(a+"-"+b)
                req = self.query(a, b, home)
                source = Path(req["root"])/"sample"
                self.create(source)
                (source/"assets").mkdir()
                (source/"assets/data.bin").write_bytes(bytes(range(64)))
                reverse = self.query(b, a, home)
                row = desktop.dispatch(req)["entries"][0]
                if a == "claude" and b == "opencode":
                    self.assertEqual(row["status"], "shared")
                    self.assertFalse(Path(req["target"]).exists())
                    continue
                dest = self.copy(req, source)
                self.assertEqual(next(e["status"] for e in desktop.dispatch(req)["entries"] if e["path"] == str(source)), "exists")
                status = desktop.dispatch(dict(reverse, action="preview", path=str(dest)))["status"]
                self.assertIn(status, ["exists","shared"])

    def test_explicit_custom_roots_and_shared_alias(self):
        loc = self.home / ".agents/skills/sample"
        self.create(loc)
        for src, dst in itertools.permutations(["opencode","grok","pi","antigravity","codex"], 2):
            req = self.query(src, dst)
            result = desktop.dispatch(req)["entries"][0]
            self.assertEqual(result["status"], "shared")
            preview = desktop.dispatch(dict(req, action="preview", path=str(loc)))
            self.assertIn("Heading", preview["doc"])
            self.assertNotIn("token", preview)
            with self.assertRaises(ValueError):
                desktop.run(dict(req, action="apply", path=str(loc)))

    def test_scoped_roots_and_builtins(self):
        self.create(self.home/".cursor/skills-cursor/readonly")
        self.create(self.home/".cursor/skills/group/example")
        self.create(self.home/".cursor/skills/plugins/addon")
        self.create(self.home/".claude/skills/synced/account/private")
        req = self.query("grok","opencode")
        result = desktop.dispatch(req)
        self.assertEqual([e["status"] for e in result["entries"]], ["ready","managed"])
        with self.assertRaises(ValueError):
            storage.resources(self.home/".cursor/skills-cursor/readonly")
        self.assertEqual(desktop.dispatch(self.query("opencode","pi"))["entries"], [])
        self.create(self.home/".gemini/config/skills/one")
        self.create(self.home/".gemini/antigravity-cli/skills/two")
        self.create(self.home/".gemini/skills/three")
        self.assertEqual(len(desktop.dispatch(self.query("antigravity","pi"))["entries"]),3)
        self.assertEqual(clients.primary("pi",self.home,dict(PI_CODING_AGENT_DIR=str(self.base))), self.base/"skills")

    def test_detection_does_not_execute(self):
        directory = self.home/"bin"
        directory.mkdir()
        def fake(file):
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text("#!/bin/sh\nexit 123")
            file.chmod(0o700)
        fake(directory/"pi")
        fake(directory/"grok")
        fake(self.home/".opencode/bin/opencode")
        (self.home/".codex").mkdir()
        (self.home/".gemini").mkdir()
        app = self.home/"Applications/Grok Build.app/Contents"
        fake(app/"MacOS/Cursor")
        (app/"Info.plist").write_bytes(plistlib.dumps(dict(CFBundleName="Cursor",CFBundleExecutable="Cursor",
                                                              CFBundleIdentifier="com.todesktop.230313mzl4w4u92")))
        def states():
            with patch("subprocess.Popen",side_effect=AssertionError("unexpected subprocess")):
                return {r["id"]:r["state"] for r in clients.detect(self.home,[str(directory)],[self.home/"Applications"])}
        self.assertEqual(states(),dict(claude="missing",codex="data",grok="uncertain",opencode="installed",
                                      antigravity="missing",pi="uncertain"))
        fake(app/"Resources/app/bin/grok-build")
        (directory/"pi").unlink()
        real = self.home/"lib/node_modules/@earendil-works/pi-coding-agent/dist/cli.js"
        fake(real)
        (directory/"pi").symlink_to(real)
        self.assertEqual(states()["pi"], "installed")
        self.assertEqual(states()["grok"], "installed")

    def test_resources_safe_long_and_changed(self):
        req = self.query("codex","grok")
        folder = self.home/".codex/skills/test"
        self.create(folder, "a\n"*12000+"end of document")
        (folder/"readme.md").write_text("test\npassword=do_not_show")
        (folder/"binary.dat").write_bytes(b"\x00\x82")
        (folder/"long.txt").write_text("文"*200000)
        args = dict(req,action="preview",path=str(folder))
        preview = desktop.dispatch(args)
        self.assertIn("end of document",preview["doc"])
        def read(name):
            return desktop.dispatch(dict(args,action="resource",relative=name,token=preview["browseToken"]))
        self.assertNotIn("do_not_show",read("readme.md")["doc"])
        self.assertTrue(read("binary.dat")["binary"])
        self.assertTrue(read("long.txt")["truncated"])
        for rel in ("../SKILL.md","/etc/passwd","readme.md/../readme.md","not-present"):
            with self.assertRaises(ValueError):
                read(rel)
        (folder/"readme.md").write_text("changed")
        with self.assertRaises(ValueError):
            read("readme.md")
        (folder/"link").symlink_to(folder/"SKILL.md")
        with self.assertRaises(ValueError):
            read("link")

    def test_sessions_reject_skill_clients(self):
        for key in ["opencode","grok","antigravity","pi"]:
            with self.assertRaises(ValueError):
                desktop.run(dict(skill=False,action="index",source=key))
