#!/usr/bin/python3
"""Stands in for the `opencode` command in tests. It writes the same tables as version 2."""
import json
import os
from pathlib import Path
import sqlite3
import sys

SCHEMA = """
CREATE TABLE IF NOT EXISTS session_v2 (id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT NOT NULL, title TEXT, revert TEXT,
  time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS session_message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL, type TEXT NOT NULL, seq INTEGER NOT NULL,
  time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL, data TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS session_part (message_id TEXT NOT NULL, session_id TEXT NOT NULL, ordinal INTEGER NOT NULL, type TEXT NOT NULL,
  time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY (message_id, ordinal));
"""


def add(path, info, messages, parent=None, revert=None):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(path)
    db.executescript(SCHEMA)
    with db:
        if db.execute("SELECT 1 FROM session_v2 WHERE id=?", (info["id"],)).fetchone():
            return False
        time = info["time"]
        db.execute("INSERT INTO session_v2 VALUES (?,?,?,?,?,?,?)", (info["id"], parent, info["location"]["directory"], info.get("title"),
                                                                      json.dumps(revert) if revert else None, time["created"], time["updated"]))
        for n, m in enumerate(messages, 1):
            data = {k: v for k, v in m.items() if k not in ("id", "type")}
            db.execute("INSERT INTO session_message VALUES (?,?,?,?,?,?,?)", (m["id"], info["id"], m["type"], n, m["time"]["created"],
                                                                              m["time"]["created"], json.dumps(data)))
    db.close()
    return True


def seed(path, project):
    """Sample library for the window test: a session, one task inside it and an attachment."""
    start = 1796000000000
    for n, (uid, title, parent, talk) in enumerate((
            ("ses_e31ed2cdeffeAAAAAAAAAAAAAA", "给搜索加上模糊匹配", None, ["标题拼错一两个字也要能搜到。", "已加入编辑距离匹配，最多容许两处差异。", "长标题会不会变慢？", "不会。先用首字母筛选，再计算距离。"]),
            ("ses_e31ed2cdeffeBBBBBBBBBBBBBB", "检查匹配速度", "ses_e31ed2cdeffeAAAAAAAAAAAAAA", ["用一万条标题测试。", "平均 3 毫秒。"]))):
        messages = []
        for i, text in enumerate(talk):
            row = dict(id="msg_%d%025d" % (n, i), type="assistant" if i % 2 else "user", time=dict(created=start + (n * 10 + i) * 60000))
            row.update(dict(content=[dict(type="text", text=text)], finish="stop") if i % 2 else dict(text=text))
            messages.append(row)
        messages.append(dict(id="msg_%d%025d" % (n, 99), type="idle", time=dict(created=start)))
        add(path, dict(id=uid, title=title, location=dict(directory=project), time=dict(created=start, updated=start)), messages, parent)


def main(args):
    if args[0] == "seed":
        return seed(args[1], args[2])
    root = Path(os.environ["XDG_DATA_HOME"]) / "opencode"
    mode = root / "mode"
    mode = mode.read_text() if mode.exists() else ""
    if args == ["--version"]:
        print("1.14.19" if mode == "old" else "opencode v2.2.7")
        return
    if mode == "fail":
        sys.exit("Error: Failed to import session: Bad Request")
    data = json.loads(Path(args[-1]).read_text())
    data["info"]["location"]["directory"] = args[args.index("--directory") + 1]
    if mode == "damage":
        data["messages"].pop()
    print("Imported session: " + data["info"]["id"] if add(root / "opencode.db", data["info"], data["messages"]) else "Session already exists")


if __name__ == "__main__":
    main(sys.argv[1:])
