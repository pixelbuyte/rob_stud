"""Industrial destructibles for the maps (brief ENV 02/04: crates, office furniture, industrial equipment).

barrel_explosive  red hazard drum: Intact / Dented / Ruptured; rig.json "explosion" drives the game's blast
gas_cylinder      tall cylinder: Intact / Dented; a separate Valve that can be shot off (rig "valve") and a Vent socket
fuse_box          wall electrical panel: Intact / Damaged / Destroyed; hinged Door, Breakers, LightLink socket
metal_shelving    industrial shelf: Intact / Collapsed; six loose Box_NN props (separate objects)
jersey_barrier    concrete road barrier: Intact / Chipped / Broken (cover)

Same rules as the rest of the destruction kit (dst_lib.py): Blender units = studs, Z up, front -Y, origin bottom-centre
on the floor (fuse_box: bottom-centre of its back face on the wall), one object per state, Debris_NN on their
centroids, collision as oriented boxes in rig.json.
"""
import math
import random

import bmesh
import numpy as np
from mathutils import Matrix, Vector

import dst_lib as L

# ======================================================================================================================
# Cylindrical UV mode ('cyl'): u = angle around Z (front -Y at u = 0.5), v = height between z0 and z1
# ======================================================================================================================
_orig_uv = L.uv_unwrap


def _uv(geo, atlas, bm=None):
    _orig_uv(geo, atlas, bm)
    bm = bm or geo.bm
    rl = bm.faces.layers.int.get("rgn")
    uvl = bm.loops.layers.uv.get("UVMap")
    for f in bm.faces:
        reg = atlas.by_index(f[rl])
        if reg["mode"] != "cyl":
            continue
        cx, cy, z0, z1 = reg["planar"]
        u0, v0, u1, v1 = reg["rect"]
        us = []
        for lp in f.loops:
            a = math.atan2(lp.vert.co.y - cy, lp.vert.co.x - cx)
            us.append(((a + math.pi / 2) / (2 * math.pi) + 0.5) % 1.0)
        if max(us) - min(us) > 0.5:  # face straddles the seam at the back
            us = [u if u > 0.5 else 1.0 for u in us]
        pad = 1.5 / atlas.size
        for lp, u in zip(f.loops, us):
            t = min(max((lp.vert.co.z - z0) / (z1 - z0), 0.0), 1.0)
            lp[uvl].uv = (u0 + pad + u * (u1 - u0 - 2 * pad), v0 + pad + t * (v1 - v0 - 2 * pad))


L.uv_unwrap = _uv


def poly_mask(h, w, pts):
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32) + 0.5
    inside = np.zeros((h, w), bool)
    n = len(pts)
    for i in range(n):
        x1, y1 = pts[i]
        x2, y2 = pts[(i + 1) % n]
        if y1 == y2:
            continue
        cond = (y1 > yy) != (y2 > yy)
        xi = x1 + (yy - y1) * (x2 - x1) / (y2 - y1)
        inside ^= cond & (xx < xi)
    return inside


# ======================================================================================================================
# Geometry helpers
# ======================================================================================================================
def ring_angles(sides):
    return [-math.pi / 2 + 2 * math.pi * k / sides for k in range(sides)]


def lathe(g, profile, sides, region, cap_bottom=True, cap_top=True, cap_region=None, jitter=None):
    """Solid of revolution about Z. profile: [(r, z)] bottom -> top. jitter(k, i) -> (dr, dz) per vertex."""
    rings = []
    for i, (r, z) in enumerate(profile):
        ring = []
        for k, a in enumerate(ring_angles(sides)):
            dr, dz = jitter(k, i) if jitter else (0.0, 0.0)
            ring.append(g.bm.verts.new(((r + dr) * math.cos(a), (r + dr) * math.sin(a), z + dz)))
        rings.append(ring)
    faces = []
    for r0, r1 in zip(rings, rings[1:]):
        for k in range(sides):
            j = (k + 1) % sides
            faces.append(g.bm.faces.new((r0[k], r0[j], r1[j], r1[k])))
    g.tag(faces, region)
    caps = []
    if cap_bottom and profile[0][0] > 1e-4:
        caps.append(g.bm.faces.new(list(reversed(rings[0]))))
    if cap_top and profile[-1][0] > 1e-4:
        caps.append(g.bm.faces.new(rings[-1]))
    g.tag(caps, cap_region or region)
    return rings


def dent(g, centre, radius, depth, axis_from=(0, 0)):
    """Push vertices near `centre` towards the cylinder axis (a dent), smooth falloff."""
    c = Vector(centre)
    for v in g.bm.verts:
        d = (v.co - c).length
        if d < radius:
            radial = Vector((v.co.x - axis_from[0], v.co.y - axis_from[1], 0))
            if radial.length < 1e-4:
                continue
            k = (1 - d / radius) ** 2 * (3 - 2 * (1 - d / radius)) if False else (1 - (d / radius) ** 2) ** 2
            v.co -= radial.normalized() * depth * k


def oct_boxes(r, z0, z1, material, attach="Root", collide=True):
    """A cylinder approximated by two boxes (0 and 45 degrees) whose union is an octagon."""
    s = 2 * r * 0.94
    c = (0, 0, (z0 + z1) / 2)
    return [L.box(c, (s, s, z1 - z0), material=material, attach=attach, collide=collide),
            L.box(c, (s, s, z1 - z0), rotation=(0, 0, 45), material=material, attach=attach, collide=collide)]


def shard(g, rng, centre, size, thick, region):
    pts = []
    for k in range(4):
        a = 2 * math.pi * k / 4 + rng.uniform(-0.5, 0.5)
        r = size * rng.uniform(0.5, 1.0)
        for t in (-thick / 2, thick / 2):
            pts.append((centre[0] + math.cos(a) * r, centre[1] + t, centre[2] + math.sin(a) * r))
    g.hull(pts, region)


def chunk(g, rng, centre, size, region):
    pts = [Vector(centre) + Vector((rng.uniform(-1, 1) * size[0], rng.uniform(-1, 1) * size[1],
                                    rng.uniform(-1, 1) * size[2])) for _ in range(8)]
    g.hull(pts, region)


