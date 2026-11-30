"""wall_concrete / wall_brick / wall_plaster: 8 x 11 x 1 wall sections with four pre-fractured states.

One fracture pipeline, three VARIANTS (atlas, seed, durability bands, collision material, exposed reinforcement).
wall_concrete keeps its original parameters and random-draw order, so it rebuilds byte-identical.

State0_Intact     plain slab, formwork tie holes and seams in the texture.
State1_Damaged    the slab minus bullet pocks and edge chips (exact boolean, baked here, never at runtime).
State2_Fractured  a seeded 3D Voronoi fracture of the slab (bmesh bisect_plane cells). Cracks open near the
                  impact, a few front-layer chunks are gone and expose the block core behind; still blocking.
State3_Breached   every hole cell removed: a ragged opening that always contains a clear 4.5 x 7 rectangle from the
                  floor up, with exposed rebar stubs and rubble. Collision boxes are rasterised from the remaining
                  cells so they trace the hole.
Debris_NN         the actual removed cells (origin on each centroid), spawned client-side when a state is entered.
"""
import math
import random

import bmesh
import numpy as np
from mathutils import Matrix, Vector

import dst_lib as L

ID = "wall_concrete"
SEED = 4117
W, T, H = 8.0, 1.0, 11.0
LO = Vector((-W / 2, -T / 2, 0.0))
HI = Vector((W / 2, T / 2, H))
CLEAR = (-2.25, 2.25, 0.0, 7.0)  # x0, x1, z0, z1: the traversable rectangle the breach must always contain
IMPACT = Vector((0.35, -0.5, 4.3))
PLANAR = (0, 2, -W / 2, 0.0, W / 2, H)
# nominal hole outline (XZ), open at the floor; the real edge is the ragged cell boundary around it
HOLE = [(-2.75, 0.0), (-2.75, 6.2), (-2.35, 7.25), (-1.25, 7.85), (0.15, 8.1), (1.45, 7.85), (2.45, 7.2),
        (2.85, 6.1), (2.85, 0.0)]


def clamp(v, a, b):
    return max(a, min(b, v))


def make_atlas(pocks):
    A = L.Atlas(ID, 1024, seed=SEED)
    pl = (-W / 2, 0.0, W / 2, H)
    A.region("face", (0.0, 0.5, 0.4, 1.0), L.gen_concrete(tie_holes=(2.0, 2.75), planar=pl), mode="planar",
             planar=PLANAR)
    A.region("face_dmg", (0.0, 0.0, 0.4, 0.5),
             L.gen_concrete(tie_holes=(2.0, 2.75), cracks=0.8, damage_spots=pocks, planar=pl, stain=0.4),
             mode="planar", planar=PLANAR)
    A.region("core", (0.4, 0.5, 0.7, 1.0), L.gen_core(), studs=2.5)
    A.region("block", (0.4, 0.0, 0.7, 0.5), L.gen_block(studs=3.0), studs=3.0)
    A.region("edge", (0.7, 0.5, 1.0, 1.0), L.gen_concrete(base="#8A8984"), studs=3.0)
    A.region("rebar", (0.7, 0.25, 1.0, 0.5), L.gen_metal(base="#5A3B2A", rust=0.85, rough=0.7, metal=0.6),
             studs=1.0)
    A.region("rubble", (0.7, 0.0, 1.0, 0.25), L.gen_core(base="#B3AEA4", aggregate="#86817A"), studs=1.5)
    return A


def _uv_grid(w, h, planar, studs):
    if planar:
        lu, lv, hu, hv = planar
        uu = np.linspace(lu, hu, w)[None, :].repeat(h, 0)
        vv = np.linspace(hv, lv, h)[:, None].repeat(w, 1)
    else:
        su = studs / max(w, h)
        uu = np.arange(w)[None, :].repeat(h, 0) * su
        vv = (h - 1 - np.arange(h))[:, None].repeat(w, 1) * su
    return uu, vv


