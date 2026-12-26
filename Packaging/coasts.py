#!/usr/bin/env python3
"""Cut detailed coastlines for places the 1:50m world map draws too coarsely.

Download ne_10m_admin_0_map_units.geojson from Natural Earth 5.1.2, then run:
  python3 -I Packaging/coasts.py ne_10m_admin_0_map_units.geojson
https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/ne_10m_admin_0_map_units.geojson
"""
import hashlib
import json
import math
import pathlib
import sys

DIGEST = "57da82be755f4afccd8f3b14251bb2752f5df1395f47d2d86f817470c4a48862"
# Points per degree at the smallest window size. Any closer than this and the world map looks blocky.
CLOSE = 190
# Too small to see at their true size. The world map exaggerates them.
KEEP = {"VA", "MV"}
# The map is at most this many times wider than it is tall, and the place sits at 73.7% of the width.
WIDEST, CENTER = 4.2, 0.737


def rings(feature):
    shape = feature["geometry"]
    polygons = shape["coordinates"] if shape["type"] == "MultiPolygon" else [shape["coordinates"]]
    return [[p[:2] for p in ring] for polygon in polygons for ring in polygon]


def bounds(points):
    xs, ys = [p[0] for p in points], [p[1] for p in points]
    return min(xs), min(ys), max(xs), max(ys)


def overlaps(a, b):
    return a[0] <= b[2] and b[0] <= a[2] and a[1] <= b[3] and b[1] <= a[3]


def clip(ring, axis, limit, keep_above):
    """Cut a ring along one edge of the box (Sutherland–Hodgman)."""
    inside = lambda p: p[axis] >= limit if keep_above else p[axis] <= limit
    out = []
    for a, b in zip(ring[-1:] + ring[:-1], ring):
        if inside(a) != inside(b):
            t = (limit - a[axis]) / (b[axis] - a[axis])
            out.append([a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])])
        if inside(b):
            out.append(b)
    return out


def around(ring, x):
    """Move a ring to the same side of the date line as x."""
    shift = 360 * round((x - ring[0][0]) / 360)
    return [[p[0] + shift, p[1]] for p in ring]


folder = pathlib.Path(__file__).parent.parent / "Sources/Shax/Artwork"
data = pathlib.Path(sys.argv[1]).read_bytes()
if hashlib.sha256(data).hexdigest() != DIGEST:
    sys.exit("Unexpected map file. Use Natural Earth 5.1.2.")
detailed = json.loads(data)["features"]
world = json.loads((folder / "World.geojson").read_bytes())["features"]
result, places = [], []
for place in sorted({f["properties"]["ISO_A2_EH"] for f in world if len(f["properties"]["ISO_A2_EH"]) == 2}):
    coarse = [f for f in world if f["properties"]["ISO_A2_EH"] == place]
    fine = [f for f in detailed if f["properties"]["ISO_A2_EH"] == place]
    if not fine or place in KEEP:
        continue
    label = fine[0]["properties"]
    x, y = label["LABEL_X"], label["LABEL_Y"]
    k = math.cos(math.radians(y))
    old = [around(ring, x) for f in coarse for ring in rings(f)]
    west, south, east, north = bounds([p for ring in old for p in ring])
    wide, high = (east - west) * k, north - south
    # Match Atlas.paths at 694 by 384 points.
    zoom = min(0.46 * 694 / max(0.3, wide), 0.83 * 384 / max(0.3, high), 384 / 1.2)
    if zoom < CLOSE:
        continue
    # Leave out remote islands. Fitting them in would shrink the main one to a dot.
    near = (west - 0.3, south - 0.3, east + 0.3, north + 0.3)
    own = [r for f in fine for r in (around(ring, x) for ring in rings(f)) if overlaps(bounds(r), near)]
    west, south, east, north = bounds([p for ring in own for p in ring])
    wide, high = (east - west) * k, north - south
    middle_x, middle_y = (west + east) / 2, (south + north) / 2
    # The widest view, in degrees, with a little to spare.
    half = max(1.2, high / 0.82, wide / 0.46 / 1.5) / 2 * 1.4
    width = max(1.2 * WIDEST, high / 0.83 * WIDEST, wide / 0.46) / k * 1.05
    box = (middle_x - width * CENTER, middle_y - half, middle_x + max(width * (1 - CENTER), 1.4 / k), middle_y + half)
    places.append(place)
    for feature in detailed:
        code = feature["properties"]["ISO_A2_EH"]
        cut = []
        for ring in own if code == place else (around(ring, x) for ring in rings(feature)):
            if not overlaps(bounds(ring), box):
                continue
            ring = ring[:-1]
            for edge in [(0, box[0], True), (0, box[2], False), (1, box[1], True), (1, box[3], False)]:
                ring = clip(ring, *edge) if ring else ring
            # Four decimals are about 11 meters.
            ring = [[round(a, 4), round(b, 4)] for a, b in ring]
            if len(ring) > 2:
                cut.append([ring + ring[:1]])
        if cut:
            label = {key: feature["properties"][key] for key in ("ISO_A2_EH", "LABEL_X", "LABEL_Y")}
            result.append({
                "type": "Feature",
                "properties": {"PLACE": place, **label},
                "geometry": {"type": "MultiPolygon", "coordinates": cut},
            })
        elif code == place and feature is fine[0]:
            sys.exit(f"{place} was cut away")
text = json.dumps({"type": "FeatureCollection", "features": result}, separators=(",", ":")) + "\n"
(folder / "Coasts.geojson").write_text(text)
print(f"{len(places)} places, {len(text) // 1000} KB:", *places)
