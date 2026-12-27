"""Compare --verify-hover demo captures. Pass the output directory as argv[1]."""
import sys
from pathlib import Path

from PIL import Image, ImageChops


def check(folder, width):
    def capture(state):
        with Image.open(folder / f"preview-{width}-{state}.png") as image:
            return image.convert("RGB")

    baseline = capture("default")
    scale = baseline.width / width
    for state, top in [("user", 163), ("assistant", 224), ("exit", None)]:
        current = capture(state)
        assert current.size == baseline.size
        box = ImageChops.difference(baseline, current).getbbox()
        if top is None:
            assert box is None, (width, state, box)
        else:
            assert box, (width, state, "no timestamp")
            left, y, right, bottom = [v / scale for v in box]
            assert top <= y < bottom <= top + 44, box
            assert 0 < right - left < 58 and right <= width - 28, box
            if state == "user":
                assert left >= width - 86, box
            else:
                assert right < width - 86, box
        print(width, state, box)


if __name__ == "__main__":
    for size in (1350, 950):
        check(Path(sys.argv[1]), size)
