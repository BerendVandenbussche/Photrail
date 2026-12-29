#!/usr/bin/env python3
"""Builds Photrail/regions.tsv, the areas the "visited areas" map fills in, and
Photrail/regionnames.tsv, what those regions are called.

    python3 -I Tools/build_regions.py ne_10m_admin_1_states_provinces.geojson

Source: Natural Earth 10m "Admin 1 - States, Provinces" (public domain), GeoJSON. Only the
Python standard library is needed.

An *area* is what one visited place fills. Normally that is one of the country's own regions
(West Flanders). Two adjustments keep areas a sensible size everywhere:

- Countries mapped as many tiny municipalities (the UK, Slovenia...) have those joined with
  neighbours in the same larger region, along real borders.
- Regions above SPLIT_KM2 are cut into areas around their largest towns (a Voronoi diagram),
  with extra points where there are no towns.

Output, one area per line, tab separated: country code, region id, rings. Rings are separated
by "|"; each is "lon lat dlon dlat dlon dlat ..." in thousandths of a degree, not repeating the
first point. Outer rings run counter-clockwise, holes clockwise. Areas of one region share
identical edges, reversed, so the app can join them by cancelling those out.

The names file has one region per line: country code, region id, English name, Dutch name.
"""
import collections
import json
import math
import multiprocessing
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CITIES = os.path.join(HERE, "../Photrail/cities1000.tsv")
OUTPUT = os.path.join(HERE, "../Photrail/regions.tsv")
NAMES = os.path.join(HERE, "../Photrail/regionnames.tsv")

SCALE = 1000            # units per degree
TOLERANCE = 4.0         # simplification, in units (about 450 m)
JOIN_COUNTRIES = {"GB", "HU", "LV", "MK", "SI", "XK"}
JOIN_KM2 = 1000         # tiny units in those countries grow to at least this
SPLIT_KM2 = 12000       # larger regions are cut up
AREA_KM2 = 5000         # into areas of about this size...
AREA_MAX_KM2 = 20000    # ...growing to this for the very largest regions
ISLET_KM2 = 0.5         # smaller islands are dropped, unless they're all there is

# The larger regions of JOIN_COUNTRIES have no translations in the source, and some of the UK's
# say nothing outside the UK ("Eastern" is in Scotland, "East" in England).
REGION_NAMES = {
    ("GB", "East"): ("East of England", "Oost-Engeland"),
    ("GB", "East Midlands"): ("East Midlands", "East Midlands"),
    ("GB", "East Wales"): ("East Wales", "Oost-Wales"),
    ("GB", "Eastern"): ("Eastern Scotland", "Oost-Schotland"),
    ("GB", "Greater London"): ("London", "Londen"),
    ("GB", "Highlands and Islands"): ("Scottish Highlands and Islands", "Schotse Hooglanden en eilanden"),
    ("GB", "North East"): ("North East England", "Noordoost-Engeland"),
    ("GB", "North Eastern"): ("North Eastern Scotland", "Noordoost-Schotland"),
    ("GB", "North West"): ("North West England", "Noordwest-Engeland"),
    ("GB", "Northern Ireland"): ("Northern Ireland", "Noord-Ierland"),
    ("GB", "South East"): ("South East England", "Zuidoost-Engeland"),
    ("GB", "South West"): ("South West England", "Zuidwest-Engeland"),
    ("GB", "South Western"): ("South Western Scotland", "Zuidwest-Schotland"),
    ("GB", "West Wales and the Valleys"): ("West Wales and the Valleys", "West-Wales en de Valleys"),
    ("GB", "Yorkshire and the Humber"): ("Yorkshire and the Humber", "Yorkshire en de Humber"),
    ("HU", "Central Hungary"): ("Central Hungary", "Centraal-Hongarije"),
    ("HU", "Central Transdanubia"): ("Central Transdanubia", "Midden-Transdanubië"),
    ("HU", "Great Southern Plain"): ("Great Southern Plain", "Zuidelijke Grote Laagvlakte"),
    ("HU", "Northern Great Plain"): ("Northern Great Plain", "Noordelijke Grote Laagvlakte"),
    ("HU", "Northern Hungary"): ("Northern Hungary", "Noord-Hongarije"),
    ("HU", "Southern Transdanubia"): ("Southern Transdanubia", "Zuid-Transdanubië"),
    ("HU", "Western Transdanubia"): ("Western Transdanubia", "West-Transdanubië"),
}
# Provinces the source gives the name of the larger region around them, and one long name.
REGION_NAMES |= {
    ("IT", "ITA-5459"): ("South Tyrol", "Zuid-Tirol"),
    ("IT", "ITA-5367"): ("Genoa", "Genua"),
    ("BE", "BEL-3474"): ("Brussels", "Brussel"),
}
# Words that only say what kind of region it is, dropped from the start or end of a name.
KIND_PREFIXES = ("Metropolitan City of ", "Province of ", "Canton of ", "Changwat ", "Provincie ", "provincie ",
                 "Woiwodschap ", "Prefectuur ", "Kanton ")
