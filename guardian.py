"""Read-only projection of Codex Guardian threads. Never return transcript context."""
import json
import re
import shlex

import history
import storage
from l10n import tr


def obj(value):
    for _ in range(3):
        if not isinstance(value, str) or len(value) > 2_000_000:
            break
        try:
            value = json.loads(value)
        except (ValueError, RecursionError):
            return {}
    return history.mapping(value)


def is_guardian(payload):
    # Do not classify by thread name, message text or the name of a normal agent.
    source = obj(payload.get("source"))
    agent = source.get("subagent")
    if isinstance(agent, dict):
        agent = agent.get("other")
    return agent in ("guardian", "guardian_review")


def visible(value):
    return (not history.private(value) and not history.private(history.mapping(value.get("metadata")))
            and value.get("channel") not in ("analysis", "internal")
            and value.get("recipient") in (None, "all")
            and value.get("phase") in (None, "", "final_answer"))


# A shell flag may use whitespace rather than '='. Suppress the entire field on
# ambiguous credential / internal prompt markers instead of guessing its extent.
SENSITIVE = re.compile(
    r"(?i)(?:\b(?:password|passwd|authorization|cookie|api[_-]?key|secret|access[_-]?token|token)\b"
    r"['\"]?\s*(?:[:=]|\s+\S)|--(?:password|token|secret|key|user)\b|"
    r"\b(?:curl|wget)\b.*?\s-u\s|\b(?:bearer|basic)\s+|://[^/\s@]+@|"
    r"-----BEGIN [\w ]*PRIVATE KEY|<(?:system|developer|analysis|thinking|instructions|environment_context)\b)"
)


def clean(value):
    if not isinstance(value, str) or not value.strip() or history.HIDDEN.search(value):
        return None
    if SENSITIVE.search(value):
        return tr("[已遮盖]")
    if value.lstrip().startswith(("{", "[")):
        try:
            if isinstance(json.loads(value), (dict, list)):
                return None
        except (ValueError, RecursionError):
            pass
    return history.CONTROL.sub("", history.SECRET.sub(tr("[已遮盖]"), value))


def action(value, depth=0):
    data = obj(value)
    if not data or depth > 5 or not visible(data):
        return None
    result = {}
    for key in ("planned_action", "action", "request", "arguments", "input", "params"):
        nested = action(data.get(key), depth + 1)
        if nested:
            result.update(nested)
            break
    command = data.get("command") or data.get("cmd") or data.get("original_command") or data.get("code")
    if isinstance(command, list) and command and all(isinstance(x, str) for x in command):
        command = shlex.join(command)
    if isinstance(command, str) and command.strip():
        result["command"] = clean(command)
    for target, keys in (("detail", ("justification", "description")), ("tool", ("tool_title", "tool_name", "tool"))):
        for key in keys:
            label = clean(data.get(key))
            if label:
                result[target] = label
                break
    return result or None


def verdict(value, depth=0):
    data = obj(value)
    if not data or depth > 5 or not visible(data):
        return None
    result = {}
    for key in ("result", "review", "response", "decision", "output", "data"):
        nested = verdict(data.get(key), depth + 1)
        if nested:
            result.update(nested)
            break
    for key, field, allowed in (("risk_level", "risk", ("low", "medium", "high", "critical")),
                                ("outcome", "outcome", ("allow", "deny", "ask", "approve", "reject"))):
        if key in data and data[key] is not None:
            raw = data[key]
            word = raw.strip().lower() if isinstance(raw, str) else ""
            result[field] = word if word in allowed else "unknown"
    reason = clean(data.get("rationale") or data.get("reason"))
    if reason and result:
        result["rationale"] = reason
    return result or None


def message(payload):
    role = payload.get("role")
    content = payload.get("content")
    if role not in ("user", "assistant") or not visible(payload):
        return None
    if not isinstance(content, list):
        content = [content]
    marked = False
    for block in content:
        if isinstance(block, dict):
            if not visible(block) or block.get("type") not in ("text", "input_text", "output_text", None):
                marked = False
                continue
            text = block.get("text", block)
        else:
            text = block
        if role == "assistant":
            result = verdict(text)
            if result:
                return result
        elif marked or len(content) == 1:
            result = action(text)
            if result:
                return result
        marked = isinstance(text, str) and text.strip() == "Planned action JSON:"
    return None


def cards(rows):
    result, pending = [], None
    for _, row in rows:
        if not visible(row):
            continue
        p = history.mapping(row.get("payload"))
        kind = p.get("type")
        if row.get("type") == "event_msg" and kind in ("task_started", "task_complete", "turn_aborted"):
            pending = None
            continue
        if row.get("type") != "response_item" or kind != "message":
            continue
        fields = message(p)
        if not fields:
            continue
        timestamp = history.stamp(row.get("timestamp"))
        if p.get("role") == "user":
            pending = dict(timestamp=timestamp, **fields)
            result.append(pending)
        else:
            if pending is None:
                result.append(dict(timestamp=timestamp, **fields))
            else:
                pending.update(fields)
                pending["timestamp"] = timestamp or pending["timestamp"]
            pending = None
    return result


def headline(path):
    """Label a thread by its latest readable action. Reads a bounded tail and only cleaned fields."""
    rows = []
    with storage.regular(path) as stream:
        stream.seek(max(0, stream.seek(0, 2) - 262144))
        for i, line in enumerate(stream.read().splitlines(), 1):
            try:
                rows.append((i, history.mapping(json.loads(line))))
            except (ValueError, RecursionError):
                continue
    hidden = tr("[已遮盖]")
    for card in reversed(cards(rows)):
        for field in ("detail", "command", "tool"):
            text = " ".join((card.get(field) or "").split())
            if text and text != hidden:
                return text[:90]
    return ""