def _damage(alb, height, uu, vv, w, h, seed, cracks, spots, chip_rgb):
    if cracks:
        n = 1 << int(math.ceil(math.log2(max(w, h))))
        cr = L.tg.cracks(n, seed + 9, count=30, width=1.2, coverage=0.55 - cracks * 0.25)[:h, :w]
        alb *= (1.0 - 0.5 * cr)[..., None]
        height -= 0.02 * cr
    for (x, z, r) in (spots or []):
        d = np.sqrt((uu - x) ** 2 + (vv - z) ** 2)
        halo = np.clip(1.0 - d / (r * 2.6), 0, 1) ** 1.5
        chip = np.clip(1.0 - d / (r * 1.4), 0, 1)
        core = np.clip(1.0 - d / (r * 0.7), 0, 1)
        alb[:] = alb * (1.0 - 0.35 * halo)[..., None]
        alb[:] = alb * (1 - chip[..., None] * 0.8) + L.hexc(chip_rgb)[None, None, :] * chip[..., None] * 0.8
        alb *= (1.0 - 0.55 * core)[..., None]
        height -= 0.04 * chip


def gen_brick(base="#8A4632", mortar="#A39B8E", bw=0.75, bh=0.25, planar=None, studs=3.0, cracks=0.0,
              damage_spots=None, soot=0.25):
    """Running-bond brick with per-brick tint. planar=(lu, lv, hu, hv) maps asset studs; else `studs` per swatch."""
    def g(w, h, seed):
        uu, vv = _uv_grid(w, h, planar, studs)
        row = np.floor(vv / bh)
        xo = uu + (row % 2) * bw * 0.5
        col = np.floor(xo / bw)
        du = np.abs((xo / bw) % 1.0 - 0.5) * bw
        dv = np.abs((vv / bh) % 1.0 - 0.5) * bh
        joint = np.clip(1.0 - np.minimum(bw / 2 - du, bh / 2 - dv) / 0.03, 0, 1)
        hsh = np.modf(np.abs(np.sin(row * 12.9898 + col * 78.233) * 43758.5453))[0]
        n1 = L.noise(w, h, seed, beta=1.6, fmin=8)
        tint = (0.8 + 0.32 * hsh)[..., None] * (1 + 0.07 * n1[..., None])
        alb = L.hexc(base)[None, None, :] * tint
        alb = alb * (1 - joint[..., None]) + L.hexc(mortar)[None, None, :] * joint[..., None]
        dirt = np.clip(L.noise(w, h, seed + 3, beta=3.0, fmin=1) * 0.5 + 0.2, 0, 1) * soot
        alb *= (1.0 - 0.3 * dirt)[..., None]
        height = -0.03 * joint + 0.004 * n1
        _damage(alb, height, uu, vv, w, h, seed, cracks, damage_spots, "#C98463")
        return dict(albedo=np.clip(alb, 0, 1), height=height, rough=np.full((h, w), 0.88, np.float32),
                    metal=np.zeros((h, w), np.float32))
    return g


def gen_plaster(base="#CFCBC2", band="#6F7378", band_top=3.2, planar=None, studs=3.0, cracks=0.0,
                damage_spots=None, stain=0.3):
    """Painted plaster partition with a darker lower band (as in the test-room sheet)."""
    def g(w, h, seed):
        uu, vv = _uv_grid(w, h, planar, studs)
        n1 = L.noise(w, h, seed, beta=2.4, fmin=2)
        n2 = L.noise(w, h, seed + 1, beta=1.3, fmin=20, aniso=(1.0, 3.0))
        alb = L.hexc(base)[None, None, :] * (1 + 0.035 * n1[..., None] + 0.015 * n2[..., None])
        if planar:
            low = (vv < band_top).astype(np.float32)
            stripe = (np.abs(vv - band_top) < 0.06).astype(np.float32)
            alb = alb * (1 - low[..., None]) + L.hexc(band)[None, None, :] * low[..., None] * (
                1 + 0.04 * n1[..., None])
            alb = alb * (1 - stripe[..., None] * 0.5)
        dirt = np.clip(L.noise(w, h, seed + 3, beta=3.0, fmin=1) * 0.5 + 0.2, 0, 1) * stain
        alb *= (1.0 - 0.2 * dirt)[..., None]
        height = 0.002 * n1 + 0.001 * n2
        _damage(alb, height, uu, vv, w, h, seed, cracks, damage_spots, "#EDE9E1")
        return dict(albedo=np.clip(alb, 0, 1), height=height, rough=np.full((h, w), 0.75, np.float32),
                    metal=np.zeros((h, w), np.float32))
    return g