KIND_SUFFIXES = (" Prefecture", " Voivodeship", " Province", " novads", " prefectuur")

KM_LAT = 110.574 / SCALE
KM_LON = 111.320 / SCALE


def signed_km2(ring):
    lat = sum(p[1] for p in ring) / len(ring) / SCALE
    total = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(ring, ring[1:] + ring[:1]))
    return total / 2 * KM_LAT * KM_LON * math.cos(math.radians(lat))


def area_km2(rings):
    return sum(signed_km2(r) for r in rings)


def ring_edges(rings):
    for ring in rings:
        for a, b in zip(ring, ring[1:] + ring[:1]):
            if a != b:
                yield a, b


def trace(edges):
    """Rings from directed edges, after cancelling every edge that also runs the other way."""
    count = collections.Counter()
    for a, b in edges:
        if count[(b, a)] > 0:
            count[(b, a)] -= 1
        else:
            count[(a, b)] += 1
    out = collections.defaultdict(list)
    for (a, b), n in sorted(count.items()):
        out[a].extend([b] * n)
    rings = []
    for start in sorted(out):
        while out[start]:
            path, seen = [start], {start: 0}
            here = start
            while out[here]:
                here = out[here].pop()
                if here in seen:
                    # A ring closes: take it off the path, and go on from where it closed.
                    at = seen[here]
                    ring = path[at:]
                    if len(ring) >= 3:
                        rings.append(ring)
                    for p in ring[1:]:
                        del seen[p]
                    path = path[:at + 1]
                else:
                    seen[here] = len(path)
                    path.append(here)
    return rings


def contains(rings, x, y):
    inside = False
    for (x1, y1), (x2, y2) in ring_edges(rings):
        if (y1 > y) != (y2 > y) and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
            inside = not inside
    return inside


# --- Reading and joining -----------------------------------------------------------------

def load(path):
    """Units as [country, region id, rings], at full detail, and the (English, Dutch) name of
    each (country, region id)."""
    units, names, taken = [], {}, collections.Counter()
    for f in json.load(open(path, encoding="utf-8"))["features"]:
        p, g = f["properties"], f["geometry"]
        code = p["iso_a2"]
        if not g or len(code) != 2 or code == "-1":
            continue
        rings = []
        for polygon in [g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]:
            for i, ring in enumerate(polygon):
                points = [(q[0] * SCALE, q[1] * SCALE) for q in ring[:-1]]
                if len(points) >= 3:
                    rings.append(points if (signed_km2(points) > 0) == (i == 0) else points[::-1])
        region = p["region"] if code in JOIN_COUNTRIES else p["adm1_code"]
        units.append([code, region, rings])
        if code in JOIN_COUNTRIES or (code, region) in REGION_NAMES:
            names[(code, region)] = REGION_NAMES.get((code, region), (region, region))
        elif p["name"]:
            names[(code, region)] = tuple(short_name(p[k] or p["name"]) for k in ("name_en", "name_nl"))
            taken[(code, names[(code, region)][0])] += 1
            names[(code, region, "local")] = p["name"]
    # Two regions with one name (the city and the county of Cork): use the local ones.
    for key in [k for k in names if len(k) == 2]:
        if taken[(key[0], names[key][0])] > 1:
            names[key] = (names[(*key, "local")],) * 2
    return units, names


