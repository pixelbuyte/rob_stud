"""BLACKLINE creator-slash debris chunks (Blender 5.2, headless).

    blender.exe --background --factory-startup --python-exit-code 1 ^
        --python blackline/blender/destruction/slash_debris.py -- [--no-render] [--seed N]

Output, in blackline/assets/destruction/slash_debris/:
  slash_debris.blend        the 12 chunks laid out in two rows (editable source, saved by this script)
  slash_debris.glb          the 12 chunks, one mesh node each, +Y up (git-ignored, rebuilt here)
  slash_concrete_col.png    256 px base-colour atlas shared by the six concrete chunks
  slash_basalt_col.png      256 px base-colour atlas shared by the six basalt chunks
  manifest.json             per chunk: tris, size (Roblox axes), cut-face axis, family, offsets
  renders/chunks_sheet.png  6 x 2 contact sheet (Cycles CPU)
  renders/chunks_hero.png   fallen chunks, one cut face glowing hot (Cycles CPU, preview-only emission override)

Chunks:
  Chunk_Concrete_01..06  angular cast-concrete / cream-stone chunks: chamfered cast faces, dented fracture faces and one
                         dead-flat cut face whose outward normal is exactly Blender +Z (Roblox +Y)
  Chunk_Rock_01..06      faceted volcanic basalt: column fragments and lumps; Rock_02 and Rock_05 carry a +Z cut face
Rules: 1 Blender unit = 1 stud, Z up. Every chunk is a closed 2-manifold of triangles (<= 300), flat shaded, origin at its
volume centroid, uniformly scaled so the largest bounding-box dimension is exactly 1 stud. Roblox = (-x, z, y).
Each face carries an int attribute "role" (0 cast/natural surface, 1 fracture, 2 cut) that picks its atlas swatch; it
stays in the .blend and is not exported to the GLB. Deterministic: the same --seed rebuilds the same meshes.
"""
import json
import math
import struct
import sys
import traceback
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
ID = "slash_debris"
OUT = REPO / "blackline" / "assets" / "destruction" / ID
SEED = 4242
TRI_MAX = 300
SURF, FRAC, CUT = 0, 1, 2
TEX = 256

# name, family, shape, params
SPECS = [
    ("Chunk_Concrete_01", "concrete", "block", dict(dims=(1.0, 0.72, 0.50), fractures=3, cut=0.30, tint="grey")),
    ("Chunk_Concrete_02", "concrete", "block", dict(dims=(1.0, 0.60, 0.28), fractures=3, cut=0.25, tint="cream")),
    ("Chunk_Concrete_03", "concrete", "block", dict(dims=(0.82, 0.78, 0.70), fractures=4, cut=0.32, tint="grey")),
    ("Chunk_Concrete_04", "concrete", "block", dict(dims=(1.0, 0.62, 0.55), fractures=3, cut=0.40, tint="cream")),
    ("Chunk_Concrete_05", "concrete", "block", dict(dims=(1.0, 0.36, 0.34), fractures=2, cut=0.28, tint="grey")),
    ("Chunk_Concrete_06", "concrete", "block", dict(dims=(0.92, 0.85, 0.42), fractures=4, cut=0.30, tint="cream")),
    ("Chunk_Rock_01", "basalt", "column", dict(sides=6, radius=0.42, height=1.15, cut=None, tint="dark")),
    ("Chunk_Rock_02", "basalt", "column", dict(sides=5, radius=0.40, height=1.00, cut=0.30, tint="dark")),
    ("Chunk_Rock_03", "basalt", "lump", dict(radii=(1.0, 0.82, 0.66), points=26, fractures=1, cut=None,
                                              tint="dark")),
    ("Chunk_Rock_04", "basalt", "lump", dict(radii=(1.0, 0.86, 0.36), points=24, fractures=2, cut=None,
                                              tint="weathered")),
    ("Chunk_Rock_05", "basalt", "lump", dict(radii=(0.95, 0.85, 0.78), points=26, fractures=1, cut=0.32,
                                              tint="dark")),
    ("Chunk_Rock_06", "basalt", "lump", dict(radii=(1.0, 0.48, 0.44), points=20, fractures=2, cut=None,
                                              tint="weathered")),
]

# atlas swatches (2 x 2, 128 px each): index -> (u0, v0) in UV space (v up)
SWATCH_UV = {0: (0.0, 0.0), 1: (0.5, 0.0), 2: (0.0, 0.5), 3: (0.5, 0.5)}
SWATCH_OF = {
    # (family, tint, role) -> swatch
    ("concrete", "grey", SURF): 0, ("concrete", "cream", SURF): 3,
    ("concrete", "grey", FRAC): 1, ("concrete", "cream", FRAC): 1,
    ("concrete", "grey", CUT): 2, ("concrete", "cream", CUT): 2,
    ("basalt", "dark", SURF): 0, ("basalt", "weathered", SURF): 3,
    ("basalt", "dark", FRAC): 1, ("basalt", "weathered", FRAC): 1,
    ("basalt", "dark", CUT): 2, ("basalt", "weathered", CUT): 2,
}


def log(msg):
    print(f"[slash_debris] {msg}", flush=True)


def r4(v):
    return [round(float(x), 4) for x in v]


def to_roblox(v):
    """Blender (x, y, z) -> Roblox (-x, z, y)."""
    return [-v[0], v[2], v[1]]


def size_roblox(d):
    return [d[0], d[2], d[1]]


def srgb_to_lin(c):
    return [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c]


# ======================================================================================================================
# Geometry
# ======================================================================================================================
def rand_unit(rng):
    v = rng.normal(size=3)
    return Vector(v / np.linalg.norm(v))


def rand_rotation(rng):
    q = rng.normal(size=4)
    q /= np.linalg.norm(q)
    from mathutils import Quaternion
    return Quaternion((q[0], q[1], q[2], q[3])).to_matrix().to_4x4()


def extent_along(bm, n):
    d = [v.co.dot(n) for v in bm.verts]
    return min(d), max(d)


def slice_off(bm, normal, frac, role_layer, role):
    """Remove the part of the body beyond the plane that cuts `frac` of its extent along `normal`; cap the hole."""
    n = normal.normalized()
    lo, hi = extent_along(bm, n)
    off = hi - frac * (hi - lo)
    bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-6, plane_co=n * off,
                           plane_no=n, clear_outer=True)
    boundary = [e for e in bm.edges if e.is_boundary]
    if not boundary:
        return []
    res = bmesh.ops.holes_fill(bm, edges=boundary, sides=0)
    for f in res["faces"]:
        f[role_layer] = role
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return res["faces"]


