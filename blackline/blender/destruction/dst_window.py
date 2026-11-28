"""window_glass: a 6 x 4 steel window frame with a breakable pane.

Frame             static, every state (rails, jambs, glazing beads, a concrete sill on the room side).
State0_Intact     clean pane.
State1_Cracked    the same pane, mapped onto the cracked-glass swatch (radial + ring cracks).
State2_Shattered  jagged remnants left in the frame; the opening is clear (no pane collision).
State3_Empty      no glass at all (frame only).
Debris_NN         glass shards, origin on each shard's centroid.
"""
import math
import random

from mathutils import Vector

import dst_lib as L

ID = "window_glass"
SEED = 6211
W, H, D = 6.0, 4.0, 0.6
PROF = 0.3
PX0, PX1, PZ0, PZ1 = -W / 2 + PROF, W / 2 - PROF, PROF, H - PROF  # pane rectangle
GT = 0.06  # glass thickness


def make_atlas():
    A = L.Atlas(ID, 512, seed=SEED)
    A.region("frame", (0.0, 0.5, 0.5, 1.0), L.gen_metal(base="#34373C", rough=0.5, metal=0.7, paint=True), studs=3.0)
    A.region("sill", (0.5, 0.5, 1.0, 1.0), L.gen_concrete(base="#8F8C85"), studs=3.0)
    A.region("glass", (0.0, 0.0, 0.5, 0.5), L.gen_glass(alpha=0.32), studs=6.0)
    A.region("glass_cracked", (0.5, 0.0, 1.0, 0.5), L.gen_glass(alpha=0.38, cracked=True, crack_center=(0.42, 0.58)),
             mode="planar", planar=(0, 2, PX0, PZ0, PX1, PZ1))
    return A


def build_frame(idx):
    g = L.Geo(idx)
    ch = 0.03
    g.cbox((0, 0, PROF / 2), (W, D, PROF), "frame", chamfer=ch)
    g.cbox((0, 0, H - PROF / 2), (W, D, PROF), "frame", chamfer=ch)
    g.cbox((-W / 2 + PROF / 2, 0, H / 2), (PROF, D, H - 2 * PROF), "frame", chamfer=ch)
    g.cbox((W / 2 - PROF / 2, 0, H / 2), (PROF, D, H - 2 * PROF), "frame", chamfer=ch)
    # glazing beads both sides of the pane
    b = 0.06
    for y in (-GT / 2 - b / 2, GT / 2 + b / 2):
        g.cbox((0, y, PZ0 + b / 2), (PX1 - PX0, b, b), "frame")
        g.cbox((0, y, PZ1 - b / 2), (PX1 - PX0, b, b), "frame")
        g.cbox((PX0 + b / 2, y, H / 2), (b, b, PZ1 - PZ0 - 2 * b), "frame")
        g.cbox((PX1 - b / 2, y, H / 2), (b, b, PZ1 - PZ0 - 2 * b), "frame")
    # room-side sill
    g.cbox((0, -D / 2 - 0.2, 0.06), (W + 0.3, 0.4, 0.12), "sill", chamfer=0.02)
    return g


def build_pane(idx, region):
    g = L.Geo(idx)
    g.cbox((0, 0, (PZ0 + PZ1) / 2), (PX1 - PX0, GT, PZ1 - PZ0), region)
    return g


def perimeter(step):
    """Points around the pane rectangle (CCW seen from -Y), with inward directions."""
    corners = [(PX0, PZ0), (PX1, PZ0), (PX1, PZ1), (PX0, PZ1)]
    pts = []
    for i in range(4):
        a = Vector(corners[i])
        b = Vector(corners[(i + 1) % 4])
        n = max(1, int(round((b - a).length / step)))
        for k in range(n):
            pts.append(a.lerp(b, k / n))
    centre = Vector(((PX0 + PX1) / 2, (PZ0 + PZ1) / 2))
    out = []
    for p in pts:
        d = centre - p
        inward = Vector((math.copysign(1, d.x) if abs(p.x - PX0) < 1e-4 or abs(p.x - PX1) < 1e-4 else 0,
                         math.copysign(1, d.y) if abs(p.y - PZ0) < 1e-4 or abs(p.y - PZ1) < 1e-4 else 0))
        out.append((p, inward.normalized()))
    return out


def build_remnants(idx, rng):
    """A closed jagged ring of glass left in the frame."""
    import bmesh
    g = L.Geo(idx)
    ring = perimeter(0.32)
    n = len(ring)
    fr_o, fr_i, bk_o, bk_i = [], [], [], []
    for k, (p, inward) in enumerate(ring):
        spike = rng.random()
        depth = 0.03 if spike < 0.18 else (rng.uniform(0.35, 0.75) if spike > 0.72 else rng.uniform(0.08, 0.28))
        q = p + inward * depth + Vector((rng.uniform(-0.06, 0.06), rng.uniform(-0.06, 0.06))) * (depth > 0.1)
        fr_o.append(g.bm.verts.new((p.x, -GT / 2, p.y)))
        bk_o.append(g.bm.verts.new((p.x, GT / 2, p.y)))
        fr_i.append(g.bm.verts.new((q.x, -GT / 2, q.y)))
        bk_i.append(g.bm.verts.new((q.x, GT / 2, q.y)))
    faces = []
    for k in range(n):
        j = (k + 1) % n
        faces.append(g.bm.faces.new((fr_o[k], fr_o[j], fr_i[j], fr_i[k])))
        faces.append(g.bm.faces.new((bk_o[j], bk_o[k], bk_i[k], bk_i[j])))
        faces.append(g.bm.faces.new((fr_i[k], fr_i[j], bk_i[j], bk_i[k])))
        faces.append(g.bm.faces.new((fr_o[j], fr_o[k], bk_o[k], bk_o[j])))
    g.tag(faces, "glass_cracked")
    bmesh.ops.recalc_face_normals(g.bm, faces=faces)
    return g


