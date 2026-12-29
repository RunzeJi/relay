"""只向本地客户端提供合成的 JSONL，不发送会话输入。适用于 macOS 和 POSIX PTY。"""
import fcntl
import json
import os
from pathlib import Path
import pty
import re
import select
import shutil
import signal
import struct
import subprocess
import tempfile
import termios
import time

ROOT = Path(__file__).resolve().parents[1]
TOKENS = ["BRIDGE_Q1", "BRIDGE_A1", "BRIDGE_Q2", "BRIDGE_A2"]
LOCAL = "http://127.0.0.1:1"


def setup(base):
    home = base / "home"
    project = base / "project_a.b"
    codex, claude = home / ".codex", home / ".claude"
    for path in [project, codex, claude]:
        path.mkdir(parents=True)
    env = dict(HOME=str(home), CODEX_HOME=str(codex), CLAUDE_CONFIG_DIR=str(claude),
               PATH="/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin", LANG="en_US.UTF-8",
               TERM="xterm-256color", OPENAI_BASE_URL=LOCAL + "/v1",
               OPENAI_API_KEY="sk-dummy-local-test", CODEX_DISABLE_UPDATE_CHECK="1",
               ANTHROPIC_BASE_URL=LOCAL, ANTHROPIC_AUTH_TOKEN="dummy-local-test",
               CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1", DISABLE_AUTOUPDATER="1",
               DISABLE_TELEMETRY="1", DISABLE_ERROR_REPORTING="1",
               NO_PROXY="127.0.0.1", HTTPS_PROXY=LOCAL, HTTP_PROXY=LOCAL)
    (codex / "auth.json").write_text(json.dumps({"OPENAI_API_KEY": env["OPENAI_API_KEY"]}))
    (codex / "config.toml").write_text(f"[projects.'{project}']\ntrust_level = \"trusted\"\n")
    settings = dict(hasCompletedOnboarding=True, theme="dark",
                    projects={str(project): dict(hasTrustDialogAccepted=True)})
    (claude / ".claude.json").write_text(json.dumps(settings))
    return project, env


def install(project, env, src, dst):
    example = ROOT / "examples" / (src + ".jsonl")
    bundle = project.parent / (src + ".jsonl")
    subprocess.check_output([str(ROOT / "bridge"), "export", example, "-o", bundle], env=env)
    return bring(project, env, bundle, dst)


def bring(project, env, path, dst):
    receipt = subprocess.check_output([str(ROOT / "bridge"), "import", path, "--to", dst,
                                       "--project", project, "--apply"], env=env, text=True)
    return re.search(r"会话 ID (ses_\w+|[0-9a-f-]{36})", receipt).group(1)


def opencode(project, env):
    """Bring both formats into the installed OpenCode, read them back, then take them out again."""
    binary = Path.home() / ".opencode/bin/opencode"
    if not binary.exists():
        print("OpenCode 未安装，跳过")
        return
    home = Path(env["HOME"])
    # A copy-on-write clone keeps the real installation and its data out of reach.
    target = home / ".opencode/bin/opencode"
    target.parent.mkdir(parents=True)
    subprocess.check_call(["/bin/cp", "-c", binary, target])
    offline = dict(env, OPENCODE_DISABLE_AUTOUPDATE="1", OPENCODE_DISABLE_MODELS_FETCH="1")
    for src in ("codex", "claude"):
        sid = bring(project, env, project.parent / (src + ".jsonl"), "opencode")
        out = subprocess.check_output([target, "session", "export", "--standalone", sid], cwd=project, env=offline, timeout=30)
        messages = json.loads(out)["messages"]
        actual = [(m["type"], (m.get("text") or m["content"][0]["text"]).split()[0]) for m in messages]
        if actual != list(zip(["user", "assistant"] * 2, TOKENS)):
            raise RuntimeError("OpenCode 轮次、角色或文本不符")
        listed = json.loads(subprocess.check_output([target, "session", "list", "--standalone", "--format", "json"], cwd=project, env=offline, timeout=30))
        if sid not in [s["id"] for s in listed]:
            raise RuntimeError("OpenCode 列表缺少新会话")
        print("opencode", src, actual, flush=True)
    path = home / ".local/share/opencode/opencode.db" / sid
    for dst in ("codex", "claude"):
        binary = shutil.which(dst)
        new = bring(project, env, path, dst)
        terminal(binary, dst, new, project, env)
        if dst == "codex":
            rpc(binary, new, project, env)


