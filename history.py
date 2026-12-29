"""本地可见消息的模型与读取器。只从允许的字段提取文本。"""
import l10n
from l10n import tr
import json
import hashlib
import os
import storage
import re
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from datetime import datetime
from itertools import chain

MAX_SESSION = 128 * 1024 * 1024
MAX_LINE = 8 * 1024 * 1024
MAX_ROWS = 250000

FORMAT = "session-bridge/1"
LABELS = {
    "internal": "内部上下文、系统消息或隐藏推理",
    "tool": "工具调用或结果（不转为对话）",
    "media": "图片、文件或其他非文本块",
    "unknown": "未知结构",
    "voice": "未进入对话的语音转写",
    "invalid": "损坏或不完整的行",
    "redaction": "疑似敏感文本已遮盖",
    "branch": "旁支、回退或未选中的消息",
    "gap": "父链缺失或循环",
    "compact": "压缩记录（不导入其摘要）",
    "metadata": "客户端元数据或运行状态",
    "mirror": "重复的事件镜像",
    "empty": "空白消息",
}
ROLES = ("user", "assistant")
# Accounting and request telemetry written by the clients. None of it is conversation text,
# so it must not trigger the "missing records" confirmation.
CODEX_METADATA = ("session_meta", "turn_context", "event_msg", "world_state", "token_usage_record",
                  "inter_agent_communication_metadata")
CLAUDE_METADATA = ("progress", "file-history-snapshot", "queue-operation", "last-prompt", "atis-latch",
                   "api-request-route", "cost-state", "summary", "custom-title", "ai-title", "pr-link", "mode",
                   "permission-mode", "session-owner", "data-flow-records", "data-flow-incomplete",
                   "api-request", "api-request-shape", "api-request-blob", "call-started", "derived-from",
                   "tools-used", "file-history-delta")
HIDDEN = re.compile(
    r"^\s*(?:#\s*AGENTS\.md\b|<(?:(?:system|developer)(?:[-_]instructions?|[-_]reminder)?|"
    r"environment_context|user_instructions|instructions|permissions(?:_instructions)?|"
    r"app-context|skill(?:s_instructions)?|collaboration_mode|subagent_notification|"
    r"turn_aborted|task-notification|teammate-message|local-command-[\w-]+|"
    r"command-(?:name|message|args)|tool_(?:result|use)|function_call_output|"
    r"codex_delegation|context_summary|session-start-hook|hook-output|thinking|analysis|"
    r"subagent|agent_notification|tool-result|available_skills|ide_opened_file|ide_selection)\b|"
    r"\[Request interrupted by user|This session is being continued from a previous conversation)",
    re.I | re.M,
)
SECRET = re.compile(
    r"-----BEGIN [\w ]*PRIVATE KEY-----[\s\S]*?(?:-----END [\w ]*PRIVATE KEY-----|\Z)"
    r"|\b(?:sk-(?:ant-|proj-)?[\w-]{10,}|gh[pousr]_[\w]{12,}|github_pat_\w{12,}|"
    r"AKIA[A-Z0-9]{16}|xox[baprs]-[\w-]{10,}|eyJ[\w-]+\.[\w-]+\.[\w-]+)"
    r"|\b(?:bearer|basic)\s+[a-z0-9+._~/-]+=*"
    r"|(?:[\w-]{0,60}(?:api[_-]?key|token|secret|password|passwd|authorization|cookie)|密钥|密码)"
    r"""['"]?\s*[:=]\s*(?:"[^"\n]*"|'[^'\n]*'|[^\n,;]+)"""
    r"|\b[a-z]{2,12}://[^/\s:@]+:[^/\s@]+@",
    re.I,
)
# Some models write their reasoning into the reply itself, whichever client runs them.
# Only complete blocks at the start count, so a reply that talks about these tags stays whole.
THINKING = re.compile(r"\s*<(think|thinking|thought|reasoning)>(.*?)</\1>\s*", re.I | re.S)
CONTROL = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069\ud800-\udfff]")


def mapping(value):
    return value if isinstance(value, dict) else {}


def legacy_codex(row):
    """Early Codex rollouts stored response items and the header without an envelope."""
    if "payload" in row:
        return row
    t = row.get("type")
    if t is None and ("record_type" in row or {"id", "timestamp", "instructions"} <= row.keys()):
        return dict(type="session_meta", payload=row)
    if t in ("reasoning", "function_call", "function_call_output", "local_shell_call",
             "custom_tool_call", "custom_tool_call_output") or t == "message" and row.get("role"):
        return dict(type="response_item", timestamp=row.get("timestamp"), payload=row)
    return row


