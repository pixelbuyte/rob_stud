"""Ember Isle terrain: heights + materials on a 4-stud grid, traced from the top-down reference.

    py -3 tools/emberisle/terrain_gen.py

Reads tools/emberisle/layout.json and ref/island_topdown.png. Writes
  tools/emberisle/build/terrain.json   heights (0.5-stud steps) and material ids, row-major, for the Studio writer
  tools/emberisle/build/derived.json   tunnel floor heights and bridge ends sampled from the final heightmap
  docs/blackline/maps/emberisle/terrain_preview.png   shaded preview beside the reference
Land/water comes from the reference picture (water = dark blue); pads, ridges, the volcano cone and roads are
layered on top from layout.json so both bases get the same mirrored ground.
Pillow + numpy only.
"""
from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
L = json.loads((HERE / "layout.json").read_text())
CELL = L["cell"]
W, D = L["size"]
NX, NZ = W // CELL, D // CELL
X0, Z0 = -W / 2, -D / 2

# Material ids shared with the Luau writer (tools/emberisle/write_terrain.mjs)
MATS = ["Water", "Sand", "Grass", "Rock", "Basalt", "CrackedLava", "Concrete", "Asphalt", "Ground", "Slate", "LeafyGrass", "Mud"]
M = {n: i for i, n in enumerate(MATS)}

xs = X0 + (np.arange(NX) + 0.5) * CELL
zs = Z0 + (np.arange(NZ) + 0.5) * CELL
GX, GZ = np.meshgrid(xs, zs)  # [NZ, NX]


def box_blur(a: np.ndarray, r: int) -> np.ndarray:
    if r <= 0:
        return a
    k = 2 * r + 1
    p = np.pad(a, r, mode="edge")
    c = p.cumsum(0).cumsum(1)
    c = np.pad(c, ((1, 0), (1, 0)))
    return (c[k:, k:] - c[:-k, k:] - c[k:, :-k] + c[:-k, :-k]) / (k * k)


def rect_weight(c, s, blend):
    """1 inside the rectangle, falling to 0 over `blend` studs outside it (smoothstep)."""
    dx = np.maximum(np.abs(GX - c[0]) - s[0] / 2, 0)
    dz = np.maximum(np.abs(GZ - c[1]) - s[1] / 2, 0)
    d = np.hypot(dx, dz)
    t = np.clip(1 - d / max(blend, 1e-6), 0, 1)
    return t * t * (3 - 2 * t)


def seg_dist(px, pz, a, b):
    ax, az = a
    bx, bz = b
    vx, vz = bx - ax, bz - az
    L2 = vx * vx + vz * vz
    t = np.clip(((px - ax) * vx + (pz - az) * vz) / L2, 0, 1)
    return np.hypot(px - (ax + t * vx), pz - (az + t * vz)), t


def flow_path(v, fl):
    """Lava flow centreline (local X, Z) from inside the crater rim outward. Mirrored by flowPath() in
    EmberIsleBuilder.luau, so keep the two in step."""
    pts = []
    r = float(v["crater_r"]) - 6
    while r <= fl["end"]:
        ang = math.radians(fl["a"] + fl["amp"] * math.sin(r / fl["period"] + fl["phase"]))
        pts.append((v["c"][0] + math.cos(ang) * r, v["c"][1] + math.sin(ang) * r))
        r += 6
    return pts


