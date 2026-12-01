"""Draw the TITAN technical maps from the world data (pure Python: zlib PNG + SVG; no numpy/matplotlib).

Reads 05_WORLD_DATA/*.json and derived/heightmap_513.r16 (run derive_world.py first).
Writes SVG (and, when Edge/Chrome is found, a PNG render) into 06_VISUAL_REFERENCES:
  00_MASTER_WORLD/TITAN_WORLD_MASTER_CODE_001          master map: relief, water, districts, roads, rail, POIs, grid, legend
  00_MASTER_WORLD/TITAN_WORLD_REFERENCE_FOR_AI_001     clean relief + roads, no text (image-model reference)
  03_DISTRICT_MAPS/TITAN_DISTRICT_BOUNDARY_CODE_001    colour-coded district boundaries + ids
  02_TERRAIN_BLUEPRINTS/TITAN_ELEVATION_CODE_001       hypsometric tint + 50 m contours
  10_TRANSPORTATION/TITAN_TRANSPORT_CODE_001           roads by class, rail, bridges, tunnels, ports, helipads, cableways
  09_UNDERGROUND/TITAN_UNDERGROUND_CODE_001            metro lines/stations, mall, drains, service corridors, caverns
  21_ROBLOX_IMPLEMENTATION/TITAN_CHUNK_GRID_CODE_001   256 build chunks by budget tier + precision rings
  00_MASTER_WORLD/TITAN_ACCESSIBILITY_CODE_001         building access tiers by district + landmark tiers
  00_MASTER_WORLD/TITAN_GAMEPLAY_CODE_001              play areas per mode, vehicle and pedestrian routes
"""
import base64
import json
import math
import os
import shutil
import struct
import subprocess
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "..", "08_BLENDER_SCRIPTS", "titan_lib")))
import titan_world as tw  # noqa: E402

VR = os.path.join(tw.TITAN_ROOT, "06_VISUAL_REFERENCES")
DER = os.path.join(tw.WORLD_DATA, "derived")
MAP = 1600          # map size in px  (5 m / px)
OX, OY = 60, 90     # map offset in canvas
W, H = 2360, 1760   # canvas
K = MAP / 8000.0


def P(x, y):
    return (OX + (x + 4000) * K, OY + (4000 - y) * K)


def pts(poly):
    return " ".join(f"{P(x, y)[0]:.1f},{P(x, y)[1]:.1f}" for x, y in [(p[0], p[1]) for p in poly])


def esc(s):
    return str(s).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


# ------------------------------------------------------------------ data
dm = tw.load("district_manifest")
tn = tw.load("transportation_network")
ug = tw.load("underground_network")
wc = tw.load("water_config")
meta, HM = tw.read_heightmap_r16(os.path.join(DER, "heightmap_513.r16"))
NH = meta["size"]
WM = open(os.path.join(DER, "watermask_513.u8"), "rb").read()
DMAP = {d["id"]: d for d in dm["districts"]}
SURF = [d for d in dm["districts"] if d["layer"] == "surface"]


def h_at(r, c):
    return HM[min(max(r, 0), NH - 1)][min(max(c, 0), NH - 1)]


# ------------------------------------------------------------------ raster base
BIOME_RGB = {"urban": (168, 160, 150), "suburban": (176, 178, 150), "industrial": (150, 146, 140),
             "coastal": (186, 182, 160), "forest": (62, 96, 58), "farmland": (170, 168, 104),
             "desert": (214, 184, 132), "alpine": (120, 128, 104)}


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


HYPSO = [(-40, (20, 60, 100)), (0, (50, 110, 150)), (0.01, (120, 160, 110)), (40, (140, 170, 110)),
         (120, (180, 180, 120)), (250, (190, 160, 110)), (450, (160, 130, 100)), (700, (150, 140, 135)),
         (850, (225, 225, 228)), (1200, (255, 255, 255))]


def hypso(z):
    for (z0, c0), (z1, c1) in zip(HYPSO, HYPSO[1:]):
        if z <= z1:
            return lerp(c0, c1, max(0.0, min(1.0, (z - z0) / ((z1 - z0) or 1))))
    return HYPSO[-1][1]


def district_grid():
    g = [[None] * NH for _ in range(NH)]
    sp = 8000 / (NH - 1)
    for r in range(NH):
        y = 4000 - r * sp
        for c in range(NH):
            d = tw.district_at(-4000 + c * sp, y)
            g[r][c] = d
    return g


DG = district_grid()


def raster(mode, size=1024):
    """mode: 'natural' (biome-tinted relief) or 'hypso' (elevation tint)."""
    sc = (NH - 1) / (size - 1)
    rows = []
    az, alt = math.radians(315), math.radians(45)
    lx, ly, lz = math.cos(alt) * math.sin(az), math.cos(alt) * math.cos(az), math.sin(alt)
    cellm = 8000 / (NH - 1)
    for py in range(size):
        r = int(round(py * sc))
        row = bytearray()
        for px in range(size):
            c = int(round(px * sc))
            z = h_at(r, c)
            wv = WM[min(r, NH - 1) * NH + min(c, NH - 1)]
            dzdx = (h_at(r, c + 1) - h_at(r, c - 1)) / (2 * cellm) * 1.6
            dzdy = (h_at(r - 1, c) - h_at(r + 1, c)) / (2 * cellm) * 1.6
            nx, ny, nz = -dzdx, -dzdy, 1.0
            nl = math.sqrt(nx * nx + ny * ny + nz * nz)
            shade = max(0.0, (nx * lx + ny * ly + nz * lz) / nl)
            shade = 0.55 + 0.6 * shade
            if wv == 1:
                depth = max(0.0, -z)
                col = lerp((84, 150, 178), (28, 70, 112), min(1.0, depth / 30))
                shade = 1.0
            elif wv in (2, 3):
                col = (60, 120, 160) if wv == 2 else (70, 135, 170)
                shade = 1.0
            elif wv == 4:
                col = (100, 135, 130)
                shade = 1.0
            elif mode == "hypso":
                col = hypso(z)
            else:
                d = DG[r][c]
                biome = d["biome"] if d else ("alpine" if z > 400 else "forest" if z > 120 else "suburban")
                col = BIOME_RGB.get(biome, (150, 150, 140))
                if z > 760:
                    col = lerp(col, (245, 246, 248), min(1.0, (z - 760) / 120))
                elif z > 500 and (not d or d["biome"] in ("alpine", "forest")):
                    col = lerp(col, (128, 124, 118), min(1.0, (z - 500) / 260))
            row += bytes(max(0, min(255, int(v * shade))) for v in col)
        rows.append(bytes(row))
    return png_bytes(size, size, rows)