def stamp(value):
    if isinstance(value, str) and re.fullmatch(r"\d{4}-\d\d-\d\dT[\d:.]+(?:Z|[+-]\d\d:\d\d)?", value):
        try:
            datetime.fromisoformat(value.replace("Z", "+00:00"))
            return value
        except ValueError:
            pass
    return ""


@dataclass
class Message:
    line: int
    role: str
    text: str
    timestamp: str = ""
    phase: str = ""
    # For the preview only. Reasoning is never written, exported or imported.
    thinking: str = ""


def reasoning(text):
    found, start = [], 0
    while match := THINKING.match(text, start):
        found.append(match[2].strip())
        start = match.end()
    return "\n\n".join(filter(None, found)), text[start:] if start else text


@dataclass
class Chat:
    source: str
    messages: list = field(default_factory=list)
    counts: Counter = field(default_factory=Counter)
    locations: dict = field(default_factory=lambda: defaultdict(list))
    cwd: str = ""
    approvals: list = None
    digest: str = ""

    def note(self, kind, line):
        self.counts[kind] += 1
        if len(self.locations[kind]) < 8:
            self.locations[kind].append(line)

    def message(self, line, role, content, when, phase=None):
        if role not in ROLES:
            self.note("internal", line)
            return
        if isinstance(content, str):
            content = [{"type": "text", "text": content}]
        if not isinstance(content, list):
            self.note("invalid", line)
            return
        parts, thoughts = [], []
        for block in content:
            block = mapping(block)
            kind = block.get("type")
            if kind in ("thinking", "redacted_thinking", "reasoning", "analysis", "internal"):
                self.note("internal", line)
            elif kind in ("tool_result", "tool_use", "server_tool_use", "function_call_output", "tool_output"):
                self.note("tool", line)
            elif kind in ("text", "input_text" if role == "user" else "output_text"):
                text = block.get("text")
                if not isinstance(text, str):
                    self.note("invalid", line)
                    continue
                if role == "assistant" and THINKING.match(text):
                    thought, text = reasoning(text)
                    self.note("internal", line)
                    if thought and not private(block):
                        thoughts.append(thought)
                    if not text:
                        continue
                if HIDDEN.search(text) or private(block):
                    self.note("internal", line)
                else:
                    parts.append(text)
            else:
                self.note("media" if kind in ("image", "input_image", "audio", "document",
                                             "file", "input_file", "output_image") else "unknown", line)
        if not parts:
            if not content:
                self.note("empty", line)
            return
        text = "\n".join(parts)
        if not text.strip():
            self.note("empty", line)
            return
        text, n = SECRET.subn(tr("[已遮盖]"), text)
        if n:
            self.note("redaction", line)
        return Message(line, role, CONTROL.sub("�", text), stamp(when),
                       phase if role == "assistant" and phase in ("final_answer", "commentary") else "",
                       CONTROL.sub("�", SECRET.sub(tr("[已遮盖]"), "\n\n".join(thoughts))))

    def report(self):
        for key, n in sorted(self.counts.items()):
            refs = ", ".join("L%d" % x for x in self.locations[key])
            yield f"{tr(LABELS[key])} × {n}" + (f" ({refs})" if refs else "")


def private(row):
    return any(row.get(k) for k in ("isMeta", "isCompactSummary", "isVisibleInTranscriptOnly",
                                    "isSynthetic", "isApiErrorMessage", "hidden", "isHidden"))


VOICE = re.compile(r"\s*<realtime_delegation>\s*(?:<source>[^<]*</source>\s*)?<input>(.*?)</input>\s*"
                   r"(?:<transcript_delta>(.*)</transcript_delta>\s*)?</realtime_delegation>\s*", re.S)


def spoken(text):
    """The request inside a Codex voice-mode message, or None for ordinary text."""
    match = VOICE.fullmatch(text)
    return match and match[1].strip()


def voice(segments, chat):
    # Codex logs each spoken sentence and also hands the transcript to the thread as a message,
    # sometimes joining several sentences in one line. Only sentences missing there are lost.
    lines = {role: [] for role in ROLES}
    for m in chat.messages:
        match = VOICE.fullmatch(m.text)
        for line in re.split(r"\n(?=(?:user|assistant):)", (match and match[2] or "").strip()):
            role, _, said = line.partition(":")
            if role in lines:
                lines[role].append(" ".join(said.split()))
    pending = []
    for i, role, text in segments:
        # Messages were masked while reading, so compare the same masked form.
        said = " ".join(CONTROL.sub("�", SECRET.sub(tr("[已遮盖]"), text)).split())
        if said in lines[role]:
            lines[role].remove(said)
            chat.note("mirror" if said else "empty", i)
        else:
            pending.append((i, role, said))
    # Use up the matched part, so a repeated sentence needs its own copy. Longest first.
    for i, role, said in sorted(pending, key=lambda x: -len(x[2])):
        n = next((n for n, line in enumerate(lines[role]) if said and said in line), None)
        if n is not None:
            lines[role][n] = lines[role][n].replace(said, "\n", 1)
        chat.note("empty" if not said else "voice" if n is None else "mirror", i)


