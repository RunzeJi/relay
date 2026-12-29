"""OpenCode keeps every session in one SQLite database.

Reading opens it read-only. Writing never touches the tables: the user's own `opencode` imports
a file Relay prepares, so the client stays in charge of its format.
"""
import contextlib
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shlex
import signal
import sqlite3
import stat
import subprocess
import tempfile

import clients
import history
import storage
from l10n import tr

DATABASE = "opencode.db"
SESSION = re.compile(r"ses_[0-9A-Za-z]{8,64}")
NEW_SESSION = re.compile(r"ses_[0-9a-f]{12}[0-9A-Za-z]{14}")
DIGITS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
# These records describe the client's own state, never the conversation.
METADATA = ("idle", "agent-switched", "model-switched", "location-switched")


def home():
    base = os.environ.get("XDG_DATA_HOME", "")
    return (Path(base) if base.startswith("/") else Path.home() / ".local/share") / "opencode"


def split(path):
    """A session has no file of its own. Relay addresses it as <database>/<session id>."""
    path = Path(path)
    return (path.parent, path.name) if path.parent.suffix == ".db" and SESSION.fullmatch(path.name) else None


@contextlib.contextmanager
def database(path):
    path = storage.clean(path)
    storage.check_path(path)
    if not stat.S_ISREG(path.lstat().st_mode):
        raise ValueError(tr("OpenCode 数据库不是普通文件。"))
    # Without pending changes the file is complete by itself, and an immutable
    # connection takes no locks and creates no files beside it.
    try:
        pending = os.stat(str(path) + "-wal").st_size > 0
    except FileNotFoundError:
        pending = False
    db = None
    try:
        db = sqlite3.connect(path.as_uri() + ("?mode=ro" if pending else "?mode=ro&immutable=1"), uri=True, timeout=5)
        db.execute("PRAGMA query_only = ON")
        db.execute("PRAGMA trusted_schema = OFF")
        db.execute("BEGIN")
        tables = {row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        if {"session_v2", "session_message"} <= tables:
            yield db, 2, "session_part" in tables
        elif {"session", "message", "part"} <= tables:
            yield db, 1, True
        else:
            raise ValueError(tr("无法识别这个 OpenCode 数据库的版本。"))
    except sqlite3.Error:
        raise ValueError(tr("暂时无法读取 OpenCode 数据库，请稍后重新加载。")) from None
    finally:
        if db:
            db.close()


def tables(version):
    return ("session_v2", "session_message", "session_part") if version == 2 else ("session", "message", "part")


def stamps(db, version, parts, sid=None):
    """A cheap fingerprint of each session, enough to notice new or edited messages."""
    session, message, part = tables(version)
    where, args = (" WHERE session_id=?", (sid,)) if sid else ("", ())
    result = {}
    for table in (message, part) if parts else (message,):
        for uid, *numbers in db.execute(f"SELECT session_id,count(*),max(time_updated),max(rowid) FROM {table}{where} GROUP BY session_id", args):
            result.setdefault(uid, []).append([table, *numbers])
    reverted = "SELECT id,revert FROM " + session + (" WHERE id=?" if sid else "")
    return {uid: hashlib.sha256(repr((result.get(uid), revert)).encode()).hexdigest() for uid, revert in db.execute(reverted, args)}


def revision(path):
    file, sid = split(path)
    with database(file) as (db, version, parts):
        found = stamps(db, version, parts, sid)
    if sid not in found:
        raise FileNotFoundError(str(path))
    return found[sid]


def index(root):
    import titles
    file = storage.clean(root) / DATABASE
    if not file.exists() and not file.is_symlink():
        return []
    result = []
    with database(file) as (db, version, parts):
        marks = stamps(db, version, parts)
        for uid, parent, directory, name in db.execute(f"SELECT id,parent_id,directory,substr(title,1,4097) FROM {tables(version)[0]}"):
            if not SESSION.fullmatch(uid):
                continue
            name = titles.clean(name)
            if not name and version == 2:
                # Not named yet. Use the first request, as the other clients do.
                first = db.execute("SELECT data FROM session_message WHERE session_id=? AND type='user' ORDER BY seq LIMIT 1", (uid,)).fetchone()
                text = parsed(first[0]).get("text") if first else ""
                name = titles.clean(text[:titles.MAX_NAME] if isinstance(text, str) else "")[:90]
            row = dict(path=str(file / uid), date=0, client="opencode", threadID=uid, revision=marks[uid],
                       section=history.CONTROL.sub("", Path(directory or "").name) or tr("本地会话"),
                       title=name or uid,
                       identity=dict(exactID=uid, recordType="subagent" if parent else "main"))
            if parent:
                row["identity"]["parentID"] = parent
            result.append(row)
    return result


def parsed(text):
    try:
        return history.mapping(json.loads(text))
    except (TypeError, ValueError, RecursionError):
        return {}


def legacy(message, blocks):
    """OpenCode 1 stored typed parts. Give them the shape of a version 2 record."""
    time = history.mapping(message.get("time"))
    if message.get("role") == "assistant":
        return dict(type="assistant", time=time, finish=message.get("finish"), content=blocks)
    if message.get("role") != "user":
        return dict(type="system", time=time)
    text = [b["text"] for b in blocks if b.get("type") == "text" and isinstance(b.get("text"), str)
            and not b.get("synthetic") and not b.get("ignored")]
    compact = any(b.get("type") == "compaction" for b in blocks)
    return dict(type="compaction" if compact else "user" if text else "synthetic", time=time, text="\n".join(text),
                files=[b for b in blocks if b.get("type") == "file"])


def load(path):
    """One session as ordered records, with the folder it belongs to and a content digest."""
    file, sid = split(path)
    with database(file) as (db, version, parts):
        session, message, part = tables(version)
        info = db.execute(f"SELECT directory,revert FROM {session} WHERE id=?", (sid,)).fetchone()
        if not info:
            raise FileNotFoundError(str(path))
        size = count = 0
        for table in (message, part) if parts else (message,):
            n, total = db.execute(f"SELECT count(*),coalesce(sum(length(data)),0) FROM {table} WHERE session_id=?", (sid,)).fetchone()
            count, size = count + n, size + total
        if count > history.MAX_ROWS or size > history.MAX_SESSION:
            raise ValueError(tr("会话超过限制，最多 25 万行、每行 8 MiB、总计 128 MiB。"))
        blocks, digest = {}, hashlib.sha256(repr(info).encode())
        if parts:
            order = "ordinal" if version == 2 else "id"
            for owner, data in db.execute(f"SELECT message_id,data FROM {part} WHERE session_id=? ORDER BY message_id,{order}", (sid,)):
                digest.update(repr((owner, data)).encode("utf-8", "surrogatepass"))
                blocks.setdefault(owner, []).append(parsed(data))
        kind, order = ("type", "seq") if version == 2 else ("''", "time_created,id")
        rows = []
        for n, (uid, label, data) in enumerate(db.execute(
                f"SELECT id,{kind},data FROM {message} WHERE session_id=? ORDER BY {order}", (sid,)), 1):
            digest.update(repr((uid, label, data)).encode("utf-8", "surrogatepass"))
            row, own = parsed(data), blocks.get(uid, [])
            if version == 1:
                row = legacy(row, own)
            else:
                row["type"] = label if row else ""
                if own:
                    # While a reply is written, its blocks live in their own table.
                    inline = row.get("content")
                    row["content"] = own + (inline if isinstance(inline, list) else [])
            rows.append((n, dict(row, id=uid)))
    return rows, info[0], parsed(info[1]).get("messageID"), digest.hexdigest()


def iso(value):
    if type(value) not in (int, float) or not 0 < value < 1e14:
        return ""
    return datetime.fromtimestamp(value / 1000, timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def reader(rows, chat, reverted=None):
    undone = False
    for i, row in rows:
        kind = row.get("type")
        # Undo hides this message and everything after it until the user types again.
        undone = undone or bool(reverted) and row.get("id") == reverted
        when = iso(history.mapping(row.get("time")).get("created"))
        if undone and kind in history.ROLES:
            chat.note("branch", i)
        elif kind == "user":
            files = row.get("files")
            for _ in files if isinstance(files, list) else ():
                chat.note("media", i)
            m = chat.message(i, "user", row.get("text"), when) if row.get("text") or not files else None
            if m:
                chat.messages.append(m)
        elif kind == "assistant":
            text = []
            for block in row.get("content") if isinstance(row.get("content"), list) else ():
                block = history.mapping(block)
                name = block.get("type")
                if name == "text":
                    text.append(dict(type="text", text=block.get("text")))
                elif name == "reasoning":
                    chat.note("internal", i)
                elif name in ("tool", "subtask"):
                    chat.note("tool", i)
                elif name == "file":
                    chat.note("media", i)
                elif name in ("step-start", "step-finish", "snapshot", "patch", "agent", "retry", "compaction"):
                    chat.note("metadata", i)
                else:
                    chat.note("unknown", i)
            if text:
                m = chat.message(i, "assistant", text, when, "commentary" if row.get("finish") == "tool-calls" else "final_answer")
                if m:
                    chat.messages.append(m)
        elif kind in ("synthetic", "system", "skill"):
            chat.note("internal", i)
        elif kind == "shell":
            chat.note("tool", i)
        elif kind == "compaction":
            chat.note("compact", i)
        elif kind in METADATA:
            chat.note("metadata", i)
        else:
            chat.note("unknown" if kind else "invalid", i)


def read(path):
    chat = history.Chat("opencode")
    rows, directory, reverted, chat.digest = load(path)
    if isinstance(directory, str) and directory.startswith("/") and not history.CONTROL.search(directory):
        chat.cwd = directory
    reader(rows, chat, reverted)
    return chat


# MARK: Writing

def identifier(prefix, milliseconds, counter=0, descending=False):
    value = int(milliseconds) * 4096 + counter
    value = (~value if descending else value) & (1 << 48) - 1
    return prefix + format(value, "012x") + "".join(secrets.choice(DIGITS) for _ in range(14))


def new_id(now):
    return identifier("ses_", now.timestamp() * 1000, descending=True)


def document(messages, project, sid, now, source, title=""):
    limit = int(now.timestamp() * 1000)
    # IDs carry only the low bits of the time and wrap every two years, so old message
    # dates cannot order them. Number them up to the moment of the import instead.
    clock, rows = 0, []
    # The interface shows this label beside imported replies. It is not a real model,
    # so continuing the session uses the model the user has configured.
    model = dict(id=source, providerID="relay")
    for n, m in enumerate(messages):
        try:
            sent = datetime.fromisoformat(m.timestamp.replace("Z", "+00:00"))
            sent = int((sent if sent.tzinfo else sent.replace(tzinfo=timezone.utc)).timestamp() * 1000)
        except (ValueError, OverflowError, OSError):
            sent = clock or limit
        clock = max(clock, min(max(sent, 1), limit))
        row = dict(id=identifier("msg_", limit, n - len(messages)), type=m.role, time=dict(created=clock))
        if m.role == "user":
            row["text"] = m.text
        else:
            row["time"]["completed"] = clock
            row.update(agent="build", model=model, content=[dict(type="text", text=m.text)], finish="stop")
        rows.append(row)
    if not title:
        first = next((m.text for m in messages if m.role == "user"), messages[0].text if messages else "")
        title = " ".join((history.spoken(first) or first).split())
    usage = dict(input=0, output=0, reasoning=0, cache=dict(read=0, write=0))
    return dict(info=dict(id=sid, projectID="global", title=title[:90], cost=0, tokens=usage, location=dict(directory=str(project)),
                          time=dict(created=rows[0]["time"]["created"] if rows else limit, updated=limit)), messages=rows)


def binary(base, search=()):
    """The same strict check as client detection. An unrelated program is never started."""
    for folder in dict.fromkeys(clients.bins(Path(base), search)):
        path = folder / "opencode"
        if clients.executable(path) and clients.command_match("opencode", path, Path(base)):
            return path.resolve(strict=True)
    raise ValueError(tr("没有找到 OpenCode 命令行工具。请先安装 OpenCode 2，再导入会话。"))


def run(program, args, root, seconds):
    """Start OpenCode without the user's plugins, project settings, updates or network access."""
    root = storage.clean(root)
    with tempfile.TemporaryDirectory(prefix="relay-opencode-") as empty:
        env = dict(HOME=empty, PATH="/usr/bin:/bin", LANG="en_US.UTF-8", OPENCODE_DISABLE_PROJECT_CONFIG="1",
                   OPENCODE_DISABLE_AUTOUPDATE="1", OPENCODE_DISABLE_MODELS_FETCH="1",
                   HTTP_PROXY="http://127.0.0.1:1", HTTPS_PROXY="http://127.0.0.1:1", NO_PROXY="127.0.0.1,localhost", **location(root))
        process = subprocess.Popen([str(program), *args], cwd=empty, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, start_new_session=True)
        try:
            out, err = process.communicate(timeout=seconds)
        except BaseException as exc:
            # The command starts a private server. Stop the group so nothing is left running.
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.killpg(process.pid, signal.SIGKILL)
            process.communicate()
            if isinstance(exc, subprocess.TimeoutExpired):
                raise ValueError(tr("OpenCode 没有及时响应，请重新加载列表，确认是否已经导入。")) from None
            raise
    return process.returncode, out.decode("utf-8", "replace"), err.decode("utf-8", "replace")


def location(root):
    return dict(XDG_DATA_HOME=str(root.parent)) if root.name == "opencode" else dict(OPENCODE_DB=str(root / DATABASE))


def check(program, root):
    """Refuse anything that would make OpenCode upgrade its database on Relay's behalf."""
    code, out, _ = run(program, ["--version"], root, 20)
    version = re.search(r"(\d+)\.\d+\.\d+", out)
    if code or not version or int(version[1]) < 2:
        raise ValueError(tr("导入需要 OpenCode 2 或更新的版本，请先更新 OpenCode。"))
    file = storage.clean(root) / DATABASE
    storage.check_path(file)
    if file.exists():
        with database(file) as (_, found, _):
            if found != 2:
                raise ValueError(tr("OpenCode 的数据还是旧版格式。请先打开一次 OpenCode 完成升级，再导入。"))


def install(program, root, project, data):
    root, sid = storage.clean(root), data["info"]["id"]
    check(program, root)
    path = root / DATABASE / sid
    if (root / DATABASE).exists():
        with contextlib.suppress(FileNotFoundError):
            revision(path)
            raise ValueError(tr("目标已存在，未覆盖 ") + str(path))
    with tempfile.TemporaryDirectory(prefix="relay-import-") as folder:
        file = Path(folder) / "session.json"
        with storage.output(file.resolve()) as stream:
            json.dump(data, stream, ensure_ascii=False)
        code, out, err = run(program, ["session", "import", "--standalone", "--directory", str(project), str(file.resolve())], root, 80)
    # An existing ID also exits with zero, so trust only what can be read back.
    if code or "Imported session: " + sid not in out:
        reason = next((line for line in (err or out).splitlines() if line.strip()), "")
        raise ValueError(tr("OpenCode 未能导入这段会话。") + " " + history.CONTROL.sub("", reason)[:200])
    try:
        rows = load(path)[0]
    except (OSError, ValueError):
        rows = []
    saved = [(r["type"], r.get("text") if r["type"] == "user" else "".join(b.get("text", "") for b in r.get("content", []))) for _, r in rows]
    wanted = [(r["type"], r.get("text") if r["type"] == "user" else r["content"][0]["text"]) for r in data["messages"]]
    if saved != wanted:
        raise ValueError(tr("OpenCode 已创建会话，但内容核对不一致，请在 OpenCode 中检查 ") + sid)
    return path


def resume(root, sid, project):
    root = storage.clean(root)
    # The default folder needs no setting, so the command stays short.
    prefix = "" if root == Path.home() / ".local/share/opencode" else " ".join(k + "=" + shlex.quote(v) for k, v in location(root).items()) + " "
    return f"cd {shlex.quote(str(project))} && {prefix}opencode --session {sid}"
