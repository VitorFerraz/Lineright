#!/usr/bin/env python3
"""Writes the .DS_Store that gives the disk image its window: paper background, the app on the left and
Applications on the right. Written by hand so the build needs no Finder scripting and no extra packages.

    dmg-layout.py <folder>/.DS_Store
"""
import plistlib
import struct
import sys

WINDOW = "{{240, 180}, {560, 340}}"
PAPER = (0xFA / 255, 0xF7 / 255, 0xF2 / 255)
ICONS = {"Applications": (410, 150), "Lineright.app": (150, 150)}


def blob(name, code, data):
    return name, code, b"blob" + struct.pack(">I", len(data)) + data


records = [
    blob(".", b"bwsp", plistlib.dumps({
        "WindowBounds": WINDOW, "ShowSidebar": False, "ContainerShowSidebar": False, "ShowToolbar": False,
        "ShowStatusBar": False, "ShowPathbar": False, "ShowTabView": False, "PreviewPaneVisibility": False,
    }, fmt=plistlib.FMT_BINARY)),
    blob(".", b"icvp", plistlib.dumps({
        "viewOptionsVersion": 1, "backgroundType": 1, "backgroundColorRed": PAPER[0], "backgroundColorGreen": PAPER[1],
        "backgroundColorBlue": PAPER[2], "iconSize": 112.0, "textSize": 13.0, "labelOnBottom": True, "arrangeBy": "none",
        "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0, "scrollPositionX": 0.0, "scrollPositionY": 0.0,
        "showIconPreview": True, "showItemInfo": False,
    }, fmt=plistlib.FMT_BINARY)),
    (".", b"vSrn", b"long" + struct.pack(">I", 1)),
    (".", b"vstl", b"type" + b"icnv"),
]
records += [blob(n, b"Iloc", struct.pack(">IIII", x, y, 0xFFFFFFFF, 0xFFFF0000)) for n, (x, y) in ICONS.items()]

# One B-tree leaf holds everything. Offsets below count from byte 4 of the file; an address is the
# offset plus the power of two of the block's size.
leaf = struct.pack(">II", 0, len(records))
for name, code, value in records:
    leaf += struct.pack(">I", len(name)) + name.encode("utf-16-be") + code + value
assert len(leaf) <= 0x1000

tree = struct.pack(">IIIII", 2, 0, len(records), 1, 0x1000)
blocks = [0x800 | 11, 0x20 | 5, 0x1000 | 12]  # allocator info, tree header, leaf
info = struct.pack(">II", len(blocks), 0) + struct.pack(">256I", *blocks, *[0] * (256 - len(blocks)))
info += struct.pack(">IB4sI", 1, 4, b"DSDB", 1)
for power in range(32):
    free = [1 << power] if 6 <= power <= 10 or 13 <= power <= 30 else []
    info += struct.pack(f">I{len(free)}I", len(free), *free)

data = bytearray(4 + 0x2000)
for offset, content in [(0, b"\0\0\0\1"),
                        (4, b"Bud1" + struct.pack(">III", 0x800, 0x800, 0x800) + bytes(16)),
                        (4 + 0x20, tree), (4 + 0x800, info), (4 + 0x1000, leaf)]:
    data[offset:offset + len(content)] = content
with open(sys.argv[1], "wb") as f:
    f.write(data)