def render_states(mod, spacing, centre_z, extent, extra=None, cam_dist=2.4, front_ortho=None, lead=None, lift=0.0):
    """Hero lineup + front ortho with collision + an optional extra shot (callback)."""
    st = L.Stage(mod)
    n = len(mod.states)
    cx = spacing * (n - 1) / 2
    L.default_studio(st, extent, (cx, 0, centre_z))
    st.floor(0.0)
    for k, s in enumerate(mod.states):
        for p in s["parts"]:
            st.place(p, (k * spacing, 0, lift))
        for p in (lead or []):
            st.place(p, (k * spacing, 0, lift))
    span = spacing * (n - 1) + extent
    cam = st.label_cam("Cam_Hero", (cx - span * 0.35, -span * cam_dist * 0.55, centre_z + span * 0.3),
                       (cx, 0, centre_z * 0.8), lens=32)
    st.render(cam, "01_states_hero.png")
    for k, s in enumerate(mod.states):
        st.collision(s["collision"] + mod.static_collision, (k * spacing, -0.02, lift))
    cam = st.label_cam("Cam_Front", (cx, -60, centre_z), (cx, 0, centre_z), ortho=front_ortho or span * 1.05)
    st.render(cam, "02_states_front_collision.png")
    if extra:
        st.clear()
        extra(st)
    st.dispose()


# ======================================================================================================================
# barrel_explosive
# ======================================================================================================================
BR, BH = 0.9, 2.8


def gen_drum(base="#A8231C", band="#2A2A2A"):
    def g(w, h, seed):
        out = L.gen_metal(base=base, rough=0.5, metal=0.35, scratches=0.35, paint=True, rust=0.12)(w, h, seed)
        alb = out["albedo"]
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        v = 1 - yy / h
        for vb in (0.33, 0.66):                              # rolling hoops (geometry too)
            alb[np.abs(v - vb) < 0.012] *= 0.55
        rust = np.clip(1 - v / 0.12, 0, 1) * L.tg.u01(L.noise(w, h, seed + 9, beta=2.0, fmin=4))
        alb[:] = alb * (1 - rust[..., None] * 0.6) + L.hexc("#5A2E1A")[None, None, :] * rust[..., None] * 0.6
        for uc in (0.5, 0.0, 1.0):                           # hazard diamonds front + back (wraps the seam)
            cxp, cyp, s = uc * w, h * 0.5, h * 0.16
            dia = [(cxp, cyp - s), (cxp + s * 0.5, cyp), (cxp, cyp + s), (cxp - s * 0.5, cyp)]
            inner = [(cxp, cyp - s * 0.82), (cxp + s * 0.41, cyp), (cxp, cyp + s * 0.82), (cxp - s * 0.41, cyp)]
            m_out, m_in = poly_mask(h, w, dia), poly_mask(h, w, inner)
            alb[m_out] = L.hexc("#1A1A1A")
            alb[m_in] = L.hexc("#F2A51A")
            flame = [(cxp, cyp - s * 0.5), (cxp + s * 0.17, cyp + s * 0.05), (cxp + s * 0.08, cyp + s * 0.35),
                     (cxp - s * 0.08, cyp + s * 0.35), (cxp - s * 0.17, cyp + s * 0.05)]
            alb[poly_mask(h, w, flame)] = L.hexc("#1A1A1A")
        for vb in (0.8, 0.84):                               # band near the top
            alb[np.abs(v - vb) < 0.01] = L.hexc("#F2A51A")
        return out
    return g


def build_barrel_explosive():
    seed = 8101
    rng = random.Random(seed)
    A = L.Atlas("barrel_explosive", 1024, seed=seed)
    A.region("drum", (0.0, 0.5, 1.0, 1.0), gen_drum(), mode="cyl", planar=(0, 0, 0.0, BH))
    A.region("drum_dmg", (0.0, 0.0, 0.5, 0.5), gen_drum(base="#8E1F18"), mode="cyl", planar=(0, 0, 0.0, BH))
    A.region("lid", (0.5, 0.25, 0.75, 0.5), L.gen_metal(base="#8F2019", rough=0.5, metal=0.4, paint=True),
             studs=2.0)
    A.region("scorched", (0.75, 0.25, 1.0, 0.5), L.gen_metal(base="#1E1A18", rust=0.4, rough=0.85, metal=0.4),
             studs=2.0)
    A.region("steel", (0.5, 0.0, 1.0, 0.25), L.gen_metal(base="#6E6F72", rough=0.4, metal=0.9), studs=1.0)
    idx = A.index()
    mod = L.Module("barrel_explosive", "Explosive Barrel", "hazard", "metal", A, "env_interaction_test_room.png",
                   seed)
    mod.paint()
    sides = 18
    prof = [(BR - 0.04, 0.0), (BR, 0.06)]
    for z in (0.5, 0.9, 0.92, 0.94, 1.4, 1.84, 1.86, 1.88, 2.3, BH - 0.06):
        bump = 0.035 if z in (0.92, 1.86) else 0.0
        prof.append((BR + bump, z))
    prof.append((BR - 0.04, BH))

    def drum(region):
        g = L.Geo(idx)
        lathe(g, prof, sides, region, cap_region="lid")
        g.cyl((0.45, 0.1, BH), (0.45, 0.1, BH + 0.05), 0.12, 8, "steel")     # bungs
        g.cyl((-0.4, -0.25, BH), (-0.4, -0.25, BH + 0.04), 0.08, 8, "steel")
        return g

    mod.add_part("State0_Intact", drum("drum"), role="state")
    g = drum("drum_dmg")
    dent(g, (0.15, -BR, 1.5), 0.75, 0.22)
    dent(g, (-0.6, -0.6, 2.6), 0.6, 0.16)
    dent(g, (0.7, 0.5, 0.8), 0.5, 0.12)
    mod.add_part("State1_Dented", g, role="state")

    # ruptured: a torn, flared lower shell, scorched inside
    gr = L.Geo(idx)
    top_z = [1.05 + 0.55 * abs(math.sin(k * 1.7 + 0.4)) * rng.uniform(0.4, 1.0) for k in range(sides)]
    flare = [rng.uniform(0.15, 0.45) for _ in range(sides)]

    def jit_out(k, i):
        if i == 3:
            return (flare[k], top_z[k] - 1.0)
        return (0.0, 0.0)

    outer = lathe(gr, [(BR - 0.04, 0.0), (BR, 0.06), (BR + 0.03, 0.5), (BR, 1.0)], sides, "drum_dmg",
                  cap_top=False, cap_region="lid", jitter=jit_out)
    inner = []
    for k, a in enumerate(ring_angles(sides)):
        ov = outer[3][k].co
        rr = math.hypot(ov.x, ov.y) - 0.04
        inner.append(gr.bm.verts.new((rr * math.cos(a), rr * math.sin(a), ov.z - 0.02)))
    inner_low = [gr.bm.verts.new(((BR - 0.05) * math.cos(a), (BR - 0.05) * math.sin(a), 0.1))
                 for a in ring_angles(sides)]
    faces = []
    for k in range(sides):
        j = (k + 1) % sides
        faces.append(gr.bm.faces.new((outer[3][j], outer[3][k], inner[k], inner[j])))      # torn rim
        faces.append(gr.bm.faces.new((inner[k], inner_low[k], inner_low[j], inner[j])))    # inside wall
    faces.append(gr.bm.faces.new(inner_low))                                                 # inside floor
    gr.tag(faces, "scorched")
    bmesh.ops.recalc_face_normals(gr.bm, faces=list(gr.bm.faces))  # closed shell: Roblox culls back faces
    for k in range(5):
        chunk(gr, rng, (rng.uniform(-1.6, 1.6), rng.uniform(-1.6, 1.6), 0.05), (0.18, 0.18, 0.04), "scorched")
    mod.add_part("State2_Ruptured", gr, role="state")

    debris = []
    g = L.Geo(idx)
    lathe(g, [(BR - 0.04, BH - 0.04), (BR - 0.04, BH + 0.02)], sides, "lid", cap_region="lid")
    mod.add_debris("Debris_01", g)
    debris.append("Debris_01")
    for k in range(5):
        g = L.Geo(idx)
        a = rng.uniform(0, 2 * math.pi)
        z = rng.uniform(1.2, 2.5)
        pts = []
        for t in (-0.35, 0.0, 0.35):
            for dz in (-0.3, 0.3):
                for dr in (0.0, 0.05):
                    aa = a + t * rng.uniform(0.6, 1.0)
                    pts.append(((BR + dr) * math.cos(aa), (BR + dr) * math.sin(aa), z + dz * rng.uniform(0.6, 1.0)))
        g.hull(pts, "drum_dmg")
        name = f"Debris_{k + 2:02d}"
        mod.add_debris(name, g)
        debris.append(name)
    full = oct_boxes(BR, 0, BH, "Metal")
    mod.add_state("State0_Intact", "Intact", ["State0_Intact"], 40, full, effect="metal_hit")
    mod.add_state("State1_Dented", "Dented", ["State1_Dented"], 40, [dict(b) for b in full], effect="metal_hit")
    mod.add_state("State2_Ruptured", "Ruptured", ["State2_Ruptured"], 0, oct_boxes(BR + 0.1, 0, 1.2, "Metal"),
                  debris=debris, effect="explosion")
    mod.socket("Center", (0, 0, BH / 2))
    mod.socket("Explosion", (0, 0, 1.2))
    mod.socket("Fire", (0, 0, 1.1))
    mod.extra.update(dict(size=[2 * BR, 2 * BR, BH], explosion=dict(
        radius=14, damage=70, falloff="linear", socket="Explosion", triggerState="State2_Ruptured",
        chainReaction=True, fireSeconds=6, note="game-side VFX + radial damage when the barrel reaches Ruptured")))
    return mod