def base_block(bm, rng, dims):
    bmesh.ops.create_cube(bm, size=1.0)
    S = Matrix.Diagonal((dims[0], dims[1], dims[2], 1.0))
    Sh = Matrix.Identity(4)
    Sh[0][2] = rng.uniform(-0.08, 0.08)
    Sh[1][2] = rng.uniform(-0.08, 0.08)
    Sh[0][1] = rng.uniform(-0.06, 0.06)
    bmesh.ops.transform(bm, matrix=rand_rotation(rng) @ Sh @ S, verts=bm.verts[:])


def base_column(bm, rng, sides, radius, height):
    ring = []
    a0 = rng.uniform(0, 2 * math.pi)
    for k in range(sides):
        a = a0 + 2 * math.pi * k / sides + rng.uniform(-0.12, 0.12)
        r = radius * rng.uniform(0.9, 1.08)
        ring.append((r * math.cos(a), r * math.sin(a)))
    bot = [bm.verts.new((x, y, -height / 2)) for x, y in ring]
    top = [bm.verts.new((x * 0.97, y * 0.97, height / 2)) for x, y in ring]
    for k in range(sides):
        k2 = (k + 1) % sides
        bm.faces.new((bot[k], bot[k2], top[k2], top[k]))
    bm.faces.new(list(reversed(bot)))
    bm.faces.new(top)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])


def base_lump(bm, rng, radii, n):
    golden = math.pi * (3 - math.sqrt(5))
    pts = []
    for i in range(n):
        z = 1 - 2 * (i + 0.5) / n
        r = math.sqrt(max(0.0, 1 - z * z))
        a = i * golden + rng.uniform(-0.25, 0.25)
        d = Vector((r * math.cos(a), r * math.sin(a), z + rng.uniform(-0.08, 0.08))).normalized()
        s = rng.uniform(0.84, 1.06)
        pts.append(Vector((d.x * radii[0] * s, d.y * radii[1] * s, d.z * radii[2] * s)) * 0.5)
    for p in pts:
        bm.verts.new(p)
    res = bmesh.ops.convex_hull(bm, input=bm.verts[:], use_existing_faces=False)
    dead = [v for v in res["geom_interior"] + res["geom_unused"] if isinstance(v, bmesh.types.BMVert)]
    if dead:
        bmesh.ops.delete(bm, geom=dead, context="VERTS")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bmesh.ops.transform(bm, matrix=rand_rotation(rng), verts=bm.verts[:])


def spread_dirs(rng, k, avoid_up=False):
    dirs = []
    tries = 0
    while len(dirs) < k and tries < 500:
        tries += 1
        d = rand_unit(rng)
        if avoid_up and d.z > 0.7:
            continue
        if all(d.dot(o) < 0.35 for o in dirs):
            dirs.append(d)
    return dirs


def bevel_cast_edges(bm, role_layer, offset):
    edges = []
    for e in bm.edges:
        if len(e.link_faces) != 2:
            continue
        f0, f1 = e.link_faces
        if f0[role_layer] == SURF and f1[role_layer] == SURF and f0.normal.angle(f1.normal, 0.0) > math.radians(30):
            edges.append(e)
    if not edges:
        return 0
    res = bmesh.ops.bevel(bm, geom=edges, offset=offset, offset_type="OFFSET", profile_type="SUPERELLIPSE",
                          segments=1, profile=0.5, affect="EDGES", clamp_overlap=True)
    for f in res["faces"]:
        f[role_layer] = SURF
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return len(edges)


def dent(bm, faces, rng, depth, outward=0.2, min_area=0.004, levels=1):
    """Facet faces without radial 'star' fans: beauty-triangulate them, then poke each sizeable triangle at a random
    interior point (not its centroid) and push that point in (sometimes slightly out). Boundary vertices never move, so
    neighbouring faces (the flat cut face, the cast faces) stay exactly planar. Roles are copied onto new triangles."""
    faces = [f for f in faces if f.is_valid]
    if not faces:
        return
    tris = bmesh.ops.triangulate(bm, faces=faces, quad_method="BEAUTY", ngon_method="BEAUTY")["faces"]
    bm.normal_update()
    for tf in sorted(tris, key=lambda f: -f.calc_area()):
        if not tf.is_valid:
            continue
        area = tf.calc_area()
        if area < min_area:
            continue
        n = tf.normal.copy()
        a, b, c = (v.co.copy() for v in tf.verts)
        w = rng.dirichlet((3.0, 3.0, 3.0))
        pt = a * w[0] + b * w[1] + c * w[2]
        lo, hi = extent_along(bm, n)
        d = min(math.sqrt(area) * depth * rng.uniform(0.6, 1.3), 0.15 * (hi - lo))
        if rng.random() < outward:
            d = -0.35 * d
        res = bmesh.ops.poke(bm, faces=[tf])
        res["verts"][0].co = pt - n * d
        if levels > 1:
            # second, shallower facet inside the largest child triangle
            for ch in res["faces"]:
                ch.normal_update()
            big = max(res["faces"], key=lambda f: f.calc_area())
            if big.calc_area() > 3 * min_area:
                dent(bm, [big], rng, depth * 0.55, outward, min_area, levels - 1)
    bm.normal_update()


def fracture(bm, d, frac, rng, role_layer, facets=(1, 2), tilt=(0.30, 0.55), sub=(0.03, 0.09)):
    """A break: one main plane plus a couple of shallow secondary planes tilted off it, so the broken side is made of
    several angular facets instead of one flat cap."""
    slice_off(bm, d, frac, role_layer, FRAC)
    for _ in range(int(rng.integers(facets[0], facets[1] + 1))):
        t = rand_unit(rng)
        t = (t - d * t.dot(d)).normalized()
        d2 = (d + t * math.tan(rng.uniform(*tilt))).normalized()
        slice_off(bm, d2, rng.uniform(*sub), role_layer, FRAC)


