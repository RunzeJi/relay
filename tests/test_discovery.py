import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import desktop
import discovery
import storage


class DiscoveryTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        self.cx = self.home / ".codex/skills"
        self.cc = self.home / ".claude/skills"
        self.ag = self.home / ".agents/skills"
        self.project = self.home / "repo/sub"
        self.project.mkdir(parents=True)
        (self.project.parent / ".git").mkdir()
        self.req = dict(source="codex", root=str(self.cx), target=str(self.cc), skill=True,
                        libraryHome=str(self.home), project=str(self.project))

    def create(self, parent, folder, name=None):
        src = parent / folder
        src.mkdir(parents=True, exist_ok=True)
        (src / "SKILL.md").write_text("---\nname: " + (name or src.name) + "\n---\nDO_NOT_RETURN")
        return src

    def scan(self, reverse=False):
        req = dict(self.req, action="index")
        if reverse:
            req.update(source="claude", root=self.req["target"], target=self.req["root"])
        result = desktop.run(req)
        self.assertNotIn("DO_NOT_RETURN", json.dumps(result))
        return result

    def test_both_roots_custom_and_project(self):
        self.create(self.cx, "cx")
        self.create(self.ag, "ag")
        self.create(self.home / "extra", "other")
        self.create(self.cc, "cl")
        self.create(self.project / ".agents/skills", "sub")
        self.create(self.project.parent / ".agents/skills", "repo")
        self.create(self.project.parent / ".claude/skills", "other")
        self.create(self.project / "not-selected/.agents/skills", "ignored")
        self.create(self.home / "unrelated", "ignored")
        self.req.update(root=str(self.home / "custom"), additional={"codex": [str(self.home/"extra"), str(self.cx)]})
        items = self.scan()["entries"]
        self.assertEqual({x["title"]: x["status"] for x in items},
                         dict(cx="ready", ag="ready", sub="ready", repo="ready", other="exists"))
        self.assertEqual(len(items), 5)
        self.assertEqual(len(self.scan(True)["entries"]), 2)
        self.assertFalse((self.home / "custom").exists())
        self.req.update(project="")
        self.assertEqual(len(self.scan()["entries"]), 3)

    def test_selected_base_replaces_personal_skills_but_keeps_shared_projects(self):
        self.create(self.cx, "old")
        self.create(self.ag, "shared")
        self.create(self.project / ".codex/skills", "project")
        self.create(self.cc, "old-target")
        custom = self.home / "Codex Home/skills"
        self.create(custom, "new")
        self.req.update(root=str(custom), target=str(self.home / "Claude Home/skills"),
                        customBases=["codex", "claude"])
        self.assertEqual({x["title"] for x in self.scan()["entries"]}, {"shared", "project", "new"})
        self.assertEqual(self.scan(True)["entries"], [])
        self.req.update(root=str(self.cx), target=str(self.cc), customBases=[])
        self.assertEqual({x["title"] for x in self.scan()["entries"]}, {"shared", "project", "old"})

    def test_synced_only(self):
        bucket = self.cc / "synced/private-account"
        self.create(bucket, "alpha")
        self.create(bucket, "beta")
        self.create(bucket, "gamma")
        self.create(bucket, "plugins/bad")
        self.create(bucket, "plugin-skill/.claude-plugin")
        self.create(bucket, "plugin-skill")
        (bucket / "manifest.json").write_text(json.dumps(dict(skills=[
            dict(name="alpha", source="anthropic", description="DO_NOT_RETURN"),
            dict(name="beta", source="anthropic-example")])))
        result = self.scan(True)
        self.assertNotIn("private-account", json.dumps(result))
        self.assertEqual([e["origin"] for e in result["entries"]], ["anthropic", "anthropic-example", "managed"])
        self.assertTrue(all(e["status"] == "managed" for e in result["entries"]))
        self.create(self.cx, "alpha")
        self.assertEqual(self.scan()["entries"][0]["status"], "exists")
        with self.assertRaises(ValueError):
            storage.inventory(bucket / "alpha", self.cx / "copy")
        with self.assertRaises(ValueError):
            storage.inventory(self.cx / "alpha", bucket / "copy")

    def test_duplicate_names_and_alias(self):
        self.create(self.cx, "first", "same")
        self.create(self.ag, "second", "same")
        self.create(self.cc, "third", "SaMe")
        entries = self.scan()["entries"]
        self.assertEqual(len(entries), 2)
        self.assertTrue(all(e["duplicate"] and e["status"] == "exists" for e in entries))

    def test_skip_links_plugins_and_inaccessible(self):
        src = self.create(self.cx, "good")
        self.create(self.cx, ".system/test")
        self.create(self.cx, "plugin/.claude-plugin")
        self.create(self.cx, "plugin")
        (self.cx / "link").symlink_to(src)
        (self.cx / "broken").symlink_to(self.home / "missing")
        (self.create(self.cx, "unsafe") / "link").symlink_to(src)
        self.assertEqual([(x["title"], x["status"]) for x in self.scan()["entries"]],
                         [("good", "ready"), ("unsafe", "blocked")])
        self.cc.mkdir(parents=True)
        scan = discovery.children
        def deny(path):
            if path == self.cc:
                raise PermissionError()
            yield from scan(path)
        with patch("discovery.children", deny):
            result = self.scan()
            self.assertEqual(next(l["status"] for l in result["locations"] if l["path"] == str(self.cc)), "unavailable")
            self.assertTrue(all(x["status"] == "blocked" for x in result["entries"]))

    def test_refresh_copy_and_late_conflict(self):
        src = self.create(self.ag, "example")
        args = dict(self.req, path=str(src), action="preview")
        preview = desktop.run(args)
        self.assertFalse(self.cc.exists())
        args.update(action="apply", token=preview["token"], approvedPath=preview["destination"])
        collision = self.create(self.project / ".claude/skills", "example")
        with self.assertRaises(ValueError):
            desktop.run(args)
        self.assertFalse(self.cc.exists())
        collision.rename(collision.with_name("different"))
        (collision.with_name("different") / "SKILL.md").write_text("new")
        desktop.run(args)
        self.assertEqual(self.scan()["entries"][0]["status"], "exists")
        self.assertEqual({x["title"]: x["status"] for x in self.scan(True)["entries"]},
                         {"different": "ready", "example": "exists"})
        self.assertEqual((self.cc / "example/SKILL.md").read_bytes(), (src / "SKILL.md").read_bytes())
        with self.assertRaises(ValueError):
            desktop.run(args)

    def test_virtual_entries_never_access_disk(self):
        # A pre-1.1 window may still hold the obsolete URL in its selection.
        for path in ("managed://built-in-browser", "managed:/built-in-browser",
                     "/app/Resources/managed:/built-in-browser", "", "relative/path"):
            req = dict(self.req, action="preview", skillProtocol=2, language="en", path=path)
            with patch("storage.clean", side_effect=AssertionError("virtual path normalized")):
                result = desktop.dispatch(req)
                self.assertEqual(result["status"], "managed")
                self.assertNotIn("Errno", str(result))
                with self.assertRaises(ValueError):
                    desktop.dispatch(dict(req, action="apply"))
        desktop.l10n.lang = "zh-Hans"

    def test_legacy_ui_never_gets_managed_entries(self):
        self.create(self.cc / "synced/demo", "built-in-browser")
        args = dict(self.req, source="claude", root=str(self.cc), target=str(self.cx), action="index")
        with patch("discovery.index", side_effect=AssertionError("old frontend")):
            for version in (None, 1, 99):
                reply = desktop.dispatch(dict(args, skillProtocol=version))
                self.assertNotIn("entries", reply)
                self.assertIn("已更新", reply["error"])
        row = desktop.dispatch(dict(args, skillProtocol=2))["entries"][0]
        self.assertEqual((row["title"], row["path"], row["status"]), ("built-in-browser", "", "managed"))

    def test_missing_file_and_conflict_are_distinct(self):
        item = self.create(self.cx, "unit")
        req = dict(self.req, skillProtocol=2, action="preview", path=str(item), language="en")
        try:
            self.assertEqual(desktop.dispatch(req)["status"], "ready")
            self.create(self.cc, "unit")
            existing = desktop.dispatch(req)
            self.assertEqual(existing["status"], "exists")
            self.assertNotIn("token", existing)
            (item / "SKILL.md").unlink()
            missing = desktop.dispatch(req)
            self.assertEqual(missing["status"], "blocked")
            self.assertNotIn("Errno", missing["block"])
            self.assertNotIn("Resources", missing["block"])
        finally:
            desktop.l10n.lang = "zh-Hans"
