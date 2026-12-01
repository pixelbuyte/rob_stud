"""TITAN: ZERO FRONTIER - shared world library (pure Python standard library, no numpy).

Used by the data tools (05_WORLD_DATA/tools/*.py), the map renderer and every Blender build script, so the
same coordinates, chunk ids, district lookup and terrain field are used everywhere.

Conventions (see 00_MASTER_INDEX/DECISIONS.md D-001..D-004):
  * metres; +X east, +Y north, +Z up; origin = map centre at sea level
  * Roblox: X_r = x*3.57, Y_r = z*3.57, Z_r = -y*3.57
  * build chunks 500 m, id CH_Ccc_Rrr (columns west->east, rows north->south)
  * map grid 1 km, A-H west->east, 1-8 north->south

Works under Blender's bundled Python and a normal CPython 3.10+.
"""
from __future__ import annotations

import hashlib
import json
import math
import os
from functools import lru_cache

HERE = os.path.dirname(os.path.abspath(__file__))
TITAN_ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
WORLD_DATA = os.path.join(TITAN_ROOT, "05_WORLD_DATA")

STUDS_PER_M = 3.57
HALF = 4000.0
CHUNK = 500.0
NCHUNK = int(2 * HALF / CHUNK)  # 16
GLOBAL_SEED = 20261201


# ---------------------------------------------------------------- data loading
@lru_cache(maxsize=None)
def load(name: str) -> dict:
    """Load a world data file by stem, e.g. load('district_manifest')."""
    path = os.path.join(WORLD_DATA, name if name.endswith(".json") else name + ".json")
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


# ---------------------------------------------------------------- coordinates
def to_roblox(x: float, y: float, z: float = 0.0) -> tuple[float, float, float]:
    """World metres (x east, y north, z up) -> Roblox studs (X, Y up, Z = -north)."""
    return (x * STUDS_PER_M, z * STUDS_PER_M, -y * STUDS_PER_M)


def from_roblox(X: float, Y: float, Z: float) -> tuple[float, float, float]:
    return (X / STUDS_PER_M, -Z / STUDS_PER_M, Y / STUDS_PER_M)


def roblox_yaw(facing_deg: float) -> float:
    """Yaw (radians, about Roblox +Y) for an imported template whose authored front is Blender -Y, so that the
    front faces compass bearing `facing_deg` (0 north, 90 east, clockwise). Includes the importer's 180-degree turn
    (contract (-x, z, y), verified in Studio S01b). DECISIONS D-017."""
    return -math.radians(facing_deg)


def roblox_pivot(x: float, y: float, z: float, facing_deg: float) -> dict:
    """Placement pivot as plain numbers for a Luau converter:
    CFrame.new(pos[1], pos[2], pos[3]) * CFrame.Angles(0, yaw, 0)."""
    return {"pos": list(to_roblox(x, y, z)), "yaw": roblox_yaw(facing_deg)}


def _imported_local(p):
    """Where a Blender-local point (studs) lands in the imported template's local frame: (-x, z, y)."""
    return (-p[0], p[2], p[1])


def _rot_y(v, t):
    x, y, z = v
    return (x * math.cos(t) + z * math.sin(t), y, -x * math.sin(t) + z * math.cos(t))


def self_test_orientation() -> float:
    """Max error of the yaw rule vs the world mapping for all facings (should be ~1e-15)."""
    worst = 0.0
    for facing in range(0, 360, 15):
        r = math.radians(facing - 180)  # clockwise rotation from the authored pose (front = south)
        for p in [(1, 0, 0), (0, -1, 0), (0, 0, 1), (0.3, -0.7, 0.2)]:
            a = _rot_y(_imported_local(p), roblox_yaw(facing))
            px, py = p[0] * math.cos(-r) - p[1] * math.sin(-r), p[0] * math.sin(-r) + p[1] * math.cos(-r)
            b = (px, p[2], -py)
            worst = max(worst, max(abs(i - j) for i, j in zip(a, b)))
    return worst


def chunk_of(x: float, y: float) -> tuple[int, int]:
    col = int(math.floor((x + HALF) / CHUNK))
    row = int(math.floor((HALF - y) / CHUNK))
    return (min(max(col, 0), NCHUNK - 1), min(max(row, 0), NCHUNK - 1))