def make_atlas_brick(pocks):
    A = L.Atlas(ID, 1024, seed=SEED)
    pl = (-W / 2, 0.0, W / 2, H)
    A.region("face", (0.0, 0.5, 0.4, 1.0), gen_brick(planar=pl), mode="planar", planar=PLANAR)
    A.region("face_dmg", (0.0, 0.0, 0.4, 0.5), gen_brick(planar=pl, cracks=0.7, damage_spots=pocks, soot=0.4),
             mode="planar", planar=PLANAR)
    A.region("core", (0.4, 0.5, 0.7, 1.0), L.gen_core(base="#A65A3C", aggregate="#B8AFA2"), studs=2.5)
    A.region("block", (0.4, 0.0, 0.7, 0.5), gen_brick(base="#7A3E2C", studs=3.0, soot=0.5), studs=3.0)
    A.region("edge", (0.7, 0.5, 1.0, 1.0), gen_brick(studs=3.0), studs=3.0)
    A.region("rebar", (0.7, 0.25, 1.0, 0.5), L.gen_metal(base="#5A3B2A", rust=0.85, rough=0.7, metal=0.6),
             studs=1.0)
    A.region("rubble", (0.7, 0.0, 1.0, 0.25), L.gen_core(base="#9C5034", aggregate="#C08A6E"), studs=1.5)
    return A


def make_atlas_plaster(pocks):
    A = L.Atlas(ID, 1024, seed=SEED)
    pl = (-W / 2, 0.0, W / 2, H)
    A.region("face", (0.0, 0.5, 0.4, 1.0), gen_plaster(planar=pl), mode="planar", planar=PLANAR)
    A.region("face_dmg", (0.0, 0.0, 0.4, 0.5), gen_plaster(planar=pl, cracks=0.9, damage_spots=pocks, stain=0.5),
             mode="planar", planar=PLANAR)
    A.region("core", (0.4, 0.5, 0.7, 1.0), L.gen_core(base="#DAD6CD", aggregate="#BDB8AE"), studs=2.5)
    A.region("block", (0.4, 0.0, 0.7, 0.5), L.gen_wood(base="#A9825A", dark="#7A5A3A", grain_dir="h", plank=40,
                                                       raw=True), studs=3.0)
    A.region("edge", (0.7, 0.5, 1.0, 1.0), gen_plaster(studs=3.0), studs=3.0)
    A.region("rebar", (0.7, 0.25, 1.0, 0.5), L.gen_wood(base="#B58C5C", dark="#86653F", raw=True), studs=1.0)
    A.region("rubble", (0.7, 0.0, 1.0, 0.25), L.gen_core(base="#E2DED6", aggregate="#C9C4BA"), studs=1.5)
    return A


VARIANTS = {
    "concrete": dict(id="wall_concrete", display="Concrete Wall Section", seed=4117, matcat="concrete",
                     atlas=lambda p: make_atlas(p), bands=(150, 250, 400), col="Concrete", stubs="rebar",
                     stub_r=0.045, stub_sides=3),
    "brick": dict(id="wall_brick", display="Brick Wall Section", seed=4229, matcat="brick",
                  atlas=lambda p: make_atlas_brick(p), bands=(120, 220, 360), col="Brick", stubs=None),
    "plaster": dict(id="wall_plaster", display="Plaster Partition", seed=4337, matcat="plaster",
                    atlas=lambda p: make_atlas_plaster(p), bands=(60, 90, 150), col="Plaster", stubs="lath",
                    stub_r=0.06, stub_sides=4),
}


def pock_list(rng):
    pts = []
    tries = 0
    while len(pts) < 16 and tries < 500:
        tries += 1
        if len(pts) < 9:
            x, z = IMPACT.x + rng.gauss(0, 1.3), IMPACT.z + rng.gauss(0, 1.5)
        else:
            x, z = rng.uniform(-3.3, 3.3), rng.uniform(1.2, 9.6)
        x, z = clamp(x, -3.5, 3.5), clamp(z, 0.8, 10.2)
        if any((x - a) ** 2 + (z - b) ** 2 < 0.55 ** 2 for a, b, _ in pts):
            continue
        pts.append((round(x, 3), round(z, 3), round(rng.uniform(0.11, 0.2), 3)))
    return pts


