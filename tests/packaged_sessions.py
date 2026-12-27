"""Offline PTY smoke test of the signed desktop converter using fresh client homes."""
import json
import shutil
import subprocess
import tempfile
from pathlib import Path

import native_smoke as smoke


def main():
    script = smoke.ROOT / "Relay.app/Contents/Resources/desktop.py"
    with tempfile.TemporaryDirectory(prefix="relay-native-") as tmp:
        project, env = smoke.setup(Path(tmp).resolve())
        home = Path(env["HOME"])
        for src, dst in (("codex", "claude"), ("claude", "codex")):
            args = dict(skill=False, source=src, project=str(project), root=str(home/("."+src)),
                        path=str(smoke.ROOT/"examples"/(src+".jsonl")), target=str(home/("."+dst)))

            def request(action, **kw):
                data = json.dumps(dict(args, action=action, **kw)).encode()
                result = json.loads(subprocess.check_output(
                    ["/usr/bin/python3", "-B", "-E", "-s", "-S", script], input=data, env=env))
                assert "error" not in result, result.get("error")
                return result

            preview = request("preview")
            args["token"] = preview["token"]
            plan = request("plan")
            saved = request("apply", approvedPath=plan["destination"], plannedID=plan["sid"],
                            plannedAt=plan["plannedAt"], accept=True)
            assert saved["saved"] == plan["destination"]
            args.update(source=dst, path=saved["saved"], target=args["root"], root=args["target"])
            read = request("preview")
            assert [(m["role"], m["text"]) for m in read["messages"]] == [
                (m["role"], m["text"]) for m in preview["messages"]]
            binary = shutil.which(dst)
            smoke.terminal(binary, dst, saved["sid"], project, env)
            if dst == "codex":
                smoke.rpc(binary, saved["sid"], project, env)


if __name__ == "__main__":
    main()
