"""FROSTLINE - map assembly from the kit (layout from docs/design_breakdown.md, adjusted so nothing overlaps).

Origin = compound centre, X east, Y north, ground snow level ~0.5, roads at 0.
Buildings are linked duplicates of kit modules (shared meshes). Unique geometry: terrain, roads, roofs/snow caps,
plinths, interior lining. Every placed instance is recorded in PLACEMENTS for the Roblox placer.
"""
import math

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

import fl_lib
from fl_lib import MB, fbm, instance, rng

PLACEMENTS = []   # (module, group, x, y, z, rot_z_deg)
UNIQUE = {}       # group -> list of unique objects
KIT = {}
CLEAR_RECTS = []  # (x0, y0, x1, y1) where windrows/drifts/trees must not go
BLOCK_RECTS = []  # building / plinth footprints (trees, drifts avoid)


def put(module, group, x, y, z=0.0, rot=0.0, coll=None):
    ob = instance(KIT[module], f"{group}__{module}", (x, y, z), rot, coll=coll)
    PLACEMENTS.append((module, group, round(x, 3), round(y, 3), round(z, 3), round(rot % 360, 2)))
    return ob


def uniq(group, ob):
    UNIQUE.setdefault(group, []).append(ob)
    ob["fl_group"] = group
    return ob


# =============================================================================== roads
ROAD_W = 16.0
RING = (-99.0, -51.0, 22.0, 11.0, 12.0)   # x0, y0, x1, y1, corner radius (centreline)


def rounded_rect(x0, y0, x1, y1, r, step=10):
    pts = []
    corners = [((x1 - r, y0 + r), -90, 0), ((x1 - r, y1 - r), 0, 90), ((x0 + r, y1 - r), 90, 180), ((x0 + r, y0 + r), 180, 270)]
    for (cx, cy), a0, a1 in corners:
        for a in range(a0, a1 + 1, step):
            t = math.radians(a)
            pts.append((cx + r * math.cos(t), cy + r * math.sin(t)))
    pts.append(pts[0])
    return pts


def road_polylines():
    ring = rounded_rect(*RING)
    north_stub = [(22.0, 11.0), (22.0, 40.0)]
    east_spur = [(22.0, 5.0), (48.0, 5.0)] + [(48 + 12 * math.sin(math.radians(a)), 5 - 12 + 12 * math.cos(math.radians(a)))
                                             for a in range(0, 91, 15)] + [(60.0, -95.0)]
    west_gate = [(-99.0, 11.0), (-99.0, 95.0)]
    garage_apron = [(60.0, -5.0), (60.0, 46.0)]
    return {"Ring": ring, "NorthStub": north_stub, "EastSpur": east_spur, "WestGate": west_gate, "Apron": garage_apron}


def road_strip(mb, pts, width, z, role="Road"):
    """Strip mesh along a polyline: u = distance / 8, v = 0..1 across (matches the T_Road layout)."""
    bm = bmesh.new()
    uvl = bm.loops.layers.uv.verify()
    P = [Vector((p[0], p[1], 0)) for p in pts]
    left, right, us = [], [], []
    dist = 0.0
    for i, p in enumerate(P):
        if i == 0:
            d = (P[1] - p).normalized()
        elif i == len(P) - 1:
            d = (p - P[i - 1]).normalized()
        else:
            d = ((P[i + 1] - p).normalized() + (p - P[i - 1]).normalized()).normalized()
        n = Vector((-d.y, d.x, 0))
        if i > 0:
            dist += (p - P[i - 1]).length
        left.append(bm.verts.new(p + n * width / 2 + Vector((0, 0, z))))
        right.append(bm.verts.new(p - n * width / 2 + Vector((0, 0, z))))
        us.append(dist / 8.0)
    for i in range(len(P) - 1):
        f = bm.faces.new((right[i], right[i + 1], left[i + 1], left[i]))
        for l, (u, v) in zip(f.loops, ((us[i], 0), (us[i + 1], 0), (us[i + 1], 1), (us[i], 1))):
            l[uvl].uv = (u, v)
    mb._merge(bm, role)


def seg_dist(px, py, pts):
    """Vectorised distance from points (arrays) to a polyline."""
    best = np.full(px.shape, 1e9, dtype=np.float64)
    for (ax, ay), (bx, by) in zip(pts[:-1], pts[1:]):
        dx, dy = bx - ax, by - ay
        L2 = dx * dx + dy * dy + 1e-9
        t = np.clip(((px - ax) * dx + (py - ay) * dy) / L2, 0, 1)
        qx, qy = ax + t * dx, ay + t * dy
        best = np.minimum(best, np.hypot(px - qx, py - qy))
    return best


# =============================================================================== terrain
TX0, TX1, TY0, TY1 = -150.0, 150.0, -110.0, 125.0
STEP = 2.0
CLIFF = -34.0


def mountain_amount(x, y):
    # distance beyond the NW line from (-150, 30) to (-25, 125); positive inside the mountain
    ax, ay, bx, by = -150.0, 30.0, -25.0, 125.0
    nx, ny = -(by - ay), (bx - ax)
    L = math.hypot(nx, ny)
    return ((x - ax) * nx + (y - ay) * ny) / L


def terrain_heights(X, Y, roads):
    d = np.full(X.shape, 1e9)
    for pts in roads.values():
        d = np.minimum(d, seg_dist(X, Y, pts))
    # base snow with gentle undulation
    nz = np.vectorize(lambda x, y: fbm(x * 0.03, y * 0.03, 3, 1.7))(X, Y)
    fine = np.vectorize(lambda x, y: fbm(x * 0.25, y * 0.25, 2, 5.1))(X, Y)
    h = 0.5 + 0.6 * nz + 0.1 * fine
    # roads scraped to 0 with a soft shoulder
    road_mask = np.clip((d - ROAD_W / 2) / 1.5, 0, 1)
    h = h * road_mask + 0.0 * (1 - road_mask)
    # windrows
    wr = np.exp(-((d - (ROAD_W / 2 + 2.8)) / 2.0) ** 2)
    lump = np.vectorize(lambda x, y: 0.75 + 0.5 * fbm(x * 0.12, y * 0.12, 2, 9.3))(X, Y)
    clear = np.zeros(X.shape, dtype=bool)
    for (x0, y0, x1, y1) in CLEAR_RECTS + BLOCK_RECTS:
        clear |= (X > x0) & (X < x1) & (Y > y0) & (Y < y1)
    h = h + np.where(clear, 0.0, 2.8 * wr * lump)
    # flatten under buildings/plinths
    for (x0, y0, x1, y1) in BLOCK_RECTS:
        m = (X > x0 - 1) & (X < x1 + 1) & (Y > y0 - 1) & (Y < y1 + 1)
        h = np.where(m, np.minimum(h, 0.4), h)
    # contour steps outside the fence
    edge = np.maximum(np.abs(X) - 120, 0) + np.maximum(np.abs(Y + 5) - 95, 0)
    h = h + np.floor(edge / 9.0) * 2.2 + np.clip(edge, 0, 30) * 0.08
    # NW mountain wall
    mo = np.vectorize(mountain_amount)(X, Y)
    mnoise = np.vectorize(lambda x, y: fbm(x * 0.02, y * 0.02, 4, 3.3))(X, Y)
    m = np.clip(mo, 0, None) + np.clip(Y - 102, 0, None) * 1.6 * np.clip((70 - X) / 40, 0, 1)
    h = h + m * 1.25 * (1 + 0.35 * mnoise) + np.clip(mo + 15, 0, 15) ** 2 * 0.02
    h = np.minimum(h, 130.0)
    return h