def classify(bm, idx, front="face_dmg", back="face", interior=None):
    """Region per face from its position: front/back planes, outer perimeter, else interior(f) or 'core'."""
    rl = bm.faces.layers.int.get("rgn") or bm.faces.layers.int.new("rgn")
    eps = 2e-4
    for f in bm.faces:
        vs = [v.co for v in f.verts]
        if all(abs(v.y + T / 2) < eps for v in vs):
            r = front
        elif all(abs(v.y - T / 2) < eps for v in vs):
            r = back
        elif (all(abs(v.x + W / 2) < eps for v in vs) or all(abs(v.x - W / 2) < eps for v in vs)
              or all(abs(v.z) < eps for v in vs) or all(abs(v.z - H) < eps for v in vs)):
            r = "edge"
        else:
            r = interior(f) if interior else "core"
        f[rl] = idx[r]
    return rl


# ----------------------------------------------------------------------------------------------------------------------
def build_intact(idx):
    g = L.Geo(idx)
    g.cbox((0, 0, H / 2), (W, T, H), "edge", regions={"-y": "face", "+y": "face"})
    return g


def build_damaged(idx, pocks, rng):
    g = L.Geo(idx)
    g.cbox((0, 0, H / 2), (W, T, H), "edge", regions={"-y": "face_dmg", "+y": "face"})
    cut = L.Geo(idx)
    for (x, z, r) in pocks:
        d = rng.uniform(0.09, 0.16)
        pts = []
        for k in range(6):
            a = 2 * math.pi * k / 6 + rng.uniform(-0.25, 0.25)
            rr = r * rng.uniform(0.8, 1.15)
            pts.append((x + math.cos(a) * rr, -T / 2 - 0.06, z + math.sin(a) * rr))
            pts.append((x + math.cos(a) * rr * 0.3, -T / 2 + d, z + math.sin(a) * rr * 0.3))
        cut.hull(pts, "core")
    # chips knocked off the front edges and one corner
    chips = [("top", -1.8), ("top", 2.2), ("left", 3.1), ("right", 7.4), ("left", 9.2)]
    for side, t in chips:
        if side == "top":
            c = Vector((t, -T / 2, H))
        elif side == "left":
            c = Vector((-W / 2, -T / 2, t))
        else:
            c = Vector((W / 2, -T / 2, t))
        s = rng.uniform(0.25, 0.42)
        pts = [c + Vector((rng.uniform(-s, s), rng.uniform(-s * 0.9, s * 0.6), rng.uniform(-s, s)))
               for _ in range(9)]
        pts.append(c + Vector((0, -0.3, 0)))
        cut.hull(pts, "core")
    out = L.boolean_subtract(g, cut)
    classify(out.bm, idx, front="face_dmg", back="face")
    return out


# ----------------------------------------------------------------------------------------------------------------------
def point_in_poly(x, z, poly):
    inside = False
    n = len(poly)
    for i in range(n):
        x1, z1 = poly[i]
        x2, z2 = poly[(i + 1) % n]
        if (z1 > z) != (z2 > z):
            xi = x1 + (z - z1) * (x2 - x1) / (z2 - z1)
            if x < xi:
                inside = not inside
    return inside


def in_hole(x, z):
    return point_in_poly(x, z, HOLE + [(HOLE[-1][0], -1.0), (HOLE[0][0], -1.0)])


def sample_outline(step):
    pts = []
    centre = Vector((0.05, 0.0, 3.6))
    for i in range(len(HOLE) - 1):
        a = Vector((HOLE[i][0], 0, HOLE[i][1]))
        b = Vector((HOLE[i + 1][0], 0, HOLE[i + 1][1]))
        n = max(1, int(round((b - a).length / step)))
        for k in range(n):
            p = a.lerp(b, (k + 0.5) / n)
            t = (b - a).normalized()
            nrm = Vector((t.z, 0, -t.x))
            if nrm.dot(p - centre) < 0:
                nrm = -nrm
            pts.append((p, nrm))
    return pts


