"""生成新会话。Codex 和 Claude Code 只写新文件，OpenCode 由它自己的命令导入。"""
import l10n
from l10n import tr
import json
import os
import re
import shlex
import uuid
from datetime import datetime, timezone
from pathlib import Path

import opencode
import storage


def new_id():
    return str(uuid.uuid4())


def home(client):
    if client == "opencode":
        return opencode.home()
    var = {"codex": "CODEX_HOME", "claude": "CLAUDE_CONFIG_DIR"}[client]
    return Path(os.environ.get(var) or Path.home() / ("." + client)).expanduser()


def files(client, root):
    if client == "opencode":
        yield from (Path(row["path"]) for row in opencode.index(root))
        return
    patterns = {"codex": ("sessions/*/*/*/rollout-*.jsonl", "archived_sessions/rollout-*.jsonl"),
                "claude": ("projects/*/*.jsonl",)}
    for pattern in patterns[client]:
        for file in root.glob(pattern):
            if file.is_file() and not file.is_symlink():
                yield file


def codex_path(project, sid, now):
    return Path("sessions") / now.strftime("%Y/%m/%d") / f"rollout-{now:%Y-%m-%dT%H-%M-%S}-{sid}.jsonl"


def claude_path(project, sid, now):
    slug = re.sub(r"[^a-zA-Z0-9]", "-", str(project))
    if len(slug) > 200 or any(ord(x) > 0xffff for x in str(project)):
        raise ValueError(tr("Claude 项目目录过长或含非 BMP 字符，请选择较短的项目路径，或导出历史记录为 Markdown"))
    return Path("projects") / slug / (sid + ".jsonl")


def utc(dt):
    return dt.isoformat(timespec="milliseconds").replace("+00:00", "Z")


def claude_rows(messages, project, sid, now):
    parent = None
    for m in messages:
        node = new_id()
        msg = dict(role=m.role, content=m.text)
        if m.role == "assistant":
            msg.update(type="message", id="msg_" + new_id().replace("-", ""),
                       content=[dict(type="text", text=m.text)], stop_reason="end_turn",
                       stop_sequence=None, usage=dict(input_tokens=0, output_tokens=0))
        yield dict(parentUuid=parent, uuid=node, isSidechain=False, userType="external",
                   cwd=str(project), sessionId=sid, version="2.1.358", type=m.role,
                   message=msg, timestamp=m.timestamp or utc(now))
        parent = node


def codex_rows(messages, project, sid, now):
    ts = utc(now)
    yield dict(timestamp=ts, type="session_meta",
               payload=dict(id=sid, timestamp=ts, cwd=str(project), originator="codex_cli_rs",
                            cli_version="0.179.0", source="cli", model_provider="openai"))

    def event(kind, **kw):
        return dict(timestamp=ts, type="event_msg", payload=dict(type=kind, **kw))

    turn = None
    last = None
    for pos, m in enumerate(messages):
        user = m.role == "user"
        if user and turn:
            yield event("task_complete", turn_id=turn, last_agent_message=last)
            turn = None
        ts = m.timestamp or utc(now)
        if turn is None:
            turn, last = new_id(), None
            yield event("task_started", turn_id=turn)
        payload = dict(type="message", role=m.role,
                       content=[dict(type="input_text" if user else "output_text", text=m.text)])
        if not user:
            more = pos + 1 < len(messages) and messages[pos + 1].role == "assistant"
            payload["phase"] = m.phase or ("commentary" if more else "final_answer")
        yield dict(timestamp=ts, type="response_item", payload=payload)
        if user:
            yield event("user_message", message=m.text, images=[], local_images=[], text_elements=[])
        else:
            last = m.text
            yield event("agent_message", message=last, phase=payload["phase"])
    if turn:
        yield event("task_complete", turn_id=turn, last_agent_message=last)


WRITERS = {"claude": (claude_path, claude_rows), "codex": (codex_path, codex_rows), "opencode": None}


def plan(client, project, root, messages, *, sid=None, now=None, source="", title=""):
    if not project.is_dir():
        raise ValueError(tr("目标工程目录必须已存在"))
    now = now or datetime.now(timezone.utc)
    if client == "opencode":
        sid = opencode.new_id(now) if sid is None else sid
        if not opencode.NEW_SESSION.fullmatch(sid):
            raise ValueError(tr("目标路径已变化，请重新确认。"))
        return sid, root / opencode.DATABASE / sid, [opencode.document(messages, project, sid, now, source, title)]
    sid = new_id() if sid is None else str(uuid.UUID(sid))
    path, rows = WRITERS[client]
    return sid, root / path(project, sid, now), rows(messages, project, sid, now)


def ready(client, root, path, program=None):
    """Everything that can be refused before the user confirms."""
    if client == "opencode":
        opencode.check(program(), root)
    else:
        storage.fresh(path)


def write(client, root, path, rows, project, program=None):
    if client == "opencode":
        opencode.install(program(), root, project, rows[0])
        return
    with storage.output(path) as f:
        for row in rows:
            print(json.dumps(row, ensure_ascii=False), file=f)


def resume(client, root, sid, project):
    if client == "opencode":
        return opencode.resume(root, sid, project)
    var = "CLAUDE_CONFIG_DIR" if client == "claude" else "CODEX_HOME"
    args = ["claude", "--resume", sid] if client == "claude" else ["codex", "resume", sid]
    # Explicit CLAUDE_CONFIG_DIR also relocates ~/.claude.json, even for ~/.claude.
    config = "env -u CLAUDE_CONFIG_DIR" if client == "claude" and root == Path.home() / ".claude" else f"{var}={shlex.quote(str(root))}"
    return f"cd {shlex.quote(str(project))} && {config} {shlex.join(args)}"
