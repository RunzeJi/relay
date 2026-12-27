"""Shared UI, CLI and handoff strings. Never translate transcript text or paths."""
import json
from pathlib import Path

EN = json.loads(Path(__file__).with_name("en.json").read_text(encoding="utf-8"))
lang = "zh-Hans"


def tr(s):
    return EN.get(s, s) if lang == "en" else s