def make_sites(rng):
    sites, kinds = [], []

    def add(p, kind):
        sites.append((round(p[0], 4), round(p[1], 4), round(clamp(p[2], 0.12, H - 0.12), 4)))
        kinds.append(kind)

    for k, (p, n) in enumerate(sample_outline(0.95)):
        y = (-0.24 if k % 2 == 0 else 0.24) + rng.uniform(-0.05, 0.05)
        j = rng.uniform(-0.12, 0.12)
        po = p + n * (0.5 + j)
        pi = p - n * (0.55 + j)
        add((clamp(po.x, -3.85, 3.85), y, po.z), "ring_out")
        add((pi.x, -y, pi.z), "ring_in")
    # stacked two-layer interior sites: the front cell of each pair stops near y = 0, so removing it exposes the core
    for (x, z) in [(-1.25, 1.5), (1.25, 1.6), (-1.1, 4.3), (1.35, 4.5), (0.1, 6.3), (0.1, 2.9)]:
        jx, jz = rng.uniform(-0.15, 0.15), rng.uniform(-0.15, 0.15)
        add((x + jx, -0.27, z + jz), "hole_front")
        add((x + jx, 0.27, z + jz), "hole_back")
    outer = []
    tries = 0
    while len(outer) < 14 and tries < 4000:
        tries += 1
        x, z = rng.uniform(-3.8, 3.8), rng.uniform(0.3, H - 0.3)
        # keep clear of the hole and its ring band
        near = in_hole(x, z) or any(in_hole(x + dx, z + dz) for dx, dz in
                                    ((0.95, 0), (-0.95, 0), (0, 0.95), (0, -0.95), (0.7, 0.7), (-0.7, 0.7)))
        if near or any((x - a) ** 2 + (z - b) ** 2 < 1.75 ** 2 for a, b in outer):
            continue
        outer.append((x, z))
        add((x, -0.22 if len(outer) % 2 else 0.22, z), "outer")
    return sites, kinds


def tag_cell(bm, idx, kind):
    def interior(f):
        if kind == "hole_back" and f.normal.y < -0.7:
            return "block"
        return "core"
    classify(bm, idx, front="face_dmg", back="face", interior=interior)


def deform_cell(bm, gap, push=0.0, tilt_deg=0.0, rng=None):
    """Shrink towards the centroid (opens hairline cracks) while keeping faces on the module's outer planes flush,
    then optionally push towards -Y and tilt about the centroid."""
    c = L.bm_centroid(bm)
    lo, hi = L.bm_bounds(bm)
    size = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z, 0.1)
    s = 1.0 - gap / size
    eps = 2e-4
    for v in bm.verts:
        p = c + (v.co - c) * s
        if abs(v.co.x - LO.x) < eps or abs(v.co.x - HI.x) < eps:
            p.x = v.co.x
        if abs(v.co.z - LO.z) < eps or abs(v.co.z - HI.z) < eps:
            p.z = v.co.z
        if abs(v.co.y - LO.y) < eps or abs(v.co.y - HI.y) < eps:
            p.y = v.co.y
        v.co = p
    if tilt_deg and rng:
        ax = Vector((rng.uniform(-1, 1), rng.uniform(-0.3, 0.3), rng.uniform(-1, 1))).normalized()
        R = Matrix.Rotation(math.radians(tilt_deg), 4, ax)
        M = Matrix.Translation(c) @ R @ Matrix.Translation(-c)
        bmesh.ops.transform(bm, matrix=M, verts=list(bm.verts))
    if push:
        bmesh.ops.translate(bm, vec=Vector((0, -push, 0)), verts=list(bm.verts))
    bm.normal_update()


def rubble_chunk(geo, rng, centre, size, region="rubble"):
    sx, sy, sz = size
    pts = [Vector(centre) + Vector((rng.uniform(-sx, sx), rng.uniform(-sy, sy), rng.uniform(0, sz) * 2))
           for _ in range(8)]
    for p in pts:
        p.z = max(p.z, 0.0)
    pts.append(Vector(centre) + Vector((0, 0, 0)))
    geo.hull(pts, region)


def raster_boxes(planes_list, res=0.25):
    """Rasterise the remaining cells in XZ (sampled at three depths) and merge into boxes spanning the thickness."""
    nx = int(round(W / res))
    nz = int(round(H / res))
    ys = (-0.38, -0.12, 0.12, 0.38)
    solid = [[False] * nz for _ in range(nx)]
    for i in range(nx):
        x = LO.x + (i + 0.5) * res
        for k in range(nz):
            z = (k + 0.5) * res
            for pl in planes_list:
                if any(L.point_in_planes(Vector((x, y, z)), pl, eps=1e-6) for y in ys):
                    solid[i][k] = True
                    break
    runs = []
    for i in range(nx):
        col = []
        k = 0
        while k < nz:
            if solid[i][k]:
                k0 = k
                while k < nz and solid[i][k]:
                    k += 1
                col.append((k0, k - 1))
            else:
                k += 1
        runs.append(tuple(col))
    boxes = []
    i = 0
    while i < nx:
        j = i
        while j + 1 < nx and runs[j + 1] == runs[i]:
            j += 1
        for (k0, k1) in runs[i]:
            x0, x1 = LO.x + i * res, LO.x + (j + 1) * res
            z0, z1 = k0 * res, (k1 + 1) * res
            boxes.append(((x0 + x1) / 2, (z0 + z1) / 2, x1 - x0, z1 - z0))
        i = j + 1
    return boxes, solid


