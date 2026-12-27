"""同目录暂存与排他发布，既有目标始终保持原状。"""
import l10n
from l10n import tr
import ctypes
import os
import shutil
import stat
import sys
import tempfile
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
def output(path):
    fresh(path)
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(dir=path.parent, prefix=".bridge-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            yield f
            f.flush()
            os.fsync(f.fileno())
        os.link(name, path)
    finally:
        os.unlink(name)


def publish_dir(src, dst):
    # 普通 rename 可以替换已有空目录。使用平台的禁止替换标志。
    lib = ctypes.CDLL(None, use_errno=True)
    a, b = os.fsencode(src), os.fsencode(dst)
    if sys.platform == "darwin":
        rc = lib.renamex_np(a, b, 4)  # RENAME_EXCL
    elif sys.platform.startswith("linux") and hasattr(lib, "renameat2"):
        rc = lib.renameat2(-100, a, -100, b, 1)  # RENAME_NOREPLACE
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


def resources(src):
    guard(src)
    if not (src / "SKILL.md").is_file() or (src / "SKILL.md").is_symlink():
        raise ValueError(tr("需要独立 Skill 目录和普通文件 SKILL.md"))
    items = []

    def walk(directory):
        if len(directory.relative_to(src).parts) > 32:
            raise ValueError(tr("Skill 目录过深或文件过多"))
        for path in directory.iterdir():
            if len(items) >= 10000:
                raise ValueError(tr("Skill 目录过深或文件过多"))
            name = path.name.lower()
            info = path.lstat()
            if name in PLUGIN or name in (".git", ".mcp.json", "hooks.json", "auth.json", "credentials.json") or name.startswith(".env") or name.endswith((".pem", ".key")):
                raise ValueError(tr("发现插件、版本库或敏感文件，已拒绝整个 Skill ") + str(path))
            if stat.S_ISDIR(info.st_mode):
                items.append((path.relative_to(src), info))
                walk(path)
            elif stat.S_ISREG(info.st_mode) and info.st_nlink == 1:
                if not os.access(path, os.R_OK):
                    raise PermissionError(str(path))
                items.append((path.relative_to(src), info))
            else:
                raise ValueError(tr("Skill 包含链接或特殊文件 ") + str(path))
    walk(src)
    return sorted(items, key=lambda item: item[0].parts)


def copy_skill(src, dst, items):
    dst.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(dir=dst.parent, prefix=".bridge-"))
    try:
        for rel, info in items:
            target = stage / rel
            if stat.S_ISDIR(info.st_mode):
                target.mkdir(mode=0o700)
                continue
            with os.fdopen(os.open(src / rel, os.O_RDONLY | os.O_NOFOLLOW), "rb") as reader:
                if not os.path.samestat(info, os.fstat(reader.fileno())):
                    raise ValueError(tr("源文件已改变，请重新预览"))
                with target.open("xb") as writer:
                    shutil.copyfileobj(reader, writer)
                if (target.stat().st_size, os.fstat(reader.fileno()).st_mtime_ns) != (info.st_size, info.st_mtime_ns):
                    raise ValueError(tr("源文件已改变，请重新预览"))
            target.chmod(0o700 if info.st_mode & 0o111 else 0o600)
        publish_dir(stage, dst)
    finally:
        if stage.exists():
            shutil.rmtree(stage)
