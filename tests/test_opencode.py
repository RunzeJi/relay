import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / "tests")]
import desktop
import fake_opencode
import history
import opencode

T = 1794458000000
SID = "ses_e31ed2cdeffeAAAAAAAAAAAAAA"


def user(n, text, **kw):
    return dict(id="msg_%026d" % n, type="user", text=text, time=dict(created=T + n * 1000), **kw)


def reply(n, *content, finish="stop"):
    return dict(id="msg_%026d" % n, type="assistant", content=list(content), finish=finish, time=dict(created=T + n * 1000))


def text(value):
    return dict(type="text", text=value)


class OpenCodeTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        self.root = self.home / ".local/share/opencode"
        self.project = self.home / "Aurora"
        self.project.mkdir()
        self.db = self.root / "opencode.db"

    def add(self, messages, sid=SID, title="Search ranking", **kw):
        info = dict(id=sid, title=title, location=dict(directory=str(self.project)), time=dict(created=T, updated=T))
        fake_opencode.add(self.db, info, messages, **kw)
        return self.db / sid

    def command(self, mode=""):
        path = self.home / ".opencode/bin/opencode"
        path.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(ROOT / "tests/fake_opencode.py", path)
        path.chmod(0o755)
        self.root.mkdir(parents=True, exist_ok=True)
        (self.root / "mode").write_text(mode)

    def call(self, action, source, target, path, **kw):
        roots = dict(codex=self.home / ".codex", claude=self.home / ".claude", opencode=self.root)
        req = dict(skill=False, action=action, source=source, targetClient=target, root=str(roots[source]),
                   target=str(roots[target]), roots={k: str(v) for k, v in roots.items()}, path=str(path),
                   libraryHome=str(self.home), project=str(self.project), search=[], **kw)
        try:
            return desktop.dispatch(req)
        except ValueError as exc:
            return dict(error=str(exc))

    def transfer(self, source, target, path, **kw):
        token = self.call("preview", source, target, path)["token"]
        plan = self.call("plan", source, target, path, token=token, **kw)
        if "error" in plan:
            return plan
        return self.call("apply", source, target, path, token=token, approvedPath=plan["destination"],
                         plannedID=plan["sid"], plannedAt=plan["plannedAt"], **kw)

    def shape(self, path):
        return [(m.role, m.text) for m in history.read(Path(path)).messages]

    def test_reads_only_conversation_text(self):
        path = self.add([
            dict(id="msg_a", type="system", text="SYSTEM", time=dict(created=T)),
            user(1, "Q1", files=[dict(mime="image/png", data="x")]),
            reply(2, dict(type="reasoning", text="HIDDEN"), text("Looking"), dict(type="tool", name="shell", state={}), finish="tool-calls"),
            reply(3, text("A1")), dict(id="msg_b", type="synthetic", text="SYNTHETIC", time=dict(created=T)),
            dict(id="msg_c", type="compaction", summary="SUMMARY", time=dict(created=T)),
            dict(id="msg_d", type="idle", time=dict(created=T)), dict(id="msg_e", type="surprise", time=dict(created=T))])
        chat = history.read(path)
        self.assertEqual([(m.role, m.text, m.phase) for m in chat.messages],
                         [("user", "Q1", ""), ("assistant", "Looking", "commentary"), ("assistant", "A1", "final_answer")])
        self.assertEqual(dict(chat.counts), dict(internal=3, media=1, tool=1, compact=1, metadata=1, unknown=1))
        self.assertEqual(chat.cwd, str(self.project))
        self.assertEqual(chat.messages[0].timestamp, "2026-11-12T04:33:21.000Z")
        self.assertTrue(self.call("preview", "opencode", "codex", path)["partial"])

    def test_streamed_blocks_come_from_their_own_table(self):
        path = self.add([user(1, "Q"), reply(2, text("inline"))])
        before = desktop.fingerprint(path)
        with sqlite3.connect(self.db) as db:
            for n, value in ((1, "second"), (0, "first")):
                db.execute("INSERT INTO session_part VALUES (?,?,?,?,?,?,?)", ("msg_%026d" % 2, SID, n, "text", T, T, json.dumps(text(value))))
        self.assertEqual(self.shape(path)[1], ("assistant", "first\nsecond\ninline"))
        self.assertNotEqual(before, desktop.fingerprint(path))

    def test_undone_messages_stay_behind(self):
        path = self.add([user(1, "Q1"), reply(2, text("A1")), user(3, "Q2"), reply(4, text("A2"))],
                        revert=dict(messageID="msg_%026d" % 3))
        chat = history.read(path)
        self.assertEqual([m.text for m in chat.messages], ["Q1", "A1"])
        self.assertEqual(chat.counts["branch"], 2)

    def test_secrets_and_instructions_are_filtered(self):
        path = self.add([user(1, "<system-reminder>x</system-reminder>"), user(2, "password=hunter2"), reply(3, text("ok"))])
        chat = history.read(path)
        self.assertNotIn("hunter2", chat.messages[0].text)
        self.assertEqual((len(chat.messages), chat.counts["internal"], chat.counts["redaction"]), (2, 1, 1))

    def test_reasoning_inside_a_reply_is_shown_but_not_moved(self):
        self.command()
        tagged = "<think>PLANNING password=hunter2</think>\n\nAnswer with `<think>` inside"
        path = self.add([user(1, "<think>mine</think> Q"), reply(2, text(tagged)), reply(3, text("<thinking>only</thinking>")),
                         reply(4, text("<think> starts a block")), reply(5, text("<Thinking>a</Thinking><think>b</think>Done"))])
        chat = history.read(path)
        self.assertEqual([m.text for m in chat.messages], ["<think>mine</think> Q", "Answer with `<think>` inside", "<think> starts a block", "Done"])
        self.assertEqual([m.thinking for m in chat.messages], ["", "PLANNING [已遮盖]", "", "a\n\nb"])
        self.assertEqual(chat.counts["internal"], 3)
        self.assertNotIn("thinking", json.dumps(list(history.export(chat))[1:]))
        saved = Path(self.transfer("opencode", "claude", path)["saved"]).read_text()
        self.assertNotIn("PLANNING", saved)
        self.assertIn("Answer with", saved)

    def test_reasoning_tags_in_other_clients(self):
        content = "<think>plan</think>Answer"
        for name, rows in (("codex", [dict(type="response_item", payload=dict(type="message", role="assistant", content=[dict(type="output_text", text=content)])),
                                      dict(type="event_msg", payload=dict(type="agent_message", message=content))]),
                           ("claude", [dict(type="assistant", message=dict(role="assistant", content=[dict(type="text", text=content)]))])):
            path = self.home / (name + ".jsonl")
            path.write_text("".join(json.dumps(r) + "\n" for r in rows))
            self.assertEqual([(m.text, m.thinking) for m in history.read(path, name).messages], [("Answer", "plan")])

    def test_version_one_database(self):
        self.root.mkdir(parents=True)
        with sqlite3.connect(self.db) as db:
            db.executescript("""CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT, title TEXT, revert TEXT);
              CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INT, time_updated INT, data TEXT);
              CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT, session_id TEXT, time_created INT, time_updated INT, data TEXT);""")
            db.execute("INSERT INTO session VALUES (?,NULL,?,'Old',NULL)", (SID, str(self.project)))
            for n, role, parts in ((1, "user", [text("Q"), dict(type="text", text="FILE BODY", synthetic=True), dict(type="file")]),
                                   (2, "assistant", [dict(type="step-start"), dict(type="reasoning", text="x"), text("A"), dict(type="tool")])):
                db.execute("INSERT INTO message VALUES (?,?,?,?,?)", ("msg_%d" % n, SID, T + n, T, json.dumps(dict(role=role, time=dict(created=T)))))
                for i, part in enumerate(parts):
                    db.execute("INSERT INTO part VALUES (?,?,?,?,?,?)", ("prt_%d%d" % (n, i), "msg_%d" % n, SID, T, T, json.dumps(part)))
        path = self.db / SID
        self.assertEqual(self.shape(path), [("user", "Q"), ("assistant", "A")])
        self.assertEqual(desktop.index("opencode", self.root)["entries"][0]["title"], "Old")
        # Importing here would make OpenCode upgrade the whole database, so it is refused first.
        self.command()
        source = ROOT / "examples/codex.jsonl"
        self.assertIn("打开一次 OpenCode", self.transfer("codex", "opencode", source)["error"])

    def test_library_lists_tasks_and_survives_damage(self):
        child = "ses_e31ed2cdeffeBBBBBBBBBBBBBB"
        self.add([user(1, "Q"), reply(2, text("A"))])
        self.add([user(5, "Unnamed request")], sid=child, title=None, parent=SID)
        reply_ = self.call("index", "codex", "claude", "", combined=True)
        rows = {r["threadID"]: r for r in reply_["entries"]}
        self.assertEqual((rows[SID]["title"], rows[SID]["section"], rows[SID]["identity"]["recordType"]), ("Search ranking", "Aurora", "main"))
        self.assertEqual((rows[child]["title"], rows[child]["identity"]["parentID"]), ("Unnamed request", SID))
        items = [dict(path=rows[SID]["path"], client="opencode")]
        summary = self.call("summaries", "codex", "claude", "", items=items)["summaries"][0]
        self.assertEqual((summary["status"], summary["revision"]), ("ready", rows[SID]["revision"]))
        self.db.write_bytes(b"not a database" * 100)
        broken = self.call("index", "codex", "claude", "", combined=True)
        self.assertEqual(broken["entries"], [])
        self.assertIn("OpenCode", broken["warning"])

    def test_reading_leaves_no_files_and_sees_pending_changes(self):
        path = self.add([user(1, "Q"), reply(2, text("A"))])
        history.read(path)
        self.assertEqual([p.name for p in self.root.iterdir()], ["opencode.db"])
        live = sqlite3.connect(self.db)
        self.addCleanup(live.close)
        live.execute("PRAGMA journal_mode = WAL")
        with live:
            live.execute("UPDATE session_message SET data=? WHERE seq=1", (json.dumps(dict(text="Changed", time=dict(created=T))),))
        self.assertEqual(self.shape(path)[0], ("user", "Changed"))

    def test_symlinked_database_is_refused(self):
        self.add([user(1, "Q")])
        other = self.home / "other"
        other.mkdir()
        (other / "opencode.db").symlink_to(self.db)
        with self.assertRaises(ValueError):
            history.read(other / "opencode.db" / SID)

    def test_every_direction_keeps_the_conversation(self):
        self.command()
        want = [("user", "Q1"), ("assistant", "A1"), ("user", "Q2"), ("assistant", "A2")]
        path = self.add([user(1, "Q1"), reply(2, text("A1")), user(3, "Q2"), reply(4, text("A2"))])
        for target in ("codex", "claude"):
            out = self.transfer("opencode", target, path)
            self.assertNotIn("error", out)
            self.assertEqual(self.shape(out["saved"]), want)
            back = self.transfer(target, "opencode", out["saved"], title="My title")
            self.assertNotIn("error", back)
            self.assertEqual(self.shape(back["saved"]), want)
            self.assertIn("opencode --session " + back["sid"], back["resume"])
            row = next(r for r in opencode.index(self.root) if r["threadID"] == back["sid"])
            self.assertEqual((row["title"], row["section"]), ("My title", "Aurora"))
        self.assertEqual(self.shape(path), want)

    def test_import_refuses_what_it_cannot_trust(self):
        source = ROOT / "examples/codex.jsonl"
        self.assertIn("没有找到 OpenCode", self.transfer("codex", "opencode", source)["error"])
        for mode, message in (("old", "OpenCode 2"), ("fail", "Bad Request"), ("damage", "核对不一致")):
            self.command(mode)
            self.assertIn(message, self.transfer("codex", "opencode", source, accept=True)["error"])
        self.command()
        path = self.add([user(1, "Q")])
        self.assertIn("不同客户端", self.call("plan", "opencode", "opencode", path, token=self.call("preview", "opencode", "codex", path)["token"])["error"])
        token = self.call("preview", "codex", "opencode", source)["token"]
        plan = self.call("plan", "codex", "opencode", source, token=token)
        approved = dict(token=token, accept=True, approvedPath=plan["destination"], plannedID=plan["sid"], plannedAt=plan["plannedAt"])
        self.assertIn("error", self.call("apply", "codex", "opencode", source, **dict(approved, plannedID="ses_../../x")))
        self.assertNotIn("error", self.call("apply", "codex", "opencode", source, **approved))
        # The same reviewed import can never run twice.
        self.assertIn("目标已存在", self.call("apply", "codex", "opencode", source, **approved)["error"])

    def test_identifiers_follow_message_order(self):
        messages = [history.Message(1, "user", "a", "2026-01-02T00:00:00Z"), history.Message(2, "assistant", "b", "2026-01-01T00:00:00Z"),
                    history.Message(3, "user", "c", "bad"), history.Message(4, "assistant", "d", "2999-01-01T00:00:00Z")]
        now = desktop.datetime.now(desktop.timezone.utc)
        data = opencode.document(messages, self.project, opencode.new_id(now), now, "codex")
        ids = [m["id"][:16] for m in data["messages"]]
        self.assertEqual(ids, sorted(set(ids)))
        self.assertLessEqual(data["messages"][-1]["time"]["created"], now.timestamp() * 1000)
        self.assertTrue(opencode.NEW_SESSION.fullmatch(data["info"]["id"]))

    def test_command_line(self):
        self.command()
        path = self.add([user(1, "Q1"), reply(2, text("A1"))])
        env = dict(HOME=str(self.home), PATH="/usr/bin:/bin", LANG="en_US.UTF-8")

        def cli(*args):
            return subprocess.run([str(ROOT / "bridge"), "--lang", "en", *map(str, args)], env=env, text=True, capture_output=True)
        self.assertIn(str(path), cli("list", "--from", "opencode").stdout)
        out = cli("handoff", path, "-o", self.home / "h.md")
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertIn("message positions", (self.home / "h.md").read_text())
        out = cli("import", ROOT / "examples/claude.jsonl", "--to", "opencode", "--project", self.project, "--allow-partial", "--apply")
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(len(opencode.index(self.root)), 2)


if __name__ == "__main__":
    unittest.main()
