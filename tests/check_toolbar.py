"""Check 950 pt and 1200 pt action captures from --verify-targets."""
from pathlib import Path
from itertools import groupby
import sys
from PIL import Image, ImageChops


def check(path):
    with Image.open(path) as src:
        width = 1200 if path.stem == "skills-codex" else 950
        scale = src.width // width
        assert scale in (1, 2) and src.width == width * scale
        top = src.convert("RGB").crop((0, 0, src.width, 54 * scale))
    background = Image.new("RGB", top.size, top.getpixel((0, 0)))
    mask = ImageChops.difference(top, background).convert("L").point(lambda n: 255 if n > 5 else 0)
    columns = (bool(mask.crop((x, 0, x + 1, mask.height)).getbbox()) for x in range(mask.width))
    runs = [(occupied, len(list(group))/scale) for occupied, group in groupby(columns)]
    # The rightmost wide solid region is the blue primary button.
    primary = max(i for i, (occupied, length) in enumerate(runs) if occupied and length > 100)
    gap = runs[primary - 1][1]
    assert gap >= 14 and runs[primary + 1][1] >= 10, (path.name, runs)
    assert any(on for on, _ in runs[primary + 2:]), path.name
    if path.stem.startswith("skills"):
        assert sum(on and 179 <= size <= 182 for on, size in runs[:primary]) == 2, path.name
    assert path.with_name(path.stem + "-review.png").exists()
    print(path.stem, "route gap", gap, "secondary gap", runs[primary + 1][1])


if __name__ == "__main__":
    for name in ("session-claude", "session-codex", "session-en-claude", "skills-claude", "skills-codex",
                 *("skills-en-" + key for key in ("codex", "claude", "opencode", "grok", "pi", "antigravity"))):
        check(Path(sys.argv[1]) / (name + ".png"))
