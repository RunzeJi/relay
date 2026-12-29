"""SwiftUI 通过匿名管道调用本地转换器，不启动 shell。"""
import json
from datetime import datetime, timezone
import os
from pathlib import Path
import stat
import signal
import sys

import discovery
import clients
import guardian
import preview
import handoff
import history
import l10n
from l10n import tr
import native
import opencode
import storage
import titles


class Stale(ValueError):
    """The source changed after its preview. The app may reload the preview and retry."""


def fingerprint(path):
    if opencode.split(path):
        return opencode.revision(path)
    info = path.stat()
    return str(storage.signature(info))


def title(path):
    project, label = "", ""
    with storage.regular(path) as stream:
        for line in stream.read(524288).splitlines()[:100]:
            try:
                row = history.legacy_codex(history.mapping(json.loads(line)))
            except (ValueError, RecursionError):
                continue
            p = history.mapping(row.get("payload"))
            cwd = row.get("cwd") or p.get("cwd")
            if isinstance(cwd, str):
                project = Path(cwd).name
            if row.get("type") not in ("user", "response_item", "event_msg"):
                continue
            if row.get("type") != "user" and not (p.get("role") == "user" or p.get("type") == "user_message"):
                continue
            chat = history.Chat("")
            reader = history.claude if row.get("type") == "user" else history.codex
            reader([(1, row)], chat)
            if chat.messages:
                label = " ".join((history.spoken(chat.messages[0].text) or chat.messages[0].text).split())[:90]
                break
    return label or path.stem[-36:], history.CONTROL.sub("", project) or tr("本地会话")


def index(client, root):
    if client == "opencode":
        return dict(entries=opencode.index(root))
    files, result, canonical = [], [], {}
    for path in native.files(client, root):
        details = dict(recordType="main" if client == "claude" else "unknown")
        try:
            uid, project, approval = titles.session_header(path, details) if client == "codex" else (path.stem, "", None)
            if approval is not None:
                result.append(dict(path=str(path), client=client, threadID=uid, date=approval,
                                   title=guardian.headline(path), section=project or tr("本地会话"), status="approval",
                                   approval=True, revision=fingerprint(path), identity=details))
                continue
            exact = details.get("exactID")
            if exact:
                # Retain one selectable file per exact thread. Other copies remain
                # accessible via Open File. Never coalesce by title or session_id.
                rank = (titles.identifier(path.stem[-36:]) != exact, "archived_sessions" in path.parts, str(path))
                key = (exact, details["recordType"])
                if key not in canonical or rank < canonical[key][0]:
                    canonical[key] = (rank, (path, uid, project, details))
            else:
                files.append((path, uid, project, details))
        except (OSError, ValueError):
            files.append((path, None, "", details))
    files.extend(item for _, item in canonical.values())
    names = titles.indexed(root) if client == "codex" else {}
    if client == "codex":
        names.update(titles.database(root, {uid for _, uid, _, _ in files if uid and uid not in names}))
    for path, uid, project, details in files:
        row = dict(path=str(path), date=0, client=client, threadID=uid, identity=details)
        try:
            row["revision"] = fingerprint(path)
            name = names.get(uid)
            if details["recordType"] == "subagent":
                # An inherited transcript may start with the parent's prompt.
                name = names.get(details.get("exactID")) or details["agentName"] or details["agentPath"] or path.stem[-36:]
            elif not name:
                name, project = title(path)
        except (OSError, ValueError, TypeError, RecursionError):
            name = path.stem[-36:]
            row["status"] = "unreadable"
        row.update(title=name, section=project or tr("本地会话"))
        result.append(row)
    return dict(entries=result)


def partial_session(chat):
    return any(chat.counts[k] for k in ("invalid", "unknown", "gap", "voice"))


def session_summary(chat, client):
    # Use the same visible branch, mirror suppression and rollbacks as preview.
    date = 0
    for msg in reversed(chat.messages):
        if msg.timestamp:
            try:
                dt = datetime.fromisoformat(msg.timestamp.replace("Z", "+00:00"))
                date = dt.timestamp()
                break
            except (ValueError, OverflowError, OSError):
                continue
    partial = partial_session(chat)
    eligible = bool(chat.messages) and chat.source == client
    warn = partial or any(chat.counts[k] for k in ("redaction", "media"))
    return dict(date=date, status=("warning" if warn else "ready") if eligible else "blocked",
                partial=partial)


def summaries(items):
    result = []
    for item in items:
        path = storage.clean(item["path"])
        client = item["client"]
        try:
            token = fingerprint(path)
            summary = session_summary(history.read(path), client)
            if fingerprint(path) != token:
                raise Stale()
        except (ValueError, OSError, RecursionError, TypeError, KeyError):
            token = ""
            summary = dict(date=0, status="unreadable")
        result.append(dict(path=str(path), client=client, revision=token, **summary))
    return dict(summaries=result)


