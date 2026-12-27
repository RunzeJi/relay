"""Read-only discovery of standalone skills. The active write root stays explicit."""
from collections import Counter
import json
import os
from pathlib import Path
import re
import stat
import unicodedata

import storage
from clients import CLIENTS
from l10n import tr

PROJECT_DIRS = {client: spec["project"] for client, spec in CLIENTS.items()}
SKIP = {"node_modules", "plugins"}
MAX_CHILDREN = 4096


def key(name):
    return unicodedata.normalize("NFC", name).casefold()


def project_scope(folder):
    """Only walk upwards inside the nearest repo. Never scan sibling projects."""
    base = storage.clean(folder)
    if base == Path(base.anchor):
        return
    yield base
    try:
        for parent in (base, *base.parents):
            if (parent / ".git").exists():
                while base != parent:
                    base = base.parent
                    yield base
                break
    except OSError:
        return


def roots(req, client):
    yield storage.clean(req["root" if client == req["source"] else "target"])
    for path in req.get("additional", {}).get(client, []):
        if path and Path(path).is_absolute():
            yield storage.clean(path)
    if req.get("libraryHome"):
        home = storage.clean(req["libraryHome"])
        defaults = CLIENTS[client]["roots"]
        # A chosen data root replaces only this client's own default. Shared
        # .agents and project-scoped skill locations still participate.
        if client in req.get("customBases", []):
            defaults = defaults[1:]
        for root in defaults:
            yield home / root
    if req.get("project"):
        for directory in project_scope(req["project"]):
            for name in PROJECT_DIRS[client]:
                yield directory / name / "skills"