def codex(rows, chat):
    segments = []
    # 同一轮常同时写入模型历史与 UI 事件。按出现次数配对，保留真正的重复发言。
    batch = []
    starts = []

    def flush():
        copies = Counter((m.role, m.text) for m, event in batch if not event)
        for m, event in batch:
            key = (m.role, m.text)
            if event and copies[key]:
                chat.note("mirror", m.line)
                copies[key] -= 1
            else:
                chat.messages.append(m)
        batch.clear()

    for i, row in rows:
        row = legacy_codex(row)
        t = row.get("type")
        p = mapping(row.get("payload"))
        kind = p.get("type")
        if t == "event_msg" and kind in ("task_started", "task_complete", "turn_aborted"):
            flush()
            if kind == "task_started":
                starts.append(len(chat.messages))
            continue
        if t == "event_msg" and kind == "thread_rolled_back":
            flush()
            count = p.get("num_turns")
            if type(count) is int and 0 < count <= len(starts):
                for m in chat.messages[starts[-count]:]:
                    chat.note("branch", m.line)
                del chat.messages[starts[-count]:]
                del starts[-count:]
            else:
                chat.note("gap", i)
            continue
        if (private(row) or private(p) or private(mapping(row.get("metadata")))
                or p.get("channel") in ("analysis", "internal")
                or p.get("phase") not in (None, "commentary", "final_answer")):
            chat.note("internal", i)
        elif t == "response_item" and kind == "message":
            if p.get("recipient") not in (None, "all"):
                chat.note("internal", i)
                continue
            m = chat.message(i, p.get("role"), p.get("content"), row.get("timestamp"), p.get("phase"))
            if m:
                batch.append((m, False))
        elif t == "event_msg" and kind in ("user_message", "agent_message"):
            if p.get("images") or p.get("local_images"):
                chat.note("media", i)
            role = "user" if kind == "user_message" else "assistant"
            m = chat.message(i, role, p.get("message"), row.get("timestamp"), p.get("phase"))
            if m:
                batch.append((m, True))
        elif t == "compacted" or kind in ("context_compacted", "compaction"):
            chat.note("compact", i)
        elif kind in ("reasoning", "agent_message", "agent_reasoning", "agent_reasoning_raw_content"):
            chat.note("internal", i)
        elif isinstance(kind, str) and ("call" in kind or "tool" in kind or kind.startswith("exec_")):
            chat.note("tool", i)
        elif (t in CODEX_METADATA or kind == "configuration_update"
              or t == "realtime_item" and not isinstance(p.get("text"), str)):
            chat.note("metadata", i)
        elif t == "realtime_item" and kind == "transcript_segment" and p.get("role") in ROLES:
            segments.append((i, p["role"], p["text"]))
        else:
            chat.note("unknown", i)
    flush()
    voice(segments, chat)


def claude(rows, chat):
    # 只选最后一条主线消息所在的链。没有父链的旧格式按文件顺序保留。
    parents, logical, children, items = {}, {}, Counter(), []
    leaf = None
    for i, row in rows:
        if row.get("isSidechain") or row.get("isSideChain"):
            chat.note("branch", i)
            continue
        role = row.get("type")
        uid, parent = row.get("uuid"), row.get("parentUuid")
        if isinstance(uid, str) and "parentUuid" in row:
            parents[uid] = parent if isinstance(parent, str) else None
            # Compaction starts a new physical chain and links the old one separately.
            if not parent and isinstance(row.get("logicalParentUuid"), str):
                logical[uid] = row["logicalParentUuid"]
            if parent and isinstance(parent, str):
                children[parent] += 1
            if role in ROLES:
                leaf = uid
        p = mapping(row.get("message"))
        if row.get("isCompactSummary") or row.get("subtype") == "compact_boundary":
            chat.note("compact", i)
        elif role == "user" and ("toolUseResult" in row or row.get("sourceToolAssistantUUID")):
            chat.note("tool", i)
        elif private(row) or private(p) or role in ("system", "developer", "attachment"):
            chat.note("internal", i)
        elif role in ROLES and p.get("role", role) == role:
            m = chat.message(i, role, p.get("content"), row.get("timestamp"))
            if m:
                items.append((uid if isinstance(uid, str) else None, m))
        elif role in CLAUDE_METADATA:
            chat.note("metadata", i)
        else:
            chat.note("unknown", i)
    chain = set()
    while leaf:
        if leaf in chain or leaf not in parents:
            chat.note("gap", items[-1][1].line if items else 1)
            break
        chain.add(leaf)
        previous = logical.get(leaf)
        leaf = parents[leaf] or (previous if previous in parents else None)
    forked = any(n > 1 for n in children.values())
    for uid, m in items:
        if forked and uid in parents and uid not in chain:
            chat.note("branch", m.line)
        else:
            chat.messages.append(m)


