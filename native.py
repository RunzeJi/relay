"""只生成新会话文件，不接触索引、认证、配置和数据库。"""
import l10n
from l10n import tr
import os
import re
import uuid
from datetime import datetime, timezone
from pathlib import Path


def new_id():
    return str(uuid.uuid4())


def home(client):
    var = {"codex": "CODEX_HOME", "claude": "CLAUDE_CONFIG_DIR"}[client]
    return Path(os.environ.get(var) or Path.home() / ("." + client)).expanduser()


def files(client, root):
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


WRITERS = {"claude": (claude_path, claude_rows), "codex": (codex_path, codex_rows)}


def plan(client, project, root, messages, *, sid=None, now=None):
    if not project.is_dir():
        raise ValueError(tr("目标工程目录必须已存在"))
    now = now or datetime.now(timezone.utc)
    sid = new_id() if sid is None else str(uuid.UUID(sid))
    path, rows = WRITERS[client]
    return sid, root / path(project, sid, now), rows(messages, project, sid, now)
