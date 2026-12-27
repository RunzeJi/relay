"""Read one local, allowlisted file without resolving symlinks or rendering HTML."""
import codecs
import hashlib
from pathlib import Path
import stat

import history
import storage
from l10n import tr

LIMIT = 512 * 1024


SCRIPT_TYPES = {".sh", ".bash", ".zsh", ".command", ".ps1", ".py", ".rb", ".pl", ".js", ".ts",
                ".mjs", ".cjs", ".swift", ".scpt", ".applescript", ".dylib", ".so"}


def decode(data):
    truncated = len(data) > LIMIT
    try:
        text = codecs.getincrementaldecoder("utf-8-sig")().decode(data[:LIMIT], final=not truncated)
    except UnicodeDecodeError:
        return dict(binary=True)
    if "\x00" in text:
        return dict(binary=True)
    safe = history.CONTROL.sub("", text)
    masked, count = history.SECRET.subn(tr("[已遮盖]"), safe)
    return dict(doc=masked, truncated=truncated, masked=bool(count))


def inspect_skill(src, items, relative="SKILL.md"):
    """Bind the displayed bytes, per-file flags and copy approval to one manifest."""
    wanted = Path(relative)
    if wanted.is_absolute() or ".." in wanted.parts or str(wanted) != relative:
        raise ValueError(tr("该文件不在 Skill 资源清单中。"))
    manifest, digests, risks, selected = [], {}, {}, None
    for rel, info in items:
        flags = []
        if stat.S_ISREG(info.st_mode):
            digest = hashlib.sha256()
            with storage.regular(src / rel, info) as stream:
                data = stream.read(min(info.st_size, LIMIT + 1))
                digest.update(data)
                remaining = info.st_size - len(data)
                while remaining:
                    block = stream.read(min(remaining, 1 << 20))
                    if not block:
                        raise ValueError(tr("源文件已改变，请重新预览"))
                    remaining -= len(block)
                    digest.update(block)
                if stream.read(1):
                    raise ValueError(tr("源文件已改变，请重新预览"))
            digests[rel] = digest.hexdigest()
            view = decode(data)
            if rel == wanted:
                selected = view
            if info.st_mode & 0o111 or rel.suffix.lower() in SCRIPT_TYPES or data.startswith(b"#!"):
                flags.append("script")
            if view.get("binary"):
                flags.append("binary")
            if info.st_size > LIMIT:
                flags.append("truncated")
            if view.get("masked"):
                flags.append("masked")
            if flags:
                risks[str(rel)] = flags
        manifest.append((str(rel), storage.signature(info), digests.get(rel)))
    if selected is None:
        raise ValueError(tr("该文件不在 Skill 资源清单中。"))
    return hashlib.sha256(repr(manifest).encode()).hexdigest(), digests, risks, selected