def portable(rows, chat):
    for i, row in rows:
        if private(row) or row.get("phase") not in (None, "", "commentary", "final_answer"):
            chat.note("internal", i)
            continue
        if row.get("type") != "message" or type(row.get("line")) is not int or row["line"] <= 0 or not isinstance(row.get("text"), str):
            chat.note("invalid", i)
            continue
        m = chat.message(row["line"], row.get("role"), row["text"], row.get("timestamp"), row.get("phase"))
        if m:
            chat.messages.append(m)


def read(path, source="auto", *, inspect_approvals=False):
    import opencode
    if opencode.split(path):
        if source not in ("auto", "opencode"):
            raise ValueError(tr("文件格式与来源目录不符，请检查会话所在目录。"))
        return opencode.read(path)
    chat = Chat(source)
    if not path.is_file():
        raise ValueError(tr("需要单个普通 JSONL 文件"))
    def records():
        digest = hashlib.sha256()
        total = 0
        with storage.regular(path) as f:
            if os.fstat(f.fileno()).st_size > MAX_SESSION:
                raise ValueError(tr("会话文件超过 128 MiB，请选择较小的文件。"))
            for i, raw in enumerate(iter(lambda: f.readline(MAX_LINE + 1), b""), 1):
                total += len(raw)
                if i > MAX_ROWS or len(raw) > MAX_LINE or total > MAX_SESSION:
                    raise ValueError(tr("会话超过限制，最多 25 万行、每行 8 MiB、总计 128 MiB。"))
                digest.update(raw)
                if not raw.strip():
                    continue
                try:
                    row = json.loads(raw.decode("utf-8-sig"))
                    if not isinstance(row, dict):
                        raise ValueError()
                except (ValueError, RecursionError):
                    chat.note("invalid", i)
                    continue
                if not chat.cwd:
                    cwd = row.get("cwd") or mapping(row.get("payload")).get("cwd")
                    if isinstance(cwd, str) and cwd.startswith("/") and not CONTROL.search(cwd):
                        chat.cwd = cwd
                yield i, row
        chat.digest = digest.hexdigest()

    rows = records()
    for i, row in rows:
        if row.get("type") == "session_meta":
            import guardian
            if guardian.is_guardian(mapping(row.get("payload"))):
                if not inspect_approvals:
                    raise ValueError(tr("自动审批记录仅供查看，不能作为会话迁移。"))
                chat.source = "codex"
                chat.approvals = guardian.cards(rows)
                return chat
        if row.get("format") == FORMAT and isinstance(row.get("source"), str) and row["source"] in READERS:
            chat.source = row["source"]
            for k, v in mapping(row.get("counts")).items():
                if k in LABELS and type(v) is int and 0 < v <= 10**10:
                    chat.counts[k] = v
                    loc = mapping(row.get("locations")).get(k)
                    if isinstance(loc, list):
                        chat.locations[k] = [x for x in loc[:8] if type(x) is int and x > 0]
            portable(rows, chat)
            return chat
        if source == "auto":
            t = legacy_codex(row).get("type")
            if t in (*CODEX_METADATA, "response_item", "compacted", "realtime_item"):
                chat.source = "codex"
            elif t in ROLES or "sessionId" in row or "parentUuid" in row or t == "file-history-snapshot":
                chat.source = "claude"
            else:
                chat.note("unknown", i)
                continue
        READERS[chat.source](chain([(i, row)], rows), chat)
        return chat
    return chat


def export(chat):
    yield dict(format=FORMAT, source=chat.source, counts=chat.counts, locations=chat.locations)
    for m in chat.messages:
        yield dict(type="message", **{k: v for k, v in vars(m).items() if k != "thinking"})


def opencode_rows(rows, chat):
    import opencode
    opencode.reader(rows, chat)


READERS = {"codex": codex, "claude": claude, "opencode": opencode_rows}