def render_barrel_explosive(mod):
    def extra(st):
        st.place("State2_Ruptured")
        for k, d in enumerate(mod.debris):
            st.place(d, (2.2 + 0.4 * k, -1.5 - 0.3 * k, -mod.objects[d].location.z + 0.15))
        cam = st.label_cam("Cam_Debris", (-3.5, -7.5, 4.5), (1.2, -0.8, 0.8), lens=32)
        st.render(cam, "03_ruptured_debris.png")
    render_states(mod, 3.2, 1.4, 4.5, extra)


# ======================================================================================================================
# gas_cylinder (valve is its own object; it can be shot off and vents from the Vent socket)
# ======================================================================================================================
GR, GH = 0.36, 4.0
VALVE_PIVOT = (0.0, 0.0, GH)


def gen_gas(base="#4C5A3A"):
    def g(w, h, seed):
        out = L.gen_metal(base=base, rough=0.45, metal=0.3, scratches=0.3, paint=True, rust=0.08)(w, h, seed)
        alb = out["albedo"]
        v = 1 - np.mgrid[0:h, 0:w][0].astype(np.float32) / h
        alb[(v > 0.86) & (v < 0.93)] = L.hexc("#E8C21E")       # shoulder band
        alb[(v > 0.875) & (v < 0.915)] *= 0.92
        alb[np.abs(v - 0.55) < 0.06] = L.hexc("#E6E4DE")     # label band
        u = np.mgrid[0:h, 0:w][1].astype(np.float32) / w
        for k in range(3):                                   # '///' on the label band, front
            band = np.abs((u - (0.46 + 0.03 * k)) - (v - 0.55) * 0.25) < 0.008
            alb[band & (np.abs(v - 0.55) < 0.045)] = L.hexc("#1A1A1A")
        return out
    return g


def build_gas_cylinder():
    seed = 8202
    rng = random.Random(seed)
    A = L.Atlas("gas_cylinder", 512, seed=seed)
    A.region("body", (0.0, 0.5, 1.0, 1.0), gen_gas(), mode="cyl", planar=(0, 0, 0.0, GH))
    A.region("body_dmg", (0.0, 0.25, 1.0, 0.5), gen_gas("#3F4A31"), mode="cyl", planar=(0, 0, 0.0, GH))
    A.region("brass", (0.0, 0.0, 0.5, 0.25), L.gen_metal(base="#B08A3E", rough=0.3, metal=0.95), studs=0.6)
    A.region("steel", (0.5, 0.0, 1.0, 0.25), L.gen_metal(base="#6E6F72", rough=0.4, metal=0.9), studs=1.0)
    idx = A.index()
    mod = L.Module("gas_cylinder", "Gas Cylinder", "hazard", "metal", A, "map_district_warehouse.png", seed)
    mod.paint()
    prof = [(GR - 0.02, 0.0), (GR, 0.05)] + [(GR, z) for z in (0.8, 1.6, 2.4, 3.2)] + \
           [(GR, 3.42), (0.33, 3.6), (0.26, 3.75), (0.17, 3.86), (0.11, 3.9), (0.1, GH)]

    def body(region):
        g = L.Geo(idx)
        lathe(g, prof, 14, region, cap_region="steel")
        lathe(g, [(GR + 0.03, 0.0), (GR + 0.03, 0.16)], 14, "steel")              # foot ring
        return g

    mod.add_part("State0_Intact", body("body"), role="state")
    g = body("body_dmg")
    dent(g, (0.1, -GR, 1.9), 0.45, 0.09)
    dent(g, (-0.2, 0.25, 2.8), 0.35, 0.06)
    mod.add_part("State1_Dented", g, role="state")

    def valve(g):
        g.cyl((0, 0, GH), (0, 0, GH + 0.18), 0.09, 8, "brass")                     # stem
        g.cbox((0, 0, GH + 0.27), (0.2, 0.2, 0.18), "brass", chamfer=0.02)         # valve body
        g.cyl((0.1, 0, GH + 0.27), (0.3, 0, GH + 0.27), 0.05, 8, "brass")          # outlet
        g.cyl((0, 0, GH + 0.36), (0, 0, GH + 0.46), 0.03, 6, "steel")              # spindle
        g.cyl((0, 0, GH + 0.46), (0, 0, GH + 0.5), 0.17, 10, "steel")              # handwheel
    gv = L.Geo(idx)
    valve(gv)
    mod.add_part("Valve", gv, pivot=VALVE_PIVOT, role="detachable", attach="Valve")
    gd = L.Geo(idx)
    valve(gd)
    mod.add_debris("Debris_01", gd)
    gs = L.Geo(idx)
    for k in range(3):
        shard(gs, rng, (rng.uniform(-0.2, 0.2), -0.1, GH + 0.1 + 0.05 * k), 0.05, 0.02, "brass")
    mod.add_debris("Debris_02", gs)
    full = oct_boxes(GR, 0, GH, "Metal")
    valve_box = L.box((0.05, 0, GH + 0.27), (0.45, 0.3, 0.5), attach="Valve", collide=False, material="Metal")
    mod.add_state("State0_Intact", "Intact", ["State0_Intact", "Valve"], 60, full + [valve_box], effect="metal_hit")
    mod.add_state("State1_Dented", "Dented", ["State1_Dented", "Valve"], 0, [dict(b) for b in full] + [dict(valve_box)],
                  effect="metal_hit")
    mod.socket("Center", (0, 0, GH / 2))
    mod.socket("ValveBase", VALVE_PIVOT)
    mod.socket("Vent", (0.32, 0, GH + 0.27))
    mod.extra.update(dict(size=[2 * GR, 2 * GR, GH + 0.5], valve=dict(
        part="Valve", pivot=list(VALVE_PIVOT), durability=15, onBreak="detach", debris=["Debris_01", "Debris_02"],
        vent=dict(socket="Vent", direction=[1, 0, 0], seconds=8, jetLength=3.0, sound="hiss"),
        note="shooting the valve box (attach Valve, query-only) detaches it: hide Valve, spawn Debris_01/02, "
             "start the vent jet + hiss at Vent; the cylinder body keeps its own durability")))
    return mod


