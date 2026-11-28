"""door_wood: a 4 x 7.5 panelled wooden door in a 1-stud-deep frame.

Frame            static (jambs, head, casing trim on both faces). Module origin bottom-centre on the floor.
State0_Intact    leaf: stiles, rails, two recessed panels, lever handles both sides, three hinge knuckles.
State1_Damaged   leaf with bullet holes, a split panel and a chunk knocked out of the latch corner (exact boolean).
State2_Broken    only two splintered fragments still hang on the hinges; the doorway is clear.
Debris_NN        planks and splinters.
Every leaf state has its object origin on the hinge line (x = +1.98, y = 0, z = 0) so Roblox can swing it.
"""
import math
import random

from mathutils import Vector

import dst_lib as L

ID = "door_wood"
SEED = 3307
OPEN_W, OPEN_H = 4.0, 7.5
FW = 0.3       # jamb / head width
DEPTH = 1.0    # wall thickness
LEAF_T = 0.14
HX = 1.98      # hinge line x
LX0, LX1, LZ0, LZ1 = -1.96, 1.96, 0.02, 7.48  # leaf extents


def make_atlas():
    A = L.Atlas(ID, 1024, seed=SEED)
    A.region("leaf", (0.0, 0.0, 0.5, 1.0), L.gen_wood(base="#6B3F24", dark="#3A2013", grain_dir="v", varnish=0.5),
             mode="planar", planar=(0, 2, LX0, LZ0, LX1, LZ1))
    A.region("frame", (0.5, 0.5, 0.75, 1.0), L.gen_wood(base="#4E3322", dark="#2C1B10", grain_dir="v"), studs=4.0)
    A.region("splinter", (0.75, 0.5, 1.0, 1.0), L.gen_wood(base="#B98E5A", dark="#8A6238", raw=True), studs=1.5)
    A.region("metal", (0.5, 0.25, 0.75, 0.5), L.gen_metal(base="#8C8A84", rough=0.35, metal=0.95), studs=1.0)
    A.region("trim", (0.75, 0.25, 1.0, 0.5), L.gen_wood(base="#3F2A1C", dark="#24170E", grain_dir="h"), studs=4.0)
    return A


def build_frame(idx):
    g = L.Geo(idx)
    ox = OPEN_W / 2
    g.cbox((-(ox + FW / 2), 0, (OPEN_H + FW) / 2), (FW, DEPTH, OPEN_H + FW), "frame", chamfer=0.02)
    g.cbox((ox + FW / 2, 0, (OPEN_H + FW) / 2), (FW, DEPTH, OPEN_H + FW), "frame", chamfer=0.02)
    g.cbox((0, 0, OPEN_H + FW / 2), (OPEN_W, DEPTH, FW), "frame", chamfer=0.02)
    # casing trim, both faces
    t, wdt = 0.06, 0.32
    for s in (-1, 1):
        y = s * (DEPTH / 2 + t / 2)
        g.cbox((-(ox + wdt / 2 - 0.02), y, (OPEN_H + wdt) / 2), (wdt, t, OPEN_H + wdt), "trim", chamfer=0.015)
        g.cbox((ox + wdt / 2 - 0.02, y, (OPEN_H + wdt) / 2), (wdt, t, OPEN_H + wdt), "trim", chamfer=0.015)
        g.cbox((0, y, OPEN_H + wdt / 2 - 0.02), (OPEN_W + 2 * wdt - 0.04, t, wdt), "trim", chamfer=0.015)
    # door stop strip
    g.cbox((-(ox - 0.03), 0.12, OPEN_H / 2), (0.06, 0.1, OPEN_H), "frame")
    return g


def leaf_boxes():
    """(centre, size, region, regions) for the closed leaf components: core slab + raised stiles/rails."""
    cx, cz = (LX0 + LX1) / 2, (LZ0 + LZ1) / 2
    out = [((cx, 0, cz), (LX1 - LX0, LEAF_T - 0.04, LZ1 - LZ0), "leaf", {"+x": "splinter", "-x": "splinter"})]
    raised = 0.02
    for s in (-1, 1):
        y = s * ((LEAF_T - 0.04) / 2 + raised / 2)
        out += [((LX0 + 0.25, y, cz), (0.5, raised, LZ1 - LZ0), "leaf", None),
                ((LX1 - 0.25, y, cz), (0.5, raised, LZ1 - LZ0), "leaf", None),
                ((cx, y, LZ1 - 0.29), (LX1 - LX0 - 1.0, raised, 0.58), "leaf", None),
                ((cx, y, 3.65), (LX1 - LX0 - 1.0, raised, 0.5), "leaf", None),
                ((cx, y, LZ0 + 0.36), (LX1 - LX0 - 1.0, raised, 0.72), "leaf", None)]
    return out


def leaf_hardware(g, with_handles=True):
    if with_handles:
        for s in (-1, 1):
            hy = s * (LEAF_T / 2 + 0.02)
            g.cyl((-1.6, hy, 3.4), (-1.6, hy + s * 0.12, 3.4), 0.09, 8, "metal")
            g.cbox((-1.4, hy + s * 0.12, 3.4), (0.42, 0.07, 0.08), "metal", chamfer=0.02)
    for z in (0.8, 3.75, 6.7):
        g.cyl((HX, 0, z - 0.22), (HX, 0, z + 0.22), 0.055, 8, "metal")


