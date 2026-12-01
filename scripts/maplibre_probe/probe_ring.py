#!/usr/bin/env python3
"""MapLibre-Probe, Dauerbetrieb: dma-buf-Ring wie im späteren Platform View.

Die Karte läuft im Modus CONTINUOUS und rendert in einen Ring aus dma-bufs, den
MapLibre selbst anlegt (EGL). Gemessen wird während einer Kamerafahrt (EASE):
Bilder pro Sekunde, Abstände zwischen fertigen Bildern, Zeit von der
Anforderung bis zum fertigen Bild, Speicher.

  python3 probe_ring.py --style nav.json [--size 1920x1080] [--seconds 6]
"""

import argparse
import asyncio
import json
import time

import gi

gi.require_version("MaplibreNativeFfi", "0")
from gi.events import GLibEventLoopPolicy  # noqa: E402
from gi.repository import MaplibreNativeFfi as M  # noqa: E402

from probe import call, camera_update, mem  # noqa: E402

DRM_FORMAT_ARGB8888 = 0x34325241
DRM_FORMAT_XRGB8888 = 0x34325258
DRM_FORMAT_ABGR8888 = 0x34324241
DRM_FORMAT_XBGR8888 = 0x34324258
MOD_LINEAR = 0

# Fahrten: (Name, Start, Ziel, Zoom, Dauer in s)
RIDES = [
    ("Frankfurt z14 Ost", (50.1109, 8.6821), (50.1109, 8.7621), 14),
    ("Frankfurt z16 Nord", (50.1109, 8.6821), (50.1209, 8.6821), 16),
    ("Hessen z8 Ost", (50.60, 9.00), (50.60, 10.0), 8),
]


class Ring:
    def __init__(self, args):
        self.args = args
        self.width, self.height = (int(v) for v in args.size.split("x"))
        with open(args.style) as f:
            self.style_json = f.read()
        self.demands = 0
        self.demand_t = {}
        self.frames = []  # (Zeit fertig, Latenz ms)
        self.token = 0
        self.info = None

    def on_redraw(self):
        # Etwas Neues zu zeichnen: ein Bild anfordern (ersetzt offene Anforderungen).
        self.token += 1
        d = M.FrameDemand()
        d.flags = 0
        d.token = self.token
        self.demand_t[self.token] = time.monotonic()
        self.session.demand_frame(d)
        self.demands += 1

    def on_frame(self):
        now = time.monotonic()
        for r in self.session.drain_frame_results() or []:
            t0 = self.demand_t.pop(r.token, None)
            if t0 is not None:
                self.frames.append((now, (now - t0) * 1000, r.disposition))
        frame = self.session.acquire_frame()
        if frame is None:
            return
        if self.info is None:
            buf = frame.get_dma_buf()
            planes = buf.get_planes()
            self.info = {
                "fourcc": hex(buf.get_fourcc()),
                "modifier": hex(buf.get_modifier()),
                "size": f"{buf.get_width()}x{buf.get_height()}",
                "planes": [(p.fd, p.offset, p.stride) for p in planes],
                "producer_sync": str(frame.get_producer_sync()),
            }
            print("dma-buf:", json.dumps(self.info), flush=True)
        sync = M.GpuSync()
        sync.kind = M.GpuSyncKind.CPU_COMPLETE
        frame.release(sync)

    async def open(self):
        ropts = M.RuntimeOptions()
        self.runtime = M.Runtime.create(ropts)
        mopts = M.MapOptions()
        ext = M.LogicalExtent()
        ext.width, ext.height, ext.scale_factor = self.width, self.height, 1.0
        mopts.set_initial_extent(ext)
        mopts.set_map_mode(M.MapMode.CONTINUOUS)
        self.map = self.runtime.create_map(mopts)
        await call(self.map, "ready")

        desc = M.DmaBufRingDescriptor()
        size = M.LogicalSize()
        size.width, size.height = self.width, self.height
        desc.set_logical_size(size)
        desc.set_buffer_count(3)
        fmts = []
        for fourcc in (DRM_FORMAT_ARGB8888, DRM_FORMAT_XRGB8888, DRM_FORMAT_ABGR8888, DRM_FORMAT_XBGR8888):
            f = M.DmaBufFormat()
            f.fourcc, f.modifier = fourcc, MOD_LINEAR
            fmts.append(f)
        desc.set_formats(fmts)

        self.redraw_wake = M.Wake()
        self.redraw_wake.set_callback(self.on_redraw)
        self.frame_wake = M.Wake()
        self.frame_wake.set_callback(self.on_frame)
        aopts = M.RenderSessionAttachOptions()
        aopts.set_driver(M.RenderDriverKind.CORE_WORKER)
        aopts.set_redraw_wake(self.redraw_wake)
        aopts.set_frame_wake(self.frame_wake)
        self.session = self.map.attach_dma_buf_ring(desc, None, aopts)
        await call(self.session, "ready")
        await call(self.map, "set_style_json", self.style_json)

    async def ride(self, name, start, end, zoom):
        await call(self.map, "update_camera", camera_update(*start, zoom))
        # Laden lassen, bis nichts mehr kommt.
        await asyncio.sleep(3)
        self.frames.clear()
        upd = camera_update(*end, zoom)
        upd.set_mode(M.CameraUpdateMode.EASE)
        anim = M.AnimationOptions()
        anim.set_duration_ms(self.args.seconds * 1000)
        upd.set_animation(anim)
        t0 = time.monotonic()
        await call(self.map, "update_camera", upd)
        await asyncio.sleep(self.args.seconds + 0.5)
        frames = [f for f in self.frames if f[0] - t0 <= self.args.seconds]
        gaps = sorted((b[0] - a[0]) * 1000 for a, b in zip(frames, frames[1:]))
        lat = sorted(f[1] for f in frames)

        def q(v, p):
            return round(v[min(len(v) - 1, int(len(v) * p))], 1) if v else None

        row = {
            "ride": name,
            "fps": round(len(frames) / self.args.seconds, 1),
            "gap_median_ms": q(gaps, 0.5),
            "gap_p95_ms": q(gaps, 0.95),
            "gap_max_ms": gaps[-1] if gaps else None,
            "latency_median_ms": q(lat, 0.5),
            "latency_p95_ms": q(lat, 0.95),
            **mem(),
        }
        print(json.dumps(row), flush=True)
        return row

    async def run(self):
        await self.open()
        out = {"size": self.args.size, "style": self.args.style, "rides": []}
        for name, start, end, zoom in RIDES:
            out["rides"].append(await self.ride(name, start, end, zoom))
        out["dma_buf"] = self.info
        out["mem_end"] = mem()
        if self.args.out:
            with open(self.args.out, "w") as f:
                json.dump(out, f, indent=1)
        await call(self.session, "detach")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--style", required=True)
    p.add_argument("--size", default="1920x1080")
    p.add_argument("--seconds", type=float, default=6)
    p.add_argument("--out")
    args = p.parse_args()
    policy = GLibEventLoopPolicy()
    asyncio.set_event_loop_policy(policy)
    policy.get_event_loop().run_until_complete(Ring(args).run())


if __name__ == "__main__":
    main()