def png_bytes(w, h, rows):
    raw = b"".join(b"\x00" + r for r in rows)

    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


# ------------------------------------------------------------------ contours (marching squares on a 257 grid)
def contours(step=50, n=257):
    s = (NH - 1) // (n - 1)
    g = [[h_at(r * s, c * s) for c in range(n)] for r in range(n)]
    cell = 8000 / (n - 1)
    out = {}
    lo = int(math.ceil(min(min(r) for r in g) / step)) * step
    hi = int(max(max(r) for r in g) // step) * step
    for lev in range(max(step, lo), hi + 1, step):
        segs = []
        for r in range(n - 1):
            for c in range(n - 1):
                v = [g[r][c], g[r][c + 1], g[r + 1][c + 1], g[r + 1][c]]
                idx = sum(1 << i for i in range(4) if v[i] >= lev)
                if idx in (0, 15):
                    continue
                corners = [(c, r), (c + 1, r), (c + 1, r + 1), (c, r + 1)]
                ps = []
                for e in range(4):
                    a, b = e, (e + 1) % 4
                    if (v[a] >= lev) != (v[b] >= lev):
                        t = (lev - v[a]) / (v[b] - v[a])
                        cx = corners[a][0] + (corners[b][0] - corners[a][0]) * t
                        cy = corners[a][1] + (corners[b][1] - corners[a][1]) * t
                        ps.append((-4000 + cx * cell, 4000 - cy * cell))
                for i in range(0, len(ps) - 1, 2):
                    segs.append((ps[i], ps[i + 1]))
        out[lev] = segs
    return out


# ------------------------------------------------------------------ svg helpers
class Svg:
    def __init__(self, title, subtitle):
        self.e = []
        self.title, self.subtitle = title, subtitle

    def add(self, s):
        self.e.append(s)

    def image(self, png):
        b64 = base64.b64encode(png).decode()
        self.add(f'<image x="{OX}" y="{OY}" width="{MAP}" height="{MAP}" preserveAspectRatio="none" '
                 f'href="data:image/png;base64,{b64}"/>')

    def frame(self):
        self.add(f'<rect x="{OX}" y="{OY}" width="{MAP}" height="{MAP}" fill="none" stroke="#111" stroke-width="2"/>')

    def grid(self, km_labels=True, chunks=False):
        if chunks:
            for i in range(17):
                x = OX + i * MAP / 16
                y = OY + i * MAP / 16
                self.add(f'<line x1="{x}" y1="{OY}" x2="{x}" y2="{OY + MAP}" stroke="#000" stroke-opacity="0.18" stroke-width="0.6"/>')
                self.add(f'<line x1="{OX}" y1="{y}" x2="{OX + MAP}" y2="{y}" stroke="#000" stroke-opacity="0.18" stroke-width="0.6"/>')
        for i in range(9):
            x = OX + i * MAP / 8
            y = OY + i * MAP / 8
            self.add(f'<line x1="{x}" y1="{OY}" x2="{x}" y2="{OY + MAP}" stroke="#000" stroke-opacity="0.45" stroke-width="1"/>')
            self.add(f'<line x1="{OX}" y1="{y}" x2="{OX + MAP}" y2="{y}" stroke="#000" stroke-opacity="0.45" stroke-width="1"/>')
        if km_labels:
            for i in range(8):
                cx = OX + (i + 0.5) * MAP / 8
                cy = OY + (i + 0.5) * MAP / 8
                self.add(f'<text x="{cx}" y="{OY - 8}" class="g">{"ABCDEFGH"[i]}</text>')
                self.add(f'<text x="{cx}" y="{OY + MAP + 22}" class="g">{"ABCDEFGH"[i]}</text>')
                self.add(f'<text x="{OX - 20}" y="{cy + 6}" class="g">{i + 1}</text>')
                self.add(f'<text x="{OX + MAP + 20}" y="{cy + 6}" class="g">{i + 1}</text>')
            for i in range(9):
                v = -4000 + i * 1000
                self.add(f'<text x="{OX + i * MAP / 8}" y="{OY + MAP + 40}" class="t" text-anchor="middle">{v:+d}</text>')
                self.add(f'<text x="{OX - 8}" y="{OY + i * MAP / 8 + 4}" class="t" text-anchor="end">{-v:+d}</text>')

    def scale_north(self):
        x0, y0 = OX + MAP - 330, OY + MAP - 40
        self.add(f'<rect x="{x0 - 12}" y="{y0 - 30}" width="320" height="58" fill="#fff" fill-opacity="0.85" rx="4"/>')
        for i in range(4):
            fill = "#111" if i % 2 == 0 else "#fff"
            self.add(f'<rect x="{x0 + i * 50}" y="{y0}" width="50" height="8" fill="{fill}" stroke="#111"/>')
        self.add(f'<text x="{x0}" y="{y0 - 6}" class="t">0</text><text x="{x0 + 100}" y="{y0 - 6}" class="t" text-anchor="middle">500</text>'
                 f'<text x="{x0 + 200}" y="{y0 - 6}" class="t" text-anchor="middle">1000 m</text>'
                 f'<text x="{x0}" y="{y0 + 22}" class="t">1 km = 3,570 studs  |  1 px = 5 m</text>')
        nx, ny = OX + MAP - 40, OY + 50
        self.add(f'<circle cx="{nx}" cy="{ny}" r="26" fill="#fff" fill-opacity="0.85" stroke="#111"/>'
                 f'<path d="M{nx},{ny - 22} L{nx + 9},{ny + 10} L{nx},{ny + 4} L{nx - 9},{ny + 10} Z" fill="#111"/>'
                 f'<text x="{nx}" y="{ny + 22}" class="t" text-anchor="middle" font-weight="bold">N</text>')

    def header(self):
        self.add(f'<text x="{OX}" y="36" font-size="30" font-weight="bold" fill="#111">{esc(self.title)}</text>')
        self.add(f'<text x="{OX}" y="62" font-size="15" fill="#333">{esc(self.subtitle)}</text>')

    def legend(self, items, x=OX + MAP + 50, y=OY, title="Legend", width=None):
        width = width or (W - x - 20)
        hgt = 34 + 22 * len(items)
        self.add(f'<rect x="{x - 12}" y="{y - 8}" width="{width}" height="{hgt}" fill="#fff" stroke="#999" rx="6"/>')
        self.add(f'<text x="{x}" y="{y + 16}" font-size="17" font-weight="bold">{esc(title)}</text>')
        for i, (sw, label) in enumerate(items):
            yy = y + 38 + i * 22
            self.add(sw.format(x=x, y=yy))
            self.add(f'<text x="{x + 46}" y="{yy + 5}" class="t">{esc(label)}</text>')
        return y + hgt + 14

    def text_block(self, lines, x, y, size=13):
        for i, ln in enumerate(lines):
            self.add(f'<text x="{x}" y="{y + i * (size + 5)}" font-size="{size}" fill="#222">{esc(ln)}</text>')

    def save(self, rel):
        path = os.path.join(VR, rel + ".svg")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        css = ('<style>text{font-family:Segoe UI,Arial,sans-serif} .g{font-size:18px;font-weight:bold;text-anchor:middle;fill:#111}'
               ' .t{font-size:12.5px;fill:#222} .lbl{font-size:13px;font-weight:bold;fill:#111;text-anchor:middle;'
               'paint-order:stroke;stroke:#fff;stroke-width:3.5px} .sm{font-size:10.5px;fill:#111;text-anchor:middle;'
               'paint-order:stroke;stroke:#fff;stroke-width:3px}</style>')
        body = "\n".join(self.e)
        with open(path, "w", encoding="utf-8") as f:
            f.write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">{css}'
                    f'<rect width="{W}" height="{H}" fill="#f4f2ee"/>{body}</svg>')
        return path