def chunk_id(col: int, row: int) -> str:
    return f"CH_C{col:02d}_R{row:02d}"


def chunk_id_at(x: float, y: float) -> str:
    return chunk_id(*chunk_of(x, y))


def chunk_bounds(col: int, row: int) -> tuple[float, float, float, float]:
    """(x0, x1, y0, y1) in metres."""
    x0 = -HALF + col * CHUNK
    y1 = HALF - row * CHUNK
    return (x0, x0 + CHUNK, y1 - CHUNK, y1)


def chunk_centre(col: int, row: int) -> tuple[float, float]:
    x0, x1, y0, y1 = chunk_bounds(col, row)
    return ((x0 + x1) / 2, (y0 + y1) / 2)


def grid_ref(x: float, y: float) -> str:
    """1 km map grid reference, e.g. 'D5'."""
    col = min(max(int((x + HALF) // 1000), 0), 7)
    row = min(max(int((HALF - y) // 1000), 0), 7)
    return "ABCDEFGH"[col] + str(row + 1)


def sub_seed(*parts) -> int:
    h = hashlib.sha256(("|".join([str(GLOBAL_SEED)] + [str(p) for p in parts])).encode()).hexdigest()
    return int(h[:8], 16)


# ---------------------------------------------------------------- geometry helpers
def point_in_poly(x: float, y: float, poly) -> bool:
    inside = False
    n = len(poly)
    j = n - 1
    for i in range(n):
        xi, yi = poly[i]
        xj, yj = poly[j]
        if (yi > y) != (yj > y):
            xc = (xj - xi) * (y - yi) / ((yj - yi) or 1e-12) + xi
            if x < xc:
                inside = not inside
        j = i
    return inside


def dist_to_segment(px, py, ax, ay, bx, by) -> tuple[float, float]:
    """Distance from P to segment AB and the parameter t (0..1) of the closest point."""
    dx, dy = bx - ax, by - ay
    L2 = dx * dx + dy * dy
    if L2 == 0:
        return math.hypot(px - ax, py - ay), 0.0
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / L2))
    cx, cy = ax + t * dx, ay + t * dy
    return math.hypot(px - cx, py - cy), t


def dist_to_polyline(px, py, pts) -> tuple[float, int, float]:
    """(distance, segment index, t)"""
    best = (1e18, 0, 0.0)
    for i in range(len(pts) - 1):
        d, t = dist_to_segment(px, py, pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1])
        if d < best[0]:
            best = (d, i, t)
    return best


def polyline_length(pts) -> float:
    return sum(math.hypot(pts[i + 1][0] - pts[i][0], pts[i + 1][1] - pts[i][1]) for i in range(len(pts) - 1))


def rect_contains(r, x, y) -> bool:
    return r[0] <= x < r[1] and r[2] <= y < r[3]


def rect_edge_dist(r, x, y) -> float:
    """Inside distance to the nearest edge (0 at the edge)."""
    return min(x - r[0], r[1] - x, y - r[2], r[3] - y)


def _signed_rect_dist(r, x, y) -> float:
    """Positive inside the rect (distance to nearest edge), negative outside (distance to the rect)."""
    if rect_contains(r, x, y):
        return rect_edge_dist(r, x, y)
    dx = max(r[0] - x, 0.0, x - r[1])
    dy = max(r[2] - y, 0.0, y - r[3])
    return -math.hypot(dx, dy)


def smoothstep(e0, e1, v):
    if e1 == e0:
        return 1.0 if v >= e1 else 0.0
    t = max(0.0, min(1.0, (v - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)


# ---------------------------------------------------------------- districts
def surface_districts():
    return [d for d in load("district_manifest")["districts"] if d["layer"] == "surface"]


def district_at(x: float, y: float):
    for d in surface_districts():
        for r in d["rects"]:
            if rect_contains(r, x, y):
                return d
    return None


# ---------------------------------------------------------------- value noise (deterministic)
def _hash2(ix: int, iy: int, seed: int) -> float:
    h = (ix * 374761393 + iy * 668265263 + seed * 2147483647) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    h ^= h >> 16
    return (h & 0xFFFF) / 65535.0


def value_noise(x: float, y: float, scale: float, seed: int) -> float:
    """Smooth value noise in [-1, 1]."""
    fx, fy = x / scale, y / scale
    ix, iy = math.floor(fx), math.floor(fy)
    tx, ty = fx - ix, fy - iy
    tx, ty = tx * tx * (3 - 2 * tx), ty * ty * (3 - 2 * ty)
    a = _hash2(ix, iy, seed)
    b = _hash2(ix + 1, iy, seed)
    c = _hash2(ix, iy + 1, seed)
    d = _hash2(ix + 1, iy + 1, seed)
    v = a + (b - a) * tx + (c - a) * ty + (a - b - c + d) * tx * ty
    return v * 2 - 1


def fbm(x, y, base_scale, octaves, seed) -> float:
    s, amp, tot, norm = base_scale, 1.0, 0.0, 0.0
    for o in range(octaves):
        tot += amp * value_noise(x, y, s, seed + o * 101)
        norm += amp
        s *= 0.5
        amp *= 0.5
    return tot / norm


# ---------------------------------------------------------------- terrain field
class TerrainField:
    """Deterministic elevation field (metres above sea level) built from terrain_config + water_config.

    elevation = IDW(anchors + district pads) + district-scaled fBm noise, flattened inside urban districts,
    carved by rivers, clamped to the reservoir/sea surfaces near shorelines, and negative (sea floor) offshore.
    This is the v0 blockout terrain: the Blender terrain build (phase 2) samples it, then hand/procedural detail
    is added on top. Changing terrain_config.json changes every consumer consistently.
    """

    def __init__(self):
        tc = load("terrain_config")
        wc = load("water_config")
        dm = load("district_manifest")
        self.tc, self.wc = tc, wc
        self.anchors = [(a["x"], a["y"], a["z"]) for a in tc["anchors"]]
        self.power = tc["idw_power"]
        self.noise_seed = sub_seed("terrain_noise")
        self.districts = [d for d in dm["districts"] if d["layer"] == "surface"]
        for d in self.districts:
            for r in d["rects"]:
                cx, cy = (r[0] + r[1]) / 2, (r[2] + r[3]) / 2
                self.anchors.append((cx, cy, d["elevation"]["base_m"]))
        self.sea = wc["sea"]["polygon"]
        self.islands = [i["polygon"] for i in wc["islands"]]
        self.coast = wc["sea"]["coastline"]
        self.reservoirs = wc["lakes"]
        self.rivers = wc["rivers"]

    # water tests ------------------------------------------------------------
    def is_sea(self, x, y) -> bool:
        if not point_in_poly(x, y, self.sea):
            return False
        return not any(point_in_poly(x, y, p) for p in self.islands)

    def lake_at(self, x, y):
        for lk in self.reservoirs:
            if point_in_poly(x, y, lk["polygon"]):
                return lk
        return None

    def river_at(self, x, y):
        """(river, distance, water_surface_m) for the nearest river whose channel reaches this point, else None."""
        best = None
        for rv in self.rivers:
            pts = [(p[0], p[1]) for p in rv["path"]]
            d, i, t = dist_to_polyline(x, y, pts)
            half = rv["width_m"] / 2
            if d <= half + rv["bank_blend_m"]:
                z0, z1 = rv["path"][i][2], rv["path"][i + 1][2]
                ws = z0 + (z1 - z0) * t
                if best is None or d < best[1]:
                    best = (rv, d, ws)
        return best

    # elevation --------------------------------------------------------------
    def _idw(self, x, y) -> float:
        num = den = 0.0
        p = self.power
        for ax, ay, az in self.anchors:
            d2 = (x - ax) ** 2 + (y - ay) ** 2
            if d2 < 1.0:
                return az
            w = 1.0 / (d2 ** (p / 2))
            num += w * az
            den += w
        return num / den

    def elevation(self, x, y) -> float:
        tc = self.tc
        if self.is_sea(x, y):
            dc, _, _ = dist_to_polyline(x, y, self.coast)
            for isl in self.islands:
                dc = min(dc, dist_to_polyline(x, y, isl + [isl[0]])[0])
            return -min(tc["sea_floor_max_depth_m"], 1.0 + dc * tc["sea_floor_slope"])
        z = self._idw(x, y)
        # Smooth district blending: every district contributes a weight from its signed distance to its rects
        # (0.5 at the boundary), so neighbouring flat pads meet at the average of their bases with no rim, and
        # roughness changes gradually across boundaries.
        blend = tc["flatten_blend_m"]
        wsum = fsum = zsum = rsum = 0.0
        for dd in self.districts:
            sd = max(_signed_rect_dist(r, x, y) for r in dd["rects"])
            if sd < -blend:
                continue
            wgt = smoothstep(-blend, blend, sd)
            el = dd["elevation"]
            wsum += wgt
            rsum += wgt * el["roughness_m"]
            if el["flatten"] > 0:
                fsum += wgt * el["flatten"]
                zsum += wgt * el["flatten"] * el["base_m"]
        rough = rsum + max(0.0, 1.0 - wsum) * tc["default_roughness_m"] if wsum < 1 else rsum / wsum
        if fsum > 0:
            k = min(1.0, fsum)
            z = z * (1 - k) + (zsum / fsum) * k
        z += rough * fbm(x, y, tc["noise_scale_m"], 4, self.noise_seed)
        # highlands: ridged noise so peaks read as ranges, not cones
        hk = smoothstep(220, 650, z)
        if hk > 0:
            ridge = 1.0 - abs(fbm(x, y, 700, 4, self.noise_seed + 7))
            z += hk * (ridge * ridge - 0.35) * tc.get("ridge_amplitude_m", 160)
        for pad in tc.get("pads", []):
            poly = pad["polygon"]
            if point_in_poly(x, y, poly):
                de = dist_to_polyline(x, y, poly + [poly[0]])[0]
                k = smoothstep(0, pad["blend_m"], de)
                z = z * (1 - k) + pad["floor_m"] * k
        # shoreline: land falls to beach height within beach_width of the sea
        dc, _, _ = dist_to_polyline(x, y, self.coast)
        bw = tc["beach_width_m"]
        if dc < bw and z > tc["beach_height_m"]:
            z = tc["beach_height_m"] + (z - tc["beach_height_m"]) * smoothstep(0, bw, dc)
        for isl in self.islands:
            di = dist_to_polyline(x, y, isl + [isl[0]])[0]
            if point_in_poly(x, y, isl) and di < bw:
                z = min(z, tc["beach_height_m"] + di * 0.25)
        lk = self.lake_at(x, y)
        if lk is not None:
            dl = dist_to_polyline(x, y, lk["polygon"] + [lk["polygon"][0]])[0]
            return lk["surface_m"] - min(lk["max_depth_m"], 1.0 + dl * 0.08)
        rv = self.river_at(x, y)
        if rv is not None:
            river, dist, ws = rv
            half = river["width_m"] / 2
            bed = ws - river["depth_m"]
            if dist <= half:
                return bed + (river["depth_m"] - 0.5) * (dist / half) ** 2
            k = smoothstep(0, river["bank_blend_m"], dist - half)
            bank = ws + river["bank_height_m"]
            z = bank + (z - bank) * k if z > bank else max(z, ws + 0.3)
        return z

    def water_surface(self, x, y):
        """Water surface elevation if (x, y) is water, else None."""
        if self.is_sea(x, y):
            return 0.0
        lk = self.lake_at(x, y)
        if lk is not None:
            return lk["surface_m"]
        rv = self.river_at(x, y)
        if rv is not None and rv[1] <= rv[0]["width_m"] / 2:
            return rv[2]
        for fz in self.wc.get("flood_zones", []):
            if point_in_poly(x, y, fz["polygon"]):
                return fz["water_surface_m"]
        return None


@lru_cache(maxsize=1)
def terrain() -> TerrainField:
    return TerrainField()


def read_heightmap_r16(path: str):
    """Read the derived heightmap (little-endian uint16 raw + JSON sidecar). Returns (meta, rows)."""
    with open(path + ".json", "r", encoding="utf-8") as f:
        meta = json.load(f)
    n = meta["size"]
    import struct
    with open(path, "rb") as f:
        raw = f.read()
    vals = struct.unpack("<" + "H" * (n * n), raw)
    lo, hi = meta["min_m"], meta["max_m"]
    rows = [[lo + (vals[r * n + c] / 65535.0) * (hi - lo) for c in range(n)] for r in range(n)]
    return meta, rows