def shard(idx, rng, centre, size):
    g = L.Geo(idx)
    cx, cz = centre
    pts = []
    for k in range(3 + (rng.random() > 0.6)):
        a = 2 * math.pi * k / 3.4 + rng.uniform(-0.4, 0.4)
        r = size * rng.uniform(0.45, 1.0)
        for y in (-GT / 2, GT / 2):
            pts.append((cx + math.cos(a) * r, y, cz + math.sin(a) * r))
    g.hull(pts, "glass_cracked")
    return g


def build():
    rng = random.Random(SEED)
    atlas = make_atlas()
    idx = atlas.index()
    mod = L.Module(ID, "Glass Window", "window", "glass", atlas, "env_interaction_test_room.png", SEED)
    mod.paint()
    glass = mod.material("glass", alpha=True)
    mod.add_part("Frame", build_frame(idx), role="static")
    mod.add_part("State0_Intact", build_pane(idx, "glass"), material=glass, role="state", transparency=0.55)
    mod.add_part("State1_Cracked", build_pane(idx, "glass_cracked"), material=glass, role="state",
                 transparency=0.45)
    mod.add_part("State2_Shattered", build_remnants(idx, rng), material=glass, role="state", transparency=0.4)
    names = []
    for k in range(10):
        c = (rng.uniform(PX0 + 0.5, PX1 - 0.5), rng.uniform(PZ0 + 0.4, PZ1 - 0.4))
        name = f"Debris_{k + 1:02d}"
        ob = mod.add_debris(name, shard(idx, rng, c, rng.uniform(0.22, 0.45)))
        ob.data.materials[0] = glass
        mod.part_meta[name]["transparency"] = 0.4
        names.append(name)
    frame_boxes = [
        L.box((0, 0, PROF / 2), (W, D, PROF), material="Metal"),
        L.box((0, 0, H - PROF / 2), (W, D, PROF), material="Metal"),
        L.box((-W / 2 + PROF / 2, 0, H / 2), (PROF, D, H - 2 * PROF), material="Metal"),
        L.box((W / 2 - PROF / 2, 0, H / 2), (PROF, D, H - 2 * PROF), material="Metal"),
    ]
    pane = L.box((0, 0, H / 2), (PX1 - PX0, 0.1, PZ1 - PZ0), material="Glass")
    opening = dict(min=[PX0, PZ0], max=[PX1, PZ1], axis="xz", note="5.4 x 3.4: vault or crouch, not walk-through")
    mod.static_collision = frame_boxes
    mod.add_state("State0_Intact", "Intact", ["Frame", "State0_Intact"], 15, [pane], effect="glass_crack")
    mod.add_state("State1_Cracked", "Cracked", ["Frame", "State1_Cracked"], 15, [dict(pane)], effect="glass_crack")
    mod.add_state("State2_Shattered", "Shattered", ["Frame", "State2_Shattered"], 30, [],
                  traversable=True, opening=opening, debris=names[:7], effect="glass_shatter")
    mod.add_state("State3_Empty", "Empty", ["Frame"], 0, [], traversable=True, opening=opening,
                  debris=names[7:], effect="glass_shatter")
    mod.socket("Center", (0, 0, H / 2))
    mod.extra.update(dict(size=[W, D, H]))
    return mod


def render(mod):
    st = L.Stage(mod)
    L.default_studio(st, 8, (10, 0, 2))
    st.floor(-0.01)
    back = st.floor(0.0, size=60, color="#2A2C30")
    back.rotation_euler = (math.radians(90), 0, 0)
    back.location = (10, 6, 0)
    names = [["Frame", "State0_Intact"], ["Frame", "State1_Cracked"], ["Frame", "State2_Shattered"], ["Frame"]]
    for k, parts in enumerate(names):
        for p in parts:
            st.place(p, (k * 7.0, 0, 0))
    cam = st.label_cam("Cam_Hero", (6, -19, 5.5), (10.5, 0, 2), lens=34)
    st.render(cam, "01_states_hero.png")
    for k, s in enumerate(mod.states):
        st.collision(s["collision"], (k * 7.0, -0.05, 0))
        st.collision(mod.static_collision, (k * 7.0, -0.05, 0))
    cam = st.label_cam("Cam_Front", (10.5, -40, 2), (10.5, 0, 2), ortho=29)
    st.render(cam, "02_states_front_collision.png")
    st.clear()
    st.place("Frame")
    st.place("State2_Shattered")
    for k, d in enumerate(mod.debris):
        st.place(d, (0, -1.2 - 0.25 * k, -mod.objects[d].location.z + 0.05))
    cam = st.label_cam("Cam_Side", (-12, -10, 4), (0, -1, 1.6), lens=40)
    st.render(cam, "03_shattered_debris.png")
    st.dispose()
