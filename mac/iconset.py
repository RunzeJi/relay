"""Assemble the PNG resolutions of the native icon into an ICNS container."""
import struct
import sys
from pathlib import Path

source, dest = map(Path, sys.argv[1:])
data = b""
for size, codes in [(16, ("icp4", "ic11")), (32, ("icp5", "ic12")), (128, ("ic07", "ic13")),
                    (256, ("ic08", "ic14")), (512, ("ic09", "ic10"))]:
    for suffix, code in zip(("", "@2x"), codes):
        png = (source / f"icon_{size}x{size}{suffix}.png").read_bytes()
        data += struct.pack(">4sI", code.encode(), len(png) + 8) + png
dest.write_bytes(struct.pack(">4sI", b"icns", len(data) + 8) + data)