def build_wall_brick():
    return build("brick")


def build_wall_plaster():
    return build("plaster")


def build(variant="concrete"):
    global ID, SEED
    V = VARIANTS[variant]
    ID, SEED = V["id"], V["seed"]
    rng = random.Random(SEED)
    pocks = pock_list(rng)
    atlas = V["atlas"](pocks)
    idx = atlas.index()
    mod = L.Module(ID, V["display"], "wall", V["matcat"], atlas, "env_wall_destruction_states.png", SEED)
    mod.paint()

    # ---- fracture --------------------------------------------------------------------------------------------------
    sites, kinds = make_sites(rng)
    L.log(f"{ID}: fracturing {len(sites)} sites")
    cells = L.voronoi_cells(LO, HI, sites)
    planes = [L.bm_planes(c) if c else None for c in cells]
    alive = [c is not None for c in cells]
    for i, c in enumerate(cells):
        if c:
            tag_cell(c, idx, kinds[i])

    # breach set: ring_in + hole cells, plus anything that still reaches into the clearance rectangle
    removed_breach = set(i for i, k in enumerate(kinds) if alive[i] and k in ("ring_in", "hole_front", "hole_back"))
    samples = []
    x = CLEAR[0] + 0.05
    while x < CLEAR[1]:
        z = CLEAR[2] + 0.05
        while z < CLEAR[3]:
            for y in (-0.45, -0.25, 0.0, 0.25, 0.45):
                samples.append(Vector((x, y, z)))
            z += 0.1
        x += 0.1
    for i, c in enumerate(cells):
        if not c or i in removed_breach:
            continue
        lo, hi = L.bm_bounds(c)
        if hi.x < CLEAR[0] or lo.x > CLEAR[1] or lo.z > CLEAR[3]:
            continue
        if any(L.point_in_planes(p, planes[i]) for p in samples if lo.x - 0.01 <= p.x <= hi.x + 0.01
               and lo.z - 0.01 <= p.z <= hi.z + 0.01):
            removed_breach.add(i)
            L.log(f"{ID}: cell {i} ({kinds[i]}) reaches into the clearance, removed with the breach")

    # fractured set: front-layer hole chunks around the impact (never touching the back face)
    removed_frac = []
    for i, c in enumerate(cells):
        if c and kinds[i] == "hole_front":
            cen = L.bm_centroid(c)
            lo, hi = L.bm_bounds(c)
            if (Vector((cen.x, cen.z)) - Vector((IMPACT.x, IMPACT.z))).length < 1.9 and hi.y < T / 2 - 0.05:
                removed_frac.append(i)
    if not (2 <= len(removed_frac) <= 4):
        raise RuntimeError(f"{ID}: expected 2-4 fractured chunks, got {len(removed_frac)}")

    def cell_geo(i):
        return cells[i].copy()

    # ---- State0 / State1 -------------------------------------------------------------------------------------------
    mod.add_part("State0_Intact", build_intact(idx), role="state")
    mod.add_part("State1_Damaged", build_damaged(idx, pocks, rng), role="state")

    # ---- State2_Fractured -------------------------------------------------------------------------------------------
    g2 = L.Geo(idx)
    for i, c in enumerate(cells):
        if not c or i in removed_frac:
            continue
        cen = L.bm_centroid(c)
        d = (Vector((cen.x, cen.z)) - Vector((IMPACT.x, IMPACT.z))).length
        fall = max(0.0, 1.0 - d / 3.2)
        b = cell_geo(i)
        deform_cell(b, gap=0.008 + 0.05 * fall, push=0.05 * fall if sites[i][1] < 0 else 0.0,
                    tilt_deg=2.5 * fall, rng=rng)
        g2.merge(b, keep_tags=True)
    for k in range(4):
        rubble_chunk(g2, rng, (IMPACT.x + rng.uniform(-1.2, 1.2), -T / 2 - rng.uniform(0.25, 0.9), 0),
                     (rng.uniform(0.15, 0.3), rng.uniform(0.12, 0.25), rng.uniform(0.08, 0.16)))
    mod.add_part("State2_Fractured", g2, role="state")

    # ---- State3_Breached --------------------------------------------------------------------------------------------
    keep = [i for i, c in enumerate(cells) if c and i not in removed_breach]
    g3 = L.Geo(idx)
    for i in keep:
        cen = L.bm_centroid(cells[i])
        near = min((Vector((cen.x, cen.z)) - Vector((p.x, p.z))).length for p, _ in sample_outline(0.5))
        edge = max(0.0, 1.0 - near / 1.6)
        b = cell_geo(i)
        deform_cell(b, gap=0.012 + 0.04 * edge, push=0.03 * edge if sites[i][1] < 0 else -0.02 * edge,
                    tilt_deg=3.5 * edge, rng=rng)
        g3.merge(b, keep_tags=True)
    keep_planes = [planes[i] for i in keep]

    def solid_at(p):
        return any(L.point_in_planes(p, pl, eps=1e-6) for pl in keep_planes)

    # exposed rebar: stubs where the mid-plane bar grid leaves the remaining concrete
    stubs = 0
    bars = [("v", x) for x in (-3.5, -2.5, -1.5, -0.5, 0.5, 1.5, 2.5, 3.5)] + \
           [("h", z) for z in (1.0, 2.3, 3.6, 4.9, 6.2, 7.5, 8.8, 10.1)]
    for kind, c in (bars if V["stubs"] else []):
        n = int((H if kind == "v" else W) / 0.1)
        prev = None
        for s in range(n + 1):
            t = s * 0.1
            p = Vector((c, 0.0, t)) if kind == "v" else Vector((LO.x + t, 0.0, c))
            if p.z < 0.4:
                prev = None
                continue
            cur = solid_at(p)
            if prev is not None and cur != prev and stubs < 24:
                # p is the first sample past the transition; the stub grows from the solid side into the hole
                d = Vector((0, 0, 1)) if kind == "v" else Vector((1, 0, 0))
                if cur:
                    d = -d
                root = p - d * 0.15 if not cur else p + d * 0.05
                root = p - d * 0.2 if not cur else p
                length = rng.uniform(0.35, 0.8)
                mid = root + d * length * 0.55
                bend = (d * 0.6 + Vector((0, -rng.uniform(0.5, 0.9), 0)) + Vector((0, 0, -rng.uniform(0.0, 0.5))))
                tip = mid + bend.normalized() * length * 0.45
                g3.cyl(root, mid, V["stub_r"], V["stub_sides"], "rebar")
                g3.cyl(mid, tip, V["stub_r"], V["stub_sides"], "rebar")
                stubs += 1
            prev = cur
    for k in range(9):
        side = -1 if k % 2 == 0 else 1
        if k < 6:
            cx = rng.choice((-2.9, -2.4, 2.4, 2.95)) + rng.uniform(-0.3, 0.3)
        else:
            cx = rng.uniform(-1.6, 1.6)
        rubble_chunk(g3, rng, (cx, side * rng.uniform(0.7, 1.4), 0),
                     (rng.uniform(0.18, 0.38), rng.uniform(0.15, 0.3), rng.uniform(0.08, 0.17)))
    mod.add_part("State3_Breached", g3, role="state")

    # ---- debris: the removed cells themselves --------------------------------------------------------------------
    frac_debris = []
    for n, i in enumerate(removed_frac, 1):
        b = cell_geo(i)
        deform_cell(b, gap=0.04)
        g = L.Geo(idx)
        g.merge(b, keep_tags=True)
        name = f"Debris_{n:02d}"
        mod.add_debris(name, g)
        frac_debris.append(name)
    others = sorted((i for i in removed_breach if i not in removed_frac),
                    key=lambda i: -(lambda lohi: (lohi[1] - lohi[0]).length)(L.bm_bounds(cells[i])))
    breach_debris = []
    for i in others[:12 - len(frac_debris)]:
        b = cell_geo(i)
        deform_cell(b, gap=0.04)
        g = L.Geo(idx)
        g.merge(b, keep_tags=True)
        name = f"Debris_{len(frac_debris) + len(breach_debris) + 1:02d}"
        mod.add_debris(name, g)
        breach_debris.append(name)

    # ---- collision ---------------------------------------------------------------------------------------------------
    full = [L.box((0, 0, H / 2), (W, T, H), material=V["col"])]
    rboxes, solid = raster_boxes(keep_planes)
    breach_boxes = [L.box((cx, 0, cz), (sx, T, sz), material=V["col"]) for cx, cz, sx, sz in rboxes]
    for cx, cz, sx, sz in rboxes:
        x0, x1, z0, z1 = cx - sx / 2, cx + sx / 2, cz - sz / 2, cz + sz / 2
        if x0 < CLEAR[1] - 1e-6 and x1 > CLEAR[0] + 1e-6 and z0 < CLEAR[3] - 1e-6 and z1 > CLEAR[2] + 1e-6:
            raise RuntimeError(f"{ID}: breach collision box intrudes into the clearance: {(x0, x1, z0, z1)}")
    # measured opening at shoulder height and on the centre line
    res = 0.25
    row = int(3.0 / res)
    col0 = int((0 - LO.x) / res)
    left = col0
    while left > 0 and not solid[left - 1][row]:
        left -= 1
    right = col0
    while right < len(solid) - 1 and not solid[right + 1][row]:
        right += 1
    top = 0
    while top < len(solid[col0]) and not solid[col0][top]:
        top += 1
    measured = dict(widthAt3=round((right - left + 1) * res, 2), heightAtCentre=round(top * res, 2))
    L.log(f"{ID}: breach opening {measured}, {len(breach_boxes)} collision boxes, {stubs} {V["stubs"] or "no"} stubs")

    b0, b1, b2 = V["bands"]
    mod.add_state("State0_Intact", "Intact", ["State0_Intact"], b0, full, effect="dust_small")
    mod.add_state("State1_Damaged", "Damaged", ["State1_Damaged"], b1, full, effect="dust_small")
    mod.add_state("State2_Fractured", "Fractured", ["State2_Fractured"], b2, full, debris=frac_debris,
                  effect="dust")
    mod.add_state("State3_Breached", "Breached", ["State3_Breached"], 0, breach_boxes, traversable=True,
                  opening=dict(min=[CLEAR[0], CLEAR[2]], max=[CLEAR[1], CLEAR[3]], axis="xz", measured=measured),
                  debris=breach_debris, effect="dust_large")
    mod.socket("Center", (0, 0, H / 2))
    mod.socket("Opening", (0, 0, 3.5))
    mod.extra.update(dict(
        size=[W, T, H],
        fracture=dict(method="seeded 3D Voronoi, bmesh.ops.bisect_plane on a convex slab", sites=len(sites),
                      cells=sum(alive), removedFractured=len(removed_frac), removedBreach=len(removed_breach)),
        pocks=[list(p) for p in pocks],
        impact=L.r4(IMPACT),
    ))
    if variant != "concrete":  # keep the concrete rig.json identical
        mod.extra["exposed"] = V["stubs"] or "none"
    return mod


