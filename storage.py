"""同目录暂存与排他发布，既有目标始终保持原状。"""
import l10n
from l10n import tr
import ctypes
import os
import hashlib
import uuid
import stat
import sys
from contextlib import contextmanager
from pathlib import Path


def clean(path):
    return Path(os.path.abspath(os.path.expanduser(str(path))))


def check_path(path):
    for p in [*reversed(path.parents), path]:
        if p.is_symlink():
            if sys.platform == "darwin" and str(p) in ("/tmp", "/var", "/etc"):
                continue
            raise ValueError(tr("拒绝符号链接路径 ") + str(p))


def fresh(path):
    check_path(path)
    if path.exists():
        raise ValueError(tr("目标已存在，未覆盖 ") + str(path))


@contextmanager
def directory(path, create=False, *, anchor=None):
    """Pin each ancestor, including the parent used to publish the final name."""
    flags = os.O_DIRECTORY | os.O_RDONLY | os.O_NOFOLLOW
    if anchor is None:
        parts = clean(path).parts[1:]
        if sys.platform == "darwin" and parts and parts[0] in ("var", "tmp", "etc"):
            parts = ("private", *parts)
        fd = os.open("/", flags)
    else:
        if path.is_absolute() or ".." in path.parts:
            raise ValueError(tr("该文件不在 Skill 资源清单中。"))
        parts = path.parts
        fd = os.dup(anchor)
    try:
        for part in parts:
            try:
                child = os.open(part, flags, dir_fd=fd)
            except FileNotFoundError:
                if not create:
                    raise
                os.mkdir(part, mode=0o700, dir_fd=fd)
                child = os.open(part, flags, dir_fd=fd)
            os.close(fd)
            fd = child
        yield fd
    finally:
        os.close(fd)


def signature(info):
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns, info.st_mode)


@contextmanager
def regular(path, expected=None):
    path = clean(path)
    check_path(path)
    with directory(path.parent) as parent:
        fd = os.open(path.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
        with os.fdopen(fd, "rb") as stream:
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
                raise ValueError(tr("需要单个普通 JSONL 文件"))
            if expected and signature(info) != signature(expected):
                raise ValueError(tr("源文件已改变，请重新预览"))
            yield stream
            if signature(info) != signature(os.fstat(fd)):
                raise ValueError(tr("源文件已改变，请重新预览"))


def verify_directory(path, fd):
    with directory(path) as current:
        if not os.path.samestat(os.fstat(current), os.fstat(fd)):
            raise ValueError(tr("目标路径已变化，请重新确认。"))


@contextmanager
def output(path):
    path = clean(path)
    fresh(path)
    with directory(path.parent, create=True) as parent:
        name = ".bridge-" + uuid.uuid4().hex
        fd = os.open(name, os.O_CREAT | os.O_WRONLY | os.O_EXCL, 0o600, dir_fd=parent)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                yield f
                f.flush()
                os.fsync(f.fileno())
                verify_directory(path.parent, parent)
                if not os.path.samestat(os.fstat(f.fileno()), os.stat(name, dir_fd=parent, follow_symlinks=False)):
                    raise ValueError(tr("目标路径已变化，请重新确认。"))
                os.link(name, path.name, src_dir_fd=parent, dst_dir_fd=parent, follow_symlinks=False)
        finally:
            os.unlink(name, dir_fd=parent)


def publish_dir(src, dst, parent=None):
    # 普通 rename 可以替换已有空目录。使用平台的禁止替换标志。
    lib = ctypes.CDLL(None, use_errno=True)
    a, b = os.fsencode(src), os.fsencode(dst)
    if sys.platform == "darwin":
        fd = -2 if parent is None else parent  # AT_FDCWD on Darwin
        rc = lib.renameatx_np(fd, a, fd, b, 4)  # RENAME_EXCL
    elif sys.platform.startswith("linux") and hasattr(lib, "renameat2"):
        fd = -100 if parent is None else parent
        rc = lib.renameat2(fd, a, fd, b, 1)  # RENAME_NOREPLACE
    else:
        raise ValueError(tr("当前系统不支持安全的排他目录发布"))
    if rc:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(dst))


PLUGIN = {"plugins", ".plugins", ".claude-plugin", ".codex-plugin", ".agents-plugin",
          "plugin.json", "marketplace.json", "installed_plugins.json", ".system"}


def guard(path):
    check_path(path)
    if any(p.name.lower() == "synced" and p.parent.name.lower() == "skills" for p in (path, *path.parents)):
        raise ValueError(tr("同步缓存仅供查看，不能作为迁移目录"))
    if any(p.lower() == "skills-cursor" or p.lower() in PLUGIN for p in path.parts):
        raise ValueError(tr("不支持插件、插件缓存或内置系统 Skill"))
    guard_manifests(path)