def main() -> None:
    # 1. land mask from the reference picture
    ref = Image.open(ROOT / L["ref"]["image"]).convert("RGB").resize((NX, NZ), Image.BOX)
    a = np.asarray(ref).astype(int)
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    water = (r < 75) & (b > r + 12) & (b >= g - 8) & (b > 40)
    land = ~water
    # clean speckles: majority filter
    lf = box_blur(land.astype(float), 1)
    land = lf > 0.5

    for p in L["pads"]:
        if p.get("force", True):
            land |= rect_weight(p["c"], p["s"], 0) > 0.5
    for cut in L["water_cuts"]:
        land &= ~(rect_weight(cut["c"], cut["s"], 0) > 0.5)
    for br in L["bridges"]:
        for end in (br["a"], br["b"]):
            land |= rect_weight(end[:2], (30, 30), 0) > 0.5
    # land border: keep a ring of open sea round the map edge
    edge = (np.abs(GX) > W / 2 - 24) | (np.abs(GZ) > D / 2 - 24)
    land &= ~edge

    # 2. distance to coast (in cells) by repeated dilation, capped
    dist_land = np.zeros((NZ, NX))
    cur = land.copy()
    for i in range(1, 40):
        er = box_blur(cur.astype(float), 1) > 0.999
        dist_land[cur & ~er] = i
        cur = er
        if not cur.any():
            break
    dist_land[cur] = 40
    dist_sea = np.zeros((NZ, NX))
    cur = ~land
    for i in range(1, 30):
        er = box_blur(cur.astype(float), 1) > 0.999
        dist_sea[cur & ~er] = i
        cur = er
    dist_sea[cur] = 30

    # 3. base heights: beaches rising to a 10-stud upland, with gentle noise
    rng = np.random.default_rng(7)
    noise = box_blur(rng.standard_normal((NZ, NX)), 6) * 18
    h = np.where(land, 2.5 + np.minimum(dist_land * CELL, 40) * 0.24 + noise, 0)
    h = np.where(land, np.maximum(h, 2.0), L["sea_floor"] * np.minimum(1, 0.25 + dist_sea / 12) - 2)

    # 4. pads (flattened areas). Ridges add height; flat pads replace it.
    for p in L["pads"]:
        wgt = rect_weight(p["c"], p["s"], p["blend"]) * land
        if p.get("ridge"):
            core = rect_weight(p["c"], (p["s"][0] * 0.5, p["s"][1] * 0.5), max(p["s"]) * 0.6)
            h = np.where(land, np.maximum(h, h * (1 - core) + p["h"] * core), h)
        else:
            h = np.where(land, h * (1 - wgt) + p["h"] * wgt, h)
    for br in L["bridges"]:
        for end in (br["a"], br["b"]):
            wgt = rect_weight(end[:2], (26, 26), 30) * land
            h = np.where(land, h * (1 - wgt) + end[2] * wgt, h)

    # 5. volcano: cone, a raised crater rim, a flat-floored crater for the lava pool, channels down two slopes
    v = L["volcano"]
    dv = np.hypot(GX - v["c"][0], GZ - v["c"][1])
    cr = v["crater_r"]
    def cone_of(d):
        return v["h"] * np.clip(1 - d / v["r"], 0, 1) ** 1.35
    cone = cone_of(dv)
    cone += box_blur(rng.standard_normal((NZ, NX)), 3) * 10 * (cone > 8) * np.clip((dv - cr) / 30, 0, 1)
    rim_h = float(cone_of(np.array(float(cr))))
    lip = v["rim_lip"] * np.exp(-(((dv - cr) / 7.0) ** 2))
    s_in = np.clip((cr - dv) / (cr * 0.45), 0, 1)
    bowl = v["crater_depth"] * (3 * s_in ** 2 - 2 * s_in ** 3)
    flow_d = np.full((NZ, NX), 1e9)  # distance to the nearest flow centreline, in half-widths
    for fl in v["flows"]:
        pts = flow_path(v, fl)
        for p0, p1 in zip(pts, pts[1:]):
            d, _ = seg_dist(GX, GZ, p0, p1)
            flow_d = np.minimum(flow_d, d / (fl["w"] / 2))
    notch = np.clip(1.6 - flow_d, 0, 1)  # 1 in the channel, fading out past its banks
    lip = lip * (1 - notch)
    vol = np.where(dv < cr, rim_h + lip - bowl, cone + lip) - 1.8 * notch * (dv >= cr)
    inner = land & (dv < cr * 1.3)
    h = np.where(inner, vol, np.where(land, np.maximum(h, vol), h))

    # 6. smooth land a little (keeps coast cliffs crisp enough)
    hs = box_blur(h, 1)
    h = np.where(land, np.maximum(hs, 1.5), np.minimum(hs, -1.5))

    # 7. roads: flatten across their width to the centreline height, then paint asphalt
    road = np.zeros((NZ, NX), bool)
    for rd in L["roads"]:
        pts = rd["pts"]
        for p0, p1 in zip(pts, pts[1:]):
            d, t = seg_dist(GX, GZ, p0, p1)
            on = (d < rd["w"] / 2) & land
            road |= on
        # flatten: blur heights along the road band only
    hb = box_blur(h, 2)
    h = np.where(road, hb, h)

    # 8. materials
    gy, gx = np.gradient(h, CELL)
    slope = np.degrees(np.arctan(np.hypot(gx, gy)))
    mat = np.full((NZ, NX), M["Grass"], np.uint8)
    mat[(dist_land <= 3) & (h < 6)] = M["Sand"]
    mat[slope > 38] = M["Rock"]
    # volcano: black basalt up top, broken rock, then bare earth blending into the green lower slopes
    vz = (dv < v["r"] * 0.97) & land
    q = np.clip(vol / v["h"], 0, 1)
    mn = box_blur(rng.standard_normal((NZ, NX)), 2) * 0.55
    def band(lo, hi_):
        return np.clip((q - lo) / (hi_ - lo), 0, 1) + mn > 0.5
    mat[vz & (q > 0.06) & band(0.06, 0.13)] = M["Ground"]
    mat[vz & (q > 0.13) & band(0.13, 0.28)] = M["Rock"]
    mat[vz & (q > 0.28) & band(0.28, 0.50)] = M["Basalt"]
    mat[vz & (q > 0.50)] = M["Basalt"]
    mat[land & (dv < cr * 1.15)] = M["Basalt"]
    mat[land & (dv < cr * 0.62)] = M["CrackedLava"]  # crater floor under the lava pool
    mat[vz & (flow_d < 1.0) & (dv > cr * 0.6)] = M["CrackedLava"]
    mat[vz & (flow_d >= 1.0) & (flow_d < 1.7) & (dv > cr * 0.6)] = M["Basalt"]  # cooled crust on the banks
    for p in L["pads"]:
        inside = rect_weight(p["c"], p["s"], 0) > 0.5
        if not p.get("ridge"):
            mat[inside & land & (slope < 30)] = M[p["mat"]]
        else:
            mat[inside & land] = M["Rock"]
    mat[road] = M["Asphalt"]
    mat[~land] = M["Sand"]  # sea floor
    mat[~land & (dist_sea > 6)] = M["Slate"]

    # 9. outputs
    out = HERE / "build"
    out.mkdir(exist_ok=True)
    hq = np.round(h * 2).astype(np.int16)
    (out / "terrain.json").write_text(json.dumps({
        "nx": NX, "nz": NZ, "cell": CELL, "x0": X0, "z0": Z0, "mats": MATS,
        "h2": hq.flatten().tolist(), "m": mat.flatten().tolist(),
    }))

    def sample(x, z):
        i = int(np.clip((z - Z0) // CELL, 0, NZ - 1))
        j = int(np.clip((x - X0) // CELL, 0, NX - 1))
        return float(h[i, j])

    derived = {"tunnels": [], "bridges": []}
    for t in L["tunnels"]:
        derived["tunnels"].append({"id": t["id"], "ya": sample(*t["a"]), "yb": sample(*t["b"])})
    for br in L["bridges"]:
        derived["bridges"].append({"id": br["id"], "ya": sample(*br["a"][:2]), "yb": sample(*br["b"][:2])})
    # Volcano interior entrances: ground heights every 4 studs along each tunnel ray, from the heightmap before
    # the builder carves anything (so a rebuild lays the same tunnel).
    derived["cave_tunnels"] = []
    for t in L["volcano"].get("cave_tunnels", []):
        fx, fz = t["from"]
        dx, dz = t["toward"][0] - fx, t["toward"][1] - fz
        n = (dx * dx + dz * dz) ** 0.5
        derived["cave_tunnels"].append({"id": t["id"], "prof": [round(sample(fx + dx / n * s, fz + dz / n * s), 2) for s in range(0, 244, 4)]})
    (out / "derived.json").write_text(json.dumps(derived, indent=1))

    # preview: hillshade x material colour, beside the reference
    pal = {"Water": (30, 80, 120), "Sand": (214, 196, 150), "Grass": (96, 140, 60), "Rock": (110, 105, 100),
           "Basalt": (55, 52, 55), "CrackedLava": (230, 100, 30), "Concrete": (170, 170, 165), "Asphalt": (60, 60, 64),
           "Ground": (120, 100, 70), "Slate": (60, 70, 80), "LeafyGrass": (80, 130, 50), "Mud": (90, 70, 50)}
    col = np.array([pal[n] for n in MATS], float)[mat]
    shade = np.clip(0.75 + (gx * -0.6 + gy * -0.6) / 6, 0.35, 1.3)[..., None]
    img = np.clip(col * shade, 0, 255)
    sea = ~land
    depth = np.clip(-h / 40, 0, 1)[..., None]
    img = np.where(sea[..., None], np.array([40, 110, 150]) * (1 - depth) + np.array([10, 40, 70]) * depth, img)
    prev = Image.fromarray(img.astype(np.uint8)).resize((NX * 3, NZ * 3), Image.NEAREST)
    refp = Image.open(ROOT / L["ref"]["image"]).convert("RGB").resize((NX * 3, NZ * 3))
    sheet = Image.new("RGB", (NX * 6 + 10, NZ * 3), (20, 20, 20))
    sheet.paste(refp, (0, 0))
    sheet.paste(prev, (NX * 3 + 10, 0))
    sheet.save(ROOT / "docs/blackline/maps/emberisle/terrain_preview.png")
    print("cells", NX, NZ, "land", int(land.sum()), "h range", float(h.min()), float(h.max()))
    print(json.dumps(derived))


if __name__ == "__main__":
    main()