def short_name(name):
    for prefix in KIND_PREFIXES:
        name = name.removeprefix(prefix)
    for suffix in KIND_SUFFIXES:
        name = name.removesuffix(suffix)
    if name.endswith("s län"):
        name = name.removesuffix("s län")
    return name.strip()


def shared_lengths(units):
    """For each pair of touching units, how long their common border is."""
    owner, lengths = {}, collections.Counter()
    for i, unit in enumerate(units):
        for edge in ring_edges(unit[2]):
            owner[edge] = i
    for (a, b), i in owner.items():
        j = owner.get((b, a))
        if j is not None and i < j:
            lengths[(i, j)] += math.dist(a, b)
    return lengths


def join_small(units, minimum):
    """Grow the smallest units into a neighbour of the same region until none is too small."""
    units = [list(u) for u in units]
    lengths = shared_lengths(units)
    near = collections.defaultdict(collections.Counter)
    for (i, j), length in lengths.items():
        near[i][j] += length
        near[j][i] += length
    # Units without a larger region take the one they share the most border with.
    for i, unit in enumerate(units):
        if unit[1] is None:
            named = [(n, units[j][1]) for j, n in near[i].items() if units[j][1]]
            unit[1] = max(named)[1] if named else "Other"
    size = {i: area_km2(u[2]) for i, u in enumerate(units)}
    stuck = set()
    while True:
        small = [i for i in size if size[i] < minimum and i not in stuck]
        if not small:
            break
        i = min(small, key=lambda k: (size[k], k))
        options = [j for j in near[i] if j in size and units[j][1] == units[i][1]]
        if not options:
            stuck.add(i)
            continue
        # The smallest neighbour, so areas stay even; ties by the longer border.
        j = min(options, key=lambda k: (size[k], -near[i][k], k))
        units[j][2] = trace(list(ring_edges(units[j][2])) + list(ring_edges(units[i][2])))
        size[j] += size.pop(i)
        for k, length in near.pop(i).items():
            near[k].pop(i, None)
            if k != j:
                near[k][j] += length
                near[j][k] += length
    return [units[i] for i in sorted(size)]


# --- Simplifying -------------------------------------------------------------------------

def simplify_line(points):
    """Douglas-Peucker; longitude counts for less away from the equator."""
    keep = [False] * len(points)
    keep[0] = keep[-1] = True
    k = math.cos(math.radians(points[0][1] / SCALE))
    stack = [(0, len(points) - 1)]
    while stack:
        first, last = stack.pop()
        ax, ay = points[first][0] * k, points[first][1]
        dx, dy = points[last][0] * k - ax, points[last][1] - ay
        length2, far, index = dx * dx + dy * dy, 0.0, None
        for i in range(first + 1, last):
            px, py = points[i][0] * k - ax, points[i][1] - ay
            t = max(0, min(1, (px * dx + py * dy) / length2)) if length2 else 0
            d = math.hypot(px - t * dx, py - t * dy)
            if d > far:
                far, index = d, i
        if far > TOLERANCE:
            keep[index] = True
            stack += [(first, index), (index, last)]
    return [p for p, k in zip(points, keep) if k]


