"""Source-only publication checks. Do not open links or run installation commands."""
from pathlib import Path
import re
import struct
import unittest

ROOT = Path(__file__).resolve().parents[1]


def png_info(path):
    data = path.read_bytes()
    assert data.startswith(b"\x89PNG\r\n\x1a\n")
    offset, kinds = 8, []
    while offset < len(data):
        n, kind = struct.unpack_from(">I4s", data, offset)
        kinds.append(kind)
        offset += n + 12
    assert offset == len(data) and kinds[-1] == b"IEND"
    return struct.unpack_from(">II", data, 16), set(kinds)


class DistributionTests(unittest.TestCase):
    def test_only_reviewed_assets(self):
        icons = list((ROOT/"mac/Artwork").glob("*.png"))
        self.assertEqual([p.name for p in icons], ["Relay.png"])
        brands = ROOT / "mac/Brands"
        self.assertEqual({p.stem for p in brands.glob("*.png")},
                         {"codex", "claude", "opencode", "pi", "grok", "antigravity"})
        self.assertIn("LobeHub", (brands/"LICENSE").read_text())
        self.assertIn("2.13.0", (brands/"SOURCES.txt").read_text())
        self.assertNotIn("systemSymbolName", (ROOT/"mac/Icon.swift").read_text())
        self.assertNotIn("HarnessWall", (ROOT/"mac/Guide.swift").read_text())
        assets = list((ROOT/"docs/images").glob("*.png"))
        self.assertEqual(len(assets), 9)
        for path in icons + assets:
            (width, height), chunks = png_info(path)
            self.assertFalse(chunks - {b"IHDR", b"PLTE", b"tRNS", b"IDAT", b"IEND", b"gAMA", b"sRGB", b"cHRM"})
            if path == icons[0]:
                self.assertEqual(width, height)
                self.assertGreaterEqual(width, 1024)

    def test_docs_local_links_and_notices(self):
        files = [ROOT/"README.md", ROOT/"README.zh-CN.md", ROOT/"SECURITY.md", *ROOT.glob("docs/*.md")]
        for p in files:
            for link in re.findall(r'(?:\]\(|(?:src|srcset)=")([^")]+)', p.read_text()):
                relative = link.partition("#")[0]
                if relative and "://" not in relative:
                    self.assertTrue((p.parent/relative).exists(), (p.name, relative))
        build = (ROOT/"build-app.sh").read_text()
        for name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
            self.assertTrue((ROOT/name).is_file())
            self.assertIn(name, build)
        self.assertIn("mac/Brands", build)