def build_terrain(coll, roads):
    xs = np.arange(TX0, TX1 + 0.01, STEP)
    ys = np.arange(TY0, TY1 + 0.01, STEP)
    X, Y = np.meshgrid(xs, ys)
    Hh = terrain_heights(X, Y, roads)
    np.save(bpy.path.abspath("//") or "terrain.npy", Hh) if False else None
    nx, ny = len(xs), len(ys)
    gy, gx = np.gradient(Hh, STEP)
    S = np.hypot(gx, gy)
    for _ in range(6):
        S = (S + np.roll(S, 1, 0) + np.roll(S, -1, 0) + np.roll(S, 1, 1) + np.roll(S, -1, 1)) / 5.0
    rn = np.vectorize(lambda x, y: fbm(x * 0.05, y * 0.05, 2, 8.8))(X, Y)
    ROCK = S > (1.1 + 0.6 * rn)
    # chunk 4 x 3 for export (each chunk < 10k tris)
    cx_edges = np.linspace(0, nx - 1, 5).astype(int)
    cy_edges = np.linspace(0, ny - 1, 4).astype(int)
    objs = []
    for ci in range(4):
        for cj in range(3):
            i0, i1 = cx_edges[ci], cx_edges[ci + 1]
            j0, j1 = cy_edges[cj], cy_edges[cj + 1]
            bm = bmesh.new()
            vg = {}
            for j in range(j0, j1 + 1):
                for i in range(i0, i1 + 1):
                    vg[(i, j)] = bm.verts.new((xs[i], ys[j], Hh[j, i]))
            for j in range(j0, j1):
                for i in range(i0, i1):
                    f = bm.faces.new((vg[(i, j)], vg[(i + 1, j)], vg[(i + 1, j + 1)], vg[(i, j + 1)]))
                    f.smooth = True
                    f.material_index = 1 if ROCK[j:j + 2, i:i + 2].sum() >= 3 else 0
            # cliff skirt on the map border (rock)
            def skirt(edge_pts):
                for a, b in zip(edge_pts[:-1], edge_pts[1:]):
                    va, vb = vg[a], vg[b]
                    r = rng(int(va.co.x * 7 + va.co.y * 13))
                    lo_a = bm.verts.new((va.co.x, va.co.y, CLIFF))
                    lo_b = bm.verts.new((vb.co.x, vb.co.y, CLIFF))
                    mid_a = bm.verts.new((va.co.x, va.co.y, (va.co.z + CLIFF) * 0.45 + r.uniform(-1, 1)))
                    mid_b = bm.verts.new((vb.co.x, vb.co.y, (vb.co.z + CLIFF) * 0.45 + r.uniform(-1, 1)))
                    for qi, q in enumerate(((va, vb, mid_b, mid_a), (mid_a, mid_b, lo_b, lo_a))):
                        try:
                            ff = bm.faces.new(q)
                            ff.material_index = 1 if qi == 1 else 0
                        except ValueError:
                            pass
            if j0 == 0:
                skirt([(i, 0) for i in range(i0, i1 + 1)])
            if j1 == ny - 1:
                skirt([(i, ny - 1) for i in range(i1, i0 - 1, -1)])
            if i0 == 0:
                skirt([(0, j) for j in range(j1, j0 - 1, -1)])
            if i1 == nx - 1:
                skirt([(nx - 1, j) for j in range(j0, j1 + 1)])
            bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
            bm.normal_update()
            mb = MB()
            mb.mi("Snow")
            mb.mi("Rock")
            # move faces into MB keeping material index
            uvl = bm.loops.layers.uv.verify()
            for f in bm.faces:
                for l in f.loops:
                    co = l.vert.co
                    l[uvl].uv = (co.x / 8.0, co.y / 8.0) if f.material_index == 0 else ((co.x + co.y) / 8.0, co.z / 8.0)
            mb.bm.free()
            mb.bm = bm
            ob = mb.obj(f"Terrain_{ci}{cj}", coll, keep_uv=True, sharp_angle=60)
            objs.append(uniq("Terrain", ob))
    return Hh, xs, ys


def height_at(Hh, xs, ys, x, y):
    i = int(round((x - TX0) / STEP))
    j = int(round((y - TY0) / STEP))
    i = min(max(i, 0), len(xs) - 1)
    j = min(max(j, 0), len(ys) - 1)
    return float(Hh[j, i])


def build_backdrop(coll):
    """Distant mountain ring (decorative, heavily hazed)."""
    mb = MB()
    mb.mi("Snow")
    mb.mi("Rock")
    r = rng(77)
    peaks = []
    for k in range(16):
        a = math.radians(-30 + k * 22 + r.uniform(-6, 6))   # wrap around, densest N/W
        dist = r.uniform(430, 620)
        peaks.append((math.cos(a) * dist, math.sin(a) * dist + 40, r.uniform(90, 175), r.uniform(120, 220)))
    for (px, py, ph, pr) in peaks:
        bm = bmesh.new()
        n = 18
        rings_ = 6
        top = bm.verts.new((px, py, ph))
        rings = []
        for j in range(1, rings_ + 1):
            ring = []
            for i in range(n):
                a = 2 * math.pi * i / n
                rr = pr * j / rings_ * (0.8 + 0.4 * abs(fbm(math.cos(a) * 2 + px, math.sin(a) * 2 + j, 2, py * 0.01)))
                z = ph * (1 - (j / rings_) ** 0.8) + r.uniform(-6, 6) - 20 * (j == rings_)
                ring.append(bm.verts.new((px + math.cos(a) * rr, py + math.sin(a) * rr, z)))
            rings.append(ring)
        for i in range(n):
            f = bm.faces.new((top, rings[0][i], rings[0][(i + 1) % n]))
        for j in range(rings_ - 1):
            for i in range(n):
                bm.faces.new((rings[j][i], rings[j + 1][i], rings[j + 1][(i + 1) % n], rings[j][(i + 1) % n]))
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
        bm.normal_update()
        for f in bm.faces:
            zc = f.calc_center_median().z
            f.material_index = 0 if (f.normal.z > 0.55 or zc > ph * 0.75) else 1
        # merge keeping indices
        idx_map = {0: "Snow", 1: "Rock"}
        for mi in (0, 1):
            sub = bm.copy()
            bmesh.ops.delete(sub, geom=[f for f in sub.faces if f.material_index != mi], context='FACES')
            mb._merge(sub, idx_map[mi])
        bm.free()
    ob = mb.obj("Backdrop_Mountains", coll, sharp_angle=40, uv_scale=40)
    uniq("Backdrop", ob)