def render_gas_cylinder(mod):
    def extra(st):
        st.place("State0_Intact")
        for k, d in enumerate(mod.debris):
            st.place(d, (0.8 + 0.6 * k, -0.6, -mod.objects[d].location.z + 0.1))
        cam = st.label_cam("Cam_Valve", (-3.2, -5.2, 4.2), (0.5, -0.3, 2.2), lens=32)
        st.render(cam, "03_valve_detached.png")
    render_states(mod, 1.8, 2.4, 5.5, extra, cam_dist=2.8)


# ======================================================================================================================
# fuse_box: origin at the bottom-centre of its back face (the wall surface); front -Y; mount height is the map's choice
# ======================================================================================================================
FW, FD, FH = 2.4, 0.6, 3.2
DOOR_PIVOT = (-FW / 2 + 0.02, -FD - 0.03, 0.02)


def gen_warning():
    base = L.gen_metal(base="#E0B21C", rough=0.5, metal=0.1, paint=True, scratches=0.1)

    def g(w, h, seed):
        out = base(w, h, seed)
        alb = out["albedo"]
        tri = [(w * 0.5, h * 0.12), (w * 0.88, h * 0.86), (w * 0.12, h * 0.86)]
        inner = [(w * 0.5, h * 0.24), (w * 0.79, h * 0.8), (w * 0.21, h * 0.8)]
        alb[poly_mask(h, w, tri) & ~poly_mask(h, w, inner)] = L.hexc("#141414")
        bolt = [(w * 0.53, h * 0.3), (w * 0.43, h * 0.55), (w * 0.51, h * 0.55), (w * 0.45, h * 0.76),
                (w * 0.6, h * 0.5), (w * 0.52, h * 0.5), (w * 0.58, h * 0.3)]
        alb[poly_mask(h, w, bolt)] = L.hexc("#141414")
        return out
    return g