SW_LINE = '<line x1="{x}" y1="{y}" x2="{{x2}}" y2="{y}" stroke="COL" stroke-width="WID" DASH/>'


def sw_line(col, wid, dash=""):
    d = f'stroke-dasharray="{dash}"' if dash else ""
    return '<line x1="{x}" y1="{y}" x2="' + "{x}" + '" y2="{y}"/>' if False else \
        f'<line x1="{{x}}" y1="{{y}}" x2="{{x}}" y2="{{y}}" stroke="{col}" stroke-width="{wid}" {d} transform="translate(0,0)"/>'


def legend_line(col, wid, dash=""):
    d = f' stroke-dasharray="{dash}"' if dash else ""
    return '<path d="M{x},{y} h36" stroke="' + col + '" stroke-width="' + str(wid) + '"' + d + ' fill="none"/>'


def legend_box(fill, stroke="#333", op=1.0):
    return '<rect x="{x}" y="{y}" width="36" height="12" transform="translate(0,-6)" fill="' + fill + \
           f'" fill-opacity="{op}" stroke="' + stroke + '"/>'


def legend_dot(fill, r=6, stroke="#111"):
    return '<circle cx="{x}" cy="{y}" r="' + str(r) + '" transform="translate(18,0)" fill="' + fill + '" stroke="' + stroke + '"/>'


ROAD_STYLE = {"HWY": ("#e0a020", 4.2), "RUR": ("#e8c860", 2.6), "ART": ("#ffffff", 2.8), "COL": ("#fafafa", 1.8),
              "LOC": ("#ffffff", 1.4), "LANE": ("#ffffff", 1.2), "SRV": ("#dddddd", 1.2), "DRT": ("#9b7b52", 1.8),
              "TRL": ("#7a5a3a", 1.0)}
DIST_COLOURS = ["#e6194b", "#3cb44b", "#ffe119", "#4363d8", "#f58231", "#911eb4", "#46f0f0", "#f032e6", "#bcf60c",
                "#fabebe", "#008080", "#e6beff", "#9a6324", "#fffac8", "#800000", "#aaffc3", "#808000", "#ffd8b1",
                "#000075", "#808080", "#ff7f50", "#2e8b57", "#daa520", "#4682b4", "#c71585", "#556b2f", "#8b4513",
                "#20b2aa", "#b22222", "#5f9ea0", "#d2691e", "#6a5acd", "#9acd32", "#ff1493", "#1e90ff"]


def dcol(d):
    return DIST_COLOURS[int(d["id"][1:]) - 1]


def draw_water_lines(s):
    for rv in wc["rivers"]:
        col = "#3d86b8" if not rv["id"].startswith("CANAL") else "#4aa0c8"
        s.add(f'<polyline points="{pts(rv["path"])}" fill="none" stroke="{col}" stroke-width="{max(1.5, rv["width_m"] * K)}" stroke-linejoin="round"/>')


def draw_roads(s, minimal=False, structures=True):
    order = ["TRL", "DRT", "SRV", "LANE", "LOC", "COL", "ART", "RUR", "HWY"]
    for cls in order:
        col, wid = ROAD_STYLE[cls]
        for rd in tn["roads"]:
            if rd["class"] != cls:
                continue
            dash = ' stroke-dasharray="6,4"' if cls in ("DRT", "TRL") else ""
            if cls in ("HWY", "ART", "RUR"):
                s.add(f'<polyline points="{pts(rd["polyline_m"])}" fill="none" stroke="#222" stroke-width="{wid + 2}" stroke-linejoin="round" stroke-opacity="0.75"/>')
            s.add(f'<polyline points="{pts(rd["polyline_m"])}" fill="none" stroke="{col}" stroke-width="{wid}" stroke-linejoin="round"{dash}/>')
    if not structures:
        return
    for br in tn["bridges"]:
        if "from" in br:
            a, b = P(*br["from"]), P(*br["to"])
            s.add(f'<line x1="{a[0]}" y1="{a[1]}" x2="{b[0]}" y2="{b[1]}" stroke="#111" stroke-width="7" stroke-opacity="0.35"/>')
            s.add(f'<line x1="{a[0]}" y1="{a[1]}" x2="{b[0]}" y2="{b[1]}" stroke="#f5f5f5" stroke-width="3"/>')
    for tnl in tn["tunnels"]:
        a, b = P(*tnl["from"]), P(*tnl["to"])
        s.add(f'<line x1="{a[0]}" y1="{a[1]}" x2="{b[0]}" y2="{b[1]}" stroke="#333" stroke-width="3" stroke-dasharray="4,3"/>')


