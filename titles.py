"""Codex display names scoped exclusively to the selected local library."""
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import sqlite3
from uuid import UUID

import history
import storage
from l10n import tr

INDEX_BYTES = 8 * 1024 * 1024
MAX_NAME = 4096


def identifier(value):
    if not isinstance(value, str) or len(value) != 36:
        return None
    try:
        canonical = str(UUID(value))
        return canonical if canonical == value.lower() else None
    except ValueError:
        return None


def clean(value):
    if not isinstance(value, str) or len(value) > MAX_NAME or history.HIDDEN.search(value):
        return ""
    value = history.SECRET.sub(tr("[已遮盖]"), value)
    return " ".join(history.CONTROL.sub("", value).split())


def timestamp(value):
    try:
        if isinstance(value, str):
            dt = datetime.fromisoformat(value.replace("Z", "+00:00"))
            return (dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)).timestamp()
    except (ValueError, OverflowError, OSError):
        pass
    return None


def indexed(root):
    """The append-only index may contain earlier names for the same UUID."""
    names, dates = {}, {}
    path = root / "session_index.jsonl"
    if path.is_symlink() or not path.is_file():
        return names
    try:
        with storage.regular(path) as stream:
            size = stream.seek(0, 2)
            stream.seek(max(0, size - INDEX_BYTES))
            if size > INDEX_BYTES:
                stream.readline()
            for line in stream:
                if len(line) > 65536:
                    continue
                try:
                    row = history.mapping(json.loads(line))
                except (ValueError, RecursionError):
                    continue
                uid = identifier(row.get("id"))
                if not uid:
                    continue
                name = clean(row.get("thread_name"))
                date = timestamp(row.get("updated_at"))
                if name and (date is None or uid not in dates or date >= dates[uid]):
                    names[uid] = name
                    if date is not None:
                        dates[uid] = date
    except OSError:
        pass
    return names


def database(root, ids):
    """Immutable snapshots avoid SQLite locks, WAL changes and sidecar creation."""
    if not ids:
        return {}
    names = {}
    try:
        candidates = [(int(m[1]), p) for p in root.glob("state_*.sqlite")
                      if (m := re.fullmatch(r"state_([0-9]{1,6})\.sqlite", p.name))
                      and not p.is_symlink() and p.is_file()]
        if not candidates:
            return names
        path = max(candidates)[1]
        db = sqlite3.connect(path.as_uri() + "?mode=ro&immutable=1", uri=True, timeout=0)
        try:
            db.execute("PRAGMA query_only = ON")
            db.execute("PRAGMA trusted_schema = OFF")
            if not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='threads'").fetchone():
                return names
            columns = {row[1] for row in db.execute("PRAGMA table_info(threads)")}
            fields = [c for c in ("name", "title") if c in columns]
            if not fields or "id" not in columns:
                return names
            keys = sorted(ids)
            for offset in range(0, len(keys), 300):
                batch = keys[offset:offset + 300]
                sql = ("SELECT id," + ",".join("substr(" + f + ",1,4097)" for f in fields)
                       + " FROM threads WHERE id IN (" + ",".join("?" for _ in batch) + ")")
                for uid, *values in db.execute(sql, batch):
                    for value in values:
                        name = clean(value)
                        if name:
                            names[uid] = name
                            break
        finally:
            db.close()
    except (OSError, sqlite3.Error, ValueError):
        pass
    return names


def thread_details(payload):
    """Only explicit Codex thread IDs can form edges. Session IDs can be shared."""
    import guardian
    source = payload.get("source")
    agent = history.mapping(guardian.obj(source).get("subagent"))
    spawn = agent.get("thread_spawn")
    result = {"exactID": identifier(payload.get("id")), "recordType": "unknown"}
    if guardian.is_guardian(payload):
        result["recordType"] = "approval"
    elif isinstance(spawn, dict):
        parent = identifier(spawn.get("parent_thread_id"))
        outer = identifier(payload.get("parent_thread_id"))
        if outer and parent and outer != parent:
            parent = None
        result.update(recordType="subagent", parentID=parent,
                      agentRole=clean(spawn.get("agent_role")) or clean(payload.get("agent_role")),
                      agentName=clean(spawn.get("agent_nickname")) or clean(payload.get("agent_nickname")),
                      agentPath=clean(spawn.get("agent_path")) or clean(payload.get("agent_path")))
        depth = spawn.get("depth")
        if type(depth) is int and 0 < depth <= 1000000:
            result["agentDepth"] = depth
    elif source in ("cli", "vscode", "exec", "appServer", "app_server", "desktop"):
        result["recordType"] = "main"
    return result


def session_header(path, details=None):
    """A sub-thread's session_id may belong to its parent. Never inherit that title."""
    uid = identifier(path.stem[-36:]) if path.stem.startswith("rollout-") else None
    with storage.regular(path) as stream:
        raw = stream.readline(2097152)
        while raw and not raw.strip():
            raw = stream.readline(2097152)
    try:
        row = history.mapping(json.loads(raw))
    except (ValueError, RecursionError):
        return uid, "", None
    if row.get("type") != "session_meta":
        return uid, "", None
    payload = history.mapping(row.get("payload"))
    if "id" in payload:
        uid = identifier(payload["id"])
    cwd = payload.get("cwd")
    import guardian
    if details is not None:
        details.update(thread_details(payload))
    approval = None
    if guardian.is_guardian(payload):
        # Never use title fallback on a Guardian prompt. Read only a bounded tail for ordering.
        approval = timestamp(payload.get("timestamp") or row.get("timestamp")) or 0
        with storage.regular(path) as stream:
            stream.seek(max(0, stream.seek(0, 2) - 262144))
            for line in reversed(stream.read().splitlines()):
                try:
                    last = history.mapping(json.loads(line))
                except (ValueError, RecursionError):
                    continue
                p = history.mapping(last.get("payload"))
                if last.get("type") == "response_item" and p.get("type") == "message" and p.get("role") in history.ROLES:
                    approval = timestamp(last.get("timestamp")) or approval
                    break
    return uid, history.CONTROL.sub("", Path(cwd).name) if isinstance(cwd, str) else "", approval


def metadata(path):
    return session_header(path)[:2]