# =============================================================================== buildings
OPEN = {  # opening rect (x0, z0, x1, z1) of each wall code, for interior lining
    "W": (-3, 4.0, 3, 7.5), "WL": (-3, 4.0, 3, 7.5), "D": (-2, 0, 2, 7.5), "DD": (-3.5, 0, 3.5, 7.5),
    "B": (-6, 3.5, 6, 9.5), "V": None, "S": None, "L": None, "A": None,
}
CODE = {
    "S": ("Wall_Solid_8", 8), "L": ("Wall_SolidLight_8", 8), "W": ("Wall_Window_8", 8), "WL": ("Wall_WindowLit_8", 8),
    "D": ("Wall_Door_8", 8), "DD": ("Wall_DoubleDoor_8", 8), "V": ("Wall_Louvre_8", 8), "A": ("Wall_Accent_8", 8),
    "B": ("Wall_WindowBig_16", 16), "G": ("Wall_Garage_16", 16), "GF": ("Wall_GarageFill_8", 8),
    "GF16": ("Wall_GarageFill_16", 16), "GW": ("Wall_GarageWindow_8", 8), "S4": ("Wall_Solid_4", 4),
    "T4": ("Wall_Slit_4", 4),
}
NO_BAND = {"D", "DD", "G"}

BUILDINGS = [
    dict(id="A_Research", x=-59, y=47, w=40, d=32, storeys=2, plinth=4.0, apron=(8, 2, 2, 2),
         stairs=[("Stair_6", -59, 23, 0)],
         setback=8,
         sides=[{"S": ["S", "WL", "DD", "S", "W"], "N": ["S", "S", "W", "A", "S"], "E": ["S", "WL", "D", "S"],
                 "W": ["S", "B", "S"]},
                {"S": ["S", "W", "A", "WL", "S"], "N": ["S", "W", "S", "S", "S"], "E": ["S", "W", "S"],
                 "W": ["S", "WL", "S"]}],
         roof=[("HVAC_Box", -8, 4, 0), ("HVAC_Box", 6, 5, 90), ("HVAC_Box", -14, -4, 0), ("VentMushroom", 12, -6, 0),
               ("VentMushroom", 15, -8, 0), ("VentMushroom", -2, -7, 0), ("VentMushroom", 16, 6, 0),
               ("WhipAntenna", -16, 9, 0), ("WhipAntenna", -17, -8, 0), ("RoofHatch_4", 2, -4, 0), ("DishSmall", 13, 8, 0)],
         sign=("Sign_Frostline", 0, 0)),
    dict(id="B_LabAnnex", x=-4, y=47, w=40, d=32, storeys=1, plinth=4.0, apron=(6, 2, 2, 2),
         stairs=[("Stair_4", 4, 25, 0)],
         sides=[{"S": ["S", "WL", "S", "D", "A"], "N": ["S", "V", "S", "V", "S"], "E": ["S", "S", "W", "S"],
                 "W": ["S", "WL", "S", "S"]}],
         roof=[("HVAC_Box", -10, 4, 0), ("HVAC_Box", -2, 4, 0), ("LouvreBox", 10, -6, 90), ("ExhaustStack", 14, 8, 0),
               ("VentMushroom", -14, -8, 0), ("Mast_20", 12, 10, 0)],
         pod=(0, -2, 12, 12, 8)),
    dict(id="C_Comms", x=52, y=56, w=40, d=24, storeys=1, plinth=4.0, apron=(4, 2, 2, 2),
         stairs=[("Stair_4", 44, 38, 0)],
         sides=[{"S": ["S", "W", "D", "W", "S"], "N": ["S", "S", "V", "S", "S"],
                 "E": ["S", "T4", "S4", "S"], "W": ["S", "S4", "T4", "S"]}],
         roof=[("DishLarge", -10, 2, 0), ("DishMedium", 4, 4, 0), ("WhipAntenna", 14, -6, 0), ("WhipAntenna", 16, 6, 0),
               ("WhipAntenna", -16, -6, 0), ("WhipAntenna", -2, -8, 0), ("HVAC_Box", 10, -3, 90)],
         ladder=("W", 4)),
    dict(id="D_Garage", x=88, y=20, w=32, d=40, storeys=1, tall=True, plinth=0.0,
         sides=[{"W": ["GF", "G", "GF16", "G", "GF"][0:0] + ["G", "GF", "G", "GF"], "E": ["GF16", "GW", "GF16", "GF"][0:0] + ["GF", "GW", "GF", "GW", "GF"],
                 "S": ["GF", "GW", "GW", "GF"], "N": ["GF", "GW", "GF", "GF"]}],
         roof=[("DishLarge", 6, -10, 0), ("VentMushroom", -8, 12, 0), ("VentMushroom", -10, 8, 0), ("WhipAntenna", 12, 14, 0),
               ("WhipAntenna", 10, -16, 0), ("HVAC_Box", 6, 10, 0), ("DishSmall", -8, -14, 0), ("DishMedium", 8, 2, 0),
               ("WhipAntenna", -12, -4, 0)],
         roofrail=True, sign=("Sign_Garage", 0, 0)),
    dict(id="E_VehicleBay", x=82, y=-36, w=24, d=32, storeys=1, tall=True, plinth=0.0,
         sides=[{"W": ["GF", "G", "GF"], "E": ["GF", "GW", "GW", "GF"], "S": ["GF", "GW", "GF"], "N": ["GW", "GF", "GW"]}],
         roof=[("HVAC_Box", 4, 6, 90), ("ExhaustStack", -6, -10, 0), ("WhipAntenna", 7, -12, 0)]),
    dict(id="F_Generator", x=40, y=-52, w=24, d=24, storeys=1, plinth=0.0,
         sides=[{"N": ["V", "DD", "V"], "S": ["S", "V", "S"], "E": ["V", "S", "V"], "W": ["S", "V", "S"]}],
         roof=[("ExhaustStack", -6, 4, 0), ("ExhaustStack", -2, 4, 0), ("LouvreBox", 6, -4, 0), ("LouvreBox", 6, 4, 0)]),
    dict(id="G_CentralOps", x=-49, y=-17, w=40, d=32, storeys=1, plinth=2.0, apron=(3, 3, 1, 1),
         stairs=[], steps=True,
         sides=[{"S": ["S", "WL", "DD", "W", "S"], "N": ["S", "W", "DD", "S", "WL"], "E": ["W", "S", "WL", "S"],
                 "W": ["WL", "S", "W", "S"]}],
         roof=[("HVAC_Box", -12, 8, 0), ("HVAC_Box", 12, -8, 90), ("Mast_20", 15, 10, 0), ("VentMushroom", -14, -10, 0)],
         pod=(0, 0, 16, 16, 5), sign=None),
    dict(id="H_HabHut", x=-12, y=-29, w=16, d=24, storeys=1, plinth=0.0,
         sides=[{"W": ["W", "D", "WL"], "E": ["W", "S", "W"], "N": ["S", "S"], "S": ["WL", "S"]}],
         roof=[("VentMushroom", 2, 4, 0), ("VentMushroom", -3, -6, 0)]),
]