def build_fuse_box():
    seed = 8303
    rng = random.Random(seed)
    A = L.Atlas("fuse_box", 512, seed=seed)
    A.region("cabinet", (0.0, 0.5, 0.5, 1.0), L.gen_metal(base="#7C8288", rough=0.5, metal=0.6, paint=True,
                                                            scratches=0.25), studs=2.0)
    A.region("burnt", (0.5, 0.5, 1.0, 1.0), L.gen_metal(base="#2A2522", rust=0.5, rough=0.9, metal=0.3), studs=2.0)
    A.region("breaker", (0.0, 0.25, 0.25, 0.5), L.gen_plastic("#1C1D20", 0.5), studs=0.6)
    A.region("copper", (0.25, 0.25, 0.5, 0.25 + 0.25), L.gen_metal(base="#B0683A", rough=0.35, metal=0.95), studs=0.6)
    A.region("warning", (0.5, 0.25, 0.75, 0.5), gen_warning(), mode="planar", planar=(0, 2, -0.4, 2.0, 0.4, 2.8))
    A.region("dark", (0.75, 0.25, 1.0, 0.5), L.gen_plastic("#121315", 0.7), studs=1.0)
    A.region("cabinet_dmg", (0.0, 0.0, 0.5, 0.25), L.gen_metal(base="#5E6266", rough=0.6, metal=0.5, paint=True,
                                                               scratches=0.5, rust=0.25), studs=2.0)
    A.region("wire", (0.5, 0.0, 0.75, 0.25), L.gen_plastic("#B22A1E", 0.5), studs=0.5)
    idx = A.index()
    mod = L.Module("fuse_box", "Fuse Box", "electrical", "metal", A, "env_interaction_test_room.png", seed,
                   origin_note="bottom-centre of the back face, on the wall surface")
    mod.paint()
    t = 0.06

    def cabinet(region, bent=False):
        g = L.Geo(idx)
        g.cbox((0, -t / 2, FH / 2), (FW, t, FH), region)                                      # back plate
        for s in (-1, 1):
            rot = L.rot_xyz(0, 0, s * 14) if bent and s > 0 else None
            g.cbox((s * (FW / 2 - t / 2), -FD / 2, FH / 2), (t, FD, FH), region, rot=rot)
        g.cbox((0, -FD / 2, FH - t / 2), (FW, FD, t), region, rot=L.rot_xyz(12, 0, 0) if bent else None)
        g.cbox((0, -FD / 2, t / 2), (FW, FD, t), region)
        for s in (-1, 1):                                                                      # front lip
            g.cbox((s * (FW / 2 - 0.05), -FD + 0.02, FH / 2), (0.1, 0.04, FH), region)
        g.cbox((0, -FD + 0.02, FH - 0.05), (FW, 0.04, 0.1), region)
        g.cbox((0, -FD + 0.02, 0.05), (FW, 0.04, 0.1), region)
        g.cyl((0, -t, 0.25), (0, -t, 0.0), 0.12, 8, "dark")                                   # conduit
        return g

    mod.add_part("State0_Intact", cabinet("cabinet"), role="state")
    mod.add_part("State1_Damaged", cabinet("cabinet_dmg"), role="state")
    gd = cabinet("burnt", bent=True)
    for row in (1.0, 2.0):                                                                     # melted breakers
        for k in range(6):
            x = -0.75 + 0.3 * k
            gd.cbox((x, -0.28, row + rng.uniform(-0.05, 0.05)), (0.14, 0.24, rng.uniform(0.15, 0.3)), "burnt",
                    rot=L.rot_xyz(rng.uniform(-15, 15), 0, rng.uniform(-10, 10)))
    for k in range(5):                                                                         # dangling wires
        x = rng.uniform(-0.8, 0.8)
        z0 = rng.uniform(1.0, 2.2)
        p0 = Vector((x, -0.3, z0))
        p1 = p0 + Vector((rng.uniform(-0.2, 0.2), -rng.uniform(0.3, 0.6), -rng.uniform(0.3, 0.8)))
        gd.cyl(p0, p1, 0.025, 4, "wire")
    mod.add_part("State2_Destroyed", gd, role="state")

    gb = L.Geo(idx)
    gb.cbox((0, -0.12, 1.5), (1.9, 0.04, 0.05), "copper")                                     # din rails
    gb.cbox((0, -0.12, 2.5), (1.9, 0.04, 0.05), "copper")
    for row in (1.0, 2.0):
        for k in range(6):
            x = -0.75 + 0.3 * k
            gb.cbox((x, -0.26, row), (0.14, 0.24, 0.3), "breaker", chamfer=0.015)
            gb.cbox((x, -0.4, row + 0.04), (0.05, 0.06, 0.08), "dark")
    gb.cbox((0, -0.26, 2.75), (0.5, 0.26, 0.3), "breaker", chamfer=0.02)                     # main switch
    gb.cbox((0, -0.42, 2.75), (0.08, 0.1, 0.22), "wire")
    for k in range(4):
        gb.cyl((-0.6 + 0.4 * k, -0.15, 0.4), (-0.6 + 0.4 * k, -0.15, 0.85), 0.03, 4, "wire")
    mod.add_part("Breakers", gb, role="component")

    gdoor = L.Geo(idx)
    dx0 = DOOR_PIVOT[0]
    dw = FW - 0.04
    gdoor.cbox((dx0 + dw / 2, DOOR_PIVOT[1], FH / 2), (dw, 0.05, FH - 0.04), "cabinet", chamfer=0.015)
    gdoor.cbox((0, DOOR_PIVOT[1] - 0.03, 2.4), (0.8, 0.01, 0.8), "dark", regions={"-y": "warning"})
    for k in range(6):                                                                         # louvres
        gdoor.cbox((dx0 + dw / 2, DOOR_PIVOT[1] - 0.04, 0.5 + 0.12 * k), (1.4, 0.04, 0.05), "dark",
                   rot=L.rot_xyz(-30, 0, 0))
    gdoor.cbox((dx0 + dw - 0.18, DOOR_PIVOT[1] - 0.07, 1.6), (0.08, 0.1, 0.5), "dark", chamfer=0.02)  # handle
    for z in (0.4, FH - 0.4):
        gdoor.cyl((dx0, DOOR_PIVOT[1], z - 0.15), (dx0, DOOR_PIVOT[1], z + 0.15), 0.03, 6, "dark")
    mod.add_part("Door", gdoor, pivot=DOOR_PIVOT, role="moving", attach="Door")

    debris = []
    gdd = L.Geo(idx)
    gdd.cbox((dx0 + dw / 2, DOOR_PIVOT[1], FH / 2), (dw, 0.05, FH - 0.04), "burnt",
             rot=L.rot_xyz(rng.uniform(-6, 6), 0, rng.uniform(-6, 6)))
    mod.add_debris("Debris_01", gdd)
    debris.append("Debris_01")
    for k in range(4):
        g = L.Geo(idx)
        chunk(g, rng, (rng.uniform(-0.8, 0.8), -0.35, rng.uniform(0.8, 2.4)), (0.08, 0.1, 0.12), "burnt")
        mod.add_debris(f"Debris_{k + 2:02d}", g)
        debris.append(f"Debris_{k + 2:02d}")
    body = [L.box((0, -FD / 2, FH / 2), (FW, FD, FH), material="Metal")]
    door = L.box((dx0 + dw / 2, DOOR_PIVOT[1], FH / 2), (dw, 0.08, FH - 0.04), attach="Door", material="Metal")
    mod.add_state("State0_Intact", "Intact", ["State0_Intact", "Breakers", "Door"], 40, body + [door],
                  effect="sparks")
    mod.add_state("State1_Damaged", "Damaged", ["State1_Damaged", "Breakers", "Door"], 50,
                  [dict(b) for b in body] + [dict(door)], effect="sparks")
    mod.add_state("State2_Destroyed", "Destroyed", ["State2_Destroyed"], 0, [dict(b) for b in body], debris=debris,
                  effect="sparks_large")
    mod.socket("Center", (0, -FD / 2, FH / 2))
    mod.socket("LightLink", (0, -FD - 0.1, FH / 2))
    mod.socket("Sparks", (0, -0.35, 1.6))
    mod.socket("PromptPanel", (0, -FD - 2.4, 1.6))
    mod.socket("HingeTop", (DOOR_PIVOT[0], DOOR_PIVOT[1], FH - 0.4))
    mod.socket("HingeBottom", (DOOR_PIVOT[0], DOOR_PIVOT[1], 0.4))
    mod.extra.update(dict(
        size=[FW, FD, FH],
        door=dict(part="Door", pivot=list(DOOR_PIVOT), axis=[0, 0, -1], openAngle=110, openSeconds=0.4,
                  closeSeconds=0.35, note="hinged on its left edge seen from the front; opens outwards"),
        electrical=dict(socket="LightLink", radius=30, killsLightsOn="State2_Destroyed", flickerOn="State1_Damaged",
                        circuitAttribute="Circuit",
                        note="lights sharing the panel's Circuit attribute (or within radius when it has none) go "
                             "dark when the panel reaches State2_Destroyed; they flicker at State1_Damaged"),
    ))
    return mod


def render_fuse_box(mod):
    def extra(st):
        R = Matrix.Rotation(math.radians(100), 3, Vector((0, 0, -1)))
        for n in ("State0_Intact", "Breakers"):
            st.place(n)
        st.place("Door", rot=R, about=DOOR_PIVOT)
        st.collision([b for b in mod.states[0]["collision"] if b["attach"] == "Door"], leaf_rot=R,
                     leaf_pivot=DOOR_PIVOT)
        cam = st.label_cam("Cam_Rig", (3.8, -7.0, 3.2), (-0.3, -0.8, 1.6), lens=32)
        st.render(cam, "03_rig_door_open.png")
    render_states(mod, 3.2, 1.6, 4.0, extra)