SKILL_PROTOCOL = 2


def file_error(exc):
    if isinstance(exc, FileNotFoundError):
        return tr("Skill 文件已移动或缺少 SKILL.md，请刷新列表。")
    if isinstance(exc, PermissionError):
        return tr("没有权限读取 Skill 或写入目标目录，请检查访问权限。")
    if isinstance(exc, FileExistsError):
        return tr("目标中已有同名 Skill，原文件保持不变。")
    return tr("无法访问 Skill 文件，请检查目录和权限后刷新。")


def session_error(exc):
    if isinstance(exc, FileNotFoundError):
        return tr("会话文件已移动或删除，请重新加载列表。")
    if isinstance(exc, PermissionError):
        return tr("没有权限读取会话或写入目标位置，请检查访问权限。")
    if isinstance(exc, FileExistsError):
        return tr("目标已存在，未覆盖 ") + str(exc.filename2 or exc.filename or "")
    return tr("无法访问会话文件，请检查目录、权限和磁盘空间。")


def check_destination(req, path):
    if req.get("approvedPath") != str(path):
        raise ValueError(tr("目标路径已变化，请重新确认。"))


def skill(req, src, root):
    dst = root / src.name
    action = req["action"]
    try:
        storage.guard(src)
        if src.name.startswith("."):
            raise ValueError(tr("不支持隐藏目录"))
        if action == "resource":
            items = storage.resources(src)
            token, _, _, selected = preview.inspect_skill(src, items, req["relative"])
            check(req, token)
            return selected
        logical = discovery.declared_name(src / "SKILL.md")
        target = discovery.target_library(req)
        status, reason = target.conflict(src, logical, dst)
        if action == "apply" and status != "ready":
            raise ValueError(reason)
        if status == "ready":
            storage.fresh(dst)
            if src in dst.parents or dst in src.parents:
                raise ValueError(tr("Skill 来源和目标不可嵌套"))
        items = storage.resources(src)
        token, digests, risks, selected = preview.inspect_skill(src, items)
        if action == "apply":
            check(req, token)
            check_destination(req, dst)
            if risks and req.get("acceptRisk") is not True:
                raise ValueError(tr("请先确认 Skill 原文件风险。"))
            storage.copy_skill(src, dst, items, digests)
            return dict(saved=str(dst))
        return dict(status=status, **({"token": token} if status == "ready" else {}),
                    browseToken=token, block=reason or None, destination=str(dst),
                    resources=[dict(path=str(p), bytes=s.st_size) for p, s in items if stat.S_ISREG(s.st_mode)],
                    risks=risks, **selected)
    except (ValueError, OSError) as e:
        if action == "preview":
            reason = file_error(e) if isinstance(e, OSError) else str(e)
            return dict(status="blocked", block=reason, destination=str(dst))
        raise


def check(req, token):
    if req.get("token") != token:
        raise Stale(tr("源文件已变化，请刷新并重新确认。"))