def render(mod):
    st = L.Stage(mod)
    L.default_studio(st, 14, (8, 0, 5.5))
    st.floor(0.0)
    names = ["State0_Intact", "State1_Damaged", "State2_Fractured", "State3_Breached"]
    gapx = 9.5
    for k, n in enumerate(names):
        st.place(n, (k * gapx, 0, 0))
    cam = st.label_cam("Cam_Hero", (14.25 - 13, -27, 9.5), (14.25, 0, 5.0), lens=32)
    st.render(cam, "01_states_hero.png")
    for k, s in enumerate(mod.states):
        st.collision(s["collision"], (k * gapx, -0.02, 0))
    cam = st.label_cam("Cam_Front", (14.25, -40, 5.5), (14.25, 0, 5.5), ortho=40)
    st.render(cam, "02_states_front_collision.png")
    st.clear()
    st.place("State3_Breached")
    cam = st.label_cam("Cam_Side", (-30, 0, 5.5), (0, 0, 5.5), ortho=14)
    st.render(cam, "03_breached_side.png")
    cam = st.label_cam("Cam_Top", (0, 0, 40), (0, 0, 0), ortho=11)
    st.render(cam, "04_breached_top.png")
    st.clear()
    # debris exploded view in front of the breached wall
    st.place("State3_Breached")
    for k, d in enumerate(mod.debris):
        ob = mod.objects[d]
        off = Vector((0, -2.2 - 0.6 * (k % 3), 0)) + (ob.location - Vector((0, 0, 4))) * 0.25
        st.place(d, off)
    cam = st.label_cam("Cam_Debris", (-9, -16, 7), (0, -2, 4), lens=35)
    st.render(cam, "05_debris_exploded.png")
    st.dispose()