def leaf_body(g, with_handles=True):
    for c, s, r, regs in leaf_boxes():
        g.cbox(c, s, r, regions=regs)
    leaf_hardware(g, with_handles)


def build_intact(idx):
    g = L.Geo(idx)
    leaf_body(g)
    return g


def damage_cutters(rng):
    """Point clouds for every cutter (each becomes a convex hull): bullet holes, the latch corner, a panel split."""
    clouds = []
    for (x, z) in [(-0.9, 5.1), (-0.4, 5.6), (0.3, 4.9), (-0.2, 2.1), (0.6, 2.7), (-1.1, 1.6), (0.9, 6.0), (0.1, 3.0)]:
        r = rng.uniform(0.05, 0.09)
        pts = []
        for k in range(6):
            a = 2 * math.pi * k / 6 + rng.uniform(-0.2, 0.2)
            for y, f in ((-0.2, 1.6), (0.2, 1.0)):
                pts.append((x + math.cos(a) * r * f, y, z + math.sin(a) * r * f))
        clouds.append(pts)
    pts = [(LX0 - 0.1 + rng.uniform(0, 0.5), y, rng.uniform(0.0, 1.2)) for y in (-0.2, 0.2) for _ in range(5)]
    clouds.append(pts + [(LX0 - 0.2, 0, -0.05), (LX0 + 0.55, 0, -0.05)])
    split = [(-0.35, 0.9), (-0.25, 1.4), (-0.42, 1.9), (-0.3, 2.5), (-0.38, 3.0)]
    for (x0, z0), (x1, z1) in zip(split, split[1:]):
        pts = []
        for (x, z) in ((x0, z0), (x1, z1)):
            for y in (-0.2, 0.2):
                pts += [(x - 0.025, y, z), (x + 0.025, y, z)]
        clouds.append(pts)
    return clouds


def build_damaged(idx, rng):
    """Exact boolean per closed component (the solver needs each operand manifold, and the raised rails only touch
    the core), then merged. Cut faces carry the splinter swatch."""
    clouds = damage_cutters(rng)
    out = L.Geo(idx)
    for c, s, r, regs in leaf_boxes():
        part = L.Geo(idx)
        part.cbox(c, s, r, regions=regs)
        lo = [c[i] - s[i] / 2 for i in range(3)]
        hi = [c[i] + s[i] / 2 for i in range(3)]
        hits = [pts for pts in clouds
                if all(min(p[i] for p in pts) <= hi[i] and max(p[i] for p in pts) >= lo[i] for i in range(3))]
        if hits:
            cut = L.Geo(idx)
            for pts in hits:
                cut.hull(pts, "splinter")
            part = L.boolean_subtract(part, cut)
            rl = part.bm.faces.layers.int.get("rgn")
            # faces not lying on the component's own box planes come from the cutters: splinter
            for f in part.bm.faces:
                on_box = any(all(abs(v.co[i] - b) < 1e-4 for v in f.verts) for i in range(3) for b in (lo[i], hi[i]))
                if not on_box:
                    f[rl] = idx["splinter"]
        if len(part.bm.faces):
            out.merge(part.bm, keep_tags=True)
    leaf_hardware(out)
    return out


def _ccw(poly):
    a = sum(x0 * z1 - x1 * z0 for (x0, z0), (x1, z1) in zip(poly, poly[1:] + poly[:1]))
    return poly if a > 0 else list(reversed(poly))


def build_broken(idx):
    g = L.Geo(idx)
    top = [(1.96, 7.48), (0.7, 7.48), (0.95, 7.05), (0.62, 6.75), (1.05, 6.35), (0.88, 5.95), (1.3, 5.65),
           (1.18, 5.3), (1.62, 5.05), (1.96, 4.85)]
    bot = [(1.96, 0.02), (1.96, 1.65), (1.62, 1.4), (1.74, 1.05), (1.32, 0.8), (1.48, 0.42), (1.12, 0.02)]
    for poly in (top, bot):
        g.prism_xz(_ccw(poly), -LEAF_T / 2, LEAF_T / 2, "leaf", "leaf", "splinter")
    for z in (0.8, 6.7):
        g.cyl((HX, 0, z - 0.22), (HX, 0, z + 0.22), 0.055, 8, "metal")
    return g


def plank(idx, rng, centre, length, width, angle):
    g = L.Geo(idx)
    ca, sa = math.cos(angle), math.sin(angle)
    pts = []
    for along in (-0.5, -0.25, 0.25, 0.5):
        jag = rng.uniform(-0.12, 0.12) if abs(along) == 0.5 else 0
        for across in (-0.5, 0.5):
            for y in (-LEAF_T / 2, LEAF_T / 2):
                a = along * length + jag
                b = across * width * rng.uniform(0.8, 1.0)
                pts.append((centre[0] + a * ca - b * sa, y, centre[1] + a * sa + b * ca))
    g.hull(pts, "leaf")
    return g