def wall_run(b, side, codes, z, coll, grp, tall):
    x0, y0 = b["x"] - b["w"] / 2, b["y"] - b["d"] / 2
    x1, y1 = b["x"] + b["w"] / 2, b["y"] + b["d"] / 2
    if side == "S":
        start, dirv, rot, length = Vector((x0, y0 + 0.5)), Vector((1, 0)), 0, b["w"]
    elif side == "N":
        start, dirv, rot, length = Vector((x1, y1 - 0.5)), Vector((-1, 0)), 180, b["w"]
    elif side == "E":
        start, dirv, rot, length = Vector((x1 - 0.5, y0)), Vector((0, 1)), 90, b["d"]
    else:
        start, dirv, rot, length = Vector((x0 + 0.5, y1)), Vector((0, -1)), 270, b["d"]
    acc = 0.0
    placed = []
    hh = 14.0 if tall else 12.0
    for c in codes:
        mod, wd = CODE[c]
        if acc + wd > length + 0.01:
            break
        p = start + dirv * (acc + wd / 2)
        put(mod, grp, p.x, p.y, z, rot, coll)
        placed.append((c, acc, wd, p, rot))
        if c not in NO_BAND and z < 13:
            for k in range(int(wd // 8)):
                pb = start + dirv * (acc + 4 + 8 * k)
                put("Band_Base_8", grp, pb.x, pb.y, z, rot, coll)
        acc += wd
    while acc < length - 0.01:  # pad
        wd = 8 if length - acc >= 8 else 4
        mod = ("Wall_GarageFill_8" if tall else "Wall_Solid_8") if wd == 8 else "Wall_Solid_4"
        p = start + dirv * (acc + wd / 2)
        put(mod, grp, p.x, p.y, z, rot, coll)
        acc += wd
    # pilasters at joints
    acc = 0.0
    for c, a, wd, p, r in placed[:-1]:
        acc = a + wd
        pj = start + dirv * acc
        put("Pilaster_14" if tall else "Pilaster_12", grp, pj.x, pj.y, z, rot, coll)
    return placed, (start, dirv, rot)


def build_building(b, coll):
    grp = b["id"]
    tall = b.get("tall", False)
    hh = 14.0 if tall else 12.0
    pz = b.get("plinth", 0.0)
    x0, y0 = b["x"] - b["w"] / 2, b["y"] - b["d"] / 2
    x1, y1 = b["x"] + b["w"] / 2, b["y"] + b["d"] / 2
    bc = fl_lib.collection(f"BLD_{grp}", coll)
    top = pz + hh * b["storeys"]
    side_info = {}
    sb = b.get("setback", 0)
    b_up = dict(b, y=b["y"] + sb / 2, d=b["d"] - sb) if sb else b
    for s in range(b["storeys"]):
        z = pz + s * hh
        bs = b if s == 0 else b_up
        for side, codes in b["sides"][min(s, len(b["sides"]) - 1)].items():
            placed, frame = wall_run(bs, side, codes, z, bc, grp, tall)
            if s == 0:
                side_info[side] = (placed, frame)
        if s > 0:  # storey seam band
            for side in "SNEW":
                L = b["w"] if side in "SN" else b["d"]
                for k in range(int(L // 8)):
                    if side == "S":
                        p, r = (x0 + 4 + 8 * k, y0 + 0.5), 0
                    elif side == "N":
                        p, r = (x1 - 4 - 8 * k, y1 - 0.5), 180
                    elif side == "E":
                        p, r = (x1 - 0.5, y0 + 4 + 8 * k), 90
                    else:
                        p, r = (x0 + 0.5, y1 - 4 - 8 * k), 270
                    put("Band_Top_8", grp, p[0], p[1], z - 0.5, r, bc)
    # corners
    for s in range(b["storeys"]):
        cy0 = y0 if s == 0 else y0 + sb
        for (cx, cy) in ((x0, cy0), (x1, cy0), (x1, y1), (x0, y1)):
            put("Corner_14" if tall else "Corner_12", grp, cx, cy, pz + s * hh, 0, bc)
    y0_full = y0
    if sb:  # terrace on the ground storey roof, south of the setback
        tz = pz + hh
        for k in range(int(b["w"] // 8)):
            put("Band_Top_8", grp, x0 + 4 + 8 * k, y0 + 0.5, tz - 1.0, 0, bc)
            put("Railing_8", grp, x0 + 4 + 8 * k, y0 + 0.4, tz + 0.4, 0, bc)
        put("Railing_8", grp, x0 + 0.4, y0 + sb / 2, tz + 0.4, 90, bc)
        put("Railing_8", grp, x1 - 0.4, y0 + sb / 2, tz + 0.4, 90, bc)
        tm = MB()
        tm.box(x0 + 0.5, y0 + 0.5, tz - 0.6, x1 - 0.5, y0 + sb + 0.5, tz + 0.4, "Concrete")
        tm.pillow(x0 + 1.0, y0 + 1.0, x1 - 1.0, y0 + sb, tz + 0.4, 1.1, overhang=0.3, res=1.0, seed=7, lump=0.3, droop=0.0)
        uniq(grp, tm.obj(f"{grp}_Terrace", bc))
        y0 = y0 + sb
    # top band + parapets
    for side in "SNEW":
        L = b["w"] if side in "SN" else b["d"]
        for k in range(int(L // 8)):
            if side == "S":
                p, r = (x0 + 4 + 8 * k, y0 + 0.5), 0
            elif side == "N":
                p, r = (x1 - 4 - 8 * k, y1 - 0.5), 180
            elif side == "E":
                p, r = (x1 - 0.5, y0 + 4 + 8 * k), 90
            else:
                p, r = (x0 + 0.5, y1 - 4 - 8 * k), 270
            put("Band_Top_8", grp, p[0], p[1], top - 1.0, r, bc)
            put("Parapet_8", grp, p[0], p[1], top, r, bc)
    # roof slab + snow (unique)
    mb = MB()
    mb.box(x0 + 0.5, y0 + 0.5, top - 0.6, x1 - 0.5, y1 - 0.5, top + 0.4, "Concrete")
    rr = rng(hash(grp) % 1000)
    mb.pillow(x0 + 1.0, y0 + 1.0, x1 - 1.0, y1 - 1.0, top + 0.4, 2.3, overhang=0.8, res=1.1, seed=rr.uniform(0, 50), lump=0.35, droop=0.0)
    for _k in range(rr.randint(3, 5)):
        mx = rr.uniform(x0 + 5, x1 - 5)
        my = rr.uniform(y0 + 5, y1 - 5)
        mr = rr.uniform(3.0, 6.0)
        mb.sphere((mx, my, top + 0.4 + 2.0), mr, "Snow", segs=14, rings=7, scale=(1.0, rr.uniform(0.7, 1.3), 0.17), cut_below=0)
    # snow on parapet copings (south side partly bare)
    for side, (ax0, ay0, ax1, ay1) in {"N": (x0, y1 - 0.65, x1, y1 + 0.65), "S": (x0, y0 - 0.65, x1, y0 + 0.65),
                                       "E": (x1 - 0.65, y0, x1 + 0.65, y1), "W": (x0 - 0.65, y0, x0 + 0.65, y1)}.items():
        t = 0.55 if side in "NW" else 0.35
        mb.pillow(ax0, ay0, ax1, ay1, top + 1.8, t, overhang=0.15, res=0.9, seed=rr.uniform(0, 50), lump=0.35)
    if b.get("pod"):
        px, py, pw, pd, ph = b["pod"]
        cx, cy = b["x"] + px, b["y"] + py
        mb.box(cx - pw / 2, cy - pd / 2, top + 0.4, cx + pw / 2, cy + pd / 2, top + ph, "PanelLight", bevel=0.1)
        mb.box(cx - pw / 2 - 0.2, cy - pd / 2 - 0.2, top + ph - 0.6, cx + pw / 2 + 0.2, cy + pd / 2 + 0.2, top + ph, "Trim", bevel=0.08)
        for k in range(int(pw // 4)):
            xx = cx - pw / 2 + 2 + 4 * k
            mb.box(xx - 1.2, cy - pd / 2 - 0.12, top + ph - 3.2, xx + 1.2, cy - pd / 2 + 0.1, top + ph - 1.2, "GlassLit" if k % 2 else "Glass")
        mb.pillow(cx - pw / 2, cy - pd / 2, cx + pw / 2, cy + pd / 2, top + ph, 1.2, overhang=0.6, res=1.0, seed=3, lump=0.3)
    ob = mb.obj(f"{grp}_Roof", bc)
    uniq(grp, ob)
    # roof equipment
    for mod, lx, ly, r in b.get("roof", []):
        put(mod, grp, (x0 + x1) / 2 + lx, (y0 + y1) / 2 + ly, top + 0.4 + 1.6, r, bc)
    if b.get("roofrail"):
        for side in "SNEW":
            L = b["w"] if side in "SN" else b["d"]
            for k in range(int(L // 8)):
                if side == "S":
                    p, r = (x0 + 4 + 8 * k, y0 + 0.5), 0
                elif side == "N":
                    p, r = (x1 - 4 - 8 * k, y1 - 0.5), 180
                elif side == "E":
                    p, r = (x1 - 0.5, y0 + 4 + 8 * k), 90
                else:
                    p, r = (x0 + 0.5, y1 - 4 - 8 * k), 270
                put("Railing_8", grp, p[0], p[1], top + 1.8, r, bc)
    if b.get("ladder"):
        side, off = b["ladder"]
        put("LadderCage_14", grp, x0 - 0.5, b["y"] + off, pz, 270, bc)
    # plinth
    y0 = y0_full
    if pz > 0:
        aS, aN, aE, aW = b["apron"]
        px0, py0, px1, py1 = x0 - aW, y0 - aS, x1 + aE, y1 + aN
        pm = MB()
        pm.box(px0, py0, -0.5, px1, py1, pz, "Concrete", bevel=0.15)
        pm.box(px0 - 0.05, py0 - 0.06, pz - 0.35, px1 + 0.05, py0 + 0.3, pz, "Hazard")
        for (rx0, rx1) in ((px0 + 0.4, px1 - 0.4),):
            pass
        ob = pm.obj(f"{grp}_Plinth", bc)
        uniq(grp, ob)
        BLOCK_RECTS.append((px0, py0, px1, py1))
        # railings along the front edge with stair gaps
        gaps = [(sx - 3.5, sx + 3.5) for (_m, sx, _sy, _r) in b.get("stairs", [])]
        if b.get("steps"):
            gaps = [(b["x"] - 4.5, b["x"] + 4.5)]
        x = px0 + 0.4
        while x + 8 <= px1 - 0.3:
            seg = (x, x + 8)
            if not any(g0 < seg[1] and g1 > seg[0] for g0, g1 in gaps):
                put("Railing_8", grp, x + 4, py0 + 0.35, pz, 0, bc)
            elif not any(g0 < x + 4 and g1 > x for g0, g1 in gaps):
                put("Railing_4", grp, x + 2, py0 + 0.35, pz, 0, bc)
            elif not any(g0 < x + 8 and g1 > x + 4 for g0, g1 in gaps):
                put("Railing_4", grp, x + 6, py0 + 0.35, pz, 0, bc)
            x += 8
        for sx_ in (px0 + 0.35, px1 - 0.35):
            y = py0 + 0.4
            while y + 8 <= y0 + 0.01:
                put("Railing_8", grp, sx_, y + 4, pz, 90, bc)
                y += 8
            if y < y0 - 0.5:
                put("Railing_4", grp, sx_, y + 2, pz, 90, bc)
        for (mod, sx_, sy_, r) in b.get("stairs", []):
            put(mod, grp, sx_, sy_, 0, r, bc)
            CLEAR_RECTS.append((sx_ - 5, sy_ - 8, sx_ + 5, sy_ + 4))
        if b.get("steps"):  # 2-high step block front + back
            sm = MB()
            for (yy, s) in ((py0, -1), (py1, 1)):
                for k in range(4):
                    d = (4 - k) * 0.9
                    sm.box(b["x"] - 4.5, yy + s * d - (0.9 if s < 0 else 0), 0, b["x"] + 4.5,
                           yy + s * d + (0 if s < 0 else 0.9) - s * 0.0, (k + 1) * 0.5, "Concrete", bevel=0.06)
            ob = sm.obj(f"{grp}_Steps", bc)
            uniq(grp, ob)
            CLEAR_RECTS.append((b["x"] - 6, py0 - 6, b["x"] + 6, py0))
            CLEAR_RECTS.append((b["x"] - 6, py1, b["x"] + 6, py1 + 6))
    else:
        BLOCK_RECTS.append((x0 - 1, y0 - 1, x1 + 1, y1 + 1))
    if b.get("sign"):
        mod, lx, _ = b["sign"]
        if mod == "Sign_Frostline":
            put(mod, grp, b["x"] + lx, y0 - 0.15, top - 4.6, 0, bc)
        else:
            put(mod, grp, x0 - 0.6, b["y"] + lx, 14.6, 270, bc)
    # drifts on N and W walls, icicles on N and E eaves
    dr = rng(hash(grp) % 997)
    base = pz if pz > 0 else 0.0
    if pz == 0:
        doorsides = {s for s, c in b["sides"][0].items() if set(c) & {"G", "D", "DD"}}
        for side in [s for s in ("N", "W") if s not in doorsides]:
            L = b["w"] if side == "N" else b["d"]
            n = max(1, int(L // 18))
            for k in range(n):
                t = (k + 0.5) / n
                mod = dr.choice(["SnowDrift_L", "SnowDrift_M"])
                D = 12 if mod.endswith("L") else 8
                if side == "N":
                    put(mod, grp, x0 + L * t + dr.uniform(-2, 2), y1 + D / 2 - 0.4, base, 180, bc)
                else:
                    put(mod, grp, x0 - D / 2 + 0.4, y0 + L * t + dr.uniform(-2, 2), base, 270, bc)
    for side in ("N", "E"):
        L = b["w"] if side == "N" else b["d"] - sb
        for k in range(int(L // 4)):
            if dr.random() > 0.6:
                continue
            if side == "N":
                put("IcicleRow_4", grp, x1 - 2 - 4 * k, y1 + 0.75, top + 1.5, 180, bc)
            else:
                put("IcicleRow_4", grp, x1 + 0.75, y0 + sb + 2 + 4 * k, top + 1.5, 90, bc)
    return side_info


# =============================================================================== interior (research room in A)
def build_interior(coll):
    grp = "A_Interior"
    ic = fl_lib.collection("INT_ResearchRoom", coll)
    ax, ay = -59.0, 47.0
    fz = 4.0
    x0, x1 = ax - 19, ax + 19          # inner faces of exterior walls (walls 1 thick)
    y0, y1 = ay - 15, ay + 15
    py = ay + 7.0                       # partition wall (room y0..py, storeroom py..y1)
    mb = MB()
    mb.box(x0, y0, fz - 0.1, x1, y1, fz + 0.05, "FloorInt")
    mb.box(ax - 1.5, y0, fz + 0.05, ax + 1.5, py, fz + 0.08, "MatInt")  # walkway mat
    mb.box(x0, y0, fz + 11.0, x1, y1, fz + 11.6, "CeilInt")
    for xx in (ax - 12, ax, ax + 12):   # exposed beams
        mb.box(xx - 0.4, y0, fz + 10.2, xx + 0.4, y1, fz + 11.0, "BeamInt")
    # lining (0.3 thick) with openings matching exterior modules on the ground storey
    t = 0.3
    # west wall: big window at y = ay (12 wide, sill 3.5..9.5)
    _lining(mb, "x", x0, x0 + t, y0, py, fz, [(ay - 6, 3.5, ay + 6, 9.5)])
    _lining(mb, "x", x0, x0 + t, py, y1, fz, [])
    # east wall: lit window S..., door - (E side codes S, WL, D, S from y0)
    _lining(mb, "x", x1 - t, x1, y0, py, fz, [(y0 + 8 + 1, 4.0, y0 + 8 + 7, 7.5), (y0 + 16 + 2, 0, y0 + 16 + 6, 7.5)])
    _lining(mb, "x", x1 - t, x1, py, y1, fz, [])
    # south wall: WL W DD WL W along x from x0-1
    sx0 = ax - 20
    opens = [(sx0 + 4 + 8 * k + o[0], o[1], sx0 + 4 + 8 * k + o[2], o[3]) for k, o in
             enumerate([OPEN["WL"], OPEN["W"], OPEN["DD"], OPEN["WL"], OPEN["W"]])]
    _lining(mb, "y", y0, y0 + t, x0, x1, fz, opens)
    _lining(mb, "y", y1 - t, y1, x0, x1, fz, [(ax - 20 + 12 + o, 4.0, ax - 20 + 12 + o + 6, 7.5) for o in (-3,)] +
            [(ax - 20 + 28 - 3, 4.0, ax - 20 + 28 + 3, 7.5)])
    # partition with door 5 x 8 and heavy frame
    _lining(mb, "y", py, py + 0.6, x0, x1, fz, [(ax - 2.5, 0, ax + 2.5, 8)])
    mb.box(ax - 3.1, py - 0.25, fz, ax - 2.5, py + 0.85, fz + 8.6, "WoodInt", bevel=0.05)
    mb.box(ax + 2.5, py - 0.25, fz, ax + 3.1, py + 0.85, fz + 8.6, "WoodInt", bevel=0.05)
    mb.box(ax - 3.1, py - 0.25, fz + 8.0, ax + 3.1, py + 0.85, fz + 8.6, "WoodInt", bevel=0.05)
    # wainscot + vertical trims
    for (wx0, wy0, wx1, wy1) in ((x0 + t, y0 + t, x0 + t + 0.08, py), (x1 - t - 0.08, y0 + t, x1 - t, py)):
        mb.box(wx0, wy0, fz, wx1, wy1, fz + 3.5, "WainInt")
    mb.box(x0 + t, py - 0.08, fz, ax - 3.1, py, fz + 3.5, "WainInt")
    mb.box(ax + 3.1, py - 0.08, fz, x1 - t, py, fz + 3.5, "WainInt")
    # conduit along the partition top
    mb.cyl((x0 + 0.5, py - 0.3, fz + 10.0), (x1 - 0.5, py - 0.3, fz + 10.0), 0.15, "Metal", segs=6)
    ob = mb.obj("A_Interior_Shell", ic)
    uniq(grp, ob)
    # furniture (kit instances)
    put("Console", grp, x0 + 2.0, ay - 3.5, fz, 90, ic)
    put("Console", grp, x0 + 2.0, ay + 2.8, fz, 90, ic)
    put("Console", grp, x0 + 4.2, py - 2.6, fz, 45, ic)
    put("Console", grp, x0 + 9.5, py - 2.0, fz, 0, ic)
    put("Console", grp, x0 + 15.6, py - 2.0, fz, 0, ic)
    put("Chair", grp, x0 + 5.6, ay - 1.0, fz, 90, ic)
    put("Chair", grp, x0 + 11.5, py - 5.5, fz, 10, ic)
    put("WallMonitor", grp, x0 + 0.35, ay + 9.0, fz + 6.0, 90, ic)
    put("ShelfUnit", grp, ax + 7.5, py - 1.2, fz, 0, ic)
    put("ShelfUnit", grp, ax + 14.0, py - 1.2, fz, 0, ic)
    put("Barrel", grp, ax + 3.9, py - 1.5, fz, 0, ic)
    put("BarrelRed", grp, ax + 4.3, py - 3.8, fz, 0, ic)
    put("Workbench", grp, ax + 2.0, ay - 4.0, fz, 0, ic)
    put("WallMonitor", grp, x1 - 0.35, ay - 6.0, fz + 6.5, 270, ic)
    put("Desk", grp, x1 - 2.2, ay - 9.0, fz, 270, ic)
    put("Desk", grp, x1 - 2.2, ay - 1.0, fz, 270, ic)
    put("Chair", grp, x1 - 5.5, ay - 8.0, fz, 280, ic)
    put("ServerRack", grp, x1 - 1.6, y0 + 2.0, fz, 270, ic)
    put("Locker", grp, x0 + 1.5, y0 + 1.6, fz, 90, ic)
    put("Locker", grp, x0 + 1.5, y0 + 3.7, fz, 90, ic)
    put("CrateWood_3", grp, ax + 1.0, ay - 4.0, fz, 15, ic) if False else None
    for xx in (ax - 12, ax, ax + 12):
        put("CeilingLight", grp, xx + (3 if xx == ax else 0), ay - 2, fz + 10.7, 0, ic)
    # storeroom
    put("ShelfUnit", grp, ax - 6, y1 - 1.3, fz, 180, ic)
    put("ShelfUnit", grp, ax + 1, y1 - 1.3, fz, 180, ic)
    put("CeilingLight", grp, ax, py + 4, fz + 10.7, 0, ic)
    # lights
    for xx in (ax - 12, ax, ax + 12):
        for yy in (ay - 2,):
            ld = bpy.data.lights.new("INT_Panel", 'AREA')
            ld.shape = 'RECTANGLE'
            ld.size, ld.size_y = 6, 2
            ld.energy = 1100
            ld.color = (1.0, 0.78, 0.55)
            lo = bpy.data.objects.new("INT_Panel", ld)
            lo.location = (xx + (3 if xx == ax else 0), yy, fz + 10.5)
            ic.objects.link(lo)
    ld = bpy.data.lights.new("INT_Store", 'POINT')
    ld.energy = 1500
    ld.color = (1.0, 0.8, 0.6)
    lo = bpy.data.objects.new("INT_Store", ld)
    lo.location = (ax, py + 4, fz + 9)
    ic.objects.link(lo)
    for (lx, ly) in ((x0 + 3.5, ay - 0.5), (x0 + 9.0, py - 3.0)):
        ld = bpy.data.lights.new("INT_Screen", 'POINT')
        ld.energy = 120
        ld.color = (0.35, 0.85, 0.95)
        ld.shadow_soft_size = 1.5
        lo = bpy.data.objects.new("INT_Screen", ld)
        lo.location = (lx, ly, fz + 4.5)
        ic.objects.link(lo)


def _lining(mb, axis, a0, a1, b0, b1, fz, openings, h=11.0):
    """Interior wall lining. axis 'x': slab spanning x a0..a1 (thin), along y b0..b1; openings (b_lo, z0, b_hi, z1)."""
    cuts = sorted([o for o in openings if o[2] > b0 and o[0] < b1], key=lambda o: o[0])
    cur = b0

    def bx(c0, c1, z0, z1):
        if c1 - c0 < 0.01 or z1 - z0 < 0.01:
            return
        if axis == "x":
            mb.box(a0, c0, fz + z0, a1, c1, fz + z1, "WallInt")
        else:
            mb.box(c0, a0, fz + z0, c1, a1, fz + z1, "WallInt")
    for (o0, z0, o1, z1) in cuts:
        bx(cur, o0, 0, h)
        bx(o0, o1, 0, z0)
        bx(o0, o1, z1, h)
        cur = o1
    bx(cur, b1, 0, h)


# =============================================================================== props & dressing
def build_props(coll, Hh, xs, ys):
    pc = fl_lib.collection("PROPS", coll)
    g = "Yard"

    def gz(x, y):
        return max(0.0, min(height_at(Hh, xs, ys, x, y), 0.6)) - 0.15

    P = [
        # courtyard island: tank farm + pipe racks
        ("TankHorizontal", -12, -6, 0), ("TankHorizontal", -12, 2, 0), ("PipeRack_8", 2, -2, 0), ("PipeRack_8", 10, -2, 0),
        ("GasRack", -24, -10, 90), ("Generator", -24, 4, 90),
        # containers west of island
        ("Container_Blue", -84, -14, 90), ("Container_Navy", -80, -38, 0), ("Container_Rust", -112, -70, 80),
        # crates & barrels at A stair
        ("CrateWood_4", -70, 21.0, 8), ("CrateWood_6x4", -76, 21.0, -4), ("CrateWood_3", -66.0, 21.2, 20),
        ("Barrel", -48, 21.2, 0), ("Barrel", -45.6, 21.0, 0), ("BarrelRed", -50.4, 21.4, 0),
        ("CrateMetal_4", -41, 21.1, 12),
        # B stairs
        ("CrateWood_4", 12, 21, -10), ("Pallet", 16, 20, 5), ("Barrel", -14, 22, 0),
        # garage apron (D)
        ("SnowVehicle", 62, 32, 200), ("Bollard", 70.0, 0.8, 0), ("Bollard", 70.0, 15.2, 0), ("Bollard", 70.0, 24.8, 0),
        ("Bollard", 70.0, 39.2, 0), ("BarrierYellow_8", 66, -6, 0), ("CrateMetal_4", 69, 44, 0), ("CrateMetal_4", 69, 48.5, 10),
        ("Barrel", 75, 44, 0), ("Barrel", 77.5, 44.6, 0), ("Barrel", 76, 46.8, 0), ("CableReel", 65, 46, 30),
        ("TankVertical", 108, 50, 0), ("TankVertical", 100, 56, 0),
        # E vehicle bay
        ("Pallet", 68, -56, 10), ("CrateWood_6x4", 70, -59, 0), ("JerseyBarrier_8", 60, -80, 90), ("JerseyBarrier_8", 52, -86, 0),
        # F generator area
        ("Generator", 40, -32, 0), ("Barrel", 27, -40, 0), ("Barrel", 27, -43, 0), ("CrateWood_4", 26, -60, 0),
        ("PipeRack_8", 34, -30, 90),
        # comms
        ("LatticeTower_44", 82, 70, 0), ("DishLarge", 96, 70, 0), ("Mast_20", 30, 70, 0),
        # west: guard booth + barriers + chicane
        ("GuardBooth", -112, 64, 270), ("JerseyBarrier_8", -105, -12, 80), ("JerseyBarrier_8", -93, -6, 100),
        ("Container_Navy", -118, 20, 0), ("Container_Blue", -118, 30, 3),
        # octagon hut J + crates
        ("OctagonHut", 40, -14, 0), ("CrateWood_4", 50, -22, 30), ("Barrel", 30, -24, 0),
        # duct from A to B on the north side
        ("DuctRound_8", -31.5, 62, 0), ("DuctRound_8", -23.5, 62, 0) if False else ("DuctRound_8", -35, 58, 0),
        # misc near H
        ("CrateWood_3", -2, -24, 30), ("Pallet", -2, -30, 0), ("BarrelRed", -3, -36, 0),
        ("Sign_Plate", -6, 26, 0), ("Sign_Plate", 56, -6, 0),
        ("Container_Blue", 8, -16, 90), ("Mast_20", 100, 46, 0),
        ("CrateWood_4", -88, -28, 12), ("CrateWood_6x4", -78, -2, -6), ("Barrel", -74, 0, 0), ("Barrel", -71.8, -0.8, 0),
        ("Pallet", 30, 20, 15), ("CrateMetal_4", 34, 22, 0), ("Barrel", 26, 18, 0), ("Generator", 106, -6, 90),
        ("CrateWood_4", -40, -40, 5), ("BarrierYellow_8", -30, -40, 0), ("JerseyBarrier_8", -60, -40, 0),
        ("CrateWood_3", 60, -48, 20), ("Barrel", 61, -52, 0), ("BarrelRed", 63, -50, 0),
        ("SnowDrift_M", -40, 26.5, 0) if False else ("Rock_M", 128, -20, 30),
        ("Rock_L", -136, -60, 0), ("Rock_M", 118, -96, 70), ("Rock_M", -120, -98, 10), ("Rock_L", 136, 60, 40),
    ]
    for mod, x, y, r in P:
        z = gz(x, y)
        if mod in ("LatticeTower_44", "TankVertical", "GuardBooth", "Rock_L", "Rock_M"):
            z = height_at(Hh, xs, ys, x, y) - 0.5
        put(mod, g, x, y, z, r, pc)
    # tank pad + duct between A and B along the plinth back
    # lamp posts along the ring outer edge
    for (x, y, r) in ((-110, -30, 270), (-110, 0, 270), (-60, -62, 180), (-20, -62, 180), (10, -62, 180),
                      (-70, 21, 0), (-30, 21, 0), (33, -20, 90), (70, -12, 90), (70, -70, 90)):
        put("LampPost", g, x, y, gz(x, y), r, pc)
    # fence around the compound (open at gates / spur / mountain)
    fx0, fx1, fy0, fy1 = -122.0, 120.0, -96.0, 100.0
    runs = [((fx0, fy0), (fx1, fy0)), ((fx1, fy0), (fx1, fy1)), ((fx1, fy1), (fx0 + 60, fy1)), ((fx0, fy1 - 60), (fx0, fy0))]
    gates = [(-99, fy1), (60, fy0), (-99, fy0)]
    for (ax_, ay_), (bx_, by_) in runs:
        L = math.hypot(bx_ - ax_, by_ - ay_)
        n = int(L // 8)
        dx, dy = (bx_ - ax_) / L, (by_ - ay_) / L
        rot = math.degrees(math.atan2(dy, dx))
        for k in range(n):
            cx, cy = ax_ + dx * (8 * k + 4), ay_ + dy * (8 * k + 4)
            if any(math.hypot(cx - gx, cy - gy) < 12 for gx, gy in gates):
                continue
            if mountain_amount(cx, cy) > -8:
                continue
            put("FencePanel_8", g, cx, cy, height_at(Hh, xs, ys, cx, cy) - 0.3, rot + 180, pc)


def scatter_trees(coll, Hh, xs, ys):
    tc = fl_lib.collection("TREES", coll)
    roads = road_polylines()
    r = rng(2024)
    clusters = [  # (x0, x1, y0, y1, count, mix)
        (-145, -105, -40, 40, 26, "LLMMS"), (-140, -60, -108, -80, 14, "LMS"), (-40, 50, -108, -84, 9, "MLS"),
        (106, 148, -80, 10, 26, "LLMMS"), (90, 148, 30, 120, 18, "LLMMS"), (-30, 60, 76, 120, 10, "MLS"),
        (-145, -100, 45, 110, 6, "ML"), (96, 110, -14, -2, 3, "SM"), (106, 118, 0, 45, 6, "L"), (40, 56, -8, -2, 3, "LM"), (-92, -86, -48, -42, 2, "S"),
        (-110, -88, 30, 60, 4, "ML"),
    ]
    placed = []
    pts_all = []
    for x0, x1, y0, y1, n, mix in clusters:
        tries = 0
        k = 0
        while k < n and tries < 600:
            tries += 1
            x, y = r.uniform(x0, x1), r.uniform(y0, y1)
            if not (TX0 + 4 < x < TX1 - 4 and TY0 + 4 < y < TY1 - 4):
                continue
            if any(seg_dist(np.array([x]), np.array([y]), p)[0] < ROAD_W / 2 + 6 for p in roads.values()):
                continue
            if any(bx0 - 6 < x < bx1 + 6 and by0 - 6 < y < by1 + 6 for (bx0, by0, bx1, by1) in BLOCK_RECTS):
                continue
            if any(math.hypot(x - px, y - py) < 6.0 for px, py in placed):
                continue
            if mountain_amount(x, y) > 25:
                continue
            kind = "Pine_" + r.choice(mix)
            z = height_at(Hh, xs, ys, x, y) - 0.4
            s = r.uniform(0.85, 1.15)
            ob = put(kind, "Trees", x, y, z, r.uniform(0, 360), tc)
            ob.scale = (s, s, s * r.uniform(0.95, 1.1))
            PLACEMENTS[-1] = PLACEMENTS[-1] + (round(s, 3),)
            placed.append((x, y))
            k += 1
    return placed


# =============================================================================== main
def build_map(scene, kit_objs):
    KIT.update(kit_objs)
    lib = bpy.context.view_layer.layer_collection.children.get("KIT_Library")
    if lib:
        lib.exclude = True
    root = fl_lib.collection("FROSTLINE_MAP")
    roads = road_polylines()
    # buildings first (they register plinth/clear rects used by the terrain)
    bcoll = fl_lib.collection("BUILDINGS", root)
    CLEAR_RECTS.extend([(52, -4, 74, 44), (60, -100, 70, -60)])
    for b in BUILDINGS:
        build_building(b, bcoll)
    # A-B deck: makes the north plinth one continuous terrace
    dk = MB()
    dk.box(-37.6, 25.0, -0.5, -25.4, 40.0, 4.0, "Concrete", bevel=0.15)
    dk.box(-37.65, 24.94, 3.65, -25.35, 25.3, 4.0, "Hazard")
    uniq("A_Research", dk.obj("AB_Deck", bcoll))
    BLOCK_RECTS.append((-37.6, 25.0, -25.4, 40.0))
    put("Railing_8", "A_Research", -33.2, 25.35, 4.0, 0, bcoll)
    put("Railing_4", "A_Research", -27.3, 25.35, 4.0, 0, bcoll)
    put("CrateWood_4", "A_Research", -31.5, 30.0, 4.0, 8, bcoll)
    put("CrateWood_3", "A_Research", -31.2, 30.2, 8.0, -12, bcoll)
    put("CrateMetal_4", "A_Research", -27.6, 35.0, 4.0, 0, bcoll)
    # B-C link corridor
    lk = MB()
    lk.box(16, 48, 4, 33, 56, 14, "PanelLight", bevel=0.1)
    lk.box(15.8, 47.8, 13.4, 33.2, 56.2, 14.4, "Trim", bevel=0.08)
    for k in range(3):
        xx = 19 + k * 5.5
        lk.box(xx, 47.9, 8, xx + 3, 48.0, 11, "GlassLit" if k == 1 else "Glass")
    lk.box(16, 48, 0, 33, 56, 4, "Concrete", bevel=0.1)
    lk.pillow(16.3, 48.3, 32.7, 55.7, 14.4, 1.2, overhang=0.6, res=1.0, seed=4)
    uniq("B_LabAnnex", lk.obj("BC_Link", bcoll))
    BLOCK_RECTS.append((16, 48, 33, 56))
    # terrain + roads
    tcoll = fl_lib.collection("TERRAIN", root)
    Hh, xs, ys = build_terrain(tcoll, roads)
    rm = MB()
    zoff = {"Ring": 0.06, "NorthStub": 0.08, "EastSpur": 0.07, "WestGate": 0.09, "Apron": 0.05}
    for name, pts in roads.items():
        road_strip(rm, pts, ROAD_W if name != "Apron" else 20.0, zoff[name])
    # road paint: dashed centre line on the ring + hazard boxes before the roll-ups
    ring = roads["Ring"]
    acc = 0.0
    for a, b_ in zip(ring[:-1], ring[1:]):
        A, B = Vector((*a, 0)), Vector((*b_, 0))
        L = (B - A).length
        d = (B - A).normalized()
        t = 0.0
        while t < L:
            if int((acc + t) // 4) % 2 == 0:
                p0 = A + d * t
                p1 = A + d * min(t + 4, L)
                n = Vector((-d.y, d.x, 0))
                bm = bmesh.new()
                vs = [bm.verts.new(p0 + n * 0.3 + Vector((0, 0, 0.11))), bm.verts.new(p1 + n * 0.3 + Vector((0, 0, 0.11))),
                      bm.verts.new(p1 - n * 0.3 + Vector((0, 0, 0.11))), bm.verts.new(p0 - n * 0.3 + Vector((0, 0, 0.11)))]
                bm.faces.new(vs[::-1])
                rm._merge(bm, "Paint")
            t += 4
        acc += L
    for yy in (8, 32):
        for (a0, b0, a1, b1) in ((60, yy - 6, 71.5, yy - 5.5), (60, yy + 5.5, 71.5, yy + 6), (60, yy - 6, 60.5, yy + 6)):
            rm.box(a0, b0, 0.06, a1, b1, 0.12, "Paint")
    rm.box(60, -24, 0.06, 65.5, -12, 0.12, "Hazard") if False else None
    uniq("Roads", rm.obj("Roads", tcoll, keep_uv=True))
    build_backdrop(tcoll)
    build_interior(bcoll)
    build_props(root, Hh, xs, ys)
    # free-standing drifts against plinth faces (N/W) and road-side snow mounds
    dc = fl_lib.collection("DRIFTS", root)
    for (x, y, r, m) in ((-86.6, 40, 270, "SnowDrift_L"), (-60, 70.6, 180, "SnowDrift_L"),
                         (-4, 70.6, 180, "SnowDrift_L"), (44, 73.6, 180, "SnowDrift_M"), (-73.6, -16, 270, "SnowDrift_M")):
        put(m, "Drifts", x, y, 0.0, r, dc)
    scatter_trees(root, Hh, xs, ys)
    return Hh, xs, ys
