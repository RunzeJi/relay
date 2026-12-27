"""Assemble the PNG resolutions of the native icon into an ICNS container."""
import struct
import sys
from pathlib import Path


def clean_png(png):
    # Keep encoded pixels and standard colour information, not device metadata.
    data = bytearray(png[:8])
    offset = 8
    while offset < len(png):
        length = int.from_bytes(png[offset:offset + 4], "big") + 12
        kind = png[offset + 4:offset + 8]
        if kind in (b"IHDR", b"PLTE", b"tRNS", b"sRGB", b"cHRM", b"gAMA", b"IDAT", b"IEND"):
            data.extend(png[offset:offset + length])
        offset += length
    return bytes(data)


source, dest = map(Path, sys.argv[1:])
data = b""
for size, codes in [(16, ("icp4", "ic11")), (32, ("icp5", "ic12")), (128, ("ic07", "ic13")),
                    (256, ("ic08", "ic14")), (512, ("ic09", "ic10"))]:
    for suffix, code in zip(("", "@2x"), codes):
        png = (source / f"icon_{size}x{size}{suffix}.png").read_bytes()
        png = clean_png(png)
        data += struct.pack(">4sI", code.encode(), len(png) + 8) + png
dest.write_bytes(struct.pack(">4sI", b"icns", len(data) + 8) + data)