def draw_rail(s, opacity=1.0):
    for rl in tn["rail_lines"]:
        s.add(f'<polyline points="{pts(rl["polyline_m"])}" fill="none" stroke="#2b2b2b" stroke-width="3.2" stroke-opacity="{opacity}"/>')
        s.add(f'<polyline points="{pts(rl["polyline_m"])}" fill="none" stroke="#ffffff" stroke-width="1.6" stroke-dasharray="6,6" stroke-opacity="{opacity}"/>')


def draw_metro(s, width=3.0, labels=False, opacity=1.0):
    smap = {st["id"]: st for st in ug["metro_stations"]}
    for ln in ug["metro_lines"]:
        s.add(f'<polyline points="{pts(ln["polyline_m"])}" fill="none" stroke="{ln["colour"]}" stroke-width="{width}" stroke-opacity="{opacity}" stroke-linejoin="round"/>')
    for st in ug["metro_stations"]:
        x, y = P(*st["pos_m"])
        big = len(st["lines"]) > 1
        s.add(f'<circle cx="{x}" cy="{y}" r="{7 if big else 4.5}" fill="#fff" stroke="#111" stroke-width="{2 if big else 1.4}"/>')
        if labels:
            s.add(f'<text x="{x + 9}" y="{y - 7}" class="sm" text-anchor="start">{esc(st["name"])}</text>')


def draw_district_outlines(s, fill=False, labels=True, width=1.6, colour=None, opacity=0.28):
    for d in SURF:
        for r in d["rects"]:
            x0, y0 = P(r[0], r[3])
            x1, y1 = P(r[1], r[2])
            c = colour or dcol(d)
            f = f'fill="{c}" fill-opacity="{opacity}"' if fill else 'fill="none"'
            s.add(f'<rect x="{x0}" y="{y0}" width="{x1 - x0}" height="{y1 - y0}" {f} stroke="{c}" stroke-width="{width}" stroke-dasharray="7,3"/>')
    if labels:
        for d in SURF:
            r = max(d["rects"], key=lambda r: (r[1] - r[0]) * (r[3] - r[2]))
            cx, cy = P((r[0] + r[1]) / 2, (r[2] + r[3]) / 2)
            s.add(f'<text x="{cx}" y="{cy - 2}" class="lbl">{d["id"][1:]}</text>')
            short = d["name"] if len(d["name"]) < 22 else d["name"][:21] + "."
            s.add(f'<text x="{cx}" y="{cy + 12}" class="sm">{esc(short)}</text>')


def numbered_landmarks():
    return [lm for lm in dm["landmarks"]]


def draw_landmarks(s, numbered=True):
    for i, lm in enumerate(numbered_landmarks(), 1):
        x, y = P(lm["pos_m"][0], lm["pos_m"][1])
        s.add(f'<circle cx="{x}" cy="{y}" r="6.5" fill="#c0392b" stroke="#fff" stroke-width="1.5"/>')
        if numbered:
            s.add(f'<text x="{x}" y="{y + 3.5}" font-size="8.5" fill="#fff" text-anchor="middle" font-weight="bold">{i}</text>')


def try_png(svg_path):
    for exe in [r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
                r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
                r"C:\Program Files\Google\Chrome\Application\chrome.exe", shutil.which("msedge") or ""]:
        if exe and os.path.exists(exe):
            png = svg_path[:-4] + ".png"
            url = "file:///" + svg_path.replace("\\", "/")
            try:
                subprocess.run([exe, "--headless=new", "--disable-gpu", "--hide-scrollbars", f"--screenshot={png}",
                                f"--window-size={W},{H}", "--force-device-scale-factor=1", url],
                               check=True, timeout=120, capture_output=True)
                return png if os.path.exists(png) else None
            except Exception as e:  # noqa: BLE001
                print("png render failed:", e)
                return None
    return None


