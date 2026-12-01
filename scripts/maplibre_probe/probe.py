#!/usr/bin/env python3
"""MapLibre-Native-Probe (Stufe 1): Ladezeit, Bildzeit und RAM offscreen.

Rendert unsere MBTiles mit unserem Stil über die fertige MapLibre-Native-
GObject-Bibliothek (maplibre-native-ffi) offscreen per EGL und misst:
- Zeit bis zum fertigen Bild je Ansicht (gleiche Ansichten wie lib/map_bench.dart),
- Speicher (VmRSS/VmHWM des Prozesses).

Aufruf auf dem Pi (siehe run.sh):
  python3 probe.py --style style.json --out out/ [--cold] [--size 1920x1080]
"""

import argparse
import asyncio
import json
import os
import struct
import sys
import time
import zlib

import gi

gi.require_version("MaplibreNativeFfi", "0")
from gi.events import GLibEventLoopPolicy  # noqa: E402
from gi.repository import MaplibreNativeFfi as M  # noqa: E402

# Die Ansichten aus lib/map_bench.dart.
VIEWS = [
    ("Frankfurt z14", 50.1109, 8.6821, 14),
    ("Alsfeld z12", 50.7519, 9.2692, 12),
    ("Kassel z11", 51.3127, 9.4797, 11),
    ("Mittelhessen z9", 50.60, 9.00, 9),
    ("Hessen z8", 50.60, 9.00, 8),
    ("zurueck Frankfurt z14", 50.1109, 8.6821, 14),
]


def call(obj, name, *args):
    """Ruft obj.<name>_async(*args, callback) auf und liefert ein Future mit dem _finish-Ergebnis."""
    loop = asyncio.get_event_loop()
    fut = loop.create_future()

    def done(source, result, *_):
        try:
            fut.set_result(getattr(source, name + "_finish")(result))
        except Exception as exc:  # noqa: BLE001
            fut.set_exception(exc)

    getattr(obj, name + "_async")(*args, done)
    return fut


PAN_PX = 30


def mem():
    out = {}
    with open("/proc/self/status") as f:
        for line in f:
            if line.startswith(("VmRSS", "VmHWM")):
                k, v = line.split(":")
                out[k] = int(v.split()[0]) // 1024
    return out


def write_png(path, width, height, stride, data):
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        raw += data[y * stride : y * stride + width * 4]

    def chunk(tag, payload):
        c = struct.pack(">I", len(payload)) + tag + payload
        return c + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 3))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def camera_update(lat, lon, zoom):
    cam = M.CameraOptions()
    ll = M.LatLng()
    ll.latitude = lat
    ll.longitude = lon
    cam.set_center(ll)
    cam.set_zoom(zoom)
    upd = M.CameraUpdate()
    upd.set_camera(cam)
    upd.set_mode(M.CameraUpdateMode.JUMP)
    return upd


class Probe:
    def __init__(self, args):
        self.args = args
        self.width, self.height = (int(v) for v in args.size.split("x"))
        with open(args.style) as f:
            self.style_json = f.read()

    async def open_map(self):
        ropts = M.RuntimeOptions()
        ropts.set_asset_path(os.path.dirname(os.path.abspath(self.args.style)))
        cache = os.path.join(self.args.out, "ambient-cache.db")
        for suffix in ("", "-wal", "-shm", "-journal"):
            try:
                os.remove(cache + suffix)
            except FileNotFoundError:
                pass
        ropts.set_cache_path(cache)
        self.runtime = M.Runtime.create(ropts)

        mopts = M.MapOptions()
        ext = M.LogicalExtent()
        ext.width = self.width
        ext.height = self.height
        ext.scale_factor = 1.0
        mopts.set_initial_extent(ext)
        mopts.set_map_mode(M.MapMode.STATIC)
        self.map = self.runtime.create_map(mopts)
        await call(self.map, "ready")

        desc = M.OffscreenDescriptor()
        size = M.LogicalSize()
        size.width = self.width
        size.height = self.height
        desc.logical_size = size
        aopts = M.RenderSessionAttachOptions()
        aopts.set_driver(M.RenderDriverKind.CORE_WORKER)
        self.session = self.map.attach_offscreen(desc, aopts, None)
        await call(self.session, "ready")

        t0 = time.monotonic()
        await call(self.map, "set_style_json", self.style_json)
        return time.monotonic() - t0

    async def render(self, name, lat, lon, zoom):
        await call(self.map, "update_camera", camera_update(lat, lon, zoom))
        t0 = time.monotonic()
        await call(self.map, "request_still_image")
        dt = time.monotonic() - t0
        if self.args.png:
            res = await call(self.session, "read_texture")
            info = res.get_info()
            data = res.get_data().get_data()
            fname = name.replace(" ", "_") + ".png"
            write_png(
                os.path.join(self.args.out, fname),
                info.width,
                info.height,
                info.stride,
                data,
            )
        return dt

    async def run(self):
        os.makedirs(self.args.out, exist_ok=True)
        results = {"size": self.args.size, "mem_start": mem(), "views": []}
        t_start = time.monotonic()
        results["style_s"] = round(await self.open_map(), 3)
        results["open_s"] = round(time.monotonic() - t_start, 3)
        results["mem_after_open"] = mem()
        for name, lat, lon, zoom in VIEWS:
            if self.args.cold and results["views"]:
                await self.close()
                await self.open_map()
            dt = await self.render(name, lat, lon, zoom)
            row = {"view": name, "s": round(dt, 3), **mem()}
            results["views"].append(row)
            print(json.dumps(row), flush=True)
        if self.args.pan:
            results["pan"] = await self.pan()
        results["mem_end"] = mem()
        await self.close()
        with open(os.path.join(self.args.out, "result.json"), "w") as f:
            json.dump(results, f, indent=1)
        print(json.dumps(results, indent=1))

    async def pan(self):
        """60 Schritte je PAN_PX nach Osten (Frankfurt z14 und Hessen z8), je Schritt ein Bild."""
        out = {}
        for name, lat, lon, zoom in (VIEWS[0], VIEWS[4]):
            await call(self.map, "update_camera", camera_update(lat, lon, zoom))
            await call(self.map, "request_still_image")
            deg_per_px = 360.0 / (512 * 2**zoom)
            times = []
            for i in range(1, 61):
                upd = camera_update(lat, lon + i * PAN_PX * deg_per_px, zoom)
                await call(self.map, "update_camera", upd)
                t0 = time.monotonic()
                await call(self.map, "request_still_image")
                times.append((time.monotonic() - t0) * 1000)
            times.sort()
            row = {
                "median_ms": round(times[len(times) // 2], 1),
                "p95_ms": round(times[int(len(times) * 0.95)], 1),
                "max_ms": round(times[-1], 1),
                **mem(),
            }
            out[name] = row
            print(json.dumps({"pan": name, **row}), flush=True)
        return out

    async def close(self):
        await call(self.session, "detach")
        self.session = None
        self.map = None
        self.runtime = None


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--style", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--size", default="1920x1080")
    p.add_argument("--cold", action="store_true", help="je Ansicht neue Karte")
    p.add_argument("--pan", action="store_true", help="Bildfolge beim Verschieben")
    p.add_argument("--png", action="store_true", help="Bilder speichern")
    args = p.parse_args()
    policy = GLibEventLoopPolicy()
    asyncio.set_event_loop_policy(policy)
    loop = policy.get_event_loop()
    loop.run_until_complete(Probe(args).run())


if __name__ == "__main__":
    sys.exit(main())