# ======================================================================================================================
# metal_shelving: 6 x 2.4 x 7, Intact / Collapsed, Box_01..06 loose props
# ======================================================================================================================
SW, SD, SH = 6.0, 2.4, 7.0
LEVELS = (0.45, 2.55, 4.65, 6.75)


def gen_upright():
    def g(w, h, seed):
        out = L.gen_metal(base="#2D5DA8", rough=0.45, metal=0.4, paint=True, scratches=0.2)(w, h, seed)
        alb = out["albedo"]
        yy, xx = np.mgrid[0:h, 0:w]
        holes = ((yy % 24) < 8) & (np.abs((xx % 32) - 16) < 3)
        alb[holes] = L.hexc("#0C0D10")
        out["height"] = out["height"] - 0.02 * holes
        return out
    return g


def gen_cardboard():
    def g(w, h, seed):
        out = L.gen_wood(base="#A88457", dark="#8C6A42", grain_dir="h", raw=True)(w, h, seed)
        alb = out["albedo"]
        xx = np.mgrid[0:h, 0:w][1]
        alb[np.abs(xx - w * 0.5) < w * 0.06] = L.hexc("#C9B48A")   # tape
        out["rough"][:] = 0.9
        return out
    return g


def build_metal_shelving():
    seed = 8404
    rng = random.Random(seed)
    A = L.Atlas("metal_shelving", 1024, seed=seed)
    A.region("upright", (0.0, 0.5, 0.25, 1.0), gen_upright(), studs=2.0)
    A.region("beam", (0.25, 0.5, 0.5, 1.0), L.gen_metal(base="#E06A1E", rough=0.45, metal=0.35, paint=True,
                                                          scratches=0.25), studs=2.0)
    A.region("deck", (0.5, 0.5, 1.0, 1.0), L.gen_metal(base="#9A9C9F", rough=0.5, metal=0.8, scratches=0.4),
             studs=3.0)
    A.region("cardboard", (0.0, 0.0, 0.5, 0.5), gen_cardboard(), studs=1.5)
    A.region("steel", (0.5, 0.0, 1.0, 0.5), L.gen_metal(base="#6E6F72", rough=0.4, metal=0.9), studs=1.0)
    idx = A.index()
    mod = L.Module("metal_shelving", "Metal Shelving", "furniture", "metal", A, "map_district_warehouse.png", seed)
    mod.paint()
    px, py = SW / 2 - 0.1, SD / 2 - 0.1

    def post(g, x, y, z0, z1, rot=None, centre=None):
        c = Vector((x, y, (z0 + z1) / 2)) if centre is None else Vector(centre)
        g.cbox(c, (0.18, 0.04, z1 - z0), "upright", rot=rot)
        off = Vector((0.0, 0.07 * (1 if y > 0 else -1), 0))
        g.cbox(c + ((rot @ off) if rot else off), (0.04, 0.18, z1 - z0), "upright", rot=rot)

    def level(g, z, rot=None, pivot=None):
        def P(p):
            if rot is None:
                return Vector(p)
            return Vector(pivot) + rot @ (Vector(p) - Vector(pivot))
        for y in (-py, py):
            g.cbox(P((0, y, z)), (SW - 0.2, 0.1, 0.22), "beam", rot=rot)
        g.cbox(P((0, 0, z + 0.1)), (SW - 0.3, SD - 0.3, 0.04), "deck", rot=rot)

    g = L.Geo(idx)
    for x in (-px, px):
        for y in (-py, py):
            post(g, x, y, 0, SH)
        for k in range(3):                                   # side bracing
            z = 0.8 + 2.1 * k
            ang = math.degrees(math.atan2(1.8, SD - 0.3))
            g.cbox((x, 0, z + 0.9), (0.04, math.hypot(SD - 0.3, 1.8), 0.06), "upright", rot=L.rot_xyz(ang, 0, 0))
    for z in LEVELS:
        level(g, z)
    mod.add_part("State0_Intact", g, role="state")

    gc = L.Geo(idx)
    for y in (-py, py):
        post(gc, -px, y, 0, SH)                              # left frame stands
        post(gc, px, y, 0, 1.6)                              # right frame buckled
        bend = L.rot_xyz(0, -38, 0)
        post(gc, px, y, 0, 3.0, rot=bend, centre=(px - 0.93, y, 2.78))  # upper segment kinked at z 1.6
    pivot = (-px, 0, 0)
    for z, ang in zip(LEVELS, (0, 14, 21, 26)):
        zc = z - 0.4 * ang / 10
        level(gc, zc, rot=L.rot_xyz(0, ang, 0) if ang else None, pivot=(-px, 0, zc))
    mod.add_part("State1_Collapsed", gc, role="state")

    boxes_meta = {}
    placements = [(-1.6, 0.0, 0, 1.4, 1.2, 1.0), (0.6, -0.1, 0, 1.8, 1.4, 1.1), (-1.2, 0.1, 1, 1.2, 1.0, 0.9),
                  (1.4, 0.0, 1, 1.4, 1.6, 1.2), (-0.3, 0.0, 2, 1.6, 1.2, 0.8), (1.8, 0.1, 3, 1.0, 1.0, 0.7)]
    for k, (x, y, lvl, sx, sy, sz) in enumerate(placements, 1):
        z = LEVELS[lvl] + 0.12
        gb = L.Geo(idx)
        yaw = rng.uniform(-8, 8)
        gb.cbox((x, y, z + sz / 2), (sx, sy, sz), "cardboard", chamfer=0.03, rot=L.rot_xyz(0, 0, yaw))
        name = f"Box_{k:02d}"
        mod.add_part(name, gb, pivot=(x, y, z + sz / 2), role="prop")
        boxes_meta[name] = dict(center=L.r4((x, y, z + sz / 2)), size=[sx, sy, sz], yaw=round(yaw, 2),
                                mass=round(sx * sy * sz * 0.15, 3), shelfLevel=lvl)
    debris = []
    for k in range(5):
        g = L.Geo(idx)
        c = Vector((rng.uniform(0, 2.6), rng.uniform(-1, 1), rng.uniform(2.5, 6.5)))
        a = rng.uniform(0, 180)
        g.cbox(c, (rng.uniform(0.8, 1.6), 0.1, 0.18), "beam" if k % 2 else "upright",
               rot=L.rot_xyz(rng.uniform(-20, 20), rng.uniform(-30, 30), a))
        mod.add_debris(f"Debris_{k + 1:02d}", g)
        debris.append(f"Debris_{k + 1:02d}")
    intact = [L.box((x, y, SH / 2), (0.2, 0.2, SH), material="Metal") for x in (-px, px) for y in (-py, py)]
    intact += [L.box((0, 0, z + 0.06), (SW, SD, 0.24), material="Metal") for z in LEVELS]
    collapsed = [L.box((-px, y, SH / 2), (0.2, 0.2, SH), material="Metal") for y in (-py, py)]
    collapsed += [L.box((px, y, 0.8), (0.2, 0.2, 1.6), material="Metal") for y in (-py, py)]
    collapsed.append(L.box((0, 0, LEVELS[0] + 0.06), (SW, SD, 0.24), material="Metal"))
    for z, ang in zip(LEVELS[1:], (14, 21, 26)):
        zc = z - 0.4 * ang / 10
        c = Vector((-px, 0, zc)) + L.rot_xyz(0, ang, 0) @ Vector((px, 0, 0.06))
        collapsed.append(L.box(c, (SW, SD, 0.24), rotation=(0, ang, 0), material="Metal"))
    mod.add_state("State0_Intact", "Intact", ["State0_Intact"], 260, intact, effect="metal_hit")
    mod.add_state("State1_Collapsed", "Collapsed", ["State1_Collapsed"], 0, collapsed, debris=debris,
                  effect="metal_collapse")
    mod.socket("Center", (0, 0, SH / 2))
    mod.extra.update(dict(size=[SW, SD, SH], props=boxes_meta,
                          propsNote="Box_NN are loose props (role prop, always visible): anchored on their shelf "
                                    "until the shelf collapses or they are hit, then physics props (PhysicsPropService)"))
    return mod


