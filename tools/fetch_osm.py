#!/usr/bin/env python3
# ***************************************************************************
#                   Ada Flight Simulator - fetch_osm.py
#
#           Copyright (C) 2026 By Ulrik Hørlyk Hjort
#
# Permission is hereby granted, free of charge, to any person obtaining
# a copy of this software and associated documentation files (the
# "Software"), to deal in the Software without restriction, including
# without limitation the rights to use, copy, modify, merge, publish,
# distribute, sublicense, and/or sell copies of the Software, and to
# permit persons to whom the Software is furnished to do so, subject to
# the following conditions:
#
# The above copyright notice and this permission notice shall be
# included in all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
# EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
# MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
# NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
# LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
# OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION
# WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
# ***************************************************************************

"""Scenery builder: fetch OpenStreetMap features via Overpass and write
a compact text scenery file that the Ada simulator loads at runtime.

Usage:  python3 tools/fetch_osm.py [region] [--bridges-only] [--cached-only] [--out DIR]
        (default region: oresund, default DIR: cache/scenery)

The simulator runs this itself with --bridges-only the first time it starts
(the OSM vector tiles supply buildings, taxiways and aprons everywhere).
Without --bridges-only it also fetches airport ways and buildings, which are
only used with --no-osm.

Output: <DIR>/<region>.osf
One feature per line:
    KIND  P1  P2  N  lat1 lon1 lat2 lon2 ...
KIND  : RWY (line, P1=width m)      TWY (line, P1=width m)
        APRON (polygon)             BLDG (polygon, P1=height m, P2=min height)
        BRIDGE (line, P1=width m, P2=0 road / 1 rail)
        CABLESTAYED (2 pylon positions, P1=pylon height m, P2=road deck height m)
Lines starting with '#' are comments.

Overpass public servers are often busy, so we retry with backoff and
cache raw responses in cache/osm/.  Re-running only refetches what is missing.
"""
import json, math, os, sys, time, urllib.parse, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, "cache", "osm")
OUT = os.path.join(ROOT, "cache", "scenery")

SERVERS = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
]

# bbox = (south, west, north, east)
REGIONS = {
    "oresund": {
        "aeroway": (55.45, 12.00, 55.80, 13.45),
        "bridge": (55.54, 12.62, 55.63, 12.95),
        "buildings": [
            ("cph", (55.645, 12.52, 55.705, 12.62)),
            ("cph_airport", (55.60, 12.62, 55.64, 12.67)),
            ("malmo", (55.575, 12.96, 55.625, 13.04)),
        ],
        "tall": (55.45, 12.00, 55.80, 13.45),
        # only bridge ways across the strait (roads are not rendered yet, so
        # ordinary overpasses would float in the air)
        "bridge_lon_range": (12.765, 12.895),
        # Oresund Bridge cable-stayed section: in OSM it is the straight 2-node
        # motorway segment between these points (~1092 m).  Main span 490 m,
        # pylons 204 m, road deck ~66 m above the sea.
        "cablestayed": [((55.5769, 12.8189), (55.5734, 12.8350), 245.0, 204.0, 66.0)],
    }
}


CACHED_ONLY = "--cached-only" in sys.argv
BRIDGES_ONLY = "--bridges-only" in sys.argv


def overpass(name, query):
    os.makedirs(CACHE, exist_ok=True)
    path = os.path.join(CACHE, name + ".json")
    if os.path.exists(path):
        with open(path) as f:
            return json.load(f)
    if CACHED_ONLY:
        print(f"  {name}: not cached, skipped")
        return {"elements": []}
    data = urllib.parse.urlencode({"data": query}).encode()
    delay = 10
    for attempt in range(12):
        url = SERVERS[attempt % len(SERVERS)]
        try:
            req = urllib.request.Request(url, data=data,
                                         headers={"User-Agent": "flightsim-ada/0.1 (scenery builder)"})
            with urllib.request.urlopen(req, timeout=300) as r:
                raw = r.read()
            js = json.loads(raw)
            with open(path, "wb") as f:
                f.write(raw)
            print(f"  {name}: {len(js.get('elements', []))} elements from {url}")
            return js
        except Exception as e:  # noqa: BLE001
            print(f"  {name}: attempt {attempt + 1} via {url} failed: {e}; retry in {delay}s")
            time.sleep(delay)
            delay = min(delay * 2, 240)
    raise SystemExit(f"giving up on {name}")


def bb(b):
    return f"({b[0]},{b[1]},{b[2]},{b[3]})"


def num(s, default):
    if s is None:
        return default
    try:
        return float(str(s).split()[0].replace(",", ".").rstrip("m"))
    except ValueError:
        return default


def coords(el):
    return " ".join(f"{p['lat']:.7f} {p['lon']:.7f}" for p in el.get("geometry", []))