def validate(bm):
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    bm.verts.index_update()
    bm.normal_update()
    errs = []
    if any(not e.is_manifold for e in bm.edges):
        errs.append("non-manifold edge")
    if any(not e.is_contiguous for e in bm.edges):
        errs.append("inconsistent winding")
    if any(not v.is_manifold for v in bm.verts):
        errs.append("non-manifold vertex")
    if any(len(f.verts) != 3 for f in bm.faces):
        errs.append("non-triangle face")
    if any(f.calc_area() < 1e-5 for f in bm.faces):
        errs.append("degenerate face")
    if any(e.calc_length() < 2e-3 for e in bm.edges):
        errs.append("tiny edge")
    if bm.calc_volume(signed=True) <= 0:
        errs.append("inverted / zero volume")
    tree = BVHTree.FromBMesh(bm)
    bad = 0
    for a, b in tree.overlap(tree):
        if a == b:
            continue
        va = {v.index for v in bm.faces[a].verts}
        vb = {v.index for v in bm.faces[b].verts}
        if not va & vb:
            bad += 1
    if bad:
        errs.append(f"{bad} self-intersecting face pairs")
    return errs


def build_chunk(name, family, shape, p, rng):
    bm = bmesh.new()
    role = bm.faces.layers.int.new("role")
    if shape == "block":
        base_block(bm, rng, p["dims"])
        for f in bm.faces:
            f[role] = SURF
        for d in spread_dirs(rng, p["fractures"]):
            fracture(bm, d, rng.uniform(0.14, 0.30), rng, role)
    elif shape == "column":
        base_column(bm, rng, p["sides"], p["radius"], p["height"])
        for f in bm.faces:
            f[role] = SURF
        for sgn in (1.0, -1.0):
            tilt = Euler((rng.uniform(-0.55, 0.55), rng.uniform(-0.55, 0.55), 0.0)).to_matrix()
            fracture(bm, tilt @ Vector((0, 0, sgn)), rng.uniform(0.06, 0.18), rng, role, facets=(1, 2))
        lie = Euler((rng.uniform(1.0, 1.45), 0.0, rng.uniform(0, 2 * math.pi))).to_matrix().to_4x4()
        bmesh.ops.transform(bm, matrix=lie, verts=bm.verts[:])
    else:
        base_lump(bm, rng, p["radii"], p["points"])
        for f in bm.faces:
            f[role] = SURF
        for d in spread_dirs(rng, p["fractures"], avoid_up=p.get("cut") is not None):
            fracture(bm, d, rng.uniform(0.12, 0.24), rng, role, facets=(1, 1))

    cut_z = None
    if p.get("cut") is not None:
        caps = slice_off(bm, Vector((0, 0, 1)), p["cut"], role, CUT)
        if len(caps) != 1:
            raise ValueError("cut produced %d caps" % len(caps))
        cut_z = caps[0].calc_center_median().z

    bm.normal_update()
    if family == "concrete":
        bevel_cast_edges(bm, role, 0.022)
        bm.normal_update()
    frac_faces = [f for f in bm.faces if f[role] == FRAC]
    if family == "concrete":
        dent(bm, frac_faces, rng, 0.20, levels=2)
    else:
        dent(bm, frac_faces, rng, 0.16, levels=2)
        # facet the natural rock surface a little: bulge / dent some of the larger hull faces
        surf = sorted([f for f in bm.faces if f[role] == SURF], key=lambda f: -f.calc_area())
        dent(bm, [f for i, f in enumerate(surf[:16]) if i % 2 == 0], rng, 0.10, outward=0.5, min_area=0.01)

    bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="BEAUTY", ngon_method="BEAUTY")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    if cut_z is not None:
        cut_verts = {v for f in bm.faces if f[role] == CUT for v in f.verts}
        dev = max(abs(v.co.z - cut_z) for v in cut_verts)
        if dev > 1e-4:
            raise ValueError(f"cut face not planar ({dev})")
        for v in bm.verts:
            if v in cut_verts:
                v.co.z = cut_z
            elif v.co.z > cut_z - 0.004:
                v.co.z = cut_z - 0.004
    bm.normal_update()
    return bm, role, cut_z


def normalize(bm):
    """Uniform scale so the largest bbox dimension is 1, then move the volume centroid to the origin."""
    co = np.array([v.co[:] for v in bm.verts], np.float64)
    dims = co.max(0) - co.min(0)
    s = 1.0 / dims.max()
    for v in bm.verts:
        v.co *= s
    tot_v = 0.0
    acc = np.zeros(3)
    for f in bm.faces:
        a, b, c = (np.array(v.co[:], np.float64) for v in f.verts)
        vol = np.dot(a, np.cross(b, c)) / 6.0
        tot_v += vol
        acc += vol * (a + b + c) / 4.0
    cen = acc / tot_v
    for v in bm.verts:
        v.co -= Vector(cen)
    return tot_v, s


def uv_unwrap(bm, role_layer, family, tint):
    uv = bm.loops.layers.uv.new("UVMap")
    pad = 3.0 / TEX
    span = 0.5 - 2 * pad
    for f in bm.faces:
        n = f.normal
        ax = max(range(3), key=lambda i: abs(n[i]))
        a, b = [(1, 2), (0, 2), (0, 1)][ax]
        u0, v0 = SWATCH_UV[SWATCH_OF[(family, tint, f[role_layer])]]
        for lp in f.loops:
            co = lp.vert.co
            uu = min(max((co[a] + 0.8) / 1.6, 0.0), 1.0)
            vv = min(max((co[b] + 0.8) / 1.6, 0.0), 1.0)
            lp[uv].uv = (u0 + pad + uu * span, v0 + pad + vv * span)


def canonical(bm, role_layer):
    """Rebuild the bmesh with vertices sorted by position and triangles sorted by vertex index (each starting at its
    lowest index, winding kept). bmesh hull/fill internals hash by pointer, so element order can change between runs;
    this makes the exported GLB byte-identical for the same seed."""
    uv = bm.loops.layers.uv.active
    verts = sorted(bm.verts, key=lambda v: (round(v.co.x, 6), round(v.co.y, 6), round(v.co.z, 6)))
    idx = {v: i for i, v in enumerate(verts)}
    nb = bmesh.new()
    nrole = nb.faces.layers.int.new("role")
    nuv = nb.loops.layers.uv.new("UVMap")
    nv = [nb.verts.new(v.co) for v in verts]
    recs = []
    for f in bm.faces:
        ls = list(f.loops)
        k = min(range(len(ls)), key=lambda i: idx[ls[i].vert])
        ls = ls[k:] + ls[:k]
        recs.append((tuple(idx[lp.vert] for lp in ls), [tuple(lp[uv].uv) for lp in ls], f[role_layer]))
    recs.sort(key=lambda r: r[0])
    for vi, uvs, r in recs:
        nf = nb.faces.new([nv[i] for i in vi])
        nf[nrole] = r
        for lp, u in zip(nf.loops, uvs):
            lp[nuv].uv = u
    nb.normal_update()
    return nb, nrole