# ================================================================== maps
def master(natural_png):
    s = Svg("PROJECT TITAN: ZERO FRONTIER - Master World Map v1.0 (authoritative)",
            "8 x 8 km | origin (0,0) = map centre at sea level | +X east, +Y north | grid 1 km (A-H, 1-8) | "
            "drawn by code from 05_WORLD_DATA (draw_maps.py) - this map is the source of geography for every image")
    s.header()
    s.image(natural_png)
    draw_water_lines(s)
    draw_district_outlines(s, fill=False, labels=False, width=1.2, colour="#222")
    draw_rail(s)
    draw_roads(s)
    draw_metro(s, width=2.0, opacity=0.55)
    draw_landmarks(s)
    for d in SURF:
        r = max(d["rects"], key=lambda r: (r[1] - r[0]) * (r[3] - r[2]))
        cx, cy = P((r[0] + r[1]) / 2, (r[2] + r[3]) / 2)
        s.add(f'<text x="{cx}" y="{cy - 14}" class="lbl">{d["id"]} {esc(d["name"])}</text>')
    s.grid()
    s.frame()
    s.scale_north()
    y = s.legend([(legend_line("#e0a020", 4), "Expressway (HWY)"), (legend_line("#e8c860", 3), "Rural highway"),
                  (legend_line("#ffffff", 3), "Arterial / collector"), (legend_line("#9b7b52", 2, "6,4"), "Dirt road / track"),
                  (legend_line("#333", 3, "4,3"), "Tunnel"), (legend_line("#f5f5f5", 5), "Major bridge"),
                  (legend_line("#2b2b2b", 3), "Railway (dashed white core)"), (legend_line("#C0392B", 2), "Metro (underground)"),
                  (legend_line("#3d86b8", 3), "River / canal"), (legend_line("#222", 1.2, "7,3"), "District boundary"),
                  (legend_dot("#c0392b"), "Landmark (number = index below)")], y=OY)
    lms = numbered_landmarks()
    col_w = (W - (OX + MAP + 38)) // 2
    s.add(f'<text x="{OX + MAP + 38}" y="{y + 10}" font-size="16" font-weight="bold">Landmarks ({len(lms)})</text>')
    half = (len(lms) + 1) // 2
    for i, lm in enumerate(lms):
        cx = OX + MAP + 38 + (i // half) * col_w
        cy = y + 30 + (i % half) * 14.6
        s.add(f'<text x="{cx}" y="{cy}" font-size="10.5" fill="#222">{i + 1:>2}. {esc(lm["name"][:28])} ({esc(lm["district"])})</text>')
    return s.save("00_MASTER_WORLD/TITAN_WORLD_MASTER_CODE_001")


def reference_for_ai(natural_png):
    s = Svg("", "")
    s.image(natural_png)
    draw_water_lines(s)
    draw_rail(s)
    draw_roads(s, structures=True)
    s.frame()
    s.e.insert(0, "")
    path = s.save("00_MASTER_WORLD/TITAN_WORLD_REFERENCE_FOR_AI_001")
    return path


def district_map(natural_png):
    s = Svg("TITAN - District Boundary Blueprint v1.0", "35 districts (32 surface + 3 underground: D21 Metro, D22 Concourse Below, "
            "D31 Caverns shown hatched) | boundaries are authoritative rectangles from district_manifest.json")
    s.header()
    s.image(natural_png)
    s.add(f'<rect x="{OX}" y="{OY}" width="{MAP}" height="{MAP}" fill="#fff" fill-opacity="0.35"/>')
    draw_district_outlines(s, fill=True, labels=True, width=2.2, opacity=0.42)
    for d in dm["districts"]:
        if d["layer"] == "underground" and d["id"] != "D21":
            r = d["rects"][0]
            x0, y0 = P(r[0], r[3])
            x1, y1 = P(r[1], r[2])
            s.add(f'<rect x="{x0}" y="{y0}" width="{x1 - x0}" height="{y1 - y0}" fill="none" stroke="#000" stroke-width="2.4" stroke-dasharray="2,4"/>')
            s.add(f'<text x="{(x0 + x1) / 2}" y="{y1 - 6}" class="sm">{d["id"]} (underground)</text>')
    s.grid()
    s.frame()
    s.scale_north()
    items = [(legend_box(dcol(d), dcol(d), 0.6), f'{d["id"]} {d["name"]}') for d in SURF]
    s.legend(items, y=OY, title="Surface districts")
    return s.save("03_DISTRICT_MAPS/TITAN_DISTRICT_BOUNDARY_CODE_001")


def elevation_map(hypso_png, cont):
    s = Svg("TITAN - Terrain & Elevation Blueprint v1.0", f"Hypsometric tint + 50 m contours (bold every 250 m) from "
            f"derived/heightmap_513.r16 | range {meta['min_m']:.0f} m to {meta['max_m']:.0f} m | sea level 0 m")
    s.header()
    s.image(hypso_png)
    for lev, segs in cont.items():
        bold = lev % 250 == 0
        d = " ".join(f"M{P(*a)[0]:.1f},{P(*a)[1]:.1f}L{P(*b)[0]:.1f},{P(*b)[1]:.1f}" for a, b in segs)
        if d:
            s.add(f'<path d="{d}" stroke="#3b2a1a" stroke-opacity="{0.65 if bold else 0.3}" stroke-width="{1.2 if bold else 0.6}" fill="none"/>')
    draw_water_lines(s)
    tc = tw.load("terrain_config")
    for a in tc["anchors"]:
        if a["name"]:
            x, y = P(a["x"], a["y"])
            s.add(f'<path d="M{x},{y - 7} L{x + 6},{y + 4} L{x - 6},{y + 4} Z" fill="#111"/>')
            s.add(f'<text x="{x}" y="{y + 17}" class="sm">{esc(a["name"])} {a["z"]} m</text>')
    for lk in wc["lakes"]:
        cx = sum(p[0] for p in lk["polygon"]) / len(lk["polygon"])
        cy = sum(p[1] for p in lk["polygon"]) / len(lk["polygon"])
        x, y = P(cx, cy)
        s.add(f'<text x="{x}" y="{y}" class="lbl">{esc(lk["name"])} (surface {lk["surface_m"]:.0f} m)</text>')
    s.grid()
    s.frame()
    s.scale_north()
    items = [(legend_box("#%02x%02x%02x" % hypso(z)), f"{z} m") for z in (0, 20, 60, 120, 250, 450, 700, 850, 1100)]
    items += [(legend_box("#1c4670"), "Sea (depth shaded)"), (legend_box("#3c78a0"), "Reservoir / river"),
              (legend_box("#648782"), "Flood zone (1.6 m water)"), (legend_line("#3b2a1a", 1.2), "Contour 250 m"),
              (legend_line("#3b2a1a", 0.6), "Contour 50 m")]
    y = s.legend(items, y=OY, title="Elevation (m above sea level)")
    s.text_block(["Notes", "- Heights are the v0 blockout field (titan_world.TerrainField).",
                  "- Urban districts are flattened to their base elevation.",
                  "- Ashfall Escarpment: ~170 m step at x = 3200.",
                  "- Halden Dam crest 292 m holds the reservoir at 285 m.",
                  "- Roblox Y (studs) = elevation x 3.57."], OX + MAP + 38, y + 10)
    return s.save("02_TERRAIN_BLUEPRINTS/TITAN_ELEVATION_CODE_001")


def transport_map(natural_png):
    s = Svg("TITAN - Transportation Network Blueprint v1.0", "Roads by class, railways, metro, bridges, tunnels, ports, "
            "helipads, cableways | ids match transportation_network.json")
    s.header()
    s.image(natural_png)
    s.add(f'<rect x="{OX}" y="{OY}" width="{MAP}" height="{MAP}" fill="#fff" fill-opacity="0.45"/>')
    draw_water_lines(s)
    draw_rail(s)
    draw_roads(s)
    draw_metro(s, width=2.4, opacity=0.8)
    for rd in tn["roads"]:
        p = rd["polyline_m"][len(rd["polyline_m"]) // 2]
        x, y = P(*p)
        s.add(f'<text x="{x}" y="{y - 5}" class="sm" font-weight="bold">{rd["id"]}</text>')
    for br in tn["bridges"]:
        at = br.get("at") or [(br["from"][0] + br["to"][0]) / 2, (br["from"][1] + br["to"][1]) / 2]
        x, y = P(*at)
        s.add(f'<rect x="{x - 4}" y="{y - 4}" width="8" height="8" fill="#fff" stroke="#111" stroke-width="1.4"/>')
    for st in tn["rail_stations"]:
        x, y = P(*st["pos"])
        s.add(f'<rect x="{x - 6}" y="{y - 6}" width="12" height="12" fill="#2b2b2b" stroke="#fff"/>')
        s.add(f'<text x="{x}" y="{y + 18}" class="sm">{esc(st["id"])}</text>')
    for pt in tn["ports"]:
        x, y = P(*pt["pos"])
        s.add(f'<circle cx="{x}" cy="{y}" r="6" fill="#1f6fb2" stroke="#fff"/><text x="{x}" y="{y + 3.5}" font-size="8" fill="#fff" text-anchor="middle">⚓</text>')
    for hp in tn["aviation"]["helipads"]:
        x, y = P(hp["pos"][0], hp["pos"][1])
        s.add(f'<circle cx="{x}" cy="{y}" r="6" fill="#fff" stroke="#111"/><text x="{x}" y="{y + 3.5}" font-size="8.5" text-anchor="middle" font-weight="bold">H</text>')
    for rw in tn["aviation"]["runways"]:
        a, b = P(*rw["from"]), P(*rw["to"])
        s.add(f'<line x1="{a[0]}" y1="{a[1]}" x2="{b[0]}" y2="{b[1]}" stroke="#333" stroke-width="{max(3, rw["width_m"] * K)}"/>')
        s.add(f'<line x1="{a[0]}" y1="{a[1]}" x2="{b[0]}" y2="{b[1]}" stroke="#fff" stroke-width="0.8" stroke-dasharray="5,5"/>')
    for cc in tn["cable_transport"]:
        a, b = P(*cc["from"]["pos"][:2]), P(*cc["to"]["pos"][:2])
        s.add(f'<line x1="{a[0]}" y1="{a[1]}" x2="{b[0]}" y2="{b[1]}" stroke="#8e44ad" stroke-width="2.2" stroke-dasharray="2,3"/>')
        s.add(f'<text x="{(a[0] + b[0]) / 2}" y="{(a[1] + b[1]) / 2 - 6}" class="sm">{cc["id"]}</text>')
    s.grid()
    s.frame()
    s.scale_north()
    y = s.legend([(legend_line("#e0a020", 4), "Expressway (6 lanes, 28 m)"), (legend_line("#e8c860", 3), "Rural highway (10 m)"),
                  (legend_line("#ffffff", 3), "Arterial (18 m) / collector (11 m)"), (legend_line("#9b7b52", 2, "6,4"), "Dirt / haul road"),
                  (legend_line("#333", 3, "4,3"), "Road tunnel"), (legend_box("#fff"), "Bridge"),
                  (legend_line("#2b2b2b", 3), "Railway (RL1 mainline, RL2 freight, RL3 airport)"),
                  (legend_box("#2b2b2b"), "Rail station / yard"), (legend_line("#C0392B", 2.4), "Metro M1 Red"),
                  (legend_line("#2F6E8F", 2.4), "Metro M2 Blue"), (legend_line("#3C8A3C", 2.4), "Metro M3 Green"),
                  (legend_dot("#1f6fb2"), "Port / boat launch"), (legend_dot("#fff"), "Helipad"),
                  (legend_line("#333", 4), "Runway"), (legend_line("#8e44ad", 2.2, "2,3"), "Cable car / funicular")], y=OY)
    lines = ["Road ids:"] + [f"{r['id']}: {r['name']} ({r['class']})" for r in tn["roads"]]
    s.text_block(lines, OX + MAP + 38, y + 10, size=11)
    return s.save("10_TRANSPORTATION/TITAN_TRANSPORT_CODE_001")


def underground_map(natural_png):
    s = Svg("TITAN - Underground Network Blueprint v1.0", "Metro (B3/B4), Concourse Below mall (B1-B2), drains, service "
            "corridors, garages, labs, caverns | depths in underground_network.json")
    s.header()
    s.image(natural_png)
    s.add(f'<rect x="{OX}" y="{OY}" width="{MAP}" height="{MAP}" fill="#0b1420" fill-opacity="0.72"/>')
    draw_district_outlines(s, labels=False, width=0.8, colour="#7f8c8d")
    col = {"drainage channel": "#5dade2", "drainage": "#5dade2", "service corridor": "#f5b041",
           "abandoned flooded metro spur": "#48c9b0"}
    for f in ug["facilities"]:
        if "polyline_m" in f:
            c = col.get(f["type"], "#bbb")
            dash = ' stroke-dasharray="5,3"' if "flooded" in f["type"] else ""
            s.add(f'<polyline points="{pts(f["polyline_m"])}" fill="none" stroke="{c}" stroke-width="3"{dash}/>')
        elif "rect_m" in f:
            r = f["rect_m"]
            x0, y0 = P(r[0], r[3])
            x1, y1 = P(r[1], r[2])
            s.add(f'<rect x="{x0}" y="{y0}" width="{x1 - x0}" height="{y1 - y0}" fill="#e67e22" fill-opacity="0.45" stroke="#e67e22" stroke-width="2"/>')
            s.add(f'<text x="{(x0 + x1) / 2}" y="{y1 + 14}" class="sm">Concourse Below (D22)</text>')
        elif "pos_m" in f:
            x, y = P(*f["pos_m"][:2])
            s.add(f'<rect x="{x - 6}" y="{y - 6}" width="12" height="12" fill="#f1c40f" stroke="#111"/>')
            s.add(f'<text x="{x + 9}" y="{y + 16}" class="sm" text-anchor="start">{esc(f["id"])}</text>')
    draw_metro(s, width=4.0, labels=True)
    cv = ug["caverns"]
    nodes = {n["id"]: n for n in cv["nodes"]}
    for a, b in cv["passages"]:
        pa, pb = P(*nodes[a]["pos_m"][:2]), P(*nodes[b]["pos_m"][:2])
        s.add(f'<line x1="{pa[0]}" y1="{pa[1]}" x2="{pb[0]}" y2="{pb[1]}" stroke="#a569bd" stroke-width="3"/>')
    for n in cv["nodes"]:
        x, y = P(*n["pos_m"][:2])
        s.add(f'<circle cx="{x}" cy="{y}" r="5" fill="#a569bd" stroke="#fff"/>')
    s.grid()
    s.frame()
    s.scale_north()
    y = s.legend([(legend_line("#C0392B", 4), "M1 Red (B3, -16 m)"), (legend_line("#2F6E8F", 4), "M2 Blue (B4, -24 m)"),
                  (legend_line("#3C8A3C", 4), "M3 Green (B3, -16 m)"), (legend_dot("#fff"), "Station (large = interchange)"),
                  (legend_box("#e67e22", "#e67e22", 0.5), "Underground mall (B1/B2)"),
                  (legend_line("#5dade2", 3), "Drainage culvert / sewer"), (legend_line("#f5b041", 3), "Service corridor"),
                  (legend_line("#48c9b0", 3, "5,3"), "Flooded metro spur (dive)"), (legend_box("#f1c40f"), "Garage / lab / depot / bunker"),
                  (legend_line("#a569bd", 3), "Cavern passages (D31)")], y=OY)
    lines = ["Levels below street:", "B1 -5.5 m concourse, mall, parking", "B2 -11 m mall lower, parking, service",
             "B3 -16 m Red/Green platforms, culvert", "B4 -24 m Blue platforms, deep labs", "",
             f"{len(ug['metro_stations'])} metro stations, 3 lines; Union Plaza = triple interchange"]
    s.text_block(lines, OX + MAP + 38, y + 10)
    return s.save("09_UNDERGROUND/TITAN_UNDERGROUND_CODE_001")


def chunk_map(natural_png):
    ch = tw.load("world_chunks")["chunks"]
    s = Svg("TITAN - World Streaming & Chunking Map v1.0", "256 build chunks (500 m = 1,785 studs) by budget tier | rings: "
            "8,000-stud precision core and 14,280-stud edge | ids CH_Ccc_Rrr")
    s.header()
    s.image(natural_png)
    tier_col = {"T5_core": "#c0392b", "T4_urban": "#e67e22", "T3_industrial": "#f1c40f", "T2_suburban": "#27ae60",
                "T1_rural": "#2980b9", "T0_wild": "#7f8c8d"}
    for c in ch:
        x0, x1, y0, y1 = c["bounds_m"]
        a, b = P(x0, y1), P(x1, y0)
        op = 0.08 if c["land_pct"] < 5 else 0.42
        s.add(f'<rect x="{a[0]}" y="{a[1]}" width="{b[0] - a[0]}" height="{b[1] - a[1]}" fill="{tier_col[c["budget_tier"]]}" fill-opacity="{op}" stroke="#000" stroke-opacity="0.35" stroke-width="0.6"/>')
        s.add(f'<text x="{(a[0] + b[0]) / 2}" y="{(a[1] + b[1]) / 2 + 3}" font-size="8.5" text-anchor="middle" fill="#111">{c["col"]:02d}.{c["row"]:02d}</text>')
    o = P(0, 0)
    for rad, lab in ((8000, "8,000 studs: long-range combat core"), (14280, "14,280 studs: map edge")):
        r = rad / tw.STUDS_PER_M * K
        s.add(f'<circle cx="{o[0]}" cy="{o[1]}" r="{r}" fill="none" stroke="#111" stroke-width="2" stroke-dasharray="10,6"/>')
        s.add(f'<text x="{o[0]}" y="{o[1] - r + 16}" class="lbl">{lab}</text>')
    s.grid(km_labels=True, chunks=False)
    s.frame()
    s.scale_north()
    counts = {}
    for c in ch:
        counts[c["budget_tier"]] = counts.get(c["budget_tier"], 0) + 1
    items = [(legend_box(col, "#333", 0.5), f"{t} ({counts.get(t, 0)} chunks)") for t, col in tier_col.items()]
    y = s.legend(items, y=OY, title="Budget tier (lod_config.json)")
    s.text_block(["Label = column.row  (CH_C07_R09 -> 07.09)", "Chunk = one .blend + one Roblox Model",
                  "Streaming = per-instance (StreamingEnabled);", "chunks group content, they are not the",
                  "streaming unit. Interactive props = Atomic.", "Validation district VD-01 = chunks",
                  "CH_C06_R08 + CH_C06_R09 (Old Town)."], OX + MAP + 38, y + 10)
    return s.save("21_ROBLOX_IMPLEMENTATION/TITAN_CHUNK_GRID_CODE_001")


def access_map(natural_png):
    s = Svg("TITAN - Building Accessibility Map v1.0", "Colour = planned tier-A (fully enterable) buildings per km2 | "
            "landmark marker = access tier | quotas from district_manifest.json building_quotas")
    s.header()
    s.image(natural_png)
    s.add(f'<rect x="{OX}" y="{OY}" width="{MAP}" height="{MAP}" fill="#fff" fill-opacity="0.4"/>')
    for d in SURF:
        area = sum((r[1] - r[0]) * (r[3] - r[2]) for r in d["rects"]) / 1e6
        dens = d["building_quotas"]["A_enterable"] / area
        t = min(1.0, dens / 60)
        col = "#%02x%02x%02x" % lerp((230, 240, 230), (20, 110, 50), t)
        for r in d["rects"]:
            a, b = P(r[0], r[3]), P(r[1], r[2])
            s.add(f'<rect x="{a[0]}" y="{a[1]}" width="{b[0] - a[0]}" height="{b[1] - a[1]}" fill="{col}" fill-opacity="0.75" stroke="#333" stroke-width="0.8"/>')
        r = max(d["rects"], key=lambda r: (r[1] - r[0]) * (r[3] - r[2]))
        cx, cy = P((r[0] + r[1]) / 2, (r[2] + r[3]) / 2)
        q = d["building_quotas"]
        s.add(f'<text x="{cx}" y="{cy}" class="sm">{d["id"]} A{q["A_enterable"]} B{q["B_partial"]} C{q["C_roof_only"]}</text>')
    tc = {"A": "#27ae60", "B": "#f1c40f", "C": "#e67e22", "D": "#7f8c8d"}
    for lm in dm["landmarks"]:
        x, y = P(lm["pos_m"][0], lm["pos_m"][1])
        s.add(f'<circle cx="{x}" cy="{y}" r="5" fill="{tc[lm["access_tier"]]}" stroke="#111"/>')
    for st in ug["metro_stations"]:
        x, y = P(*st["pos_m"])
        s.add(f'<path d="M{x - 5},{y + 4} L{x},{y - 5} L{x + 5},{y + 4} Z" fill="#8e44ad" stroke="#fff"/>')
    s.grid()
    s.frame()
    s.scale_north()
    bc = tw.load("building_catalog")
    qt = bc["quota_totals"]
    y = s.legend([(legend_box("#146e32", "#333", 0.75), "High density of tier-A buildings"),
                  (legend_box("#e6f0e6", "#333", 0.75), "Low density"),
                  (legend_dot("#27ae60", 5), "Landmark tier A (fully enterable)"), (legend_dot("#f1c40f", 5), "Tier B (partial)"),
                  (legend_dot("#e67e22", 5), "Tier C (roof / exterior only)"),
                  ('<path d="M{x},{y} m13,4 l5,-9 l5,9 z" fill="#8e44ad"/>', "Underground entrance (metro)")], y=OY)
    s.text_block([f"Totals (long-term quotas): A {qt['A_enterable']}, B {qt['B_partial']}, C {qt['C_roof_only']}, D {qt['D_backdrop']}",
                  "Progressive targets: VD-01 6 -> Milestone D 30 -> G1 120 -> G2 220", "A = every built floor furnished, roof hatch",
                  "B = lobby + 1-2 floors + core + roof", "C = roof/fire-escape only, sealed with a reason", "D = skyline backdrop, never near streets"],
                 OX + MAP + 38, y + 10)
    return s.save("00_MASTER_WORLD/TITAN_ACCESSIBILITY_CODE_001")


def gameplay_map(natural_png):
    s = Svg("TITAN - World Gameplay Overview v1.0", "Play areas sized for player density (03_GAME_ANALYSIS lessons): "
            "16-32 players use 1-3 km2 zones; 64-128 use 6-16 km2 regions | free roam = whole map")
    s.header()
    s.image(natural_png)
    s.add(f'<rect x="{OX}" y="{OY}" width="{MAP}" height="{MAP}" fill="#fff" fill-opacity="0.3"/>')
    areas = [("PA_CORE_CITY", "Core City (16-32)", [-1150, 1150, -1150, 950], "#c0392b"),
             ("PA_OLDTOWN_LANTERN", "Old Town + Lantern (16)", [-1150, 400, -1100, -200], "#e74c3c"),
             ("PA_HARBOR_PORT", "Harbor + Eastport (16-32)", [900, 2650, -3150, -1650], "#2980b9"),
             ("PA_IRONWORKS", "Ironworks (16-32)", [1100, 3200, -2000, -300], "#f39c12"),
             ("PA_WEST_SIDE", "Westgate + Stadium + Wonderpier (32)", [-3600, -1300, -1700, 800], "#27ae60"),
             ("PA_HIGHLANDS", "Dam + Village + Highlands (32)", [-1700, 1600, 1900, 3700], "#8e44ad"),
             ("PA_EAST_FRONTIER", "Helix + Fields + Ashfall (64)", [1900, 3950, -2000, 2700], "#d35400"),
             ("PA_BIG_SOUTH", "Southern Front: city to airport (64-128)", [-2000, 3950, -3450, 950], "#2c3e50")]
    for aid, name, r, c in areas:
        a, b = P(r[0], r[3]), P(r[1], r[2])
        s.add(f'<rect x="{a[0]}" y="{a[1]}" width="{b[0] - a[0]}" height="{b[1] - a[1]}" fill="{c}" fill-opacity="0.12" stroke="{c}" stroke-width="3"/>')
        area = (r[1] - r[0]) * (r[3] - r[2]) / 1e6
        s.add(f'<text x="{a[0] + 8}" y="{a[1] + 18}" class="lbl" text-anchor="start" fill="{c}">{aid}: {esc(name)} - {area:.1f} km2</text>')
    draw_roads(s, structures=False)
    draw_rail(s, opacity=0.6)
    hub = P(0, -250)
    s.add(f'<circle cx="{hub[0]}" cy="{hub[1]}" r="16" fill="#f1c40f" stroke="#111" stroke-width="2"/>'
          f'<text x="{hub[0]}" y="{hub[1] + 32}" class="lbl">Social hub: Union Plaza</text>')
    s.grid()
    s.frame()
    s.scale_north()
    y = s.legend([(legend_box("#c0392b", "#c0392b", 0.2), "Small-mode play areas (1-3 km2)"),
                  (legend_box("#2c3e50", "#2c3e50", 0.2), "Large-mode regions (6-16 km2)"),
                  (legend_line("#e0a020", 4), "Vehicle routes (expressways)"), (legend_line("#ffffff", 3), "Urban vehicle + pedestrian"),
                  (legend_line("#9b7b52", 2, "6,4"), "Off-road / exploration tracks"), (legend_dot("#f1c40f", 8), "Social hub")], y=OY)
    s.text_block(["Play-area ids are proposals for 14_OPTIMIZATION and the", "mode design; each is a set of chunks and can be",
                  "served by its own Roblox place (reserved server)", "so a 16-player match never loads 64 km2.",
                  "", "Density targets (GAME_WORLD_DESIGN_LESSONS.md):", "aim >= 6-10 players per km2 in small modes."],
                 OX + MAP + 38, y + 10)
    return s.save("00_MASTER_WORLD/TITAN_GAMEPLAY_CODE_001")


def main():
    print("rendering rasters ...")
    nat = raster("natural")
    hyp = raster("hypso")
    with open(os.path.join(VR, "00_MASTER_WORLD", "TITAN_WORLD_RELIEF_BASE_001.png"), "wb") as f:
        f.write(nat)
    print("contours ...")
    cont = contours()
    outs = [master(nat), reference_for_ai(nat), district_map(nat), elevation_map(hyp, cont), transport_map(nat),
            underground_map(nat), chunk_map(nat), access_map(nat), gameplay_map(nat)]
    for o in outs:
        png = try_png(o)
        print("wrote", os.path.relpath(o, tw.TITAN_ROOT), "+ png" if png else "(svg only)")


if __name__ == "__main__":
    os.makedirs(os.path.join(VR, "00_MASTER_WORLD"), exist_ok=True)
    main()