def guard_manifests(path):
    for p in (path, *path.parents):
        if any((p / name).exists() for name in (".claude-plugin", ".codex-plugin", ".agents-plugin", "plugin.json")):
            raise ValueError(tr("不从插件目录读写 Skill"))


def inventory(src, dst):
    guard(src)
    guard(dst)
    fresh(dst)
    if src == dst or src in dst.parents or dst in src.parents:
        raise ValueError(tr("Skill 来源和目标不可嵌套"))
    return resources(src)


SENSITIVE_NAMES = {".git", ".mcp.json", "hooks.json", "auth.json", "credentials.json",
                   ".ssh", ".aws", ".gnupg", ".npmrc", ".netrc", "id_ed25519", "id_rsa",
                   "secrets.json", "secrets.plist"}
SENSITIVE_SUFFIXES = (".pem", ".key", ".p8", ".p12", ".pfx", ".keychain-db")
MAX_SKILL_FILE = 32 * 1024 * 1024
MAX_SKILL_TOTAL = 128 * 1024 * 1024


def resources(src):
    guard(src)
    if not (src / "SKILL.md").is_file() or (src / "SKILL.md").is_symlink():
        raise ValueError(tr("需要独立 Skill 目录和普通文件 SKILL.md"))
    items = []
    total = 0

    def walk(directory):
        nonlocal total
        if len(directory.relative_to(src).parts) > 32:
            raise ValueError(tr("Skill 目录过深或文件过多"))
        for path in directory.iterdir():
            if len(items) >= 10000:
                raise ValueError(tr("Skill 目录过深或文件过多"))
            name = path.name.lower()
            info = path.lstat()
            if (name in PLUGIN or name in SENSITIVE_NAMES or name.startswith(".env")
                    or name.endswith(SENSITIVE_SUFFIXES)):
                raise ValueError(tr("发现插件、版本库或敏感文件，已拒绝整个 Skill ") + str(path))
            if stat.S_ISDIR(info.st_mode):
                items.append((path.relative_to(src), info))
                walk(path)
            elif stat.S_ISREG(info.st_mode) and info.st_nlink == 1:
                total += info.st_size
                if info.st_size > MAX_SKILL_FILE or total > MAX_SKILL_TOTAL:
                    raise ValueError(tr("Skill 超过限制，单文件最大 32 MiB，总计最大 128 MiB。"))
                if not os.access(path, os.R_OK):
                    raise PermissionError(str(path))
                items.append((path.relative_to(src), info))
            else:
                raise ValueError(tr("Skill 包含链接或特殊文件 ") + str(path))
    walk(src)
    return sorted(items, key=lambda item: item[0].parts)


def copy_skill(src, dst, items, digests):
    """Use a private staging tree. Only publish fully verified bytes."""
    dst = clean(dst)
    with directory(dst.parent, create=True) as parent:
        name = ".bridge-" + uuid.uuid4().hex
        os.mkdir(name, 0o700, dir_fd=parent)
        stage = dst.parent / name
        created = []
        published = False
        try:
            with directory(Path(name), anchor=parent) as stage_fd:
                for rel, info in items:
                    with directory(rel.parent, anchor=stage_fd) as folder:
                        if stat.S_ISDIR(info.st_mode):
                            os.mkdir(rel.name, 0o700, dir_fd=folder)
                            created.append((rel, True))
                            continue
                        with regular(src / rel, info) as reader:
                            out = os.open(rel.name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=folder)
                            created.append((rel, False))
                            with os.fdopen(out, "wb") as writer:
                                remaining = info.st_size
                                digest = hashlib.sha256()
                                while remaining:
                                    chunk = reader.read(min(remaining, 1 << 20))
                                    if not chunk:
                                        raise ValueError(tr("源文件已改变，请重新预览"))
                                    digest.update(chunk)
                                    writer.write(chunk)
                                    remaining -= len(chunk)
                                if reader.read(1) or digests.get(rel) != digest.hexdigest():
                                    raise ValueError(tr("源文件已改变，请重新预览"))
                                os.fchmod(out, 0o700 if info.st_mode & 0o111 else 0o600)
                verify_directory(dst.parent, parent)
                verify_directory(stage, stage_fd)
                publish_dir(name, dst.name, parent)
                published = True
        finally:
            if not published:
                for rel, is_dir in reversed(created):
                    with directory(Path(name) / rel.parent, anchor=parent) as folder:
                        (os.rmdir if is_dir else os.unlink)(rel.name, dir_fd=folder)
                os.rmdir(name, dir_fd=parent)