def run(req):
    l10n.lang = req.get("language", "zh-Hans")
    cmd, client = req["action"], req["source"]
    target = req.get("targetClient") or ("claude" if client == "codex" else "codex")
    if not req["skill"] and client not in native.WRITERS:
        raise ValueError(tr("此客户端仅支持 Skill"))
    if cmd in ("plan", "apply") and not req["skill"] and (target == client or target not in native.WRITERS):
        raise ValueError(tr("请指定不同客户端"))
    if cmd == "summaries" and not req["skill"]:
        return summaries(req["items"])
    if cmd == "index":
        if req["skill"]:
            result = discovery.index(req)
        else:
            roots = {client: req["root"]}
            if req.get("combined"):
                roots.update(req.get("roots") or {target: req["target"]})
            result = dict(entries=[])
            for name, root in roots.items():
                try:
                    result["entries"].extend(index(name, storage.clean(root))["entries"])
                except (ValueError, OSError) as exc:
                    # One unreadable library must not hide the others.
                    if len(roots) == 1:
                        raise
                    result["warning"] = session_error(exc) if isinstance(exc, OSError) else str(exc)
        if req.get("detect"):
            home = storage.clean(req["libraryHome"])
            apps = [home / "Applications"]
            if not req.get("demo"):
                apps.append(Path("/Applications"))
            result["clients"] = clients.detect(home, req.get("search", []), apps, req.get("additional"))
        return result
    if req["skill"]:
        # Never canonicalize a virtual identifier into a path relative to Resources.
        raw = req.get("path") or ""
        if (req.get("status") == "managed" or not os.path.isabs(raw)
                or any(part.casefold() == "managed:" for part in Path(raw).parts)):
            if cmd == "preview":
                return dict(status="managed", block=tr("客户端管理，不参与复制"))
            raise ValueError(tr("客户端管理，不参与复制"))
        if cmd not in ("preview", "apply", "resource"):
            raise ValueError(tr("不支持的 Skill 操作"))
        return skill(req, storage.clean(raw), storage.clean(req["target"]))
    src = storage.clean(req["path"])
    root = storage.clean(req["target"])
    revision = fingerprint(src)
    chat = history.read(src, inspect_approvals=cmd == "preview")
    token = revision + ":" + chat.digest
    if revision != fingerprint(src):
        raise Stale(tr("会话仍在写入，请等客户端停止回复后再试。"))
    if chat.approvals is not None:
        date = next((t for t in (titles.timestamp(c["timestamp"]) for c in reversed(chat.approvals)) if t), 0)
        return dict(token=token, revision=revision, source="codex", status="approval", date=date, approvals=chat.approvals)
    if cmd == "preview":
        identity = {}
        if req.get("detectSource") and chat.source == "codex":
            titles.session_header(src, identity)
        return dict(token=token, revision=revision, source=chat.source, identity=identity, messages=[vars(m) for m in chat.messages],
                    omitted={k: n for k, n in chat.counts.items() if n}, **session_summary(chat, chat.source if req.get("detectSource") else client),
                    media=chat.counts["media"], tools=chat.counts["tool"], redacted=chat.counts["redaction"], cwd=chat.cwd)
    check(req, token)
    if cmd in ("handoff", "export"):
        path = storage.clean(req["output"])
        if cmd == "export" and not chat.messages:
            raise ValueError(tr("没有可导出的文本，请改为导出历史记录为 Markdown。"))
        with storage.output(path) as f:
            if cmd == "handoff":
                f.write(handoff.render(chat))
            else:
                for row in history.export(chat):
                    print(json.dumps(row, ensure_ascii=False), file=f)
        return dict(saved=str(path))
    if cmd not in ("plan", "apply") or not chat.messages or chat.source != client:
        raise ValueError(tr("没有可迁移文本，或文件与所选来源不符。可导出历史记录为 Markdown。"))
    if partial_session(chat) and cmd == "apply" and not req.get("accept"):
        raise ValueError(tr("请先确认缺失记录"))
    project = Path(req.get("project") or "")
    if not project.is_absolute() or not project.is_dir():
        raise ValueError(tr("请选择已存在的目标工程文件夹。"))
    storage.check_path(project)
    project = project.resolve(strict=True)
    # Recompute the path with the reviewed ID and timestamp, never trust a supplied filename.
    now = datetime.now(timezone.utc)
    planned_id = None
    if cmd == "apply":
        if not all(req.get(key) for key in ("approvedPath", "plannedID", "plannedAt")):
            raise ValueError(tr("目标路径已变化，请重新确认。"))
        planned_id = req.get("plannedID", "")
        now = datetime.fromisoformat(req.get("plannedAt", ""))
    sid, path, rows = native.plan(target, project, root, chat.messages, sid=planned_id, now=now,
                                  source=client, title=titles.clean(req.get("title")))
    program = lambda: opencode.binary(storage.clean(req["libraryHome"]), req.get("search", []))
    if cmd == "plan":
        native.ready(target, root, path, program)
        return dict(destination=str(path), sid=sid, plannedAt=now.isoformat())
    check_destination(req, path)
    native.write(target, root, path, rows, project, program)
    return dict(saved=str(path), sid=sid, resume=native.resume(target, root, sid, project))


def dispatch(req):
    # The app may have been replaced on disk while an old process is still open.
    # Do not send new entry types to a binary that only knows filesystem entries.
    if not req.get("skill"):
        try:
            return run(req)
        except OSError as exc:
            return dict(error=session_error(exc))
    l10n.lang = req.get("language", "zh-Hans")
    if req.get("skillProtocol") != SKILL_PROTOCOL:
        return dict(error=tr("Relay 已更新，请退出旧窗口并重新打开新版应用。"))
    try:
        result = run(req)
    except OSError as exc:
        result = dict(error=file_error(exc))
    return dict(result, skillProtocol=SKILL_PROTOCOL)


if __name__ == "__main__":
    os.umask(0o077)
    class DeadlineExceeded(Exception):
        pass

    def deadline(*_):
        raise DeadlineExceeded(tr("本地操作超时，请检查文件大小和目录。"))

    signal.signal(signal.SIGALRM, deadline)
    signal.alarm(110)
    try:
        result = dispatch(json.load(sys.stdin))
    except (ValueError, OSError, RecursionError, KeyError, DeadlineExceeded) as exc:
        result = dict(error=history.CONTROL.sub("�", str(exc)), stale=isinstance(exc, Stale))
    signal.alarm(0)
    print(json.dumps(result, ensure_ascii=False))