def render_metal_shelving(mod):
    boxes = [n for n in mod.objects if n.startswith("Box_")]

    def extra(st):
        st.place("State1_Collapsed")
        rng = random.Random(3)
        for n in boxes:
            ob = mod.objects[n]
            st.place(n, (rng.uniform(0.5, 2.5), -2.2 - rng.uniform(0, 1.5), -ob.location.z + 0.5),
                     rot=L.rot_xyz(0, 0, rng.uniform(-40, 40)), about=ob.location)
        cam = st.label_cam("Cam_Fallen", (-6, -11, 6), (0.5, -1, 2.5), lens=32)
        st.render(cam, "03_collapsed_boxes_fallen.png")
    render_states(mod, 7.5, 3.5, 8.0, extra, lead=boxes[:0])
    # boxes on the intact shelf
    st = L.Stage(mod)
    L.default_studio(st, 8.0, (0, 0, 3.5))
    st.floor(0.0)
    st.place("State0_Intact")
    for n in boxes:
        st.place(n)
    cam = st.label_cam("Cam_Boxes", (-5, -10, 6), (0, 0, 3.2), lens=32)
    st.render(cam, "04_intact_with_boxes.png")
    st.dispose()


# ======================================================================================================================
# jersey_barrier: 6 long, 2.3 tall, profile 1.7 -> 0.6 wide; Intact / Chipped / Broken
# ======================================================================================================================
JL, JH = 6.0, 2.3
PROFILE = [(-0.85, 0.0), (0.85, 0.0), (0.85, 0.2), (0.5, 0.75), (0.3, JH), (-0.3, JH), (-0.5, 0.75), (-0.85, 0.2)]


def gen_barrier(planar):
    def g(w, h, seed):
        out = L.gen_concrete(base="#A7A49C", streaks=0.5, pits=0.01, stain=0.45)(w, h, seed)
        alb = out["albedo"]
        lu, lv, hu, hv = planar
        uu = np.linspace(lu, hu, w)[None, :].repeat(h, 0)
        vv = np.linspace(hv, lv, h)[:, None].repeat(w, 1)
        band = (vv > 1.55) & (vv < 1.95)
        stripes = ((np.floor((uu + vv) / 0.5) % 2) == 0)
        alb[band & stripes] = L.hexc("#E8B41C")
        alb[band & ~stripes] = L.hexc("#1C1C1C")
        dirt = np.clip(1 - vv / 0.6, 0, 1)
        alb *= (1 - 0.35 * dirt)[..., None]
        return out
    return g


def barrier_prism(g, x0, x1, region_side, region_end):
    """Extrude PROFILE (Y, Z) along X from x0 to x1."""
    a = [g.bm.verts.new((x0, y, z)) for y, z in PROFILE]
    b = [g.bm.verts.new((x1, y, z)) for y, z in PROFILE]
    faces = []
    n = len(PROFILE)
    fa = g.bm.faces.new(list(reversed(a)))
    fb = g.bm.faces.new(b)
    g.tag([fa, fb], region_end)
    for i in range(n):
        j = (i + 1) % n
        faces.append(g.bm.faces.new((a[i], a[j], b[j], b[i])))
    g.tag(faces, region_side)
    bmesh.ops.recalc_face_normals(g.bm, faces=faces + [fa, fb])