# ======================================================================================================================
# Textures (numpy, UV-space arrays: row 0 = v 0 = bottom, which is Blender's pixel order)
# ======================================================================================================================
def value_noise(rng, n, cells):
    g = rng.random((cells + 1, cells + 1))
    xs = (np.arange(n) + 0.5) / n * cells
    i0 = np.minimum(xs.astype(int), cells - 1)
    f = xs - i0
    f = f * f * (3 - 2 * f)
    a = g[i0][:, i0]
    b = g[i0][:, i0 + 1]
    c = g[i0 + 1][:, i0]
    d = g[i0 + 1][:, i0 + 1]
    fy, fx = f[:, None], f[None, :]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def fbm(rng, n, base, octaves):
    out = np.zeros((n, n))
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        out += amp * value_noise(rng, n, base * 2 ** o)
        tot += amp
        amp *= 0.5
    return out / tot


def specks(img, rng, count, rmin, rmax, colours, opacity=1.0):
    n = img.shape[0]
    yy, xx = np.mgrid[0:n, 0:n] + 0.5
    for _ in range(count):
        cx, cy = rng.uniform(0, n), rng.uniform(0, n)
        r = rng.uniform(rmin, rmax)
        col = np.array(colours[rng.integers(len(colours))], np.float64)
        x0, x1 = max(0, int(cx - r - 2)), min(n, int(cx + r + 3))
        y0, y1 = max(0, int(cy - r - 2)), min(n, int(cy + r + 3))
        d = np.hypot(xx[y0:y1, x0:x1] - cx, yy[y0:y1, x0:x1] - cy)
        a = np.clip(r + 0.5 - d, 0, 1)[..., None] * opacity
        img[y0:y1, x0:x1] = img[y0:y1, x0:x1] * (1 - a) + col * a


def swatch(rng, base, contrast, n=128, base_freq=5):
    nz = fbm(rng, n, base_freq, 4)
    nz2 = fbm(rng, n, 20, 2)
    img = np.array(base, np.float64)[None, None, :] * (1 + contrast * (nz - 0.5) + 0.35 * contrast * (nz2 - 0.5))[
        ..., None]
    return img


def concrete_atlas(rng):
    S = TEX // 2
    out = np.zeros((TEX, TEX, 3))
    # 0 grey cast surface
    a = swatch(rng, (0.50, 0.50, 0.49), 0.20)
    specks(a, rng, 150, 0.4, 1.0, [(0.38, 0.38, 0.37), (0.44, 0.44, 0.43)], 0.5)
    # 3 cream stone surface
    d = swatch(rng, (0.80, 0.73, 0.60), 0.16)
    specks(d, rng, 120, 0.4, 1.0, [(0.66, 0.60, 0.49), (0.86, 0.81, 0.70)], 0.45)
    # 1 fracture: rougher, fine aggregate exposed
    b = swatch(rng, (0.56, 0.54, 0.51), 0.30, base_freq=7)
    specks(b, rng, 220, 0.5, 1.4, [(0.68, 0.65, 0.60), (0.42, 0.40, 0.38), (0.60, 0.55, 0.47)], 0.6)
    # 2 cut: smooth sawn section, small aggregate stones in close tones
    c = swatch(rng, (0.67, 0.65, 0.61), 0.06)
    specks(c, rng, 130, 0.8, 2.0, [(0.58, 0.56, 0.53), (0.74, 0.71, 0.65), (0.54, 0.52, 0.49), (0.66, 0.61, 0.54)],
           0.65)
    specks(c, rng, 160, 0.4, 0.8, [(0.52, 0.51, 0.49)], 0.4)
    for k, img in ((0, a), (1, b), (2, c), (3, d)):
        u0, v0 = SWATCH_UV[k]
        out[int(v0 * TEX):int(v0 * TEX) + S, int(u0 * TEX):int(u0 * TEX) + S] = img
    return np.clip(out, 0, 1)


def basalt_atlas(rng):
    S = TEX // 2
    out = np.zeros((TEX, TEX, 3))
    warm = [(0.62, 0.34, 0.16), (0.70, 0.42, 0.20)]
    a = swatch(rng, (0.21, 0.21, 0.22), 0.30)
    specks(a, rng, 110, 0.4, 1.2, [(0.12, 0.12, 0.13)], 0.65)         # vesicles
    specks(a, rng, 45, 0.4, 0.9, warm, 0.45)                         # faint warm specks
    d = swatch(rng, (0.27, 0.22, 0.20), 0.30)
    specks(d, rng, 110, 0.4, 1.2, [(0.15, 0.13, 0.12)], 0.65)
    specks(d, rng, 50, 0.4, 0.9, warm, 0.5)
    b = swatch(rng, (0.28, 0.27, 0.27), 0.26, base_freq=8)
    specks(b, rng, 170, 0.4, 1.0, [(0.46, 0.45, 0.44), (0.16, 0.16, 0.17)], 0.8)
    specks(b, rng, 40, 0.4, 0.9, warm, 0.5)
    c = swatch(rng, (0.17, 0.17, 0.18), 0.10)
    specks(c, rng, 200, 0.35, 0.8, [(0.36, 0.36, 0.37)], 0.55)
    specks(c, rng, 55, 0.4, 1.0, warm, 0.6)
    for k, img in ((0, a), (1, b), (2, c), (3, d)):
        u0, v0 = SWATCH_UV[k]
        out[int(v0 * TEX):int(v0 * TEX) + S, int(u0 * TEX):int(u0 * TEX) + S] = img
    return np.clip(out, 0, 1)


def save_atlas(rgb, path):
    h, w = rgb.shape[:2]
    im = bpy.data.images.new(path.stem, w, h, alpha=False)
    px = np.concatenate([rgb, np.ones((h, w, 1))], -1).astype(np.float32)
    im.pixels.foreach_set(np.ascontiguousarray(px).ravel())
    im.filepath_raw = str(path)
    im.file_format = "PNG"
    im.save()
    bpy.data.images.remove(im)
    img = bpy.data.images.load(str(path), check_existing=False)
    img.name = path.stem
    return img