def terminal(binary, name, sid, cwd, env):
    args = (["--bare", "--strict-mcp-config", "--resume", sid] if name == "claude"
            else ["resume", "--no-daemon", "--no-alt-screen", sid])
    pid, fd = pty.fork()
    if not pid:
        os.chdir(cwd)
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 48, 140, 0, 0))
        os.execve(binary, [binary] + args, env)
    buf = b""
    until = time.monotonic() + 30
    try:
        while time.monotonic() < until:
            if not select.select([fd], [], [], 0.25)[0]:
                continue
            try:
                block = os.read(fd, 32768)
            except OSError:
                break
            if not block:
                break
            buf += block
            # 仅应答终端设备查询，不输入提示、回车或确认。
            if b"\x1b[6n" in block:
                os.write(fd, b"\x1b[1;1R")
            if b"\x1b[c" in block:
                os.write(fd, b"\x1b[?1;2c")
            if b"BRIDGE_A2" in buf:
                break
    finally:
        os.close(fd)
        if not os.waitpid(pid, os.WNOHANG)[0]:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)
    screen = re.sub(r"\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\a]*?\a|.)", "", buf.decode(errors="ignore"))
    markers = "❯⏺" if name == "claude" else "›•"
    hits = re.findall("([" + markers + r"])\s*(BRIDGE_[QA][12])", screen)
    expected = list(zip(markers * 2, TOKENS))
    if hits[:4] != expected or "SYNTHETIC_" in screen:
        raise RuntimeError(f"{name} 未能验证四条角色标记，解析到 {hits[:4]}")
    print(name, "PTY", hits[:4], flush=True)


def rpc(binary, sid, cwd, env):
    proc = subprocess.Popen([binary, "app-server", "--stdio"], cwd=cwd, env=env,
                            stdin=-1, stdout=-1, stderr=subprocess.DEVNULL, text=True)

    def call(i, method, **params):
        req = dict(method=method, params=params)
        if i:
            req["id"] = i
        print(json.dumps(req), file=proc.stdin, flush=True)
        if i:
            for line in proc.stdout:
                reply = json.loads(line)
                if reply.get("id") == i:
                    if "error" in reply:
                        raise RuntimeError(method + " 返回错误")
                    return reply["result"]
            raise RuntimeError("app-server 已退出")

    def timeout(*_):
        raise TimeoutError("app-server 读取超时")

    signal.signal(signal.SIGALRM, timeout)
    signal.alarm(40)
    try:
        call(1, "initialize", clientInfo=dict(name="bridge_test", version="0.1"))
        call(None, "initialized")
        for i, method in enumerate(("thread/read", "thread/resume"), 2):
            args = {"includeTurns": True} if i == 2 else {}
            thread = call(i, method, threadId=sid, **args)["thread"]
            actual = []
            for turn in thread["turns"]:
                for item in turn["items"]:
                    t = item["type"]
                    value = item["content"][0]["text"] if t == "userMessage" else item["text"]
                    actual.append((t, value.split()[0]))
            if len(thread["turns"]) != 2 or actual != list(zip(["userMessage", "agentMessage"] * 2, TOKENS)):
                raise RuntimeError(method + " 轮次、角色或文本不符")
            print(method, actual)
        if sid not in [t["id"] for t in call(4, "thread/list")["data"]]:
            raise RuntimeError("thread/list 缺少新会话")
        print("thread/list OK")
    finally:
        signal.alarm(0)
        proc.kill()
        proc.wait()
        proc.stdin.close()
        proc.stdout.close()


def main():
    with tempfile.TemporaryDirectory(prefix="bridge-native-") as tmp:
        project, env = setup(Path(tmp).resolve())
        for src, dst in (("codex", "claude"), ("claude", "codex")):
            binary = shutil.which(dst)
            if not binary:
                raise RuntimeError("找不到 " + dst)
            sid = install(project, env, src, dst)
            terminal(binary, dst, sid, project, env)
            if dst == "codex":
                rpc(binary, sid, project, env)
        opencode(project, env)


if __name__ == "__main__":
    main()
