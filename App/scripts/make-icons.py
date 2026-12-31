#!/usr/bin/env python3
"""Turns ../design/icons/*.svg (Lucide, ISC) into Sources/Lineright/IconShapes.swift.

Every element becomes one path string with absolute M, L, C and Z only, on the 24-point grid.
Run from anywhere: python3 scripts/make-icons.py
"""
import math
import re
import xml.etree.ElementTree as ET
from pathlib import Path

APP = Path(__file__).resolve().parent.parent
SOURCE = APP.parent / "design" / "icons"
TARGET = APP / "Sources" / "Lineright" / "IconShapes.swift"
COUNTS = {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4, "Q": 4, "A": 7, "Z": 0}


def tokens(d):
    """Splits path data into (command, numbers). Arc flags may be packed: 'a1 1 0 011 1'."""
    out, i, command = [], 0, None
    number = re.compile(r"[\s,]*([-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?)")
    flag = re.compile(r"[\s,]*([01])")
    while True:
        while i < len(d) and d[i] in " ,\n\t":
            i += 1
        if i >= len(d):
            return out
        if d[i].isalpha():
            command, i = d[i], i + 1
        elif command in "Mm":
            command = "L" if command == "M" else "l"  # extra pairs after a move are lines
        values = []
        for n in range(COUNTS[command.upper()]):
            m = (flag if command in "Aa" and n in (3, 4) else number).match(d, i)
            values.append(float(m.group(1)))
            i = m.end()
        out.append((command, values))


def arc(x0, y0, rx, ry, turn, large, sweep, x, y):
    """SVG elliptical arc to cubic curves (SVG 1.1 appendix F.6)."""
    if rx == 0 or ry == 0 or (x0, y0) == (x, y):
        return [("L", [x, y])]
    phi = math.radians(turn)
    cos, sin = math.cos(phi), math.sin(phi)
    dx, dy = (x0 - x) / 2, (y0 - y) / 2
    px, py = cos * dx + sin * dy, -sin * dx + cos * dy
    rx, ry = abs(rx), abs(ry)
    scale = math.sqrt(max(1, px**2 / rx**2 + py**2 / ry**2))
    rx, ry = rx * scale, ry * scale
    under = max(0, (rx * ry) ** 2 - (rx * py) ** 2 - (ry * px) ** 2) / ((rx * py) ** 2 + (ry * px) ** 2)
    k = math.sqrt(under) * (1 if large != sweep else -1)
    qx, qy = k * rx * py / ry, -k * ry * px / rx
    cx, cy = cos * qx - sin * qy + (x0 + x) / 2, sin * qx + cos * qy + (y0 + y) / 2
    start = math.atan2((py - qy) / ry, (px - qx) / rx)
    delta = math.atan2((-py - qy) / ry, (-px - qx) / rx) - start
    if sweep and delta < 0:
        delta += 2 * math.pi
    elif not sweep and delta > 0:
        delta -= 2 * math.pi
    parts = max(1, math.ceil(abs(delta) / (math.pi / 2) - 1e-9))
    step = delta / parts
    t = 4 / 3 * math.tan(step / 4)

    def point(ux, uy):
        return [cx + cos * rx * ux - sin * ry * uy, cy + sin * rx * ux + cos * ry * uy]

    curves = []
    for n in range(parts):
        a, b = start + n * step, start + (n + 1) * step
        curves.append(("C", point(math.cos(a) - t * math.sin(a), math.sin(a) + t * math.cos(a))
                       + point(math.cos(b) + t * math.sin(b), math.sin(b) - t * math.cos(b))
                       + point(math.cos(b), math.sin(b))))
    return curves


def absolute(d):
    x = y = sx = sy = 0.0
    last = None  # second control point of the previous cubic, for S
    out = []
    for command, v in tokens(d):
        c, rel = command.upper(), command.islower()
        ox, oy = (x, y) if rel else (0, 0)
        control = None
        if c == "Z":
            out.append(("Z", []))
            x, y = sx, sy
        elif c in "ML":
            x, y = v[0] + ox, v[1] + oy
            if c == "M":
                sx, sy = x, y
            out.append((c, [x, y]))
        elif c == "H":
            x = v[0] + ox
            out.append(("L", [x, y]))
        elif c == "V":
            y = v[0] + oy
            out.append(("L", [x, y]))
        elif c == "A":
            nx, ny = v[5] + ox, v[6] + oy
            out += arc(x, y, v[0], v[1], v[2], bool(v[3]), bool(v[4]), nx, ny)
            x, y = nx, ny
        elif c in "CS":
            p = [n + (ox if i % 2 == 0 else oy) for i, n in enumerate(v)]
            if c == "S":
                p = ([2 * x - last[0], 2 * y - last[1]] if last else [x, y]) + p
            out.append(("C", p))
            control, (x, y) = (p[2], p[3]), p[4:]
        else:
            raise ValueError(f"unsupported command {command}")
        last = control
    return out


def outline(element):
    tag = element.tag.split("}")[-1]
    g = lambda name, default=0: float(element.get(name, default))
    if tag == "path":
        return element.get("d")
    if tag == "line":
        return f"M{g('x1')} {g('y1')}L{g('x2')} {g('y2')}"
    if tag == "circle":
        r = g("r")
        return f"M{g('cx') + r} {g('cy')}a{r} {r} 0 1 1 {-2 * r} 0a{r} {r} 0 1 1 {2 * r} 0Z"
    if tag == "rect":
        x, y, w, h, r = g("x"), g("y"), g("width"), g("height"), g("rx")
        corner = f"a{r} {r} 0 0 1"
        return (f"M{x + r} {y}h{w - 2 * r}{corner} {r} {r}v{h - 2 * r}{corner} {-r} {r}"
                f"h{-(w - 2 * r)}{corner} {-r} {-r}v{-(h - 2 * r)}{corner} {r} {-r}Z")
    raise ValueError(f"unsupported element {tag}")


def text(commands):
    number = lambda n: f"{n:.3f}".rstrip("0").rstrip(".").replace("-0", "0") if abs(n) < 5e-4 else f"{n:.3f}".rstrip("0").rstrip(".")
    return " ".join(" ".join([c, *map(number, v)]) for c, v in commands)


lines = ["// Generated by scripts/make-icons.py from ../design/icons. Do not edit.",
         "// Shapes: Lucide 1.87.0, ISC license, see ../design/icons/LICENSE.", "",
         "extension Icon {", "    /// One string per SVG element, in file order: absolute M, L, C, Z on a 24-point grid.",
         "    var outlines: [String] {", "        switch self {"]
for file in sorted(SOURCE.glob("*.svg")):
    name = re.sub(r"-(.)", lambda m: m.group(1).upper(), file.stem)
    shapes = [text(absolute(outline(e))) for e in ET.parse(file).getroot()]
    lines += [f"        case .{name}: return ["] + [f'            "{s}",' for s in shapes] + ["        ]"]
lines += ["        }", "    }", "}", ""]
TARGET.write_text("\n".join(lines))
print(f"{TARGET.relative_to(APP)}: {sum('case .' in l for l in lines)} icons")