def building_height(tags):
    h = num(tags.get("height"), None)
    if h is None and "building:levels" in tags:
        h = num(tags["building:levels"], 3) * 3.2 + 1.5
    if h is None:
        b = tags.get("building", "yes")
        h = {"house": 7, "detached": 7, "garage": 3, "shed": 3, "industrial": 10,
             "warehouse": 10, "hangar": 14, "terminal": 18, "apartments": 18,
             "church": 18, "commercial": 15, "office": 20}.get(b, 9)
    mh = num(tags.get("min_height"), 0.0)
    return h, mh


def main():
    argv = sys.argv[1:]
    out_dir = OUT
    if "--out" in argv:
        i = argv.index("--out")
        out_dir = argv[i + 1]
        del argv[i:i + 2]
    args = [a for a in argv if not a.startswith("--")]
    region = args[0] if args else "oresund"
    R = REGIONS[region]
    lines = [f"# scenery for {region} - data (c) OpenStreetMap contributors, ODbL"]

    js = {"elements": []} if BRIDGES_ONLY else overpass(f"{region}_aeroway",
                  f"[out:json][timeout:180];way[aeroway~\"^(runway|taxiway|apron|terminal|hangar)$\"]{bb(R['aeroway'])};out geom;")
    for el in js["elements"]:
        t = el.get("tags", {})
        a = t.get("aeroway")
        g = coords(el)
        n = len(el.get("geometry", []))
        if n < 2:
            continue
        if a == "runway" and t.get("area") != "yes":
            lines.append(f"RWY {num(t.get('width'), 45):.1f} 0 {n} {g}")
        elif a == "taxiway" and t.get("area") != "yes":
            lines.append(f"TWY {num(t.get('width'), 18):.1f} 0 {n} {g}")
        elif a == "apron" and n >= 4:
            lines.append(f"APRON 0 0 {n} {g}")
        elif a in ("terminal", "hangar") and n >= 4 and "building" not in t:
            h, mh = building_height({"building": a, **t})
            lines.append(f"BLDG {h:.1f} {mh:.1f} {n} {g}")

    js = overpass(f"{region}_bridge",
                  f"[out:json][timeout:180];(way[bridge][highway~\"^(motorway|trunk)$\"]{bb(R['bridge'])};"
                  f"way[bridge][railway=rail]{bb(R['bridge'])};);out geom;")
    lo, hi = R.get("bridge_lon_range", (-180, 180))
    for el in js["elements"]:
        t = el.get("tags", {})
        n = len(el.get("geometry", []))
        if n < 2:
            continue
        if not all(lo <= p["lon"] <= hi for p in el["geometry"]):
            continue
        rail = 1 if "railway" in t else 0
        lines.append(f"BRIDGE {(7.0 if rail else 12.0):.1f} {rail} {n} {coords(el)}")

    for (a, b, half, pylon_h, deck_h) in R.get("cablestayed", []):
        # pylons at +-half along the section, about its midpoint
        mlat, mlon = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
        k = math.cos(math.radians(mlat))
        dx, dy = (b[1] - a[1]) * k * 111320.0, (b[0] - a[0]) * 110540.0
        ln = math.hypot(dx, dy)
        ux, uy = dx / ln, dy / ln
        p1 = (mlat - uy * half / 110540.0, mlon - ux * half / (111320.0 * k))
        p2 = (mlat + uy * half / 110540.0, mlon + ux * half / (111320.0 * k))
        lines.append(f"CABLESTAYED {pylon_h:.1f} {deck_h:.1f} 2 {p1[0]:.7f} {p1[1]:.7f} {p2[0]:.7f} {p2[1]:.7f}")

    seen = set()
    for name, box in ([] if BRIDGES_ONLY else R["buildings"]):
        js = overpass(f"{region}_bldg_{name}", f"[out:json][timeout:300];way[building]{bb(box)};out geom;")
        for el in js["elements"]:
            n = len(el.get("geometry", []))
            if el["id"] in seen or n < 4:
                continue
            seen.add(el["id"])
            h, mh = building_height(el.get("tags", {}))
            lines.append(f"BLDG {h:.1f} {mh:.1f} {n} {coords(el)}")

    js = {"elements": []} if BRIDGES_ONLY else \
        overpass(f"{region}_tall", f"[out:json][timeout:300];way[building][height]{bb(R['tall'])}(if:t[\"height\"]>40);out geom;")
    for el in js["elements"]:
        n = len(el.get("geometry", []))
        if el["id"] in seen or n < 4:
            continue
        seen.add(el["id"])
        h, mh = building_height(el.get("tags", {}))
        lines.append(f"BLDG {h:.1f} {mh:.1f} {n} {coords(el)}")

    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, region + ".osf")
    # write then rename, so the simulator never reads a half-written file
    with open(out + ".tmp", "w") as f:
        f.write("\n".join(lines) + "\n")
    os.replace(out + ".tmp", out)
    print(f"wrote {out}: {len(lines) - 1} features")


if __name__ == "__main__":
    main()