def build_jersey_barrier():
    seed = 8505
    rng = random.Random(seed)
    A = L.Atlas("jersey_barrier", 1024, seed=seed)
    A.region("side", (0.0, 0.5, 1.0, 1.0), gen_barrier((-JL / 2, 0.0, JL / 2, JH)), mode="planar",
             planar=(0, 2, -JL / 2, 0.0, JL / 2, JH))
    A.region("end", (0.0, 0.25, 0.25, 0.5), L.gen_concrete(base="#9E9B93"), studs=2.0)
    A.region("core", (0.25, 0.25, 0.5, 0.5), L.gen_core(), studs=1.5)
    A.region("rebar", (0.5, 0.25, 0.75, 0.5), L.gen_metal(base="#5A3B2A", rust=0.85, rough=0.7, metal=0.6), studs=1.0)
    A.region("steel", (0.75, 0.25, 1.0, 0.5), L.gen_metal(base="#55585C", rust=0.3, rough=0.5), studs=1.0)
    idx = A.index()
    mod = L.Module("jersey_barrier", "Jersey Barrier", "cover", "concrete", A, "map_district_warehouse.png", seed)
    mod.paint()

    def lifting(g, xs=(-1.8, 1.8)):
        for x in xs:
            g.cyl((x - 0.18, 0, JH), (x - 0.18, 0, JH + 0.18), 0.04, 6, "steel")
            g.cyl((x - 0.18, 0, JH + 0.18), (x + 0.18, 0, JH + 0.18), 0.04, 6, "steel")
            g.cyl((x + 0.18, 0, JH + 0.18), (x + 0.18, 0, JH), 0.04, 6, "steel")

    def chipped_body(x0, x1, n_chips, extra_cut=None):
        clouds = []
        for k in range(n_chips):
            x = rng.uniform(x0 + 0.3, x1 - 0.3)
            edge = rng.choice(((0.3, JH), (-0.3, JH), (0.85, 0.2), (-0.85, 0.2), (0.5, 0.75)))
            c = Vector((x, edge[0], edge[1]))
            s = rng.uniform(0.18, 0.35)
            clouds.append([c + Vector((rng.uniform(-s, s) * 1.6, rng.uniform(-s, s), rng.uniform(-s, s)))
                           for _ in range(8)])
        if extra_cut:
            extra_cut(clouds)
        out = L.Geo(idx)
        barrier_prism(out, x0, x1, "side", "end")
        # one exact boolean per chunk: a cut that would empty or gut the piece is skipped (the solver can return
        # nothing on awkward hulls), so a state can never lose a whole half again
        for pts in clouds:
            keep = out.bm.copy()
            cut = L.Geo(idx)
            cut.hull(pts, "core")
            res = L.boolean_subtract(out, cut)
            ok = len(res.bm.verts) >= 8
            if ok:
                xs = [v.co.x for v in res.bm.verts]
                ok = (max(xs) - min(xs)) > 0.9 * (x1 - x0)
            if ok:
                out = res
            else:
                res.bm.free()
                out = L.Geo(idx)
                out.bm.free()
                out.bm = keep
                out.rl = keep.faces.layers.int.get("rgn")
                L.log(f"jersey_barrier: skipped a chunk cut that emptied the piece ({x0:.2f}..{x1:.2f})")
        rl = out.bm.faces.layers.int.get("rgn")
        planes = []
        for i in range(len(PROFILE)):
            (y0, z0), (y1, z1) = PROFILE[i], PROFILE[(i + 1) % len(PROFILE)]
            nrm = Vector((0, z1 - z0, -(y1 - y0))).normalized()
            planes.append((Vector((0, y0, z0)), nrm))
        for f in out.bm.faces:
            c = f.calc_center_median()
            on_side = any(abs((c - p).dot(nn)) < 1e-3 and abs(f.normal.dot(nn)) > 0.999 for p, nn in planes)
            on_end = abs(abs(f.normal.x) - 1) < 1e-3 and min(abs(c.x - x0), abs(c.x - x1)) < 1e-3
            f[rl] = idx["side"] if on_side else idx["end"] if on_end else idx["core"]
        return out

    g0 = L.Geo(idx)
    barrier_prism(g0, -JL / 2, JL / 2, "side", "end")
    lifting(g0)
    mod.add_part("State0_Intact", g0, role="state")
    g1 = chipped_body(-JL / 2, JL / 2, 7)
    lifting(g1)
    mod.add_part("State1_Chipped", g1, role="state")

    def jag(xb, sign):
        def f(clouds):
            for k in range(6):
                z = rng.uniform(0.1, JH - 0.1)
                y = rng.uniform(-0.8, 0.8)
                c = Vector((xb + sign * rng.uniform(-0.05, 0.25), y, z))
                clouds.append([c + Vector((rng.uniform(-0.3, 0.3), rng.uniform(-0.4, 0.4), rng.uniform(-0.35, 0.35)))
                               for _ in range(8)])
        return f

    gl = chipped_body(-JL / 2, -0.25, 3, jag(-0.25, -1))
    gr = chipped_body(0.3, JL / 2, 3, jag(0.3, 1))
    M = Matrix.Translation((0.18, 0.12, 0)) @ Matrix.Translation((0.3, 0, 0)) @ \
        Matrix.Rotation(math.radians(-7), 4, "Z") @ Matrix.Rotation(math.radians(4), 4, "X") @ \
        Matrix.Translation((-0.3, 0, 0))
    gr.transform(M)
    g2 = L.Geo(idx)
    g2.merge(gl.bm, keep_tags=True)
    g2.merge(gr.bm, keep_tags=True)
    lifting(g2, (-1.8,))
    for z, y in ((0.5, 0.45), (0.5, -0.45), (1.6, 0.2), (1.6, -0.2)):                 # exposed rebar
        g2.cyl((-0.6, y, z), (0.05, y + rng.uniform(-0.1, 0.1), z - rng.uniform(0.05, 0.3)), 0.04, 4, "rebar")
        p = M @ Vector((0.7, y, z))
        g2.cyl(p, p + Vector((-0.5, rng.uniform(-0.1, 0.1), -rng.uniform(0.05, 0.3))), 0.04, 4, "rebar")
    for k in range(5):
        chunk(g2, rng, (rng.uniform(-0.5, 0.8), rng.uniform(-1.4, 1.4), 0.1), (0.2, 0.18, 0.1), "core")
    mod.add_part("State2_Broken", g2, role="state")
    debris = []
    for k in range(8):
        g = L.Geo(idx)
        chunk(g, rng, (rng.uniform(-0.6, 0.8), rng.uniform(-0.6, 0.6), rng.uniform(0.4, 2.0)),
              (rng.uniform(0.12, 0.3), rng.uniform(0.1, 0.25), rng.uniform(0.1, 0.25)), "core")
        mod.add_debris(f"Debris_{k + 1:02d}", g)
        debris.append(f"Debris_{k + 1:02d}")

    def body_boxes(x0, x1, M=None):
        out = []
        for c, s in (((0, 0, 0.375), (1, 1.7, 0.75)), ((0, 0, 1.525), (1, 0.85, 1.55))):
            cx = (x0 + x1) / 2
            centre = Vector((cx, c[1], c[2]))
            rot = (0, 0, 0)
            if M is not None:
                centre = M @ centre
                rot = (4, 0, -7)
            out.append(L.box(centre, (x1 - x0, s[1], s[2]), rotation=rot, material="Concrete"))
        return out

    full = body_boxes(-JL / 2, JL / 2)
    mod.add_state("State0_Intact", "Intact", ["State0_Intact"], 300, full, effect="dust_small")
    mod.add_state("State1_Chipped", "Chipped", ["State1_Chipped"], 400, [dict(b) for b in full], debris=debris[:3],
                  effect="dust")
    mod.add_state("State2_Broken", "Broken", ["State2_Broken"], 0,
                  body_boxes(-JL / 2, -0.35) + body_boxes(0.45, JL / 2, M), debris=debris[3:], effect="dust_large")
    mod.socket("Center", (0, 0, JH / 2))
    mod.extra.update(dict(size=[JL, 1.7, JH], cover=dict(height=JH, note="full cover for a crouching R15; the "
                                                                         "Broken state leaves a 0.6-stud gap")))
    return mod


def render_jersey_barrier(mod):
    def extra(st):
        st.place("State2_Broken")
        for k, d in enumerate(mod.debris):
            st.place(d, (rng_x[k], -1.6 - 0.2 * k, -mod.objects[d].location.z + 0.12))
        cam = st.label_cam("Cam_Broken", (-3, -7.5, 4.0), (0, -0.6, 1.0), lens=32)
        st.render(cam, "03_broken_debris.png")
    rng_x = [-1.2 + 0.35 * k for k in range(8)]
    render_states(mod, 7.0, 1.3, 7.0, extra, cam_dist=1.6)
