#!/usr/bin/env python3
"""Macht aus einem local_map-Stil einen Stil für MapLibre Native.

- Quelle `openmaptiles` und (falls da) `contours` zeigen per `mbtiles://` auf Dateien.
- `glyphs` zeigt auf einen lokalen Ordner (PBF-Glyphen, z. B. aus maplibre/demotiles).
- Eigene Schlüssel (`local_map:*`) fliegen raus.

  make_style.py IN OUT --tiles DATEI.mbtiles [--contours DATEI.mbtiles] --glyphs ORDNER
"""

import argparse
import json

p = argparse.ArgumentParser()
p.add_argument("src")
p.add_argument("dst")
p.add_argument("--tiles", required=True)
p.add_argument("--contours")
p.add_argument("--glyphs", required=True)
a = p.parse_args()

with open(a.src) as f:
    style = json.load(f)

sources = {}
for sid, src in style["sources"].items():
    if sid == "contours":
        if not a.contours:
            continue
        path = a.contours
    else:
        path = a.tiles
    clean = {k: v for k, v in src.items() if not k.startswith("local_map:") and k != "tiles"}
    clean["url"] = "mbtiles://" + path
    sources[sid] = clean
style["sources"] = sources
style["layers"] = [l for l in style["layers"] if l.get("source") in (None, *sources)]
style["glyphs"] = "file://" + a.glyphs.rstrip("/") + "/{fontstack}/{range}.pbf"

with open(a.dst, "w") as f:
    json.dump(style, f, indent=1)
print(f"{a.dst}: {len(style['layers'])} Ebenen, Quellen {sorted(sources)}")
