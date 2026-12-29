"""Static local capability registry. Discovery never launches a client."""
import json
from pathlib import Path
import os
import plistlib
import stat

CLIENTS = {c["id"]: c for c in json.loads(Path(__file__).with_name("clients.json").read_bytes())}
APP_IDS = {
    "codex": ("Codex", {"com.openai.codex"}),
    "opencode": ("OpenCode", {"ai.opencode.desktop", "ai.opencode.desktop.beta"}),
    "antigravity": ("Antigravity", {"com.google.antigravity", "com.google.antigravity.ide"}),
    "grok": ("Grok Build", {"com.todesktop.230313mzl4w4u92"}),
}
PACKAGES = {"pi": ("@earendil-works/pi-coding-agent", "@mariozechner/pi-coding-agent"),
            "codex": ("@openai/codex",), "claude": ("@anthropic-ai/claude-code",),
            "opencode": ("opencode-ai",)}
RANK = {"installed": 0, "data": 1, "uncertain": 2, "missing": 3}


def primary(client, home, env):
    spec = CLIENTS[client]
    configured = env.get(spec["env"]) if spec["env"] else None
    if configured and Path(configured).is_absolute():
        return Path(configured) / "skills"
    if client == "opencode" and env.get("XDG_CONFIG_HOME", "").startswith("/"):
        return Path(env["XDG_CONFIG_HOME"]) / "opencode/skills"
    return home / spec["roots"][0]


def bins(home, search):
    for name in (".local/bin", ".opencode/bin", ".bun/bin", ".npm-global/bin", ".local/share/pnpm",
                 ".pi/bin", ".grok/bin", ".antigravity/bin", ".local/share/agy/bin"):
        yield home / name
    for path in search[:40]:
        if path and Path(path).is_absolute():
            yield Path(path)
    for parent in (".nvm/versions/node", ".local/share/mise/installs/node"):
        try:
            with os.scandir(home / parent) as nodes:
                for i, node in enumerate(nodes):
                    if i >= 12:
                        break
                    yield Path(node.path) / "bin"
        except OSError:
            pass


def executable(path):
    try:
        return path.is_file() and os.access(path, os.X_OK)
    except OSError:
        return False


def app_match(client, path):
    try:
        info = path / "Contents/Info.plist"
        if not stat.S_ISREG(info.lstat().st_mode) or info.stat().st_size > 1024 * 1024:
            return False
        with info.open("rb") as stream:
            metadata = plistlib.loads(stream.read(1024 * 1024))
        if not isinstance(metadata, dict):
            return False
        name, ids = APP_IDS[client]
        binary = metadata.get("CFBundleExecutable", "")
        if not isinstance(binary, str) or "/" in binary or not executable(path/"Contents/MacOS"/binary):
            return False
        if metadata.get("CFBundleIdentifier", "").lower() not in ids:
            return False
        if client == "grok":
            return (binary in ("Cursor", "Grok Build") and
                    executable(path / "Contents/Resources/app/bin/grok-build"))
        return metadata.get("CFBundleName") == name or binary == name
    except (ValueError, OSError, AttributeError, plistlib.InvalidFileException):
        return False


def command_match(client, binary, home):
    try:
        real = binary.resolve(strict=True)
        loc = str(real)
        if any("/" + pkg + "/" in loc for pkg in PACKAGES.get(client, ())):
            return True
        if client == "pi":
            return False  # A plain 'pi' can also be an unrelated math utility.
        if client == "grok":
            return real.name == "grok-build" and "/Grok Build.app/Contents/Resources/app/bin/" in loc
        if client == "antigravity":
            return "/Antigravity.app/Contents/" in loc or "/.antigravity/" in loc or "/.gemini/antigravity-cli/" in loc
        if client == "claude" and str(home / ".local/share/claude/versions") + "/" in loc:
            return True
        if client == "codex" and "/.codex/packages/standalone/" in loc:
            return True
        if client == "opencode" and real == home.resolve() / ".opencode/bin/opencode":
            return True
        return any(marker in loc for marker in ("/Cellar/" + client + "/", "/Caskroom/" + client + "/"))
    except (OSError, RuntimeError):
        return False


def detect(home, search=(), applications=(), configured=None):
    folders = list(dict.fromkeys(bins(home, search)))
    found = []
    for client, spec in CLIENTS.items():
        verified, candidates = [], []
        if client in APP_IDS:
            for directory in applications:
                app = Path(directory) / (APP_IDS[client][0] + ".app")
                if app.is_dir():
                    (verified if app_match(client, app) else candidates).append(app)
        for folder in folders:
            for name in spec["commands"]:
                binary = folder / name
                if executable(binary):
                    (verified if command_match(client, binary, home) else candidates).append(binary)
        data = [home / path for path in spec["data"] if (home / path).is_dir()]
        data += [Path(path) for path in (configured or {}).get(client, []) if Path(path).is_dir()]
        state = "installed" if verified else "uncertain" if candidates else "data" if data else "missing"
        evidence = verified or candidates or data
        found.append(dict(id=client, state=state, evidence=str(evidence[0]) if evidence else ""))
    return sorted(found, key=lambda x: RANK[x["state"]])