def make_material(name, image, rough):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    pb = nt.nodes["Principled BSDF"]
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = image
    tex.interpolation = "Linear"
    tex.location = (-400, 200)
    nt.links.new(tex.outputs["Color"], pb.inputs["Base Color"])
    pb.inputs["Roughness"].default_value = rough
    pb.inputs["Metallic"].default_value = 0.0
    return m


# ======================================================================================================================
# Export + verify
# ======================================================================================================================
def glb_json(path):
    b = path.read_bytes()
    magic, _ver, _len = struct.unpack_from("<III", b, 0)
    if magic != 0x46546C67:
        raise RuntimeError("not a GLB")
    clen, ctype = struct.unpack_from("<II", b, 12)
    return json.loads(b[20:20 + clen].decode("utf-8"))


def export_glb(objs, glb):
    for o in bpy.context.scene.objects:
        o.select_set(False)
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    res = bpy.ops.export_scene.gltf(filepath=str(glb), export_format="GLB", use_selection=True, export_yup=True,
                                    export_apply=True, export_materials="EXPORT", export_cameras=False,
                                    export_lights=False, export_extras=False, export_animations=False,
                                    export_image_format="AUTO")
    if "FINISHED" not in res:
        raise RuntimeError("glTF export failed")
    for o in objs:
        o.select_set(False)


def verify_glb(glb, objs, manifest):
    errors = []
    exp = {c["name"]: c for c in manifest["chunks"]}
    # 1) raw GLB: 12 mesh nodes, Y-up positions
    js = glb_json(glb)
    mesh_nodes = [n for n in js["nodes"] if "mesh" in n]
    if len(mesh_nodes) != len(exp) or len(js["meshes"]) != len(exp):
        errors.append(f"GLB has {len(mesh_nodes)} mesh nodes / {len(js['meshes'])} meshes, want {len(exp)}")
    if sorted(n["name"] for n in mesh_nodes) != sorted(exp):
        errors.append(f"GLB node names {sorted(n['name'] for n in mesh_nodes)}")
    yup_checked = 0
    for nd in mesh_nodes:
        c = exp.get(nd["name"])
        if not c:
            continue
        prim = js["meshes"][nd["mesh"]]["primitives"][0]
        acc = js["accessors"][prim["attributes"]["POSITION"]]
        # glTF (x, y, z) = Blender (x, z, -y): glTF height (y) must equal Blender z extent
        gh = acc["max"][1] - acc["min"][1]
        if abs(gh - c["_blender_dims"][2]) > 1e-4:
            errors.append(f"{nd['name']}: glTF Y extent {gh} != Blender Z extent {c['_blender_dims'][2]}")
        yup_checked += 1
    n_images = len(js.get("images", []))
    if n_images != 2:
        errors.append(f"GLB embeds {n_images} images (want 2)")

    # 2) re-import into a scratch scene
    for o in objs:
        o.name = "__src_" + o.name
    before = set(bpy.data.objects)
    tmp = bpy.data.scenes.new("Verify")
    win = bpy.context.window
    main_scene = bpy.context.scene
    if win:
        win.scene = tmp
        bpy.ops.import_scene.gltf(filepath=str(glb))
    else:
        with bpy.context.temp_override(scene=tmp, view_layer=tmp.view_layers[0]):
            bpy.ops.import_scene.gltf(filepath=str(glb))
    imported = [o for o in set(bpy.data.objects) - before if o.type == "MESH"]
    got = {o.name: o for o in imported}
    if set(got) != set(exp):
        errors.append(f"re-import names {sorted(got)}")
    checked = {}
    for name, o in got.items():
        c = exp.get(name)
        if not c:
            continue
        me = o.data
        me.calc_loop_triangles()
        tris = len(me.loop_triangles)
        if tris != c["tris"]:
            errors.append(f"{name}: {tris} tris != {c['tris']}")
        co = np.array([v.co[:] for v in me.vertices])
        dims = co.max(0) - co.min(0)
        if np.abs(dims - np.array(c["_blender_dims"])).max() > 1e-4:
            errors.append(f"{name}: dims {dims} != {c['_blender_dims']}")
        if abs(dims.max() - 1.0) > 1e-4:
            errors.append(f"{name}: largest dim {dims.max()}")
        if o.rotation_mode == "QUATERNION":
            rot_ok = o.rotation_quaternion.angle < 1e-4
        else:
            rot_ok = Vector(o.rotation_euler).length < 1e-4
        if not rot_ok or (Vector(o.scale) - Vector((1, 1, 1))).length > 1e-5:
            errors.append(f"{name}: imported with rotation/scale")
        # centroid of the re-imported mesh must still sit at the object origin
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-5)
        bm.verts.ensure_lookup_table()
        if any(not e.is_manifold for e in bm.edges) or len(bm.faces) != c["tris"]:
            errors.append(f"{name}: not a closed manifold after welding ({len(bm.faces)} faces)")
        vol, cen = 0.0, np.zeros(3)
        for f in bm.faces:
            a, b, cc = (np.array(v.co[:]) for v in f.verts)
            dv = np.dot(a, np.cross(b, cc)) / 6.0
            vol += dv
            cen += dv * (a + b + cc) / 4.0
        cen /= vol
        if np.abs(cen).max() > 1e-3:
            errors.append(f"{name}: centroid {cen} not at origin")
        bm.free()
        if c["cutFaceAxis"]:
            zmax = co[:, 2].max()
            top_area = 0.0
            for poly in me.polygons:
                if poly.normal.z > 0.99999 and all(abs(me.vertices[i].co.z - zmax) < 1e-5 for i in poly.vertices):
                    top_area += poly.area
            if abs(top_area - c["cutFace"]["area"]) > 1e-3:
                errors.append(f"{name}: cut face area {top_area} != {c['cutFace']['area']}")
        mats = [m for m in me.materials if m]
        imgs = [nd.image for m in mats for nd in m.node_tree.nodes if nd.type == "TEX_IMAGE" and nd.image]
        if len(mats) != 1 or not imgs or tuple(imgs[0].size) != (TEX, TEX):
            errors.append(f"{name}: material/texture lost ({[m.name for m in mats]}, {len(imgs)} images)")
        checked[name] = tris
    # clean up
    for o in list(set(bpy.data.objects) - before):
        bpy.data.objects.remove(o, do_unlink=True)
    if win:
        win.scene = main_scene
    bpy.data.scenes.remove(tmp)
    for o in objs:
        o.name = o.name[len("__src_"):]
        o.data.name = o.name
    if errors:
        raise RuntimeError("GLB verify failed:\n  " + "\n  ".join(errors))
    log(f"verified {glb.name}: {len(checked)} mesh nodes, names/tris/dims/rotation/centroid/manifold/cut faces/"
        f"textures OK; Y-up checked on {yup_checked} accessors; {n_images} embedded images")
    return checked


