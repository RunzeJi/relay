"""Check dark-mode PNGs from the release binary's --verify-layout run (Pillow)."""
from pathlib import Path
import sys

from PIL import Image


def check(folder, state, width, height):
    with Image.open(folder / f"layout-{state}.png") as im:
        scale = im.width / width
        assert scale in (1, 2) and im.height == height * scale, im.size
        # Measure the uninterrupted sidebar background below all list rows.
        row = im.crop((0, 3 * im.height // 4, im.width, 3 * im.height // 4 + 1))
        panel = [x for x, color in enumerate(row.getdata()) if color[:3] == (32, 33, 37)]
        assert panel, f"{state}: sidebar not found"
        left, span = panel[0] / scale, len(panel) / scale
        print(f"{state}: {width} × {height} pt, left {left:g} pt, sidebar {span:g} pt")
        assert left == 0 and abs(span - max(218, min(310, width * 0.22))) <= 1, state
        if state.startswith("pi") or state == "search":
            x0 = round((span + 2) * scale)
            area = im.crop((x0, im.height // 3, im.width, 3 * im.height // 4))
            bounds = area.convert("L").point(lambda v: 255 if v > 75 else 0).getbbox()
            assert bounds and abs(bounds[0] + bounds[2] - area.width) <= 6 * scale, state


if __name__ == "__main__":
    folder = Path(sys.argv[1])
    for name in ("start", "pi", "pi-1500", "return", "search", "cleared"):
        check(folder, name, 1500, 1030)
    for size in (950, 1160):
        check(folder, f"pi-{size}", size, 700)
