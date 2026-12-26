#!/usr/bin/env python3
"""Prepare the flags Span needs from flag-icons.

Get https://registry.npmjs.org/flag-icons/-/flag-icons-7.10.0.tgz, then run:
    python3 -I Packaging/flags.py flag-icons-7.10.0.tgz

macOS draws SVG itself but misplaces reused shapes and clipping that come with a transform, and skips
markers. This writes those out in full. The pictures stay the same.
"""
import copy
import hashlib
import pathlib
import re
import sys
import tarfile
import xml.etree.ElementTree as ET

DIGEST = "c2d5c433157b9acc4b712559ad4333405f781d77be14925e787a8e5885d1872b"
OUT = pathlib.Path(__file__).resolve().parent.parent / "Sources/Shax/Artwork/Flags"
SVG = "{http://www.w3.org/2000/svg}"
HREF = "{http://www.w3.org/1999/xlink}href"
ET.register_namespace("", SVG[1:-1])
ET.register_namespace("xlink", HREF[1:-5])


def group(*children, **attributes):
    g = ET.Element(SVG + "g", {k.replace("_", "-"): v for k, v in attributes.items() if v})
    g.extend(children)
    return g


def without_ids(element):
    for e in element.iter():
        e.attrib.pop("id", None)
    return element


def expand(element, ids):
    """Replace each reused shape with a copy, innermost first."""
    for i, child in enumerate(list(element)):
        if child.tag == SVG + "use":
            target = ids[(child.get(HREF) or child.get("href"))[1:]]
            # The group lets a reused shape be a reuse itself.
            shape = without_ids(expand(group(copy.deepcopy(target)), ids))[0]
            x, y = child.get("x", "0"), child.get("y", "0")
            if (x, y) != ("0", "0"):
                shape = group(shape, transform=f"translate({x} {y})")
            style = {k: v for k, v in child.attrib.items() if k not in (HREF, "href", "x", "y", "width", "height")}
            replacement = group(shape)
            replacement.attrib.update(style)
            element[i] = replacement
        else:
            expand(child, ids)
    return element


def draw_markers(element, ids):
    """Put a copy of a path's marker at each of its points. These paths only use moves and straight lines."""
    for child in list(element):
        draw_markers(child, ids)
        name = child.attrib.pop("marker-mid", None)
        if not name:
            continue
        marker = ids[name[5:-1]]
        size = [float(marker.get(k)) for k in ("markerWidth", "markerHeight")]
        # A marker without a viewBox scales with the line, which is one unit wide here.
        assert not {"viewBox", "refX", "refY", "orient", "markerUnits"} & set(marker.attrib) and all(size)
        assert not child.get("stroke-width") and not child.get("transform")
        points = path_points(child.get("d"))
        shapes = [group(*[without_ids(copy.deepcopy(m)) for m in marker], transform=f"translate({x:g} {y:g})")
                  for x, y in points[1:-1]]
        i = list(element).index(child)
        element[i:i + 1] = [child, group(*shapes)]


def path_points(d):
    x = y = 0.0
    points = []
    for command, rest in re.findall(r"([a-zA-Z])([^a-zA-Z]*)", d):
        n = [float(v) for v in re.findall(r"-?(?:\d+\.?\d*|\.\d+)", rest)]
        if command in "Zz":
            points.append(points[0])
            continue
        assert command in "MmLlHhVv", command
        pairs = [(v, None) for v in n] if command in "HhVv" else list(zip(n[::2], n[1::2]))
        for a, b in pairs:
            if command in "Hh":
                x = a if command == "H" else x + a
            elif command in "Vv":
                y = a if command == "V" else y + a
            else:
                x, y = (a, b) if command.isupper() else (x + a, y + b)
            points.append((x, y))
    return points


def lift_transforms(element):
    """Move a clipped element's transform to a group around it."""
    for i, child in enumerate(list(element)):
        lift_transforms(child)
        if child.get("clip-path") and child.get("transform"):
            element[i] = group(child, transform=child.attrib.pop("transform"))


def prepare(data):
    root = ET.fromstring(data)
    ids = {e.get("id"): e for e in root.iter() if e.get("id")}
    draw_markers(root, ids)
    expand(root, ids)
    lift_transforms(root)
    # Only paint and clipping still need names.
    used = set(re.findall(r"url\(#([^)]+)\)|href=\"#([^\"]+)\"", ET.tostring(root, encoding="unicode")))
    used = {name for pair in used for name in pair if name}
    for parent in list(root.iter()):
        for child in list(parent):
            child.tail = None
            if child.tag == SVG + "marker" or parent.tag == SVG + "defs" and child.get("id") not in used:
                parent.remove(child)
        if parent.text and not parent.text.strip():
            parent.text = None
    for e in root.iter():
        if e.get("id") not in used:
            e.attrib.pop("id", None)
    for parent in list(root.iter()):
        for child in list(parent):
            if child.tag == SVG + "defs" and not len(child):
                parent.remove(child)
    return ET.tostring(root, encoding="unicode") + "\n"


archive = pathlib.Path(sys.argv[1])
assert hashlib.sha256(archive.read_bytes()).hexdigest() == DIGEST, "Unexpected archive"
OUT.mkdir(parents=True, exist_ok=True)
for old in OUT.glob("*.svg"):
    old.unlink()
total = count = 0
with tarfile.open(archive) as tar:
    for member in tar.getmembers():
        match = re.fullmatch(r"package/flags/4x3/([a-z]{2})\.svg", member.name)
        # Not on Span's list: the Pacific Community and a blank flag.
        if match and match[1] not in ("pc", "xx"):
            svg = prepare(tar.extractfile(member).read())
            (OUT / f"{match[1].upper()}.svg").write_text(svg)
            total, count = total + len(svg), count + 1
    (OUT / "LICENSE.txt").write_bytes(tar.extractfile("package/LICENSE").read())
print(f"{count} flags, {total / 1e6:.1f} MB")