# ======================================================================================================================
# Renders (Cycles CPU)
# ======================================================================================================================
def hexc(h):
    h = h.lstrip("#")
    return [int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)]


def render_scene(name, res, samples):
    sc = bpy.data.scenes.new(name)
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = samples
    sc.cycles.use_adaptive_sampling = True
    sc.cycles.use_denoising = True
    try:
        sc.cycles.denoiser = "OPENIMAGEDENOISE"
    except Exception:
        pass
    sc.cycles.max_bounces = 6
    sc.render.threads_mode = "FIXED"
    sc.render.threads = 4
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.resolution_percentage = 100
    sc.view_settings.view_transform = "AgX"
    try:
        sc.view_settings.look = "AgX - Medium High Contrast"
    except Exception:
        pass
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGB"
    w = bpy.data.worlds.new(name + "_World")
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (*srgb_to_lin(hexc("#2A2C31")), 1)
    bg.inputs["Strength"].default_value = 0.5
    sc.world = w
    return sc


def add_floor(sc, colour="#26272A"):
    me = bpy.data.meshes.new(sc.name + "_Floor")
    s = 60
    me.from_pydata([(-s, -s, 0), (s, -s, 0), (s, s, 0), (-s, s, 0)], [], [(0, 1, 2, 3)])
    m = bpy.data.materials.new(sc.name + "_FloorMat")
    m.use_nodes = True
    pb = m.node_tree.nodes["Principled BSDF"]
    pb.inputs["Base Color"].default_value = (*srgb_to_lin(hexc(colour)), 1)
    pb.inputs["Roughness"].default_value = 0.8
    me.materials.append(m)
    ob = bpy.data.objects.new(sc.name + "_Floor", me)
    sc.collection.objects.link(ob)


def add_light(sc, name, loc, energy, size, colour="#FFFFFF", target=(0, 0, 0)):
    ld = bpy.data.lights.new(name, "AREA")
    ld.energy = energy
    ld.size = size
    ld.color = srgb_to_lin(hexc(colour))
    ob = bpy.data.objects.new(name, ld)
    ob.location = Vector(loc)
    ob.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    sc.collection.objects.link(ob)


def add_camera(sc, loc, target, lens=50.0, ortho=None):
    cd = bpy.data.cameras.new(sc.name + "_Cam")
    if ortho:
        cd.type = "ORTHO"
        cd.ortho_scale = ortho
    else:
        cd.lens = lens
    ob = bpy.data.objects.new(sc.name + "_Cam", cd)
    ob.location = Vector(loc)
    ob.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    sc.collection.objects.link(ob)
    sc.camera = ob


def rest_rotation(ob, rng=None, cut_visible=False, yaw=0.0):
    """Rotation that sets the chunk down on a large face of its convex hull (no balancing on a vertex). With
    cut_visible, the cut face (+Z in mesh space) must not end up facing the floor and is turned toward the camera
    (-Y). rng picks among the four largest faces for variety; otherwise the largest is used."""
    bm = bmesh.new()
    for v in ob.data.vertices:
        bm.verts.new(v.co)
    bmesh.ops.convex_hull(bm, input=bm.verts[:], use_existing_faces=False)
    bm.normal_update()
    groups = []
    for f in bm.faces:
        for g in groups:
            if g[0].dot(f.normal) > 0.999:
                g[1] += f.calc_area()
                break
        else:
            groups.append([f.normal.copy(), f.calc_area()])
    bm.free()
    up = Vector((0, 0, 1))
    cands = sorted(groups, key=lambda g: -g[1])
    if cut_visible:
        cands = [g for g in cands if g[0].dot(up) < 0.2]   # never rest on the cut face; keep it in view
    pick = cands[int(rng.integers(min(4, len(cands))))] if rng is not None else cands[0]
    R = pick[0].rotation_difference(Vector((0, 0, -1))).to_matrix()
    c = R @ up
    phi = math.atan2(c.y, c.x) if Vector((c.x, c.y)).length > 1e-3 else 0.0
    turn = (-math.pi / 2 - phi) if cut_visible else 0.0
    return (Matrix.Rotation(turn + yaw, 3, "Z") @ R).to_euler()


def place_copy(sc, src, loc_xy, rot, data=None):
    ob = src.copy()
    if data is not None:
        ob.data = data
    ob.name = sc.name + "_" + src.name
    R = rot.to_matrix()
    zmin = min((R @ v.co).z for v in ob.data.vertices)
    ob.rotation_euler = rot
    ob.location = Vector((loc_xy[0], loc_xy[1], -zmin))
    sc.collection.objects.link(ob)
    return ob