def declared_name(file):
    # Read only a bounded YAML header. No YAML constructors or template evaluation.
    info = file.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
        raise ValueError(tr("Skill 包含链接或特殊文件 ") + str(file))
    with os.fdopen(os.open(file, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
        header = f.read(8192).decode("utf-8-sig", errors="replace")
    lines = header.splitlines()
    if lines and lines[0].strip() == "---":
        for line in lines[1:]:
            if line.strip() == "---":
                break
            match = re.fullmatch(r"""name:\s*['"]?([^#'"\s]+)['"]?\s*(?:#.*)?""", line)
            if match:
                return match[1]
    return file.parent.name


def children(path):
    with os.scandir(path) as entries:
        for i, entry in enumerate(entries):
            if i >= MAX_CHILDREN:
                raise ValueError(tr("目录项过多，检查不完整"))
            yield Path(entry.path)


def managed_kinds(bucket):
    # Only use recognized origin tags. Never expose account names or descriptions.
    file = bucket / "manifest.json"
    try:
        if not stat.S_ISREG(file.lstat().st_mode):
            return {}
        with os.fdopen(os.open(file, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as stream:
            data = json.loads(stream.read(1024 * 1024))
        if not isinstance(data, dict) or not isinstance(data.get("skills"), list):
            return {}
        return {item["name"]: item["source"] for item in data["skills"]
                if isinstance(item, dict) and isinstance(item.get("name"), str)
                and item.get("source") in ("anthropic", "anthropic-example")}
    except (ValueError, OSError, RecursionError):
        return {}


def synced_names(folder):
    for bucket in children(folder):
        if bucket.name.startswith(".") or key(bucket.name) in storage.PLUGIN or not stat.S_ISDIR(bucket.lstat().st_mode):
            continue
        kinds = managed_kinds(bucket)
        for child in children(bucket):
            if child.name.startswith(".") or key(child.name) in storage.PLUGIN or not stat.S_ISDIR(child.lstat().st_mode):
                continue
            try:
                if stat.S_ISREG((child / "SKILL.md").lstat().st_mode):
                    storage.guard_manifests(child)
                    yield child.name, kinds.get(child.name, "managed")
            except ValueError:
                continue
            except FileNotFoundError:
                pass


class Library:
    def __init__(self, req, client):
        self.locations = []
        self.entries = []
        self.occupied = {}
        self.synced = {}
        self.client = client
        self.visited = set()
        self.limited = 0
        seen = set()
        for root in dict.fromkeys(roots(req, client)):
            loc = dict(path=str(root), client=client, count=0, skipped=0, synced=0, status="ok")
            self.locations.append(loc)
            try:
                storage.guard(root)
                info = root.stat()
                if not stat.S_ISDIR(info.st_mode) or root == Path(root.anchor):
                    raise ValueError()
                marker = info.st_dev, info.st_ino
                if marker in seen:
                    self.locations.pop()
                    continue
                seen.add(marker)
                self.scan(root, loc)
            except FileNotFoundError:
                loc["status"] = "missing"
            except (OSError, ValueError):
                loc["status"] = "unavailable"

        if client == "grok" and req.get("libraryHome"):
            self.builtins(storage.clean(req["libraryHome"]) / ".cursor/skills-cursor")

    def builtins(self, root):
        if not root.is_dir():
            return
        loc = dict(path=str(root), client=self.client, count=0, skipped=0, synced=0, status="ok")
        self.locations.append(loc)
        try:
            storage.check_path(root)
            for folder in children(root):
                if folder.name.startswith(".") or key(folder.name) in SKIP or not stat.S_ISDIR(folder.lstat().st_mode):
                    continue
                try:
                    storage.guard_manifests(folder)
                    if stat.S_ISREG((folder / "SKILL.md").lstat().st_mode):
                        self.synced[key(folder.name)] = dict(title=folder.name, status="managed",
                            section=str(root), origin="cursor", date=0, path="")
                        loc["synced"] += 1
                except (ValueError, FileNotFoundError):
                    continue
        except (OSError, ValueError):
            loc["status"] = "unavailable"

    def scan(self, root, loc, depth=0):
        if depth > 6:
            loc["skipped"] += 1
            return
        for folder in children(root):
            self.limited += 1
            if self.limited > 8192:
                loc["status"] = "unavailable"
                break
            name = folder.name
            if name.startswith("."):
                continue
            try:
                mode = folder.lstat().st_mode
                if stat.S_ISLNK(mode):
                    self.occupied[key(name)] = folder
                    loc["skipped"] += 1
                    continue
                if not stat.S_ISDIR(mode):
                    if (self.client in ("opencode", "pi") and depth == 0
                            and stat.S_ISREG(mode) and folder.suffix.lower() == ".md"):
                        self.occupied[key(folder.stem)] = folder
                    continue
                if key(name) == "synced" and self.client in ("claude", "opencode"):
                    if self.client == "opencode":
                        continue
                    for remote, origin in synced_names(folder):
                        if key(remote) in self.synced:
                            continue
                        self.synced[key(remote)] = dict(title=remote, status="managed", section=str(folder),
                                                        origin=origin, date=0, path="")
                        loc["synced"] += 1
                    continue
                if key(name) in SKIP or key(name) in storage.PLUGIN:
                    loc["skipped"] += 1
                    continue
                manifest = folder / "SKILL.md"
                try:
                    manifest.lstat()
                except FileNotFoundError:
                    if self.client in ("opencode", "pi", "grok") and root.name != ".git":
                        storage.guard(folder)
                        self.scan(folder, loc, depth + 1)
                    continue
                self.occupied[key(name)] = folder
                storage.guard(folder)
                info = folder.stat()
                marker = (info.st_dev, info.st_ino)
                if marker in self.visited:
                    continue
                self.visited.add(marker)
                logical = declared_name(manifest)
                self.occupied[key(logical)] = folder
                loc["count"] += 1
                self.entries.append((folder, logical))
            except (ValueError, OSError) as exc:
                loc["skipped"] += 1
                if isinstance(exc, OSError):
                    loc["status"] = "unavailable"

    def conflict(self, src, logical, dst):
        if self.client == "claude" and any(key(x) == "synced" or key(x).split(":")[0] == "anthropic-skills"
                                           for x in (src.name, logical)):
            return "blocked", tr("Claude Code 保留了这个名称")
        identity = src.stat()
        if src == dst or (identity.st_dev, identity.st_ino) in self.visited:
            return "shared", tr("两端共用该 Skill，无需复制。")
        if os.path.lexists(dst):
            return "exists", tr("目标已存在，未覆盖 ") + str(dst)
        for name in [src.name, logical]:
            if key(name) in self.occupied:
                return "exists", tr("另一位置已有同名项 ") + str(self.occupied[key(name)])
            if key(name) in self.synced:
                return "exists", tr("目标客户端已有同名的受管理 Skill")
        if any(loc["status"] == "unavailable" for loc in self.locations):
            return "blocked", tr("目标位置无法完整检查，请核对目录或权限")
        parent = dst.parent
        while not parent.exists() and parent != parent.parent:
            parent = parent.parent
        if not parent.is_dir() or not os.access(parent, os.W_OK | os.X_OK):
            return "blocked", tr("目标目录不可写")
        return "ready", ""


def target_library(req):
    client = req.get("targetClient") or ("claude" if req["source"] == "codex" else "codex")
    if client not in CLIENTS or req["source"] not in CLIENTS or client == req["source"]:
        raise ValueError(tr("请指定不同客户端"))
    return Library(req, client)


def index(req):
    target = target_library(req)
    source = Library(req, req["source"])
    duplicates = Counter(key(logical) for _, logical in source.entries)
    result = []
    for src, logical in source.entries:
        dst = storage.clean(req["target"]) / src.name
        try:
            status, _ = target.conflict(src, logical, dst)
        except OSError:
            status = "blocked"
        if status == "ready":
            try:
                # A shallow preflight keeps indexing independent of large resource trees.
                storage.guard(dst)
                for child in children(src):
                    if child.is_symlink() or key(child.name) in storage.PLUGIN:
                        status = "blocked"
                        break
            except (OSError, ValueError, RecursionError):
                status = "blocked"
        result.append(dict(path=str(src), title=src.name, section=str(src.parent), date=0,
                           status=status, duplicate=duplicates[key(logical)] > 1, logical=logical))
    result.sort(key=lambda e: (e["status"] != "ready", key(e["title"]), e["path"]))
    result.extend(sorted(source.synced.values(), key=lambda row: key(row["title"])))
    return dict(entries=result, locations=source.locations + target.locations)