def simplify(units):
    """Simplify every border once, so neighbours keep fitting together exactly."""
    near = collections.defaultdict(set)
    owners = collections.defaultdict(set)
    for i, unit in enumerate(units):
        for a, b in ring_edges(unit[2]):
            near[a].add(b)
            near[b].add(a)
            owners[(a, b) if a < b else (b, a)].add(i)

    def owner(a, b):
        return owners[(a, b) if a < b else (b, a)]

    def is_node(p):
        if len(near[p]) != 2:
            return True
        a, b = near[p]
        return owner(a, p) != owner(p, b)

    cache = {}

    def line(points):
        forward = points[0] < points[-1] or (points[0] == points[-1] and points[1] < points[-2])
        points = points if forward else points[::-1]
        key = (points[0], points[1], points[-1])
        if key not in cache:
            cache[key] = [(round(x), round(y)) for x, y in simplify_line(points)]
        return cache[key] if forward else cache[key][::-1]

    for unit in units:
        result, islets = [], []
        for ring in unit[2]:
            nodes = [i for i, p in enumerate(ring) if is_node(p)]
            if len(nodes) < 2:
                # A closed line: cut it at two points any neighbour would pick as well.
                first = nodes[0] if nodes else ring.index(min(ring))
                far = max(range(len(ring)), key=lambda i: (math.dist(ring[i], ring[first]), ring[i]))
                nodes = sorted({first, far})
            points = []
            for a, b in zip(nodes, nodes[1:] + [nodes[0] + len(ring)]):
                points += line([ring[i % len(ring)] for i in range(a, b + 1)])[:-1]
            points = [p for i, p in enumerate(points) if p != points[i - 1]]
            full = signed_km2(ring)
            if len(points) >= 3 and signed_km2(points) * full > 0 and abs(full) >= ISLET_KM2:
                result.append(points)
            elif full > 0:
                islets.append((full, ring))
        if not any(signed_km2(r) > 0 for r in result) and islets:
            # Nothing but islets: keep the largest, at full detail.
            ring = [(round(x), round(y)) for x, y in max(islets)[1]]
            ring = [p for i, p in enumerate(ring) if p != ring[i - 1]]
            if len(ring) < 3 or signed_km2(ring) <= 0:
                x, y = ring[0]
                ring = [(x - 2, y - 2), (x + 2, y - 2), (x + 2, y + 2), (x - 2, y + 2)]
            result = [ring]
        unit[2] = result
    return [u for u in units if u[2]]


# --- Cutting up --------------------------------------------------------------------------

def clip(ring, nx, ny, c):
    """The part of a ring where nx*x + ny*y <= c (Sutherland-Hodgman)."""
    out = []
    previous = ring[-1]
    dp = nx * previous[0] + ny * previous[1] - c
    for p in ring:
        d = nx * p[0] + ny * p[1] - c
        if (d <= 0) != (dp <= 0):
            # From the same end whichever way the edge runs, so both sides get the same point.
            (a, da), (b, db) = sorted([(previous, dp), (p, d)])
            t = da / (da - db)
            out.append((a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])))
        if d <= 0:
            out.append(p)
        previous, dp = p, d
    return out


def seeds_for(rings, towns, target):
    k = math.cos(math.radians(sum(p[1] for r in rings for p in r) / sum(map(len, rings)) / SCALE))
    k = max(k, 0.1)
    spacing = math.sqrt(target / 1.3) / KM_LAT
    boxes = [(min(p[0] for p in r), max(p[0] for p in r), min(p[1] for p in r), max(p[1] for p in r))
             for r in rings]
    x0, x1 = min(b[0] for b in boxes), max(b[1] for b in boxes)
    y0, y1 = min(b[2] for b in boxes), max(b[3] for b in boxes)
    seeds = []

    def add(x, y):
        if all(math.hypot((x - a) * k, y - b) >= spacing for a, b in seeds) and contains(rings, x, y):
            seeds.append((x, y))

    for x, y in towns:
        if x0 <= x <= x1 and y0 <= y <= y1:
            add(x, y)
    # Where there are no towns: a grid, nudged so the areas don't look like graph paper.
    step = spacing / 3
    row, y = 0, y0 + step / 2
    while y < y1:
        x, column = x0 + step / 2, 0
        while x < x1:
            nudge = ((row * 7919 + column * 104729) % 997) / 997 - 0.5
            add(x + nudge * step / k, y - nudge * step)
            x += step / k
            column += 1
        y += step
        row += 1
    return seeds, k, spacing