def hot_cut_material(base_mat, centre, radius):
    """Preview-only: base material with an emissive cut face, white-hot at the centre cooling to the material."""
    m = base_mat.copy()
    m.name = "PREVIEW_HotCut"
    nt = m.node_tree
    pb = nt.nodes["Principled BSDF"]
    out = nt.nodes["Material Output"]
    tc = nt.nodes.new("ShaderNodeTexCoord")
    dist = nt.nodes.new("ShaderNodeVectorMath")
    dist.operation = "DISTANCE"
    dist.inputs[1].default_value = centre
    nt.links.new(tc.outputs["Object"], dist.inputs[0])
    div = nt.nodes.new("ShaderNodeMath")
    div.operation = "DIVIDE"
    div.inputs[1].default_value = radius
    div.use_clamp = True
    nt.links.new(dist.outputs["Value"], div.inputs[0])
    cr = nt.nodes.new("ShaderNodeValToRGB")
    els = cr.color_ramp.elements
    els[0].position, els[0].color = 0.0, (*srgb_to_lin([1.0, 0.97, 0.90]), 1)
    els[1].position, els[1].color = 1.0, (*srgb_to_lin([0.55, 0.12, 0.03]), 1)
    e = els.new(0.25)
    e.color = (*srgb_to_lin([255 / 255, 190 / 255, 120 / 255]), 1)
    e = els.new(0.55)
    e.color = (*srgb_to_lin([1.0, 0.48, 0.10]), 1)
    e = els.new(0.82)
    e.color = (*srgb_to_lin([0.80, 0.20, 0.04]), 1)
    nt.links.new(div.outputs["Value"], cr.inputs["Fac"])
    strength = nt.nodes.new("ShaderNodeMapRange")
    strength.inputs["From Min"].default_value = 0.0
    strength.inputs["From Max"].default_value = 1.0
    strength.inputs["To Min"].default_value = 6.0
    strength.inputs["To Max"].default_value = 0.6
    nt.links.new(div.outputs["Value"], strength.inputs["Value"])
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(cr.outputs["Color"], em.inputs["Color"])
    nt.links.new(strength.outputs["Result"], em.inputs["Strength"])
    fac = nt.nodes.new("ShaderNodeMapRange")
    fac.interpolation_type = "SMOOTHSTEP"
    fac.inputs["From Min"].default_value = 0.72
    fac.inputs["From Max"].default_value = 1.0
    nt.links.new(div.outputs["Value"], fac.inputs["Value"])
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(fac.outputs["Result"], mix.inputs["Fac"])
    nt.links.new(em.outputs["Emission"], mix.inputs[1])
    nt.links.new(pb.outputs["BSDF"], mix.inputs[2])
    nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    return m


def render(sc, path):
    sc.render.filepath = str(path)
    bpy.ops.render.render(write_still=True, scene=sc.name)
    log(f"rendered {path.relative_to(OUT)}")


def render_sheet(objs, path):
    sc = render_scene("SheetQC", (1600, 720), 24)
    add_floor(sc)
    sp = 1.5
    for i, o in enumerate(objs):
        row, col = divmod(i, 6)
        has_cut = o.name.startswith("Chunk_Concrete") or o.name in ("Chunk_Rock_02", "Chunk_Rock_05")
        rot = rest_rotation(o, cut_visible=has_cut, yaw=math.radians(25 if has_cut else 20))
        place_copy(sc, o, ((col - 2.5) * sp, 1.05 if row == 0 else -1.05), rot)
    add_camera(sc, (0, -14.0, 11.0), (0, 0.05, 0.3), ortho=9.8)
    add_light(sc, "Key", (-5, -6, 8), 1100, 6.0, "#FFF4E6", (0, 0, 0))
    add_light(sc, "Fill", (7, -4, 3), 220, 5.0, "#DDE6FF", (0, 0, 0.4))
    add_light(sc, "Rim", (0, 7, 5), 500, 6.0, "#FFFFFF", (0, 0, 0.3))
    render(sc, path)


def render_hero(objs_by_name, mats, path):
    sc = render_scene("HeroQC", (1280, 720), 32)
    sc.world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.25
    add_floor(sc, "#262628")
    hot_src = objs_by_name["Chunk_Concrete_02"]
    me = hot_src.data.copy()
    me.name = "PREVIEW_" + hot_src.data.name
    role = me.attributes["role"].data
    cut_polys = [p for p in me.polygons if role[p.index].value == CUT]
    cen = Vector((0, 0, 0))
    area = 0.0
    for p in cut_polys:
        cen += p.center * p.area
        area += p.area
    cen /= area
    radius = max((me.vertices[i].co - cen).length for p in cut_polys for i in p.vertices)
    me.materials.append(hot_cut_material(mats["concrete"], cen, radius))
    for p in cut_polys:
        p.material_index = 1
    rng = np.random.default_rng(77)
    layout = [  # name, floor xy, scale, extra yaw (deg)
        ("Chunk_Concrete_02", (0.0, 0.0), 1.0, -20),
        ("Chunk_Concrete_04", (-1.3, 0.6), 0.8, 30),
        ("Chunk_Concrete_01", (1.2, 0.8), 0.8, -40),
        ("Chunk_Rock_03", (1.55, -0.5), 0.8, 10),
        ("Chunk_Rock_05", (-0.85, -0.85), 0.62, 70),
        ("Chunk_Concrete_05", (-2.25, -0.15), 0.8, -60),
        ("Chunk_Rock_01", (2.55, 0.35), 0.62, 120),
        ("Chunk_Concrete_06", (0.45, 1.6), 0.7, 15),
    ]
    for name, xy, s, yaw in layout:
        src = objs_by_name[name]
        if name == "Chunk_Concrete_02":
            rot = rest_rotation(src, cut_visible=True, yaw=math.radians(yaw))
            ob = place_copy(sc, src, xy, rot, me)
        else:
            rot = rest_rotation(src, rng=rng, yaw=math.radians(yaw))
            ob = place_copy(sc, src, xy, rot)
        ob.scale = (s, s, s)
        ob.location.z *= s
    add_camera(sc, (1.4, -5.6, 2.3), (0.0, 0.1, 0.3), lens=38)
    add_light(sc, "Key", (-4, -3, 6), 500, 4.0, "#E8EEFF", (0, 0, 0))
    add_light(sc, "Rim", (2, 5, 3), 220, 4.0, "#FFFFFF", (0, 0, 0.3))
    render(sc, path)


