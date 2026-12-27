"""Read one local, allowlisted file without resolving symlinks or rendering HTML."""
import codecs
import hashlib
import os
from pathlib import Path
import stat

import history
import storage
from l10n import tr

LIMIT = 512 * 1024


def describe(src):
    items = storage.resources(src)
    identity = [(str(path), info.st_dev, info.st_ino, info.st_mtime_ns, info.st_size, info.st_mode)
                for path, info in items]
    return items, hashlib.sha256(repr(identity).encode()).hexdigest()


def read(src, items, relative):
    path = Path(relative)
    expected = dict(items).get(path)
    if (not expected or not stat.S_ISREG(expected.st_mode) or path.is_absolute()
            or ".." in path.parts or str(path) != relative):
        raise ValueError(tr("该文件不在 Skill 资源清单中。"))
    directory_flags = os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY
    fd = os.open(src, directory_flags)
    try:
        for component in path.parts[:-1]:
            child = os.open(component, directory_flags, dir_fd=fd)
            os.close(fd)
            fd = child
        file_fd = os.open(path.name, os.O_NOFOLLOW | os.O_RDONLY | os.O_NONBLOCK, dir_fd=fd)
        with os.fdopen(file_fd, "rb") as f:
            actual = os.fstat(file_fd)
            if (not os.path.samestat(expected, actual) or actual.st_nlink != 1
                    or actual.st_mtime_ns != expected.st_mtime_ns):
                raise ValueError(tr("源文件已改变，请重新预览"))
            data = f.read(LIMIT + 1)
    finally:
        os.close(fd)
    truncated = len(data) > LIMIT
    try:
        text = codecs.getincrementaldecoder("utf-8-sig")().decode(data[:LIMIT], final=not truncated)
    except UnicodeDecodeError:
        return dict(binary=True)
    if "\x00" in text:
        return dict(binary=True)
    safe = history.CONTROL.sub("", text)
    return dict(doc=history.SECRET.sub(tr("[已遮盖]"), safe), truncated=truncated)