def build():
    rng = random.Random(SEED)
    atlas = make_atlas()
    idx = atlas.index()
    mod = L.Module(ID, "Wooden Door", "door", "wood", atlas, "env_interaction_test_room.png", SEED,
                   origin_note="frame: bottom-centre on floor; leaf states: on the hinge line (1.98, 0, 0)")
    mod.paint()
    pivot = (HX, 0, 0)
    mod.add_part("Frame", build_frame(idx), role="static")
    mod.add_part("State0_Intact", build_intact(idx), pivot=pivot, role="leaf", attach="Leaf")
    mod.add_part("State1_Damaged", build_damaged(idx, rng), pivot=pivot, role="leaf", attach="Leaf")
    mod.add_part("State2_Broken", build_broken(idx), pivot=pivot, role="leaf", attach="Leaf")
    debris = []
    for k in range(8):
        c = (rng.uniform(-1.4, 1.2), rng.uniform(0.6, 4.6))
        name = f"Debris_{k + 1:02d}"
        mod.add_debris(name, plank(idx, rng, c, rng.uniform(1.0, 2.2), rng.uniform(0.25, 0.6),
                                   math.radians(90 + rng.uniform(-25, 25))))
        debris.append(name)
    ox = OPEN_W / 2
    frame = [
        L.box((-(ox + FW / 2), 0, (OPEN_H + FW) / 2), (FW, DEPTH, OPEN_H + FW), material="Wood"),
        L.box((ox + FW / 2, 0, (OPEN_H + FW) / 2), (FW, DEPTH, OPEN_H + FW), material="Wood"),
        L.box((0, 0, OPEN_H + FW / 2), (OPEN_W, DEPTH, FW), material="Wood"),
    ]
    leaf = L.box(((LX0 + LX1) / 2, 0, (LZ0 + LZ1) / 2), (LX1 - LX0, LEAF_T, LZ1 - LZ0), attach="Leaf",
                 material="Wood")
    mod.static_collision = frame
    mod.add_state("State0_Intact", "Intact", ["Frame", "State0_Intact"], 120, [leaf], effect="splinter")
    mod.add_state("State1_Damaged", "Damaged", ["Frame", "State1_Damaged"], 140, [dict(leaf)],
                  debris=debris[:2], effect="splinter")
    mod.add_state("State2_Broken", "Broken", ["Frame", "State2_Broken"], 0, [], traversable=True,
                  opening=dict(min=[-ox, 0], max=[ox, OPEN_H], axis="xz"), debris=debris[2:], effect="splinter_large")
    mod.socket("Center", (0, 0, OPEN_H / 2))
    mod.socket("HingeTop", (HX, 0, 7.0))
    mod.socket("HingeBottom", (HX, 0, 0.5))
    mod.socket("Handle", (-1.6, 0, 3.4))
    mod.extra.update(dict(
        size=[OPEN_W + 2 * FW, DEPTH, OPEN_H + FW],
        hinge=dict(pivot=[HX, 0, 0], axis=[0, 0, 1], openAngle=100, openToward=[0, 1, 0], openSeconds=0.45,
                   closeSeconds=0.4, swingBothWays=True),
        leaf=dict(pivot=[HX, 0, 0], axis=[0, 0, 1], openAngle=100, swingBothWays=True, swingTime=0.35,
                  parts=["State0_Intact", "State1_Damaged", "State2_Broken"]),
    ))
    return mod


def render(mod):
    from mathutils import Matrix
    st = L.Stage(mod)
    L.default_studio(st, 9, (6, 0, 4))
    st.floor(0.0)
    sp = 6.5
    for k, s in enumerate(mod.states):
        for p in s["parts"]:
            st.place(p, (k * sp, 0, 0))
    cam = st.label_cam("Cam_Hero", (2.5, -21, 6.5), (6.5, 0, 3.9), lens=32)
    st.render(cam, "01_states_hero.png")
    for k, s in enumerate(mod.states):
        st.collision(s["collision"], (k * sp, -0.03, 0))
        st.collision(mod.static_collision, (k * sp, -0.03, 0))
    cam = st.label_cam("Cam_Front", (6.5, -40, 3.9), (6.5, 0, 3.9), ortho=20)
    st.render(cam, "02_states_front_collision.png")
    st.clear()
    # rig check: leaf swung 70 degrees about the hinge line, with its collision box following
    R = Matrix.Rotation(math.radians(-70), 3, "Z")
    st.place("Frame")
    st.place("State0_Intact", rot=R, about=(HX, 0, 0))
    st.collision([b for b in mod.states[0]["collision"] if b["attach"] == "Leaf"], leaf_rot=R, leaf_pivot=(HX, 0, 0))
    cam = st.label_cam("Cam_Rig", (-6, -11, 9), (0.5, -1, 3.5), lens=32)
    st.render(cam, "03_rig_leaf_open70.png")
    cam = st.label_cam("Cam_Top", (0, 0, 30), (0, 0, 0), ortho=8)
    st.render(cam, "04_rig_top.png")
    st.dispose()