# ======================================================================================================================
def main(argv):
    seed = SEED
    if "--seed" in argv:
        seed = int(argv[argv.index("--seed") + 1])
    do_render = "--no-render" not in argv
    if not bpy.app.background:
        raise RuntimeError("run headless")
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "renders").mkdir(exist_ok=True)

    scene = bpy.context.scene
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    scene.unit_settings.system = "NONE"
    coll = bpy.data.collections.new("SlashDebris")
    scene.collection.children.link(coll)

    rng_tex = np.random.default_rng(seed + 1)
    images = {"concrete": save_atlas(concrete_atlas(rng_tex), OUT / "slash_concrete_col.png"),
              "basalt": save_atlas(basalt_atlas(rng_tex), OUT / "slash_basalt_col.png")}
    mats = {"concrete": make_material("M_SlashDebris_Concrete", images["concrete"], 0.88),
            "basalt": make_material("M_SlashDebris_Basalt", images["basalt"], 0.72)}

    objs, chunks = [], []
    for idx, (name, family, shape, p) in enumerate(SPECS):
        last_err = None
        for attempt in range(40):
            rng = np.random.default_rng(seed * 1000 + idx * 37 + attempt)
            try:
                bm, role, cut_z = build_chunk(name, family, shape, p, rng)
            except ValueError as e:
                last_err = str(e)
                continue
            errs = validate(bm)
            n_frac = sum(1 for f in bm.faces if f[role] == FRAC)
            if family == "concrete" and n_frac == 0:
                errs.append("no fracture faces left")
            if len(bm.faces) > TRI_MAX:
                errs.append(f"{len(bm.faces)} tris > {TRI_MAX}")
            if not errs:
                break
            last_err = "; ".join(errs)
            bm.free()
        else:
            raise RuntimeError(f"{name}: no valid chunk after 40 attempts ({last_err})")
        volume, _ = normalize(bm)
        bm.normal_update()
        errs = validate(bm)
        if errs:
            raise RuntimeError(f"{name}: invalid after normalize: {errs}")
        uv_unwrap(bm, role, family, p["tint"])
        nb, role = canonical(bm, role)
        bm.free()
        bm = nb
        if validate(bm):
            raise RuntimeError(f"{name}: invalid after canonical reorder: {validate(bm)}")
        co = np.array([v.co[:] for v in bm.verts])
        lo, hi = co.min(0), co.max(0)
        dims = hi - lo
        cut = None
        if cut_z is not None:
            cut_faces = [f for f in bm.faces if f[role] == CUT]
            area = sum(f.calc_area() for f in cut_faces)
            cc = sum((f.calc_center_median() * f.calc_area() for f in cut_faces), Vector()) / area
            nz = min(f.normal.z for f in cut_faces)
            if nz < 0.99999 or abs(cc.z - hi[2]) > 1e-5:
                raise RuntimeError(f"{name}: cut face not the +Z top plane (nz {nz}, z {cc.z} vs {hi[2]})")
            cut = {"normal": [0, 1, 0], "center": r4(to_roblox(cc)), "area": round(area, 4)}
        me = bpy.data.meshes.new(name)
        bm.to_mesh(me)
        bm.free()
        for poly in me.polygons:
            poly.use_smooth = False
        me.materials.append(mats[family])
        ob = bpy.data.objects.new(name, me)
        row, col = divmod(idx, 6)
        ob.location = ((col - 2.5) * 1.5, 0.0 if row == 0 else 1.5, 0.6)
        coll.objects.link(ob)
        objs.append(ob)
        tris = len(me.polygons)
        bbc = (lo + hi) / 2
        chunks.append({
            "name": name, "family": family, "tris": tris,
            "size": r4(size_roblox(dims)),
            "cutFaceAxis": "+Y" if cut else None,
            "cutFace": cut,
            "bboxCenterOffset": r4(to_roblox(bbc)),
            "volume": round(volume, 4),
            "layoutPosition": r4(to_roblox(ob.location)),
            "_blender_dims": [float(x) for x in dims],
        })
        log(f"{name}: {tris} tris, size {r4(dims)} (Blender), cut={'yes' if cut else 'no'}, attempt {attempt}")

    manifest = {
        "id": ID,
        "generator": "blackline/blender/destruction/slash_debris.py",
        "seed": seed,
        "contract": 1,
        "glb": f"{ID}.glb",
        "axes": "every vector and size is in Roblox axes: Roblox = (-x, z, y) of Blender; +Y is up",
        "normalization": "uniform scale; largest bounding-box dimension = 1 stud. Set MeshPart.Size = size * scale.",
        "origin": "volume centroid. Roblox re-centres an imported MeshPart on its bounding box; bboxCenterOffset is "
                  "(bbox centre - centroid), so centroid = MeshPart.CFrame * -bboxCenterOffset at scale 1",
        "cutFace": "cutFaceAxis is the outward normal of the dead-flat cut face (always +Y here); center/area at scale 1",
        "shading": "flat (per-face normals)",
        "materials": {
            "concrete": {"material": "M_SlashDebris_Concrete", "texture": "slash_concrete_col.png", "size": TEX,
                         "roughness": 0.88, "metallic": 0.0,
                         "atlas": "2x2 swatches: grey cast / fracture / sawn cut / cream stone"},
            "basalt": {"material": "M_SlashDebris_Basalt", "texture": "slash_basalt_col.png", "size": TEX,
                       "roughness": 0.72, "metallic": 0.0,
                       "atlas": "2x2 swatches: dark basalt / fracture / polished cut / weathered"},
        },
        "glow": {"cutHot": [255, 190, 120], "slash": [220, 20, 50],
                 "note": "cut-face glow is a preview-only material override in renders/chunks_hero.png; in Roblox "
                         "use assets/vfx/slash/cut_glow.png or a Neon part"},
        "trisTotal": sum(c["tris"] for c in chunks),
        "chunks": chunks,
    }

    glb = OUT / f"{ID}.glb"
    export_glb(objs, glb)
    log(f"exported {glb.name} ({glb.stat().st_size // 1024} KB)")
    verify_glb(glb, objs, manifest)
    for c in manifest["chunks"]:
        c.pop("_blender_dims")
    manifest["verified"] = ("re-imported GLB: 12 mesh nodes, names, triangle counts, dims (max = 1), identity "
                            "rotation/scale, centroid at origin, closed manifold after weld, +Z cut-face area, "
                            "256 px base-colour textures; raw GLB: Y-up positions, 2 embedded images")
    (OUT / "manifest.json").write_text(json.dumps(manifest, indent=1), encoding="utf-8")
    log("wrote manifest.json")
    bpy.ops.wm.save_as_mainfile(filepath=str(OUT / f"{ID}.blend"), compress=True, copy=True)
    (OUT / f"{ID}.blend1").unlink(missing_ok=True)   # no backup copies next to the source
    log(f"saved {ID}.blend")

    if do_render:
        by_name = {o.name: o for o in objs}
        render_sheet(objs, OUT / "renders" / "chunks_sheet.png")
        render_hero(by_name, mats, OUT / "renders" / "chunks_hero.png")
    log("done")


if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    try:
        main(argv)
    except Exception:
        traceback.print_exc()
        sys.exit(1)