def split(rings, towns):
    size = area_km2(rings)
    target = min(AREA_MAX_KM2, max(AREA_KM2, size / 60))
    seeds, k, spacing = seeds_for(rings, towns, target)
    if len(seeds) < 2:
        return [rings]

    cells = []
    for i, (sx, sy) in enumerate(seeds):
        cell = rings
        others = sorted((math.hypot((x - sx) * k, y - sy), j) for j, (x, y) in enumerate(seeds) if j != i)
        reach = math.inf
        for distance, j in others:
            # Seeds more than twice as far as the cell's furthest point can't cut it any more.
            if distance > 2 * reach + 1:
                break
            # The line halfway to the other seed, worked out the same from both sides.
            (ax, ay), (bx, by) = seeds[min(i, j)], seeds[max(i, j)]
            nx, ny = (bx - ax) * k * k, by - ay
            c = nx * (ax + bx) / 2 + ny * (ay + by) / 2
            if i > j:
                nx, ny, c = -nx, -ny, -c
            cell = [r for r in (clip(r, nx, ny, c) for r in cell) if len(r) >= 3]
            if not cell:
                break
            reach = max(math.hypot((x - sx) * k, y - sy) for r in cell for x, y in r)
        cells.append(cell)

    # Points found from two sides can differ by a rounding error: give them one name.
    original = {p for r in rings for p in r}
    names = {}

    def name(p):
        if p in original:
            return p
        gx, gy = math.floor(p[0] * 1000), math.floor(p[1] * 1000)
        for dx in (0, -1, 1):
            for dy in (0, -1, 1):
                found = names.get((gx + dx, gy + dy))
                if found and math.dist(found, p) < 1e-3:
                    return found
        names[(gx, gy)] = p
        return p

    cells = [[[name(p) for p in r] for r in cell] for cell in cells]
    cuts = [p for p in names.values()]
    outline = set(ring_edges(rings))

    # A cut can meet others halfway along, so break every edge at the points lying on it.
    result = []
    for cell in cells:
        edges = []
        for a, b in ring_edges(cell):
            if (a, b) in outline:
                edges.append((a, b))
                continue
            dx, dy = b[0] - a[0], b[1] - a[1]
            length = math.hypot(dx, dy)
            on = []
            for p in cuts:
                t = ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / (length * length)
                if 0 < t < 1 and p != a and p != b:
                    if abs((p[0] - a[0]) * dy - (p[1] - a[1]) * dx) / length < 2e-3:
                        on.append((t, p))
            points = [a] + [p for _, p in sorted(on)] + [b]
            points = [(round(x), round(y)) for x, y in points]
            edges += [(p, q) for p, q in zip(points, points[1:]) if p != q]
        traced = trace(edges)
        if traced and area_km2(traced) > 0:
            result.append(traced)

    # Slivers left along the coast join the neighbour they touch most.
    pieces = join_small([["", "", r] for r in result], target * 0.2)
    return [p[2] for p in pieces]


def split_if_large(rings, towns):
    return split(rings, towns) if area_km2(rings) > SPLIT_KM2 else [rings]


def encode(ring):
    values, x, y = [], 0, 0
    for px, py in ring:
        values += [px - x, py - y]
        x, y = px, py
    return " ".join(map(str, values))


def main():
    units, names = load(sys.argv[1])
    joined = [u for u in units if u[0] not in JOIN_COUNTRIES]
    for code in sorted(JOIN_COUNTRIES):
        joined += join_small([u for u in units if u[0] == code], JOIN_KM2)
    units = simplify(joined)

    towns = collections.defaultdict(list)
    for line in open(CITIES, encoding="utf-8"):
        _, lat, lon, code, population = line.rstrip("\n").split("\t")
        towns[code].append((-int(population or 0), float(lon) * SCALE, float(lat) * SCALE))
    towns = {code: [(x, y) for _, x, y in sorted(rows)] for code, rows in towns.items()}

    units.sort(key=lambda u: (u[0], u[1]))
    jobs = [(rings, towns.get(code, [])) for code, _, rings in units]
    # Half the cores, so the computer stays usable; the result doesn't depend on how many.
    with multiprocessing.Pool(max(1, (os.cpu_count() or 2) // 2)) as pool:
        split_units = pool.starmap(split_if_large, jobs, chunksize=4)

    lines, regions = [], set()
    ids = {}
    for (code, region, _), pieces in zip(units, split_units):
        number = ids.setdefault((code, region), sum(1 for c, _ in ids if c == code) + 1)
        regions.add((code, number))
        for piece in pieces:
            lines.append(f"{code}\t{number}\t" + "|".join(encode(r) for r in piece))
    with open(OUTPUT, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    with open(NAMES, "w", encoding="utf-8") as f:
        for (code, region), number in ids.items():
            if (code, region) in names:
                english, dutch = names[(code, region)]
                f.write(f"{code}\t{number}\t{english}\t{dutch}\n")
    print(f"{len(regions)} regions, {len(lines)} areas, {os.path.getsize(OUTPUT) / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
